// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import OSLog

/// Standard track cell for album and playlist detail screens.
///
/// - `showCoverArt`: show a 44pt thumbnail (useful in playlist context where tracks
///   may come from different albums). Default `false` for album tracks.
struct SongRow: View {
    let song: DisplayableSong
    let index: Int
    var showCoverArt: Bool = false
    /// Show the artist as the subtitle. Default true; pass false where the artist is implied (e.g. the artist
    /// detail page) so the row isn't redundant.
    var showArtist: Bool = true
    var isFavorite: Bool = false
    var titleColor: Color = .primary
    var secondaryColor: Color = .secondary
    let onDownload: (() -> Void)?
    let onRemoveDownload: (() -> Void)?
    var isDownloading: Bool = false
    var onRemoveFromPlaylist: (() -> Void)? = nil
    var onAddToPlaylist: ((DisplayableSong) -> Void)? = nil
    /// The cover to show instead of the track's own (the Songs list passes the album's).
    var coverArtOverride: String? = nil
    #if os(macOS)
    /// The Songs table's optional columns; nil everywhere else.
    var columns: SongRowColumns? = nil
    #endif

    @Environment(\.appContainer) private var container
    @Environment(ArtworkImageCache.self) private var artworkImageCache
    @Environment(\.cassettePlayingAccent) private var playingAccent
    @State private var coverImage: PlatformImage?
    #if os(macOS)
    @State private var isHovered = false
    @Environment(\.selectableListSelection) private var selectableListSelection
    @Environment(\.pushHomeDestination) private var pushHomeDestination
    private var songNavigation: SongNavigation { SongNavigation(push: pushHomeDestination) }
    #endif

    init(song: DisplayableSong, index: Int, showCoverArt: Bool = false, showArtist: Bool = true, isFavorite: Bool = false, titleColor: Color = .primary, secondaryColor: Color = .secondary, onDownload: (() -> Void)? = nil, onRemoveDownload: (() -> Void)? = nil, isDownloading: Bool = false, onRemoveFromPlaylist: (() -> Void)? = nil, onAddToPlaylist: ((DisplayableSong) -> Void)? = nil, coverArtOverride: String? = nil) {
        self.song = song
        self.coverArtOverride = coverArtOverride
        self.index = index
        self.showCoverArt = showCoverArt
        self.showArtist = showArtist
        self.isFavorite = isFavorite
        self.titleColor = titleColor
        self.secondaryColor = secondaryColor
        self.onDownload = onDownload
        self.onRemoveDownload = onRemoveDownload
        self.isDownloading = isDownloading
        self.onRemoveFromPlaylist = onRemoveFromPlaylist
        self.onAddToPlaylist = onAddToPlaylist
    }

    #if os(macOS)
    /// A row of the Songs table, with its optional columns.
    init(song: DisplayableSong, index: Int, isFavorite: Bool, columns: SongRowColumns, coverArtOverride: String? = nil, onDownload: (() -> Void)?, onRemoveDownload: (() -> Void)?, isDownloading: Bool) {
        self.init(song: song, index: index, showCoverArt: true, isFavorite: isFavorite, onDownload: onDownload, onRemoveDownload: onRemoveDownload, isDownloading: isDownloading)
        self.columns = columns
        self.coverArtOverride = coverArtOverride
    }
    #endif

    private var isCurrentTrack: Bool { container?.playerState.currentTrack?.id == song.id }
    private var isPlaying: Bool { container?.playerState.playbackState == .playing }

