# Finder-style song selection on macOS (item 11)
Branch: SimonForceville/feat-song-multi-select (from main) · Worktree: ~/orca/workspaces/cassette/feat-song-multi-select · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
Song lists behave like Finder: click selects, ⇧/⌘-click extends, ⌘A selects all, double-click/Return plays,
right-click and ⌘⌫ act on the whole selection, selected rows drag onto a playlist (AppKit count badge).
Playlist list: multi-select and multi-delete.

## Current state
- Shared machinery in `Cassette/DesignSystem/Components/SongSelection.swift`.
- Playlist detail and album detail are selectable. Builds clean; PlaylistSortAddMusicTests 6/6 pass.
- Not yet: drop targets, the other song lists, the playlist list.

## Decisions (with reasons)
- Selection holds row positions, not song ids: a playlist can hold the same song twice.
- The list owns the context menu (`contextMenu(forSelectionType:primaryAction:)`); SongRow drops its own
  menu inside a selectable list so right-click can act on the whole selection.
- ⌘⌫ is an Edit-menu item fed by `focusedValue`, so it only exists while the list has focus (text fields keep ⌘⌫).
- Removing more than one song asks first: no undo on the server.
- Own selection highlight (accent 22%) because rows set `listRowBackground(.clear)`, which may hide the native one.

## Open questions
- Does the native List highlight also show (double highlight)? Needs a look in the running app.

## Next concrete step
Add `songDropTarget` to playlist rows/cells and sidebar pinned playlists.
