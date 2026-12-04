// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftUI

/// "Create Playlist from Song" for a song menu: asks the library agent to build a playlist around the song.
/// Absent unless the agent is set up and the music server is reachable. The work belongs to the app's
/// coordinator, not to this button, so it carries on after the menu closes.
struct CreatePlaylistFromSongButton: View {
    let song: DisplayableSong
    var showsIcon: Bool = true

    @Environment(\.appContainer) private var container

    var body: some View {
        if let container, container.libraryAgentService.isConfigured, container.serverState.isOnline {
            Button {
                container.playlistFromSong.start(songId: song.id, songTitle: song.title)
            } label: {
                if showsIcon {
                    Label("Create Playlist from Song", systemImage: "wand.and.stars")
                } else {
                    Text("Create Playlist from Song")
                }
            }
        }
    }
}
#endif
