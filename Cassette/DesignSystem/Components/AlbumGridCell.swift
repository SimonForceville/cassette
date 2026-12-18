// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic

/// Adaptive grid cell for album browse surfaces.
/// Displays a square cover art, album name, and artist name.
struct AlbumGridCell: View {
    let album: AlbumID3
    var zoomSourceId: String? = nil
    var zoomNamespace: Namespace.ID? = nil

    @Environment(\.appContainer) private var container
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: CassetteSpacing.s) {
            GeometryReader { geo in
                // Always the grid tier. Derived from the width, any macOS cell over 240pt (most
                // window sizes) asked for hero: 1200 px covers, 6x the pixels to download, have
                // the server resize and decode, and only ~20 of them fit in RAM. 600 px already
                // covers a 300pt cell at @2x and a 180pt cell at @3x.
                CoverArtView(id: album.coverArt ?? album.id, size: Int(geo.size.width * 2), tier: .grid)
                    .frame(width: geo.size.width, height: geo.size.width)
                    .cassetteCoverStyle(cornerRadius: CassetteCornerRadius.standard)
            }
            .aspectRatio(1, contentMode: .fit)
            .cassetteMatchedTransitionSource(id: zoomSourceId, in: zoomNamespace)
            #if os(macOS)
            .scaleEffect(isHovered ? 1.03 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: isHovered)
            .onHover { isHovered = $0 }
            #endif

            Text(album.name)
                .font(.cassetteCellTitle)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let artist = album.artist {
                Text(artist)
                    .font(.cassetteCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lazyCollectionContextMenu(
            itemType: .album,
            itemId: album.id,
            displayName: album.name,
            displaySubtitle: album.artist ?? "",
            coverArtId: album.coverArt,
            favoriteType: .album,
            songLoader: {
                guard let c = container else { return [] }
                let loaded = try await c.libraryService.album(id: album.id)
                return (loaded.song ?? []).map { DisplayableSong(from: $0, isDownloaded: false) }
            }
        )
    }
}
