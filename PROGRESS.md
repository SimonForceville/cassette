# Player bar swallows clicks (list item 12)
Branch: SimonForceville/fix-player-bar-click-through (from main) · Worktree: ~/orca/workspaces/cassette/fix-player-bar-click-through · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
Clicking the bottom player bar between its controls must not play the song row scrolled underneath it.

## Current state
Done. BottomPlayerBar gets contentShape(Capsule()) + empty onTapGesture so the whole capsule takes the click. macOS build passes. Not clicked through by hand yet.

## Decisions (with reasons)
- Capsule only, not the gradient strip around it: the gradient spans the sidebar too, whose footer must stay clickable.

## Open questions
None.

## Next concrete step
User: run the app, click empty space inside the player bar over a playlist, confirm nothing starts playing; then merge.
