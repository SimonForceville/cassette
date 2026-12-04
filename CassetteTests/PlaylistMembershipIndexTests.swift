// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

// MARK: - Fake server

/// A server of playlists whose list and fetch calls are counted, and that a test can break or hold.
nonisolated final class FakePlaylistServer: @unchecked Sendable {
    struct Failure: Error {}

    private let lock = NSLock()
    private var playlists: [String: (playlist: Playlist, songIds: [String])] = [:]
    private var listCalls_ = 0
    private var fetched_: [String] = []
    private var listFails_ = false
    private var failingFetches: Set<String> = []
    private var gate: CheckedContinuation<Void, Never>?
    private var gateEnabled = false

    var listCalls: Int { lock.withLock { listCalls_ } }
    var fetched: [String] { lock.withLock { fetched_ } }
    var listFails: Bool {
        get { lock.withLock { listFails_ } }
        set { lock.withLock { listFails_ = newValue } }
    }

    /// Sets (or replaces) a playlist. `changed` and `songCount` default to values derived from the content.
    func set(_ id: String, name: String, songs: [String], changed: Date? = Date(timeIntervalSince1970: 1_700_000_000), songCount: Int? = nil) {
        let playlist = Playlist(id: id, name: name, songCount: songCount ?? songs.count, duration: 0, changed: changed, coverArt: "pl-\(id)")
        lock.withLock { playlists[id] = (playlist, songs) }
    }

    func remove(_ id: String) { lock.withLock { playlists[id] = nil } }
    func failFetch(_ id: String, _ fails: Bool = true) {
        lock.withLock { if fails { failingFetches.insert(id) } else { failingFetches.remove(id) } }
    }
    func clearFetched() { lock.withLock { fetched_ = []; listCalls_ = 0 } }

    /// The next list call suspends until `releaseList()`.
    func holdList() { lock.withLock { gateEnabled = true } }
    func releaseList() {
        let continuation: CheckedContinuation<Void, Never>? = lock.withLock {
            gateEnabled = false
            defer { gate = nil }
            return gate
        }
        continuation?.resume()
    }

    func list() async throws -> [Playlist] {
        lock.withLock { listCalls_ += 1 }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow: Bool = lock.withLock {
                guard gateEnabled else { return true }
                gate = continuation
                return false
            }
            if resumeNow { continuation.resume() }
        }
        return try lock.withLock {
            if listFails_ { throw Failure() }
            return playlists.values.map(\.playlist)
        }
    }

    func fetch(_ id: String) async throws -> PlaylistWithSongs {
        try lock.withLock {
            fetched_.append(id)
            if failingFetches.contains(id) { throw Failure() }
            guard let entry = playlists[id] else { throw Failure() }
            let p = entry.playlist
            return PlaylistWithSongs(
                id: p.id, name: p.name, songCount: p.songCount, duration: 0, changed: p.changed, coverArt: p.coverArt,
                entry: entry.songIds.map { Song(id: $0, title: $0) }
            )
        }
    }
}

// MARK: - Tests

@Suite("Playlist membership index")
@MainActor
struct PlaylistMembershipIndexTests {
    private let serverA = UUID()
    private let later = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeIndex(
        _ server: FakePlaylistServer,
        active: @escaping @Sendable () async -> UUID?,
        directory: URL? = nil
    ) -> PlaylistMembershipIndex {
        PlaylistMembershipIndex(
            listPlaylists: { try await server.list() },
            fetchPlaylist: { try await server.fetch($0) },
            activeServerId: active,
            directory: directory
        )
    }

    private func makeIndex(_ server: FakePlaylistServer, directory: URL? = nil) -> PlaylistMembershipIndex {
        let id = serverA
        return makeIndex(server, active: { id }, directory: directory)
    }

