# Songs screen cache
Branch: SimonForceville/perf-songs-cache (from perf-speed) · Worktree: ~/orca/workspaces/cassette/perf-songs-cache · Machine: MBP · Plan: none · Updated: 2026-12-03

## Goal
Reopening Songs is instant; first open shows rows within ~1 s. Fewer full-library refetches
(a 9,000-song library took ~10 s per visit and once knocked the server over, HTTP 502).

## Current state
- `Cassette/Services/Cache/SongsLibraryCache.swift`: main-actor cache of the song list, owned by
  `AppContainer.songsLibraryCache`. Memory (last 2 scopes, plus per-sort `SongsDisplay` so a revisit
  needs no sort) and a JSON snapshot in `Caches/app.cassette/songs/songs-<server>-<scope>.json`
  (written off-main, atomic). Key = server id + music folder id + `baseURL|username` fingerprint,
  so server/folder/address changes are plain misses. Fresh window 10 min (injected clock).
- `SongsListViewModel.load(sort:force:)`: shows the cached list at once (memory, else disk);
  skips the network if fresh and not forced; otherwise pages. Cold: first page published as soon as
  it arrives (`isLoadingMore`, view shows "N songs loaded…" row), remaining pages 3 at a time
  (lock-step batches), full sorted list swapped in at the end. Warm refresh is silent and swaps only
  if the list differs (`listRevision` bumps; the view clears the row selection then). A failed
  refresh keeps the cached list; a failed cold load shows the partial list + error and caches nothing.
  Pull-to-refresh and Retry pass `force: true`.
- Tests: `CassetteTests/SongsLibraryCacheTests.swift` (cache + VM-with-cache suites), no sleeps.
  `SLDownloadStub` in `SongsListLetterIndexTests.swift` is now internal (reused).
- Not measured on a real 9k library yet.

## Decisions (with reasons)
- Persist `[Song]` (SwiftSonic DTO, already Codable), not `DisplayableSong`: downloads and the
  recently-added/release-date sorts need the DTO.
- Fetch runs under the view's task, so leaving the screen mid-cold-load cancels it (no single-flight).
- Lock-step batches of 3 pages instead of a rolling window: simpler; costs at most one slow page of idle.

## Open questions
- Relaunch cost is JSON decode of ~9k `Song`s + a sort, off-main: measure with the probe ("open section").
- Snapshots of a removed server linger in Caches until the OS purges them (`invalidate(serverId:)` exists, unwired).

## Next concrete step
Measure in the VM: `~/opt/vmtools/perfrun.sh perf-songs-cache` (cold, second visit, relaunch).
