# Create Playlist from Song
Branch: SimonForceville/playlist-from-song (from SimonForceville/marley-connection) · Worktree: playlist-from-song · Plan: docs/library-agent-api.md · Updated: 2026-12-04

## Goal
A "Create Playlist from Song" item in macOS song menus. It asks the library agent to build a playlist
around the song, follows the job, keeps the playlist, and offers to open it.

## Current state
- 2026-12-04: tested in the macOS test VM against a mock agent (works end to end); VM speed probe unchanged against main (page opens, Songs open, scroll).
- `PlaylistFromSongCoordinator` (Services/LibraryAgent, owned by `AppContainer.playlistFromSong`): starts the job, polls `job(id:)` every 3 s in its own task (5 min cap), calls `keepPlaylist` (failure only logged), refreshes the playlist list, reports `PlaylistFromSongEvent`s.
- `ToastService.show(_:agentName:)` turns events into toasts; "Created <name>" carries the existing `navigateToPlaylist` action.
- `CreatePlaylistFromSongButton` (macOS, shown only when the agent is configured and the server is online) is in `SongContextMenuItems` (rows, selectable lists, listening history), the bottom player bar menu, the expanded player menu and the queue row menu.
- Playlist list refresh: `PlaylistServiceProtocol.invalidatePlaylistList()` drops the cached list and `postPlaylistContentsChanged` makes the playlist list reload.
- Tests: `PlaylistFromSongCoordinatorTests` (9, no real sleeps) pass.

## Decisions (with reasons)
- Side effects are closures on the coordinator: tests observe them, and Services stay free of UI.
- Poll timeout is counted in polls, not read from a clock, so tests need no real waiting.
- Up to 3 failed polls in a row are tolerated (a dropped connection must not lose a good job); notFound / unauthorized / notConfigured end the request at once.
- After the 5-minute cap the playlist is not kept or announced: the agent's own expiry applies. Revisit if jobs run longer.
- Reused `postPlaylistContentsChanged` for the list reload instead of a new notification.

## Open questions
- Should a `partial` playlist job be reported differently from `done`? Treated as success when it has a playlist id.

## Next concrete step
Click through in the app with a real agent: menu item appears only when configured, toast sequence, "Open" lands on the playlist.
