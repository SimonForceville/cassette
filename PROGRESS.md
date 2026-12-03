# Docked player bar (macOS)
Branch: SimonForceville/feat-docked-player-bar (from main) · Worktree: ~/orca/workspaces/cassette/feat-docked-player-bar · Machine: MBP · Plan: none · Updated: 2026-12-03

## Goal
The macOS player bar floated as a glass capsule over the bottom of the window, with an 80pt fade
gradient under it. The fade covered the sidebar's server row and made the last row of every list
barely visible. Dock the bar instead: a full-width rectangle under the detail column, no fade.

## Current state
- RootViewMacOS: detail column is `VStack { detailContent; BottomPlayerBar }`; gradient overlay,
  floating overlay and the `.contentMargins(.bottom, …)` clearance removed. detailContent gets
  `minHeight: 0` and the bar `layoutPriority(1)` (user saw the bar vanish on a pushed playlist;
  cause not yet seen, this is the defensive guess).
- BottomPlayerBar layout (user's request after first look): controls | artwork + title/artist
  (250pt, 170 compact) | progress bar filling the rest | ⋯ ★ lyrics queue AirPlay volume.
  `.background(.bar)` + top Divider; height `CassetteMacOSLayout.playerBarHeight` (60).
- Sidebar footer (server row) is now exactly `playerBarHeight` tall with the same top hairline,
  so the two lines line up across the window.
- Compiles; not yet looked at. To be checked in the Tart VM on the MBP before handing over.

## Decisions (with reasons)
- Bar under the detail column only, not the sidebar: the user asked for the width of the open
  content (e.g. a playlist), and it keeps the sidebar's server row untouched.
- VStack rather than safeAreaInset or content margins: with an opaque bar nothing needs to scroll
  beneath it, and the old dead-strip problem only existed because the bar floated.
- Centre block capped at 520pt: the bar used to be at most 600pt wide; full width would stretch
  the title and scrubber across the whole window.

## Open questions
- Height (60pt) and the centre block width are first guesses; tune after the user sees it.
- Toast position: still offset by the bar height from the window bottom; check it clears the bar.

- Bar vanishing on a pushed playlist page: real cause unknown until seen in the VM.

## Next concrete step
User checks the test app on the Air; then tune `CassetteMacOSLayout.playerBarHeight` and the
centre block `maxWidth` in BottomPlayerBar.swift if needed.
