// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftUI
import SwiftSonic
import OSLog

@Observable
@MainActor
final class PlaylistDetailViewModel {
    var name: String = ""
    var owner: String? = nil
    var coverArtId: String? = nil
    /// What the list shows: the playlist's own order, or that order sorted.
    private(set) var songs: [DisplayableSong] = []
    var isOffline: Bool = false
    var isLoading = false
    var error: UserFacingError?
    var isDownloadingPlaylist = false
    var downloadingIds: Set<String> = []

    private(set) var playlistDetail: PlaylistWithSongs?

    /// The playlist's own order, exactly as the server (or the downloaded copy) gives it.
    /// `songs` is derived from this; every server-side mutation is expressed against it, so a
    /// display sort can never be written back as the playlist's order.
    private var playlistOrder: [DisplayableSong] = []
    /// Server DTOs by id, for the orderings that need `created` / `year`. Empty offline.
    private var metadataById: [String: Song] = [:]

    /// Seed, length, mood and tempo for the header. Mood and tempo come from the server's tags, so they are
    /// missing offline.
    var summary: PlaylistSummary {
        PlaylistSummary(
            comment: playlistDetail?.comment,
            tracks: playlistOrder.map { song in
                let tags = metadataById[song.id]
                return PlaylistSummary.Track(duration: song.duration, bpm: tags?.bpm, moods: tags?.moods ?? [])
            }
        )
    }

    /// Display ordering; `nil` is the playlist's own order. Persisted per playlist.
    var sort: SongSort? {
        didSet {
            guard sort != oldValue else { return }
            Self.persist(sort, playlistId: playlistId)
            applySort()
        }
    }

    /// Orderings offerable here — offline lists come from `DownloadedTrack`, which carries
    /// neither `created` nor `year`.
    var availableSorts: [SongSort] { SongSort.available(hasServerMetadata: !metadataById.isEmpty) }

    /// The ordering actually in effect. A stored sort the current source cannot support falls
    /// back to the playlist's own order, and this reports that honestly so everything keyed on
    /// "is a sort showing" agrees with what is on screen.
    var effectiveSort: SongSort? {
        guard let sort, availableSorts.contains(sort) else { return nil }
        return sort
    }

    /// Manual reorder rewrites the playlist on the server, so it is only meaningful while the
    /// list is showing that order.
    var canReorder: Bool { effectiveSort == nil }

    /// The playlist's own order, for callers that must express a whole-list operation against
    /// it. Add Music replaces the entire track list, so it has to send this and never the
    /// displayed order.
    var playlistOrderedIds: [String] { playlistOrder.map(\.id) }

    private let playlistId: String
    /// The latest bad-match report, so a test can await it instead of sleeping. nil when none was sent.
    @ObservationIgnored private(set) var lastBadMatchReport: Task<Void, Never>?
    private let libraryService: any LibraryServiceProtocol
    private let downloadService: any DownloadServiceProtocol
    private let playlistService: any PlaylistServiceProtocol
    private let toastService: ToastService
    private let serverState: ServerState
    /// The undo manager edits register with; nil registers nothing (iOS, and tests that do not look at undo).
    private let undoManagerProvider: @MainActor () -> UndoManager?
    /// Told about each removal, as a bad-match signal. nil, or not configured, tells nobody.
    private let badMatchReporter: (any BadMatchReporting)?

    init(
        playlistId: String,
        libraryService: any LibraryServiceProtocol,
        downloadService: any DownloadServiceProtocol,
        playlistService: any PlaylistServiceProtocol,
        toastService: ToastService,
        serverState: ServerState,
        undoManagerProvider: @escaping @MainActor () -> UndoManager? = { PlaylistUndo.windowUndoManager() },
        badMatchReporter: (any BadMatchReporting)? = nil
    ) {
        self.undoManagerProvider = undoManagerProvider
        self.badMatchReporter = badMatchReporter
        self.playlistId = playlistId
        self.libraryService = libraryService
        self.downloadService = downloadService
        self.playlistService = playlistService
        self.toastService = toastService
        self.serverState = serverState
        self.sort = Self.restore(playlistId: playlistId)
        seedFromCache()
        // Nothing to draw yet: show the loading state from the first frame, as the view did while its model did not exist.
        isLoading = playlistOrder.isEmpty
    }

