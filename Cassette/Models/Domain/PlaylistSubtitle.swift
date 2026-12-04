// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// The line under a playlist's name in lists: its track count and when it was created.
///
/// The date is what tells apart playlists whose names are nearly the same, so a recent one says the time
/// too ("Created today, 14:32") and an older one only the day ("Created 4 Dec").
nonisolated enum PlaylistSubtitle {
    static func text(
        for playlist: Playlist,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let tracks = String(localized: "\(playlist.songCount) tracks", locale: locale)
        guard let created = createdText(for: playlist.created, now: now, calendar: calendar, locale: locale) else {
            return tracks
        }
        return "\(tracks) · \(created)"
    }

    /// Nil when the server gave no creation date.
    static func createdText(
        for created: Date?,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String? {
        guard let created else { return nil }
        let base = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let time = created.formatted(base.hour().minute())
        if calendar.isDate(created, inSameDayAs: now) {
            return String(localized: "Created today, \(time)", locale: locale)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(created, inSameDayAs: yesterday) {
            return String(localized: "Created yesterday, \(time)", locale: locale)
        }
        var day = base.day().month(.abbreviated)
        if !calendar.isDate(created, equalTo: now, toGranularity: .year) { day = day.year() }
        return String(localized: "Created \(created.formatted(day))", locale: locale)
    }
}
