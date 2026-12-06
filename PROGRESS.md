# ios-port
Branch: ios-port (from main) · Updated: 2026-12-06

## Goal
Bring the macOS-only features and fixes of the fork to iOS. The full instructions for the
implementing agent are in `IOS_PORT_BRIEF.md` (untracked, not committed).

## Baseline
Recorded 2026-12-06 on main (d044f2b), iPhone 16 Pro simulator (iOS 18.3), unsigned:
- iOS Simulator build: BUILD SUCCEEDED, no warnings or errors printed.
- iOS Simulator tests: TEST SUCCEEDED, 1065 test cases passed, 0 failed.
- macOS build: not re-run (main is built for macOS routinely).

## Current state
- T1-T7: passed (see Check results).
- T8 (caches and stability): **analysis-only, no code change**. Verified shared and wired on iOS;
  evidence under Gap analysis.
- The port's implementation work is complete. Open: the manual Simulator walks for T1-T7 and the
  owner's real-agent checks.

## Gap analysis

### T1. Library agent settings on iOS
- **Already works on iOS.** `LibraryAgentSettingsView` is a shared file and compiles for iOS, but
  nothing on iOS links to it: the only entry point was `IntegrationsSettingsTab` in
  `Views/Platform/macOS/CassetteSettingsScene.swift` (a `.sheet`). The iOS `SettingsView` had no
  Library Agent row. The service and persistence were already shared and wired:
  `AppContainer` creates `LibraryAgentService` and calls `loadPersistedConfig()` at startup,
  `LibraryAgentSettingsView.testAndSave()` stores the config in the Keychain through the existing
  service. Existing tests already cover address parsing and "saved config survives a relaunch"
  (`LibraryAgentClientTests` / `LibraryAgentServiceTests`).
- **Missing on iOS.** (a) The row in `SettingsView.integrationsSection()`. (b) Touch-keyboard
  niceties: the Address field had `.autocorrectionDisabled()` and `.textContentType(.URL)` but no
  URL keyboard type or autocapitalisation control (`.keyboardType`/`.textInputAutocapitalization`
  are iOS-only and were absent); the Token field had neither autocorrection off nor
  autocapitalisation off. Both matter on a phone, where a capitalised first letter or an
  autocorrected token makes the connection test fail. (c) No inline navigation title on iOS.
- **Changed.** Added a `NavigationLink("Library Agent")` with the `wand.and.sparkles` icon to the
  iOS Integrations section, immediately after ListenBrainz like the macOS scene; added
  iOS-guarded `.keyboardType(.URL)` + `.textInputAutocapitalization(.never)` to Address, and
  `.textContentType(.password)` + `.autocorrectionDisabled()` + iOS-guarded
  `.textInputAutocapitalization(.never)` to Token; added `.navigationBarTitleDisplayModeInline()`
  (shared helper, no-op on macOS). No default address or token was added anywhere.

### T2. Search on iOS (typo-tolerant search, recent searches, add music)
- **Already works on iOS.** The search engine, view model and provider are shared and already wired
  on iOS: `SearchView.onAppear` builds `SearchViewModel(libraryService:serverState:indexProvider:
  container?.librarySearchIndexProvider)` and calls `provider.load()`;
  `AppContainer` creates the provider (line 190) and the `recentSearches` store (line 68) for both
  platforms. Recording a recent search also already runs on iOS through the shared `SearchView`
  (on opening an artist/album result, on playing a song result, and after the 2.5 s dwell).
  `FuzzySearch`, `LibrarySearchIndex`, `LibrarySearchIndexProvider`, `RecentSearchesStore`,
  `AddToLibraryViewModel` and `AcquisitionTracker` are all shared, and their existing suites run on
  iOS. So "beatels" finding the right artist and recent searches being *recorded* did not need code;
  the task's premise (that this is macOS-only) is only half true.
- **Missing on iOS.** (a) `AddToLibrarySection.swift` was wrapped whole in `#if os(macOS)`, and
  `SearchView` compiled three macOS-only pieces: the empty-results `SearchNoResultsView` (iOS showed
  a plain empty state), the `AddToLibrarySection` row after non-empty results, and the
  `AcquisitionPoller` background that follows jobs. (b) Nothing on iOS ever presented
  `RecentSearchSuggestions`: only `RootViewMacOS` attached it via `.searchSuggestions`, and the iOS
  search field (a `Tab(role: .search)` in `MainTabView`) had no submit handler.
- **Changed.** Removed the file-wide macOS guard from `AddToLibrarySection.swift`. Its one
  macOS-only piece was opening an in-library candidate: iOS now uses
  `NavigationLink(value: HomeDestination.albumById(...))` (the search stack already registers that
  destination) while macOS keeps the `pushHomeDestination` button; the manual chevron stays
  macOS-only because `NavigationLink` draws the system one on iOS; the trailing "Add" button gets a
  44 pt minimum hit target on iOS. In `SearchView`, `SearchNoResultsView` is used on both platforms
  (it still returns the same plain `EmptyStateView` when no agent is configured), the
  `AddToLibrarySection` row appears after partial results on both, and `AcquisitionPoller` runs on
  both. In `MainTabView`, the iOS search tab now has
  `.searchSuggestions { RecentSearchSuggestions(query: searchText) }` next to `.searchable`, and an
  `.onSubmit(of: .search)` handler records the query for the active server (same store and keys as
  the dwell path; `RecentSearchSuggestions` remains the only reader, so the SearchView body stays
  free of new observations).

### T3. Playlist list on iOS (folders, creation date, playlist menu)
- **Already works on iOS.** The creation date is already in every playlist surface the task names:
  `OnlinePlaylistRow` (list), `PlaylistGridCell` (grid) and `AddToPlaylistSheet` all call the shared
  `PlaylistSubtitle.text(for:)`, which is unit-tested. The screen already sections by folder and
  draws collapsible folder headers on iOS: `serverPlaylistSections` and `folderHeader` are shared,
  `PlaylistFolderHeader` is shared, and its tap toggles `PlaylistFolderStore.setCollapsed` on both
  platforms. The playlist's own long-press menu already offers Play / Shuffle / Play Next / Add to
  Queue on iOS through the shared `CollectionContextMenuModifier` and the row's `songLoader`.
  The folder store and layout are shared, per-server and fully tested.
- **Missing on iOS.** Nothing on iOS could actually *make* a folder or put a playlist in one:
  (a) the "+" menu had no "New Folder…" item; (b) `\.playlistFolderActions` was only set by the
  macOS list/grid, so the row and grid-cell menus had no "Move to Folder" / "Remove from Folder";
  (c) `onRename` / `onDelete` were nil on the folder header outside macOS, and the naming sheet
  state and `.sheet(item:)` were compiled only for macOS; (d) the grid cell's folder menu items
  were macOS-only. Drag and drop is macOS-only by design (there is no playlist drag on iOS); T3
  accepts a long-press menu instead.
- **Changed.** `PlaylistListView`: the "+" is now a single Menu on both platforms (New Playlist…
  / optional Playlist from a Description… / New Folder…); `folderNameRequest` and its sheet are
  shared; the `playlistFolderActions` environment is set for the iOS list and grid too; folder
  rename/delete actions and the create/rename helpers are shared. `OnlinePlaylistRow` and
  `PlaylistGridCell`: the folder environment and "Move to Folder" items are no longer macOS-only.
  `PlaylistFolderViews`: updated the comments (folder editing is no longer macOS-only) and the
  naming sheet is full-width on iOS while macOS keeps its 320 pt sheet. Drag-and-drop onto folder
  headers remains macOS-only.

