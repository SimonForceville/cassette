// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

/// Library-wide "All Songs" list. Pages the whole library (search3's empty-query wildcard) with a live
/// progress count, sorts off-main, and shows a Play/Shuffle-all header, a persisted sort control, and an
/// A–Z jump bar when sorted by title.
struct SongsListView: View {
    @Environment(\.appContainer) private var container
    @State private var viewModel: SongsListViewModel?
    /// Persisted ordering: any column of the table, either direction (Title A–Z by default). The
    /// sort menu offers the four classic orderings of it.
    @AppStorage("cassette.songTableSort") private var songSort: SongTableSort = .title
    /// The table's optional columns (macOS), comma-separated.
    @AppStorage("cassette.songColumns") private var songColumnsStored = SongColumn.encode(SongColumn.defaultVisible)
    /// Genre / Artist / Album browser above the table (macOS).
    @AppStorage("cassette.songBrowserVisible") private var showsBrowser = false
    @State private var showDownloadWarning = false
    /// Selected rows, as positions in `displaySongs` (macOS only; iOS lists are not selectable).
    @State private var selectedRows: Set<Int> = []
    /// Count quoted by the warning — captured at tap time so the dialog can't show a stale number.
    @State private var downloadWarningCount = 0
    #if os(macOS)
    @State private var tableController = SongTableController()
    /// Songs picked for "Add to Playlist…" from the table's context menu.
    @State private var batchToAdd: SongBatch?
    #endif

