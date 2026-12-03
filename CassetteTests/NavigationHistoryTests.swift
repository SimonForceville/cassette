// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import Testing
import Foundation
@testable import Cassette

@Suite("NavigationHistory")
struct NavigationHistoryTests {

    private let artist = HomeDestination.artistById(id: "ar1", name: "Artist", coverArtId: nil)
    private let album = HomeDestination.albumById(id: "al1", name: "Album", subtitle: "", coverArtId: nil, hasZoomSource: false)

    /// Pushes `destination` as the app would: the path grows, then the screen appears.
    private func push(_ history: inout NavigationHistory, _ destination: HomeDestination, toDepth depth: Int) {
        history.pathCountChanged(from: depth - 1, to: depth)
        history.screenAppeared(depth: depth, destination: destination)
    }

    @Test("a one-level pop of a recorded screen becomes the forward target")
    func backThenForward() {
        var history = NavigationHistory()
        push(&history, artist, toDepth: 1)
        history.pathCountChanged(from: 1, to: 0)
        #expect(history.canGoForward)
        #expect(history.takeForward() == artist)
        #expect(!history.canGoForward)
    }

    @Test("back twice keeps both screens, most recent popped first")
    func backTwice() {
        var history = NavigationHistory()
        push(&history, artist, toDepth: 1)
        push(&history, album, toDepth: 2)
        history.pathCountChanged(from: 2, to: 1)
        history.pathCountChanged(from: 1, to: 0)
        #expect(history.takeForward() == artist)
        history.pathCountChanged(from: 0, to: 1)
        history.screenAppeared(depth: 1, destination: artist)
        #expect(history.takeForward() == album)
    }

    @Test("forward's own push keeps the rest of the forward stack")
    func forwardPushKeepsStack() {
        var history = NavigationHistory()
        push(&history, artist, toDepth: 1)
        push(&history, album, toDepth: 2)
        history.pathCountChanged(from: 2, to: 1)
        history.pathCountChanged(from: 1, to: 0)
        _ = history.takeForward()
        history.pathCountChanged(from: 0, to: 1)
        #expect(history.forward == [album])
    }

    @Test("a push that is not forward's clears the forward stack")
    func freshPushClearsForward() {
        var history = NavigationHistory()
        push(&history, artist, toDepth: 1)
        history.pathCountChanged(from: 1, to: 0)
        push(&history, album, toDepth: 1)
        #expect(!history.canGoForward)
    }

    @Test("a pop of a screen that was never recorded clears forward instead of guessing")
    func unrecordedPopClearsForward() {
        var history = NavigationHistory()
        push(&history, artist, toDepth: 1)
        history.pathCountChanged(from: 1, to: 0)
        // A search-result screen (not a HomeDestination) is pushed, then popped: nothing recorded.
        history.pathCountChanged(from: 0, to: 1)
        history.pathCountChanged(from: 1, to: 0)
        #expect(!history.canGoForward)
    }

    @Test("a multi-level pop cannot be replayed and clears forward")
    func multiLevelPopClearsForward() {
        var history = NavigationHistory()
        push(&history, artist, toDepth: 1)
        push(&history, album, toDepth: 2)
        history.pathCountChanged(from: 2, to: 0)
        #expect(!history.canGoForward)
    }

    @Test("a sidebar selection change clears forward")
    func selectionChangeClearsForward() {
        var history = NavigationHistory()
        push(&history, artist, toDepth: 1)
        history.pathCountChanged(from: 1, to: 0)
        history.selectionChanged()
        #expect(history.takeForward() == nil)
    }

    @Test("forward with nothing to go to does nothing")
    func forwardWhenEmpty() {
        var history = NavigationHistory()
        #expect(history.takeForward() == nil)
    }

    @Test("an unchanged count is not an event")
    func unchangedCount() {
        var history = NavigationHistory()
        push(&history, artist, toDepth: 1)
        history.pathCountChanged(from: 1, to: 0)
        history.pathCountChanged(from: 0, to: 0)
        #expect(history.canGoForward)
    }
}

@Suite("NavigationDirection")
struct NavigationDirectionTests {

    @Test("mouse buttons 3 and 4 are back and forward; others are ignored")
    func mouseButtons() {
        #expect(NavigationDirection(otherMouseButton: 3) == .back)
        #expect(NavigationDirection(otherMouseButton: 4) == .forward)
        #expect(NavigationDirection(otherMouseButton: 2) == nil)
        #expect(NavigationDirection(otherMouseButton: 5) == nil)
    }

    @Test("a positive swipe deltaX is back, a negative one forward, zero nothing")
    func swipes() {
        #expect(NavigationDirection(swipeDeltaX: 1) == .back)
        #expect(NavigationDirection(swipeDeltaX: -1) == .forward)
        #expect(NavigationDirection(swipeDeltaX: 0) == nil)
    }
}
#endif
