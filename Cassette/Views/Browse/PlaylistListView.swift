// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

struct PlaylistListView: View {
    var zoomNamespace: Namespace.ID? = nil
    @Environment(\.appContainer) private var container
    @State private var viewModel: PlaylistListViewModel?
    @State private var showCreateSheet = false
    @State private var showDescribeSheet = false
    #if os(macOS)
    @Environment(\.pushHomeDestination) private var pushHomeDestination
    @State private var selectedPlaylistIds: Set<String> = []
    @State private var selectionAnchor: String?
    @State private var pendingDelete: Set<String>?
    @FocusState private var isCollectionFocused: Bool
    /// The folder-naming sheet: a new folder (with the playlists to move into it) or a rename.
    @State private var folderNameRequest: FolderNameRequest?
    /// Which playlists have a local copy, for the multi-delete "and downloads" choice.
    @Query private var downloadedPlaylists: [DownloadedPlaylist]
    #endif
    /// List vs grid, mirroring the albums screen: adaptive defaults, its own saved choice.
    #if os(macOS)
    @AppStorage("cassette.playlistListGrid") private var gridLayout = true
    #else
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("cassette.playlistListGrid") private var gridPreference: Bool?

    private var gridLayout: Bool {
        get { gridPreference ?? (horizontalSizeClass == .regular) }
        nonmutating set { gridPreference = newValue }
    }
    #endif

