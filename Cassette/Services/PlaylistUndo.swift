// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftSonic

/// Undo and redo for playlist edits (songs added, removed, reordered), on top of an `UndoManager`.
///
/// Every `register…` call is made AFTER the server accepted the edit, so the undo stack never holds
/// something that did not happen. Each registers one step; running it (Edit ▸ Undo) registers the
/// opposite step in the same call, which is what makes it a Redo, and the server work then runs in
/// a Task. Passing `nil` as the manager registers nothing, which is what iOS does.
@MainActor
enum PlaylistUndo {
    /// The server call of the latest undo or redo, so a test can await it instead of sleeping.
    private(set) static var lastTask: Task<Void, Never>?

    /// What an undo or redo does to the server.
    enum Action: Sendable, Equatable {
        /// Appends songs.
        case add([Song])
        /// Removes the songs an add appended, if they are still the end of the playlist.
        case removeAppended(songIds: [String])
        /// Writes this whole order. Brings `restoring` back (downloaded playlists fetch them again).
        case write(order: [String], restoring: [Song])
        /// Writes this whole order, for a pure reorder.
        case reorder(order: [String])
    }

    /// Identity of one edit. An undo manager only holds its target weakly; the registered closure keeps
    /// this alive, and `removeAllActions(withTarget:)` on it drops exactly the opposite step of a failed one.
    fileprivate final class Token: Sendable {}

    struct Step: Sendable {
        fileprivate let token: Token
        let name: String
        let playlistId: String
        let playlistName: String
        let undoing: Action
        let redoing: Action

        init(name: String, playlistId: String, playlistName: String, undoing: Action, redoing: Action) {
            self.init(token: Token(), name: name, playlistId: playlistId, playlistName: playlistName, undoing: undoing, redoing: redoing)
        }

        private init(token: Token, name: String, playlistId: String, playlistName: String, undoing: Action, redoing: Action) {
            self.token = token
            self.name = name
            self.playlistId = playlistId
            self.playlistName = playlistName
            self.undoing = undoing
            self.redoing = redoing
        }

        /// The same edit seen from the other side: what redoes it is what undoes it now.
        fileprivate var inverted: Step {
            Step(token: token, name: name, playlistId: playlistId, playlistName: playlistName, undoing: redoing, redoing: undoing)
        }
    }

    // MARK: - Registering

    /// Songs were appended to a playlist.
    static func registerAdd(
        playlistId: String,
        playlistName: String,
        songs: [Song],
        undoManager: UndoManager?,
        service: any PlaylistServiceProtocol,
        toastService: ToastService
    ) {
        guard !songs.isEmpty else { return }
        register(
            Step(
                name: String(localized: "Add to Playlist"),
                playlistId: playlistId,
                playlistName: playlistName,
                undoing: .removeAppended(songIds: songs.map(\.id)),
                redoing: .add(songs)
            ),
            undoManager: undoManager, service: service, toastService: toastService
        )
    }

    /// Songs were removed. `orderBefore` and `orderAfter` are the playlist's own order, as song ids.
    static func registerRemove(
        playlistId: String,
        playlistName: String,
        orderBefore: [String],
        orderAfter: [String],
        removed: [Song],
        undoManager: UndoManager?,
        service: any PlaylistServiceProtocol,
        toastService: ToastService
    ) {
        guard !removed.isEmpty else { return }
        register(
            Step(
                name: String(localized: "Remove from Playlist"),
                playlistId: playlistId,
                playlistName: playlistName,
                undoing: .write(order: orderBefore, restoring: removed),
                redoing: .write(order: orderAfter, restoring: [])
            ),
            undoManager: undoManager, service: service, toastService: toastService
        )
    }

    /// The playlist was reordered.
    static func registerReorder(
        playlistId: String,
        playlistName: String,
        orderBefore: [String],
        orderAfter: [String],
        undoManager: UndoManager?,
        service: any PlaylistServiceProtocol,
        toastService: ToastService
    ) {
        guard orderBefore != orderAfter else { return }
        register(
            Step(
                name: String(localized: "Reorder Playlist"),
                playlistId: playlistId,
                playlistName: playlistName,
                undoing: .reorder(order: orderBefore),
                redoing: .reorder(order: orderAfter)
            ),
            undoManager: undoManager, service: service, toastService: toastService
        )
    }

    // MARK: - Running

    private static func register(
        _ step: Step,
        undoManager: UndoManager?,
        service: any PlaylistServiceProtocol,
        toastService: ToastService
    ) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: step.token) { _ in
            MainActor.assumeIsolated {
                run(step, undoManager: undoManager, service: service, toastService: toastService)
            }
        }
        undoManager.setActionName(step.name)
    }

    /// The undo manager just invoked `step`. Registers its opposite synchronously, which the manager files
    /// as the redo (or, while redoing, as the undo again), then does the server work.
    private static func run(
        _ step: Step,
        undoManager: UndoManager,
        service: any PlaylistServiceProtocol,
        toastService: ToastService
    ) {
        let isUndo = undoManager.isUndoing
        register(step.inverted, undoManager: undoManager, service: service, toastService: toastService)
        lastTask = Task {
            let succeeded: Bool
            do {
                succeeded = try await perform(step.undoing, playlistId: step.playlistId, service: service)
            } catch {
                Logger.playlist.error("PlaylistUndo: \(isUndo ? "undo" : "redo") failed for playlist \(step.playlistId, privacy: .public): \(error)")
                succeeded = false
            }
            if succeeded {
                postPlaylistContentsChanged(playlistId: step.playlistId)
                toastService.showConfirmation(
                    isUndo ? String(localized: "Undo: \(step.name)") : String(localized: "Redo: \(step.name)"),
                    subtitle: step.playlistName
                )
            } else {
                // The opposite step registered above no longer matches the server.
                undoManager.removeAllActions(withTarget: step.token)
                toastService.showError(
                    isUndo
                        ? String(localized: "\(step.playlistName) changed, nothing was undone")
                        : String(localized: "\(step.playlistName) changed, nothing was redone")
                )
            }
        }
    }

    private static func perform(_ action: Action, playlistId: String, service: any PlaylistServiceProtocol) async throws -> Bool {
        switch action {
        case .add(let songs):
            try await service.addTracks(playlistId: playlistId, songs: songs)
            return true
        case .removeAppended(let songIds):
            return try await service.removeAppendedTracks(playlistId: playlistId, songIds: songIds)
        case .write(let order, let restoring):
            try await service.restoreTracks(playlistId: playlistId, orderedSongIds: order, restoredSongs: restoring)
            return true
        case .reorder(let order):
            try await service.reorderTracks(playlistId: playlistId, orderedSongIds: order)
            return true
        }
    }
}
