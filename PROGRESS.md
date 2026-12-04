# Show in Playlists
Branch: feat/show-in-playlists (from main) · Worktree: main · Plan: none · Updated: 2026-12-04

## Goal
"Show in Playlists…" for a song (right-click menus and the player's ⋯ menus, macOS): lists the
playlists that contain the song; clicking one opens it.

## Current state
Done and checked in the running app (test VM, real server, 41 playlists): the cold build shows
"Checking playlists… n of 41" for about two seconds, a warm lookup is instant, a song in four
playlists lists all four, a song in none shows the empty state, and clicking a row opens the
playlist. Entries verified in the song row menu and the player bar's ⋯ menu. 16 index tests pass,
full CassetteTests suite green. Not seen by hand: the offline footer and the full player's ⋯ entry.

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
  can open it without threading callbacks.
- Opening a playlist pushes it onto the stack on screen, after the sheet has closed, instead of
  `postNavigateToPlaylist`. That notification switches to Home and pushes, and the push is lost when
  the current section already shows a pushed page (same for the player bar's Go to Album/Artist: a
  separate, pre-existing bug).
- Cassette's virtual "The best of <artist>" playlists (built from stars, not on the server) are not
  listed: they are not server playlists.
- Smart playlists can't be told apart (SwiftSonic exposes no `readonly`/`validUntil`); their
  membership is as fresh as their last server-side evaluation, same as in Navidrome's own UI.
- Empty answers are distrusted, as in `PageCache`: a captive proxy answers 200 with nothing. Cost: a
  user who deletes every playlist keeps seeing the old answer (stale) until a list returns something.
- Offline (`serverState.isOnline` false) the sheet answers from the saved index without requests,
  so it never waits for a timeout.

## Open questions
- None.

## Next concrete step
User review, then `/handoff` to merge into main.
