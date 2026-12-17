# Complete Album (library agent)
Branch: SimonForceville/complete-album (from main a6efb3b) · Worktree: complete-album · Plan: none · Updated: 2026-12-17

## Goal
An album page where the library has only one or a few songs gets a "Complete Album" toolbar button (next to the
download button). It asks the library agent for the album's full release, shows each track as in the library,
on its way or missing, and one click has the agent fetch only the missing ones.

## Current state
- Done and tested: `GET /albums/<albumId>/completion` in the client/service, `AlbumCompletionModel`
  (Services/LibraryAgent/AlbumCompletion.swift), `AlbumCompletionPanel` (macOS) between the album header and its
  songs, toolbar button in `AlbumDetailMacOS`, contract in `docs/library-agent-api.md`.
- Tests: `AlbumCompletionTests` (6) and `LibraryAgentClientTests/albumCompletionDecodesTheReleaseAndDropsBadRows`
  pass; the macOS app builds.
- The agent side of the endpoint is built on its own branch but not deployed: until it is, the panel says the
  agent can't complete albums yet (404).
- Not checked by hand in the running app yet.

## Decisions (with reasons)
- The download is an ordinary acquisition of the release's album candidate, followed by the shared
  `AcquisitionTracker`: the same album added from search shows the same job here, and no new job kind.
- Toolbar button opens an inline panel (like Suggest New Adds on a playlist) rather than downloading at once:
  the user wanted to see what is missing first.
- When the download ends with songs added, the page reloads; if the new songs landed in an album of their own
  (tags differ), the panel offers "Show Added Songs".

## Open questions
- None.

## Next concrete step
Check by hand in the running app once the agent side is deployed: open an album with a few songs, click the
toolbar's stack-with-plus button, then "Download N Missing Songs".