    var body: some View {
        Group {
            if let vm = viewModel {
                content(vm)
            } else {
                LoadingStateView()
            }
        }
        #if os(iOS)
        .cassetteContentWidth()
        #endif
        .navigationTitle("Songs")
        .toolbar {
            #if os(macOS)
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $showsBrowser) {
                    Label("Column Browser", systemImage: "rectangle.split.3x1")
                }
                .help(Text("Browse by genre, artist and album (⌘B)"))
                .keyboardShortcut("b", modifiers: .command)
            }
            #endif
            ToolbarItem(placement: .primaryAction) {
                SongSortMenu(sort: Binding(
                    get: { songSort.menuSort ?? .title },
                    set: { songSort = SongTableSort($0) }
                ))
            }
        }
        .task(id: container?.serverState.libraryLoadKey) {
            guard let container else { return }
            if viewModel == nil {
                viewModel = SongsListViewModel(
                    libraryService: container.libraryService,
                    downloadService: container.downloadService,
                    toastService: container.toastService,
                    serverState: container.serverState,
                    cache: container.songsLibraryCache,
                    artworkCache: container.artworkImageCache
                )
            }
            #if os(macOS)
            await viewModel?.setBrowserVisible(showsBrowser)
            #endif
            guard container.serverState.isOnline else { return }
            await viewModel?.load(sort: songSort)
        }
        .onChange(of: songSort) { _, newSort in
            Task { await viewModel?.changeSort(newSort) }
        }
        #if os(macOS)
        .onChange(of: showsBrowser) { _, visible in
            Task { await viewModel?.setBrowserVisible(visible) }
        }
        #endif
    }

    @ViewBuilder
    private func content(_ vm: SongsListViewModel) -> some View {
        if vm.isLoading && vm.displaySongs.isEmpty {
            loadingProgress(vm)
        } else if container?.serverState.isOnline == false && vm.displaySongs.isEmpty {
            EmptyStateView(
                systemImage: "wifi.slash",
                title: "You're Offline",
                subtitle: "Connect to your server to browse all songs."
            )
        } else if let error = vm.error, vm.displaySongs.isEmpty {
            EmptyStateView(
                systemImage: "exclamationmark.triangle",
                title: "Unable to Load Songs",
                subtitle: LocalizedStringKey(error.displayMessage),
                action: error.retryAction { Task { await vm.load(sort: songSort, force: true) } }
            )
        } else if vm.displaySongs.isEmpty {
            EmptyStateView(
                systemImage: "music.note",
                title: "No Songs",
                subtitle: "Your library appears to be empty."
            )
        } else {
            #if os(macOS)
            VStack(spacing: 0) {
                if showsBrowser {
                    SongBrowserView(
                        columns: vm.browser,
                        selection: vm.browserSelection,
                        onSelect: { selection in Task { await vm.selectInBrowser(selection) } }
                    )
                    .frame(height: 200)
                    Divider()
                }
                songTable(vm)
            }
            #else
            songList(vm)
            #endif
        }
    }

    /// Live count while the library pages in — so a large library shows progress, not a frozen spinner.
    private func loadingProgress(_ vm: SongsListViewModel) -> some View {
        VStack(spacing: CassetteSpacing.m) {
            ProgressView()
            Text(vm.loadedCount == 0 ? "Loading songs…" : "\(vm.loadedCount.formatted()) songs loaded…")
                .font(.cassetteBody)
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .animation(.easeInOut, value: vm.loadedCount)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    #if !os(macOS)
    private func songList(_ vm: SongsListViewModel) -> some View {
        let songs = vm.displaySongs
        return ScrollViewReader { proxy in
            List {
                listNotices(vm)
                playShuffleHeader(vm, songs)
                // The rows' @Query is keyed on the server id, so they wait for the active server
                // rather than being built against a placeholder that matches nothing.
                if let serverId = container?.serverState.activeServer?.id {
                    SongsListRows(
                        songs: songs,
                        serverId: serverId,
                        albumCoverIds: vm.albumCoverIds,
                        downloadingIds: vm.downloadingIds,
                        onTap: { play(songs, at: $0) },
                        onDownload: { id in Task { await vm.downloadSong(id: id) } },
                        onRemoveDownload: { id in Task { await vm.removeDownload(id: id) } }
                    )
                }
            }
            .listStyle(.plain)
            .miniPlayerBottomMargin()
            // A new ordering starts at its top, not wherever the old one was scrolled to.
            .onChange(of: songSort) { proxy.scrollTo(Self.topRowId, anchor: .top) }
            .refreshable { await vm.load(sort: songSort, force: true) }
            .bulkDownloadConfirmation(trackCount: downloadWarningCount, isPresented: $showDownloadWarning) {
                Task { await vm.downloadAll() }
            }
            .safeAreaInset(edge: .trailing, spacing: 0) {
                jumpBar(vm, songs) { index in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(index, anchor: .top)
                    }
                }
            }
        }
    }
    #endif

    #if os(macOS)
    /// The library in a native table (see `SongTableView`): only the rows on screen exist. The
    /// Play/Shuffle header and the column header stay above it.
    private func songTable(_ vm: SongsListViewModel) -> some View {
        let songs = vm.displaySongs
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: CassetteSpacing.xs) {
                listNotices(vm)
                playShuffleHeader(vm, songs)
            }
            .padding(.horizontal, CassetteSpacing.m)
            SongTableHeader(visible: visibleColumnsBinding, sort: $songSort)
                .padding(.leading, SongTableMetrics.leadingInset)
                .padding(.trailing, SongTableMetrics.scrollerInset)
            Divider()
            // The rows' @Query is keyed on the server id, so they wait for the active server
            // rather than being built against a placeholder that matches nothing.
            if let serverId = container?.serverState.activeServer?.id {
                SongsTable(
                    songs: songs,
                    revision: vm.listRevision,
                    columnValues: vm.displayColumns,
                    visibleColumns: visibleColumns,
                    serverId: serverId,
                    albumCoverIds: vm.albumCoverIds,
                    downloadingIds: vm.downloadingIds,
                    selection: $selectedRows,
                    controller: tableController,
                    onPlay: { play(songs, at: $0) },
                    onPlaySongs: { picked in
                        Task { try? await container?.playerService.play(tracks: picked, startIndex: 0) }
                    },
                    onRate: { index, rating in Task { await vm.setRating(rating, at: index) } },
                    onDownload: { id in Task { await vm.downloadSong(id: id) } },
                    onRemoveDownload: { id in Task { await vm.removeDownload(id: id) } },
                    onAddToPlaylist: { batchToAdd = SongBatch(songs: $0) }
                )
            } else {
                Spacer()
            }
        }
        // Rows are selected by position; once the list under them changes (a refresh landed,
        // the sort moved) those positions name other songs.
        .onChange(of: vm.listRevision) { selectedRows = [] }
        // A new ordering starts at its top, not wherever the old one was scrolled to.
        .onChange(of: songSort) { tableController.scroll(toRow: 0) }
        .bulkDownloadConfirmation(trackCount: downloadWarningCount, isPresented: $showDownloadWarning) {
            Task { await vm.downloadAll() }
        }
        .sheet(item: $batchToAdd) { batch in
            AddToPlaylistSheet(songs: batch.songs)
        }
        .safeAreaInset(edge: .trailing, spacing: 0) {
            jumpBar(vm, songs) { tableController.scroll(toRow: $0) }
        }
    }
    #endif

    /// Notes above the songs while the library is still arriving, or was cut short.
    @ViewBuilder
    private func listNotices(_ vm: SongsListViewModel) -> some View {
        if vm.didTruncate {
            Text("Showing the first \(vm.displaySongs.count.formatted()) songs.")
                .font(.cassetteCaption)
                .foregroundStyle(.secondary)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
        if vm.isLoadingMore {
            // Only the first page is in so far; the rest is still arriving.
            HStack(spacing: CassetteSpacing.s) {
                ProgressView().controlSize(.small)
                Text("\(vm.loadedCount.formatted()) songs loaded…")
                    .font(.cassetteCaption)
                    .foregroundStyle(.secondary)
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
    }

    /// The A–Z jump bar; only when sorted by title, where the letters mean something.
    @ViewBuilder
    private func jumpBar(_ vm: SongsListViewModel, _ songs: [DisplayableSong], scrollTo: @escaping (Int) -> Void) -> some View {
        if songSort == .title && songs.count >= 20 {
            // Letters and targets come precomputed from the view model: scanning the whole
            // library here ran on every render of a list that can hold 200k songs.
            AlphabetJumpBar(
                availableLetters: Set(vm.titleLetterIndex.keys),
                onLetterTap: { letter in
                    if let index = vm.titleLetterIndex[letter] { scrollTo(index) }
                }
            )
            .padding(.trailing, 4)
        }
    }

    /// Play and Shuffle as two equal capsules, the list's own header rather than a copy of the
    /// album and playlist ones: those take their colours from a cover, and this list has none.
    /// Download-all keeps its icon-only button at the end, in the same accent tint.
    private static let topRowId = "songs-list-top"

    @ViewBuilder
    private func playShuffleHeader(_ vm: SongsListViewModel, _ songs: [DisplayableSong]) -> some View {
        HStack(spacing: CassetteSpacing.m) {
            Button {
                HapticFeedback.medium.trigger()
                Task {
                    guard !songs.isEmpty else { return }
                    try? await container?.playerService.play(tracks: songs, startIndex: 0)
                }
            } label: {
                Label("Play", systemImage: "play.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.cassetteCellTitle)
                    // White on the accent fill — `.borderedProminent` would pick its own foreground.
                    .foregroundStyle(Color.cassetteAccentText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, CassetteSpacing.xs)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Color.cassetteAccent)
            .disabled(songs.isEmpty || vm.isDownloadingAll)

            Button {
                HapticFeedback.medium.trigger()
                Task {
                    guard !songs.isEmpty else { return }
                    let idx = Int.random(in: 0..<songs.count)
                    try? await container?.playerService.play(tracks: songs, startIndex: idx)
                    if container?.playerState.isShuffled != true {
                        await container?.playerService.toggleShuffle()
                    }
                }
            } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .labelStyle(.titleAndIcon)
                    .font(.cassetteCellTitle)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, CassetteSpacing.xs)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(Color.cassetteAccent)
            .disabled(songs.isEmpty)

            downloadAllButton(vm)
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .padding(.vertical, CassetteSpacing.s)
        // The list's top, for scrolling back to it when the ordering changes. Only this row has
        // an explicit id (see the note on the song rows).
        .id(Self.topRowId)

        // Progress is counted by a @Query keyed on the server id, so it can only be shown once
        // the active server is known.
        if vm.isDownloadingAll, let serverId = container?.serverState.activeServer?.id {
            DownloadProgressView(
                songs: songs,
                total: songs.count,
                serverId: serverId,
                secondaryColor: .secondary
            )
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
    }

    /// Icon-only "download everything in this list", tinted like the Shuffle capsule next to it:
    /// `arrow.down.circle` when nothing is local and `.dotted` once some of the list is. The
    /// album and playlist views offer a third, destructive state (a trash button wiping the
    /// album's downloads); deleting the whole library from a list header is not the same
    /// affordance, so here a fully-downloaded list simply disables the button.
    /// Icon-only means the accessibility label is all VoiceOver has to go on.
    private func downloadAllButton(_ vm: SongsListViewModel) -> some View {
        Button {
            Task {
                // Re-count against disk on tap: the warning must quote what will actually be
                // fetched, not a number cached at load time.
                let remaining = await vm.refreshPendingDownloadCount()
                guard remaining > 0 else { return }
                if remaining > BulkDownload.confirmationThreshold {
                    downloadWarningCount = remaining
                    showDownloadWarning = true
                } else {
                    await vm.downloadAll()
                }
            }
        } label: {
            Image(systemName: vm.pendingDownloadCount < vm.displaySongs.count
                  ? "arrow.down.circle.dotted"
                  : "arrow.down.circle")
                .font(.cassetteCellTitle)
                // Swapped for a spinner in place, so the row doesn't resize mid-batch.
                .opacity(vm.isDownloadingAll ? 0 : 1)
                .overlay { if vm.isDownloadingAll { ProgressView().controlSize(.small) } }
                .padding(.vertical, CassetteSpacing.xs)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .tint(Color.cassetteAccent)
        .disabled(vm.pendingDownloadCount == 0 || vm.isDownloadingAll)
        .accessibilityLabel(vm.isDownloadingAll ? Text("Downloading all songs") : Text("Download all songs"))
    }

    #if os(macOS)
    private var visibleColumns: [SongColumn] { SongColumn.decode(songColumnsStored) }

    private var visibleColumnsBinding: Binding<[SongColumn]> {
        Binding(get: { visibleColumns }, set: { songColumnsStored = SongColumn.encode($0) })
    }
    #endif

    private func play(_ songs: [DisplayableSong], at index: Int) {
        Task {
            do {
                try await container?.playerService.play(tracks: songs, startIndex: index)
            } catch {
                Logger.player.error("[PLAYBACK] play failed: \(error, privacy: .public)")
            }
        }
    }
}

// MARK: - Live download indicator rows

/// The list's rows, split out so a single `@Query` on `DownloadedTrack` drives every row's
/// downloaded state live. This is the mechanism the album and playlist detail views use; like
/// the playlist one — and unlike the album's, which can key on an album id — a flat library
/// list has nothing to filter on but the server.
#if !os(macOS)
private struct SongsListRows: View {
    let songs: [DisplayableSong]
    /// Album id → the album's cover id; rows of an album show its cover rather than their own.
    let albumCoverIds: [String: String]
    let downloadingIds: Set<String>
    let onTap: (Int) -> Void
    let onDownload: (String) -> Void
    let onRemoveDownload: (String) -> Void

    @Query private var downloadedTracks: [DownloadedTrack]
    @Query private var allFavorites: [FavoriteRecord]

    private var favoriteSongIds: Set<String> {
        Set(allFavorites.map(\.id))
    }

    init(
        songs: [DisplayableSong],
        serverId: UUID,
        albumCoverIds: [String: String],
        downloadingIds: Set<String>,
        onTap: @escaping (Int) -> Void,
        onDownload: @escaping (String) -> Void,
        onRemoveDownload: @escaping (String) -> Void
    ) {
        self.songs = songs
        self.albumCoverIds = albumCoverIds
        self.downloadingIds = downloadingIds
        self.onTap = onTap
        self.onDownload = onDownload
        self.onRemoveDownload = onRemoveDownload
        let sid = serverId
        _downloadedTracks = Query(filter: #Predicate<DownloadedTrack> { $0.serverId == sid })
    }

    var body: some View {
        // Both sets are built once per body evaluation rather than inside the row closure: this
        // list can hold the whole library, and rebuilding them per row would make it quadratic.
        let downloadedSongIds = Set(downloadedTracks.map(\.songId))
        let favoriteIds = favoriteSongIds
        // Identified by position, not by `Array(songs.enumerated())`: that copied every song into
        // a new array on each render, for a list that can hold the whole library. The positions
        // are also what the A–Z jump bar scrolls to.
        ForEach(songs.indices, id: \.self) { index in
            let song = songs[index]
            let liveDownloaded = downloadedSongIds.contains(song.id)
            let isDownloading = downloadingIds.contains(song.id)
            row(song: song, index: index, liveDownloaded: liveDownloaded, isDownloading: isDownloading, isFavorite: favoriteIds.contains("song:\(song.id)"))
            .selectableSongRowTaggedByForEach(index: index, song: song) { onTap(index) }
            .songSwipeActions(
                song: song.withDownloaded(liveDownloaded),
                onDownload: (liveDownloaded || isDownloading) ? nil : { onDownload(song.id) }
            )
            // No `.id()` on the row: an explicit identity on every List row makes SwiftUI resolve
            // all of them up front instead of lazily, which a 100k+ song library does not survive.
            // The ForEach identity above is what `scrollTo` targets.
        }
    }

    private func row(song: DisplayableSong, index: Int, liveDownloaded: Bool, isDownloading: Bool, isFavorite: Bool) -> some View {
        SongRow(
            song: song.withDownloaded(liveDownloaded),
            index: index + 1,
            showCoverArt: true,
            isFavorite: isFavorite,
            onDownload: (liveDownloaded || isDownloading) ? nil : { onDownload(song.id) },
            onRemoveDownload: liveDownloaded ? { onRemoveDownload(song.id) } : nil,
            isDownloading: isDownloading,
            coverArtOverride: song.albumId.flatMap { albumCoverIds[$0] }
        )
    }
}
#endif

#if os(macOS)
/// The table's live data: one `@Query` on `DownloadedTrack` and one on favourites drive every
/// row's downloaded and favourite state, as in the album and playlist views.
private struct SongsTable: View {
    let songs: [DisplayableSong]
    let revision: Int
    let columnValues: [SongColumnValues]
    let visibleColumns: [SongColumn]
    let albumCoverIds: [String: String]
    let downloadingIds: Set<String>
    @Binding var selection: Set<Int>
    let controller: SongTableController
    let onPlay: (Int) -> Void
    let onPlaySongs: ([DisplayableSong]) -> Void
    let onRate: (Int, Int) -> Void
    let onDownload: (String) -> Void
    let onRemoveDownload: (String) -> Void
    let onAddToPlaylist: ([DisplayableSong]) -> Void

    @Query private var downloadedTracks: [DownloadedTrack]
    @Query private var allFavorites: [FavoriteRecord]

    init(
        songs: [DisplayableSong],
        revision: Int,
        columnValues: [SongColumnValues],
        visibleColumns: [SongColumn],
        serverId: UUID,
        albumCoverIds: [String: String],
        downloadingIds: Set<String>,
        selection: Binding<Set<Int>>,
        controller: SongTableController,
        onPlay: @escaping (Int) -> Void,
        onPlaySongs: @escaping ([DisplayableSong]) -> Void,
        onRate: @escaping (Int, Int) -> Void,
        onDownload: @escaping (String) -> Void,
        onRemoveDownload: @escaping (String) -> Void,
        onAddToPlaylist: @escaping ([DisplayableSong]) -> Void
    ) {
        self.songs = songs
        self.revision = revision
        self.columnValues = columnValues
        self.visibleColumns = visibleColumns
        self.albumCoverIds = albumCoverIds
        self.downloadingIds = downloadingIds
        _selection = selection
        self.controller = controller
        self.onPlay = onPlay
        self.onPlaySongs = onPlaySongs
        self.onRate = onRate
        self.onDownload = onDownload
        self.onRemoveDownload = onRemoveDownload
        self.onAddToPlaylist = onAddToPlaylist
        let sid = serverId
        _downloadedTracks = Query(filter: #Predicate<DownloadedTrack> { $0.serverId == sid })
    }

    var body: some View {
        SongTableView(
            songs: songs,
            revision: revision,
            columnValues: columnValues,
            visibleColumns: visibleColumns,
            albumCoverIds: albumCoverIds,
            downloadedIds: Set(downloadedTracks.map(\.songId)),
            downloadingIds: downloadingIds,
            favoriteIds: Set(allFavorites.map(\.id)),
            selection: $selection,
            controller: controller,
            onPlay: onPlay,
            onPlaySongs: onPlaySongs,
            onRate: onRate,
            onDownload: onDownload,
            onRemoveDownload: onRemoveDownload,
            onAddToPlaylist: onAddToPlaylist
        )
    }
}
#endif
