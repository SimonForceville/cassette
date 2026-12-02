// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import OSLog

enum AddToPlaylistResult {
    case added
    case duplicate
    case failed
}

@MainActor
@Observable
final class AddToPlaylistViewModel {
    private(set) var playlists: [Playlist] = []
    private(set) var isLoading = false
    private(set) var addingToPlaylistIds: Set<String> = []

    /// One song from a row's menu, or a multi-row selection on macOS.
    private let songs: [DisplayableSong]
    private let playlistService: any PlaylistServiceProtocol
    private let toastService: ToastService
    /// The undo manager an add registers with; nil registers nothing (iOS).
    private let undoManagerProvider: @MainActor () -> UndoManager?

    init(
        songs: [DisplayableSong],
        playlistService: any PlaylistServiceProtocol,
        toastService: ToastService,
        undoManagerProvider: @escaping @MainActor () -> UndoManager? = { PlaylistUndo.windowUndoManager() }
    ) {
        self.undoManagerProvider = undoManagerProvider
        self.songs = songs
        self.playlistService = playlistService
        self.toastService = toastService
    }

    convenience init(song: DisplayableSong, playlistService: any PlaylistServiceProtocol, toastService: ToastService) {
        self.init(songs: [song], playlistService: playlistService, toastService: toastService)
    }

    func load() async {
        isLoading = true
        defer {
            isLoading = false
        }
        do {
            playlists = try await playlistService.listPlaylists()
        } catch {
            Logger.playlist.error("AddToPlaylistViewModel: failed to load playlists: \(error)")
        }
    }

    /// Checks for a duplicate then adds. Returns `.duplicate` if any of the songs is already in
    /// the playlist (caller shows confirmation), `.added` on success, `.failed` on error.
    func checkAndAdd(to playlist: Playlist) async -> AddToPlaylistResult {
        guard !addingToPlaylistIds.contains(playlist.id) else { return .failed }
        addingToPlaylistIds.insert(playlist.id)
        defer { addingToPlaylistIds.remove(playlist.id) }

        do {
            let detail = try await playlistService.getPlaylist(id: playlist.id)
            let songIds = Set(songs.map(\.id))
            let alreadyIn = detail.entry?.contains { songIds.contains($0.id) } ?? false
            if alreadyIn { return .duplicate }
        } catch {
            Logger.playlist.error("AddToPlaylistViewModel: duplicate check failed for playlist \(playlist.id): \(error)")
            // Fallback: proceed with add
        }

        return await performAdd(to: playlist)
    }

    /// Adds without a duplicate check — used after the user confirms "Add Anyway",
    /// or when adding to a newly-created (empty) playlist.
    @discardableResult
    func forceAdd(to playlist: Playlist) async -> Bool {
        guard !addingToPlaylistIds.contains(playlist.id) else { return false }
        addingToPlaylistIds.insert(playlist.id)
        defer { addingToPlaylistIds.remove(playlist.id) }
        return await performAdd(to: playlist) == .added
    }

    func handleNewPlaylistCreated(_ created: PlaylistWithSongs) async -> Bool {
        let summary = Playlist(
            id: created.id,
            name: created.name,
            songCount: created.songCount,
            duration: created.duration,
            comment: created.comment,
            owner: created.owner,
            isPublic: created.isPublic,
            created: created.created,
            changed: created.changed,
            coverArt: created.coverArt
        )
        playlists.insert(summary, at: 0)
        return await forceAdd(to: summary)
    }

    // MARK: - Private

    private func performAdd(to playlist: Playlist) async -> AddToPlaylistResult {
        let songIds = songs.map(\.id)
        do {
            let added = songs.map { $0.asSong() }
            try await playlistService.addTracks(playlistId: playlist.id, songs: added)
            PlaylistUndo.registerAdd(
                playlistId: playlist.id,
                playlistName: playlist.name,
                songs: added,
                undoManager: undoManagerProvider(),
                service: playlistService,
                toastService: toastService
            )
            toastService.showConfirmation(
                songs.count == 1 ? "1 song added" : String(localized: "\(songs.count) songs added"),
                subtitle: playlist.name,
                coverArtId: playlist.coverArt,
                action: .navigateToPlaylist(id: playlist.id, name: playlist.name, coverArtId: playlist.coverArt)
            )
            return .added
        } catch {
            Logger.playlist.error("AddToPlaylistViewModel: failed to add songs \(songIds) to playlist \(playlist.id): \(error)")
            toastService.showError(String(localized: "Failed to add to \(playlist.name)"))
            return .failed
        }
    }
}

extension DisplayableSong {
    /// The SwiftSonic shape `PlaylistService.addTracks` takes; only the id reaches the server.
    func asSong() -> Song {
        Song(
            id: id,
            title: title,
            parent: nil,
            isDir: false,
            album: albumName,
            artist: artist,
            track: trackNumber,
            year: nil,
            genre: nil,
            coverArt: coverArtId,
            size: nil,
            contentType: nil,
            suffix: audioFormat?.lowercased(),
            transcodedContentType: nil,
            transcodedSuffix: nil,
            duration: duration > 0 ? Int(duration) : nil,
            bitRate: nil,
            path: nil,
            isVideo: false,
            userRating: nil,
            averageRating: nil,
            playCount: nil,
            discNumber: nil,
            created: nil,
            starred: nil,
            albumId: nil,
            artistId: nil,
            type: nil
        )
    }
}
