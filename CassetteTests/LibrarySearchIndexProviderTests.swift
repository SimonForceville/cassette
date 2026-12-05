// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

// MARK: - Helpers

nonisolated private final class IndexTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)

    var now: Date { lock.withLock { current } }
    func advance(by seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

nonisolated private func track(_ id: String, _ title: String, artist: String) -> Song {
    Song(id: id, title: title, album: title, artist: artist, albumId: "al-\(id)", artistId: "ar-\(artist)")
}

/// Serves `library` through `allSongs` and a canned answer through `search`.
@MainActor
private final class IndexLibraryStub: LibraryServiceProtocol {
    var library: [Song] = []
    var failing = false
    /// What `search` answers with, as the songs of a search3 response.
    var serverSongs: [Song] = []
    private(set) var pageCalls = 0
    private(set) var searchCalls: [String] = []

    func allSongs(offset: Int, count: Int) async throws -> [Song] {
        pageCalls += 1
        if failing { throw URLError(.notConnectedToInternet) }
        guard offset < library.count else { return [] }
        return Array(library[offset..<min(offset + count, library.count)])
    }

    func search(_ query: String) async throws -> SearchResult3 {
        searchCalls.append(query)
        let payload = try JSONEncoder().encode(["song": serverSongs])
        return try JSONDecoder().decode(SearchResult3.self, from: payload)
    }

    func artists() async throws -> [ArtistIndex] { throw URLError(.unknown) }
    func artist(id: String) async throws -> ArtistID3 { throw URLError(.unknown) }
    func album(id: String) async throws -> AlbumID3 { throw URLError(.unknown) }
    func fetchAllTracks(forArtistID artistID: String) async throws -> [DisplayableSong] { throw URLError(.unknown) }
    func playlists() async throws -> [Playlist] { throw URLError(.unknown) }
    func playlist(id: String) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    func coverArtURL(id: String, size: Int?) async -> URL? { nil }
    func streamURL(songId: String) async -> URL? { nil }
    func star(songIds: [String], albumIds: [String], artistIds: [String]) async throws { throw URLError(.unknown) }
    func unstar(songIds: [String], albumIds: [String], artistIds: [String]) async throws { throw URLError(.unknown) }
    func getStarred2() async throws -> Starred2 { throw URLError(.unknown) }
    func recentlyAddedAlbums(size: Int) async throws -> [AlbumID3] { throw URLError(.unknown) }
    func allAlbums() async throws -> [AlbumID3] { throw URLError(.unknown) }
    func scrobble(songId: String, submission: Bool) async {}
    func recentlyPlayedAlbums(size: Int) async throws -> [AlbumID3] { throw URLError(.unknown) }
    func mostPlayedAlbums(size: Int) async throws -> [AlbumID3] { throw URLError(.unknown) }
    func songsByGenre(_ genre: String, count: Int) async throws -> [Song] { [] }
    func randomSongs(size: Int) async throws -> [Song] { throw URLError(.unknown) }
    func smartShuffleQueue(targetSize: Int) async throws -> [DisplayableSong] { throw URLError(.unknown) }
    func similarBackfillQueue(targetSize: Int, excludedIds: Set<String>) async throws -> [DisplayableSong] { throw URLError(.unknown) }
    func savePlayQueue(songIds: [String], currentIndex: Int, positionSeconds: Double) async throws { throw URLError(.unknown) }
    func getPlayQueue() async throws -> SavedPlayQueue? { throw URLError(.unknown) }
    func getArtistInfo(forArtistID artistID: String, count: Int) async throws -> ArtistInfo { throw URLError(.unknown) }
    func getArtistMBID(forArtistID artistID: String) async throws -> String? { nil }
    func findArtist(byName name: String) async -> ArtistID3? { nil }
    func topSongs(artist: String, count: Int) async throws -> [DisplayableSong] { [] }
    func instantMix(from seed: InstantMixSeed, count: Int) async throws -> [DisplayableSong] { [] }
}

@MainActor
private struct Fixture {
    let library = IndexLibraryStub()
    let clock = IndexTestClock()
    let state = ServerState()
    let cache: SongsLibraryCache
    let provider: LibrarySearchIndexProvider

    init(songs: [Song] = [track("1", "Startrack", artist: "Nikki Nair")]) {
        library.library = songs
        state.isOnline = true
        state.activeServer = ServerSnapshot(from: ServerConfig(
            id: UUID(), displayName: "S", baseURL: "https://music.example.com", username: "user", isActive: true
        ))
        let clock = clock
        cache = SongsLibraryCache(directory: nil, now: { clock.now })
        provider = LibrarySearchIndexProvider(
            libraryService: library, serverState: state, cache: cache, maxAge: 3600, now: { clock.now }
        )
    }

    var key: SongsCacheKey { SongsCacheKey(server: state.activeServer!) }
}

// MARK: - Provider

@Suite("Library search index provider")
@MainActor
struct LibrarySearchIndexProviderTests {

    @Test("with nothing cached the library is paged once, cached, and indexed")
    func coldLoad() async {
        let f = Fixture()
        #expect(f.provider.cachedIndex() == nil)

        let index = await f.provider.load()

        #expect(index?.search("niki").songs.map(\.id) == ["1"])
        #expect(f.library.pageCalls == 1)
        #expect(await f.cache.restore(for: f.key)?.songs.count == 1)
        #expect(f.provider.cachedIndex() != nil)
    }

    @Test("a list the Songs screen cached is indexed with no request")
    func usesTheCachedList() async {
        let f = Fixture()
        f.cache.store(songs: [track("9", "Plasma", artist: "Nikki Nair")], didTruncate: false, for: f.key)

        let index = await f.provider.load()

        #expect(index?.songs.map(\.id) == ["9"])
        #expect(f.library.pageCalls == 0)
    }

    @Test("an aged list is searched at once and replaced by a fresh one")
    func refreshesWhenAged() async {
        let f = Fixture()
        f.cache.store(songs: [track("9", "Plasma", artist: "Nikki Nair")], didTruncate: false, for: f.key)
        _ = await f.provider.load()
        f.clock.advance(by: 3601)

        // The index at hand is returned without waiting; the refresh runs behind it.
        #expect(f.provider.cachedIndex()?.songs.map(\.id) == ["9"])
        await f.provider.refreshTask?.value

        #expect(f.library.pageCalls == 1)
        #expect(f.provider.cachedIndex()?.songs.map(\.id) == ["1"])
        await f.provider.refreshTask?.value
        #expect(f.library.pageCalls == 1)
    }

    @Test("a failed refresh keeps the old index and is not retried on every search")
    func failedRefreshBacksOff() async {
        let f = Fixture()
        f.cache.store(songs: [track("9", "Plasma", artist: "Nikki Nair")], didTruncate: false, for: f.key)
        _ = await f.provider.load()
        f.clock.advance(by: 3601)
        f.library.failing = true

        _ = f.provider.cachedIndex()
        await f.provider.refreshTask?.value
        _ = f.provider.cachedIndex()
        await f.provider.refreshTask?.value

        #expect(f.library.pageCalls == 1)
        #expect(f.provider.cachedIndex()?.songs.map(\.id) == ["9"])

        f.clock.advance(by: LibrarySearchIndexProvider.retryInterval + 1)
        f.library.failing = false
        await f.provider.refreshTask?.value
        _ = f.provider.cachedIndex()
        await f.provider.refreshTask?.value
        #expect(f.provider.cachedIndex()?.songs.map(\.id) == ["1"])
    }

    @Test("an unreachable or empty library yields no index and caches nothing")
    func noIndexWithoutALibrary() async {
        let failing = Fixture()
        failing.library.failing = true
        #expect(await failing.provider.load() == nil)

        let empty = Fixture(songs: [])
        #expect(await empty.provider.load() == nil)
        #expect(await empty.cache.restore(for: empty.key) == nil)

        let offline = Fixture()
        offline.state.isOnline = false
        #expect(await offline.provider.load() == nil)
        #expect(offline.library.pageCalls == 0)
    }

    @Test("a library of several pages is read whole")
    func pagesTheWholeLibrary() async throws {
        let songs = (0..<2_500).map { track("s\($0)", "Song \($0)", artist: "Artist") }
        let f = Fixture(songs: songs)
        let fetched = try await LibrarySongPager.fetchAll(from: f.library)
        #expect(fetched.songs.map(\.id) == songs.map(\.id))
        #expect(fetched.didTruncate == false)
    }
}

// MARK: - View model

@Suite("SearchViewModel — fuzzy results")
@MainActor
struct SearchViewModelFuzzyTests {

    @Test("a misspelt query the server finds nothing for still shows the track")
    func typoFindsTheTrack() async {
        let f = Fixture()
        let vm = SearchViewModel(libraryService: f.library, serverState: f.state, indexProvider: f.provider)

        await vm.search(query: "niki")

        #expect(f.library.searchCalls == ["niki"])
        #expect(vm.searchResults?.songs.map(\.id) == ["1"])
        #expect(vm.searchResults?.visibleArtists.map(\.name) == ["Nikki Nair"])
        #expect(vm.isSearching == false)
        #expect(vm.searchError == nil)
    }

    @Test("what only the server knows is merged with what the index finds")
    func mergesServerResults() async {
        let f = Fixture()
        f.library.serverSongs = [track("new", "Startrack VIP", artist: "Nikki Nair")]
        let vm = SearchViewModel(libraryService: f.library, serverState: f.state, indexProvider: f.provider)

        await vm.search(query: "startrack")

        #expect(vm.searchResults?.songs.map(\.id) == ["1", "new"])
    }

    @Test("with no index to be had the server's answer is shown as it came")
    func fallsBackToTheServer() async {
        let f = Fixture()
        f.library.failing = true
        f.library.serverSongs = [track("5", "Nikes", artist: "Frank Ocean")]
        let vm = SearchViewModel(libraryService: f.library, serverState: f.state, indexProvider: f.provider)

        await vm.search(query: "nik")

        #expect(vm.searchResults?.songs.map(\.id) == ["5"])
        #expect(vm.searchError == nil)
    }
}
