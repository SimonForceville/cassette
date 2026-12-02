# Undo / Redo for playlist edits (macOS)
Branch: SimonForceville/feat-playlist-undo (from SimonForceville/feat-song-multi-select) · Worktree: ~/orca/workspaces/cassette/feat-playlist-undo · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
Edit ▸ Undo / ⌘Z and Edit ▸ Redo / ⇧⌘Z undo and redo playlist edits: songs added (drag-drop, Add to Playlist sheet/menu),
songs removed (single and multi-select), drag-reordering inside a playlist. Menu titles read "Undo Add to Playlist" etc.
Out of scope: playlist deletion (a deleted playlist cannot come back with the same id).

## Current state
- Done and committed: service methods, helper, call sites, refresh, tests. macOS builds clean; iOS not compiled here.
- Tests: `PlaylistUndoTests` 11/11, `PlaylistSortAddMusicTests` 6/6, `PlaylistDetailOfflineTests` 5/5. Mutation check (wrong ids in
  the add undo) failed 3 tests as it should.
- Service (`PlaylistService`, protocol `PlaylistServiceProtocol`): `removeAppendedTracks(playlistId:songIds:)` (fresh fetch, removes
  the tail only if it is exactly the added ids, else returns false) and `restoreTracks(playlistId:orderedSongIds:restoredSongs:)`
  (writes the whole order via createPlaylist, drops detail/list caches, resyncs the downloaded playlist).
- Helper: `Cassette/Services/PlaylistUndo.swift` (`registerAdd/Remove/Reorder`, takes `UndoManager?`; nil = no-op). Running a step
  registers its inverse synchronously (that is the Redo), then runs the server call in `PlaylistUndo.lastTask`, posts
  `.cassettePlaylistContentsChanged` and shows a toast. `PlaylistUndo.windowUndoManager()` (Cassette/App/WindowUndoManager.swift):
  `NSApp.mainWindow?.undoManager ?? NSApp.keyWindow?.undoManager`; nil on iOS.
- Registered after the server call succeeded in: `SongDropTarget.add` (SongSelection.swift), `AddToPlaylistViewModel.performAdd`,
  `PlaylistDetailViewModel.removeTrack/removeTracks(atDisplayed:)/moveTracks`. Both VMs take an injectable `undoManagerProvider`.
- Refresh: `PlaylistDetailMacOS` reloads its VM, `PlaylistListView` reloads the list, on the notification.

## Decisions (with reasons)
- Undo of a remove and redo of it both write the whole order (`restoreTracks`): positions are not stable across edits, and this
  reuses the call reorder already makes. The cost is that it overwrites edits made elsewhere in between (see open questions).
- Undo of an add removes by position only after re-reading the server and checking the tail equals the added ids: a playlist edited
  meanwhile is left alone and an error toast says nothing was undone.
- A failed undo/redo drops the opposite step it had already registered (`removeAllActions(withTarget:)` on that step's token only),
  so Redo never offers something that no longer matches the server.
- Main window's undo manager, not key window's: the Add to Playlist sheet is its own key window and closes right after adding.
- Kept the "remove N songs?" confirmation (not asked to remove); only its comment changed.
- The helper lives in Services/ (Foundation only, per the architecture rule); the AppKit window lookup lives in Cassette/App.

## Open questions
- Not verified in the GUI: that ⌘Z / ⇧⌘Z reach `NSApp.mainWindow.undoManager` while a List has focus, and that the Edit menu titles
  read "Undo Add to Playlist". If SwiftUI's Edit menu uses a different manager than NSWindow.undoManager, switch the providers to
  the `\.undoManager` environment value.
- Redo/undo of a remove overwrites the whole playlist, so songs another client added in between are lost.
- New strings ("Add to Playlist", "Remove from Playlist", "Reorder Playlist", "Undo: %@", "Redo: %@", the "changed, nothing was
  undone/redone" errors) are not in Localizable.xcstrings yet.
- Other reorder paths (EditPlaylistSheet, AddMusicSheet, iOS PlaylistDetailView) are not undoable.

## Next concrete step
Run the app on macOS, add a song by drag-drop, press ⌘Z with the playlist list focused, and confirm the song is gone and Edit shows
"Redo Add to Playlist".
