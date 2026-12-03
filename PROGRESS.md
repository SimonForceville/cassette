# Docked player bar (macOS)
Branch: SimonForceville/feat-docked-player-bar (from main) · Worktree: ~/orca/workspaces/cassette/feat-docked-player-bar · Machine: MBP · Plan: none · Updated: 2026-12-03

## Goal
The macOS player bar floated as a glass capsule over the bottom of the window, with an 80pt fade
gradient under it. The fade covered the sidebar's server row and made the last row of every list
barely visible. Dock the bar instead: a full-width rectangle under the detail column, no fade.

## Current state
- RootViewMacOS: detail column is `VStack { detailContent; BottomPlayerBar }`; gradient overlay,
  floating overlay and the `.contentMargins(.bottom, …)` clearance removed.
- BottomPlayerBar: `.background(.bar)` + top Divider instead of capsule/glass/shadow; height
  `CassetteMacOSLayout.playerBarHeight` (60); centre block capped at 520pt between spacers.
- `playerBarReservedHeight` now equals the bar height (only ToastView uses it, to sit above the bar).
- Built into the combined test app on the Air; not yet looked at by the user.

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

## Next concrete step
User checks the test app on the Air; then tune `CassetteMacOSLayout.playerBarHeight` and the
centre block `maxWidth` in BottomPlayerBar.swift if needed.
