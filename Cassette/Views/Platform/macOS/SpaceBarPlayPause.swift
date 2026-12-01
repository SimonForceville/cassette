// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import AppKit

/// Makes the space bar toggle playback wherever the user is, not only when nothing has focus.
///
/// The Playback menu already lists Space as Play / Pause, but a menu shortcut with no modifier
/// only fires when no view claims the key first. Most of the window does: a focused List
/// (`NSTableView`) eats a space for type-select, and with keyboard navigation on, a focused
/// button presses itself. So after clicking a song row, Space silently did nothing.
///
/// A local event monitor sees the key before any view. It leaves the key alone while text is
/// being edited (search field, playlist name, …), in sheets and panels, and when a modifier is
/// held, so typing a space still types one.
enum SpaceBarPlayPause {
    /// App-wide and installed once: one monitor per window would toggle twice per key press,
    /// which is no toggle at all.
    private static var monitor: Any?

    static func installIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Local monitors run on the main thread, inside event dispatch; the event never
            // leaves it, so handing it into the main-actor closure is safe.
            nonisolated(unsafe) let mainThreadEvent = event
            let consumed = MainActor.assumeIsolated {
                guard shouldTogglePlayback(for: mainThreadEvent) else { return false }
                NotificationCenter.default.post(name: .cassetteTogglePlayPause, object: nil)
                return true
            }
            return consumed ? nil : event
        }
    }

    /// kVK_Space.
    private static let spaceKeyCode: UInt16 = 49

    private static func shouldTogglePlayback(for event: NSEvent) -> Bool {
        guard event.keyCode == spaceKeyCode, !event.isARepeat else { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        guard modifiers.isEmpty else { return false }
        guard let window = event.window, window.isKeyWindow,
              window.sheetParent == nil, !(window is NSPanel) else { return false }
        // The field editor behind every text field is an NSTextView, an NSText subclass.
        if window.firstResponder is NSText { return false }
        return true
    }
}
#endif
