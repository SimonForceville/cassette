// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftUI
import SwiftData
import SwiftSonic

struct RootViewMacOS: View {
    @Environment(\.appContainer) private var container
    @Query(sort: \PinnedItem.sortOrder) private var pinnedItems: [PinnedItem]
    // Local mutable copy for native sidebar drag-to-reorder; synced from @Query on count changes.
    @State private var localPinnedItems: [PinnedItem] = []
    @State private var selection: SidebarDestination? = .section(.home)
    @State private var searchQuery: String = ""
    @FocusState private var isSearchFocused: Bool
    @State private var isShowingFullPlayer = false
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var navigationPath = NavigationPath()
    @AppStorage(SidebarSection.hiddenSectionsKey) private var hiddenSectionsRaw = ""

    private var hiddenSections: Set<SidebarSection> { SidebarSection.decodeHidden(hiddenSectionsRaw) }
    /// Where the sidebar ends, so the player strip can put the server row under the sidebar and
    /// the player under the content.
    @State private var sidebarMaxX: CGFloat = 0
    /// Gives the detail column a browser-style Forward; see `NavigationHistory`.
    @State private var history = NavigationHistory()

    var body: some View {
        presentations(commandHandlers(navigationHandlers(mainContent)))
    }

    /// The sheet any song menu opens through `AppContainer.showInPlaylists`.
    private func presentations(_ content: some View) -> some View {
        content.modifier(ShowInPlaylistsPresentation(presenter: container?.showInPlaylists) { playlist in
            withAnimation { isShowingFullPlayer = false }
            navigationPath.append(HomeDestination.playlistById(id: playlist.id, name: playlist.name, coverArtId: playlist.coverArt, hasZoomSource: false))
        })
    }

