// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import Foundation

/// Which way a back / forward request moves through the detail column's navigation stack.
nonisolated enum NavigationDirection: Equatable {
    case back
    case forward

    /// A mouse button reported by `.otherMouseDown`. AppKit numbers buttons from 0: left, right and
    /// middle are 0, 1, 2, so the conventional back / forward side buttons are 3 and 4.
    init?(otherMouseButton buttonNumber: Int) {
        switch buttonNumber {
        case 3: self = .back
        case 4: self = .forward
        default: return nil
        }
    }

    /// A `.swipe` event's `deltaX`. AppKit's header documents "-1 for swipe right and 1 for swipe left".
    /// WebKit and Chromium both treat a positive value as Back (the swipe that drags the previous page
    /// in from the left edge) and a negative one as Forward, so this does the same.
    init?(swipeDeltaX deltaX: CGFloat) {
        if deltaX > 0 {
            self = .back
        } else if deltaX < 0 {
            self = .forward
        } else {
            return nil
        }
    }
}

/// Bookkeeping that gives the detail column a browser-style Forward.
///
/// The column's stack is a type-erased `NavigationPath`, which cannot hand back the value that a
/// pop removed. So each `HomeDestination` screen reports itself when it appears
/// (`screenAppeared`), keyed by its depth in the stack, and the path's count changes are fed to
/// `pathCountChanged`. A pop of exactly one level whose screen is known moves that screen onto the
/// forward stack; any other change that a browser would treat as a fresh navigation clears it.
///
/// What it cannot do, so Forward is simply unavailable there: a screen that is not a
/// `HomeDestination` (search results push `ArtistID3` / `AlbumID3` values) cannot be recorded, and
/// a pop of several levels at once cannot be replayed. Both clear the forward stack rather than
/// risk re-opening the wrong screen.
///
/// Pure value type with no SwiftUI: the view feeds it events and acts on what it returns.
nonisolated struct NavigationHistory: Equatable {
    /// The HomeDestination screen currently at each stack depth (1 = first pushed screen).
    private(set) var screens: [Int: HomeDestination] = [:]
    /// Screens a Back left, most recent last.
    private(set) var forward: [HomeDestination] = []
    /// Set by `takeForward`: the next single-level push is our own and must not clear `forward`.
    private var expectingForwardPush = false

    var canGoForward: Bool { !forward.isEmpty }

    /// A `HomeDestination` screen appeared with the path holding `depth` entries.
    mutating func screenAppeared(depth: Int, destination: HomeDestination) {
        guard depth > 0 else { return }
        screens[depth] = destination
    }

    /// The path's entry count changed.
    mutating func pathCountChanged(from oldCount: Int, to newCount: Int) {
        guard oldCount != newCount else { return }
        if newCount > oldCount {
            // A push. Only the one Forward made keeps the forward stack; anything else is a new
            // navigation, which is what discards the forward history in a browser.
            if !(expectingForwardPush && newCount == oldCount + 1) {
                forward.removeAll()
            }
        } else {
            if oldCount - newCount == 1, let left = screens[oldCount] {
                forward.append(left)
            } else {
                forward.removeAll()
            }
            screens = screens.filter { $0.key <= newCount }
        }
        expectingForwardPush = false
    }

    /// Pops the screen Forward should re-open and arms the matching push. The caller must append the
    /// returned destination to the path.
    mutating func takeForward() -> HomeDestination? {
        guard let destination = forward.popLast() else { return nil }
        expectingForwardPush = true
        return destination
    }

    /// A sidebar selection change starts a new navigation.
    mutating func selectionChanged() {
        forward.removeAll()
        expectingForwardPush = false
    }
}
#endif