    var body: some View {
        Group {
            if let vm = viewModel {
                content(vm)
            } else {
                LoadingStateView()
            }
        }
        .cassetteContentWidth()
        .navigationTitle("Playlists")
        .toolbar {
            // Declared before the create button so "+" keeps the trailing edge it has always had.
            // Online only: offline the screen lists downloaded playlists, which this does not filter.
            if container?.serverState.isOnline == true {
                ToolbarItem(placement: .primaryAction) {
                    PlaylistKindFilterMenu()
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        gridLayout.toggle()
                    } label: {
                        Image(systemName: gridLayout ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel(gridLayout ? "List view" : "Grid view")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                createButton
            }
        }
        .sheet(isPresented: $showCreateSheet) {
            CreatePlaylistSheet { _ in
                Task { await viewModel?.load() }
            }
        }
        .sheet(isPresented: $showDescribeSheet) {
            if let container {
                DescribePlaylistSheet(agentName: container.libraryAgentService.displayName) { prompt in
                    container.playlistFromSong.start(prompt: prompt)
                }
            }
        }
        #if os(macOS)
        .sheet(item: $folderNameRequest) { request in
            switch request {
            case .create(let ids):
                PlaylistFolderNameSheet(title: "New Folder", confirmLabel: "Create") { name in
                    createFolder(named: name, moving: ids)
                }
            case .rename(let id, let currentName):
                PlaylistFolderNameSheet(title: "Rename Folder", confirmLabel: "Rename", initialName: currentName) { name in
                    renameFolder(id, to: name)
                }
            }
        }
        #endif
        .task(id: container?.serverState.isOnline) {
            guard let svc = container?.libraryService else { return }
            if viewModel == nil { viewModel = PlaylistListViewModel(libraryService: svc) }
            syncFilter()
            guard container?.serverState.isOnline == true else { return }
            await viewModel?.load()
            await viewModel?.loadBestOf()
        }
        // The filter is persisted per server, so it changes both when the user edits it and when
        // they switch servers. Re-reading the snapshot covers both without a reload: the list is
        // already in hand, only what is drawn from it changes.
        .onChange(of: filterIdentity) { syncFilter() }
        // Deleting a playlist from a detail surface posts this — reload so the list reflects it on return,
        // without a blanket `.onAppear` reload (which would re-fetch on every navigation).
        .onReceive(NotificationCenter.default.publisher(for: .cassettePlaylistDeleted)) { _ in
            Task { await viewModel?.load() }
        }
        // An undo or redo changed a playlist's songs, so its song count and duration here are stale.
        .onReceive(NotificationCenter.default.publisher(for: .cassettePlaylistContentsChanged)) { _ in
            Task { await viewModel?.load() }
        }
        // Renamed on its own page: without this the list kept showing the old name.
        .onReceive(NotificationCenter.default.publisher(for: .cassettePlaylistRenamed)) { _ in
            Task { await viewModel?.load() }
        }
    }

    /// "+": a new empty playlist. With a library agent set up it opens a menu that also offers a
    /// playlist the agent builds from a description. On macOS it is always a menu, because it also
    /// creates folders.
    @ViewBuilder
    private var createButton: some View {
        let isOnline = container?.serverState.isOnline == true
        #if os(macOS)
        Menu {
            Button {
                showCreateSheet = true
            } label: {
                Label("New Playlist…", systemImage: "plus")
            }
            if let agent = container?.libraryAgentService, agent.isConfigured {
                Button {
                    showDescribeSheet = true
                } label: {
                    Label("Playlist from a Description…", systemImage: "wand.and.stars")
                }
            }
            Divider()
            Button {
                folderNameRequest = .create(moving: [])
            } label: {
                Label("New Folder…", systemImage: "folder.badge.plus")
            }
        } label: {
            Image(systemName: "plus")
                .foregroundStyle(Color.cassetteAccent)
        }
        .menuIndicator(.hidden)
        .disabled(!isOnline)
        .accessibilityLabel("New Playlist")
        #else
        if let agent = container?.libraryAgentService, agent.isConfigured {
            Menu {
                Button {
                    showCreateSheet = true
                } label: {
                    Label("New Playlist…", systemImage: "plus")
                }
                Button {
                    showDescribeSheet = true
                } label: {
                    Label("Playlist from a Description…", systemImage: "wand.and.stars")
                }
            } label: {
                Image(systemName: "plus")
                    .foregroundStyle(Color.cassetteAccent)
            }
            .menuIndicator(.hidden)
            .disabled(!isOnline)
            .accessibilityLabel("New Playlist")
        } else {
            Button {
                showCreateSheet = true
            } label: {
                Image(systemName: "plus")
                    .foregroundStyle(Color.cassetteAccent)
            }
            .disabled(!isOnline)
        }
        #endif
    }

    @ViewBuilder
    private func content(_ vm: PlaylistListViewModel) -> some View {
        if vm.isLoading && vm.playlists.isEmpty {
            LoadingStateView()
        } else if container?.serverState.isOnline == false && vm.playlists.isEmpty {
            if let serverId = container?.serverState.activeServer?.id {
                OfflinePlaylistContent(serverId: serverId)
            } else {
                EmptyStateView(
                    systemImage: "wifi.slash",
                    title: "You're Offline",
                    subtitle: "Connect to your server to browse playlists."
                )
            }
        } else if let error = vm.error, vm.playlists.isEmpty {
            EmptyStateView(
                systemImage: "exclamationmark.triangle",
                title: "Unable to Load Playlists",
                subtitle: LocalizedStringKey(error.displayMessage),
                action: error.retryAction { Task { await vm.load() } }
            )
        } else if vm.playlists.isEmpty && vm.bestOfPlaylists.isEmpty {
            EmptyStateView(
                systemImage: "list.bullet",
                title: "No Playlists",
                subtitle: "Create playlists on your server to see them here."
            )
        } else if vm.isEmptyBecauseFiltered {
            // Distinct from "No Playlists" on purpose: the list is empty because of a choice the
            // user made, possibly on another launch, and saying so is what makes it undoable.
            EmptyStateView(
                systemImage: "line.3.horizontal.decrease.circle",
                title: "Nothing To Show",
                subtitle: "Every playlist is hidden by the current filter.",
                action: .init(label: "Show All") { clearFilter() }
            )
        } else if gridLayout {
            playlistsGrid(vm)
        } else {
            List {
                // Derived from the user's stars, not stored on the server — hence its own section rather
                // than being mixed in with the real playlists below.
                if !vm.visibleBestOfPlaylists.isEmpty {
                    Section("Made For You") {
                        ForEach(vm.visibleBestOfPlaylists) { bestOf in
                            NavigationLink(value: HomeDestination.artistBestOf(
                                artistId: bestOf.artistId,
                                artistName: bestOf.artistName,
                                coverArtId: bestOf.coverArtId
                            )) {
                                BestOfPlaylistRow(bestOf: bestOf)
                            }
                        }
                    }
                }
                serverPlaylistSections(vm)
            }
            .listStyle(.plain)
            .miniPlayerBottomMargin()
            .refreshable {
                await vm.load()
                await vm.loadBestOf()
            }
            #if os(macOS)
            .modifier(selectionChrome(vm))
            .environment(\.playlistFolderActions, folderActions(vm))
            #endif
        }
    }

    /// The server playlists: one section per folder (header only while collapsed), then the ones in
    /// no folder.
    @ViewBuilder
    private func serverPlaylistSections(_ vm: PlaylistListViewModel) -> some View {
        let layout = vm.folderLayout
        ForEach(layout.sections) { section in
            Section {
                if !section.folder.isCollapsed {
                    serverPlaylistRows(vm, section.playlists)
                }
            } header: {
                folderHeader(section, store: vm.folderStore)
            }
        }
        // Label the ungrouped playlists only when there's a section above to tell them apart
        // from (the derived one, or a folder) — on its own the header would just repeat the
        // screen title.
        if vm.visibleBestOfPlaylists.isEmpty && layout.sections.isEmpty {
            serverPlaylistRows(vm, layout.ungrouped)
        } else if !vm.visiblePlaylists.isEmpty {
            // Shown even when every playlist sits in a folder, so it stays a drop target for
            // taking playlists back out.
            Section {
                serverPlaylistRows(vm, layout.ungrouped)
            } header: {
                Text("Playlists")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .playlistFolderDropTarget(dropHandler(into: nil, store: vm.folderStore))
            }
        }
    }

    @ViewBuilder
    private func serverPlaylistRows(_ vm: PlaylistListViewModel, _ playlists: [Playlist]) -> some View {
        ForEach(playlists) { playlist in
            #if os(macOS)
            // No NavigationLink: a click selects, a double-click opens (see PlaylistSelection).
            OnlinePlaylistRow(
                playlist: playlist,
                namespace: zoomNamespace,
                onActionCompleted: { Task { await vm.load() } }
            )
            .selectablePlaylistCell(id: playlist.id)
            #else
            NavigationLink(value: HomeDestination.playlist(playlist)) {
                OnlinePlaylistRow(
                    playlist: playlist,
                    namespace: zoomNamespace,
                    onActionCompleted: { Task { await vm.load() } }
                )
            }
            #endif
        }
    }

    /// Grid counterpart of the list. Keeps the same two groups in the same order, so switching
    /// layout never reorders anything — only the shape of each entry changes.
    @ViewBuilder
    private func playlistsGrid(_ vm: PlaylistListViewModel) -> some View {
        ScrollView {
            LazyVGrid(columns: Self.gridColumns, spacing: CassetteSpacing.l) {
                if !vm.visibleBestOfPlaylists.isEmpty {
                    Section {
                        ForEach(vm.visibleBestOfPlaylists) { bestOf in
                            NavigationLink(value: HomeDestination.artistBestOf(
                                artistId: bestOf.artistId,
                                artistName: bestOf.artistName,
                                coverArtId: bestOf.coverArtId
                            )) {
                                BestOfGridCell(bestOf: bestOf)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        gridSectionHeader("Made For You")
                    }
                }
                let layout = vm.folderLayout
                ForEach(layout.sections) { section in
                    Section {
                        if !section.folder.isCollapsed {
                            ForEach(section.playlists) { playlist in
                                gridCell(vm, playlist)
                            }
                        }
                    } header: {
                        folderHeader(section, store: vm.folderStore)
                            .padding(.top, CassetteSpacing.s)
                    }
                }
                Section {
                    ForEach(layout.ungrouped) { playlist in
                        gridCell(vm, playlist)
                    }
                } header: {
                    // Same rule as the list: the header earns its place only when there is a
                    // derived section or a folder above to tell these apart from.
                    if (!vm.visibleBestOfPlaylists.isEmpty || !layout.sections.isEmpty), !vm.visiblePlaylists.isEmpty {
                        gridSectionHeader("Playlists")
                            .contentShape(Rectangle())
                            .playlistFolderDropTarget(dropHandler(into: nil, store: vm.folderStore))
                    }
                }
            }
            .padding(CassetteSpacing.l)
            #if os(macOS)
            // A click between cells clears the selection, as in Finder.
            .background {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { clearSelection() }
            }
            #endif
        }
        .refreshable {
            await vm.load()
            await vm.loadBestOf()
        }
        #if os(iOS)
        .miniPlayerBottomMargin()
        #else
        .modifier(selectionChrome(vm))
        .environment(\.playlistFolderActions, folderActions(vm))
        #endif
    }

    @ViewBuilder
    private func gridCell(_ vm: PlaylistListViewModel, _ playlist: Playlist) -> some View {
        #if os(macOS)
        PlaylistGridCell(
            playlist: playlist,
            zoomNamespace: zoomNamespace,
            onActionCompleted: { Task { await vm.load() } }
        )
        .selectablePlaylistCell(id: playlist.id)
        #else
        NavigationLink(value: HomeDestination.playlist(playlist)) {
            PlaylistGridCell(
                playlist: playlist,
                zoomNamespace: zoomNamespace,
                onActionCompleted: { Task { await vm.load() } }
            )
        }
        .buttonStyle(.plain)
        #endif
    }

    // MARK: - Folders

    private func folderHeader(_ section: PlaylistFolderLayout.Section, store: PlaylistFolderStore?) -> some View {
        let folder = section.folder
        return PlaylistFolderHeader(
            name: folder.name,
            count: section.playlists.count,
            isCollapsed: folder.isCollapsed,
            onToggle: { withAnimation { store?.setCollapsed(!folder.isCollapsed, for: folder.id) } },
            onRename: renameAction(for: folder),
            onDelete: deleteAction(for: folder, store: store),
            onDropPlaylists: dropHandler(into: folder.id, store: store)
        )
    }

    /// Folder editing is macOS-only for now; elsewhere these are nil and the header offers nothing.
    private func renameAction(for folder: PlaylistFolder) -> (() -> Void)? {
        #if os(macOS)
        return { folderNameRequest = .rename(id: folder.id, currentName: folder.name) }
        #else
        return nil
        #endif
    }

    private func deleteAction(for folder: PlaylistFolder, store: PlaylistFolderStore?) -> (() -> Void)? {
        #if os(macOS)
        return { withAnimation { store?.delete(folder.id) } }
        #else
        return nil
        #endif
    }

    /// Playlists dropped on a folder's header move into it; on the "Playlists" header (nil) they
    /// move out of their folder.
    private func dropHandler(into folderId: UUID?, store: PlaylistFolderStore?) -> (([String]) -> Void)? {
        #if os(macOS)
        guard let store else { return nil }
        return { ids in withAnimation { store.move(playlistIds: ids, toFolder: folderId) } }
        #else
        return nil
        #endif
    }

    private func gridSectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.cassetteSectionTitle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, CassetteSpacing.s)
    }

    /// Adaptive on both platforms: playlist covers carry a title, so they read fine a little
    /// larger than album cells, and the count follows the window rather than a fixed table.
    private static var gridColumns: [GridItem] {
        #if os(macOS)
        [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 16)]
        #else
        [GridItem(.adaptive(minimum: 110, maximum: 180), spacing: CassetteSpacing.l)]
        #endif
    }

    #if os(macOS)
    // MARK: - Selection (macOS)

    private func selectionChrome(_ vm: PlaylistListViewModel) -> PlaylistSelectionChrome {
        // What is on screen, not everything visible: a collapsed folder's playlists must not take
        // part in ⌘A or in a ⇧-click range.
        let ordered = vm.onScreenPlaylists.map(\.id)
        let context = PlaylistSelectionContext(
            selected: selectedPlaylistIds,
            click: { id in
                isCollectionFocused = true
                let result = PlaylistSelectionRules.click(
                    id,
                    modifier: NSEvent.modifierFlags.selectionModifier,
                    selection: selectedPlaylistIds,
                    anchor: selectionAnchor,
                    ordered: ordered
                )
                selectedPlaylistIds = result.selection
                selectionAnchor = result.anchor
            },
            open: { id in
                guard let playlist = vm.visiblePlaylists.first(where: { $0.id == id }) else { return }
                pushHomeDestination?(.playlist(playlist))
            },
            requestDelete: { ids in pendingDelete = ids },
            enqueue: { ids, playNext in
                Task { await enqueue(ids: ordered.filter(ids.contains), playNext: playNext) }
            },
            dragProvider: { id in
                let ids = selectedPlaylistIds.contains(id) ? Set(selectedPlaylistIds) : [id]
                let dragged = vm.visiblePlaylists
                    .filter { ids.contains($0.id) }
                    .map { PlaylistDrag.Info(id: $0.id, name: $0.name, coverArtId: $0.coverArt) }
                return PlaylistDrag.itemProvider(for: dragged)
            }
        )
        return PlaylistSelectionChrome(
            context: context,
            orderedIds: ordered,
            selection: $selectedPlaylistIds,
            pendingDelete: $pendingDelete,
            isFocused: $isCollectionFocused,
            hasDownloads: { ids in downloadedPlaylists.contains { ids.contains($0.playlistId) } },
            onDelete: { ids, purge in Task { await deletePlaylists(ids, purgeDownloads: purge, vm: vm) } }
        )
    }

    private func clearSelection() {
        isCollectionFocused = true
        selectedPlaylistIds = []
        selectionAnchor = nil
    }

    /// Loads each playlist's tracks in on-screen order and queues them as one batch.
    private func enqueue(ids: [String], playNext: Bool) async {
        guard let container else { return }
        var songs: [DisplayableSong] = []
        for id in ids {
            do {
                let entries = try await container.libraryService.playlist(id: id).entry ?? []
                songs += entries.map { DisplayableSong(from: $0) }
            } catch {
                Logger.playlist.error("[PLAYLIST] could not load id=\(id, privacy: .public) for the queue: \(error, privacy: .public)")
            }
        }
        guard !songs.isEmpty else {
            container.toastService.showError("Couldn't load these playlists. Please try again.")
            return
        }
        if playNext {
            await container.playerService.playNext(songs)
        } else {
            await container.playerService.addToQueue(songs)
        }
    }

    /// One at a time, so a failure part-way leaves the rest in a known state; the list is
    /// reloaded from the server either way.
    private func deletePlaylists(_ ids: Set<String>, purgeDownloads: Bool, vm: PlaylistListViewModel) async {
        guard let container else { return }
        var failed = 0
        for id in ids {
            do {
                try await container.playlistService.deletePlaylist(id: id, purgeDownloads: purgeDownloads)
                container.pinService.unpin(itemType: .playlist, itemId: id)
            } catch {
                failed += 1
                Logger.playlist.error("[PLAYLIST] delete failed id=\(id, privacy: .public): \(error, privacy: .public)")
            }
        }
        selectedPlaylistIds = []
        selectionAnchor = nil
        await vm.load()
        if failed == 0 {
            container.toastService.showConfirmation(String(localized: "\(ids.count) playlists deleted"))
        } else {
            container.toastService.showError(String(localized: "Couldn't delete \(failed) of \(ids.count) playlists. Please try again."))
        }
    }

    // MARK: - Folders (macOS)

    /// What the cells' context menus can do with folders; nil until a server is known.
    private func folderActions(_ vm: PlaylistListViewModel) -> PlaylistFolderActions? {
        guard let store = vm.folderStore else { return nil }
        return PlaylistFolderActions(
            folders: store.folders,
            move: { ids, folderId in
                withAnimation { store.move(playlistIds: ids, toFolder: folderId) }
            },
            newFolder: { ids in folderNameRequest = .create(moving: ids) }
        )
    }

    private func createFolder(named name: String, moving ids: Set<String>) {
        guard let store = viewModel?.folderStore, let folder = store.createFolder(name: name) else { return }
        if !ids.isEmpty {
            withAnimation { store.move(playlistIds: ids, toFolder: folder.id) }
        }
    }

    private func renameFolder(_ id: UUID, to name: String) {
        viewModel?.folderStore?.rename(id, to: name)
    }
    #endif

    // MARK: - Filter plumbing

    /// What a filter change looks like from here: the server, and its hidden set.
    private var filterIdentity: String {
        let server = container?.serverState.activeServer
        return "\(server?.id.uuidString ?? "none")|\(server?.hiddenPlaylistKinds ?? "")"
    }

    private func syncFilter() {
        let server = container?.serverState.activeServer
        viewModel?.applyFilter(hiddenKinds: server?.hiddenPlaylistKindSet ?? [], serverId: server?.id)
        viewModel?.applyFolders(serverId: server?.id)
    }

    private func clearFilter() {
        guard let container, let serverId = container.serverState.activeServer?.id else { return }
        Task {
            do {
                try await container.serverService.setHiddenPlaylistKinds(serverId: serverId, kinds: [])
            } catch {
                Logger.playlist.error("[PLAYLIST] could not clear the type filter: \(error, privacy: .public)")
                container.toastService.showError("Couldn't change the filter. Please try again.")
            }
        }
    }
}

#if os(macOS)
/// What the folder-naming sheet is for.
private enum FolderNameRequest: Identifiable {
    /// A new folder; the playlists are moved into it once it exists (none from the "+" menu).
    case create(moving: Set<String>)
    case rename(id: UUID, currentName: String)

