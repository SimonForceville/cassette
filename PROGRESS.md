# Go to a song's artist or album on macOS
Branch: SimonForceville/feat-go-to-artist (from SimonForceville/feat-song-multi-select) · Worktree: ~/orca/workspaces/cassette/feat-go-to-artist · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
From a song row: click the artist name under the title (underlined only while hovered, pointing-hand cursor) or use
"Go to Artist" / "Go to Album" in the song context menu, and land on that artist / album page. macOS only.

## Current state
Implemented in `Cassette/DesignSystem/Components/SongRow.swift` and compiled (see build result in the commit/report);
not exercised in the GUI. `SongNavigation` (macOS) is the shared helper: pushes `.artistById` / `.albumById` through
`\.pushHomeDestination` when present, else posts `postNavigateToArtist/Album`. `ArtistLinkText` is the hover-underlined
link used for the row subtitle. `SongContextMenuItems` gained `showsGoToArtist` (SongRow passes `showArtist`).
The old "Show in Album/Artist" TODO is removed.

## Decisions (with reasons)
- Environment push first, notification fallback: stays in the current section and Back returns to the list.
- Link is a `Text` + `onTapGesture` sized to its text (not a Button/full-width): clicks elsewhere on the row still select/play.
- `.pointerStyle(.link)`: deployment target is macOS 15.0, so no NSCursor push/pop needed.
- Go to Artist hidden when `showArtist == false` (artist page); selectable-list menu always shows it (default).

## Open questions
- Unverified in the GUI: whether the subview tap wins over `List(selection:)` row selection and over the enclosing
  plain Button in Search/Favorites rows.

## Next concrete step
Run the app and click an artist name in the Songs list, an album's track list and a Search result; check the row is not
selected/played and Back returns to the list.
