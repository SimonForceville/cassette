// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

@Suite("Songs table columns and sorting")
struct SongTableTests {

    @Test func sortRoundTripsThroughItsStoredForm() {
        let sort = SongTableSort(key: .lastPlayed, ascending: false)
        #expect(SongTableSort(rawValue: sort.rawValue) == sort)
        #expect(SongTableSort(rawValue: "nonsense") == nil)
        #expect(SongTableSort(rawValue: "title:asc") == .title)
    }

    @Test func clickingAHeaderPicksItsNaturalDirectionThenFlips() {
        let byRating = SongTableSort.title.toggled(to: .rating)
        #expect(byRating == SongTableSort(key: .rating, ascending: false))
        #expect(byRating.toggled(to: .rating) == SongTableSort(key: .rating, ascending: true))
        #expect(byRating.toggled(to: .album) == SongTableSort(key: .album, ascending: true))
    }

    @Test func theFourMenuOrderingsMapBothWays() {
        for sort in SongSort.allCases {
            #expect(SongTableSort(sort).menuSort == sort)
        }
        #expect(SongTableSort(key: .plays, ascending: false).menuSort == nil)
    }

    @Test func visibleColumnsDecodeInTableOrderAndSkipUnknownNames() {
        #expect(SongColumn.decode("added,gone,album,rating") == [.album, .rating, .added])
        #expect(SongColumn.decode(SongColumn.encode(SongColumn.defaultVisible)) == SongColumn.defaultVisible)
    }

    @Test func moodTagsSplitIntoMoodEnergyAndValence() {
        let song = Song(id: "1", title: "A", moods: ["relaxing", "energy:high", "Valence:low", "sad"])
        let v = SongColumnValues(song: song)
        #expect(v.mood == "relaxing, sad")
        #expect(v.energy == .high)
        #expect(v.valence == .low)
    }

    @Test func formatShowsDepthAndRateForLosslessAndKbpsOtherwise() {
        let flac = SongColumnValues(song: Song(id: "1", title: "A", suffix: "flac", bitRate: 900, bitDepth: 24, samplingRate: 96_000))
        let mp3 = SongColumnValues(song: Song(id: "2", title: "B", suffix: "mp3", bitRate: 320))
        let cd = SongColumnValues(song: Song(id: "3", title: "C", suffix: "flac", bitDepth: 16, samplingRate: 44_100))
        #expect(flac.format == "FLAC 24/96")
        #expect(mp3.format == "MP3 320")
        #expect(cd.format == "FLAC 16/44.1")
        #expect(flac.quality > cd.quality && cd.quality > mp3.quality)
    }

    @Test func unratedSongsSortLastInBothDirections() {
        let songs = [
            Song(id: "none", title: "N"),
            Song(id: "low", title: "L", userRating: 2),
            Song(id: "high", title: "H", userRating: 5),
        ]
        let desc = SongsDisplay.make(from: songs, sort: SongTableSort(key: .rating, ascending: false))
        #expect(desc.songs.map(\.id) == ["high", "low", "none"])
        let asc = SongsDisplay.make(from: songs, sort: SongTableSort(key: .rating, ascending: true))
        #expect(asc.songs.map(\.id) == ["low", "high", "none"])
        #expect(asc.columns.map(\.rating) == [2, 5, 0])
    }

    @Test func ratingsSetInTheAppOverrideTheFetchedCopy() {
        let songs = [Song(id: "a", title: "A"), Song(id: "b", title: "B", userRating: 1)]
        let display = SongsDisplay.make(from: songs, sort: SongTableSort(key: .rating, ascending: false), ratings: ["a": 4])
        #expect(display.songs.map(\.id) == ["a", "b"])
        #expect(display.columns.map(\.rating) == [4, 1])
    }

    @Test func titleDescendingIsTheReverseOfAscending() {
        let songs = ["b", "c", "a"].map { Song(id: $0, title: $0) }
        let desc = SongsDisplay.make(from: songs, sort: SongTableSort(key: .title, ascending: false))
        #expect(desc.songs.map(\.id) == ["c", "b", "a"])
    }

    @MainActor
    @Test func recordedRatingPatchesBuiltDisplaysAndSurvivesARelaunch() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SongTableTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SongsCacheKey(serverId: UUID(), musicFolderId: nil, fingerprint: "f")
        let cache = SongsLibraryCache(directory: dir)
        let entry = cache.store(songs: [Song(id: "a", title: "A"), Song(id: "b", title: "B")], didTruncate: false, for: key)
        cache.storeDisplay(SongsDisplay.make(from: entry.songs, sort: .title), for: key, sort: .title, generation: entry.generation)

        cache.recordRating(3, songId: "b", for: key)
        let patched = try #require(cache.display(for: key, sort: .title, generation: entry.generation))
        #expect(patched.columns.map(\.rating) == [0, 3])
        await cache.flushWrites()

        let relaunched = SongsLibraryCache(directory: dir)
        _ = await relaunched.restore(for: key)
        #expect(relaunched.ratings(for: key) == ["b": 3])

        // Once the server's copy agrees, the override is dropped.
        _ = relaunched.store(songs: [Song(id: "a", title: "A"), Song(id: "b", title: "B", userRating: 3)], didTruncate: false, for: key)
        #expect(relaunched.ratings(for: key).isEmpty)
    }
}

@Suite("Songs table album ordering")
struct SongTableAlbumOrderTests {
    @Test func unknownAlbumSortsLastAndTracksKeepAlbumOrder() {
        let songs = [
            Song(id: "u", title: "A", album: "[Unknown Album]"),
            Song(id: "b2", title: "A", album: "Blue", track: 2),
            Song(id: "b1", title: "Z", album: "Blue", track: 1),
            Song(id: "a", title: "M", album: "Amber"),
        ]
        let display = SongsDisplay.make(from: songs, sort: SongTableSort(key: .album, ascending: true))
        #expect(display.songs.map(\.id) == ["a", "b1", "b2", "u"])
    }
}
