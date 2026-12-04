# Suggest new adds for a playlist
Branch: feat/suggest-playlist-additions-2 (from main) · Worktree: main-2 · Plan: none · Updated: 2026-12-04

## Goal
A "Suggest New Adds" button next to Play and Shuffle on the macOS playlist page. It asks the
library agent for up to 5 library songs that would fit; the user can listen to them first, then
add each one or turn it down, and ask for 5 more.

## Current state
- Cassette side built and unit-tested (10 model tests, 3 client tests, all pass):
  - `LibraryAgentClient.suggestions` (`POST /playlists/<id>/suggestions`) and `reportAdded`
    (`POST /feedback/added`); contract in `docs/library-agent-api.md`.
  - `PlaylistSuggestionsModel` (Services/LibraryAgent/PlaylistSuggestions.swift): batches, exclude
    list, add (Subsonic append, then report), reject (bad-match report).
  - `PlaylistSuggestionsPanel` (macOS) between the hero and the song list; `DetailHeroView` takes
    an accessory for the extra button. Button shows only with an agent configured and online.
    Also on the shared `PlaylistDetailView` (macOS only; reached from mood and Wrapped cards) as a
    sparkles circle button after download.
  - `LibraryServiceProtocol.song(id:)` (getSong) to read each suggested song.
- The agent side of both endpoints does not exist yet: it has to be built in the agent's repo.
- Checked in the running app (test VM, mock agent): panel, listen, Add (song lands in the playlist,
  toast, `/feedback/added` sent), turn down (bad-match sent), Suggest More (exclude grows), empty
  message. The `PlaylistDetailView` variant was built but not clicked through.

## Decisions (with reasons)
- Suggestions are library songs only, identified by server song id; Cassette reads each song
  with getSong, so it plays like any other row and the agent needn't send song metadata.
- One synchronous call, no job: 5 suggestions from songs the agent has already analysed should
  answer in seconds; a job would add polling for no gain.
- Previewing plays the remaining suggestions as a queue with no playback source, so the player
  bar's "Remove from Playlist" never acts on songs that aren't in the playlist.
- Add: Cassette appends through Subsonic first (instant, same path as Add to Playlist), then
  reports `/feedback/added`, because the agent's nightly rebuild of some playlists drops songs it
  doesn't know were added on purpose.
- Turn down: reuses `/feedback/bad-match`; "doesn't fit this playlist" is the same signal as a removal.
- No undo registered for an add: undoing would leave the agent believing the song was kept.
  Removing it from the playlist afterwards reports a bad match, which is the right signal.
- "Suggest More" excludes every song shown since the panel opened; closing the panel resets that.

## Open questions
- The agent's owner must agree the two endpoints (`suggestions`, `feedback/added`) before merge.

## Next concrete step
The spec went to the agent's session on 2026-12-04, and it is building both endpoints. Once they are
deployed, open a playlist in the app with the real agent set up, click Suggest New Adds, and check
the panel, Add and turn-down before merging.
