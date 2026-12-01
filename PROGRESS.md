# Right-click song: Remove from Playlist (list item 4)
Branch: SimonForceville/feat-remove-from-playlist-menu (from main) · Worktree: ~/orca/workspaces/cassette/feat-remove-from-playlist-menu · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
Right-clicking a song in a playlist offers Remove from Playlist on macOS.

## Current state
Done. PlaylistDetailMacOS now passes onContextRemove to PlaylistSongRows; SongRow already renders the item. macOS build passes.

## Decisions (with reasons)
- Reuses vm.removeTrack(at:), which maps a sorted display index back to the playlist index, so it removes the right track under a sort.
- Hidden when offline, like the other playlist edits.

## Open questions
None.

## Next concrete step
User: right-click a track in a playlist (also with a sort applied), Remove from Playlist, check the right track went; then merge.