    /// Draws the last server answer before the first frame, so a revisit opens with its rows already
    /// there; `load()` then revalidates. Download flags are not cached: they are read live by the
    /// rows, and `load()` fixes the model's copy right after (local read, no network).
    private func seedFromCache() {
        guard serverState.isOnline,
              let serverId = serverState.activeServer?.id,
              let cached = libraryService.cachedPlaylist(id: playlistId, serverId: serverId),
              !(cached.entry ?? []).isEmpty else { return }
        apply(cached, downloadedIds: [])
    }

    private func apply(_ playlist: PlaylistWithSongs, downloadedIds: Set<String>) {
        playlistDetail = playlist
        name = playlist.name
        owner = playlist.owner
        coverArtId = playlist.coverArt
        let entries = playlist.entry ?? []
        metadataById = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let fresh = entries.map { DisplayableSong(from: $0, isDownloaded: downloadedIds.contains($0.id)) }
        // Revalidating returns the same playlist most of the time: leave the list alone then, so
        // nothing re-renders and nothing moves under the user's pointer.
        if fresh != playlistOrder {
            playlistOrder = fresh
            applySort()
        }
        isOffline = false
    }

    // MARK: - Sort persistence

    private static func key(_ playlistId: String) -> String { "cassette.playlistSort.\(playlistId)" }

    private static func restore(playlistId: String) -> SongSort? {
        UserDefaults.standard.string(forKey: key(playlistId)).flatMap(SongSort.init(rawValue:))
    }

    private static func persist(_ sort: SongSort?, playlistId: String) {
        if let sort {
            UserDefaults.standard.set(sort.rawValue, forKey: key(playlistId))
        } else {
            UserDefaults.standard.removeObject(forKey: key(playlistId))
        }
    }

    /// Recomputes `songs` from the playlist's own order. A sort the current source cannot
    /// support (offline, needing `created` / `year`) falls back to the playlist order rather
    /// than sorting everything equal.
    private func applySort() {
        guard let effectiveSort else {
            songs = playlistOrder
            return
        }
        songs = effectiveSort.sorted(playlistOrder, metadata: metadataById)
    }

    func load() async {
        isLoading = true
        error = nil
        // Downloaded copy first — see AlbumDetailViewModel.load() for why `isOnline` is not a
        // promise that the server answers, and what the wait costs when it doesn't.
        // Only as a head start for an empty screen: on a reload there is already content,
        // and re-reading the downloaded copy would replace it with a smaller one mid-flight.
        let hasLocalCopy = playlistOrder.isEmpty
            ? await loadFromLocal(markOffline: !serverState.isOnline)
            : false
        if serverState.isOnline {
            await loadFromAPI(hasLocalCopy: hasLocalCopy)
        } else {
            isOffline = true
        }
        isLoading = false
        isDownloadingPlaylist = await downloadService.isDownloadingPlaylist(playlistId)
    }

    private func loadFromAPI(hasLocalCopy: Bool) async {
        // The request goes out first and the local reads happen while it is in flight: they used to
        // queue behind it, adding a round of disk and actor hops to every open.
        let library = libraryService
        let id = playlistId
        let fetch = Task { try await library.playlist(id: id) }
        let serverId = serverState.activeServer?.id
        var downloadedIds = Set<String>()
        if let serverId { downloadedIds = await downloadService.downloadedSongIds(serverId: serverId) }
        // A cached copy is already on screen with every row marked not downloaded; fix that now,
        // not when the server answers.
        if !playlistOrder.isEmpty, !hasLocalCopy, !downloadedIds.isEmpty {
            playlistOrder = playlistOrder.map { $0.withDownloaded(downloadedIds.contains($0.id)) }
            applySort()
        }
        do {
            let apiPlaylist = try await withTaskCancellationHandler {
                try await fetch.value
            } onCancel: {
                fetch.cancel()
            }
            // Empty-success guard: behind a captive proxy / Cloudflare-WARP edge the server
            // is reachable but answers 200 with no entries. That never throws, so the catch
            // below can't help — treat an empty result exactly like a failure and prefer the
            // downloaded copy before clobbering the UI with an "Empty Playlist" state.
            if (apiPlaylist.entry ?? []).isEmpty, await keepLocalCopy(alreadyLoaded: hasLocalCopy) { return }
            playlistDetail = apiPlaylist
            guard let serverId else { return }
            apply(apiPlaylist, downloadedIds: downloadedIds)
            // Self-heal: if this playlist was downloaded before songIds existed (or with an
            // empty list), repair it now from the authoritative order so it reads offline next time.
            await downloadService.backfillPlaylistSongIds(
                playlistId: playlistId,
                serverId: serverId,
                orderedSongIds: (apiPlaylist.entry ?? []).map(\.id)
            )
        } catch {
            // Server unreachable (airplane mode with stale isOnline, VPN-satisfied path,
            // server down): fall back to the downloaded copy before surfacing an error.
            if await keepLocalCopy(alreadyLoaded: hasLocalCopy) { return }
            self.error = UserFacingError.from(error)
        }
    }

