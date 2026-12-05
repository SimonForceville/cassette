// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
@testable import Cassette

// Locks the seek bookkeeping that keeps a seek from leaving the player silent: a seek that arrives while the
// engine is still opening a stream is held back, and a seek the engine never honours (or fails on) restarts the
// stream at the target a bounded number of times. Pure state, so no engine, no network and no clock.

@Suite("SeekRecovery")
struct SeekRecoveryTests {

    // MARK: - Seek while the stream is starting

    @Test func seekBeforeEnginePlaysIsHeldBack() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        #expect(recovery.userSeek(to: 120, engineIsPlaying: false) == .deferUntilPlaying)
        #expect(recovery.deferredTarget == 120)
    }

    @Test func heldSeekIsHandedOverWhenEnginePlays() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        _ = recovery.userSeek(to: 120, engineIsPlaying: false)
        #expect(recovery.enginePlaying() == 120)
        #expect(recovery.deferredTarget == nil)
        #expect(recovery.isAwaitingFirstPlay == false)
    }

    @Test func latestHeldSeekWins() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        _ = recovery.userSeek(to: 30, engineIsPlaying: false)
        _ = recovery.userSeek(to: 90, engineIsPlaying: false)
        #expect(recovery.enginePlaying() == 90)
    }

    @Test func playingWithoutHeldSeekReturnsNothing() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        #expect(recovery.enginePlaying() == nil)
    }

    @Test func seekAfterEnginePlaysGoesStraightThrough() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        _ = recovery.enginePlaying()
        #expect(recovery.userSeek(to: 60, engineIsPlaying: true) == .forward)
        #expect(recovery.deferredTarget == nil)
    }

    @Test func missedPlayingCallbackCannotHoldSeeksBackForever() {
        // The engine says it is playing even though the callback never reached us.
        var recovery = SeekRecovery()
        recovery.streamStarted()
        #expect(recovery.userSeek(to: 60, engineIsPlaying: true) == .forward)
        #expect(recovery.isAwaitingFirstPlay == false)
    }

    @Test func newStreamDropsHeldSeekFromThePreviousOne() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        _ = recovery.userSeek(to: 120, engineIsPlaying: false)
        recovery.streamStarted()
        #expect(recovery.deferredTarget == nil)
        #expect(recovery.enginePlaying() == nil)
    }

    // MARK: - Confirming a seek

    @Test func seekIsConfirmedOncePlaybackPassesTheTarget() {
        var recovery = SeekRecovery()
        recovery.seekForwarded(to: 100, confirmable: true)
        #expect(recovery.hasStalled)
        #expect(recovery.progressObserved(100.1) == false)
        #expect(recovery.progressObserved(100 + SeekRecovery.progressTolerance) == true)
        #expect(recovery.hasStalled == false)
        // Confirmed once: later ticks report nothing.
        #expect(recovery.progressObserved(105) == false)
    }

    @Test func progressBeforeTheTargetDoesNotConfirm() {
        var recovery = SeekRecovery()
        recovery.seekForwarded(to: 100, confirmable: true)
        #expect(recovery.progressObserved(3) == false)
        #expect(recovery.hasStalled)
    }

    @Test func nonFiniteProgressNeverConfirms() {
        var recovery = SeekRecovery()
        recovery.seekForwarded(to: 100, confirmable: true)
        #expect(recovery.progressObserved(.nan) == false)
        #expect(recovery.progressObserved(.infinity) == false)
    }

    @Test func streamThatCannotSeekIsNotWatched() {
        var recovery = SeekRecovery()
        recovery.seekForwarded(to: 100, confirmable: false)
        #expect(recovery.hasPendingSeek == false)
        #expect(recovery.failureObserved() == .notSeekRelated)
    }

    // MARK: - Failure and stall

    @Test func failureWithNoSeekOutstandingIsNotOurs() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        _ = recovery.enginePlaying()
        #expect(recovery.failureObserved() == .notSeekRelated)
    }

    @Test func stalledSeekRestartsTheStreamAtTheTarget() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        _ = recovery.enginePlaying()
        recovery.seekForwarded(to: 150, confirmable: true)
        #expect(recovery.failureObserved() == .restart(at: 150))
        // The restart is a fresh stream, so the target waits for it to play.
        #expect(recovery.isAwaitingFirstPlay)
        #expect(recovery.enginePlaying() == 150)
    }

    @Test func restartsAreBoundedThenItGivesUp() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        _ = recovery.enginePlaying()
        recovery.seekForwarded(to: 150, confirmable: true)
        for _ in 0..<SeekRecovery.maxRestarts {
            #expect(recovery.failureObserved() == .restart(at: 150))
            #expect(recovery.enginePlaying() == 150)
            recovery.seekForwarded(to: 150, confirmable: true)
        }
        #expect(recovery.failureObserved() == .giveUp)
        // Nothing is left outstanding once it has given up.
        #expect(recovery.hasPendingSeek == false)
        #expect(recovery.failureObserved() == .notSeekRelated)
    }

    @Test func failureWhileSeekIsHeldBackRestartsToo() {
        // The stream never got as far as playing: the held target survives into the restart.
        var recovery = SeekRecovery()
        recovery.streamStarted()
        _ = recovery.userSeek(to: 75, engineIsPlaying: false)
        #expect(recovery.failureObserved() == .restart(at: 75))
        #expect(recovery.enginePlaying() == 75)
    }

    @Test func aNewUserSeekRestoresTheRestartBudget() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        _ = recovery.enginePlaying()
        recovery.seekForwarded(to: 10, confirmable: true)
        _ = recovery.failureObserved()
        _ = recovery.enginePlaying()
        #expect(recovery.restartsLeft == SeekRecovery.maxRestarts - 1)
        _ = recovery.userSeek(to: 20, engineIsPlaying: true)
        #expect(recovery.restartsLeft == SeekRecovery.maxRestarts)
    }

    @Test func cancelDropsEverythingOutstanding() {
        var recovery = SeekRecovery()
        recovery.streamStarted()
        _ = recovery.userSeek(to: 75, engineIsPlaying: false)
        recovery.seekForwarded(to: 80, confirmable: true)
        recovery.cancel()
        #expect(recovery.hasPendingSeek == false)
        #expect(recovery.failureObserved() == .notSeekRelated)
    }
}
