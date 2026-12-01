// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import Testing
@testable import Cassette

@Suite("Sidebar — hidden sections")
struct SidebarSectionVisibilityTests {
    @Test("hidden sections survive a round trip through the stored string")
    func roundTrip() {
        let hidden: Set<SidebarSection> = [.radio, .wrapped, .freshReleases]
        #expect(SidebarSection.decodeHidden(SidebarSection.encodeHidden(hidden)) == hidden)
    }

    @Test("nothing stored means nothing hidden")
    func emptyIsNothingHidden() {
        #expect(SidebarSection.decodeHidden("").isEmpty)
    }

    @Test("Home can never be hidden, even if the stored value says so")
    func homeAlwaysShown() {
        #expect(!SidebarSection.decodeHidden("home,radio").contains(.home))
        #expect(!SidebarSection.hideable.contains(.home))
    }

    @Test("unknown values from an older or newer build are ignored")
    func unknownValuesIgnored() {
        #expect(SidebarSection.decodeHidden("radio,podcasts") == [.radio])
    }
}
#endif
