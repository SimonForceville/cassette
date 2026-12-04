// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import Testing
@testable import Cassette

@Suite("Player bar time labels")
@MainActor
struct PlayerBarTimeLabelTests {
    @Test("Minutes and seconds for a song under an hour")
    func underAnHour() {
        #expect(BottomPlayerBar.playerTime(0, longest: 245) == "0:00")
        #expect(BottomPlayerBar.playerTime(65.9, longest: 245) == "1:05")
        #expect(BottomPlayerBar.playerTime(245, longest: 245) == "4:05")
    }

    @Test("Hours when the song runs an hour or more, for both labels")
    func overAnHour() {
        #expect(BottomPlayerBar.playerTime(65, longest: 3723) == "0:01:05")
        #expect(BottomPlayerBar.playerTime(3723, longest: 3723) == "1:02:03")
    }

    @Test("Negative or non-finite positions read as zero")
    func badInput() {
        #expect(BottomPlayerBar.playerTime(-3, longest: 200) == "0:00")
        #expect(BottomPlayerBar.playerTime(.nan, longest: 200) == "0:00")
    }
}
#endif
