// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

// MARK: - Fixtures

private func song(
    _ id: String, _ title: String, artist: String, album: String? = nil, plays: Int? = nil
) -> Song {
    let artistId = "ar-" + artist.lowercased().filter(\.isLetter)
    let albumName = album ?? title
    return Song(
        id: id, title: title, album: albumName, artist: artist, playCount: plays,
        albumId: "al-" + albumName.lowercased().filter(\.isLetter), artistId: artistId
    )
}

/// A small library with the near-misses a fuzzy search has to tell apart.
private let library: [Song] = [
    song("1", "Startrack", artist: "Nikki Nair"),
    song("2", "Plasma", artist: "Nikki Nair", album: "Plasma EP"),
    song("3", "Star Guitar", artist: "The Chemical Brothers", album: "Come With Us"),
    song("4", "Track 10", artist: "Charli XCX", album: "Pop 2"),
    song("5", "Nikes", artist: "Frank Ocean", album: "Blonde"),
    song("6", "Back in Black", artist: "AC/DC"),
    song("7", "The Sound of Silence", artist: "Simon & Garfunkel", album: "Sounds of Silence"),
    song("8", "Déjà Vu", artist: "Beyoncé", album: "B'Day"),
    song("9", "Don't Stop Me Now", artist: "Queen", album: "Jazz"),
    song("10", "Love", artist: "Kendrick Lamar", album: "DAMN."),
    song("11", "Live Forever", artist: "Oasis", album: "Definitely Maybe"),
    song("12", "Strobe", artist: "deadmau5", album: "For Lack of a Better Name"),
    song("13", "Peso", artist: "A$AP Rocky", album: "Live. Love. A$AP"),
    song("14", "Heart of Glass", artist: "Blondie", album: "Parallel Lines"),
]

private let index = LibrarySearchIndex(songs: library)

private func songIds(_ query: String) -> [String] { index.search(query).songs.map(\.id) }
private func artistNames(_ query: String) -> [String] { index.search(query).artists.map(\.name) }

// MARK: - Matching

@Suite("Fuzzy search — matching")
struct FuzzySearchMatchingTests {

    @Test("a missing letter still finds the artist and their songs")
    func missingLetter() {
        #expect(artistNames("Niki") == ["Nikki Nair"])
        #expect(Set(songIds("Niki")).isSuperset(of: ["1", "2"]))
    }

    @Test("a title typed as two words finds the one-word title first")
    func splitWord() {
        #expect(songIds("star track").first == "1")
    }

    @Test("a word from inside the title narrows the artist's songs to that one")
    func wordInsideTitle() {
        #expect(songIds("Nikki nair track") == ["1"])
    }

    @Test("a title typed as one word finds the two-word title")
    func joinedWords() {
        #expect(songIds("starguitar") == ["3"])
        #expect(artistNames("acdc") == ["AC/DC"])
    }

    @Test("swapped and wrong letters are forgiven in longer words")
    func typos() {
        #expect(songIds("nikki nari startrack") == ["1"])
        #expect(songIds("chemcial brothers") == ["3"])
        #expect(artistNames("kendrik lamar") == ["Kendrick Lamar"])
        #expect(artistNames("deadmaus") == ["deadmau5"])
    }

    @Test("accents, apostrophes and symbols do not have to be typed")
    func folding() {
        #expect(songIds("deja vu") == ["8"])
        #expect(songIds("dont stop") == ["9"])
        #expect(artistNames("beyonce") == ["Beyoncé"])
        #expect(artistNames("asap rocky") == ["A$AP Rocky"])
    }

    @Test("filler words may be typed where the name has none")
    func fillers() {
        #expect(artistNames("simon and garfunkel") == ["Simon & Garfunkel"])
        #expect(artistNames("chemical brothers") == ["The Chemical Brothers"])
    }

    @Test("every word has to match: an extra word that fits nothing empties the result")
    func allWordsRequired() {
        #expect(songIds("nikki nair zebra").isEmpty)
        #expect(songIds("xyzzy").isEmpty)
    }

    @Test("short words are matched as typed, never guessed")
    func shortWordsAreExact() {
        // "lov" is the start of "Love"; one edit away from "Live", which must not come back.
        #expect(songIds("lov") == ["10", "13"])
        #expect(artistNames("oas") == ["Oasis"])
        #expect(artistNames("oaz").isEmpty)
    }

    @Test("a four-letter word is not turned into another word")
    func fourLetterWordsKeepTheirLetters() {
        // One letter changed: "Live Forever" and "Star Guitar" are different words, not typos.
        #expect(songIds("love") == ["10", "13"])
        #expect(songIds("stay").isEmpty)
        // Nor is it taken for the misspelt start of a longer one ("Nikes").
        #expect(songIds("nike") == ["5"])
        #expect(!songIds("niki").contains("5"))
    }
}