### T4. Playlist page on iOS (header facts, rename, pin, remove, suggestions)
- **Already works on iOS.** Remove from Playlist is already both a swipe and a row-menu action on
  iOS: shared `PlaylistSongRows` passes the same `removeTrack` closure to `SongSwipeActions` and to
  `SongRow`'s context menu, and `PlaylistDetailViewModel.removeTrack` reports the bad match through
  `PlaylistBadMatch` and registers the undo. The rename *code path* also already ran on iOS, from
  the in-place edit mode's name field, through `PlaylistRenamer.rename` (server, pin display name,
  list notification, library agent). `PlaylistSummary`, `vm.summary` and its `facts()` rows are
  shared and tested; only the macOS page rendered them.
- **Missing on iOS.** (a) The iOS hero had no summary facts. (b) No pin/unpin control on the page:
  the pin button and its `@Query<PinnedItem>` only existed in `PlaylistDetailMacOS`. (c) No page
  menu, so the only rename was inside the full in-place editor. (d) Suggest New Adds was macOS-only:
  the `suggestions` state, the panel row and the button were under `#if os(macOS)`, and
  `PlaylistSuggestionsPanel.swift` lived in `Views/Platform/macOS/` behind a macOS guard.
- **Changed.** `PlaylistDetailView`: an iOS-only facts grid under the metadata line
  (`vm.summary.facts()`); an iOS toolbar pin button backed by a filtered `@Query<PinnedItem>` (the
  same query the macOS page uses) and `togglePin()`; an iOS "…" page menu with *Rename Playlist…*
  (an alert that commits through `PlaylistRenamer`) and, when the agent is configured and the page
  is not offline, *Suggest New Adds*; `fetchSuggestions()` now shared by the iOS menu and the macOS
  sparkles button; the suggestions state and panel row are shared. Moved
  `PlaylistSuggestionsPanel.swift` to `Views/Browse/` and removed its macOS guard: the macOS branch
  is unchanged, the iOS branch uses icon-only header buttons, 44 pt targets, no duration column and
  a single tap to listen. No macOS screen file was otherwise edited.

### T5. Song actions on iOS (Show in Playlists, create from song, Go to Album/Artist)
- **Already works on iOS.** The row context menu itself is shared (`SongRow` →
  `SongContextMenuItems`), as are Remove from Playlist + its bad-match signal, Add to Playlist,
  share and Instant Mix. `PlaylistMembershipIndex`, `ShowInPlaylistsViewModel` and
  `ShowInPlaylistsPresenter` are shared and wired in `AppContainer`; `PlaylistFromSongCoordinator`
  and its toasts are shared and wired too. `SongNavigation` existed but was macOS-only; on iOS,
  Go to Artist went through `.cassetteNavigateToArtist`, which `MainTabView` handled by switching
  to the Home tab first — so it landed on Home rather than the stack on screen. The iOS full player
  opened Go to Album in a sheet and Go to Artist through the same Home-switching notification.
- **Missing on iOS.** (a) `ShowInPlaylistsButton` was macOS-only and nothing on iOS presented its
  sheet (the macOS root did). (b) The sheet file lived under `Views/Platform/macOS/` behind a macOS
  guard and had a desktop layout. (c) `CreatePlaylistFromSongButton` was macOS-only. (d) Go to
  Artist / Go to Album were not in the iOS row menu at all. (e) The full player had no Show in
  Playlists or Create Playlist from Song entry, and no toast overlay above the player (the app-wide
  one sits under the full-screen cover).
- **Changed.** `PushHomeDestinationAction` + `\.pushHomeDestination` moved out of the macOS-only
  `PlaylistSelection.swift` into `DesignSystem/Platform/PushHomeDestination.swift` and are now set
  on every iOS stack that can show song rows (Home, Search, Discover, each iPad library tab).
  `SongNavigation` is shared and `SongContextMenuItems` shows Create Playlist from Song,
  Go to Artist/Album and Show in Playlists on both platforms. `ShowInPlaylistsButton` is shared and
  can take a local `present` closure; `CreatePlaylistFromSongButton` is shared.
  `ShowInPlaylistsSheet.swift` moved to `Views/Browse/` (delete + add) and is shared: macOS keeps
  its layout, iOS gets a NavigationStack + list sheet with Done and the offline footer; picking a
  playlist closes the sheet and pushes it. `MainTabView` presents the app-wide sheet and routes the
  picked playlist through a new `pushOnCurrentTab`; its navigate-to album/artist/playlist handlers
  no longer switch to Home (an album handler is added; Discover got a path and a HomeDestination
  destination). The full player presents its own Show in Playlists sheet above the cover, shows
  Create Playlist from Song, opens Go to Album as a page instead of a sheet, and has a toast overlay.

### T6. Home on iOS (artist pins, unpin on delete, mood switch)
- **Already works on iOS.** `PinnedItemType.artist`, the Home pinned grid (`HomePinnedCard`: round
  artist cover, `.artistById` destination), offline filtering of artist pins, and the generic
  `PinService` (with its artist tests) are all shared, because the macOS commit put its Home work
  in shared files; only the macOS screens got their own pin buttons. The Smart Shuffle card was
  removed from the shared `HomeView`, so iOS already hides it (checked: no Smart Shuffle code left
  in `HomeView`). Unpinning a deleted playlist was added to the shared `PlaylistListView` (row and
  multi-delete paths) and shared `PlaylistDetailView`, so iOS already unpins. `MoodPreferences`,
  `MoodPlaylistService`'s enabled guard and `DiscoverView`'s "switched off shows no mood cards"
  guard are shared; only the Settings toggle was macOS-only.
- **Missing on iOS.** (a) No way to pin an artist from the iOS artist list (its rows/grid had no
  context menu) or from the iOS artist page (no pin control). (b) The iOS `SettingsView` had no
  "Create Mood Playlists" switch (only the macOS Integrations tab did).
- **Changed.** `ArtistListView` gives its indexed list, flat list and grid the shared
  `collectionContextMenu` for `.artist`, so long-press offers Pin to Home / Unpin from Home.
  `ArtistDetailView` watches the filtered `@Query<PinnedItem>` (same id scheme as macOS) and has a
  pin/unpin toolbar button that pins the artist and shows the confirmation. `SettingsView` gains a
  "Mood Playlists" section with the same `@AppStorage(MoodPreferences.enabledKey)` toggle and
  footer text as the macOS tab.

### T7. Listening history and queue on iOS
- **Already works on iOS.** The plays themselves are recorded by the shared `StatsService` /
  `PlayerService` path, and the grouping logic (`HistoryDay.group`, `HistoryDay.title`,
  `DisplayableSong(event:)`) is shared and has tests. `QueueView`'s iOS branch already holds the
  queue list, but the full player's inline queue is `InlineQueueList` with `queuePills` and a themed
  surface; it does not use `QueueView`. The macOS `QueueView` already has an Up Next/History
  segmented picker to copy.
- **Missing on iOS.** `ListeningHistoryView.swift` was wrapped in `#if os(macOS)` (and its rows used
  double-click), so no iOS surface could show it; the iOS full player's inline queue had no History
  segment. `ListeningHistoryTests.swift` was also macOS-only, so the grouping ran 0 tests on iOS.
