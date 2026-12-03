// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

// MARK: - Helpers

/// A clock the test moves by hand, so freshness never depends on real time.
private final class CacheTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)

    var now: Date { lock.withLock { current } }
    func advance(by seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

private func makeSongs(_ count: Int, prefix: String = "s") -> [Song] {
    (0..<count).map { Song(id: "\(prefix)\($0)", title: "Song \(String(format: "%05d", $0))") }
}

private func makeTempDirectory() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("SongsLibraryCacheTests-\(UUID().uuidString)", isDirectory: true)
}

private func makeKey(
    serverId: UUID = UUID(),
    folder: String? = nil,
    fingerprint: String = "https://music.example.com|u"
) -> SongsCacheKey {
    SongsCacheKey(serverId: serverId, musicFolderId: folder, fingerprint: fingerprint)
}

// MARK: - Library stub

/// Serves `library` through `allSongs` in pages and records how it was called. Calls from offset
/// `holdFrom` on can be parked until `release()`, so a test can look at the screen mid-load
/// without sleeping.
@MainActor
private final class SCLibraryStub: LibraryServiceProtocol {
    var library: [Song] = []
    /// When true, the server ignores `songOffset` and always returns the first page.
    var ignoresOffset = false
    var failing = false
    private(set) var offsets: [Int] = []
    private(set) var maxInFlight = 0
    private var inFlight = 0
    private var holdFrom: Int?
    private var held: [CheckedContinuation<Void, Never>] = []
    private var waiter: CheckedContinuation<Void, Never>?

    var callCount: Int { offsets.count }
    func resetCalls() { offsets = []; maxInFlight = 0 }

    func hold(fromOffset offset: Int) { holdFrom = offset }

