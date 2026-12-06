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
- T2-T8: not started. Next: T2.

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

## Decisions (with reasons)
- 2026-12-06: the implementing agent runs in a container without a Swift toolchain and without
  commit rights, so a separate verifier builds, tests, installs in the Simulator and commits.
- 2026-12-06: new iOS-only views go in `Cassette/Views/Platform/iOS/`; shared logic stays shared.

## Open questions

## Next concrete step
Implementing agent: start T2 (typo-tolerant search and recent searches on iOS). Begin with the gap
analysis: `git show main:Cassette/Services/FuzzySearch.swift` is not needed; read `rg -n "FuzzySearch|LibrarySearchIndex|RecentSearchesStore" Cassette` first.
