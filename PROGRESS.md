# Find a from-song playlist again
Branch: bug/find-in-playlists (from main) · Worktree: main · Plan: none · Updated: 2026-12-04

## Goal
After "Create playlist from song", the new playlist must be easy to find and to tell apart from
similarly named ones.

## Current state
- Done: playlist rows (list, grid, Add to Playlist sheet) show when the playlist was created, next to the
  track count (`PlaylistSubtitle`, tests in `PlaylistSubtitleTests`).
- Diagnosed, not fixed: "Show in Playlists" on the seed song does not list the new playlist because the
  library agent leaves the seed out of the playlist it builds. Cassette's lookup is correct.

## Decisions (with reasons)
- Created date goes on the existing subtitle line, not a separate badge: no extra row height, and it is
  plain Subsonic data (`created`) so it works for every playlist on every server.
- Today and yesterday show the time: several playlists made on one day are otherwise identical.

## Open questions
- Should the agent put the seed song first in a from-song playlist? (Agent-side change; would make
  "Show in Playlists" find it.)
- Should rows show which song a playlist was built from? The agent already writes it in the playlist
  comment; showing every comment would add noise to playlists whose comment is only a marker.

## Next concrete step
Wait for the owner's answer on the two open questions; if "seed first" is agreed, add it to
`docs/library-agent-api.md` under `POST /playlists/from-song`.
