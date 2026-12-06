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
- T1 (library agent settings on iOS): passed build, macOS build and tests (see Check results).
- T2 (search on iOS): implemented, waiting for the verifier's build, tests and check.
- T3-T8: not started.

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

## Check results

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

## Open questions

## Next concrete step
Verifier: build iOS and macOS, run suites `FuzzySearchTests`, `LibrarySearchIndexProviderTests` and
`AddToLibraryTests`, walk T2 checklist 1-9 (10-12 need a real agent or the Mac), then record the
result under *Check results*. After a pass, the next implementing task is T3 (playlist list folders
on iOS).