// MARK: - Ranking

@Suite("Fuzzy search — ranking")
struct FuzzySearchRankingTests {

    @Test("an exact word outranks a misspelling of another word")
    func exactBeforeTypo() {
        // "Blonde" is an album; "Blondie" is one edit away and comes after.
        #expect(songIds("blonde") == ["5", "14"])
    }

    @Test("a word at the start of a name outranks the same letters inside another")
    func prefixBeforeSubstring() {
        let ids = songIds("track")
        #expect(ids == ["4", "1"])
    }

    @Test("a title match outranks an artist-only match of the same word")
    func titleBeforeArtist() {
        let songs = [
            song("a", "Other", artist: "Blondie"),
            song("b", "Blondie", artist: "Current Joys"),
        ]
        #expect(LibrarySearchIndex(songs: songs).search("blondie").songs.map(\.id) == ["b", "a"])
    }

    @Test("among equal matches the most played come first")
    func playCountBreaksTies() {
        let songs = [
            song("a", "Alpha", artist: "Nikki Nair", plays: 1),
            song("b", "Beta", artist: "Nikki Nair", plays: 9),
            song("c", "Gamma", artist: "Nikki Nair"),
        ]
        #expect(LibrarySearchIndex(songs: songs).search("nikki nair").songs.map(\.id) == ["b", "a", "c"])
    }

    @Test("results are capped per section")
    func limits() {
        let many = (0..<200).map { song("s\($0)", "Echo \($0)", artist: "Artist \($0)", album: "Album \($0)") }
        let results = LibrarySearchIndex(songs: many).search("echo")
        #expect(results.songs.count == LibrarySearchIndex.songLimit)
    }
}

// MARK: - Derived albums and artists

@Suite("Fuzzy search — albums and artists")
struct FuzzySearchDerivedTests {

    @Test("albums are found by name and by artist, with their songs counted")
    func albums() {
        let results = index.search("plasma")
        #expect(results.albums.map(\.name) == ["Plasma EP"])
        #expect(results.albums.first?.artist == "Nikki Nair")
        #expect(index.search("niki").albums.count == 2)
    }

    @Test("artists carry the number of albums seen, so the results list shows them")
    func artistAlbumCount() {
        let artist = index.search("nikki").artists.first
        #expect(artist?.albumCount == 2)
        #expect(index.search("nikki").visibleArtists.count == 1)
    }

    @Test("album artists are used where the server names them")
    func albumArtists() {
        let compilation = Song(
            id: "x", title: "Guest Spot", album: "Mixtape", artist: "Guest feat. Host",
            albumId: "al-mix", artistId: "ar-guest",
            albumArtists: [ArtistID3(id: "ar-host", name: "Host")], displayAlbumArtist: "Host"
        )
        let results = LibrarySearchIndex(songs: [compilation])
        #expect(results.artists.map(\.id) == ["ar-host"])
        #expect(results.albums.first?.artistId == "ar-host")
    }
}

// MARK: - Merging with the server's answer

@Suite("Fuzzy search — merging server results")
struct FuzzySearchMergeTests {

    @Test("without an index the server's answer is returned as it came")
    func noIndex() {
        let server = LibrarySearchResults(songs: [library[4], library[0]])
        let merged = LibrarySearchIndex.merged(query: "anything", index: nil, server: server)
        #expect(merged.songs.map(\.id) == ["5", "1"])
    }

    @Test("an item both sides hold is listed once, as the server's copy")
    func serverCopyWins() {
        let fresher = ArtistID3(id: "ar-nikkinair", name: "Nikki Nair", albumCount: 7, coverArt: "cover")
        let merged = LibrarySearchIndex.merged(
            query: "nikki", index: index, server: LibrarySearchResults(artists: [fresher])
        )
        #expect(merged.artists.count == 1)
        #expect(merged.artists.first?.albumCount == 7)
        #expect(merged.artists.first?.coverArt == "cover")
    }

    @Test("a song only the server knows is ranked by the same rules")
    func serverOnlySongIsScored() {
        let added = song("new", "Startrack (VIP)", artist: "Nikki Nair")
        let merged = LibrarySearchIndex.merged(
            query: "startrack", index: index, server: LibrarySearchResults(songs: [added])
        )
        #expect(merged.songs.map(\.id) == ["1", "new"])
    }

    @Test("a server result matched on something not indexed is kept, above misspellings")
    func unscoredServerResultIsKept() {
        // The server found it by a field the index does not hold.
        let bySortName = song("sort", "Untitled", artist: "Someone")
        let merged = LibrarySearchIndex.merged(
            query: "blonde", index: index, server: LibrarySearchResults(songs: [bySortName])
        )
        #expect(merged.songs.map(\.id) == ["5", "sort", "14"])
    }
}

