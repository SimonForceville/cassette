# Column browser (Genre → Artist → Album)
Branch: SimonForceville/column-browser (from SimonForceville/song-columns 087f912) · Worktree: ~/orca/workspaces/cassette/column-browser · Machine: MBP · Plan: none · Updated: 2026-12-04

## Goal
Feature #3 of the 2026-12-04 list: an iTunes-style column browser above the macOS Songs table. Picking a genre narrows artists, albums and the table; then artist, then album. No speed cost (profile before/after in the VM).

## Current state
- SongBrowser.swift (selection + pure column builder), SongBrowserView.swift (three Lists), VM filters `fullDisplay` to the picked rows, toolbar toggle + ⌘B, persisted visibility (`cassette.songBrowserVisible`).
- Genres are grouped case-insensitively ("Jazz"/"jazz"). Library has ~1,060 genre strings (lastgenre); the graph-genre work (#4) will clean that up.
- VM-tested: open with ⌘B, type-select a genre, pick artist and album; table follows.
- SongBrowserTests (6) pass.

## Decisions (with reasons)
- Built entirely from the already-loaded song list, off-main: no server requests, so each click is instant and the user's server isn't loaded.
- Hidden browser = full table (picks kept for next time), so a forgotten filter can't hide songs.
- Based on song-columns because both change SongsListView / SongsListViewModel.

## Open questions
- None.

- Perf probe with browser hidden: unchanged (scratchpad perf-cb.txt: pages 32-38 ms, Songs open 1285 ms, Songs scroll 114 fr/32 hitches, same as song-columns).

## Next concrete step
Wait for Simon's yes to merge song-columns then this branch into main; delete PROGRESS.md in the merge.
