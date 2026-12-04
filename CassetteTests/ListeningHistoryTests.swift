// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import Testing
import Foundation
@testable import Cassette

@Suite("Listening history grouping")
struct ListeningHistoryTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Brussels")!
        return c
    }()

    private func event(_ id: String, _ date: Date) -> PlaybackEventDTO {
        PlaybackEventDTO(
            trackId: id, trackTitle: "T\(id)", albumId: "al", albumTitle: "Album", artistId: "ar",
            artistName: "Artist", genre: nil, timestamp: date, durationListened: 60,
            trackDuration: 200, wasCompleted: true, serverId: "s"
        )
    }

    @Test func groupsNewestFirstEventsByDayWithFriendlyTitles() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 15))!
        let events = [
            event("a", now.addingTimeInterval(-60)),
            event("b", now.addingTimeInterval(-3_600)),
            event("c", now.addingTimeInterval(-86_400)),
            event("d", now.addingTimeInterval(-3 * 86_400)),
        ]
        let days = HistoryDay.group(events, calendar: calendar, now: now)
        #expect(days.map { $0.plays.count } == [2, 1, 1])
        #expect(days[0].title == String(localized: "Today"))
        #expect(days[1].title == String(localized: "Yesterday"))
        #expect(days[2].plays[0].song.id == "d")
    }

    @Test func aPlayBecomesAPlayableSong() {
        let song = DisplayableSong(event: event("x", Date()))
        #expect(song.id == "x")
        #expect(song.albumId == "al")
        #expect(song.artist == "Artist")
        #expect(song.duration == 200)
    }
}
#endif