- **Changed.** `ListeningHistoryView` is shared: the row uses single tap on iOS (haptic) and keeps
  the Mac's double-click; the iOS list hides the system list background so the player's dominant
  colour shows; the context menu stays the shared `SongContextMenuItems`. `FullPlayerView` gained a
  `@AppStorage("cassette.queueShowsHistory")` Queue/History segmented picker on both the flowing
  (iPhone) and wide (iPad) queue surfaces; History replaces the queue list while the pills and track
  header stay. `ListeningHistoryTests` was unguarded so the iOS suite runs the grouping tests.

### T8. Caches and stability — analysis only, no code change
Verdict: **shared and wired on iOS** in all three areas. The cache files and the seek-recovery
logic carry no platform guard, and the iOS screens reach them through shared services and view
models (`PlayerService` has platform guards for audio session/background behaviour elsewhere, but
none in the seek/recovery code). Evidence:

- **PageCache (album, artist, playlist pages).**
  `Cassette/App/AppContainer.swift:90` creates `PageCache(directory: inMemory ? nil :
  PageCache.defaultDirectory())` and injects that one instance into `ServerService` (line 91, used
  to clear a removed server's pages), `LibraryService` (line 101) and `PlaylistService` (line 151).
  `LibraryService` stores/reads album, artist and artistInfo pages
  (`Services/Implementations/LibraryService.swift:104-129, 610-625`); `PlaylistService` shares the
  same cache (`Services/Implementations/PlaylistService.swift:19-29, 44-82`).
  The iOS pages use the shared view models, and each seeds before its first frame:
  `AlbumDetailViewModel.seedFromCache()` calls `cachedAlbum` (`ViewModels/AlbumDetailViewModel.swift:54-59`),
  `ArtistDetailViewModel.seedFromCache()` calls `cachedArtist`/`cachedArtistInfo`
  (`ViewModels/ArtistDetailViewModel.swift:74-82`), `PlaylistDetailViewModel.seedFromCache()` calls
  `cachedPlaylist` (`ViewModels/PlaylistDetailViewModel.swift:116-121`). `seedFromCache()` is called
  from each `init`. There is no `#if os(...)` in `Services/Cache/PageCache.swift` or any of those
  four view models.
- **SongsLibraryCache.** `AppContainer.swift:73,76` creates it (disk directory unless in-memory);
  `SongsListView.swift:61-68` passes `container.songsLibraryCache` into `SongsListViewModel` on both
  platforms; the view model restores, checks freshness, pages and stores through it
  (`ViewModels/SongsListViewModel.swift:117-145` and its `restore`/`store` calls). The Songs screen
  is reachable on iPhone via Home > Library > Songs (`HomeView.swift:301`) and as an iPad tab
  (`MainTabView.swift:130`). `LibrarySearchIndexProvider` (typo search, T2) reads the same cache.
  No platform guard in `Services/Cache/SongsLibraryCache.swift` or `ViewModels/SongsListViewModel.swift`.
- **Seek-stall fix.** The fix is `SeekRecovery` (pure state, `Services/Implementations/SeekRecovery.swift`,
  no platform guard) owned by `PlayerService` (`PlayerService.swift:55`). Its call sites are shared:
  a user seek (`PlayerService.swift:1252-1277`), the held-seek application when the engine reports
  playing (line 2364), the stall watchdog (lines 1290-1330), engine-error recovery through
  `recoverFromSeekFailure()` and the displayed position while a seek is held (lines 1880-1893).
  `AppContainer.swift:141` creates that `PlayerService` for both platforms; the iOS player drives
  it. There are platform guards elsewhere in `PlayerService` (audio session, background behaviour),
  but none inside the seek/recovery code.
- **Tests are shared too.** `SeekRecoveryTests`, `PageCacheTests`, `PageCacheViewModelTests`,
  `PageCacheServiceTests` and `SongsLibraryCacheTests` contain no `#if os(...)`, so the iOS test
  target runs them; `PageCacheViewModelTests` covers album, artist and playlist revalidation and
  offline behaviour, and `SeekRecoveryTests` covers the seek paths.

No gap found, so no production code was changed for T8.

## Ready for check

### T1. Library agent settings on iOS — ready
Files changed:
- `Cassette/Views/Settings/SettingsView.swift` — Library Agent row in `integrationsSection()`.
- `Cassette/Views/Settings/LibraryAgentSettingsView.swift` — iOS keyboard/autocorrection
  modifiers and inline navigation title.

Tests: no new test file. The task adds UI wiring and iOS-only view modifiers, no new logic; the
logic it relies on is already covered by `CassetteTests/LibraryAgentClientTests.swift`:
`addressesAreParsedLeniently` (suite "Library agent client") and
`savedConfigSurvivesARelaunchAndForgetClearsIt` (suite "Library agent service"). Worth running both
suites to confirm persistence is intact. The wiring itself (row present, link opens the view) is
covered by the manual checklist.

Manual UI checklist (iPhone Simulator, portrait, signed in to the test server):
1. Home tab > tap the "…" button (top right) > Settings. The Settings list opens with an
   "Integrations" section.
2. In "Integrations" there is a "Library Agent" row with a purple wand icon, between ListenBrainz
   and AudioMuse (AudioMuse moves one row down compared with before).
3. Tap "Library Agent". The screen is titled "Library Agent" (inline, small title), shows the
   explanatory paragraph, then "Connection" with Name / Address / Token fields, with no "Forget"
   button while nothing is configured (empty state).
4. Tap the Address field. The keyboard is the URL layout (keys for "/" and ".com"), no
   autocorrection bar suggestion, the first typed character is not auto-capitalised. Type
   `192.0.2.10:8080` and check the text is exactly that.
5. Tap the Token field, type an arbitrary token. The first character is not auto-capitalised and no
   autocorrect suggestion appears.
6. With the keyboard up, scroll the form: all three fields and the "Test & Save" row scroll above
   the keyboard; nothing is clipped at the left/right edges. Without a reachable agent in the
   Simulator, set the Address to `127.0.0.1:1` and tap "Test & Save": a red failure line appears
   promptly and the entered values stay in the fields (expected; do not treat as a defect).
7. Enter a long agent name (about 60 characters) in Name: the field scrolls/wraps per the standard
   text field, the row is not clipped, and the back button still works.
8. Switch to dark appearance (Settings > Display & Brightness > Dark) and reopen Settings >
   Library Agent: paragraph, field labels and status line are legible on the grouped form; no
   white-on-white or invisible text.
9. Play a track so the mini player is visible, then open Settings > Library Agent and scroll to the
   bottom: the "Test & Save" row can be scrolled clear of the mini player, not hidden behind it.
10. Real-agent save/relaunch (owner, on a real iPhone; the Simulator has no agent): enter the real
    address and token in Settings > Library Agent, tap "Test & Save"; the footer shows "Connected"
    in green and a "Forget" button appears. Force-quit the app from the app switcher, relaunch,
    return to Settings > Library Agent: name, address and token are still filled, footer says
    "Connected", "Forget" is present. Tap "Forget": fields clear and it stays cleared after another
    relaunch. (Verifier: only steps 1-9 are possible in the Simulator.)
11. macOS unchanged: Cassette > Settings > Integrations > Library Agent still opens the sheet with
    the "Close" button and the same fields.

### T2. Search on iOS — ready
Files changed:
- `Cassette/Views/Main/AddToLibrarySection.swift` — the whole file is now shared (macOS guard
  removed); in-library candidates navigate with `NavigationLink` on iOS; iOS 44 pt "Add" target;
  the manual chevron is macOS-only.
- `Cassette/Views/Main/SearchView.swift` — `SearchNoResultsView`, the Add to Library row after
  partial results, and `AcquisitionPoller` are no longer macOS-only.
- `Cassette/Views/Main/MainTabView.swift` — iOS search tab gets `.searchSuggestions` with
  `RecentSearchSuggestions` and an `.onSubmit(of: .search)` recorder.
- `CassetteTests/AddToLibraryTests.swift` — `tracksAndAlbumsAreBothKept` now also asserts the
  agent's order is preserved (tracks first, then albums).

Tests: no new test file; the task unblocks shared code whose suites already exist and run on iOS.
Run:
- `FuzzySearchTests` — suites "Fuzzy search — matching", "Fuzzy search — ranking", "Fuzzy search —
  albums and artists", "Fuzzy search — merging server results", "Fuzzy search — word scores",
  "Recent searches". `typos()` covers "swapped and wrong letters forgiven in longer words";
  `RecentSearchesStoreTests` covers ordering, refinement, limits, per-server and relaunch.
- `LibrarySearchIndexProviderTests` — suites "Library search index provider" and
  "SearchViewModel — fuzzy results"; `typoFindsTheTrack()` covers the misspelt-query path end to end.
- `AddToLibraryTests` — suites "Add to library: finding candidates" (including the tightened order
  assertion) and "Add to library: following an addition".
Mutation checks if wanted: remove the `indexProvider:` argument in `SearchView.onAppear` →
`typoFindsTheTrack` fails; drop the `guard queries.first != cleaned` line in
`RecentSearchesStore.record` → "newest first, repeats moved to the front whatever their case"
fails; change `Array(found.prefix(Self.maxCandidates))` to `Array(found.sorted { ... })` → the
order assertion in `tracksAndAlbumsAreBothKept` fails.

Manual UI checklist (iPhone Simulator, portrait, signed in to the test server; light appearance
unless stated):
1. Home tab > tap the Search tab (bottom bar). Tap the search field. With no searches recorded yet
   the field is empty and the "Search your library" empty state is visible; no "Recent Searches"
   section yet.
2. Type a deliberately misspelt artist name from the test library, swapping or dropping one letter
   in a word of five or more letters (for example `beatels` for "The Beatles", `kendrik lamar` for
   "Kendrick Lamar"). The "Artists" section lists the correct artist and the "Songs"/"Albums"
   sections show their matches; the spinner stops and the keyboard stays usable.
3. Tap that artist result, then tap Back. Clear the field. Tap the field again (focused, empty): a
   "Recent Searches" suggestion appears with a clock icon and the query from step 2. Tap it: the
   field fills with that query and the same results come back.
4. Clear the field again, focus it: the "Recent Searches" suggestion is there, with a "Clear Recent
   Searches" row. Tap "Clear Recent Searches": the suggestion and that row disappear. Force-quit and
   relaunch the app, open Search, focus the field: still no recent searches.
5. Empty state: type `zzzzqqq`. "No results" / "Try a different search term." is shown. With no
   library agent configured in the Simulator, there is no "Add to Library" section below it.
6. Keyboard up: with the keyboard visible, type a query that has results and scroll to the bottom of
   the list — sections and the mini player margin are visible, nothing is hidden behind the
   keyboard; dismiss the keyboard by scrolling.
7. Long query: type a 60-character query. The field scrolls horizontally, the row title in any "Add
   to Library" row truncates with an ellipsis instead of clipping the row, and Back still works.
8. Dark appearance: switch to dark (Settings > Display & Brightness > Dark), repeat steps 2 and 5:
   sections, the "No results" state and the search suggestions are legible.
9. Mini player: play a track first, then search; scroll a results list to the bottom — the last row
   stays above the mini player and can be reached.
10. Real-agent steps (owner, real iPhone; the Simulator has no agent): configure the library agent in
    Settings, then search for something the library does not have. Under "No results" an "Add to
    Library" section shows a `Find "<query>"` row. Tap it: a spinner shows, then up to six
    candidates appear — up to 3 tracks first, then up to 3 albums. Track subtitles read
    "Artist · Album"; album subtitles read "Artist · Album", or "Artist · EP · 2004" / "Artist ·
    Single · 2004" / "Artist · Compilation · 2004". Tap "Add" on a new candidate: the row shows
    "Queued", then "Downloading…" / "Importing…", then "Added" (or "Added 3/10", or "Failed"); a
    toast "Added <title>" appears when it lands. A candidate already in the library shows
    "In Library"; tapping that row opens its album page on the iOS navigation stack (Back returns
    to search). Changing the query resets the section to the `Find` row.
11. Also with the agent configured, search a query that *does* have results and scroll to the
    bottom: an "Add to Library" section with the `Find` row follows the songs, and is not hidden
    behind the mini player.
12. macOS unchanged: open the macOS search sidebar; with the field empty the recent searches still
    appear as suggestions; typing still merges fuzzy results; the Add to Library section still
    appears and starts an addition.

### T3. Playlist list on iOS — ready
Files changed:
- `Cassette/Views/Browse/PlaylistListView.swift` — "+" is one shared Menu with New Folder…;
  folder-name request/sheet shared; folder actions environment set on the iOS list and grid;
  folder rename/delete and create/rename helpers shared.
- `Cassette/DesignSystem/Components/PlaylistGridCell.swift` — folder environment and Move to
  Folder items shared with iOS.
- `Cassette/DesignSystem/Components/PlaylistFolderViews.swift` — comments updated; naming sheet
  full width on iOS, fixed 320 pt on macOS.

Tests: no new test file. The task enables existing, already-tested logic in the iOS UI; the store,
layout, pruning, per-server scoping and subtitle formatting are unchanged and covered. Run these
suites (Swift type names):
- `PlaylistFolderStoreTests`, `PlaylistFolderLayoutTests`, `PlaylistListFolderViewModelTests`
  (creation, rename, delete, move in/out, collapse, per-server, prune, sectioning, on-screen order).
- `PlaylistSubtitleTests` (creation-date subtitle).
- `PlaylistListFilterTests` (folder layout and filter together).
Mutation checks if wanted: remove `folderStore?.prune(existing:)` from `PlaylistListViewModel.load`
→ "A successful load prunes playlists the server no longer has" fails; make
`PlaylistFolderLayout.make` leave folder playlists ungrouped → "Playlists land in their folder, and
the rest stay ungrouped" fails; make `PlaylistSubtitle.text` drop the date → "The subtitle joins the
track count and the date" fails.

Manual UI checklist (iPhone Simulator, portrait, signed in to the test server, light appearance
unless stated; the Playlists screen is Home tab > Library > Playlists):
1. Open Playlists. Existing playlists are listed. Each row's second line reads "<n> tracks ·
   Created <date>" (or just "<n> tracks" when the server gave no date); a playlist created today
   also shows the time.
2. Tap "+" (top right). A menu appears with "New Playlist…" and "New Folder…", and "Playlist from a
   Description…" only if a library agent is configured. Tap "New Folder…".
3. The naming sheet opens: a "New Folder" title, a "Folder Name" field focused with the keyboard
   up, and Cancel/Create, all visible above the keyboard. Type "Road trips" and tap Create. The
   sheet closes; a "Road trips" folder header (folder icon, name, count 0) appears above the
   remaining playlists, which now sit under a "Playlists" header. Nothing is clipped at iPhone
   width.
4. Tap the "Road trips" header once: its chevron turns to point right and the folder collapses
   (count stays 0 now). Tap again: it expands. Relaunch the app, reopen Playlists: the collapsed
   state is remembered if you left it collapsed.
5. Long-press a playlist row: the menu shows Play, Shuffle, Play Next, Add to Queue, Move to
   Folder, Pin to Home and Delete Playlist. Tap "Move to Folder", then the "Road trips" toggle:
   the row moves under the folder and the header count becomes 1.
6. Long-press the "Road trips" header: "Rename…" and "Delete Folder (Keeps Playlists)" appear. Tap
   "Rename…", replace the name with 60 characters, tap Rename: the header shows the long name
   truncated with an ellipsis, the row is not clipped, and the keyboard/sheet dismissed cleanly.
7. Rename it back to "Road trips". Long-press the header > "Delete Folder (Keeps Playlists)": the
   header disappears, and the playlist is back in the ungrouped "Playlists" section (the playlist
   itself was not deleted).
8. Move out: create a new folder and move a playlist into it (steps 2 and 5). Long-press that same
   row again: "Remove from Folder" is offered; tap it: the row returns to the ungrouped section and
   the folder count drops.
9. Play/shuffle/queue from the menu: long-press a playlist > Play — playback starts and the mini
   player appears. Repeat with Shuffle (the order differs) and Add to Queue (the queue grows, and
   the playlist's name is kept as the queue source where the app shows it).
10. Empty state: create a folder and move its only playlist back out; the folder header stays
    visible with count 0 and no rows under it. Delete the folder afterwards.
11. Dark appearance: switch to dark (Settings > Display & Brightness > Dark), reopen Playlists and
    repeat steps 2-6: headers, chevron, counts and naming sheet are legible.
12. Mini player: with a track playing, scroll the Playlists list to the bottom: the last row can be
    scrolled clear of the mini player, not hidden behind it.
13. iPad check (regular width, grid layout): folder headers render in the grid, tapping one
    collapses/expands its cells, long-pressing a grid cell offers Move to Folder, and long-pressing
    a folder header offers Rename/Delete.
14. macOS unchanged: on the Mac, folders can still be created from "+", filled by drag and drop or
    the context menu, renamed/deleted from the header, and multi-select still acts on the
    selection.

### T4. Playlist page on iOS — ready
Files changed:
- `Cassette/Views/Browse/PlaylistDetailView.swift` — iOS facts grid in the header; pin/unpin
  toolbar button; "…" page menu with Rename Playlist… and Suggest New Adds; shared
  `fetchSuggestions()`; suggestions state and panel row shared; Rename alert.
- `Cassette/Views/Browse/PlaylistSuggestionsPanel.swift` — moved from
  `Views/Platform/macOS/PlaylistSuggestionsPanel.swift` (delete + add; the verifier must stage the
  move), macOS guard removed, iOS-only compact header/row treatment. macOS branch unchanged.

Tests: no new test file; the task wires shared, already-tested logic into the iOS page. Run these
suites (Swift type names):
- `PlaylistSummaryTests` — seed, length, mood, BPM and the header rows (`facts()`).
- `PlaylistRenamerTests` — the rename reaches the server, the pin and the agent.
- `PlaylistBadMatchTests` — Remove from Playlist is the agent's bad-match signal.
- `PlaylistSuggestionsTests` — the Suggest New Adds model (fetch, add, reject, close, generations).
- `PinServiceTests` — pin/unpin and the display-name update a rename performs.

Mutation checks if wanted: drop the `pinService?.updateDisplayName(...)` line in
`PlaylistRenamer.rename` → a rename test fails; make `PlaylistSummary.facts()` always include a
Mood row → "A playlist with no tags and no seed only says its length" fails; make
`PlaylistSuggestionsModel.add` skip `reportAdded` → the add test's report assertion fails.

Manual UI checklist (iPhone Simulator, portrait, signed in to the test server, light appearance
unless stated; the page is Home tab > Library > Playlists > tap a playlist):
1. The hero shows cover, playlist name, "by <owner>", "<n> songs · Updated …". Under it, a
   Seed / Length / Mood / Average BPM block appears when there is data (Seed only for a playlist
   whose comment says "like <song>"; Mood/BPM need tagged tracks; rows with no data are absent). A
   playlist with no tags and no seed shows only Length.
2. Rename: tap the "…" toolbar button > "Rename Playlist…". An alert shows the current name with the
   keyboard up; clear it and type a new name, tap Rename. The title updates at once; Back shows the
   new name in the Playlists list; relaunch keeps it. Open the menu again, change the name and tap
   Cancel: nothing changes.
3. Pin: tap the pin button in the toolbar — a toast "Pinned to Home" appears and the icon becomes a
   filled pin. Home shows the playlist among pins. Tap again: it unpins and Home loses it. Pin it
   from the playlist list's long-press menu, open the page: the toolbar pin is filled.
4. Remove from Playlist: swipe left on a track → "Remove from Playlist"; long-press another track →
   "Remove from Playlist" in the menu. Either removes it; the song count and header update. (With a
   real library agent the removal is reported as a bad match; the Simulator has no agent.)
5. Suggest New Adds, no agent configured: the "…" menu shows only "Rename Playlist…"; there is no
   Suggest item.
6. Suggest New Adds, with the library agent configured (owner / real agent; not possible in the
   Simulator): "…" > "Suggest New Adds". A panel appears under the header titled
   "Suggestions from <agent>", first "Asking <agent>…", then up to five rows, each with cover,
   title, "Artist · Album · reason" and Add / thumbs-down; the header has Play All / Suggest More /
   Close icons. Tapping a row plays it without changing the playlist. Add removes the row, adds the
   song to the playlist and shows a toast; thumbs-down removes the row; Suggest More fetches a new
   batch; Close hides the panel.
7. Empty playlist: the "Empty Playlist" state shows; the "…" menu (Rename; Suggest if the agent is
   configured) and the pin button still work.
8. Long name: use a 60-character playlist name. The hero title wraps to two lines without clipping,
   and the rename alert shows the long name with the keyboard up.
9. Dark appearance: switch to dark (Settings > Display & Brightness > Dark) and reopen the page:
   facts, toolbar icons, alert and (with the agent) the suggestions panel are legible.
10. Mini player: play from the page, scroll the track list to the bottom: the last row can be
    scrolled clear of the mini player.
11. In-place edit still works: pencil > change the name/tracks > checkmark; the name commits through
    the same renamer (list and pin follow).
12. macOS unchanged: the macOS playlist page still renames by double-clicking the title, has its pin
    button, its sparkles Suggest New Adds button and panel (the panel file moved but the macOS code
    path is the same), and its Remove from Playlist context menu.

### T5. Song actions on iOS — ready
Files changed:
- `Cassette/DesignSystem/Platform/PushHomeDestination.swift` — new; the shared environment action
  moved here from the macOS-only `PlaylistSelection.swift`.
- `Cassette/DesignSystem/Components/PlaylistSelection.swift` — the two declarations above removed.
- `Cassette/DesignSystem/Components/SongRow.swift` — `SongNavigation` shared; the row menu shows
  Create Playlist from Song, Go to Artist/Album and Show in Playlists on iOS too.
- `Cassette/DesignSystem/Components/ShowInPlaylistsButton.swift` — shared, optional `present`
  closure for the full player.
- `Cassette/DesignSystem/Components/CreatePlaylistFromSongButton.swift` — shared.
- `Cassette/Views/Browse/ShowInPlaylistsSheet.swift` — moved from
  `Views/Platform/macOS/ShowInPlaylistsSheet.swift` (delete + add, stage the move); shared, with an
  iOS NavigationStack/list layout, the offline footer and an optional `onSelect`.
- `Cassette/Views/Main/MainTabView.swift` — sets the push action on the Home/Search/Discover and
  iPad library stacks; presents the app-wide Show in Playlists sheet; navigate-to album/artist/
  playlist push onto the tab on screen instead of switching to Home; `discoverPath`.
- `Cassette/Views/Main/DiscoverView.swift` — registers `HomeDestination` destinations (iOS).
- `Cassette/Views/Main/FullPlayerView.swift` — Show in Playlists (local sheet) and Create Playlist
  from Song in the menu; Go to Album posts the album notification (no more sheet); toast overlay.

Tests: no new test file; this combines already-tested shared logic with navigation wiring. Run:
- `PlaylistMembershipIndexTests` — the per-server index, saved answers, stale/offline answers,
  refresh rules.
- `PlaylistFromSongCoordinatorTests` — build a playlist from a song, keep it, report each step.
- `PlaylistBadMatchTests` — Remove from Playlist still reports the bad match.
Mutation checks if wanted: make `PlaylistMembershipIndex.playlists(containing:)` ignore
`changed`/`songCount` → its refresh tests fail; skip `agent.keepPlaylist` in
`PlaylistFromSongCoordinator.finish` → the coordinator's keep test fails.

Manual UI checklist (iPhone Simulator, portrait, signed in to the test server, light appearance
unless stated):
1. Home > Library > Playlists > open a playlist with tracks. Long-press a track: the menu shows
   Play, Play Next, Add to Queue, Instant Mix, Create Playlist from Song (only with a library agent
   configured), Go to Artist, Go to Album (when the track has ids), Share, Add to Playlist…,
   Show in Playlists…, Remove from Playlist, Download.
2. Tap Go to Artist: the artist page pushes on this stack; Back returns to the playlist (not
   Home). Repeat with Go to Album in a different track: the album page pushes; Back returns.
3. Tap Show in Playlists… on a track that is in at least one playlist: a sheet opens with the song
   title and artist, a list of playlists (cover, name, "<n> songs", ×count when duplicated) and
   Done. Pick one: the sheet closes and that playlist page opens on the current stack; Back returns
   to the first playlist. On a track that is in no playlist the sheet shows "Not in any playlist".
4. If a track was looked up while online, turn the server off (Simulator: disable network) and open
   Show in Playlists again: the saved answer appears with "Offline — last checked …" at the bottom.
   (Skip if the Simulator cannot be taken offline cleanly; note it as untested.)
5. Long names: use a long song/artist name; the menu row and the sheet header truncate with an
   ellipsis, no clipped rows.
6. Play a track, open the full player, tap "…": the menu shows Go to Album, Go to Artist, Add to
   Playlist…, Show in Playlists…, Create Playlist from Song (agent only), Share, Instant Mix and
   Smart Shuffle.
7. From the full player, tap Go to Artist: the player closes and the artist page opens on the tab
   you were on; Back returns to the page you were on that tab (playlist/album/search/discover), not
   Home. Repeat starting from the Search tab and from Discover (Discover should show the page, not
   land on Home).
8. From the full player, tap Go to Album: the player closes and the album page opens (it is a page
   now, not a sheet); Back returns to where you were.
9. From the full player, tap Show in Playlists…, pick a playlist: the player closes and the playlist
   opens on the current stack. Dismissing the sheet without picking leaves the player open.
10. Create Playlist from Song (owner, real library agent; the Simulator has none): from a row menu
    and from the full player. A toast "<agent> is building a playlist from <song>…" appears (the
    full player now has its own toast layer); when the agent lands it, a "Created <name>" toast with
    a chevron appears and tapping it opens the playlist. A failure shows an error toast.
11. Dark appearance: the sheet list, the "Not in any playlist" state, the offline footer and the
    full player menu icons stay legible.
12. Mini player: with the player closed but a track playing, open Show in Playlists from a row; the
    sheet is over the mini player and no row is hidden behind it. A toast raised from a row sits
    above the mini player.
13. macOS unchanged: rows and the player still push Go to Album/Artist on the detail stack, the
    player bar still offers Show in Playlists and Create Playlist from Song, and the sheet still
    opens and picks a playlist.

### T6. Home on iOS — ready
Files changed:
- `Cassette/Views/Browse/ArtistListView.swift` — the indexed list, flat list and grid rows get the
  shared `collectionContextMenu` for `.artist` (Pin to Home / Unpin from Home).
- `Cassette/Views/Browse/ArtistDetailView.swift` — filtered `@Query<PinnedItem>` and a pin/unpin
  toolbar button (pins the artist, confirms with a toast).
- `Cassette/Views/Settings/SettingsView.swift` — "Mood Playlists" section with the
  `MoodPreferences.enabledKey` toggle and footer.

Tests: no new test file; the logic is already shared and covered. Run:
- `PinServiceArtistTests` — artist pins use the `artist:` id, count toward the six-pin limit, unpin
  closes the gap, and rename updates the displayed name.
- `MoodPlaylistServiceTests` — "switched off in Settings, nothing is created or refreshed" and
  "switched back on, the next run builds the playlists again".
Mutation checks if wanted: make `PinService.pin` refuse `.artist` → the artist pin tests fail;
remove the `preferences.isEnabled` guard in `MoodPlaylistService.runWeeklySyncIfNeeded` → "switched
off in Settings, nothing is created or refreshed" fails.

Manual UI checklist (iPhone Simulator, portrait, signed in to the test server, light appearance
unless stated):
1. Home > Library > Artists (list mode): long-press an artist row. The menu shows "Pin to Home"
   (and no Play/Add to Queue actions); tapping it shows "Pinned to Home" and Home now has a round
   artist card with the artist's name. Tap the card: the artist page opens.
2. Switch the artist list to grid (top-right toggle) and repeat: long-press a grid artist, pin it,
   Home shows the round card. Long-press a pinned artist again: the menu offers "Unpin from Home";
   tap it and the card leaves Home.
3. Open an artist page. The toolbar has a pin button (outline); tap it: the icon fills, "Pinned to
   Home" appears, Home shows the artist. Pin the same artist from the list first, then open the
   page: the toolbar pin is already filled and offers Unpin.
4. Limit: pin six items (mix of albums, playlists, artists); attempting a seventh pin shows the
   "Pin Limit Reached" alert. Unpin one, then pin the artist.
5. Delete a pinned playlist: pin a playlist, open it, delete it (Edit > trash / page menu delete).
   The playlist disappears from Home too, with no dead card; relaunch keeps it gone.
6. Mood switch: Home > "…" > Settings > "Mood Playlists". "Create Mood Playlists" is on. Turn it
   off; force-quit and relaunch; it is still off. Go to Discover: no mood cards are shown (after
   the screen reloads; the section is absent). Turn it back on and revisit Discover after a sync:
   mood cards return when the weekly cycle builds them (owner/real-server check for the sync).
7. Long names: a pinned artist with a long name truncates its Home card label with an ellipsis; the
   artist page pin button stays reachable at the navigation bar edge.
8. Empty state: with no pins, Home shows no "Pinned" section; with no artists, the artist list shows
   "No Artists".
9. Dark appearance: Home pinned artist card, the artist page toolbar pin and the Settings toggle
   are legible.
10. Mini player: with a track playing, scroll Home's pinned grid and the artist list to the bottom;
    the last rows can be scrolled clear of the mini player.
11. macOS unchanged: artist pin from the grid context menu and the artist detail toolbar, unpin on
    playlist delete, the mood switch in macOS Settings > Integrations, and no Smart Shuffle card on
    Home.

### T7. Listening history on iOS — ready
Files changed:
- `Cassette/Views/Main/ListeningHistoryView.swift` — shared (macOS guard removed): single tap on
  iOS, double-click kept on macOS; iOS hides the list background over the player's colour; same
  rows and context menu.
- `Cassette/Views/Main/FullPlayerView.swift` — Queue/History segmented picker in the inline queue
  (flowing and wide layouts), remembered under `cassette.queueShowsHistory`; History swaps the
  queue list for `ListeningHistoryView` while the queue pills/header stay.
- `CassetteTests/ListeningHistoryTests.swift` — unguarded so the iOS suite runs the grouping tests.

Tests: no new test file; the grouping and song-rebuild logic existed and is now covered on iOS.
Run `ListeningHistoryTests` (2 tests). Mutation checks if wanted: make `HistoryDay.group` append all
events to one day → `groupsNewestFirstEventsByDayWithFriendlyTitles` fails; make
`HistoryDay.title` always return the formatted date → its Today/Yesterday assertions fail.

Manual UI checklist (iPhone Simulator, portrait, signed in to the test server, light appearance
unless stated):
1. Play one or two tracks long enough for them to be recorded (about 30 seconds, or let them end).
2. Open the full player (tap the mini player), then tap the list icon (accessibility label "Queue")
   in the bottom toolbar. The queue surface appears with a segmented control showing "Queue" and
   "History", the queue pills (shuffle/repeat/auto-extend) above it and the current track/album
   header below it.
3. Tap "History". The queue list is replaced by this device's plays grouped by day: a "Today"
   section (and "Yesterday"/dated sections if the device has older plays), newest first, each row
   with cover, title, artist and play time. Text is legible on the player's dominant colour.
4. Tap a history row: the song starts playing (single tap; a light haptic). Long-press a row: the
   usual song menu (Play, Play Next, Add to Queue, Go to Artist/Album, Show in Playlists…).
5. Tap "Queue": the up-next list returns unchanged, with the status line. Close and reopen the full
   player, and relaunch the app: the chosen segment is remembered.
6. No history yet (fresh install): "No History Yet" / "Songs you listen to for 30 seconds or more
   show up here."
7. Empty queue: select "Queue" with nothing after the current track: "Nothing up next".
8. Long titles/artists truncate with an ellipsis; the rows are not clipped and the footer transport
   is not covered.
9. Light and dark cover art: switch tracks to a light cover then a dark one, open History and check
   the rows and section headers stay legible (the list follows the cover's luminance).
10. iPad / regular width (if available): the wide player's queue column shows the same
    Queue/History picker and the history list.
11. macOS unchanged: the macOS queue's Up Next/History picker still works and History still opens a
    song by double-click and the right-click menu.

## Check results

### T7 (2026-12-06, verifier) — build attempt 1: FAILED, fixed
- iOS build failed: `Cassette/Views/Main/ListeningHistoryView.swift:188:18: error: invalid
  redeclaration of 'play()'`. Cause: `HistoryRow` already has a stored property `play:
  HistoryPlay`, and the new private helper was also called `play()`.
- Fix (agent, not committed): renamed the helper to `playSong()` and its two call-site tap
  gestures. Re-read the T7 diff for the same kind of collision: `queueSegmentPicker` and
  `showsHistory` in `FullPlayerView`, and `HistoryRow` / `HistoryPlay` / `HistoryDay` /
  `DisplayableSong.init(event:)` are each declared only once. Ready for check again.

### T1 (2026-12-06, verifier)
- iOS Simulator build: BUILD SUCCEEDED, rc=0, no warnings or errors printed.
- macOS build: BUILD SUCCEEDED, rc=0 (shared `LibraryAgentSettingsView` change).
- Tests: `LibraryAgentClientTests` and `LibraryAgentServiceTests`, 12 test cases, all passed, rc=0
  (includes `savedConfigSurvivesARelaunchAndForgetClearsIt` and `addressesAreParsedLeniently`).
- Manual checklist (1-9): NOT walked in the Simulator in this check. Left open for the owner to
  confirm on a device or a later simulator pass. Code review of the diff: the new modifiers sit
  inside `#if os(iOS)` where they are iOS-only, and `navigationBarTitleDisplayModeInline()` exists
  in `DesignSystem/Platform/NavigationTitle+Cassette.swift`.
- Result: PASS on build and tests. T1 accepted.

### T2 (2026-12-06, verifier)
- iOS Simulator build: BUILD SUCCEEDED, rc=0. The build filter printed no warnings from the app target.
- macOS build: BUILD SUCCEEDED, rc=0.
- Tests: 45 test cases, 0 failed, rc=0 (suites by their Swift type names: `FuzzySearchMatchingTests` 10,
  `FuzzySearchRankingTests` 5, `FuzzySearchDerivedTests` 3, `FuzzySearchMergeTests` 4, `FuzzyWordMatchTests` 5,
  `RecentSearchesStoreTests` 4, `LibrarySearchIndexProviderTests` 5, `SearchViewModelFuzzyTests` 3,
  `AddToLibraryViewModelTests` 6).
- Note for the implementer: the suite names in the Ready-for-check entry are display names. The test
  filter takes type names (`FuzzySearchMatchingTests`, not "Fuzzy search — matching"). A filter that
  matches nothing still prints success, so always count the lines.
- Test-target warnings: `SongsLibraryCacheTests.swift` prints "main actor-isolated property 'now' can not
  be referenced from a Sendable closure". That file is not changed on this branch, so it predates T2.
  Logged as an open question, not fixed here.
- Not done in this check: the mutation checks (the verifier breaks one line to see a test fail) and the
  manual Simulator walk (checklist 1-9). Both are open.
- Result: PASS on build and tests. T2 accepted pending the manual walk.

### T3 (2026-12-06, verifier)
- iOS Simulator build: BUILD SUCCEEDED, rc=0, no errors or warnings from the app target.
- macOS build: BUILD SUCCEEDED, rc=0.
- Tests: 33 test cases, 0 failed, rc=0: `PlaylistSubtitleTests` 6, `PlaylistFolderStoreTests` 15,
  `PlaylistFolderLayoutTests` 7, `PlaylistListFolderViewModelTests` 5.
- Mutation checks and the manual Simulator walk are not done in this check (open, as for T2).
- Result: PASS on build and tests. T3 accepted pending the manual walk.

### T4 (2026-12-06, verifier)
- iOS Simulator build: BUILD SUCCEEDED, rc=0, no errors or warnings.
- macOS build: BUILD SUCCEEDED, rc=0.
- Tests: 28 test cases, 0 failed, rc=0: `PlaylistSuggestionsTests` 9, `PlaylistBadMatchTests` 9,
  `PlaylistRenamerTests` 5, `PinServiceArtistTests` 5.
- Verifier change: `PlaylistSuggestionsPanel` now has the macOS `Spacer()` restored exactly as it was
  (`Spacer(minLength: 0)` only under iOS), and the move is staged, so git sees one delete and one add.
- Mutation checks and the manual Simulator walk: not done (open, as for T2 and T3).
- Result: PASS on build and tests. T4 accepted pending the manual walk.

### T5 (2026-12-06, verifier)
- iOS Simulator build: BUILD SUCCEEDED, rc=0, no errors or warnings.
- macOS build: BUILD SUCCEEDED, rc=0.
- Tests on iOS: 28 test cases, 0 failed, rc=0: `PlaylistFromSongCoordinatorTests` 12,
  `PlaylistMembershipIndexTests` 16.
- `PlaylistSelectionRulesTests` ran 0 tests on iOS. The file is wrapped in `#if os(macOS)`, so it is
  macOS-only and is not run by the iOS suite. Not a failure; it needs a macOS test run to cover it.
  Open: the verifier has no macOS test command yet.
- Mutation checks and the manual Simulator walk: not done (open).
- Result: PASS on build and tests (iOS suites). T5 accepted pending the manual walk.

### T6 (2026-12-06, verifier)
- iOS Simulator build: BUILD SUCCEEDED, rc=0, no errors or warnings.
- macOS build: BUILD SUCCEEDED, rc=0.
- Tests: 30 test cases, 0 failed, rc=0: `MoodPlaylistServiceTests` 22, `PinServiceArtistTests` 5,
  `MoodCycleTests` 3.
- Mutation checks and the manual Simulator walk: not done (open).
- Result: PASS on build and tests. T6 accepted pending the manual walk.

### T7 (2026-12-06, verifier)
- First iOS build: FAILED. `Cassette/Views/Main/ListeningHistoryView.swift:188:18: error: invalid
  redeclaration of 'play()'`. The new `play()` clashed with the `play` property of `HistoryRow`.
- Fix (implementer): renamed the function to `playSong()` and updated both tap gestures.
- iOS Simulator build after the fix: BUILD SUCCEEDED, rc=0.
- macOS build: BUILD SUCCEEDED, rc=0.
- Tests: `ListeningHistoryTests`, 2 test cases, 0 failed, rc=0.
- Mutation checks and the manual Simulator walk: not done (open).
- Result: PASS on build and tests after the fix. T7 accepted pending the manual walk.

## Decisions (with reasons)
- 2026-12-06: the implementing agent runs in a container without a Swift toolchain and without
  commit rights, so a separate verifier builds, tests, installs in the Simulator and commits.
- 2026-12-06: new iOS-only views go in `Cassette/Views/Platform/iOS/`; shared logic stays shared.
- 2026-12-06 (T2): in-library library-agent candidates navigate with `NavigationLink(value:
  HomeDestination.albumById(...))` on iOS instead of extending the macOS-only
  `pushHomeDestination` environment to iOS. The search stack already registers that destination, so
  this is the smaller change; T5 can unify the two when "Go to Album" is ported.
- 2026-12-06 (T2): recent searches on iOS reuse the macOS `RecentSearchSuggestions` view through
  `.searchSuggestions`, rather than adding a second list to the empty search content. It stays the
  only view that reads `RecentSearchesStore`, which keeps search navigation free of the
  observation cascade documented at the top of `SearchView.swift`.
- 2026-12-06 (T3): iOS moves playlists with the long-press "Move to Folder" menu rather than drag
  and drop; the brief allows "a long-press menu or a swipe", and extending playlist drag to touch
  would be a separate piece of work.
- 2026-12-06 (T3): the iOS "+" is now always a menu (as on macOS) instead of a plain button when no
  library agent is configured, because "New Folder…" has to live somewhere reachable. This costs
  one extra tap to create a playlist on iOS.
- 2026-12-06 (T4): the iOS page menu (toolbar "…") carries Rename and Suggest New Adds instead of
  adding a sparkles button to the hero's action row, which already holds shuffle, Play and the
  download control at iPhone width. The rename commits through the same `PlaylistRenamer` as the
  in-place editor.
- 2026-12-06 (T4): `PlaylistSuggestionsPanel` moved from `Views/Platform/macOS/` to `Views/Browse/`
  and became shared, as T4 asks. Its macOS branch is unchanged; the iOS branch is a compact
  treatment of the same panel rather than a second implementation.
- 2026-12-06 (T5): song rows push through the shared `\.pushHomeDestination` environment (now set
  by every iOS stack with rows), while the full player and its sheets go through the existing
  `.cassetteNavigateTo…` notifications, whose tab handlers now push onto the tab on screen instead
  of switching to Home. This mirrors the macOS fix and needs no second navigation channel.
- 2026-12-06 (T5): the full player presents its own `ShowInPlaylistsSheet` (with the local
  `present`/`onSelect` hooks) because the app-wide sheet sits under the full-screen cover. Picking
  a playlist closes the sheet, closes the player and pushes the playlist on the current tab.
- 2026-12-06 (T5): `ShowInPlaylistsSheet.swift` moved to `Views/Browse/` and is shared like the
  suggestions panel, instead of a second iOS sheet. The macOS layout is guarded and unchanged.

- 2026-12-06 (T4): `PlaylistSuggestionsPanel` moved from `Views/Platform/macOS/` to `Views/Browse/`
  so iOS can use it. It is a do-not-touch area, so an Opus agent was consulted: moving is allowed
  because T4 names this panel as shared code, and it avoids duplicating the struct. The macOS
  `Spacer()` was restored exactly, so macOS behaviour is unchanged.

- 2026-12-06 (T5): `ShowInPlaylistsSheet` moved from `Views/Platform/macOS/` to `Views/Browse/` and
  `PlaylistSelection`'s push-destination key moved to `DesignSystem/Platform/PushHomeDestination.swift`.
  Both are do-not-touch areas, so an Opus agent was consulted: keep, since T5 names the sheet as shared;
  the macOS branches are equal apart from doc comments and a per-platform wrapper; no macOS path
  breaks. The key is defined once.
- 2026-12-06 (T6): iOS pins artists from a long-press menu on all three artist layouts (the macOS
  grid pattern) and from a toolbar button on the artist page (the macOS detail pattern). The mood
  switch uses the same `MoodPreferences.enabledKey` through `@AppStorage`, so the iOS switch and
  the macOS switch are the same stored setting.
- 2026-12-06 (T7): the iOS queue surface gets its own Queue/History segmented picker (labels
  "Queue" and "History") inside the full player, rather than reviving the unused iOS `QueueView`.
  It stores the choice in the same `cassette.queueShowsHistory` key the macOS queue uses.
  `ListeningHistoryView` is shared, with a tap on iOS and the Mac's double-click preserved.

## Open questions
- (T5) On iPad, Go to Album/Artist from the **full player** while a Library tab (Playlists, Albums,
  …) is on screen falls back to the Home stack, because that tab keeps its own `NavigationPath`
  inside `LibraryNavigationView` and the tab view cannot reach it. Song rows in those tabs are
  unaffected (they push locally). Fixing the player case means lifting the six library paths into
  the tab view or a small router; should that be a later task, or is the iPhone behaviour enough?

## Next concrete step
T8 is analysis-only, so there is nothing new to build for it. The verifier's remaining work is the
whole-port close-out from the brief's section 8: run the full iOS test suite (it now includes the
cache and seek suites plus the unguarded `ListeningHistoryTests`), confirm both builds are
warning-free, and record it; the manual Simulator walks for T1-T7 and the owner's real-agent checks
(T1, T2, T4, T5) still stand. If a later check contradicts the T8 evidence above, the file to look
at first is `Cassette/App/AppContainer.swift` (cache wiring) or `PlayerService.swift` (seek
recovery).
