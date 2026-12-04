// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

@Suite("Playlist subtitle")
struct PlaylistSubtitleTests {
    private let locale = Locale(identifier: "en_GB")
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Brussels")!
        calendar.locale = locale
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func created(_ date: Date?, now: Date) -> String? {
        PlaylistSubtitle.createdText(for: date, now: now, calendar: calendar, locale: locale)
    }

    @Test("A playlist made today says the time, which tells two of the same day apart")
    func todayShowsTime() {
        let now = date(2026, 12, 4, 18, 0)
        #expect(created(date(2026, 12, 4, 14, 32), now: now) == "Created today, 14:32")
        #expect(created(date(2026, 12, 4, 9, 5), now: now) == "Created today, 09:05")
    }

    @Test("Yesterday is named, even across midnight by a few minutes")
    func yesterdayShowsTime() {
        #expect(created(date(2026, 12, 3, 23, 50), now: date(2026, 12, 4, 0, 10)) == "Created yesterday, 23:50")
    }

    @Test("An older playlist of this year shows the day and month only")
    func sameYearOmitsYear() {
        #expect(created(date(2026, 11, 20), now: date(2026, 12, 4)) == "Created 20 Nov")
    }

    @Test("Another year shows the year")
    func otherYearShowsYear() {
        #expect(created(date(2024, 3, 9), now: date(2026, 12, 4)) == "Created 9 Mar 2024")
    }

    @Test("No creation date leaves the track count alone")
    func noDate() {
        let now = date(2026, 12, 4)
        #expect(created(nil, now: now) == nil)
        let bare = Playlist(id: "p1", name: "Mix", songCount: 25, duration: 0)
        #expect(PlaylistSubtitle.text(for: bare, now: now, calendar: calendar, locale: locale) == "25 tracks")
    }

    @Test("The subtitle joins the track count and the date")
    func joined() {
        let playlist = Playlist(id: "p1", name: "Mix", songCount: 25, duration: 0, created: date(2026, 11, 20))
        #expect(PlaylistSubtitle.text(for: playlist, now: date(2026, 12, 4), calendar: calendar, locale: locale)
                == "25 tracks · Created 20 Nov")
    }
}