    var id: String {
        switch self {
        case .create: "create"
        case .rename(let id, _): id.uuidString
        }
    }
}
#endif

// MARK: - Online playlist row

private struct OnlinePlaylistRow: View {
    let playlist: Playlist
    var namespace: Namespace.ID? = nil
    var onActionCompleted: (() -> Void)? = nil

    @Environment(\.appContainer) private var container
    #if os(macOS)
    @Environment(\.playlistSelection) private var playlistSelection
    @Environment(\.playlistFolderActions) private var folderActions
    #endif
    @Environment(ArtworkImageCache.self) private var artworkImageCache
    @State private var coverImage: PlatformImage?
    @State private var showDeleteConfirm = false
    /// Drives the delete dialog's "playlist only / + downloads" choice — present only when the playlist has a
    /// downloaded copy on this device.
    @Query private var downloadedMatches: [DownloadedPlaylist]

    init(playlist: Playlist, namespace: Namespace.ID? = nil, onActionCompleted: (() -> Void)? = nil) {
        self.playlist = playlist
        self.namespace = namespace
        self.onActionCompleted = onActionCompleted
        let pid = playlist.id
        _downloadedMatches = Query(filter: #Predicate<DownloadedPlaylist> { $0.playlistId == pid })
    }

    var body: some View {
        withSelectionMenu(
            HStack(spacing: CassetteSpacing.m) {
                PlaylistCoverThumbnail(playlistId: playlist.id, serverId: nil, coverArtId: playlist.coverArt ?? playlist.id, title: playlist.name, size: 56)
                    .cassetteMatchedTransitionSource(id: playlist.id, in: namespace)
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name)
                        .font(.cassetteCellTitle)
                        .lineLimit(1)
                    Text(PlaylistSubtitle.text(for: playlist))
                        .font(.cassetteCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, CassetteSpacing.xs)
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
                    // The service deletes server-side first and rolls its own cache back on failure, so it is
                    // safe to refresh the (server-fresh) list only AFTER a confirmed success.
                    try await container.playlistService.deletePlaylist(id: playlist.id, purgeDownloads: purgeDownloads)
                    // A pin to a deleted playlist would stay on Home and open nothing.
                    container.pinService.unpin(itemType: .playlist, itemId: playlist.id)
                    onActionCompleted?()
                    container.toastService.showConfirmation("Playlist deleted")
                } catch {
                    // Server refused / unreachable: surface it and leave the playlist in place. Do NOT refresh
                    // or remove anything locally — the deletion never happened.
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

// MARK: - Derived "best of" row

/// A virtual best-of playlist. No context menu: there is nothing on the server to rename, delete, pin or
/// download — the row exists only as a doorway into the derived track list.
private struct BestOfPlaylistRow: View {
    let bestOf: ArtistBestOf

    var body: some View {
        HStack(spacing: CassetteSpacing.m) {
            CoverArtView(id: bestOf.coverArtId ?? bestOf.artistId, size: 112)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: CassetteCornerRadius.standard, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("The best of \(bestOf.artistName)")
                    .font(.cassetteCellTitle)
                    .lineLimit(1)
                Text("\(bestOf.songs.count) tracks")
                    .font(.cassetteCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, CassetteSpacing.xs)
    }
}

/// Grid counterpart of `BestOfPlaylistRow`. No context menu either: there is nothing on the
/// server to rename, delete, pin or download.
private struct BestOfGridCell: View {
    let bestOf: ArtistBestOf

    var body: some View {
        VStack(alignment: .leading, spacing: CassetteSpacing.s) {
            GeometryReader { geo in
                CoverArtView(id: bestOf.coverArtId ?? bestOf.artistId, size: Int(geo.size.width * 2))
                    .frame(width: geo.size.width, height: geo.size.width)
                    .cassetteCoverStyle(cornerRadius: CassetteCornerRadius.standard)
            }
            .aspectRatio(1, contentMode: .fit)

            Text("The best of \(bestOf.artistName)")
                .font(.cassetteCellTitle)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("\(bestOf.songs.count) tracks")
                .font(.cassetteCaption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Offline Playlists

private struct OfflinePlaylistContent: View {
    let serverId: UUID
    @Query private var playlists: [DownloadedPlaylist]

    init(serverId: UUID) {
        self.serverId = serverId
        let sid = serverId
        _playlists = Query(
            filter: #Predicate<DownloadedPlaylist> { playlist in playlist.serverId == sid },
            sort: [SortDescriptor(\DownloadedPlaylist.name)]
        )
    }

    var body: some View {
        if playlists.isEmpty {
            EmptyStateView(
                systemImage: "wifi.slash",
                title: "You're Offline",
                subtitle: "No downloaded playlists available. Download playlists while online to listen offline."
            )
        } else {
            List {
                Section("Downloaded Playlists") {
                    ForEach(playlists) { playlist in
                        NavigationLink(value: HomeDestination.playlistById(id: playlist.playlistId, name: playlist.name, coverArtId: playlist.coverArtId, hasZoomSource: false)) {
                            OfflinePlaylistRow(playlist: playlist)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .miniPlayerBottomMargin()
        }
    }
}

private struct OfflinePlaylistRow: View {
    let playlist: DownloadedPlaylist

    @Environment(ArtworkImageCache.self) private var artworkImageCache
    @State private var coverImage: PlatformImage?

    var body: some View {
        HStack(spacing: CassetteSpacing.m) {
            PlaylistCoverThumbnail(playlistId: playlist.playlistId, serverId: nil, coverArtId: playlist.coverArtId ?? playlist.playlistId, title: playlist.name, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.cassetteCellTitle)
                    .lineLimit(1)
                Text("\(playlist.tracksCount) tracks")
                    .font(.cassetteCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, CassetteSpacing.xs)
        .task(id: playlist.playlistId) {
            coverImage = await artworkImageCache.load(coverArtId: playlist.coverArtId ?? playlist.playlistId)
        }
        .collectionContextMenu(
            itemType: .playlist,
            itemId: playlist.playlistId,
            displayName: playlist.name,
            displaySubtitle: "Playlist",
            coverArtId: playlist.coverArtId,
            coverImage: coverImage
        )
    }
}
