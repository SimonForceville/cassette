# Docked player bar (macOS)
Branch: SimonForceville/feat-docked-player-bar (from main) · Worktree: ~/orca/workspaces/cassette/feat-docked-player-bar · Machine: MBP · Plan: none · Updated: 2026-12-03

## Goal
The macOS player bar floated as a glass capsule over the bottom of the window, with an 80pt fade
gradient under it. The fade covered the sidebar's server row and made the last row of every list
barely visible. Dock the bar instead: a full-width rectangle under the detail column, no fade.

## Current state
- RootViewMacOS: `VStack { NavigationSplitView; playerStrip }`. The strip is one bar under the
  whole split view: server row (width = sidebar's global maxX, measured on the sidebar) then
  BottomPlayerBar, `.background(.bar)` + one top Divider. Sidebar's own footer inset removed.
- BottomPlayerBar: controls | artwork + title/artist (250pt) | progress bar filling the rest |
  ⋯ ★ lyrics queue AirPlay | volume. Volume slider fixed at 100pt.
- Verified in the Tart VM (see memory note cassette-test-vm): bar stays on pushed pages (album,
  playlist, best-of, artist), last row of a long list sits fully above the bar, ⋯ sits by the star.

## Decisions (with reasons)
- Bar under the detail column only, not the sidebar: the user asked for the width of the open
  content (e.g. a playlist), and it keeps the sidebar's server row untouched.
- VStack rather than safeAreaInset or content margins: with an opaque bar nothing needs to scroll
  beneath it, and the old dead-strip problem only existed because the bar floated.
- Centre block capped at 520pt: the bar used to be at most 600pt wide; full width would stretch
  the title and scrubber across the whole window.

- 2026-12-03: bar moved out of the detail column into a strip under the split view. Inside the
  column every push hid it: NavigationSplitView takes over a NavigationStack in its detail column
  and a pushed page replaces whatever wraps the stack (seen in the VM with VStack and with
  safeAreaInset). Strip width is measured on the sidebar because modifiers on the stack land on
  its root page, which slides away on a push.

## Open questions
- Height (60pt) and the centre block width are first guesses; tune after the user sees it.
- Toast position: still offset by the bar height from the window bottom; check it clears the bar.

- The sidebar's glass panel now ends above the strip instead of reaching the window bottom: user
  to confirm that look.

## Next concrete step
User looks at the strip in the VM; then drop the TEMP nav logging from test-all-fixes and
squash this branch's fixups before proposing a PR.
