// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftData
import SwiftUI
import SwiftSonic

struct ArtistDetailMacOS: View {
    let artistId: String
    let artistName: String
    let coverArtId: String?
    var showBackButton: Bool = true

    init(artistId: String, artistName: String, coverArtId: String? = nil, showBackButton: Bool = true) {
        self.artistId = artistId
        self.artistName = artistName
        self.coverArtId = coverArtId
        self.showBackButton = showBackButton
        let pinnedId = "\(PinnedItemType.artist.rawValue):\(artistId)"
        _pinnedMatches = Query(filter: #Predicate<PinnedItem> { $0.id == pinnedId })
    }

    @Environment(\.appContainer) private var container
    @Environment(\.dismiss) private var dismiss
    /// Built while the first `body` runs, not in `.task`, so a revisit draws its cached content in the first frame.
    @State private var vmHolder = ViewModelHolder<ArtistDetailViewModel>()
    private var vm: ArtistDetailViewModel? {
        vmHolder.resolve {
            guard let c = container else { return nil }
            return ArtistDetailViewModel(
                artistId: artistId,
                artistName: artistName,
                libraryService: c.libraryService,
                downloadService: c.downloadService,
                recommendationService: c.recommendationService,
                imageResolver: c.externalArtistImageResolver,
                serverState: c.serverState
            )
        }
    }
    @State private var selectedOutOfLibraryArtist: SimilarArtistRecommendation?
    @State private var isGeneratingMix = false
    /// Observed rather than asked of PinService, so the toolbar pin flips the moment the
    /// sidebar's Pinned section changes — from here or from anywhere else.
    @Query private var pinnedMatches: [PinnedItem]
    private var isPinned: Bool { !pinnedMatches.isEmpty }
    /// Shared album ordering, persisted and reused by the global album list too.
    @AppStorage("cassette.albumSort") private var albumSort: AlbumSort = .recentlyAdded
    /// Discography layout: false = 2-row horizontal scroll (default), true = vertical grid.
    @AppStorage("cassette.artistAlbumsGrid") private var artistAlbumsGrid = false
    /// Albums or Songs under the biography, remembered across artists.
    @AppStorage("cassette.artistSection") private var section: ArtistPageSection = .albums
    /// The Songs table's ordering on artist pages (Title A–Z by default: the view is for finding a song).
    @AppStorage("cassette.artistSongSort") private var songSort: SongTableSort = .title
    /// The Songs table's optional columns, shared with the library's Songs screen.
    @AppStorage("cassette.songColumns") private var songColumnsStored = SongColumn.encode(SongColumn.defaultVisible)
    /// The Songs view's rows; made the first time it is shown.
    @State private var songsHolder = ViewModelHolder<ArtistSongsModel>()
    /// Selected song rows, as positions in the songs model's `songs`.
    @State private var selectedRows: Set<Int> = []

    private var effectiveCoverArtId: String? { vm?.artist?.coverArt ?? coverArtId }

    var body: some View {
        Group {
            if let vm {
                artistContent(vm)
            } else {
                LoadingStateView()
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar { artistToolbar }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .task {
            guard container != nil else { return }
            await vm?.loadAll(includeTopAndLikedSongs: false)
        }
        .sheet(item: $selectedOutOfLibraryArtist) { rec in
            OutOfLibraryArtistSheet(
                artist: rec,
                imageURL: vm?.outOfLibraryArtistImages[rec.id] ?? nil,
                providers: container?.externalProvidersStore.load() ?? []
            )
        }
    }

    @ViewBuilder
    private func artistContent(_ vm: ArtistDetailViewModel) -> some View {
        if section == .songs, let songs = songsModel {
            songsContent(vm, songs: songs)
        } else {
            albumsContent(vm)
        }
    }

    /// Biography — a 3-line skeleton while it loads, then the bio fades in (or collapses if none).
    @ViewBuilder
    private func biographySection(_ vm: ArtistDetailViewModel) -> some View {
        if vm.isLoadingArtistInfo {
            ArtistBioSkeleton()
                .padding(.horizontal, 32)
                .transition(.opacity)
        } else if let bio = vm.biography {
            ArtistBioView(bio: bio, lastFmURL: vm.lastFmURL)
                .padding(.horizontal, 32)
                .transition(.opacity)
        }
    }

    private func albumsContent(_ vm: ArtistDetailViewModel) -> some View {
        let albums = vm.artist?.album ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                heroSection(vm: vm)

                biographySection(vm)

                if !albums.isEmpty {
                    albumsGridSection(albums)
                }

                let similar = vm.similarArtists
                if vm.isLoadingSimilarArtists || !similar.isEmpty {
                    similarArtistsSection(vm: vm)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Cross-fade the skeleton into the bio smoothly when it resolves.
            .animation(.easeInOut(duration: 0.35), value: vm.isLoadingArtistInfo)
        }
        .refreshable { await vm.load() }
    }

    // MARK: - Albums grid

    /// Two fixed rows — the album grid scrolls horizontally (2×N).
    private var albumGridRows: [GridItem] {
        [GridItem(.fixed(230), spacing: 24),
         GridItem(.fixed(230), spacing: 24)]
    }

    private var albumGridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 24)]
    }

