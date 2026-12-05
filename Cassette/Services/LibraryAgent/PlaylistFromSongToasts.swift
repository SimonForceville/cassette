// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

extension ToastService {
    /// Says what happened to a playlist the agent is building. `agentName` is the user's name for
    /// their library agent.
    func show(_ event: PlaylistFromSongEvent, agentName: String) {
        switch event {
        case .started(let songTitle):
            show(String(localized: "\(agentName) is building a playlist from \(songTitle)…"), style: .info, duration: 4.0)
        case .startedFromPrompt:
            show(String(localized: "\(agentName) is building your playlist…"), style: .info, duration: 4.0)
        case .created(let playlistId, let name, let note):
            showConfirmation(
                String(localized: "Created \(name)"),
                subtitle: note,
                action: .navigateToPlaylist(id: playlistId, name: name, coverArtId: nil)
            )
        case .stillWorking:
            show(String(localized: "\(agentName) is still working on the playlist. It will show up in Playlists when it's done."), style: .info, duration: 5.0)
        case .failed(let message):
            showError(message)
        }
    }
}
