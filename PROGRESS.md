# seek-stall
Branch: SimonForceville/seek-stall (from main) · Worktree: seek-stall · Plan: none · Updated: 2026-12-05

## Goal
A click on the scrubber to a position that is not buffered yet (typically soon after a track started or was skipped to) must buffer and resume at the target, never leave the player silently stopped.

## Current state
Fix and unit tests done and committed. macOS Debug build is clean (unsigned); `SeekRecoveryTests` pass on macOS. The behaviour against a real server and a slow buffer is reasoned from the AudioStreaming sources, not reproduced.

- `SeekRecovery` (new, pure state) decides: hold a seek back until the engine reports `.playing` for the new stream; keep a handed-over seek "unresolved" until progress passes the target; restart the stream at the target (max 2 times) on a stall or engine error while a seek is outstanding, then give up with the existing error state.
- `PlayerService`: all four `audioPlayer.play` call sites go through `startEngineStream`; `seek(to:)` uses the decision; `handleAudioStateChanged(.playing)` applies the held seek; `handleAudioError` recovers; a 10 s watchdog catches a seek that never takes effect; the progress timer shows the held target and clears loading/error once a seek is confirmed.

- Checked in the test VM (2026-12-05): play, seek mid-track, and skip then seek 0.3 s later (three times) all
  land on the target and keep playing with this build. The same sequence also works on the build without the
  fix, so the stall was not reproduced there (fast link): the fix is unproven against the real symptom.

## Decisions (with reasons)
- Fix lives in PlayerService, not the AudioStreaming package: the package is a remote dependency, not vendored.
- A seek is held back on the app's own "awaiting first play" flag, not on the engine's `.bufferring` state, because `.bufferring` also covers a mid-track rebuffer, where seeking must stay immediate.
- The engine's own `state == .playing` is re-read before trusting a `.playing` callback or the flag, so a late or missed callback cannot hold seeks back forever.
- Buffering is shown as `.loading` only for a held seek, a restart, and a retry out of the error state; ordinary seeks keep `.playing` to avoid a spinner flash on every click.
- The same engine failure arrives twice (state callback and unexpected-error callback); only the latter recovers, so one failure costs one restart.

## Open questions
- Not reproduced against a real server: which of the ranked causes (seek before the stream opened, failed or hung ranged request) the user hits most. The `[SEEK]` log lines in the player log category say which recovery fired.
- The 10 s stall timeout is a guess; a very slow link may want longer.

## Next concrete step
Use this build for a day on the machine where the stall happens: skip tracks quickly and click mid-scrubber. If it still stalls, read the `[SEEK]` lines (`log stream --level info --predicate 'process == "Cassette" AND eventMessage CONTAINS "[SEEK]"'`) to see which recovery fired.
