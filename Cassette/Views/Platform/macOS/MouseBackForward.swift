// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import AppKit

/// Back / Forward from the mouse's side buttons and from swipe gestures.
///
/// Which event a given mouse driver emits for its Back / Forward action varies: a plain side button
/// is `.otherMouseDown` (buttons 3 and 4), while utilities such as Mac Mouse Fix can instead
/// synthesize a `.swipe`, as the trackpad's two-finger swipe does. Both are handled. ⌘[ and ⌘] reach
/// the same notifications through the Go menu, not through here.
///
/// A local event monitor sees the event before any view, so it works wherever the pointer is. It
/// acts only for the main window: not for sheets or panels (the mini-player is one).
enum MouseBackForward {
    /// App-wide and installed once: one monitor per window would navigate twice per click.
    private static var monitor: Any?

    static func installIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .swipe]) { event in
            // Local monitors run on the main thread, inside event dispatch; the event never
            // leaves it, so handing it into the main-actor closure is safe.
            nonisolated(unsafe) let mainThreadEvent = event
            let consumed = MainActor.assumeIsolated {
                guard let direction = direction(for: mainThreadEvent) else { return false }
                let name: Notification.Name = direction == .back ? .cassetteNavigateBack : .cassetteNavigateForward
                NotificationCenter.default.post(name: name, object: nil)
                return true
            }
            return consumed ? nil : event
        }
    }

    private static func direction(for event: NSEvent) -> NavigationDirection? {
        guard let window = event.window, window.isKeyWindow,
              window.sheetParent == nil, !(window is NSPanel) else { return nil }
        switch event.type {
        case .otherMouseDown: return NavigationDirection(otherMouseButton: event.buttonNumber)
        case .swipe: return NavigationDirection(swipeDeltaX: event.deltaX)
        default: return nil
        }
    }
}
#endif
