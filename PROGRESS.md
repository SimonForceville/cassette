# Songs table columns
Branch: SimonForceville/song-columns (from main 76b8c07) · Worktree: ~/orca/workspaces/cassette/song-columns · Machine: MBP · Plan: none · Updated: 2026-12-04

## Goal
Feature #2 of the 2026-12-04 list: the macOS Songs list becomes a table with optional, sortable columns (album, genre, year, rating, plays, last played, added, BPM, mood, energy, valence, format). All data comes from Navidrome; only the rating is editable (setRating). Must not make the app feel slower (profile before/after in the VM).

## Current state
- Done and VM-tested (Release): header sort on every column (click again reverses), right-click column picker, star rating writes setRating (verified in log, test rating cleared again), pinned opaque header, album order keeps tracks together with "[Unknown Album]" last, ordering returns to the top.
- Sorts are fast: title order is ranked once per library copy, every other ordering compares integers (9062 songs: 18-67 ms in the VM; before ranking, a header click took ~2 s).
- Perf vs main (scratchpad perf-cols-before.txt / perf-cols-after2.txt): page opens 30-39 ms vs 29-48 ms, Songs open 1217 vs 1178 ms, Songs scroll 109 fr/33 hitches vs 113 fr/43 hitches: no difference.
- Full unit suite: 887 passed.
- Pre-existing, not this branch: the Songs list scrolls at ~36 fps in the VM (both before and after).

## Decisions (with reasons)
- Columns live inside the existing List rows (not a SwiftUI Table): keeps the selection, drag, ⌘A and lazy-row machinery that was tuned for 9k+ songs.
- New persisted sort key `cassette.songTableSort` (key:dir); the toolbar menu still offers the four classic orderings.
- Energy/valence come from prefixed MOOD tags ("energy:high", "valence:low") that Marley (music LXC) will write via beets once Simon confirms; until then those columns are empty.
- Rating edits don't re-sort the list (row stays under the pointer).

## Open questions
- Marley's MOOD tag write is waiting for Simon's direct confirmation in the Marley session.

- Text columns are ranked over distinct values and titles ranked once (cached in the VM per library generation): a localized compare per pair made each new ordering take seconds.

## Next concrete step
Wait for Simon's yes to merge into main (and push to the fork); then delete PROGRESS.md in the merge.
