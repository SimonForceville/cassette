# Add playlist to queue (list item 10)
Branch: SimonForceville/feat-playlist-add-to-queue (from main) · Worktree: ~/orca/workspaces/cassette/feat-playlist-add-to-queue · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
Right-clicking a playlist in Playlists offers Play, Shuffle, Play Next and Add to Queue.

## Current state
Done. CollectionContextMenuModifier takes an optional songLoader used when no songs are preloaded; online playlist rows and grid cells pass one. macOS build passes.

## Decisions (with reasons)
- Loader fetches the playlist only when an action is chosen, so lists stay cheap.
- Downloaded-playlists (offline) list left as is.

## Open questions
None.

## Next concrete step
User: right-click a playlist in Playlists > Add to Queue, check the queue; then merge.
