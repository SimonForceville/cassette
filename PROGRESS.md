# Listening history (Recently Played)
Branch: SimonForceville/listening-history (from main 76b8c07) · Worktree: ~/orca/workspaces/cassette/listening-history · Machine: MBP · Plan: none · Updated: 2026-12-04

## Goal
Feature #10 of the 2026-12-04 list: a History tab next to the queue (popover: Up Next | History; full player: third panel button), newest first, grouped by day; double-click plays again, right-click has the song menu.

## Current state
- ListeningHistoryView reads Cassette's own recorded plays (StatsService.recentEvents, the Wrapped data: >= 30 s or completed), 300 newest, refreshed on track change while visible.
- VM: tab switch and empty state checked. Populated list not seen in the VM: making plays there would scrobble to Simon's server. Grouping and song mapping covered by ListeningHistoryTests (2).
- Perf probe unchanged vs main (scratchpad perf-hist.txt).

## Decisions (with reasons)
- Local plays only for now: instant, no server work. Plays from other players (Navidrome web UI, Marley's playback.db, Navidrome's scrobbles table) would need a read API on the music LXC; that's part of the Marley integration discussion.

## Open questions
- Should history later merge server-side plays from Marley (all players/devices)?

## Next concrete step
Wait for Simon's yes to merge into main; delete PROGRESS.md in the merge.
