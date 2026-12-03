// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import AppKit
import OSLog
import QuartzCore

/// Measures what the user feels, for speed work: how long a page takes to show its content after
/// a click, and how many frames scrolling drops. Off unless the app is launched with
/// `CASSETTE_PERF_PROBE=1`; then it logs to subsystem `app.cassette.perf`:
///
///     log show --predicate 'subsystem == "app.cassette.perf"'
///
/// - Page opening: `navigationStarted(_:)` on a push or sidebar change, ended by the first
///   song row or cover card that appears (`contentAppeared()`).
/// - Scrolling: the first scroll-wheel event starts a fixed-length session (3 s, or
///   `CASSETTE_PERF_SCROLL_SECONDS`) in which a display link counts frames, hitches (a frame
///   interval over 1.5× the refresh period) and the worst gap. Fixed rather than "until the
///   events stop": an NSScrollView with responsive scrolling takes the rest of a gesture's
///   events off the main event loop, so a local monitor only ever sees the first few.
@MainActor
enum PerfProbe {
    static let isEnabled = ProcessInfo.processInfo.environment["CASSETTE_PERF_PROBE"] == "1"
    private static let log = Logger(subsystem: "app.cassette.perf", category: "perf")

    private static var pending: (label: String, start: ContinuousClock.Instant)?

    static func navigationStarted(_ label: String) {
        guard isEnabled else { return }
        pending = (label, .now)
    }

    static func contentAppeared() {
        guard isEnabled, let p = pending else { return }
        pending = nil
        let ms = (ContinuousClock.now - p.start) / .milliseconds(1)
        log.notice("open \(p.label, privacy: .public): content after \(Int(ms), privacy: .public) ms")
    }

    // MARK: Scrolling

    private static var monitor: Any?
    private static var frames = FrameMonitor()

    static func installIfNeeded() {
        guard isEnabled, monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            nonisolated(unsafe) let e = event
            MainActor.assumeIsolated { frames.scrollEvent(in: e.window) }
            return event
        }
    }

    fileprivate static func report(frames: Int, hitches: Int, worstMs: Double, seconds: Double) {
        log.notice("scroll: \(frames, privacy: .public) frames in \(String(format: "%.2f", seconds), privacy: .public) s, \(hitches, privacy: .public) hitches, worst gap \(String(format: "%.1f", worstMs), privacy: .public) ms")
    }
}

@MainActor
private final class FrameMonitor: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var startTime: CFTimeInterval = 0
    private var frameCount = 0
    private var hitches = 0
    private var worst: CFTimeInterval = 0
    private let sessionLength = Double(ProcessInfo.processInfo.environment["CASSETTE_PERF_SCROLL_SECONDS"] ?? "") ?? 3

    func scrollEvent(in window: NSWindow?) {
        guard link == nil, let view = window?.contentView else { return }
        let l = view.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        last = 0
        startTime = CACurrentMediaTime()
        frameCount = 0
        hitches = 0
        worst = 0
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        let period = max(l.targetTimestamp - l.timestamp, 1.0 / 120)
        if last > 0 {
            let gap = now - last
            worst = max(worst, gap)
            if gap > period * 1.5 { hitches += 1 }
        }
        last = now
        frameCount += 1
        if CACurrentMediaTime() - startTime > sessionLength {
            l.invalidate()
            link = nil
            PerfProbe.report(frames: frameCount, hitches: hitches, worstMs: worst * 1000,
                             seconds: CACurrentMediaTime() - startTime)
        }
    }
}
#endif
