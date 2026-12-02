# Pin a playlist by dragging it to Home (item 9)
Branch: SimonForceville/feat-drag-playlist-to-home (from SimonForceville/feat-song-multi-select) · Worktree: ~/orca/workspaces/cassette/feat-drag-playlist-to-home · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
Drag a playlist from the Playlists screen (grid or list) onto Home in the sidebar to pin it.

## Current state
- `Cassette/DesignSystem/Components/PlaylistDrag.swift`: drag payload + the Home-row drop target.
- Cells get `.onDrag` through `selectablePlaylistCell`; dragging a selected cell drags the whole selection.
- Builds clean (macOS). Not tested by hand.

## Decisions (with reasons)
- Stacked on feat-song-multi-select: the drag hangs off the Playlists selection added there.
- Only the Home row accepts the drop, as asked; pinned rows already accept dropped songs.
- Pins stop at the first refusal (6-pin limit) and show its message.

## Open questions
- None.

## Next concrete step
User test: Playlists → drag a cover onto "Home" in the sidebar → it appears under Pinned.
