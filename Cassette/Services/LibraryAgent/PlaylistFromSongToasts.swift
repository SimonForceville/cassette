// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

extension ToastService {
    /// Says what happened to a playlist being built from a song. `agentName` is the user's name for
    /// their library agent.
    func show(_ event: PlaylistFromSongEvent, agentName: String) {
        switch event {
        case .started(let songTitle):
            show(String(localized: "\(agentName) is building a playlist from \(songTitle)…"), style: .info, duration: 4.0)
        case .created(let playlistId, let name):
            showConfirmation(
                String(localized: "Created \(name)"),
                action: .navigateToPlaylist(id: playlistId, name: name, coverArtId: nil)
            )
        case .stillWorking:
            show(String(localized: "\(agentName) is still working on the playlist. It will show up in Playlists when it's done."), style: .info, duration: 5.0)
        case .failed(let message):
            showError(message)
        }
    }
}