    /// Returns once a call has been parked.
    func waitUntilHeld() async {
        if !held.isEmpty { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func release() {
        holdFrom = nil
        let parked = held
        held = []
        for continuation in parked { continuation.resume() }
    }

    func allSongs(offset: Int, count: Int) async throws -> [Song] {
        offsets.append(offset)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        defer { inFlight -= 1 }
        if let holdFrom, offset >= holdFrom {
            await withCheckedContinuation { continuation in
                held.append(continuation)
                waiter?.resume()
                waiter = nil
            }
        }
        // Lets concurrently issued requests overlap, as network calls do.
        await Task.yield()
        if failing { throw URLError(.notConnectedToInternet) }
        let start = ignoresOffset ? 0 : offset
        guard start < library.count else { return [] }
        return Array(library[start..<min(start + count, library.count)])
    }

    func playlist(id: String) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    func coverArtURL(id: String, size: Int?) async -> URL? { nil }
    func streamURL(songId: String) async -> URL? { nil }
    func findArtist(byName name: String) async -> ArtistID3? { nil }
    func scrobble(songId: String, submission: Bool) async {}
    func playlists() async throws -> [Playlist] { throw URLError(.unknown) }
    func artists() async throws -> [ArtistIndex] { throw URLError(.unknown) }
    func artist(id: String) async throws -> ArtistID3 { throw URLError(.unknown) }
    func album(id: String) async throws -> AlbumID3 { throw URLError(.unknown) }
    func fetchAllTracks(forArtistID artistID: String) async throws -> [DisplayableSong] { throw URLError(.unknown) }
    func search(_ query: String) async throws -> SearchResult3 { throw URLError(.unknown) }
    func star(songIds: [String], albumIds: [String], artistIds: [String]) async throws { throw URLError(.unknown) }
    func unstar(songIds: [String], albumIds: [String], artistIds: [String]) async throws { throw URLError(.unknown) }
    func getStarred2() async throws -> Starred2 { throw URLError(.unknown) }
    func recentlyAddedAlbums(size: Int) async throws -> [AlbumID3] { throw URLError(.unknown) }
    func allAlbums() async throws -> [AlbumID3] { throw URLError(.unknown) }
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
    func topSongs(artist: String, count: Int) async throws -> [DisplayableSong] { [] }
    func instantMix(from seed: InstantMixSeed, count: Int) async throws -> [DisplayableSong] { [] }
}

// MARK: - Cache

@Suite("Songs library cache")
@MainActor
struct SongsLibraryCacheTests {

    @Test("a stored list survives a relaunch: a new cache over the same directory restores it")
    func roundTripThroughDisk() async throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = CacheTestClock()
        let key = makeKey()
        let first = SongsLibraryCache(directory: dir, now: { clock.now })
        first.store(songs: makeSongs(25), didTruncate: true, for: key)
        await first.flushWrites()

        let relaunched = SongsLibraryCache(directory: dir, now: { clock.now })
        let restored = try #require(await relaunched.restore(for: key))

        #expect(restored.songs == makeSongs(25))
        #expect(restored.didTruncate)
        #expect(restored.refreshedAt == clock.now)
    }

    @Test("a different server, music folder or server address is a miss")
    func keysInvalidate() async {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = SongsLibraryCache(directory: dir)
        let serverId = UUID()
        let key = makeKey(serverId: serverId)
        cache.store(songs: makeSongs(3), didTruncate: false, for: key)
        await cache.flushWrites()
        let relaunched = SongsLibraryCache(directory: dir)

        #expect(await relaunched.restore(for: makeKey(serverId: UUID())) == nil)
        #expect(await relaunched.restore(for: makeKey(serverId: serverId, folder: "2")) == nil)
        #expect(await relaunched.restore(for: key) != nil)
        // The server was edited (same id, new address): the old snapshot is a miss and is discarded.
        let edited = makeKey(serverId: serverId, fingerprint: "https://other.example.com|u")
        #expect(await SongsLibraryCache(directory: dir).restore(for: edited) == nil)
        #expect(await SongsLibraryCache(directory: dir).restore(for: key) == nil)
    }

    @Test("freshness follows the injected clock")
    func freshness() {
        let clock = CacheTestClock()
        let cache = SongsLibraryCache(freshness: 600, now: { clock.now })
        let entry = cache.store(songs: makeSongs(1), didTruncate: false, for: makeKey())

        #expect(cache.isFresh(entry))
        clock.advance(by: 599)
        #expect(cache.isFresh(entry))
        clock.advance(by: 2)
        #expect(!cache.isFresh(entry))
    }

    @Test("a timestamp from the future is stale, not eternally fresh")
    func futureTimestampIsStale() {
        let clock = CacheTestClock()
        let cache = SongsLibraryCache(freshness: 600, now: { clock.now })
        let entry = cache.store(songs: makeSongs(1), didTruncate: false, for: makeKey())
        clock.advance(by: -3600)
        #expect(!cache.isFresh(entry))
    }

    @Test("invalidate(key) drops memory and disk")
    func invalidateKey() async {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = SongsLibraryCache(directory: dir)
        let key = makeKey()
        cache.store(songs: makeSongs(3), didTruncate: false, for: key)
        await cache.flushWrites()

        cache.invalidate(key)

        #expect(await cache.restore(for: key) == nil)
        #expect(await SongsLibraryCache(directory: dir).restore(for: key) == nil)
    }

    @Test("invalidate(serverId:) drops every scope of that server only")
    func invalidateServer() async {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = SongsLibraryCache(directory: dir)
        let serverId = UUID()
        let all = makeKey(serverId: serverId)
        let scoped = makeKey(serverId: serverId, folder: "7")
        let other = makeKey()
        for key in [all, scoped, other] {
            cache.store(songs: makeSongs(2), didTruncate: false, for: key)
        }
        await cache.flushWrites()

        cache.invalidate(serverId: serverId)

        let relaunched = SongsLibraryCache(directory: dir)
        #expect(await cache.restore(for: all) == nil)
        #expect(await relaunched.restore(for: scoped) == nil)
        #expect(await relaunched.restore(for: other) != nil)
    }

    @Test("an unreadable snapshot is a miss and is deleted")
    func corruptSnapshot() async throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = makeKey()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(key.fileName)
        try Data("not json".utf8).write(to: file)

        #expect(await SongsLibraryCache(directory: dir).restore(for: key) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("a display built for an older copy is not attached to a newer one")
    func displayGeneration() {
        let cache = SongsLibraryCache()
        let key = makeKey()
        let old = cache.store(songs: makeSongs(2), didTruncate: false, for: key)
        let display = SongsDisplay.make(from: makeSongs(2), sort: .title)
        cache.storeDisplay(display, for: key, sort: .title, generation: old.generation)
        #expect(cache.display(for: key, sort: .title, generation: old.generation) != nil)

        let new = cache.store(songs: makeSongs(3), didTruncate: false, for: key)
        cache.storeDisplay(display, for: key, sort: .title, generation: old.generation)

        #expect(cache.display(for: key, sort: .title, generation: old.generation) == nil)
        #expect(cache.display(for: key, sort: .title, generation: new.generation) == nil)
    }
}

// MARK: - View model + cache

@Suite("Songs list — cached loading")
@MainActor
struct SongsListCachedLoadingTests {

