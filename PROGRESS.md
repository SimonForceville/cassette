# Add music from search
Branch: SimonForceville/search-add-music (from SimonForceville/marley-connection) · Worktree: search-add-music · Plan: docs/library-agent-api.md · Updated: 2026-12-04

## Goal
On macOS, an "Add to Library" section at the end of search results asks the library agent for
candidates when the user clicks, lets them add one, and follows the addition until it lands.

## Current state
- 2026-12-04: tested in the macOS test VM against a mock agent (works end to end); VM speed probe unchanged against main (page opens, Songs open, scroll).
- `AcquisitionTracker` (Services/LibraryAgent): app-wide, created once in AppContainer; remembers jobs by title+artist, polls `job(id:)`, fires the "Added" toast once.
- `AddToLibraryViewModel` (ViewModels): Find row -> searching -> up to 3 candidates / error; `reset()` on a new query.
- `AddToLibrarySection.swift` (Views/Main, macOS only): section, candidate rows, `AcquisitionPoller` (background of SearchView's content, polls every 5 s while on screen), `SearchNoResultsView`.
- SearchView: two `#if os(macOS)` call sites plus the poller; its body observes nothing new.
- Tests: `AddToLibraryTests.swift` (12 passing).

## Decisions (with reasons)
- Poller sits behind the list, not in the section: the list is lazy, so a section scrolled out of view would otherwise never start polling.
- Section shown after real results and after "No results"; not offline or on a search error (the search has not finished successfully).
- Jobs from `activeJobs(kind:)` are not loaded: they carry no title or artist to match a candidate by; the agent's own `queued` availability covers a relaunch.
- Job state `running`/unknown shows "Working…" (the spec lists no label for it).

## Open questions
- Whether the section should also appear while offline/on a search error if the agent is reachable.

## Next concrete step
Try it in the app against a real agent: Find, Add, watch the label and the toast.
