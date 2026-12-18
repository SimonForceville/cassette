// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation
import OSLog
import SwiftSonic

/// The "Songs" view of an artist page: every song on the artist's albums in one table, so a song
/// can be found without knowing which album it is on. Loaded the first time the user switches to it.
///
/// Sorted and shown like the library's Songs table (`SongsDisplay`), with the same columns and
/// header; an artist has hundreds of songs at most, so sorting runs right here.
@MainActor
@Observable
final class ArtistSongsModel {
    private(set) var songs: [DisplayableSong] = []
    /// The table's optional-column values, one per entry of `songs`.
    private(set) var columns: [SongColumnValues] = []
    private(set) var isLoading = false
    private(set) var error: UserFacingError?
    private(set) var downloadingIds: Set<String> = []
    /// Bumped whenever the rows change, so the view can drop a selection of positions.
    private(set) var listRevision = 0
    /// Something has been shown or tried: the view stops showing a spinner for an empty table.
    private(set) var hasLoaded = false

    /// The albums' songs in album order, as the server sent them.
    @ObservationIgnored private var raw: [Song] = []
    @ObservationIgnored private var sort: SongTableSort = .title
    /// Ratings set here that `raw` predates, by song id.
    @ObservationIgnored private var ratings: [String: Int] = [:]
    /// The album ids `raw` was loaded for: a revisit with the same discography doesn't refetch.
    @ObservationIgnored private var loadedAlbumIds: [String]?
    /// Bumped by every `load`, so an answer that arrives after a newer one is dropped.
    @ObservationIgnored private var generation = 0

    private let libraryService: any LibraryServiceProtocol
    private let downloadService: any DownloadServiceProtocol
    private let toastService: ToastService
    private let serverState: ServerState

    /// Albums fetched at once.
    nonisolated static let concurrency = 5

    init(
        libraryService: any LibraryServiceProtocol,
        downloadService: any DownloadServiceProtocol,
        toastService: ToastService,
        serverState: ServerState
    ) {
        self.libraryService = libraryService
        self.downloadService = downloadService
        self.toastService = toastService
        self.serverState = serverState
    }

    /// Reads every album's songs. Albums the app has cached show at once; the server's answer then
    /// replaces them. Offline, `offlineSongs` (the downloaded copy) is all there is.
    func load(albums: [AlbumID3], offlineSongs: [DisplayableSong]?, sort: SongTableSort, force: Bool = false) async {
        self.sort = sort
        let ids = albums.map(\.id)
        if let offlineSongs {
            // Not remembered as loaded: back online, the same albums are read from the server.
            loadedAlbumIds = nil
            setRaw(offlineSongs.map { $0.asSong() })
            hasLoaded = true
            return
        }
        guard force || loadedAlbumIds != ids else { return }
        generation += 1
        let mine = generation
        if raw.isEmpty, let cached = cachedSongs(of: ids) { setRaw(cached) }
        isLoading = true
        error = nil
        defer {
            if mine == generation {
                isLoading = false
                hasLoaded = true
            }
        }

        let fetched = await fetchSongs(of: ids)
        guard mine == generation else { return }
        if fetched.failed == ids.count, !ids.isEmpty {
            // Every album failed: keep whatever is on screen, and say so only when nothing is.
            if raw.isEmpty, let firstError = fetched.firstError { error = UserFacingError.from(firstError) }
            return
        }
        loadedAlbumIds = ids
        ratings = [:]
        setRaw(fetched.songs)
    }

    /// Orders the rows again, keeping the songs.
    func changeSort(_ newSort: SongTableSort) {
        guard newSort != sort else { return }
        sort = newSort
        recompute()
    }

    // MARK: - Loading

    private func cachedSongs(of ids: [String]) -> [Song]? {
        guard let serverId = serverState.activeServer?.id else { return nil }
        var songs: [Song] = []
        for id in ids {
            guard let album = libraryService.cachedAlbum(id: id, serverId: serverId) else { return nil }
            songs += album.song ?? []
        }
        return songs
    }

    private func fetchSongs(of ids: [String]) async -> (songs: [Song], failed: Int, firstError: Error?) {
        let service = libraryService
        var byIndex: [Int: [Song]] = [:]
        var failed = 0
        var firstError: Error?
        await withTaskGroup(of: (Int, Result<[Song], Error>).self) { group in
            let fetch: @Sendable (Int) async -> (Int, Result<[Song], Error>) = { index in
                do { return (index, .success(try await service.album(id: ids[index]).song ?? [])) }
                catch { return (index, .failure(error)) }
            }
            var next = 0
            while next < min(Self.concurrency, ids.count) {
                let index = next
                group.addTask { await fetch(index) }
                next += 1
            }
            while let (index, result) = await group.next() {
                switch result {
                case .success(let songs):
                    byIndex[index] = songs
                case .failure(let error):
                    failed += 1
                    if firstError == nil { firstError = error }
                    Logger.library.warning("artist songs: album \(ids[index], privacy: .public) failed: \(error, privacy: .public)")
                }
                if next < ids.count {
                    let index = next
                    group.addTask { await fetch(index) }
                    next += 1
                }
            }
        }
        let songs = ids.indices.flatMap { byIndex[$0] ?? [] }
        return (songs, failed, firstError)
    }

    private func setRaw(_ songs: [Song]) {
        // The same song can sit on two of the artist's releases under one id only by mistake; once is enough.
        var seen = Set<String>()
        raw = songs.filter { seen.insert($0.id).inserted }
        recompute()
    }

    private func recompute() {
        let display = SongsDisplay.make(from: raw, sort: sort, ratings: ratings)
        guard display.songs != songs || display.columns != columns else { return }
        if display.songs != songs { listRevision += 1 }
        songs = display.songs
        columns = display.columns
    }

    // MARK: - Row actions

    /// Sets a song's rating on the server, showing it at once and putting the old value back if the
    /// server refuses. The rows are not re-sorted, so the row stays under the pointer.
    func setRating(_ rating: Int, at index: Int) async {
        guard songs.indices.contains(index), columns.indices.contains(index) else { return }
        let songId = songs[index].id
        let previous = columns[index].rating
        guard rating != previous else { return }
        columns[index].rating = rating
        ratings[songId] = rating
        do {
            try await libraryService.setRating(songId: songId, rating: rating)
        } catch {
            Logger.library.error("Setting rating of '\(songId, privacy: .public)' failed: \(error, privacy: .public)")
            ratings[songId] = previous
            if songs.indices.contains(index), songs[index].id == songId { columns[index].rating = previous }
            toastService.showError(String(localized: "Couldn't save the rating"))
        }
    }

    func downloadSong(id: String) async {
        guard let song = raw.first(where: { $0.id == id }),
              let serverId = serverState.activeServer?.id else { return }
        downloadingIds.insert(id)
        defer { downloadingIds.remove(id) }
        do {
            try await downloadService.download(song: song, serverId: serverId)
        } catch {
            Logger.download.error("Artist songs: download of '\(id, privacy: .public)' failed: \(error, privacy: .public)")
            toastService.showError(String(localized: "Download failed"))
        }
    }

    func removeDownload(id: String) async {
        guard let serverId = serverState.activeServer?.id else { return }
        do {
            try await downloadService.remove(songId: id, serverId: serverId)
        } catch {
            Logger.download.error("Artist songs: removing download of '\(id, privacy: .public)' failed: \(error, privacy: .public)")
        }
    }
}
