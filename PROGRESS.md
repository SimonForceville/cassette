# ios-port
Branch: SimonForceville/ios-port (from main) · Worktree: ios-port · Machine: Mac (verifier) with DeepSeek sandbox · Plan: none · Updated: 2026-12-09

## Goal
Bring the macOS-only features and fixes of the fork to iOS, in eight tasks (T1-T8). Full task
list and rules: `IOS_PORT_BRIEF.md` (untracked, never committed). Per-task manual checklists and
the full gap analysis are in this file's history: `git show 42bf3f6:PROGRESS.md`.

## Current state
- Implementation of T1-T8 is committed. Every task passed the iOS Simulator build, the macOS build
  and its unit tests. The full iOS suite passed on the last run: 1067 tests, 0 failed (baseline 1065).
- Commits: 44bf3d3 (T1), d2ecfe1 (T2), 99012f9 (T3), b0c34de (T4), 38cca5d (T5), fe82ca1 (T6),
  1e3d405 (T7, includes a fix for a build error in T7), 42bf3f6 (T8, analysis only, no code change).
- Not done, so the feature is **not finished**:
  - Manual Simulator walks for T1-T7 (each task's checklist is in the history commit above).
  - Mutation checks for T2-T7 (break one production line, confirm a named test fails).
  - Owner's real-agent checks (T1, T2, T4, T5 need the real server and token on a real iPhone).
- Build hygiene: the app target builds with no warnings. The test target prints Sendable warnings in
  `CassetteTests/SongsLibraryCacheTests.swift` (file untouched on this branch, so pre-existing).
- Moves out of `Views/Platform/macOS/` (do-not-touch area; Opus reviewed each, macOS unchanged):
  `PlaylistSuggestionsPanel` → `Views/Browse/`; `ShowInPlaylistsSheet` → `Views/Browse/`;
  `PushHomeDestination` key → `DesignSystem/Platform/`. Staged as renames.

## Decisions (with reasons)
- 2026-12-06: the implementing agent (DeepSeek) runs in a container without a Swift toolchain and
  without commit rights, so the verifier (Mac) builds, tests and commits. Reason: the container
  cannot compile Swift.
- 2026-12-06: new iOS-only views go in `Cassette/Views/Platform/iOS/`; shared logic stays shared.
- 2026-12-06 (T4): `PlaylistSuggestionsPanel` moved from `Views/Platform/macOS/` to `Views/Browse/`.
  Reason: T4 names it as shared code; a shared file avoids duplicating the struct. The macOS
  `Spacer()` was restored exactly.
- 2026-12-06 (T5): `ShowInPlaylistsSheet` moved to `Views/Browse/` and the push-destination key to
  `DesignSystem/Platform/PushHomeDestination.swift`. Reason: T5 names the sheet as shared; the key
  is defined once.
- 2026-12-06 (T7): the queue/history segment uses the same `@AppStorage` key as macOS
  (`cassette.queueShowsHistory`). Reason: one saved choice per user.

## Open questions
- Test target warnings in `SongsLibraryCacheTests.swift` (Sendable closure, `now` main-actor
  property): pre-existing; decide whether to fix.
- `PlaylistSelectionRulesTests` is wrapped in `#if os(macOS)`, so it runs zero tests on iOS. The
  verifier has no macOS test command yet, so nothing runs it.
- T1 persistence (save, relaunch, forget) can only be checked with the real agent on a device.

## Next concrete step
On the Mac: open the iOS Simulator, follow the T1 checklist (items 1-9) in
`git show 42bf3f6:PROGRESS.md` (section "Ready for check > T1"), then record pass/fail under a new
"Manual walk" heading in this file.
