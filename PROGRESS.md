# Turn off mood playlists (list item 3)
Branch: SimonForceville/feat-mood-playlists-toggle (from main) · Worktree: ~/orca/workspaces/cassette/feat-mood-playlists-toggle · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
A setting stops Cassette creating and refreshing the weekly mood playlists, and hides the mood cards.

## Current state
Done. MoodPreferences.isEnabled (cassette.mood.enabled, default on); runWeeklySyncIfNeeded returns .disabled first thing; Discover hides mood cards; toggle in macOS Settings > Integrations. macOS build passes; MoodPlaylistServiceTests pass incl. 2 new ones, which fail with the guard removed.

## Decisions (with reasons)
- Off does not delete existing playlists on the server: deleting user-visible data from a switch is surprising. The existing Playlists filter can hide them.
- Toggle added to macOS settings only; iOS settings not touched (iOS out of scope).

## Open questions
None.

## Next concrete step
User: Settings > Integrations > untick Create Mood Playlists; relaunch on a Wednesday-or-later week and check no Cassette · playlists reappear; then merge.
