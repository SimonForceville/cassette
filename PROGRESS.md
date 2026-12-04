# Show in Playlists
Branch: feat/show-in-playlists (from main) · Worktree: main · Plan: none · Updated: 2026-12-04

## Goal
"Show in Playlists…" for a song (right-click menus and the player's ⋯ menus, macOS): lists the
playlists that contain the song; clicking one opens it.

## Current state
Implemented and building (macOS and iOS, no new warnings): `PlaylistMembershipIndex` (14 tests passing), `ShowInPlaylistsPresenter` + `ShowInPlaylistsViewModel`, `ShowInPlaylistsSheet` (presented from `RootViewMacOS`), `ShowInPlaylistsButton` in the song context menu (`SongContextMenuItems`), the queue row menu, the bottom player bar and the full player ⋯ menus. Not yet checked by hand in the running app.

## Decisions (with reasons)
- Local index in Cassette over the plain Subsonic API, not a library-agent endpoint. Subsonic and
  OpenSubsonic have no "playlists containing a song" call; Navidrome has one only in its private
  native API (`/api/song/{id}/playlists`), which rule B2 (SwiftSonic only) rules out. A local index
  works on any Subsonic server and keeps the branch PR-able upstream.
- Freshness: every lookup calls `getPlaylists` once and refetches only playlists whose `changed`
  or `songCount` moved (Navidrome bumps `updated_at` on every track change). New playlists are
  fetched, missing ones dropped. The answer is correct as of that call.
- Index saved per server as JSON under Caches, so a lookup while offline shows the last known
  answer, marked with its date.
- No hooks into `PlaylistService` mutations: a local edit bumps `changed` on the server, and the
  next lookup picks it up.
- UI is a sheet presented from the macOS root (one presenter on `AppContainer`), so every menu
  can open it without threading callbacks. Navigation uses `postNavigateToPlaylist`.
- Smart playlists can't be told apart (SwiftSonic exposes no `readonly`/`validUntil`); their
  membership is as fresh as their last server-side evaluation, same as in Navidrome's own UI.

## Open questions
- None.

## Next concrete step
Run the app (macOS) against a server with playlists: right-click a song > Show in Playlists…, check the cold build progress, the empty state, the offline footer, and that clicking a row opens the playlist.
