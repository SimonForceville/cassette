# Space bar toggles playback (list item 1)
Branch: SimonForceville/fix-space-play-pause (from main) · Worktree: ~/orca/workspaces/cassette/fix-space-play-pause · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
Space plays/pauses from anywhere in the main window, except while typing.

## Current state
Done. New SpaceBarPlayPause local key monitor, installed once from RootViewMacOS. macOS build passes, warning-free. Not pressed by hand yet.

## Decisions (with reasons)
- Local NSEvent monitor rather than the existing menu shortcut alone: a focused List eats a plain space (type-select) before the menu sees it.
- Skipped when a text field is editing, in sheets/panels, with modifiers, and on key repeat.
- Installed once app-wide: one per window would toggle twice per press.

## Open questions
None.

## Next concrete step
User: click a song row, press Space (should pause/resume); type a space in Search (should type, not pause); then merge.
