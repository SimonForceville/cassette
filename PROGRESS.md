# Speed work
Branch: SimonForceville/perf-speed (from main) · Worktree: ~/orca/workspaces/cassette/perf-speed · Machine: MBP · Plan: none · Updated: 2026-12-03

## Goal
Make the macOS app feel instant: page opening (albums, playlists, artists), smooth scrolling.
Only noticeable wins get merged (instant page opening, visibly smoother scrolling), not 5 ms.

## Current state
- `Cassette/App/PerfProbe.swift`: off unless launched with `CASSETTE_PERF_PROBE=1`; logs
  page-open time (push or sidebar change → first song row / cover card on screen) and scroll
  frame pacing (frames, hitches > 1.5× refresh, worst gap) to subsystem `app.cassette.perf`.
- Measured in the Tart VM with Release builds (`~/opt/vmtools/perfrun.sh`).

## Decisions (with reasons)
- Probe is env-gated and tiny, so it can stay in the code for future speed work.

## Baseline (VM, Release, 2026-12-03)
- Album page: first row after 110–155 ms. Artist page: 760 ms. Playlist (best-of) page: 680–860 ms.
- Scrolling Albums/Artists grids and a song list: 0–1 hitches per ~8 s at 60 Hz (already smooth in the VM).
- Songs screen: ~10 s spinner (whole library loaded before showing anything), every visit.

## Directions (5 proposed, 3 picked after a code review by a subagent)
1. Cache-first detail pages + parallel artist loads → picked (`perf-page-cache`)
2. Artwork pipeline (off-main decode, sized cache) → mostly exists already; prefetch folded into 5
3. Lighter rows/cells → picked together with artwork prefetch (`perf-artwork-cells`)
4. Observation granularity → already fine (position only read by leaf views); skipped
5. Songs screen: local library cache + first page first → picked (`perf-songs-cache`)

## Open questions
- VM numbers are relative (paravirtualised GPU); compare branches against the same baseline run.

## Next concrete step
Run the baseline with `~/opt/vmtools/perfrun.sh perf-speed`.