    private var rowContent: some View {
        HStack(spacing: CassetteSpacing.s) {
            if showCoverArt {
                CoverArtCard(id: coverArtOverride ?? song.coverArtId ?? song.id, size: 44)
                    .overlay {
                        // Now-playing equalizer over the thumbnail (with a scrim) for the current track —
                        // restores the playing cue lost when rows switched to album thumbnails (showCoverArt).
                        if isCurrentTrack {
                            ZStack {
                                Color.black.opacity(0.45)
                                NowPlayingBarsIndicator(isPlaying: isPlaying)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: CassetteCornerRadius.standard))
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if isFavorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(playingAccent)
                                .padding(3)
                        }
                    }
            } else {
                ZStack {
                    if isCurrentTrack {
                        NowPlayingBarsIndicator(isPlaying: isPlaying)
                    } else {
                        Text("\(song.trackNumber ?? index)")
                            #if os(macOS)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            #else
                            .font(.cassetteCaption)
                            .foregroundStyle(secondaryColor.opacity(0.6))
                            #endif
                            .opacity(isFavorite ? 0 : 1)
                        if isFavorite {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(playingAccent)
                                .accessibilityLabel("Favorite")
                        }
                    }
                }
                .frame(width: 28, alignment: .trailing)
                .monospacedDigit()
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    #if os(macOS)
                    .font(.system(size: 14, weight: .regular))
                    #else
                    .font(.cassetteCellTitle)
                    #endif
                    .foregroundStyle(isCurrentTrack ? playingAccent : titleColor)
                    .lineLimit(1)
                if showArtist, let artist = song.artist {
                    #if os(macOS)
                    if song.artistId != nil {
                        ArtistLinkText(name: artist) { songNavigation.goToArtist(of: song) }
                    } else {
                        Text(artist)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    #else
                    Text(artist)
                        .font(.cassetteCaption)
                        .foregroundStyle(secondaryColor)
                        .lineLimit(1)
                    #endif
                }
            }

            Spacer(minLength: 0)

            #if os(macOS)
            if let columns {
                SongColumnCells(columns: columns, isHovered: isHovered)
            }
            #endif

            HStack(spacing: CassetteSpacing.s) {
                if song.isDownloaded {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.cassetteCaption)
                        .foregroundStyle(secondaryColor.opacity(0.6))
                } else if isDownloading {
                    ProgressView()
                        .scaleEffect(0.7)
                        .frame(width: 16, height: 16)
                }
                if song.duration > 0 {
                    Text(Duration.seconds(song.duration).formatted(.time(pattern: .minuteSecond)))
                        #if os(macOS)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        #else
                        .font(.cassetteCaption)
                        .foregroundStyle(secondaryColor.opacity(0.6))
                        #endif
                        .monospacedDigit()
                }
            }
            #if os(macOS)
            .frame(width: columns == nil ? nil : SongTableLayout.trailingWidth, alignment: .trailing)
            #endif
        }
        .padding(.vertical, CassetteSpacing.s)
        #if os(macOS)
        .padding(.trailing, CassetteSpacing.s)
        #endif
        .contentShape(Rectangle())
        #if os(macOS)
        .background(isHovered ? Color.primary.opacity(0.06) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        #endif
        #if !os(macOS)
        // Only the iOS context-menu preview shows this image; macOS menus have no preview, and
        // loading it anyway was a second cover task for every row a long list scrolls past.
        .task(id: song.id) {
            coverImage = await artworkImageCache.load(coverArtId: coverArtOverride ?? song.coverArtId ?? song.id)
        }
        #endif
        #if os(macOS)
        .onAppear { PerfProbe.contentAppeared() }
        #endif
    }

    var body: some View {
        #if os(macOS)
        // Inside a selectable list the list owns the menu, so it can act on every selected row.
        if selectableListSelection != nil {
            rowContent
        } else {
            rowContentWithMenu
        }
        #else
        rowContentWithMenu
        #endif
    }

    private var rowContentWithMenu: some View {
        rowContent
            .contextMenu {
                SongContextMenuItems(
                    song: song,
                    isFavorite: isFavorite,
                    isDownloading: isDownloading,
                    onDownload: onDownload,
                    onRemoveDownload: onRemoveDownload,
                    onRemoveFromPlaylist: onRemoveFromPlaylist,
                    onAddToPlaylist: onAddToPlaylist,
                    showsGoToArtist: showArtist
                )
            } preview: {
                SongContextPreview(coverImage: coverImage, song: song)
            }
    }
}

/// The single-song menu: a row's own context menu, and the menu a selectable list shows when
/// one row is selected. Kept in one place so the two never drift apart.
struct SongContextMenuItems: View {
    let song: DisplayableSong
    var isFavorite: Bool = false
    var isDownloading: Bool = false
    var onDownload: (() -> Void)? = nil
    var onRemoveDownload: (() -> Void)? = nil
    var onRemoveFromPlaylist: (() -> Void)? = nil
    var onAddToPlaylist: ((DisplayableSong) -> Void)? = nil
    /// Offer "Go to Artist" (macOS). Pass false on the artist's own page, where it would go nowhere new.
    var showsGoToArtist: Bool = true

