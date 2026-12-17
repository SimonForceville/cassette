# Artist page: Albums | Songs
Branch: SimonForceville/artist-songs (from main a6efb3b) · Worktree: artist-songs · Plan: none · Updated: 2026-12-17

## Goal
The macOS artist page shows only the albums, so finding a song means knowing its album. A segmented
"Albums | Songs" switch in the section header shows every song of the artist's albums in one table instead.

## Current state
- `ArtistSongsModel` (ViewModels/ArtistSongsModel.swift): reads every album of the artist (5 at a time, cached
  albums first), drops duplicate ids, sorts and maps through `SongsDisplay` like the library's Songs table;
  rating, download and remove-download per row; offline it shows the downloaded tracks.
- `ArtistDetailMacOS`: Albums mode is the old ScrollView; Songs mode is the whole page as one `List(selection:)`
  (hero, bio and switch as the first row, the Songs table with its pinned sortable header, similar artists last),
  so rows select, double-click to play, have the context menu and drag to playlists.
- `SongsListRows` (SongsListView.swift) is no longer private, so the artist page reuses it.
- Tests: `ArtistSongsModelTests`.

## Decisions (with reasons)
- Title A–Z is the default order (own key `cassette.artistSongSort`): the view is for finding a song.
- Columns are shared with the library's Songs screen (`cassette.songColumns`): one table, one setup.
- Only songs on the artist's own albums; guest appearances on other artists' albums are not searched for.

## Open questions
- None.

## Next concrete step
Check by hand in the running app: an artist page, click "Songs", sort by a header, double-click a row.