    private struct Fixture {
        let vm: SongsListViewModel
        let library: SCLibraryStub
        let cache: SongsLibraryCache
        let state: ServerState
        let clock: CacheTestClock
    }

    private func makeServerState(serverId: UUID, folder: String? = nil) -> ServerState {
        let state = ServerState()
        state.isOnline = true
        state.activeServer = ServerSnapshot(from: ServerConfig(
            id: serverId,
            displayName: "S",
            baseURL: "https://music.example.com",
            username: "u",
            isActive: true,
            selectedMusicFolderId: folder
        ))
        return state
    }

    /// A fresh screen (view model) over `cache`, as each visit to the Songs screen builds one.
    private func makeVM(
        library: SCLibraryStub, cache: SongsLibraryCache, state: ServerState
    ) -> SongsListViewModel {
        SongsListViewModel(
            libraryService: library,
            downloadService: SLDownloadStub(),
            toastService: ToastService(),
            serverState: state,
            cache: cache
        )
    }

    private func makeFixture(songCount: Int, directory: URL? = nil, serverId: UUID = UUID()) -> Fixture {
        let clock = CacheTestClock()
        let library = SCLibraryStub()
        library.library = makeSongs(songCount)
        let cache = SongsLibraryCache(directory: directory, now: { clock.now })
        let state = makeServerState(serverId: serverId)
        return Fixture(
            vm: makeVM(library: library, cache: cache, state: state),
            library: library, cache: cache, state: state, clock: clock
        )
    }

    @Test("a second visit within the freshness window shows the list with no network")
    func secondVisitIsInstant() async {
        let f = makeFixture(songCount: 2_500)
        await f.vm.load(sort: .title)
        #expect(f.vm.displaySongs.count == 2_500)
        let callsAfterFirst = f.library.callCount
        #expect(callsAfterFirst > 0)

        let secondVisit = makeVM(library: f.library, cache: f.cache, state: f.state)
        await secondVisit.load(sort: .title)

        #expect(secondVisit.displaySongs.count == 2_500)
        #expect(secondVisit.titleLetterIndex == f.vm.titleLetterIndex)
        #expect(f.library.callCount == callsAfterFirst)
    }

    @Test("a stale list shows at once, then the refresh swaps in the new library")
    func staleListRefreshes() async {
        let f = makeFixture(songCount: 1_200)
        await f.vm.load(sort: .title)
        f.clock.advance(by: SongsLibraryCache.defaultFreshness + 1)
        f.library.library = makeSongs(1_300)
        f.library.hold(fromOffset: 0)

        let secondVisit = makeVM(library: f.library, cache: f.cache, state: f.state)
        let loading = Task { await secondVisit.load(sort: .title) }
        await f.library.waitUntilHeld()

        // The refresh is parked at its first request: what is on screen is the cached list.
        #expect(secondVisit.displaySongs.count == 1_200)
        #expect(!secondVisit.isLoadingMore)

        f.library.release()
        await loading.value
        #expect(secondVisit.displaySongs.count == 1_300)
    }

    @Test("a forced refresh refetches even when the list is fresh")
    func forceRefetches() async {
        let f = makeFixture(songCount: 300)
        await f.vm.load(sort: .title)
        f.library.resetCalls()
        f.library.library = makeSongs(310)

        await f.vm.load(sort: .title, force: true)

        #expect(f.library.callCount > 0)
        #expect(f.vm.displaySongs.count == 310)
    }

    @Test("a different music folder is not served from another folder's list")
    func folderChangeRefetches() async {
        let serverId = UUID()
        let f = makeFixture(songCount: 300, serverId: serverId)
        await f.vm.load(sort: .title)
        f.library.resetCalls()
        f.library.library = makeSongs(40, prefix: "folder2-")

        let scoped = makeVM(library: f.library, cache: f.cache, state: makeServerState(serverId: serverId, folder: "2"))
        await scoped.load(sort: .title)

        #expect(f.library.callCount > 0)
        #expect(scoped.displaySongs.count == 40)
    }

