// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import Testing
@testable import Cassette

@Suite("Playlists screen — Finder-style click selection")
struct PlaylistSelectionRulesTests {
    private let ordered = ["a", "b", "c", "d", "e"]

    @Test("a plain click selects only that playlist")
    func plainClick() {
        let r = PlaylistSelectionRules.click("c", modifier: .none, selection: ["a", "b"], anchor: "a", ordered: ordered)
        #expect(r.selection == ["c"])
        #expect(r.anchor == "c")
    }

    @Test("⌘-click adds, and ⌘-click on a selected playlist removes it")
    func commandToggles() {
        let added = PlaylistSelectionRules.click("d", modifier: .command, selection: ["a"], anchor: "a", ordered: ordered)
        #expect(added.selection == ["a", "d"])
        let removed = PlaylistSelectionRules.click("a", modifier: .command, selection: added.selection, anchor: "d", ordered: ordered)
        #expect(removed.selection == ["d"])
    }

    @Test("⇧-click selects the range from the anchor, in either direction, and keeps the anchor")
    func shiftRange() {
        let down = PlaylistSelectionRules.click("d", modifier: .shift, selection: ["b"], anchor: "b", ordered: ordered)
        #expect(down.selection == ["b", "c", "d"])
        #expect(down.anchor == "b")
        let up = PlaylistSelectionRules.click("a", modifier: .shift, selection: down.selection, anchor: "b", ordered: ordered)
        #expect(up.selection == ["a", "b"], "the range is re-drawn from the anchor, not added to")
    }

    @Test("⇧-click with no anchor behaves like a plain click")
    func shiftWithoutAnchor() {
        let r = PlaylistSelectionRules.click("c", modifier: .shift, selection: [], anchor: nil, ordered: ordered)
        #expect(r.selection == ["c"])
    }
}
#endif
