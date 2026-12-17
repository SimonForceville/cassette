// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftUI

struct AlbumDetailMacOS: View {
    let albumId: String
    let albumName: String
    let coverArtId: String?
    var showBackButton: Bool = true

    init(albumId: String, albumName: String, coverArtId: String? = nil, showBackButton: Bool = true) {
        self.albumId = albumId
        self.albumName = albumName
        self.coverArtId = coverArtId
        self.showBackButton = showBackButton
    }

    @Environment(\.appContainer) private var container
    @Environment(\.dismiss) private var dismiss
    /// Built while the first `body` runs, not in `.task`, so a revisit draws its cached content in the first frame.
    @State private var vmHolder = ViewModelHolder<AlbumDetailViewModel>()
    private var vm: AlbumDetailViewModel? {
        vmHolder.resolve {
            guard let c = container else { return nil }
            return AlbumDetailViewModel(
                albumId: albumId,
                libraryService: c.libraryService,
                downloadService: c.downloadService,
                toastService: c.toastService,
                serverState: c.serverState
            )
        }
    }
    @State private var songToAddToPlaylist: DisplayableSong?
    /// Selected rows, as positions in `vm.songs`.
    @State private var selectedRows: Set<Int> = []
    /// "Complete Album" (library agent); made on the first click of its toolbar button.
    @State private var completion: AlbumCompletionModel?

