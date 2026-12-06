// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

struct MainTabView: View {
    @Environment(\.appContainer) private var container
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var searchText = ""
    @State private var searchPath = NavigationPath()
    @State private var homePath = NavigationPath()
    @State private var discoverPath = NavigationPath()
    @State private var selectedTab: AppTab = .home
    @State private var showingFullPlayer = false
    @Namespace private var playerZoom
    private let fullPlayerZoomID = "full-player"

    private enum AppTab: Hashable {
        case home, discover, search
        case playlists, albums, artists, songs, favorites, downloads
    }

    #if os(iOS)
    /// The sidebar layout is an iPad layout. Keyed on the idiom rather than the size class: an
    /// iPhone Pro Max in landscape reports a regular width too, and the idiom never changes at
    /// runtime, so the tab structure is never rebuilt under a live navigation stack.
    @MainActor private static var usesSidebarLayout: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }
    #endif

    private var hasTrack: Bool {
        container?.playerState.currentTrack != nil || container?.playerState.isLiveStream == true
    }

    var body: some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            tabs
                .tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory {
                    if hasTrack {
                        MiniPlayerAccessoryView(showingFullPlayer: $showingFullPlayer)
                            .environment(\.colorScheme, colorScheme)
                            .cassetteMatchedTransitionSource(id: fullPlayerZoomID, in: playerZoom)
                    }
                }
                .fullScreenCover(isPresented: $showingFullPlayer) {
                    FullPlayerView()
                        .environment(\.pushHomeDestination, PushHomeDestinationAction(push: pushOnCurrentTab))
                        .cassetteZoomTransition(sourceID: fullPlayerZoomID, in: playerZoom)
                }
        } else {
            // iOS 18: no tabViewBottomAccessory API. Float the mini player above the
            // tab bar via a bottom safe-area inset, supplying the material background
            // the accessory container would otherwise provide (glass falls back to
            // .ultraThinMaterial pre-26). The zoom transition stays — it's iOS 18+.
            tabs
                .safeAreaInset(edge: .bottom) {
                    if hasTrack {
                        MiniPlayerAccessoryView(showingFullPlayer: $showingFullPlayer)
                            .environment(\.colorScheme, colorScheme)
                            .cassetteMatchedTransitionSource(id: fullPlayerZoomID, in: playerZoom)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: CassetteCornerRadius.large))
                            .clipShape(RoundedRectangle(cornerRadius: CassetteCornerRadius.large))
                            .overlay {
                                RoundedRectangle(cornerRadius: CassetteCornerRadius.large)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            }
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
                            .padding(.horizontal, CassetteSpacing.s)
                            // Lift clear of the tab bar (safeAreaInset draws over it), plus a small gap.
                            .padding(.bottom, horizontalSizeClass == .compact
                                     ? CassetteSpacing.legacyTabBarHeight + CassetteSpacing.xs
                                     : CassetteSpacing.xs)
                    }
                }
                .fullScreenCover(isPresented: $showingFullPlayer) {
                    FullPlayerView()
                        .environment(\.pushHomeDestination, PushHomeDestinationAction(push: pushOnCurrentTab))
                        .cassetteZoomTransition(sourceID: fullPlayerZoomID, in: playerZoom)
                }
        }
        #else
        tabs
            .safeAreaInset(edge: .bottom) {
                if hasTrack { MiniPlayerAccessoryView(showingFullPlayer: $showingFullPlayer) }
            }
            .sheet(isPresented: $showingFullPlayer) {
                FullPlayerView()
            }
        #endif
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                NavigationStack(path: $homePath) {
                    HomeView()
                }
                .environment(\.pushHomeDestination, PushHomeDestinationAction { homePath.append($0) })
            }

            Tab("Discover", systemImage: "sparkles", value: AppTab.discover) {
                NavigationStack(path: $discoverPath) {
                    DiscoverView()
                }
                .environment(\.pushHomeDestination, PushHomeDestinationAction { discoverPath.append($0) })
            }

            #if os(iOS)
            // iPad only. On iPhone the section has no sidebar to live in, and `.sidebarAdaptable`
            // turns the compact tab bar into a hybrid of the two layouts — the iPhone keeps its
            // plain tab bar and reaches the library from Home, as it did before iPad support.
            if Self.usesSidebarLayout {
                TabSection("Library") {
                    Tab("Playlists", systemImage: "music.note.list", value: AppTab.playlists) {
                        LibraryNavigationView(destination: .libraryPlaylists)
                    }
                    Tab("Albums", systemImage: "square.stack", value: AppTab.albums) {
                        LibraryNavigationView(destination: .libraryAlbums)
                    }
                    Tab("Artists", systemImage: "music.mic", value: AppTab.artists) {
                        LibraryNavigationView(destination: .libraryArtists)
                    }
                    Tab("Songs", systemImage: "music.note", value: AppTab.songs) {
                        LibraryNavigationView(destination: .librarySongs)
                    }
                    Tab("Favorites", systemImage: "star.fill", value: AppTab.favorites) {
                        LibraryNavigationView(destination: .libraryFavorites)
                    }
                    Tab("Downloads", systemImage: "arrow.down.circle.fill", value: AppTab.downloads) {
                        LibraryNavigationView(destination: .libraryDownloads)
                    }
                }
                .defaultVisibility(.hidden, for: .tabBar)
            }
            #endif

            Tab(value: AppTab.search, role: .search) {
                NavigationStack(path: $searchPath) {
                    SearchView(searchQuery: $searchText, path: $searchPath)
                        .navigationTitle("Search")
                }
                .environment(\.pushHomeDestination, PushHomeDestinationAction { searchPath.append($0) })
                .searchable(text: $searchText, prompt: "Artists, albums, songs\u{2026}")
                #if os(iOS)
                // The recent searches, offered while the field is focused and empty. Same child view
                // as macOS: only it observes the store, never MainTabView or SearchView.
                .searchSuggestions { RecentSearchSuggestions(query: searchText) }
                .onSubmit(of: .search) {
                    guard let serverId = container?.serverState.activeServer?.id.uuidString else { return }
                    container?.recentSearches.record(searchText, serverId: serverId)
                }
                #endif
            }
        }
        #if os(iOS)
        .modifier(SidebarAdaptableTabStyle(isEnabled: Self.usesSidebarLayout))
        #endif
        .accentColor(.cassetteAccent)
        // "Show in Playlists…" from any song row: one sheet at the tab view, pushing the picked
        // playlist onto the stack on screen.
        .modifier(ShowInPlaylistsPresentation(presenter: container?.showInPlaylists) { playlist in
            pushOnCurrentTab(.playlistById(
                id: playlist.id,
                name: playlist.name,
                coverArtId: playlist.coverArt,
                hasZoomSource: false
            ))
        })

        .task(id: container?.serverState.isOnline) {
            guard container?.serverState.isOnline == true else { return }
            try? await container?.favoritesService.syncFromServer()
        }
        // The three navigate-to notifications push onto the stack on screen. They used to switch to
        // Home first, which lost the push when the tab already showed a pushed page (the fix the
        // macOS root got): Back now returns to where the user was.
        .onReceive(NotificationCenter.default.publisher(for: .cassetteNavigateToAlbum)) { note in
            guard let id   = note.userInfo?["albumId"]   as? String,
                  let name = note.userInfo?["albumName"] as? String else { return }
            let coverArtId = note.userInfo?["coverArtId"] as? String
            showingFullPlayer = false
            pushOnCurrentTab(.albumById(id: id, name: name, subtitle: "", coverArtId: coverArtId, hasZoomSource: false))
        }
        .onReceive(NotificationCenter.default.publisher(for: .cassetteNavigateToArtist)) { note in
            guard let id   = note.userInfo?["artistId"]   as? String,
                  let name = note.userInfo?["artistName"] as? String else { return }
            let coverArtId = note.userInfo?["coverArtId"] as? String
            showingFullPlayer = false
            pushOnCurrentTab(.artistById(id: id, name: name, coverArtId: coverArtId))
        }
        .onReceive(NotificationCenter.default.publisher(for: .cassetteNavigateToPlaylist)) { note in
            guard let id   = note.userInfo?["playlistId"] as? String,
                  let name = note.userInfo?["name"]       as? String else { return }
            let coverArtId = note.userInfo?["coverArtId"] as? String
            showingFullPlayer = false
            pushOnCurrentTab(.playlistById(id: id, name: name, coverArtId: coverArtId, hasZoomSource: false))
        }
    }

    /// Pushes onto the stack of the tab on screen, for a surface that has none of its own: the full
    /// player, or a sheet opened above it. The iPad library tabs keep their stack inside
    /// `LibraryNavigationView`, which the tab view cannot reach, so those fall back to Home.
    private func pushOnCurrentTab(_ destination: HomeDestination) {
        switch selectedTab {
        case .home:
            homePath.append(destination)
        case .search:
            searchPath.append(destination)
        case .discover:
            discoverPath.append(destination)
        default:
            selectedTab = .home
            homePath.append(destination)
        }
    }
}

#if os(iOS)
/// `.sidebarAdaptable` with the sidebar as the default placement on iPad; the system default
/// style everywhere else.
private struct SidebarAdaptableTabStyle: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .tabViewStyle(.sidebarAdaptable)
                .defaultAdaptableTabBarPlacement(.sidebar)
        } else {
            content
        }
    }
}

private struct LibraryNavigationView: View {
    let destination: HomeDestination
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            HomeDestinationView(destination: destination)
                .navigationDestination(for: HomeDestination.self) { destination in
                    HomeDestinationView(destination: destination)
                }
        }
        .environment(\.pushHomeDestination, PushHomeDestinationAction { path.append($0) })
    }
}
#endif
