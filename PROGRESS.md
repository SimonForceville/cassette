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

## Open questions
- VM numbers are relative (paravirtualised GPU); compare branches against the same baseline run.

## Next concrete step
Run the baseline with `~/opt/vmtools/perfrun.sh perf-speed`.