    private func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("membership-\(UUID().uuidString)", isDirectory: true)
    }

    private func standardServer() -> FakePlaylistServer {
        let server = FakePlaylistServer()
        server.set("p1", name: "Road trip", songs: ["s1", "s2", "s1"])
        server.set("p2", name: "Chill", songs: ["s1"])
        server.set("p3", name: "Workout", songs: ["s9"])
        return server
    }

    @Test("A cold build fetches every playlist and answers sorted, with occurrence counts")
    func coldBuild() async {
        let server = standardServer()
        let index = makeIndex(server)
        let result = await index.playlists(containing: "s1")
        #expect(Set(server.fetched) == ["p1", "p2", "p3"])
        #expect(result.playlists.map(\.name) == ["Chill", "Road trip"])
        #expect(result.playlists.map(\.occurrences) == [1, 2])
        #expect(result.playlists.map(\.songCount) == [1, 3])
        #expect(result.playlists.first?.coverArt == "pl-p2")
        #expect(result.isStale == false)
        #expect(result.asOf != nil)
    }

    @Test("An empty list over a non-empty index keeps the index and answers stale")
    func emptyListKeepsIndex() async {
        let server = standardServer()
        let index = makeIndex(server)
        _ = await index.playlists(containing: "s1")
        server.remove("p1"); server.remove("p2"); server.remove("p3")
        let result = await index.playlists(containing: "s1")
        #expect(result.isStale)
        #expect(result.playlists.map(\.name) == ["Chill", "Road trip"])
    }

    @Test("A playlist that comes back without songs while its count says otherwise keeps its old entry")
    func emptyDetailKeepsEntry() async {
        let server = standardServer()
        let index = makeIndex(server)
        _ = await index.playlists(containing: "s1")
        server.set("p2", name: "Chill", songs: [], changed: later, songCount: 4)
        let result = await index.playlists(containing: "s1")
        #expect(result.isStale == false)
        #expect(result.playlists.map(\.name) == ["Chill", "Road trip"])
    }

    @Test("A second lookup with nothing changed lists once and fetches nothing")
    func warmLookup() async {
        let server = standardServer()
        let index = makeIndex(server)
        _ = await index.playlists(containing: "s1")
        server.clearFetched()
        let result = await index.playlists(containing: "s1")
        #expect(server.listCalls == 1)
        #expect(server.fetched.isEmpty)
        #expect(result.playlists.count == 2)
    }

    @Test("A playlist whose changed date moved is refetched alone")
    func changedMoved() async {
        let server = standardServer()
        let index = makeIndex(server)
        _ = await index.playlists(containing: "s3")
        server.clearFetched()
        server.set("p3", name: "Workout", songs: ["s9", "s3"], changed: later, songCount: 2)
        server.set("p1", name: "Road trip", songs: ["s1", "s2", "s1"]) // untouched
        let result = await index.playlists(containing: "s3")
        #expect(server.fetched == ["p3"])
        #expect(result.playlists.map(\.id) == ["p3"])
    }

    @Test("A playlist whose song count moved is refetched alone")
    func songCountMoved() async {
        let server = standardServer()
        let index = makeIndex(server)
        _ = await index.playlists(containing: "s3")
        server.clearFetched()
        // Same `changed`, one more song.
        server.set("p2", name: "Chill", songs: ["s1", "s3"])
        let result = await index.playlists(containing: "s3")
        #expect(server.fetched == ["p2"])
        #expect(result.playlists.map(\.id) == ["p2"])
    }

    @Test("A playlist missing from the list is dropped and a new one is fetched")
    func addedAndRemoved() async {
        let server = standardServer()
        let index = makeIndex(server)
        _ = await index.playlists(containing: "s1")
        server.clearFetched()
        server.remove("p1")
        server.set("p4", name: "Focus", songs: ["s1"])
        let result = await index.playlists(containing: "s1")
        #expect(server.fetched == ["p4"])
        #expect(result.playlists.map(\.name) == ["Chill", "Focus"])
    }

    @Test("A failing list answers from the snapshot, marked stale")
    func listFailureWithSnapshot() async {
        let server = standardServer()
        let index = makeIndex(server)
        let fresh = await index.playlists(containing: "s1")
        server.listFails = true
        let result = await index.playlists(containing: "s1")
        #expect(result.isStale)
        #expect(result.playlists == fresh.playlists)
        #expect(result.asOf == fresh.asOf)
    }

    @Test("A failing list with no snapshot answers empty and stale")
    func listFailureWithoutSnapshot() async {
        let server = standardServer()
        server.listFails = true
        let index = makeIndex(server)
        let result = await index.playlists(containing: "s1")
        #expect(result.isStale)
        #expect(result.playlists.isEmpty)
        #expect(result.asOf == nil)
    }

    @Test("No active server answers empty and stale")
    func noActiveServer() async {
        let server = standardServer()
        let index = makeIndex(server, active: { nil })
        let result = await index.playlists(containing: "s1")
        #expect(result.isStale)
        #expect(result.playlists.isEmpty)
        #expect(server.listCalls == 0)
        #expect(await index.cached(containing: "s1") == nil)
    }

    @Test("One failing fetch keeps that playlist's old entry and the rest still update")
    func fetchFailureKeepsOldEntry() async {
        let server = standardServer()
        let index = makeIndex(server)
        _ = await index.playlists(containing: "s1")
        server.clearFetched()
        // p2 loses s1 but its fetch fails; p1 gains s7 and fetches fine.
        server.set("p2", name: "Chill", songs: ["s2"], changed: later)
        server.failFetch("p2")
        server.set("p1", name: "Road trip", songs: ["s1", "s7"], changed: later)
        let result = await index.playlists(containing: "s1")
        #expect(result.isStale == false)
        #expect(Set(server.fetched) == ["p1", "p2"])
        // p2 still shows its old content; p1 shows its new one (one occurrence now).
        #expect(result.playlists.map(\.name) == ["Chill", "Road trip"])
        #expect(result.playlists.map(\.occurrences) == [1, 1])
        // The failed one is retried next time, and now succeeds.
        server.failFetch("p2", false)
        server.clearFetched()
        let healed = await index.playlists(containing: "s1")
        #expect(server.fetched == ["p2"])
        #expect(healed.playlists.map(\.name) == ["Road trip"])
    }

    @Test("A new index on the same directory answers from disk without any network call")
    func persistence() async {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = standardServer()
        let first = await makeIndex(server, directory: dir).playlists(containing: "s1")
        server.clearFetched()

        let second = makeIndex(server, directory: dir)
        let cached = await second.cached(containing: "s1")
        #expect(cached?.playlists == first.playlists)
        #expect(cached?.asOf == first.asOf)
        #expect(server.listCalls == 0)
        #expect(server.fetched.isEmpty)

        // And a refresh over it refetches nothing, since nothing changed.
        _ = await second.playlists(containing: "s1")
        #expect(server.fetched.isEmpty)
    }

    @Test("A corrupt saved file is treated as empty")
    func corruptFile() async throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: dir.appendingPathComponent("\(serverA.uuidString).json"))
        let server = standardServer()
        let index = makeIndex(server, directory: dir)
        #expect(await index.cached(containing: "s1") == nil)
        let result = await index.playlists(containing: "s1")
        #expect(result.playlists.count == 2)
    }

    @Test("Two concurrent lookups share one refresh")
    func coalescing() async {
        let server = standardServer()
        server.holdList()
        let index = makeIndex(server)
        let first = Task { await index.playlists(containing: "s1") }
        while server.listCalls < 1 { await Task.yield() }
        let second = Task { await index.playlists(containing: "s2") }
        // The second lookup has joined the refresh once the index says so; no clock involved.
        while await index.coalescedLookups < 1 { await Task.yield() }
        server.releaseList()
        let a = await first.value
        let b = await second.value
        #expect(server.listCalls == 1)
        #expect(server.fetched.count == 3)
        #expect(a.playlists.count == 2)
        #expect(b.playlists.map(\.name) == ["Road trip"])
    }

    @Test("Another server does not see the first server's snapshot")
    func serversAreSeparate() async {
        let server = standardServer()
        let active = ActiveServer(serverA)
        let index = makeIndex(server, active: { active.value })
        _ = await index.playlists(containing: "s1")
        #expect(await index.cached(containing: "s1") != nil)

        let other = UUID()
        active.value = other
        #expect(await index.cached(containing: "s1") == nil)

        server.listFails = true
        let offline = await index.playlists(containing: "s1")
        #expect(offline.isStale)
        #expect(offline.playlists.isEmpty)

        active.value = serverA
        #expect(await index.cached(containing: "s1")?.playlists.count == 2)
    }

    @Test("Progress reports each refetch out of the total")
    func progress() async {
        let server = standardServer()
        let index = makeIndex(server)
        let log = ProgressLog()
        _ = await index.playlists(containing: "s1", progress: { log.add($0, $1) })
        let entries = log.entries
        #expect(entries.first?.total == 3)
        #expect(entries.last?.done == 3)
        #expect(entries.count == 4)
    }
}

private nonisolated final class ActiveServer: @unchecked Sendable {
    private let lock = NSLock()
    private var id: UUID
    init(_ id: UUID) { self.id = id }
    var value: UUID {
        get { lock.withLock { id } }
        set { lock.withLock { id = newValue } }
    }
}

private nonisolated final class ProgressLog: @unchecked Sendable {
    struct Entry: Equatable { let done: Int; let total: Int }
    private let lock = NSLock()
    private var log: [Entry] = []
    func add(_ done: Int, _ total: Int) { lock.withLock { log.append(Entry(done: done, total: total)) } }
    var entries: [Entry] { lock.withLock { log } }
}
