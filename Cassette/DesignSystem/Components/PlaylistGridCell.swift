// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

/// Grid counterpart to the playlist row: a square cover, the name, the track count.
///
/// It carries the row's context menu and delete confirmation too — switching to the grid should
/// change how the screen looks, not what you can do on it.
struct PlaylistGridCell: View {
    let playlist: Playlist
    var zoomNamespace: Namespace.ID? = nil
    var onActionCompleted: (() -> Void)? = nil

    @Environment(\.appContainer) private var container
    #if os(macOS)
    @Environment(\.playlistSelection) private var playlistSelection
    @Environment(\.playlistFolderActions) private var folderActions
    #endif
    @Environment(ArtworkImageCache.self) private var artworkImageCache
    @State private var coverImage: PlatformImage?
    @State private var showDeleteConfirm = false
    /// Drives the delete dialog's "playlist only / + downloads" choice.
    @Query private var downloadedMatches: [DownloadedPlaylist]

    init(playlist: Playlist, zoomNamespace: Namespace.ID? = nil, onActionCompleted: (() -> Void)? = nil) {
        self.playlist = playlist
        self.zoomNamespace = zoomNamespace
        self.onActionCompleted = onActionCompleted
        let pid = playlist.id
        _downloadedMatches = Query(filter: #Predicate<DownloadedPlaylist> { $0.playlistId == pid })
    }

    var body: some View {
        withSelectionMenu(
            VStack(alignment: .leading, spacing: CassetteSpacing.s) {
                GeometryReader { geo in
                    PlaylistCoverThumbnail(
                        playlistId: playlist.id,
                        serverId: nil,
                        coverArtId: playlist.coverArt ?? playlist.id,
                        title: playlist.name,
                        size: geo.size.width
                    )
                }
                .aspectRatio(1, contentMode: .fit)
                .cassetteMatchedTransitionSource(id: playlist.id, in: zoomNamespace)

                Text(playlist.name)
                    .font(.cassetteCellTitle)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(PlaylistSubtitle.text(for: playlist))
                    .font(.cassetteCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: playlist.id) {
                coverImage = await artworkImageCache.load(coverArtId: playlist.coverArt ?? playlist.id)
            }
        )
        #if os(macOS)
        .songDropTarget(playlistId: playlist.id, playlistName: playlist.name, coverArtId: playlist.coverArt)
        #endif
        .deletePlaylistConfirmation(
            playlistName: playlist.name,
            isPresented: $showDeleteConfirm,
            hasDownloads: !downloadedMatches.isEmpty
        ) { purgeDownloads in
            Task {
                guard let container else { return }
                do {
                    try await container.playlistService.deletePlaylist(id: playlist.id, purgeDownloads: purgeDownloads)
                    onActionCompleted?()
                    container.toastService.showConfirmation("Playlist deleted")
                } catch {
                    Logger.playlist.error("[PLAYLIST] delete failed id=\(playlist.id, privacy: .public): \(error, privacy: .public)")
                    container.toastService.showError("Couldn't delete playlist. Please try again.")
                }
            }
        }
    }

    /// A right-click inside a multi-playlist selection acts on the whole selection (macOS);
    /// anywhere else it is this playlist's own menu.
    @ViewBuilder
    private func withSelectionMenu(_ content: some View) -> some View {
        #if os(macOS)
        if let playlistSelection, playlistSelection.isPartOfMultiSelection(playlist.id) {
            content.contextMenu { PlaylistSelectionMenu(context: playlistSelection, folders: folderActions) }
        } else {
            singlePlaylistMenu(content)
        }
        #else
        singlePlaylistMenu(content)
        #endif
    }

    /// The folder items of this playlist's own menu (macOS only: no screen sets the actions elsewhere).
    private var folderMenuItems: (() -> AnyView)? {
        #if os(macOS)
        guard let folderActions else { return nil }
        let id = playlist.id
        return { AnyView(PlaylistFolderMenuItems(ids: [id], actions: folderActions)) }
        #else
        return nil
        #endif
    }

    private func singlePlaylistMenu(_ content: some View) -> some View {
        content
            .collectionContextMenu(
                itemType: .playlist,
                itemId: playlist.id,
                displayName: playlist.name,
                displaySubtitle: "Playlist",
                coverArtId: playlist.coverArt,
                coverImage: coverImage,
                onDelete: { showDeleteConfirm = true },
                songLoader: { [container] in
                    guard let container else { return [] }
                    let detail = try await container.libraryService.playlist(id: playlist.id)
                    return (detail.entry ?? []).map { DisplayableSong(from: $0) }
                },
                additionalItems: folderMenuItems
            )
    }
}
