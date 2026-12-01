# Hide sidebar sections (list item 5)
Branch: SimonForceville/feat-hide-sidebar-sections (from main) · Worktree: ~/orca/workspaces/cassette/feat-hide-sidebar-sections · Machine: MBP · Plan: none · Updated: 2026-12-02

## Goal
Settings > General lets the user hide Radio, Fresh Releases, Wrapped and other sidebar sections.

## Current state
Done. Hidden set stored in UserDefaults (cassette.sidebar.hiddenSections); RootViewMacOS filters rows and falls back to Home if the visible section is hidden. macOS build passes; SidebarSectionVisibilityTests (4) pass.

## Decisions (with reasons)
- Home cannot be hidden: it is the fallback destination.
- Library header kept even when all its rows are hidden: the folder scope picker lives there.

## Open questions
None.

## Next concrete step
User: Settings > General > Sidebar, untick Radio/Fresh Releases/Wrapped, check the sidebar; then merge.