    @Environment(\.appContainer) private var container
    #if os(macOS)
    @Environment(\.pushHomeDestination) private var pushHomeDestination
    #endif

    private var isOnline: Bool { container?.serverState.isOnline == true }

    var body: some View {
        Button {
            Task {
                do {
                    try await container?.playerService.play(tracks: [song], startIndex: 0)
                } catch {
                    Logger.player.error("[PLAYBACK] play failed: \(error, privacy: .public)")
                }
            }
        } label: {
            Label("Play", systemImage: "play.fill")
        }

        Button {
            Task { await container?.playerService.playNext(song) }
        } label: {
            Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }

        Button {
            Task { await container?.playerService.addToQueue(song) }
        } label: {
            Label("Add to Queue", systemImage: "text.append")
        }

        Button {
            startInstantMix(from: .song(id: song.id), using: container, startingWith: song)
        } label: {
            Label("Instant Mix", systemImage: instantMixSymbol)
        }

        #if os(macOS)
        CreatePlaylistFromSongButton(song: song)

        let navigation = SongNavigation(push: pushHomeDestination)
        let canGoToArtist = showsGoToArtist && song.artistId != nil
        if canGoToArtist || song.albumId != nil {
            Divider()
            if canGoToArtist {
                Button {
                    navigation.goToArtist(of: song)
                } label: {
                    Label("Go to Artist", systemImage: "music.mic")
                }
            }
            if song.albumId != nil {
                Button {
                    navigation.goToAlbum(of: song)
                } label: {
                    Label("Go to Album", systemImage: "square.stack")
                }
            }
        }
        #endif

        Divider()

        SongShareButton(song: song)

        Divider()

        Button {
            onAddToPlaylist?(song)
        } label: {
            Label("Add to Playlist...", systemImage: "music.note.list")
        }
        .disabled(!isOnline)

        #if os(macOS)
        ShowInPlaylistsButton(song: song)
        #endif

        if let action = onRemoveFromPlaylist {
            Divider()
            Button(role: .destructive, action: action) {
                Label("Remove from Playlist", systemImage: "minus.circle")
            }
        }

        if !song.isDownloaded && !isDownloading, let action = onDownload {
            Button(action: action) {
                Label("Download", systemImage: "arrow.down.circle")
            }
        }

        if song.isDownloaded, let action = onRemoveDownload {
            Button(role: .destructive, action: action) {
                Label("Remove Download", systemImage: "trash")
            }
        }

        Divider()

        Button {
            let fav = isFavorite
            Task {
                if fav {
                    try? await container?.favoritesService.unstar(itemType: .song, itemId: song.id)
                } else {
                    try? await container?.favoritesService.star(itemType: .song, itemId: song.id)
                }
            }
        } label: {
            Label(
                isFavorite ? "Remove from Favorites" : "Add to Favorites",
                systemImage: isFavorite ? "star.slash" : "star"
            )
        }
        .disabled(!isOnline)
    }
}

#if os(macOS)
/// Navigation from a song to its artist or album, shared by the row's artist link and the context menu.
///
/// Pushes onto the current section's stack when one is provided (so Back returns to the list), and
/// otherwise falls back to the app-wide notification, which jumps to Home and pushes there.
struct SongNavigation {
    let push: PushHomeDestinationAction?

    func goToArtist(of song: DisplayableSong) {
        guard let artistId = song.artistId else { return }
        let name = song.artist ?? ""
        if let push {
            push(.artistById(id: artistId, name: name, coverArtId: song.coverArtId))
        } else {
            postNavigateToArtist(track: song)
        }
    }

    func goToAlbum(of song: DisplayableSong) {
        guard let albumId = song.albumId else { return }
        if let push {
            push(.albumById(id: albumId, name: song.albumName ?? "", subtitle: "", coverArtId: song.coverArtId, hasZoomSource: false))
        } else {
            postNavigateToAlbum(track: song)
        }
    }
}

/// The artist subtitle as a link: underlined only while hovered, pointing-hand cursor, one click navigates.
/// Sized to its text, so a click elsewhere on the row still reaches the row (selection / play).
private struct ArtistLinkText: View {
    let name: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Text(name)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .underline(isHovered)
            .lineLimit(1)
            .onHover { isHovered = $0 }
            .pointerStyle(.link)
            .onTapGesture(perform: action)
            .accessibilityAddTraits(.isLink)
            .songTableClickTarget()
    }
}
#endif
