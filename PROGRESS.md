# Smooth scrolling and a local cover cache
Branch: SimonForceville/smooth-scroll-art-cache (from main) · Worktree: smooth-scroll-art-cache · Plan: none · Updated: 2026-12-17

## Goal
Scrolling the Songs, Albums and Artists screens is smooth, and cover art comes from a local
disk cache instead of the server whenever it can.

## Current state
Diagnosis done (see Decisions), implementation in progress.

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
- Albums and Artists screens prefetch every cover to disk in the background at low priority, so the
  cache becomes complete instead of filling only where the user has scrolled.
- Song rows in the Songs list show their album's cover. Per-track ids (one per song, and changed
  whenever a file's tags change) meant one server fetch per row.

## Open questions
- Whether the prefetch should be a Settings toggle.

## Next concrete step
Edit `Cassette/Services/Implementations/ArtworkImageCache.swift`.
