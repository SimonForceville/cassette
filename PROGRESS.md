# playlist-folders
Branch: SimonForceville/playlist-folders (from main) · Worktree: playlist-folders · Plan: none · Updated: 2026-12-05

## Goal
Let the user put playlists in folders on the Playlists screen, because the list is getting cluttered.
macOS is the target; iOS must keep compiling and behaving as before.

## Current state
Implemented and unit-tested; macOS build is clean. Not yet seen in the running app (no GUI run).
- `Models/Domain/PlaylistFolder.swift`: `PlaylistFolder` and the pure `PlaylistFolderLayout` (sectioning, on-screen order).
- `Services/PlaylistFolderStore.swift`: per-server store in UserDefaults (create, rename, delete, move, collapse, prune).
- `ViewModels/PlaylistListViewModel.swift`: owns the active server's store, exposes `folderLayout` and `onScreenPlaylists`, prunes after a successful load.
- `DesignSystem/Components/PlaylistFolderViews.swift`: header, "Move to Folder" menu items, naming sheet, drop target.
- `Views/Browse/PlaylistListView.swift`: sections in list and grid, "+" menu with "New Folder…", rename sheet, drop handlers.
- Tests: `CassetteTests/PlaylistFolderTests.swift` (store, sectioning, view model).
- iOS was not compiled. Folder editing is macOS only; the shared pieces carry no macOS-only API outside `#if os(macOS)`.

- Checked in the test VM (2026-12-05), list and grid: "New Folder…" from the + menu, "Move to Folder" for one
  playlist and for a shift-selected range, the folder section with its count, collapse by clicking the header,
  and dragging a playlist onto a collapsed folder's header. Not checked there: rename and delete of a folder,
  "Remove from Folder", dragging back out onto "Playlists", the collapsed state after a relaunch, iOS.

## Decisions (with reasons)
- Storage is UserDefaults under `cassette.playlistFolders.<serverId>`, JSON-encoded: Subsonic has no folders, and a SwiftData model would force a schema migration for a few small values. The store is the only type that knows, so a synced store can replace it.
- A playlist is in at most one folder; inside a folder the server's order is kept (not the order added), so layout switches never reorder anything.
- Duplicate folder names are allowed: folders are told apart by id, and suffixing would rename a folder behind the user's back.
- `createFolder` returns an optional (nil for a blank name) instead of a non-optional folder.
- `prune(existing:)` ignores an empty set, and the view model only calls it after a successful load: a failed or empty response must never empty the folders.
- A folder whose playlists are all filtered out still shows, empty, so it can be dropped onto.
- With folders present the ungrouped playlists get the "Playlists" header, even when all playlists sit in folders, so the header stays a drop target for taking playlists out.
- Header click toggles collapse; no double-click-to-rename (it would fight the single-click toggle). Rename is in the header's context menu.
- Delete Folder asks no confirmation (nothing on the server is touched); the menu label says "Keeps Playlists".
- The folder items reach `collectionContextMenu` through a new optional `additionalItems` parameter, so other screens' menus are unchanged.
- `LibraryStub` in `PlaylistListFilterTests.swift` became internal and gained `playlistsFailure`, so the new view model tests can reuse it.
- Out of scope: nested folders, syncing folders between devices, folders in the sidebar or on Home, iOS editing UI, reordering folders (they stay in creation order).

## Open questions
- Should folders sync between devices (for example through the server's playlist comment field, or iCloud key-value storage)?
- Folder reordering (drag the header, or Move Up/Down) is not built.
- iOS has the sectioning code but no way to create folders; worth a "Move to Folder" swipe action or menu later.
- Drag and drop onto list-section headers, and the grid's header hit areas, need a hands-on check.

## Next concrete step
Run the macOS app and walk through: create a folder from "+", move playlists with the context menu and with drag and drop, collapse and relaunch, multi-select across sections in both layouts.
