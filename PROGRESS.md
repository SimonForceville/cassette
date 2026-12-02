# Pin artists to Home
Branch: SimonForceville/feat-pin-artists (from main) · Worktree: ~/orca/workspaces/cassette/feat-pin-artists · Machine: MBP · Updated: 2026-12-02

## Goal
Artists can be pinned to Home like albums and playlists: sidebar "Pinned" section, Home pinned grid, context menu on the artists grid, and a pin button on the artist detail toolbar (mirrors the playlist one on `SimonForceville/feat-pin-playlist-from-detail`).

## Current state
Implemented, builds warning-free, `PinServiceArtistTests` (4 tests) pass. Tested by hand: pinning works; clicking an artist in the Artists grid did not open it (fixed, see Decisions; fix not yet re-tested).
- `PinnedItemType.artist` added; every switch over it handles `.artist` (RootViewMacOS sidebar row + `pinnedDetail`, HomeView offline check / nav destination / cover / lazy songs).
- Sidebar row: round 22pt cover, `music.mic` placeholder; detail opens `ArtistDetailMacOS(showBackButton: false)`.
- Home pinned card: circular cover, navigates to `HomeDestination.artistById`; its context menu drops Play/Shuffle/Queue for artists.
- `ArtistsListMacOS` grid cards get `collectionContextMenu(itemType: .artist, ...)` (Pin to Home / Unpin from Home), on the card inside the NavigationLink.
- `ArtistDetailMacOS` toolbar pin button (`@Query` on the pin id, toast on pin, error toast at the 6-pin limit).
- Widget: `WidgetSyncService.syncPinned` already skips unknown item types (`default: return nil`), so artist pins never reach the widget; no widget change.
- `CassetteTests/PinServiceTests.swift` (suite `PinServiceArtistTests`).

## Decisions (with reasons)
- Widget does not show artists: `SharedPinnedItem.Kind` is a persisted cross-process JSON contract ("never rename fields"); adding a case would also need widget UI work. Skipping is the existing graceful path.
- Context menu only on the macOS artists grid (`ArtistsListMacOS`): it is the only macOS place artists render as cells with no menu today; `ArtistRow`/`ArtistGridCard` are shared with iOS, so changing them would widen scope.
- Pin subtitle is the literal "Artist" (existing localized string), not an album count, because the snapshot would go stale.
- Offline Home: an artist pin is shown offline when any downloaded track has that `artistId`.
- Reused `collectionContextMenu` instead of a new artist menu; it already hides Play actions when `songs` is empty and favorites when `favoriteType` is nil.

- The artist menu goes on the card inside the NavigationLink, never around the link: wrapped around it, clicks stopped opening artists and SwiftUI logged "no matching navigationDestination declaration visible from the location of the link" (seen in the Air's unified log, 2026-12-02). Every other grid already puts the menu inside.

## Open questions
- Should artist pins also appear in the widget (needs a new `SharedPinnedItem.Kind` and widget layout)?
- Should the search-result artist rows and Favorites artist rows get a Pin menu too (shared with iOS)?

## Next concrete step
User tests: build and run the macOS app, then (1) Sidebar > Artists, right-click an artist, choose "Pin to Home": a "Pinned to Home" toast appears and the artist shows in the sidebar Pinned section with a round cover; (2) click it: the artist detail opens with no back button and the toolbar pin is filled; (3) click the filled pin: it is unpinned and leaves the sidebar; (4) open another artist from Artists and click the empty pin in the toolbar to pin it; (5) pin 6 items total then pin a 7th: an error toast about the limit appears; (6) iOS/Home: pinned artist card is circular and opens the artist.
