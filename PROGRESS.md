# Pin playlist from its own screen (list item 8)
Branch: SimonForceville/feat-pin-playlist-from-detail (from main) · Worktree: ~/orca/workspaces/cassette/feat-pin-playlist-from-detail · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
A pin button in the playlist detail toolbar pins/unpins the playlist to Home.

## Current state
Done. Toolbar pin button in PlaylistDetailMacOS, state driven by an @Query on PinnedItem so it flips with the sidebar. macOS build passes.

## Decisions (with reasons)
- @Query rather than pinService.isPinned: the button must redraw when the pin changes anywhere.
- Pin limit (6) surfaces as an error toast.

## Open questions
None.

## Next concrete step
User: open a playlist, press the pin button, see it appear under Pinned in the sidebar; press again to unpin; then merge.
