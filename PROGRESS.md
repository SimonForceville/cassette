# Page cache (instant revisits)
Branch: SimonForceville/perf-page-cache (from perf-speed probe commit) · Worktree: ~/orca/workspaces/cassette/perf-page-cache · Machine: MBP · Plan: none · Updated: 2026-12-03

## Goal
Album, artist, playlist (and artist best-of) pages open instantly on a revisit and after relaunch,
and open faster the first time. Measured before: album 110-155 ms, artist ~760 ms, playlist
680-860 ms to first content, identical on every revisit.

## Current state
Done, committed, tests green (see the commit). Not yet measured in the VM.

- `Services/Cache/PageCache.swift`: one synchronous, lock-protected cache (not an actor, so a view
  model can seed in `init`). Albums, artists, playlists, artist info, starred list. Memory LRU for
  the session; album/artist/playlist also as JSON snapshots under `Caches/app.cassette/pages-v1/<server>/`.
  Keyed by server id. Fetch tokens (`beginFetch` / `store…`) drop an answer that raced a mutation or `clear`.
  Snapshots read from disk are never "fresh" (`freshPlaylist` only returns this session's copies).
- `LibraryService`: `album/artist/playlist/getStarred2/getArtistInfo` still always go to the network and
  refresh the cache; new synchronous peeks `cachedAlbum/Artist/Playlist/ArtistInfo/Starred2` on
  `LibraryServiceProtocol` (default nil, so stubs are unchanged). Empty answers are never cached
  (album, artist); an empty playlist answer drops the entry. star/unstar and music-folder change drop the
  starred copy. `getArtistInfo` dedups concurrent calls.
- `PlaylistService`: its `detailCache` is gone; it reads/writes the shared `PageCache` (list cache stays,
  now cleared when the active server changes). Every mutation (add/remove/reorder/rename/description/
  delete/restore/removeAppended) updates or drops the entry and rolls back on failure. A whole-list write
  with songs the cache has not seen (Add Music) drops the entry instead of keeping a partial copy.
- `ServerService` (optional `pageCache`): removeServer / setActiveServer clear the other servers' pages.
- View models (`Album/Playlist/ArtistDetail`, `ArtistBestOf`) seed from the cache in `init`, then
  revalidate and replace only if the content changed. Album/playlist fetch now runs concurrently with
  `downloadedSongIds`. `ArtistDetailViewModel.loadAll` starts load, bio, similar artists (and on iOS top/liked
  songs) together.
- Views (macOS and iOS detail pages, best-of): the view model is built while the first `body` runs
  (`Utilities/ViewModelHolder.swift`) instead of in `.task`, so there is no `LoadingStateView` frame.
- Download flags are not cached; seeded rows start "not downloaded" and `load()` fixes them from the local
  store before the server answers. Star state is live in the rows as before.

## Decisions (with reasons)
- Cache is a lock-protected class, not an actor: an actor hop in `init` would put the empty frame back.
- Keyed by server UUID only (not URL): an edited URL on the same id is corrected by revalidation.
- Album/artist: an empty 200 keeps the seeded content (treated like a failure). Playlist: an empty answer
  is shown (a playlist can really be emptied elsewhere) and the old entry is dropped.
- Offline (`!isOnline`) the cache is not used; the downloaded copy stays the only offline source.
- Prefetch on hover was not done (needs touching every grid cell; revisit instead).
- Not covered by an explicit invalidation (corrected by revalidation within one round trip): playlists
  rewritten by Mood/Wrapped services, cover changes.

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
- `LibraryService.cachedClient` is never rebuilt on a server switch (pre-existing); pages are cached under
  the server the client was built for, so they stay consistent with that client.
- Tab-level cost still left on the artist page: `getArtist` itself on Navidrome is slow server-side.

## Next concrete step
Measure in the VM: `~/opt/vmtools/perfrun.sh perf-page-cache`, compare "open page: content after N ms"
for first visit vs revisit vs relaunch (disk snapshot) against the perf-speed baseline.
