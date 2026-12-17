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
Album list paging fixed (`allAlbums` pages past 500).

Memory round: the user picked A1 (native table for Songs), B1 (64 MB cover cache) and B2 (decode at
drawn size). All three are implemented (see Decisions), full suite green (1106 passed, 1 skipped),
and clicked through in the VM: select, ⇧/⌘-click, double-click plays, one- and multi-row context
menus, rating stars, artist link, A–Z bar, arrow keys, Back restores scroll and selection.
Footprint after the same browse script, main → before this round → now (MB): Albums scrolled
541 → 804 → 420, Artists 414 → 767 → 238, Songs 630 → 994 → 357, Songs scrolled 747 → 1021 → 379,
Home after 30 s 485 → 924 → 375. Research numbers below.
Footprint (`footprint -p Cassette`) in the VM after a fixed browse script, main → branch:
Albums scrolled 541 → 804 MB, Songs 630 → 994 MB, Home after 30 s 485 → 924 MB. Findings:
- Every decoded cover costs twice: `CG raster data` and `CoreAnimation` grow in lockstep (the
  GPU copy CA keeps per image). Decoding into CA's native BGRA format did not change that.
- The cache cap is not the floor: at caps 32, 64 and 120 MB, raster stayed ~130 MB after an album
  scroll (the cells LazyVGrid keeps alive hold their images; clearing view state on `onDisappear`
  changed nothing). Cap 320 (this branch) → raster 320 MB, total ~800 MB.
- Disk re-decode is cheap: grid 1 ms read + 2.4 ms decode on average (VM), thumbs under 1 ms.
- Songs screen: `heap` shows SwiftUI materialising a view value, closures, environment boxes and
  `ForEachState` for all 10,599 rows (~150–200 MB), versus ~35 MB of actual song data.

## Options put to the user (picked: A1, B1, B2)
- Songs: (A1) native NSTableView with cell reuse; (A2) SwiftUI `Table`; (A3) slim the List rows.
- Images: (B1) cap back to ≤120 MB (64 suggested); (B2) decode at the size actually drawn
  (rows 240→~96 px, artist circles 600→~300 px).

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

- (B1) The macOS cover cache is 64 MB, not 320: caps of 32/64/120 MB all ended an album scroll
  near ~410 MB, 320 MB near ~800 MB; covers that fall out re-decode from disk in ~3 ms.
- (B2) Two decode-only tiers, `row` (96 px on macOS, 144 on iOS) and `card` (320 px, macOS
  artist circles). They read the `thumb` and `grid` files (`ArtworkTier.fileTier`), so they add
  no download and no disk file; only RAM shrinks (a 44pt row held 7x the pixels it showed).
- (A1) The macOS Songs screen is an `NSTableView` (`SongTableView.swift`) whose reused cells host
  the SwiftUI `SongRow`. The SwiftUI List kept view state for all 10.6k rows. The table owns the
  mouse (select, double-click/Return to play, drag); the artist link and rating stars mark
  themselves with `songTableClickTarget()` so their clicks reach SwiftUI. Right-click opens the
  row's SwiftUI menu (`SongSelectionMenu`, shared with the other song lists). The Play/Shuffle
  and column headers sit above the table instead of scrolling with it. iOS keeps its List.
  The row's `NSHostingView` refuses first responder: taking focus swallowed the first click on
  a star or the artist link.

## Open questions
- Whether the prefetch should be a Settings toggle (it downloaded ~180 MB for this library).
- (fixed in 395fb7f) `allAlbums()` used to stop at 500 albums.

## Next concrete step
Have the user try the build on the Air (drag from the Songs table onto a sidebar playlist was not
tested in the VM), then `/handoff`: merge into main, `cassette-build`, ask before `cassette-copy-to-air`.