    var body: some View {
        Group {
            if let vm {
                albumContent(vm)
            } else {
                LoadingStateView()
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar { albumToolbar }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .task(id: container?.serverState.isOnline) {
            guard container != nil else { return }
            await vm?.load()
        }
    }

    private func albumContent(_ vm: AlbumDetailViewModel) -> some View {
        let songs = vm.songs
        return VStack(spacing: 0) {
            DetailHeroView(
                coverArtId: vm.coverArtId ?? coverArtId,
                title: vm.albumName.isEmpty ? albumName : vm.albumName,
                primaryLine: vm.artistName,
                secondaryLine: secondaryLine(vm: vm),
                primaryAction: {
                    Task { try? await container?.playerService.play(tracks: songs, startIndex: 0) }
                },
                secondaryAction: {
                    Task {
                        try? await container?.playerService.playShuffled(tracks: songs)
                    }
                }
            )
            .frame(maxWidth: .infinity)

            if let completion, completion.isOpen {
                AlbumCompletionPanel(model: completion) {
                    // The added songs: on this page when they joined this album, and in the list.
                    Task {
                        await vm.load()
                        await completion.open()
                    }
                }
            }

            List(selection: $selectedRows) {
                if vm.isLoading && songs.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else if songs.isEmpty, let error = vm.error {
                    EmptyStateView(
                        systemImage: "exclamationmark.triangle",
                        title: "Unable to Load Album",
                        subtitle: LocalizedStringKey(error.displayMessage),
                        action: error.retryAction { Task { await vm.load() } }
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                } else if let serverId = container?.serverState.activeServer?.id {
                    AlbumSongRows(
                        songs: songs,
                        albumId: albumId,
                        serverId: serverId,
                        downloadingIds: vm.downloadingIds,
                        onTap: { index in
                            Task { try? await container?.playerService.play(tracks: songs, startIndex: index) }
                        },
                        onDownload: (vm.isOffline || vm.isDownloadingAlbum) ? nil : { songId in
                            Task { await vm.downloadSong(id: songId) }
                        },
                        onRemoveDownload: { songId in
                            Task { try? await container?.downloadService.remove(songId: songId, serverId: serverId) }
                        },
                        onAddToPlaylist: { song in songToAddToPlaylist = song }
                    )
                } else {
                    // No active server yet — the rows' @Query predicates are keyed on its id.
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .songListSelection(
                songs: songs,
                selection: $selectedRows,
                onPlay: { index in
                    Task { try? await container?.playerService.play(tracks: songs, startIndex: index) }
                },
                onDownload: (vm.isOffline || vm.isDownloadingAlbum) ? nil : { songId in
                    Task { await vm.downloadSong(id: songId) }
                },
                onRemoveDownload: { songId in
                    guard let serverId = container?.serverState.activeServer?.id else { return }
                    Task { try? await container?.downloadService.remove(songId: songId, serverId: serverId) }
                }
            )
            .refreshable { await vm.load() }
            .sheet(item: $songToAddToPlaylist) { song in
                AddToPlaylistSheet(song: song)
            }
        }
    }

    private func secondaryLine(vm: AlbumDetailViewModel) -> String? {
        var parts: [String] = []
        if let year = vm.year { parts.append(String(year)) }
        if let genre = vm.genre { parts.append(genre) }
        let count = vm.songCount > 0 ? vm.songCount : vm.songs.count
        if count > 0 { parts.append(String(localized: "\(count) tracks")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Complete Album": only with a library agent set up, and online. Opens the panel that shows
    /// which tracks of the full release are missing; a second click closes it.
    private var canCompleteAlbum: Bool {
        guard let c = container else { return false }
        return c.libraryAgentService.isConfigured && c.serverState.isOnline && vm?.isOffline != true
    }

    @ViewBuilder
    private var completeAlbumButton: some View {
        if let c = container {
            Button {
                let model = completion ?? AlbumCompletionModel(
                    albumId: albumId,
                    agent: c.libraryAgentService,
                    tracker: c.acquisitionTracker
                )
                completion = model
                if model.isOpen {
                    model.close()
                } else {
                    Task { await model.open() }
                }
            } label: {
                Image(systemName: "rectangle.stack.badge.plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .cassetteGlassButton(size: 28)
            }
            .buttonStyle(.borderless)
            .help("Complete Album: see the tracks you're missing and have \(c.libraryAgentService.displayName) fetch them")
        }
    }

    @ToolbarContentBuilder
    private var albumToolbar: some ToolbarContent {
        if showBackButton {
            ToolbarItem(placement: .navigation) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .cassetteGlassButton(size: 28)
                }
                .buttonStyle(.borderless)
                .help("Back")
            }
            .cassetteSharedBackgroundVisibility(.hidden)
        }

        if canCompleteAlbum {
            ToolbarItem(placement: .primaryAction) {
                completeAlbumButton
            }
            .cassetteSharedBackgroundVisibility(.hidden)
        }

        ToolbarItem(placement: .primaryAction) {
            if vm?.isDownloadingAlbum == true {
                Button {
                    Task { await vm?.cancelAlbumDownload() }
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .cassetteGlassButton(size: 28)
                }
                .buttonStyle(.borderless)
                .help("Cancel Download")
            } else {
                // Same three states as the playlist screen. The album screen used to offer "download"
                // whatever was already here, so a part-downloaded album re-fetched every track.
                switch LocalCopyState(songs: vm?.songs ?? []) {
                case .complete:
                    Button {
                    } label: {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .cassetteGlassButton(size: 28)
                    }
                    .buttonStyle(.borderless)
                    .disabled(true)
                    .help("Album Downloaded")
                case .partial:
                    Button {
                        Task { await vm?.downloadMissingTracks() }
                    } label: {
                        Image(systemName: "arrow.down.circle.dotted")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .cassetteGlassButton(size: 28)
                    }
                    .buttonStyle(.borderless)
                    .disabled(vm?.isOffline == true || container?.serverState.isOnline != true)
                    .help("Download Missing Tracks")
                case .none:
                    Button {
                        Task { await vm?.downloadAlbum() }
                    } label: {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .cassetteGlassButton(size: 28)
                    }
                    .buttonStyle(.borderless)
                    .disabled(vm?.isOffline == true || container?.serverState.isOnline != true)
                    .help("Download Album")
                }
            }
        }
        .cassetteSharedBackgroundVisibility(.hidden)
    }
}
#endif
