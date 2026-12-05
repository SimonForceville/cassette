// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// Renames a playlist and brings everything that shows its name along.
///
/// The server call alone left the old name in three places: the playlist list (it only reloaded
/// after a delete), the pin in the sidebar and on Home (a pin stores the name it was made with),
/// and, for a playlist the library agent made, the agent's books, where the list was still one of
/// its own short-lived suggestions. A rename is the user taking the playlist over, so the agent is
/// asked to keep it, exactly as for a playlist the user asked it to build.
@MainActor
enum PlaylistRenamer {
    /// Throws when the server refuses the rename; nothing else has changed then.
    static func rename(
        playlistId: String,
        to newName: String,
        playlistService: any PlaylistServiceProtocol,
        pinService: (any PinServiceProtocol)?,
        agent: LibraryAgentService?
    ) async throws {
        try await playlistService.renamePlaylist(id: playlistId, newName: newName)
        pinService?.updateDisplayName(itemType: .playlist, itemId: playlistId, newName: newName)
        postPlaylistRenamed(playlistId: playlistId)
        guard let agent, agent.isConfigured else { return }
        do {
            try await agent.keepPlaylist(id: playlistId)
        } catch LibraryAgentError.notFound {
            // Not one of the agent's playlists: nothing to keep.
        } catch {
            Logger.integrations.error("[AGENT] couldn't keep renamed playlist \(playlistId, privacy: .private): \(error.localizedDescription, privacy: .public)")
        }
    }

    static func rename(playlistId: String, to newName: String, container: AppContainer) async throws {
        try await rename(
            playlistId: playlistId,
            to: newName,
            playlistService: container.playlistService,
            pinService: container.pinService,
            agent: container.libraryAgentService
        )
    }
}