    @Test("after a relaunch the last list shows from disk without waiting for the network")
    func relaunchShowsDiskSnapshot() async {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let serverId = UUID()
        let f = makeFixture(songCount: 1_500, directory: dir, serverId: serverId)
        await f.vm.load(sort: .title)
        await f.cache.flushWrites()

        // New process: new cache, same directory; the server is now unreachable and parked.
        let library = SCLibraryStub()
        library.library = makeSongs(1_500)
        library.hold(fromOffset: 0)
        let relaunchedCache = SongsLibraryCache(directory: dir, now: { f.clock.now })
        let state = makeServerState(serverId: serverId)
        f.clock.advance(by: SongsLibraryCache.defaultFreshness + 1)
        let vm = makeVM(library: library, cache: relaunchedCache, state: state)
        let loading = Task { await vm.load(sort: .title) }
        await library.waitUntilHeld()

        #expect(vm.displaySongs.count == 1_500)

        library.release()
        await loading.value
    }

    @Test("on a cold cache the first page is published before the rest arrive")
    func firstPagePublishes() async {
        let f = makeFixture(songCount: 2_500)
        f.library.hold(fromOffset: 1_000)

        let loading = Task { await f.vm.load(sort: .title) }
        await f.library.waitUntilHeld()

        #expect(f.vm.displaySongs.count == 1_000)
        #expect(f.vm.isLoadingMore)
        #expect(f.vm.loadedCount == 1_000)

        f.library.release()
        await loading.value

        #expect(f.vm.displaySongs.count == 2_500)
        #expect(!f.vm.isLoadingMore)
        #expect(!f.vm.isLoading)
        #expect(f.vm.error == nil)
    }

    @Test("pages after the first are fetched concurrently, at most three at a time")
    func boundedConcurrency() async {
        let f = makeFixture(songCount: 9_500)

        await f.vm.load(sort: .title)

        #expect(f.vm.displaySongs.count == 9_500)
        #expect(f.library.maxInFlight >= 2)
        #expect(f.library.maxInFlight <= 3)
        #expect(Set(f.library.offsets).isSuperset(of: Set((0..<10).map { $0 * 1_000 })))
    }

    @Test("a server that ignores the offset ends the walk instead of looping")
    func noProgressGuard() async {
        let f = makeFixture(songCount: 5_000)
        f.library.ignoresOffset = true

        await f.vm.load(sort: .title)

        #expect(f.vm.displaySongs.count == 1_000)
        #expect(f.library.callCount <= 4)
        #expect(!f.vm.isLoading)
    }

    @Test("a failed refresh keeps the cached list and shows no error")
    func failedRefreshKeepsCache() async {
        let f = makeFixture(songCount: 1_100)
        await f.vm.load(sort: .title)
        f.clock.advance(by: SongsLibraryCache.defaultFreshness + 1)
        f.library.failing = true

        let secondVisit = makeVM(library: f.library, cache: f.cache, state: f.state)
        await secondVisit.load(sort: .title)

        #expect(secondVisit.displaySongs.count == 1_100)
        #expect(secondVisit.error == nil)
    }

    @Test("a failed cold load reports the error and does not cache what it got")
    func failedColdLoadIsNotCached() async {
        let f = makeFixture(songCount: 2_500)
        f.library.hold(fromOffset: 1_000)
        let loading = Task { await f.vm.load(sort: .title) }
        await f.library.waitUntilHeld()
        f.library.failing = true
        f.library.release()
        await loading.value

        #expect(f.vm.error != nil)
        let key = SongsCacheKey(server: f.state.activeServer!)
        #expect(await f.cache.restore(for: key) == nil)
    }

    @Test("replacing the list bumps the revision; an identical refresh does not")
    func revisionTracksChanges() async {
        let f = makeFixture(songCount: 200)
        await f.vm.load(sort: .title)
        let revision = f.vm.listRevision

        await f.vm.load(sort: .title, force: true)
        #expect(f.vm.listRevision == revision)

        f.library.library = makeSongs(201)
        await f.vm.load(sort: .title, force: true)
        #expect(f.vm.listRevision == revision + 1)
    }

    @Test("changing the sort re-orders from the cached list with no network")
    func sortChangeUsesCache() async {
        let f = makeFixture(songCount: 50)
        await f.vm.load(sort: .title)
        f.library.resetCalls()

        await f.vm.changeSort(.artist)

        #expect(f.library.callCount == 0)
        #expect(f.vm.displaySongs.count == 50)
    }
}
