# Library agent connection
Branch: SimonForceville/marley-connection (from main 7fedf6d) · Worktree: marley-connection · Machine: MBP · Plan: docs/library-agent-api.md · Updated: 2026-12-04

## Goal
Shared base for three features that call a self-hosted library agent: add music from search,
playlist from a song, remove-from-playlist as a bad-match signal. This branch holds the client,
the service, Settings, and the API contract; the features branch off it.

## Current state
- `Cassette/Services/LibraryAgent/`: wire types, `LibraryAgentClient` (bearer token, JSON), `LibraryAgentService` (config in Keychain, calls).
- Settings › Integrations › Library Agent (macOS): name, address, token; Test & Save.
- Tests: `LibraryAgentClientTests`, `LibraryAgentServiceTests`.
- The agent side is not built yet; the contract is agreed in principle.

## Decisions (with reasons)
- Generic "library agent" naming and a user-set display name: the repo is public and must not describe the owner's setup.
- Config saved only after a passing health check: a typo'd address would otherwise fail later in every feature.
- One job resource for acquisitions and playlists, per the agent's review.

## Open questions
- Final contract field names once the agent ships its API.

## Next concrete step
Build and run `LibraryAgentClientTests` / `LibraryAgentServiceTests`, then branch the three features off this one.
