# Smooth scrolling and a local cover cache
Branch: SimonForceville/smooth-scroll-art-cache (from main) · Worktree: smooth-scroll-art-cache · Plan: none · Updated: 2026-12-17

## Goal
Scrolling the Songs, Albums and Artists screens is smooth, and cover art comes from a local
disk cache instead of the server whenever it can.

## Current state
Implemented, unit-tested (full suite green, new suites `ArtworkLocalCacheTests` and
`CoverFetchGateTests`, mutation-checked) and measured in the test VM with Release builds:
- Cold cache, same scripted scroll of Albums, Artists, Songs: main fetched 580 covers on screen
  (180 of them 1200 px, ~160 KB each); the branch fetched 227 (no 1200 px), served 454 from disk,
  and prefetch saved ~4,000 grid covers (~180 MB) to disk in about 90 s.
- Warm (second launch): 1 network fetch, 611 disk reads; albums are fully drawn in the first
  screenshot right after a fast scroll.
- Albums and Artists grids scroll at 60 fps on both builds in the VM.
- Songs scrolls at ~32 fps in the VM on both builds, warm. This did not change with covers,
  shadows, the extra columns or the artist link removed (env-gated experiment, reverted), and a
  `sample` of the app during the scroll showed the main thread ~98% idle: the VM's virtual GPU
  is the limit there, so the VM cannot show what the Songs list costs on real hardware.
Waiting on the user to try the build on real hardware.

## Decisions (with reasons)
- Album grid cells ask for the `grid` tier explicitly. The size heuristic (`size*2 >= 480 → hero`)
  made every macOS grid cell wider than 240pt load 1200 px covers: 6x the pixels to download,
  resize on the server and decode, and only ~20 of them fit the 120 MB RAM budget.
- A tier missing on disk is decoded down from a larger tier's file before going to the network.
  Covers already saved as `hero` by the old grid cells keep serving the grid, and rows reuse grid files.
- On-demand fetches are served newest first (LIFO). A fast scroll queued requests for cells already
  scrolled past, and the cells on screen waited behind all of them.
- The placeholder no longer pulses. Each loading cell ran a `repeatForever` animation (plus an
  `AsyncImage` and a `GeometryReader`), so a screen of loading covers redrew continuously.
- A cover already in RAM is drawn in the cell's first frame (no `.task` round trip, no flash).
  The cache's storage is `@ObservationIgnored`, so reading it in `body` creates no dependency.
- Albums and Artists screens (and the Songs list, for its albums) prefetch every cover to disk in
  the background at low priority, so the cache becomes complete instead of filling only where the
  user has scrolled. No Settings toggle yet.
- Song rows in the Songs list show their album's cover (from `allAlbums`). Per-track ids (one per
  song, and changed whenever a file's tags change) meant one server fetch per row.
- The cover revalidation store encodes and writes off the main actor: a sample showed its JSON
  encode taking ~40 ms on the main thread every 2 s while covers arrived.

## Open questions
- Whether the prefetch should be a Settings toggle (it downloaded ~180 MB for this library).
- `allAlbums()` asks `getAlbumList2` for 500 albums and never pages: libraries above 500 albums
  show only the first 500 on the Albums screen. Separate bug, not fixed here.

## Next concrete step
User tries the branch build on real hardware; if Songs still stutters, run
`sample Cassette 5 -file /tmp/songs.txt` on that machine while scrolling and read the main thread.
