// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftSonic

/// What the removal flows need from the library agent, so a test can stand in for it.
@MainActor
protocol BadMatchReporting: AnyObject {
    var isConfigured: Bool { get }
    var displayName: String { get }
    func reportBadMatch(playlistId: String, songId: String) async throws
}

extension LibraryAgentService: BadMatchReporting {}

/// "Remove from Playlist" doubles as a bad-match signal: the song is taken out, and the library agent
/// is told so it can learn. Telling it never holds the removal up and is never retried.
@MainActor
enum PlaylistBadMatch {

    /// Reports `songIds` as bad matches for the playlist, after the server accepted their removal.
    ///
    /// Does nothing (no task, no network) unless an agent is configured. Otherwise returns at once with
    /// the running task, which a caller may ignore and a test awaits. A failure is logged and shown as
    /// one quiet info toast per call, however many songs failed.
    @discardableResult
    static func report(
        songIds: [String],
        playlistId: String,
        reporter: (any BadMatchReporting)?,
        toastService: ToastService
    ) -> Task<Void, Never>? {
        guard let reporter, reporter.isConfigured, !songIds.isEmpty else { return nil }
        return Task {
            var failed = false
            for songId in songIds {
                do {
                    try await reporter.reportBadMatch(playlistId: playlistId, songId: songId)
                } catch {
                    failed = true
                    Logger.playlist.error("PlaylistBadMatch: report failed for playlist \(playlistId, privacy: .public): \(error)")
                }
            }
            if failed {
                toastService.show(String(localized: "Couldn't tell \(reporter.displayName) about the removal"), style: .info)
            }
        }
    }

    /// How a player-bar removal went. `report` is the bad-match task if one was started, for a test to await.
    struct Removal {
        let removed: Bool
        let report: Task<Void, Never>?
        fileprivate static let failed = Removal(removed: false, report: nil)
    }

    /// The player bar's "Remove from Playlist": takes `song` out of the playlist it is playing from, with
    /// the same undo, bad-match report and screen refresh as the playlist page's own menu, then skips on.
    ///
    /// `skip` runs only once the server accepted the removal, so a failed one leaves playback alone.
    @discardableResult
    static func removeNowPlaying(
        song: DisplayableSong,
        playlistId: String,
        playlistName: String,
        libraryService: any LibraryServiceProtocol,
        playlistService: any PlaylistServiceProtocol,
        reporter: (any BadMatchReporting)?,
        toastService: ToastService,
        undoManager: UndoManager?,
        skip: () async -> Void
    ) async -> Removal {
        let before: [Song]
        do {
            // Read fresh: the removal is by position, and a cached copy another device has since edited
            // would remove a different song.
            before = try await libraryService.playlist(id: playlistId).entry ?? []
        } catch {
            Logger.playlist.error("PlaylistBadMatch: could not read playlist \(playlistId, privacy: .public): \(error)")
            toastService.showError(String(localized: "Failed to remove track"))
            return .failed
        }
        // The first occurrence, when the song is in the playlist more than once.
        guard let index = before.firstIndex(where: { $0.id == song.id }) else {
            toastService.show(String(localized: "Already removed from \(playlistName)"), style: .info)
            return .failed
        }
        var after = before
        let removed = after.remove(at: index)
        do {
            try await playlistService.removeTracks(playlistId: playlistId, indices: [index])
        } catch {
            Logger.playlist.error("PlaylistBadMatch: remove failed for playlist \(playlistId, privacy: .public): \(error)")
            toastService.showError(String(localized: "Failed to remove track"))
            return .failed
        }
        PlaylistUndo.registerRemove(
            playlistId: playlistId,
            playlistName: playlistName,
            orderBefore: before.map(\.id),
            orderAfter: after.map(\.id),
            removed: [removed],
            undoManager: undoManager,
            service: playlistService,
            toastService: toastService
        )
        let reportTask = report(songIds: [song.id], playlistId: playlistId, reporter: reporter, toastService: toastService)
        // An open playlist page reloads on this; so does the playlist list's count.
        postPlaylistContentsChanged(playlistId: playlistId)
        await skip()
        toastService.showConfirmation(String(localized: "Removed from \(playlistName)"))
        return Removal(removed: true, report: reportTask)
    }
}
