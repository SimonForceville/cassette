# Fuzzy search and recent searches
Branch: SimonForceville/fuzzy-search (from main) · Worktree: fuzzy-search · Plan: none · Updated: 2026-12-05

## Goal
Search that forgives typos, split or joined words and partial words ("Niki", "star track",
"Nikki nair track" must all find Nikki Nair's "Startrack"), plus a local history of recent
searches offered by the macOS search field.

## Current state
Feature complete; whole test suite passes on macOS (1089 tests); checked in the test VM against a
real library of about 9,500 songs (index built in about 120 ms).
- `Cassette/Models/Domain/FuzzySearch.swift`: word matcher and `FuzzyIndex` (postings-based).
- `Cassette/Models/Domain/LibrarySearchIndex.swift`: index of songs, with albums and artists
  derived from them; `merged(query:index:server:)` ranks the index's hits with the server's.
- `Cassette/Services/Implementations/LibrarySearchIndexProvider.swift`: builds the index from
  `SongsLibraryCache` (pages the library once when nothing is cached, refreshes after 6 h).
- `SearchViewModel` merges server and fuzzy results; `SearchView` shows them.
- `RecentSearchesStore` (UserDefaults, per server) records a query when a result is opened or
  played, or when the query is left standing over its results for 2.5 s;
  `RecentSearchSuggestions` lists them under the empty search field on macOS (`RootViewMacOS`).
- Tests: `FuzzySearchTests.swift`, `LibrarySearchIndexProviderTests.swift`.
- Not done: iOS shows no recent queries (its empty search page still lists visited items only)
  and the iOS build was not run; offline search and the "Find in library" sheet still match exactly.

## Decisions (with reasons)
- Fuzzy matching is done in the client over the cached song list, merged with search3: the
  Subsonic API has no fuzzy search, and the list is already kept for the Songs screen.
- Every query word must match (fillers "and", "the", "feat" excepted): adding a word narrows
  results, as on the server. Typos need 4+ letters and the right first letter, to keep noise down.
- Search refreshes the song list only after 6 h (Songs screen: 10 min): paging a whole library
  is heavy on a small server, and server results are merged in anyway.
- `LibrarySongPager` duplicates the paging loop of `SongsListViewModel` instead of refactoring
  it: the Songs screen's loader is tied to its progress UI and was left untouched.
- Recent searches live in UserDefaults, not SwiftData: a dozen strings, and no schema change.
- Suggestions are a child view: the views owning the search field must not observe the store
  (see the warning at the top of `SearchView.swift`).
- Short words are matched strictly (under 6 letters: whole word only; 4 letters: no changed
  letter): on a real library "star track" otherwise pulled in "Stay", "Stalker", "Straight".
- No `onSubmit(of: .search)`: it never fired for the sidebar-placed field in the VM. Leaving a
  query standing records it instead.

## Open questions
- Should the Songs screen's loader be moved onto `LibrarySongPager`?

## Next concrete step
Owner tries the build; on their yes, from main: `git merge SimonForceville/fuzzy-search` (after
deleting this file).