    private var mainContent: some View {
        ZStack {
            MainWindowConfigurator(isFullPlayerVisible: isShowingFullPlayer)
                .frame(width: 0, height: 0)

            // The player is docked in a strip under the whole split view, not inside the detail
            // column: a NavigationSplitView takes over a NavigationStack in its detail column, and
            // a pushed page replaced everything wrapped around the stack, bar included. Outside
            // the split view, every page — root or pushed — ends above the strip, so nothing
            // scrolls under the bar or fades. The server row sits in the strip's sidebar part,
            // so both share one top line.
            VStack(spacing: 0) {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebarContent
                        // Measured on the sidebar, which stays put: a modifier on the detail
                        // column's stack lands on its root page, which slides away on a push.
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: {
                            sidebarMaxX = $0
                        }
                } detail: {
                    detailContent
                }
                .navigationSplitViewStyle(.balanced)
                .searchable(text: $searchQuery, placement: .sidebar)
                .searchSuggestions { RecentSearchSuggestions(query: searchQuery) }
                .searchFocused($isSearchFocused)
                .onSubmit(of: .search) {
                    guard let serverId = container?.serverState.activeServer?.id.uuidString else { return }
                    container?.recentSearches.record(searchQuery, serverId: serverId)
                }
                .onChange(of: isSearchFocused) { _, focused in
                    // Builds the fuzzy index before the first letter is typed.
                    guard focused, let provider = container?.librarySearchIndexProvider else { return }
                    Task { _ = await provider.load() }
                }

                playerStrip
            }

            if isShowingFullPlayer {
                FullPlayerExpandedView(isPresented: $isShowingFullPlayer)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                    .zIndex(1)
                    .toolbar(.hidden, for: .windowToolbar)
            }
        }
        .frame(minWidth: 1100, minHeight: 500)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .onAppear {
            SpaceBarPlayPause.installIfNeeded()
            TextEditingKeyPassthrough.installIfNeeded()
        }
        .onChange(of: selection) { _, _ in
            if isShowingFullPlayer { withAnimation { isShowingFullPlayer = false } }
        }
        .onChange(of: hiddenSectionsRaw) { _, _ in
            // The section on screen was just hidden in Settings: don't leave the detail showing
            // a page the sidebar no longer lists.
            if case .section(let section) = selection, hiddenSections.contains(section) {
                selection = .section(.home)
            }
        }
    }

    /// Back / Forward for the detail column, and the bookkeeping behind Forward. Its own chain
    /// for the same type-checker reason as `commandHandlers`.
    private func navigationHandlers(_ content: some View) -> some View {
        content
            .onAppear {
                MouseBackForward.installIfNeeded()
                PerfProbe.installIfNeeded()
            }
            .onChange(of: navigationPath.count) { old, new in
                if new > old { PerfProbe.navigationStarted("page") }
                history.pathCountChanged(from: old, to: new)
            }
            .onChange(of: selection) { _, new in
                PerfProbe.navigationStarted("section \(String(describing: new))")
                history.selectionChanged()
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteNavigateBack)) { _ in
                guard !isShowingFullPlayer, !navigationPath.isEmpty else { return }
                navigationPath.removeLast()
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteNavigateForward)) { _ in
                guard !isShowingFullPlayer, let destination = history.takeForward() else { return }
                navigationPath.append(destination)
            }
    }

    /// Split out of `body`: with every command handler inline, the chain grew past what the
    /// type checker will solve in reasonable time.
    private func commandHandlers(_ content: some View) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .cassetteTogglePlayPause)) { _ in
                Task { await handleTogglePlayPause() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteSkipNext)) { _ in
                Task { try? await container?.playerService.skipToNext() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteSkipPrevious)) { _ in
                Task { try? await container?.playerService.skipToPrevious() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteSeekBackward)) { _ in
                Task { await seekRelative(-Self.seekStep) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteSeekForward)) { _ in
                Task { await seekRelative(Self.seekStep) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteFocusSearch)) { _ in
                isSearchFocused = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteToggleShuffle)) { _ in
                Task { await container?.playerService.toggleShuffle() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteToggleFavorite)) { _ in
                Task { await toggleCurrentTrackFavorite() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteToggleRepeat)) { _ in
                Task {
                    guard let container else { return }
                    await container.playerService.setRepeatMode(container.playerState.repeatMode.next)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteOpenFullPlayer)) { _ in
                withAnimation { isShowingFullPlayer = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteOpenFullPlayerLyrics)) { _ in
                withAnimation { isShowingFullPlayer = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteSelectAlbums)) { _ in
                selection = .section(.albums)
            }
            // The three navigate-to handlers push onto the stack on screen, whatever the section, the way a row's
            // own Go to Album does. They used to switch to Home in the same update, and the push was lost when
            // the section had a page pushed: the user landed on Home's root instead.
            .onReceive(NotificationCenter.default.publisher(for: .cassetteNavigateToAlbum)) { note in
                guard let id   = note.userInfo?["albumId"]   as? String,
                      let name = note.userInfo?["albumName"]  as? String else { return }
                let coverArtId = note.userInfo?["coverArtId"] as? String
                withAnimation { isShowingFullPlayer = false }
                navigationPath.append(HomeDestination.albumById(id: id, name: name, subtitle: "", coverArtId: coverArtId, hasZoomSource: false))
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteNavigateToArtist)) { note in
                guard let id   = note.userInfo?["artistId"]   as? String,
                      let name = note.userInfo?["artistName"]  as? String else { return }
                let coverArtId = note.userInfo?["coverArtId"] as? String
                withAnimation { isShowingFullPlayer = false }
                navigationPath.append(HomeDestination.artistById(id: id, name: name, coverArtId: coverArtId))
            }
            .onReceive(NotificationCenter.default.publisher(for: .cassetteNavigateToPlaylist)) { note in
                guard let id   = note.userInfo?["playlistId"] as? String,
                      let name = note.userInfo?["name"]       as? String else { return }
                let coverArtId = note.userInfo?["coverArtId"] as? String
                withAnimation { isShowingFullPlayer = false }
                navigationPath.append(HomeDestination.playlistById(id: id, name: name, coverArtId: coverArtId, hasZoomSource: false))
            }
    }

    // MARK: - Playback

    /// How far the Skip Back / Skip Forward menu commands move.
    private static let seekStep: TimeInterval = 10

    /// Relative seek built on the existing absolute `seek(to:)` — the one chokepoint every
    /// seek caller already goes through. It refuses live streams and non-finite targets on
    /// its own but does not clamp, so the bounds are applied here.
    private func seekRelative(_ delta: TimeInterval) async {
        guard let container else { return }
        let state = container.playerState
        guard state.currentTrack != nil, !state.isLiveStream else { return }
        let duration = state.duration
        guard duration > 0 else { return }
        let target = min(max(state.position + delta, 0), duration)
        await container.playerService.seek(to: target)
    }

    /// The Playback menu's ⌘L. Lives here because the root view is always mounted, where the
    /// player surfaces come and go — and it tells them afterwards rather than letting each one
    /// guess when its own copy of the flag went stale.
    private func toggleCurrentTrackFavorite() async {
        guard let container, let track = container.playerState.currentTrack else { return }
        let isFavorite = container.favoritesService.isFavorite(itemType: .song, itemId: track.id)
        do {
            if isFavorite {
                try await container.favoritesService.unstar(itemType: .song, itemId: track.id)
            } else {
                try await container.favoritesService.star(itemType: .song, itemId: track.id)
            }
            NotificationCenter.default.post(name: .cassetteFavoriteDidChange, object: nil)
        } catch {
            container.toastService.showError(String(localized: "Couldn't update favorites. Please try again."))
        }
    }

    private func handleTogglePlayPause() async {
        guard let container else { return }
        if container.playerState.playbackState == .playing {
            await container.playerService.pause()
        } else {
            await container.playerService.resume()
        }
    }

    // MARK: - Sidebar

    @ViewBuilder
    private var sidebarContent: some View {
        List(selection: $selection) {
            Section {
                // Dropping a playlist dragged from the Playlists screen here pins it.
                sidebarRow(.home)
                    .playlistPinDropTarget()
                sidebarRow(.radio)
                sidebarRow(.freshReleases)
                sidebarRow(.wrapped)
            }

            // Kept even when every library row is hidden: the folder scope picker lives here.
            Section("Library") {
                // Renders nothing unless the server exposes more than one library.
                MusicFolderScopePicker()
                sidebarRow(.albums)
                sidebarRow(.artists)
                sidebarRow(.songs)
                sidebarRow(.playlists)
                sidebarRow(.favorites)
                sidebarRow(.downloads)
            }

            if !localPinnedItems.isEmpty {
                Section("Pinned") {
                    ForEach(localPinnedItems) { item in
                        pinnedRow(item)
                            .tag(SidebarDestination.pinned(item.id))
                    }
                    .onMove { source, destination in
                        // Native macOS List reorder; persist through the same PinService path as the iOS
                        // grid (writes sortOrder + saves) so pinned order is one source of truth across platforms.
                        localPinnedItems.move(fromOffsets: source, toOffset: destination)
                        container?.pinService.reorder(items: localPinnedItems)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .onAppear { localPinnedItems = pinnedItems }
        .onChange(of: pinnedItems.count) { _, _ in localPinnedItems = pinnedItems }
    }

    @ViewBuilder
    private func sidebarRow(_ section: SidebarSection) -> some View {
        if !hiddenSections.contains(section) {
            Label(section.displayLabel, systemImage: section.systemImage)
                .tag(SidebarDestination.section(section))
        }
    }

    private static func pinnedPlaceholderSymbol(for item: PinnedItem) -> String {
        switch PinnedItemType(rawValue: item.itemType) {
        case .album: "square.stack"
        case .artist: "music.mic"
        case .playlist, .none: "music.note.list"
        }
    }

    @ViewBuilder
    private func pinnedRow(_ item: PinnedItem) -> some View {
        Label {
            Text(item.displayName)
        } icon: {
            let placeholder = Self.pinnedPlaceholderSymbol(for: item)
            if let coverArtId = item.coverArtId {
                // Artists are round everywhere else in the app, so their pin is too.
                let isArtist = item.itemType == PinnedItemType.artist.rawValue
                CoverArtView(
                    id: coverArtId,
                    size: 22,
                    cornerRadius: isArtist ? 11 : 3,
                    placeholderSystemImage: placeholder
                )
                .frame(width: 22, height: 22)
            } else {
                Image(systemName: placeholder)
            }
        }
        .modifier(PinnedPlaylistDropTarget(item: item))
        .contextMenu {
            Button {
                selection = .pinned(item.id)
            } label: {
                Label("Open", systemImage: "arrow.up.right")
            }

            Divider()

            Button(role: .destructive) {
                if let type = PinnedItemType(rawValue: item.itemType) {
                    container?.pinService.unpin(itemType: type, itemId: item.itemId)
                }
            } label: {
                Label("Unpin", systemImage: "pin.slash")
            }
        }
    }

    @ViewBuilder
    private var userFooter: some View {
        if let server = container?.serverState.activeServer {
            HStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(server.displayName)
                        .font(.callout)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Text(server.username)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
        }
    }

    /// The bottom strip: the server row under the sidebar, the player under the content, one
    /// hairline across both.
    private var playerStrip: some View {
        HStack(spacing: 0) {
            if columnVisibility != .detailOnly, sidebarMaxX > 0 {
                userFooter
                    .frame(width: sidebarMaxX, alignment: .leading)
            }
            BottomPlayerBar(onArtworkTap: { withAnimation { isShowingFullPlayer = true } })
        }
        .frame(height: CassetteMacOSLayout.playerBarHeight)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detailContent: some View {
        NavigationStack(path: $navigationPath) {
            Group {
                if !searchQuery.isEmpty {
                    SearchView(searchQuery: $searchQuery, path: $navigationPath)
                } else {
                    detailView(for: selection ?? .section(.home))
                }
            }
            .navigationDestination(for: HomeDestination.self) { destination in
                homeDestinationView(for: destination)
                    // Records this screen by depth so Back can hand it to Forward.
                    .onAppear {
                        history.screenAppeared(depth: navigationPath.count, destination: destination)
                    }
            }
        }
        // On the stack itself, not its root view, so the screens pushed onto it get it too.
        .environment(\.pushHomeDestination, PushHomeDestinationAction { navigationPath.append($0) })
    }

    @ViewBuilder
    private func homeDestinationView(for destination: HomeDestination) -> some View {
        switch destination {
        case .album(let album):
            AlbumDetailMacOS(albumId: album.id, albumName: album.name, coverArtId: album.coverArt)
        case .artist(let artist):
            ArtistDetailMacOS(artistId: artist.id, artistName: artist.name, coverArtId: artist.coverArt)
        case .playlist(let playlist):
            PlaylistDetailMacOS(playlistId: playlist.id, name: playlist.name, coverArtId: playlist.coverArt)
        case .downloadedAlbum(let display):
            AlbumDetailMacOS(albumId: display.albumId, albumName: display.name, coverArtId: display.coverArtId)
        case .albumById(let id, let name, _, let coverArtId, _):
            AlbumDetailMacOS(albumId: id, albumName: name, coverArtId: coverArtId)
        case .playlistById(let id, let name, let coverArtId, _):
            PlaylistDetailMacOS(playlistId: id, name: name, coverArtId: coverArtId)
        case .offlineAlbum(let album):
            AlbumDetailMacOS(albumId: album.albumId, albumName: album.albumName, coverArtId: album.coverArtId)
        case .offlineArtist(let artist):
            OfflineArtistAlbumsView(artist: artist)
        case .artistById(let id, let name, let coverArtId):
            ArtistDetailMacOS(artistId: id, artistName: name, coverArtId: coverArtId)
        case .artistBestOf(let id, let name, let coverArtId):
            ArtistBestOfView(artistId: id, artistName: name, coverArtId: coverArtId)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func detailView(for destination: SidebarDestination) -> some View {
        switch destination {
        case .section(let section):
            sectionView(for: section)
        case .pinned(let id):
            pinnedDetail(for: id)
                .id(id)
        }
    }

    @ViewBuilder
    private func sectionView(for section: SidebarSection) -> some View {
        switch section {
        case .home:          HomeView()
        case .radio:         RadioListView()
        case .freshReleases: FreshReleasesSidebarView()
        case .wrapped:       WrappedView()
        case .albums:    AlbumsListView()
        case .artists:   ArtistsListMacOS()
        case .songs:     SongsListView()
        case .playlists: PlaylistListView()
        case .favorites: FavoritesView()
        case .downloads: DownloadedView()
        }
    }

    @ViewBuilder
    private func pinnedDetail(for id: String) -> some View {
        if let item = pinnedItems.first(where: { $0.id == id }) {
            switch PinnedItemType(rawValue: item.itemType) {
            case .album:
                AlbumDetailMacOS(
                    albumId: item.itemId,
                    albumName: item.displayName,
                    coverArtId: item.coverArtId,
                    showBackButton: false
                )
            case .playlist:
                PlaylistDetailMacOS(
                    playlistId: item.itemId,
                    name: item.displayName,
                    coverArtId: item.coverArtId,
                    showBackButton: false
                )
            case .artist:
                ArtistDetailMacOS(
                    artistId: item.itemId,
                    artistName: item.displayName,
                    coverArtId: item.coverArtId,
                    showBackButton: false
                )
            case .none:
                ContentUnavailableView("Unknown item type", systemImage: "questionmark")
            }
        } else {
            ContentUnavailableView("Item not found", systemImage: "pin.slash")
        }
    }
}

// MARK: - Dropping songs on a pinned playlist

/// Songs dragged from a track list onto a pinned playlist in the sidebar get added to it.
private struct PinnedPlaylistDropTarget: ViewModifier {
    let item: PinnedItem

    func body(content: Content) -> some View {
        if item.itemType == PinnedItemType.playlist.rawValue {
            content.songDropTarget(playlistId: item.itemId, playlistName: item.displayName, coverArtId: item.coverArtId)
        } else {
            content
        }
    }
}

// MARK: - Fresh Releases sidebar wrapper

private struct FreshReleasesSidebarView: View {
    @Environment(\.appContainer) private var container
    @State private var vm: AllFreshReleasesViewModel?

    var body: some View {
        Group {
            if let vm {
                AllFreshReleasesView(vm: vm)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: container?.serverState.activeServer?.id) {
            guard let container else { return }
            if vm == nil {
                vm = AllFreshReleasesViewModel(recommendationService: container.recommendationService)
            }
            await vm?.loadReleases()
        }
    }
}

// MARK: - Window configurator

private struct MainWindowConfigurator: NSViewRepresentable {
    let isFullPlayerVisible: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.setFrameAutosaveName("CassetteMainWindow")
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            // titlebarAppearsTransparent must be true unconditionally: on macOS 26 (Liquid Glass)
            // the titlebar material bleeds a frosted-glass overlay into scrolled content when
            // this is false, and no SwiftUI modifier can suppress it. The full-player overlay
            // sets it to true anyway, so keeping it true at all times is consistent.
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = isFullPlayerVisible
        }
    }
}
#endif