    @ViewBuilder
    private func albumsGridSection(_ albums: [AlbumID3]) -> some View {
        VStack(alignment: .leading, spacing: CassetteSpacing.s) {
            HStack {
                sectionPicker
                Spacer()
                AlbumSortMenu(sort: $albumSort)
                Button {
                    artistAlbumsGrid.toggle()
                } label: {
                    Image(systemName: artistAlbumsGrid ? "rectangle.grid.1x2" : "square.grid.2x2")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(artistAlbumsGrid ? "Horizontal view" : "Grid view")
            }
            .padding(.horizontal, 32)

            if artistAlbumsGrid {
                LazyVGrid(columns: albumGridColumns, spacing: 24) {
                    ForEach(albumSort.sorted(albums)) { album in
                        NavigationLink(value: HomeDestination.album(album)) {
                            AlbumGridCell(album: album)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 32)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHGrid(rows: albumGridRows, alignment: .top, spacing: 24) {
                        ForEach(albumSort.sorted(albums)) { album in
                            NavigationLink(value: HomeDestination.album(album)) {
                                AlbumGridCell(album: album)
                                    .frame(width: 180)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 32)
                }
            }
        }
        .padding(.bottom, 16)
    }

    // MARK: - Albums | Songs

    private var sectionPicker: some View {
        Picker("Show", selection: $section) {
            Text("Albums").tag(ArtistPageSection.albums)
            Text("Songs").tag(ArtistPageSection.songs)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Show the artist's albums, or all their songs in one list")
    }

    private var songsModel: ArtistSongsModel? {
        songsHolder.resolve {
            guard let c = container else { return nil }
            return ArtistSongsModel(
                libraryService: c.libraryService,
                downloadService: c.downloadService,
                toastService: c.toastService,
                serverState: c.serverState
            )
        }
    }

    // MARK: - Songs

    /// The page as one list, so the songs behave like every other song list (select, double-click
    /// to play, context menu, drag to a playlist) while the header and biography scroll with them.
    private func songsContent(_ vm: ArtistDetailViewModel, songs: ArtistSongsModel) -> some View {
        let rows = songs.songs
        let albums = vm.artist?.album ?? []
        return List(selection: $selectedRows) {
            VStack(alignment: .leading, spacing: 32) {
                heroSection(vm: vm)
                biographySection(vm)
                songsHeader(songs)
            }
            .animation(.easeInOut(duration: 0.35), value: vm.isLoadingArtistInfo)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            if rows.isEmpty {
                songsPlaceholder(vm, songs: songs)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else if let serverId = container?.serverState.activeServer?.id {
                Section {
                    ArtistSongRows(
                        songs: rows,
                        columnValues: songs.columns,
                        visibleColumns: visibleColumns,
                        serverId: serverId,
                        downloadingIds: songs.downloadingIds,
                        onTap: { play(rows, at: $0) },
                        onRate: { index, rating in Task { await songs.setRating(rating, at: index) } },
                        onDownload: { id in Task { await songs.downloadSong(id: id) } },
                        onRemoveDownload: { id in Task { await songs.removeDownload(id: id) } }
                    )
                    .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 24))
                } header: {
                    SongTableHeader(visible: visibleColumnsBinding, sort: $songSort)
                        .padding(.horizontal, 24)
                }
            }

            if vm.isLoadingSimilarArtists || !vm.similarArtists.isEmpty {
                similarArtistsSection(vm: vm)
                    .padding(.top, 24)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .songListSelection(
            songs: rows,
            selection: $selectedRows,
            onPlay: { play(rows, at: $0) },
            onDownload: { id in Task { await songs.downloadSong(id: id) } },
            onRemoveDownload: { id in Task { await songs.removeDownload(id: id) } }
        )
        .onChange(of: songs.listRevision) { selectedRows = [] }
        .onChange(of: songSort) { _, sort in songs.changeSort(sort) }
        // Starts once the discography is known, again when it changes (a reload found a new album).
        .task(id: SongsLoadKey(albumIds: albums.map(\.id), isOffline: vm.isOffline)) {
            guard !albums.isEmpty else { return }
            await songs.load(albums: albums, offlineSongs: vm.isOffline ? vm.offlineTracks : nil, sort: songSort)
        }
        .refreshable {
            await vm.load()
            await songs.load(albums: vm.artist?.album ?? [], offlineSongs: vm.isOffline ? vm.offlineTracks : nil,
                             sort: songSort, force: true)
        }
    }

    private func songsHeader(_ songs: ArtistSongsModel) -> some View {
        HStack(spacing: CassetteSpacing.s) {
            sectionPicker
            if !songs.songs.isEmpty {
                Text("\(songs.songs.count) songs")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            if songs.isLoading && !songs.songs.isEmpty {
                ProgressView().controlSize(.small)
            }
            Spacer()
        }
        .padding(.horizontal, 32)
    }

    @ViewBuilder
    private func songsPlaceholder(_ vm: ArtistDetailViewModel, songs: ArtistSongsModel) -> some View {
        Group {
            if let error = songs.error {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "Unable to Load Songs",
                    subtitle: LocalizedStringKey(error.displayMessage),
                    action: error.retryAction {
                        Task {
                            await songs.load(albums: vm.artist?.album ?? [], offlineSongs: nil, sort: songSort, force: true)
                        }
                    }
                )
            } else if (songs.hasLoaded && !songs.isLoading) || (vm.artist != nil && !vm.isLoading && (vm.artist?.album ?? []).isEmpty) {
                Text("No songs")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var visibleColumns: [SongColumn] { SongColumn.decode(songColumnsStored) }

    private var visibleColumnsBinding: Binding<[SongColumn]> {
        Binding(get: { visibleColumns }, set: { songColumnsStored = SongColumn.encode($0) })
    }

    private func play(_ songs: [DisplayableSong], at index: Int) {
        Task { try? await container?.playerService.play(tracks: songs, startIndex: index) }
    }

    // MARK: - Similar Artists

    @ViewBuilder
    private func similarArtistsSection(vm: ArtistDetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: CassetteSpacing.s) {
            Text("Similar Artists")
                .font(.cassetteSectionTitle)
                .padding(.horizontal, 32)

            if vm.isLoadingSimilarArtists {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: CassetteSpacing.m) {
                        ForEach(0..<8, id: \.self) { _ in
                            VStack(spacing: CassetteSpacing.xs) {
                                SkeletonBlock(width: 64, height: 64, cornerRadius: 32)
                                SkeletonBlock(width: 72, height: 10)
                            }
                            .frame(width: 80)
                        }
                    }
                    .padding(.horizontal, 32)
                }
                .allowsHitTesting(false)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: CassetteSpacing.m) {
                        ForEach(vm.similarArtists) { rec in
                            Group {
                                if rec.inLibrary {
                                    NavigationLink(value: HomeDestination.artist(ArtistID3(id: rec.id, name: rec.name))) {
                                        SimilarArtistCell(
                                            recommendation: rec,
                                            externalImageURL: vm.outOfLibraryArtistImages[rec.id] ?? nil,
                                            onOutOfLibraryTap: { selectedOutOfLibraryArtist = rec }
                                        )
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    SimilarArtistCell(
                                        recommendation: rec,
                                        externalImageURL: vm.outOfLibraryArtistImages[rec.id] ?? nil,
                                        onOutOfLibraryTap: { selectedOutOfLibraryArtist = rec }
                                    )
                                }
                            }
                            .frame(width: 80)
                        }
                    }
                    .padding(.horizontal, 32)
                }
            }
        }
        .padding(.bottom, 32)
    }

    // MARK: - Hero

    private func heroSection(vm: ArtistDetailViewModel) -> some View {
        HStack(alignment: .center, spacing: 32) {
            coverCircle
            heroMetadata(vm: vm)
        }
        .padding(32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: CassetteMacOSLayout.heroHeight)
    }

    private var coverCircle: some View {
        CoverArtView(
            id: effectiveCoverArtId ?? artistId,
            size: 480,
            placeholderSystemImage: "person.fill"
        )
        .frame(width: 240, height: 240)
        .clipShape(Circle())
        .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
    }

    private func heroMetadata(vm: ArtistDetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(vm.artist?.name ?? artistName)
                    .font(.system(size: 28, weight: .bold))
                    .lineLimit(2)

                let count = vm.artist?.albumCount ?? vm.artist?.album?.count
                if let count {
                    Text("\(count) albums")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            HStack(spacing: 12) {
                Button {
                    Task { await playAll(shuffle: false) }
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(Color.cassetteAccent)
                .disabled(vm.isPlayLoading || vm.artist?.album?.isEmpty ?? true)

                Button {
                    Task { await playAll(shuffle: true) }
                } label: {
                    Label("Shuffle", systemImage: "shuffle")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(vm.isPlayLoading || vm.artist?.album?.isEmpty ?? true)

                Button {
                    guard !isGeneratingMix else { return }
                    Task {
                        isGeneratingMix = true
                        await runInstantMix(from: .artist(id: artistId), using: container)
                        isGeneratingMix = false
                    }
                } label: {
                    if isGeneratingMix {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Instant Mix", systemImage: instantMixSymbol)
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(vm.artist?.album?.isEmpty ?? true || isGeneratingMix)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: 240)
    }

    // MARK: - Play all

    private func playAll(shuffle: Bool) async {
        guard let c = container else { return }
        vm?.isPlayLoading = true
        defer { vm?.isPlayLoading = false }
        do {
            let tracks = try await c.libraryService.fetchAllTracks(forArtistID: artistId)
            if shuffle {
                try await c.playerService.playShuffled(tracks: tracks)
            } else {
                try await c.playerService.play(tracks: tracks, startIndex: 0)
            }
        } catch CassetteError.artistTracksUnavailable {
            c.toastService.showError("Unable to load artist tracks. Please check your connection and try again.")
        } catch {
            c.toastService.showError("Playback failed. Please try again.")
        }
    }

    // MARK: - Toolbar

    private func togglePin() {
        guard let c = container else { return }
        if isPinned {
            c.pinService.unpin(itemType: .artist, itemId: artistId)
            return
        }
        guard let serverId = c.serverState.activeServer?.id else { return }
        do {
            try c.pinService.pin(
                itemType: .artist,
                itemId: artistId,
                displayName: vm?.artist?.name ?? artistName,
                displaySubtitle: String(localized: "Artist"),
                coverArtId: effectiveCoverArtId,
                serverId: serverId
            )
            c.toastService.showConfirmation(String(localized: "Pinned to Home"))
        } catch {
            c.toastService.showError(error.localizedDescription)
        }
    }

    @ToolbarContentBuilder
    private var artistToolbar: some ToolbarContent {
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

        ToolbarItem(placement: .primaryAction) {
            Button {
                togglePin()
            } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .cassetteGlassButton(size: 28)
            }
            .buttonStyle(.borderless)
            .help(isPinned ? "Unpin from Home" : "Pin to Home")
        }
        .cassetteSharedBackgroundVisibility(.hidden)
    }
}
/// What the area under an artist's biography shows. String-backed for `@AppStorage`.
enum ArtistPageSection: String {
    case albums, songs
}

/// When the Songs view must read the albums again.
private struct SongsLoadKey: Equatable {
    let albumIds: [String]
    let isOffline: Bool
}
#endif
