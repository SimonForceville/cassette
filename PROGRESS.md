# Find a from-song playlist again
Branch: bug/find-in-playlists (from main) · Worktree: main · Plan: none · Updated: 2026-12-04

## Goal
After "Create playlist from song", the new playlist must be easy to find and to tell apart from
similarly named ones.

## Current state
- Done: playlist rows (list, grid, Add to Playlist sheet) show when the playlist was created, next to the
  track count (`PlaylistSubtitle`, tests in `PlaylistSubtitleTests`).
- Done: the macOS playlist page header shows Seed (from the playlist comment), Length, Mood (most common
  mood tags) and Average BPM (outliers left out) under the track count (`PlaylistSummary`,
  `DetailHeroView.facts`, tests in `PlaylistSummaryTests`). Not yet looked at in the running app.
- Diagnosed, not fixed: "Show in Playlists" on the seed song does not list the new playlist because the
  library agent leaves the seed out of the playlist it builds. Cassette's lookup is correct.

## Decisions (with reasons)
- Created date goes on the existing subtitle line, not a separate badge: no extra row height, and it is
  plain Subsonic data (`created`) so it works for every playlist on every server.
- Today and yesterday show the time: several playlists made on one day are otherwise identical.
- The seed is read from the comment part that starts with "like " (documented in
  `docs/library-agent-api.md`): the agent already writes it there, so the data stays in the library.
- Average BPM uses Tukey's fences (1.5 × IQR) before the mean: half and double tempo misreads are the
  usual outliers. A header row with no data is left out instead of shown empty.

## Open questions
- Should the agent put the seed song first in a from-song playlist? (Agent-side change; would make
  "Show in Playlists" find it.)
- Should the seed also show in the playlist list rows, not only on the playlist page?

## Next concrete step
Check the header in the running app (a from-song playlist and a plain one). If "seed first" is agreed, add it to
`docs/library-agent-api.md` under `POST /playlists/from-song`.
