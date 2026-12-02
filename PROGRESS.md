# Mouse back / forward (macOS)
Branch: SimonForceville/feat-mouse-back-forward (from main) · Worktree: ~/orca/workspaces/cassette/feat-mouse-back-forward · Machine: MBP · Updated: 2026-12-02

## Goal
Back / Forward through the macOS detail column from the mouse side buttons (Mac Mouse Fix), swipe events and Go-menu commands (⌘[ / ⌘]), like a browser.

## Current state
Implemented and unit-tested (NavigationHistoryTests, NavigationDirectionTests pass; app target compiles). Not yet tried by hand with a real mouse or Mac Mouse Fix.
- `MouseBackForward` (app-wide local NSEvent monitor: `.otherMouseDown` buttons 3/4, `.swipe`) posts `.cassetteNavigateBack` / `.cassetteNavigateForward`; installed from `RootViewMacOS` `.onAppear`.
- `CassetteCommands`: new Go menu with Back (⌘[) and Forward (⌘]).
- `RootViewMacOS` handles both notifications; `NavigationHistory` (pure struct) does the Forward bookkeeping.
- Heads-up: `SpaceBarPlayPause` lives on `SimonForceville/fix-space-play-pause`, not main; this branch has its own monitor and does not depend on it.

## Decisions (with reasons)
- Forward works by recording each HomeDestination screen by depth on `.onAppear`, and diffing `navigationPath.count`: NavigationPath cannot return what a pop removed. Diffing the count (not hooking only our Back) also makes the in-app back buttons feed Forward.
- A one-level pop of a recorded screen goes on the forward stack; any other pop (unrecorded screen such as SearchView's ArtistID3/AlbumID3, or a multi-level pop) clears it, so Forward never opens a wrong screen.
- Any push that is not Forward's own, and any sidebar selection change, clears Forward (browser behaviour).
- Back / Forward are no-ops while the full player overlay is up, since the detail column is hidden behind it.
- Swipe: positive `deltaX` = Back, as WebKit/Chromium do. AppKit's header says "1 for swipe left", so this is the convention, not a documented guarantee.
- Handlers live in a separate `navigationHandlers` chain: adding them to `commandHandlers` made the type checker give up.
- Events only act for a key, non-sheet, non-panel window (mini-player excluded).

## Open questions
- What Mac Mouse Fix actually emits for its Back / Forward actions (buttons 3/4, swipe, or a keystroke such as ⌘[ ).
- Swipe direction sign on real hardware.
- The Settings window, if key, would pass the window check and navigate the main window behind it.
- Notifications are global, so with several main windows each one would navigate.

## Next concrete step
Run the app, open Artists, open an artist, press the mouse Back button, then Forward; if nothing happens, log `event.type` / `buttonNumber` in `MouseBackForward.direction(for:)`.
