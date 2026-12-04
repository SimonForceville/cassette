# Remove from Playlist as a bad-match signal
Branch: SimonForceville/playlist-bad-match (from SimonForceville/marley-connection) · Worktree: playlist-bad-match · Machine: MBP · Plan: docs/library-agent-api.md · Updated: 2026-12-04

## Goal
One gesture, "this song is a bad match for this playlist": remove it and tell the library agent so it
learns. Works on any playlist. Also reachable from the docked player bar on macOS.

## Current state
- 2026-12-04: tested in the macOS test VM against a mock agent (works end to end); VM speed probe unchanged against main (page opens, Songs open, scroll).
- Done: reporting after a removal, the player-bar button and menu item, the playback source, tests.
- `PlaylistBadMatch` (`Cassette/Services/LibraryAgent/`): `report(...)` fires `reportBadMatch` per removed song, only when the agent is configured, never awaited by the removal; `removeNowPlaying(...)` is the player bar's flow.
- `PlaylistDetailViewModel.removeTrack(at:)` / `removeTracks(atDisplayed:)` report after the server accepted the removal (`badMatchReporter`, a `BadMatchReporting`; the app passes `libraryAgentService`).
- `PlaybackSource` (`.playlist(id:name:)`) lives in `PlayerState.playbackSource`. Set by `play(tracks:startIndex:source:)` / `playShuffled(tracks:source:)`; the old overloads pass nil, so every other caller clears it. Skips and a restart of the same queue pass `.keep`; stop, radio and session restore clear it; leaving Smart Shuffle restores the snapshot's source.
- Set from: playlist page play, shuffle, row tap, double-click and multi-row play (iOS and macOS views), and Play/Shuffle in a playlist's context menu in the lists.
- Player bar (macOS): `minus.circle` button next to the star, and "Remove from Playlist" in the … menu, shown only with a playlist source and the server online.
- Tests: `PlaybackSourceTests`, `PlaylistBadMatchTests`. Not run on iOS.

## Decisions (with reasons)
- The player bar removes through `PlaylistBadMatch.removeNowPlaying`, not the page's view model: the page may not be open. It shares `PlaylistUndo` and `report` with the page, and posts `cassettePlaylistContentsChanged`, which an open page reloads on.
- The bar reads the playlist fresh from the server before removing by position: a cached copy edited elsewhere would remove a different song.
- Skip after the removal only if the removed song is still the current track (the queue may have moved on while the server answered).
- `PlayerService` is not built in tests (audio engine, a dozen services): the source rules live in `PlayerState.apply(_:)` and are tested there; queue edits never touch the source.
- The source is not persisted: after a relaunch the bar button is hidden until playback starts from a playlist again.
- A failed report is logged and shown as one info toast; no retries (agreed with the agent's owner).

## Known limits
- Undoing a removal does not un-report it: the agent keeps the signal.
- A rename of the playlist while it plays leaves the old name in the tooltip and toast until the next playlist play.

## Open questions
- None.

## Next concrete step
Run the app against a configured agent and remove a song from the player bar to see the toasts.
