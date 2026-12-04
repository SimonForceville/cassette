// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftUI

/// "Show in Playlists…" for a song menu: opens a sheet listing the playlists that contain the song.
/// Always enabled: offline, the sheet answers from the last saved index.
struct ShowInPlaylistsButton: View {
    let song: DisplayableSong
    var showsIcon: Bool = true

    @Environment(\.appContainer) private var container

    var body: some View {
        if let container {
            Button {
                container.showInPlaylists.present(song)
            } label: {
                if showsIcon {
                    Label("Show in Playlists…", systemImage: "list.bullet.rectangle")
                } else {
                    Text("Show in Playlists…")
                }
            }
        }
    }
}
#endif