// MARK: - Words

@Suite("Fuzzy search — word scores")
struct FuzzyWordMatchTests {
    private func score(_ query: String, _ word: String) -> Float {
        FuzzyWordMatch.wordScore(FuzzyText.words(query)[0], FuzzyText.words(word)[0])
    }

    @Test("same word, beginning, misspelling, in that order")
    func ordering() {
        #expect(score("nikki", "nikki") == 1)
        #expect(score("nik", "nikki") > score("niki", "nikki"))
        // A doubled letter missed is the likeliest slip, so it beats any other edit.
        #expect(score("niki", "nikki") > score("nikko", "nikki"))
        #expect(score("nikko", "nikki") > 0)
    }

    @Test("the first letter has to be right")
    func firstLetter() {
        #expect(score("mikki", "nikki") == 0)
    }

    @Test("the number of edits forgiven grows with the word")
    func editBudget() {
        #expect(score("lve", "love") == 0)             // 3 letters: none
        #expect(score("niki", "nikki") > 0)            // 4 letters: one, the whole word
        #expect(score("nari", "nair") > 0)
        #expect(score("star", "stay") == 0)            // ... but not a changed letter
        #expect(score("star", "stalker") == 0)         // ... nor a misspelt beginning
        #expect(score("track", "traka") == 0)
        #expect(score("blonde", "blondie") > 0)
        #expect(score("chemcal", "chemicals") > 0)     // 6 letters on: beginnings too
        #expect(score("chemcal", "chemical") > 0)
        #expect(score("garfnkl", "garfunkel") == 0)    // 7 letters: still one
        #expect(score("garfunkl", "garfunkel") > 0)
        #expect(score("grafunkl", "garfunkel") > 0)    // 8 letters: two
    }

    @Test("swapping two neighbours is one edit")
    func transposition() {
        #expect(FuzzyWordMatch.editDistance(
            FuzzyText.words("nari")[0], FuzzyText.words("nair")[0], limit: 1
        )?.whole == 1)
    }

    @Test("text is split on punctuation, folded, and joined over apostrophes")
    func words() {
        let words = FuzzyText.words("Déjà-Vu (Don’t) A$AP").map { String(String.UnicodeScalarView($0.compactMap(Unicode.Scalar.init))) }
        #expect(words == ["deja", "vu", "dont", "asap"])
    }
}

// MARK: - Recent searches

@Suite("Recent searches")
@MainActor
struct RecentSearchesStoreTests {
    private func makeDefaults() -> UserDefaults {
        let name = "RecentSearchesStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("newest first, repeats moved to the front whatever their case")
    func orderAndDedupe() {
        let store = RecentSearchesStore(defaults: makeDefaults())
        store.record("nikki nair", serverId: "s")
        store.record("oasis", serverId: "s")
        store.record("  Nikki   Nair ", serverId: "s")
        #expect(store.queries(serverId: "s") == ["Nikki Nair", "oasis"])
    }

    @Test("refining the latest search replaces it")
    func refinement() {
        let store = RecentSearchesStore(defaults: makeDefaults())
        store.record("oasis", serverId: "s")
        store.record("nikki", serverId: "s")
        store.record("nikki nair", serverId: "s")
        #expect(store.queries(serverId: "s") == ["nikki nair", "oasis"])
    }

    @Test("too-short queries are ignored and the list is capped")
    func limits() {
        let store = RecentSearchesStore(defaults: makeDefaults())
        store.record("a", serverId: "s")
        #expect(store.queries(serverId: "s").isEmpty)
        for number in 0..<(RecentSearchesStore.limit + 5) { store.record("query \(number) x", serverId: "s") }
        #expect(store.queries(serverId: "s").count == RecentSearchesStore.limit)
        #expect(store.queries(serverId: "s").first == "query \(RecentSearchesStore.limit + 4) x")
    }

    @Test("each server has its own list, and it survives a relaunch")
    func perServerAndPersisted() {
        let defaults = makeDefaults()
        let store = RecentSearchesStore(defaults: defaults)
        store.record("oasis", serverId: "one")
        store.record("queen", serverId: "two")
        let relaunched = RecentSearchesStore(defaults: defaults)
        #expect(relaunched.queries(serverId: "one") == ["oasis"])
        #expect(relaunched.queries(serverId: "two") == ["queen"])
        relaunched.clear(serverId: "one")
        #expect(RecentSearchesStore(defaults: defaults).queries(serverId: "one").isEmpty)
        #expect(RecentSearchesStore(defaults: defaults).queries(serverId: "two") == ["queen"])
    }
}
