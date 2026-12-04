# Songs table columns
Branch: SimonForceville/song-columns (from main 76b8c07) · Worktree: ~/orca/workspaces/cassette/song-columns · Machine: MBP · Plan: none · Updated: 2026-12-04

## Goal
Feature #2 of the 2026-12-04 list: the macOS Songs list becomes a table with optional, sortable columns (album, genre, year, rating, plays, last played, added, BPM, mood, energy, valence, format). All data comes from Navidrome; only the rating is editable (setRating). Must not make the app feel slower (profile before/after in the VM).

## Current state
- Implemented: SongColumn/SongTableSort/SongColumnValues (Models/Domain/SongColumn.swift), header + cells + RatingStars (DesignSystem/Components/SongTableColumns.swift), SongRow `columns:` init, SongsListView Section header, VM setRating with optimistic update, cache rating overrides persisted in the snapshot.
- Unit tests: SongTableTests (10) + SongsLibraryCacheTests + SongsListLetterIndexTests pass.
- Baseline perf (main, VM, Release): scratchpad perf-cols-before.txt; Songs scroll 113 frames / 43 hitches in 3 s, Songs open 1178 ms.

## Decisions (with reasons)
- Columns live inside the existing List rows (not a SwiftUI Table): keeps the selection, drag, ⌘A and lazy-row machinery that was tuned for 9k+ songs.
- New persisted sort key `cassette.songTableSort` (key:dir); the toolbar menu still offers the four classic orderings.
- Energy/valence come from prefixed MOOD tags ("energy:high", "valence:low") that Marley (music LXC) will write via beets once Simon confirms; until then those columns are empty.
- Rating edits don't re-sort the list (row stays under the pointer).

## Open questions
- Marley's MOOD tag write is waiting for Simon's direct confirmation in the Marley session.

## Next concrete step
`~/opt/vmtools/perfrun.sh song-columns --songs`, compare with perf-cols-before.txt, then click-test header sort / column menu / rating in the VM.
