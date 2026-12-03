// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftUI
import Synchronization

/// Playlists dragged from the Playlists screen, to pin them by dropping on Home in the sidebar.
/// The pasteboard carries `cassette-playlist:<id>` lines; the name and cover a pin needs are
/// looked up here, as with `SongDrag`.
nonisolated enum PlaylistDrag {
    struct Info: Sendable {
        let id: String
        let name: String
        let coverArtId: String?
    }

    static let prefix = "cassette-playlist:"
    private static let registry = Mutex<[String: Info]>([:])

    /// One provider for the whole drag: dragging a selected playlist drags the selection.
    static func itemProvider(for playlists: [Info]) -> NSItemProvider {
        registry.withLock { registry in
            if registry.count > 2_000 { registry.removeAll() }
            for info in playlists { registry[info.id] = info }
        }
        let text = playlists.map { prefix + $0.id }.joined(separator: "\n")
        return NSItemProvider(object: text as NSString)
    }

    static func playlists(from items: [String]) -> [Info] {
        let ids = items
            .flatMap { $0.split(separator: "\n") }
            .compactMap { line in line.hasPrefix(prefix) ? String(line.dropFirst(prefix.count)) : nil }
        return registry.withLock { registry in ids.compactMap { registry[$0] } }
    }
}

extension View {
    /// Pins playlists dropped here (the sidebar's Home row).
    func playlistPinDropTarget() -> some View {
        modifier(PlaylistPinDropTarget())
    }
}

private struct PlaylistPinDropTarget: ViewModifier {
    @Environment(\.appContainer) private var container
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: String.self) { items, _ in
                let playlists = PlaylistDrag.playlists(from: items)
                guard !playlists.isEmpty else { return false }
                return pin(playlists)
            } isTargeted: { isTargeted = $0 }
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
    }

    private func pin(_ playlists: [PlaylistDrag.Info]) -> Bool {
        guard let container, let serverId = container.serverState.activeServer?.id else { return false }
        var pinned = 0
        for playlist in playlists {
            do {
                try container.pinService.pin(
                    itemType: .playlist,
                    itemId: playlist.id,
                    displayName: playlist.name,
                    displaySubtitle: "Playlist",
                    coverArtId: playlist.coverArtId,
                    serverId: serverId
                )
                pinned += 1
            } catch {
                // The pin limit: stop at the first refusal and say why.
                container.toastService.showError(error.localizedDescription)
                break
            }
        }
        if pinned > 0 {
            container.toastService.showConfirmation(String(localized: "Pinned to Home"))
        }
        return pinned > 0
    }
}
#endif
