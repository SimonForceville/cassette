# playlist-rename-prompt
Branch: SimonForceville/playlist-rename-prompt (from main) · Worktree: playlist-rename-prompt · Plan: none · Updated: 2026-12-05

## Goal
Three small things on the macOS playlist screens:
1. Renaming a playlist works everywhere it shows, and a double-click on the title renames in place.
2. A space typed in the rename box shows at once.
3. "+" on the Playlists screen can ask the library agent for a playlist described in words.

## Current state
- Rename: `PlaylistRenamer` does the server rename, updates the pin's stored name, posts
  `cassettePlaylistRenamed` (the playlist list reloads on it) and asks the agent to keep the playlist.
  The macOS page, the iOS edit sheet and the iOS in-place edit all go through it.
- Double-click on the title of a playlist page (`DetailHeroView.onRename`): edits in place; Return or a
  click elsewhere saves, Escape cancels.
- Edit sheet: plain left-aligned fields instead of a grouped Form.
- Playlist from a description: `DescribePlaylistSheet`, opened from the "+" menu on the Playlists screen when
  an agent is set up; `PlaylistFromSongCoordinator.start(prompt:)` posts `/playlists/from-prompt`, polls,
  keeps and reports through toasts. Contract in `docs/library-agent-api.md`.
- Tests: `PlaylistRenamerTests`, new cases in `PlaylistFromSongCoordinatorTests`,
  `LibraryAgentClientTests` and `PinServiceArtistTests`; all pass on macOS. macOS Debug build has no new warnings.

## Decisions (with reasons)
- A rename also keeps the playlist with the agent: the agent recognises its lists by their comment, not their
  name, so a renamed list was still due to expire. A rename is the user taking the list over.
- The list reloads on a notification, not on appear: the screen avoids a reload on every navigation.
- The description box is one request, not a chat: the answer comes back as a toast, with the agent's one-line
  note under "Created <name>".
- A 404 on `/playlists/from-prompt` says the agent can't do this yet, not "no longer knows this item".
- A downloaded playlist's stored name is not updated by a rename (it is only read offline); left as is.

## Open questions
- None.

## Next concrete step
Check in the running app: rename from the pencil and by double-click, then go back to the Playlists screen.