    /// The API gave us nothing usable. When `load()` already put the downloaded copy on screen
    /// there is nothing left to read — only the offline flag to raise.
    private func keepLocalCopy(alreadyLoaded: Bool) async -> Bool {
        if alreadyLoaded {
            isOffline = true
            return true
        }
        return await loadFromLocal(markOffline: true)
    }

    /// Returns true when a downloaded copy with at least one track was loaded.
    /// `markOffline` is false when this runs as a head start for an online load: the copy is
    /// shown, but the screen must not claim to be offline while the API is still on its way.
    @discardableResult
    private func loadFromLocal(markOffline: Bool) async -> Bool {
        guard let serverId = serverState.activeServer?.id,
              let data = await downloadService.localPlaylistData(playlistId: playlistId, serverId: serverId),
              !data.songs.isEmpty else { return false }
        name = data.name
        coverArtId = data.coverArtId
        metadataById = [:]
        playlistOrder = data.songs
        applySort()
        if markOffline { isOffline = true }
        return true
    }

    func downloadPlaylist() async {
        guard let playlist = playlistDetail, let serverId = serverState.activeServer?.id else { return }
        isDownloadingPlaylist = true
        try? await downloadService.download(playlist: playlist, serverId: serverId)
        let downloadedIds = await downloadService.downloadedSongIds(serverId: serverId)
        playlistOrder = playlistOrder.map { $0.withDownloaded(downloadedIds.contains($0.id)) }
        applySort()
        isDownloadingPlaylist = false
    }

    func cancelPlaylistDownload() async {
        guard let serverId = serverState.activeServer?.id else { return }
        for song in songs {
            await downloadService.cancelDownload(songId: song.id, serverId: serverId)
        }
        isDownloadingPlaylist = false
    }

    func downloadSong(id: String) async {
        guard let song = playlistDetail?.entry?.first(where: { $0.id == id }),
              let serverId = serverState.activeServer?.id else { return }
        downloadingIds.insert(id)
        defer { downloadingIds.remove(id) }
        do {
            try await downloadService.download(song: song, serverId: serverId)
        } catch {
            toastService.showError(String(localized: "Download failed"))
        }
        let allDownloaded = await downloadService.downloadedSongIds(serverId: serverId)
        if let idx = playlistOrder.firstIndex(where: { $0.id == id }) {
            playlistOrder[idx] = playlistOrder[idx].withDownloaded(allDownloaded.contains(id))
            applySort()
        }
    }

    func downloadMissingTracks() async {
        guard let playlist = playlistDetail,
              let serverId = serverState.activeServer?.id,
              let allSongs = playlist.entry else { return }
        let downloadedIds = Set(songs.filter { $0.isDownloaded }.map(\.id))
        let missing = allSongs.filter { !downloadedIds.contains($0.id) }
        guard !missing.isEmpty else { return }
        isDownloadingPlaylist = true
        for song in missing {
            try? await downloadService.download(song: song, serverId: serverId)
        }
        let allDownloaded = await downloadService.downloadedSongIds(serverId: serverId)
        playlistOrder = playlistOrder.map { $0.withDownloaded(allDownloaded.contains($0.id)) }
        applySort()
        isDownloadingPlaylist = false
    }

    func deleteDownload() async {
        guard let serverId = serverState.activeServer?.id else { return }
        for song in songs {
            try? await downloadService.remove(songId: song.id, serverId: serverId)
        }
        try? await downloadService.remove(playlistId: playlistId, serverId: serverId)
        playlistOrder = playlistOrder.map { $0.withDownloaded(false) }
        applySort()
    }

