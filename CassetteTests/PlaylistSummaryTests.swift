// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Cassette

@Suite("Playlist summary")
struct PlaylistSummaryTests {
    private typealias Track = PlaylistSummary.Track

    // MARK: Seed

    @Test("The seed is the comment part that starts with like")
    func seedFromComment() {
        #expect(PlaylistSummary.seed(in: "agent: generated · like Artist - Title (Edit)") == "Artist - Title (Edit)")
        #expect(PlaylistSummary.seed(in: "Like Artist - Title") == "Artist - Title")
    }

    @Test("A comment without such a part has no seed")
    func noSeed() {
        #expect(PlaylistSummary.seed(in: nil) == nil)
        #expect(PlaylistSummary.seed(in: "") == nil)
        #expect(PlaylistSummary.seed(in: "agent: generated") == nil)
        #expect(PlaylistSummary.seed(in: "Songs I like a lot") == nil)
        #expect(PlaylistSummary.seed(in: "agent · like ") == nil)
    }

    // MARK: Tempo

    @Test("Half and double tempo misreads do not move the average")
    func bpmIgnoresOutliers() {
        let tempos = [126, 127, 128, 128, 129, 130, 130, 131, 64, 260]
        #expect(PlaylistSummary.typicalBPM(tempos) == 129)
    }

    @Test("Without outliers it is the plain mean")
    func bpmPlainMean() {
        #expect(PlaylistSummary.typicalBPM([120, 124, 126, 130]) == 125)
    }

    @Test("Too few tempos to judge outliers are averaged as they are")
    func bpmFewValues() {
        #expect(PlaylistSummary.typicalBPM([100, 140]) == 120)
        #expect(PlaylistSummary.typicalBPM([128]) == 128)
    }

    @Test("No tempo, or only zeros, gives none")
    func bpmMissing() {
        #expect(PlaylistSummary.typicalBPM([]) == nil)
        #expect(PlaylistSummary.typicalBPM([0, 0]) == nil)
    }

    // MARK: Mood

    @Test("Moods are ranked by how many tracks carry them, three at most")
    func moodsRanked() {
        let tags = [
            ["energetic", "dark"], ["Energetic", "dark", "deep"], ["energetic", "deep"],
            ["energetic", "melodic"], ["energetic", "dark", "melodic"],
        ]
        #expect(PlaylistSummary.commonMoods(tags) == ["energetic", "dark", "deep"])
    }

    @Test("Energy and valence buckets are not moods, and a rare mood is not named")
    func moodsFiltered() {
        let tags = [["energy:high", "valence:low", "dark"], ["dark"], ["dark"], ["dark"], ["dark", "happy"], []]
        #expect(PlaylistSummary.commonMoods(tags) == ["dark"])
    }

    @Test("A track counts once for a mood it carries twice")
    func moodsOncePerTrack() {
        #expect(PlaylistSummary.commonMoods([["calm", "Calm"], ["deep"], ["deep"]]) == ["deep", "calm"])
    }

    // MARK: Whole

    @Test("The summary adds up the length and builds the header rows")
    func rows() {
        let summary = PlaylistSummary(
            comment: "agent: generated · like Artist - Title",
            tracks: [
                Track(duration: 3000, bpm: 128, moods: ["dark"]),
                Track(duration: 1500, bpm: 130, moods: ["dark"]),
            ]
        )
        #expect(summary.duration == 4500)
        let facts = summary.facts(locale: Locale(identifier: "en_GB"))
        #expect(facts.map(\.label) == ["Seed", "Length", "Mood", "Average BPM"])
        #expect(facts[0].value == "Artist - Title")
        #expect(facts[1].value.contains("1") && facts[1].value.contains("15"))
        #expect(facts[2].value == "dark")
        #expect(facts[3].value == "129")
    }

    @Test("A playlist with no tags and no seed only says its length")
    func bareRows() {
        let summary = PlaylistSummary(comment: nil, tracks: [Track(duration: 200)])
        #expect(summary.facts(locale: Locale(identifier: "en_GB")).map(\.label) == ["Length"])
        #expect(PlaylistSummary(comment: nil, tracks: []).facts().isEmpty)
    }
}
