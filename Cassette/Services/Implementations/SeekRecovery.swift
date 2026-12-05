// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Bookkeeping that keeps a seek from leaving the player silent. Pure state, no engine and no clock, so
/// every decision is unit-testable; `PlayerService` owns one and acts on what it returns.
///
/// Why it exists. AudioStreaming's `seek(to:)` is fire-and-forget and silently loses the request in two
/// situations that a quick skip-then-click produces:
///
/// 1. The seek lands before the engine has started the new stream. `play(url:)` leaves the engine in a
///    "pending next" state in which the playing entry is still the PREVIOUS track, so the request is booked
///    on a track that is already gone and the new one plays from 0. (A seek that lands after the response
///    headers but before the first packets are parsed is worse: the engine suspends the stream and has
///    nothing left to wake it, and a second click is ignored because a seek is "already requested".)
/// 2. The ranged request the seek opens fails or hangs. A non-2xx answer puts the engine in its error state,
///    and a hung connection has a 60 s timeout. Either way nothing plays until the user seeks again.
///
/// So a seek is held back until the engine reports `.playing` for the new stream, and once a seek has been
/// handed to the engine it stays "unresolved" until playback is seen to move past the target. A seek that
/// stays unresolved (stall watchdog) or an engine error while one is unresolved restarts the stream at the
/// target, a bounded number of times, instead of leaving the player stopped.
nonisolated struct SeekRecovery: Equatable, Sendable {
    /// How many times a stream is restarted for one user seek before giving up and showing an error.
    static let maxRestarts = 2
    /// Playback counts as having moved past a seek once it is this far beyond the target, in seconds.
    static let progressTolerance: TimeInterval = 0.5

    enum SeekDecision: Equatable, Sendable {
        /// Hand the seek to the engine now.
        case forward
        /// The engine has not started this stream yet; apply the target once it reports `.playing`.
        case deferUntilPlaying
    }

    enum FailureDecision: Equatable, Sendable {
        /// No seek is waiting on the engine, so the failure is not ours to recover from.
        case notSeekRelated
        /// Replay the current source and seek to the target once it plays.
        case restart(at: TimeInterval)
        /// The restart budget is spent; surface the error.
        case giveUp
    }

    /// True from the moment a stream is handed to the engine until the engine first reports `.playing`.
    private(set) var isAwaitingFirstPlay = false
    /// A seek that arrived while `isAwaitingFirstPlay`, applied by `enginePlaying()`.
    private(set) var deferredTarget: TimeInterval?
    /// A seek the engine has been given but has not yet been seen to honour.
    private(set) var unresolvedTarget: TimeInterval?
    private(set) var restartsLeft = SeekRecovery.maxRestarts

    /// A seek is outstanding, either held back or handed over and not yet confirmed.
    var hasPendingSeek: Bool { deferredTarget != nil || unresolvedTarget != nil }

    /// A new stream was given to the engine (a track start, a replay, a restart): nothing from the previous
    /// stream carries over.
    mutating func streamStarted() {
        isAwaitingFirstPlay = true
        deferredTarget = nil
        unresolvedTarget = nil
        restartsLeft = Self.maxRestarts
    }

    /// The user asked to seek. `engineIsPlaying` is the engine's own state: if it says `.playing`, a missed
    /// `.playing` callback cannot keep seeks held back forever.
    mutating func userSeek(to target: TimeInterval, engineIsPlaying: Bool) -> SeekDecision {
        restartsLeft = Self.maxRestarts
        if isAwaitingFirstPlay && engineIsPlaying { isAwaitingFirstPlay = false }
        guard isAwaitingFirstPlay else {
            deferredTarget = nil
            return .forward
        }
        deferredTarget = target
        unresolvedTarget = nil
        return .deferUntilPlaying
    }

    /// The engine reports `.playing` for the stream that was started. Returns the seek that was held back,
    /// if any, for the caller to hand to the engine.
    mutating func enginePlaying() -> TimeInterval? {
        isAwaitingFirstPlay = false
        let target = deferredTarget
        deferredTarget = nil
        return target
    }

    /// The caller handed `target` to the engine. `confirmable` is false for a stream that cannot seek (an Ogg
    /// stream, a live stream): the engine will never move, so there is nothing to watch for.
    mutating func seekForwarded(to target: TimeInterval, confirmable: Bool) {
        unresolvedTarget = confirmable ? target : nil
    }

    /// Feed the engine's progress. Returns true the moment an unresolved seek is seen to have taken effect.
    mutating func progressObserved(_ progress: TimeInterval) -> Bool {
        guard let target = unresolvedTarget, progress.isFinite,
              progress >= target + Self.progressTolerance else { return false }
        unresolvedTarget = nil
        return true
    }

    /// True when a seek was handed to the engine and playback has not moved past it.
    var hasStalled: Bool { unresolvedTarget != nil }

    /// The stall watchdog fired or the engine raised an error. Decides whether to restart the stream.
    mutating func failureObserved() -> FailureDecision {
        guard let target = deferredTarget ?? unresolvedTarget else { return .notSeekRelated }
        guard restartsLeft > 0 else {
            deferredTarget = nil
            unresolvedTarget = nil
            return .giveUp
        }
        restartsLeft -= 1
        // The restart is a fresh stream: hold the target back until it plays, exactly like a seek that
        // arrived while a track was starting.
        isAwaitingFirstPlay = true
        deferredTarget = target
        unresolvedTarget = nil
        return .restart(at: target)
    }

    /// Drop everything outstanding (pause, stop, track change handled by `streamStarted`).
    mutating func cancel() {
        deferredTarget = nil
        unresolvedTarget = nil
    }
}