    /// `index` is a position in the displayed list, which is not the playlist's own order while
    /// a sort is active — and `removeTracks(indices:)` takes playlist positions. Translate
    /// through the song id rather than passing the displayed index straight through, which
    /// would remove a different track.
    func removeTrack(at index: Int) async {
        guard songs.indices.contains(index) else { return }
        let removed = songs[index]
        let playlistIndex: Int
        if effectiveSort == nil {
            playlistIndex = index
        } else if let resolved = playlistOrder.firstIndex(where: { $0.id == removed.id }) {
            playlistIndex = resolved
        } else {
            return
        }
        let previousOrder = playlistOrder
        playlistOrder.remove(at: playlistIndex)
        applySort()
        let orderAfter = playlistOrder.map(\.id)
        do {
            try await playlistService.removeTracks(playlistId: playlistId, indices: [playlistIndex])
            registerRemoveUndo(orderBefore: previousOrder.map(\.id), orderAfter: orderAfter, removed: [removed])
        } catch {
            playlistOrder = previousOrder
            applySort()
            Logger.playlist.error("PlaylistDetailViewModel: remove track failed: \(error)")
            toastService.showError("Failed to remove track")
        }
    }

    /// Removes several rows in one server call (a multi-row selection on macOS). Calling
    /// `removeTrack(at:)` once per row would not work: each call shifts the positions the next
    /// one was computed against. `indices` are displayed positions, translated to playlist
    /// positions for the same reason as in `removeTrack(at:)`.
    func removeTracks(atDisplayed indices: Set<Int>) async {
        let displayed = indices.filter { songs.indices.contains($0) }.sorted()
        guard !displayed.isEmpty else { return }
        var playlistIndices: [Int]
        if effectiveSort == nil {
            playlistIndices = displayed
        } else {
            // A song can be in a playlist twice; each displayed row claims a different copy.
            var claimed = Set<Int>()
            for index in displayed {
                let id = songs[index].id
                if let resolved = playlistOrder.indices.first(where: { playlistOrder[$0].id == id && !claimed.contains($0) }) {
                    claimed.insert(resolved)
                }
            }
            playlistIndices = claimed.sorted()
        }
        guard !playlistIndices.isEmpty else { return }
        let previousOrder = playlistOrder
        let removed = playlistIndices.map { previousOrder[$0] }
        for index in playlistIndices.reversed() { playlistOrder.remove(at: index) }
        applySort()
        let orderAfter = playlistOrder.map(\.id)
        do {
            try await playlistService.removeTracks(playlistId: playlistId, indices: playlistIndices)
            registerRemoveUndo(orderBefore: previousOrder.map(\.id), orderAfter: orderAfter, removed: removed)
        } catch {
            playlistOrder = previousOrder
            applySort()
            Logger.playlist.error("PlaylistDetailViewModel: remove tracks failed: \(error)")
            toastService.showError("Failed to remove tracks")
        }
    }

    func moveTracks(from source: IndexSet, to destination: Int) async {
        // Dragging writes a new playlist order to the server. Under a display sort the dragged
        // positions describe the sorted list, not the playlist, so the move is refused rather
        // than silently persisting the sort as the playlist's order.
        guard canReorder else { return }
        let previousOrder = playlistOrder
        playlistOrder.move(fromOffsets: source, toOffset: destination)
        applySort()
        let orderAfter = playlistOrder.map(\.id)
        do {
            try await playlistService.reorderTracks(playlistId: playlistId, orderedSongIds: orderAfter)
            PlaylistUndo.registerReorder(
                playlistId: playlistId,
                playlistName: name,
                orderBefore: previousOrder.map(\.id),
                orderAfter: orderAfter,
                undoManager: undoManagerProvider(),
                service: playlistService,
                toastService: toastService
            )
        } catch {
            playlistOrder = previousOrder
            applySort()
            Logger.playlist.error("PlaylistDetailViewModel: reorder failed: \(error)")
            toastService.showError("Failed to reorder tracks")
        }
    }

    /// Called once the server accepted a removal. `removed` are the rows taken out, in any order.
    /// Registers the undo, then tells the library agent (fire and forget; an undo does not un-report).
    private func registerRemoveUndo(orderBefore: [String], orderAfter: [String], removed: [DisplayableSong]) {
        // Handle kept in `lastBadMatchReport` for tests; the removal never waits on it.
        lastBadMatchReport = PlaylistBadMatch.report(
            songIds: removed.map(\.id),
            playlistId: playlistId,
            reporter: badMatchReporter,
            toastService: toastService
        )
        PlaylistUndo.registerRemove(
            playlistId: playlistId,
            playlistName: name,
            orderBefore: orderBefore,
            orderAfter: orderAfter,
            removed: removed.map { metadataById[$0.id] ?? $0.asSong() },
            undoManager: undoManagerProvider(),
            service: playlistService,
            toastService: toastService
        )
    }
}
