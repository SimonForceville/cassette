// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// "Show in Playlists…" for a song menu: opens a sheet listing the playlists that contain the song.
/// Always enabled: offline, the sheet answers from the last saved index.
///
/// By default it goes through the app-wide presenter (the sheet every screen's menus share). A
/// surface presented over that sheet's host — the full player — passes `present` to show its own.
struct ShowInPlaylistsButton: View {
    let song: DisplayableSong
    var showsIcon: Bool = true
    var present: ((DisplayableSong) -> Void)? = nil

    @Environment(\.appContainer) private var container

    var body: some View {
        if let container {
            Button {
                if let present {
                    present(song)
                } else {
                    container.showInPlaylists.present(song)
                }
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
