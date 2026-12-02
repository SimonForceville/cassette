# Finder-style song selection on macOS (item 11)
Branch: SimonForceville/feat-song-multi-select (from main) · Worktree: ~/orca/workspaces/cassette/feat-song-multi-select · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
Song lists behave like Finder: click selects, ⇧/⌘-click extends, ⌘A selects all, double-click/Return plays,
right-click and ⌘⌫ act on the whole selection, selected rows drag onto a playlist (AppKit count badge).
Playlist list: multi-select and multi-delete.

## Current state
- Shared machinery: `Cassette/DesignSystem/Components/SongSelection.swift` (songs) and `PlaylistSelection.swift` (playlists).
- Selectable song lists: playlist detail, album detail, Songs, artist "best of". Favorites and Search keep click-to-play
  (they mix songs with album/artist NavigationLink rows in one List).
- Playlists screen (grid and list): click/⌘/⇧ select, ⌘A, Esc, double-click opens, multi-delete, multi queue.
- Drop targets for dragged songs: playlist cells/rows, pinned playlists in the sidebar.
- Builds clean (macOS). Tests: PlaylistSortAddMusicTests 6/6, PlaylistSelectionRulesTests 4/4. iOS not compiled here.

## Decisions (with reasons)
- Selection holds row positions, not song ids: a playlist can hold the same song twice.
- The list owns the context menu (`contextMenu(forSelectionType:primaryAction:)`); SongRow drops its own
  menu inside a selectable list so right-click can act on the whole selection.
- ⌘⌫ is an Edit-menu item fed by `focusedValue`, so it only exists while the list has focus (text fields keep ⌘⌫).
- Removing more than one song asks first: no undo on the server.
- Own selection highlight (accent 22%) because rows set `listRowBackground(.clear)`, which may hide the native one.

- Playlists use a hand-rolled selection (not `List(selection:)`): the grid has no native one, and one code path
  keeps grid and list identical; rows keep their own single-playlist context menu.
- Songs screen uses the ForEach's implicit index tag (no explicit `.tag`), so a library-sized List stays lazy.

- `pushHomeDestination` is set on the detail NavigationStack, not on its root view, so screens pushed onto the
  stack (artist, album, playlist detail) can push too (needed for Go to Artist from a song).

## Open questions
- Does the native List highlight also show (double highlight)? Needs a look in the running app.
- User report 2026-12-02: double-clicking a playlist on the Playlists screen showed SwiftUI's yellow
  "no destination" triangle instead of the playlist. Cause not found yet; a baseline build of main is on the Air
  (~/Applications/Cassette-main.app) to tell a regression here from an upstream/SDK one.


## Next concrete step
User tests the click-through list in the session report; then item 9 (drag playlist to Home) stacks on this branch.
