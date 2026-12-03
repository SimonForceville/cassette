// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

private func album(_ id: String, songs: [String] = ["s1"]) -> AlbumID3 {
    AlbumID3(
        id: id, name: "Album \(id)", songCount: songs.count, duration: 100 * songs.count,
        song: songs.map { Song(id: $0, title: "Title \($0)") }
    )
}

private func playlist(_ id: String, songs: [String]) -> PlaylistWithSongs {
    PlaylistWithSongs(
        id: id, name: "Mixtape", songCount: songs.count, duration: 100 * songs.count,
        comment: "a comment", owner: "me", isPublic: true,
        created: Date(timeIntervalSince1970: 1_700_000_000), coverArt: "pl-cover",
        entry: songs.map { Song(id: $0, title: "Title \($0)", duration: 100) }
    )
}

private func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("pagecache-\(UUID().uuidString)", isDirectory: true)
}

@Suite("PageCache — memory")
struct PageCacheMemoryTests {
    private let server = UUID()

    @Test("a stored page is a hit, an unknown id is a miss")
    func hitAndMiss() {
        let cache = PageCache()
        #expect(cache.album(id: "a", server: server) == nil)
        cache.storeAlbum(album("a"), server: server, token: cache.beginFetch())
        #expect(cache.album(id: "a", server: server)?.song?.count == 1)
        #expect(cache.album(id: "b", server: server) == nil)
    }

    @Test("another server never sees a page, and clearing one server leaves the other")
    func serverScoping() {
        let cache = PageCache()
        let other = UUID()
        cache.storeAlbum(album("a"), server: server, token: cache.beginFetch())
        cache.storeAlbum(album("a"), server: other, token: cache.beginFetch())

        cache.clear(server: server)

        #expect(cache.album(id: "a", server: server) == nil)
        #expect(cache.album(id: "a", server: other) != nil)
    }

    @Test("clearing everything empties every kind")
    func clearAll() {
        let cache = PageCache()
        cache.storeAlbum(album("a"), server: server, token: cache.beginFetch())
        cache.storePlaylist(playlist("p", songs: ["s1"]), server: server, token: cache.beginFetch())
        cache.clear()
        #expect(cache.album(id: "a", server: server) == nil)
        #expect(cache.playlist(id: "p", server: server) == nil)
    }

    @Test("an answer that was requested before a playlist edit cannot undo the edit")
    func staleFetchIsDroppedAfterAMutation() {
        let cache = PageCache()
        let token = cache.beginFetch()                       // the request goes out...
        let edited = playlist("p", songs: ["s1", "s2"])
        cache.setPlaylist(edited, id: "p", server: server)   // ...an edit lands...

        let stored = cache.storePlaylist(playlist("p", songs: ["s1"]), server: server, token: token) // ...the old answer arrives

        #expect(!stored)
        #expect(cache.playlist(id: "p", server: server)?.entry?.count == 2)
    }

    @Test("an answer requested before a delete cannot bring the playlist back")
    func staleFetchCannotResurrectADeletedPlaylist() {
        let cache = PageCache()
        cache.storePlaylist(playlist("p", songs: ["s1"]), server: server, token: cache.beginFetch())
        let token = cache.beginFetch()
        cache.setPlaylist(nil, id: "p", server: server)

        cache.storePlaylist(playlist("p", songs: ["s1"]), server: server, token: token)

        #expect(cache.playlist(id: "p", server: server) == nil)
    }

    @Test("a fetch that began after the edit is stored")
    func freshFetchAfterAMutationIsStored() {
        let cache = PageCache()
        cache.setPlaylist(playlist("p", songs: ["s1", "s2"]), id: "p", server: server)
        let stored = cache.storePlaylist(playlist("p", songs: ["s1", "s2", "s3"]), server: server, token: cache.beginFetch())
        #expect(stored)
        #expect(cache.playlist(id: "p", server: server)?.entry?.count == 3)
    }

    @Test("a clear() also drops answers that were already in flight")
    func clearDropsInFlightAnswers() {
        let cache = PageCache()
        let token = cache.beginFetch()
        cache.clear()
        #expect(!cache.storeAlbum(album("a"), server: server, token: token))
        #expect(cache.album(id: "a", server: server) == nil)
    }

    @Test("the starred list is dropped by invalidation, and an older answer cannot refill it")
    func starredInvalidation() throws {
        let cache = PageCache()
        let starred = try JSONDecoder().decode(Starred2.self, from: Data("{}".utf8))
        let token = cache.beginFetch()
        cache.storeStarred(starred, server: server, token: cache.beginFetch())
        #expect(cache.starred(server: server) != nil)

        cache.invalidateStarred(server: server)
        #expect(cache.starred(server: server) == nil)

        cache.storeStarred(starred, server: server, token: token)
        #expect(cache.starred(server: server) == nil)
    }

    @Test("the least recently used page goes first when the cache is full")
    func evictsLeastRecentlyUsed() {
        let cache = PageCache()
        for index in 0..<85 {
            cache.storeAlbum(album("a\(index)"), server: server, token: cache.beginFetch())
            // Keep the first page warm: it must outlive the newer ones that were never read again.
            _ = cache.album(id: "a0", server: server)
        }
        #expect(cache.album(id: "a0", server: server) != nil)
        #expect(cache.album(id: "a1", server: server) == nil)
        #expect(cache.album(id: "a84", server: server) != nil)
    }

    @Test("only a copy written this session counts as fresh")
    func freshPlaylistIsThisSessionOnly() {
        let cache = PageCache()
        #expect(cache.freshPlaylist(id: "p", server: server) == nil)
        cache.storePlaylist(playlist("p", songs: ["s1"]), server: server, token: cache.beginFetch())
        #expect(cache.freshPlaylist(id: "p", server: server) != nil)
    }
}

@Suite("PageCache — disk snapshots")
struct PageCacheDiskTests {
    private let server = UUID()

    @Test("pages written by one launch are read back by the next, with every field")
    func survivesRelaunch() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = PageCache(directory: directory)
        first.storeAlbum(album("al", songs: ["s1", "s2"]), server: server, token: first.beginFetch())
        first.storeArtist(
            ArtistID3(id: "ar", name: "Orelsan", albumCount: 1, album: [album("al")]),
            server: server, token: first.beginFetch()
        )
        first.storePlaylist(playlist("pl", songs: ["s1", "s2", "s3"]), server: server, token: first.beginFetch())
        first.flush()

        let second = PageCache(directory: directory)
        #expect(second.album(id: "al", server: server)?.song?.map(\.id) == ["s1", "s2"])
        #expect(second.artist(id: "ar", server: server)?.album?.map(\.id) == ["al"])
        let restored = try #require(second.playlist(id: "pl", server: server))
        #expect(restored.entry?.map(\.id) == ["s1", "s2", "s3"])
        #expect(restored.name == "Mixtape")
        #expect(restored.comment == "a comment")
        #expect(restored.owner == "me")
        #expect(restored.isPublic == true)
        #expect(restored.coverArt == "pl-cover")
        #expect(restored.songCount == 3)
        #expect(restored.created == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test("a snapshot read back from disk is for drawing, not fresh")
    func snapshotIsNotFresh() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = PageCache(directory: directory)
        first.storePlaylist(playlist("pl", songs: ["s1"]), server: server, token: first.beginFetch())
        first.flush()

        let second = PageCache(directory: directory)
        #expect(second.playlist(id: "pl", server: server) != nil)
        #expect(second.freshPlaylist(id: "pl", server: server) == nil)
    }

    @Test("the pages of one server are not read by another")
    func snapshotsAreScopedToTheServer() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = PageCache(directory: directory)
        first.storeAlbum(album("al"), server: server, token: first.beginFetch())
        first.flush()

        let second = PageCache(directory: directory)
        #expect(second.album(id: "al", server: UUID()) == nil)
    }

    @Test("removing a server clears its snapshots too")
    func clearRemovesSnapshots() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = PageCache(directory: directory)
        first.storeAlbum(album("al"), server: server, token: first.beginFetch())
        first.flush()
        first.clear(server: server)
        first.flush()

        #expect(PageCache(directory: directory).album(id: "al", server: server) == nil)
    }

    @Test("deleting a playlist removes its snapshot")
    func deletedPlaylistLeavesNoSnapshot() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = PageCache(directory: directory)
        first.storePlaylist(playlist("pl", songs: ["s1"]), server: server, token: first.beginFetch())
        first.flush()
        first.setPlaylist(nil, id: "pl", server: server)
        first.flush()

        #expect(PageCache(directory: directory).playlist(id: "pl", server: server) == nil)
    }

    @Test("an edit rewrites the snapshot, so the next launch does not draw the old rows")
    func editedPlaylistIsRewritten() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = PageCache(directory: directory)
        first.storePlaylist(playlist("pl", songs: ["s1", "s2"]), server: server, token: first.beginFetch())
        first.setPlaylist(playlist("pl", songs: ["s1"]), id: "pl", server: server)
        first.flush()

        #expect(PageCache(directory: directory).playlist(id: "pl", server: server)?.entry?.map(\.id) == ["s1"])
    }

    @Test("a corrupt snapshot is a miss, not a crash")
    func corruptSnapshotIsIgnored() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = PageCache(directory: directory)
        first.storeAlbum(album("al"), server: server, token: first.beginFetch())
        first.flush()
        let file = try #require(
            FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.first { $0.pathExtension == "json" }
        )
        try Data("not json".utf8).write(to: file)

        #expect(PageCache(directory: directory).album(id: "al", server: server) == nil)
    }

    @Test("ids with path characters stay inside the cache directory")
    func awkwardIdsAreSafe() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = PageCache(directory: directory)
        first.storeAlbum(album("../../escape/1"), server: server, token: first.beginFetch())
        first.flush()

        #expect(PageCache(directory: directory).album(id: "../../escape/1", server: server) != nil)
        let outside = directory.deletingLastPathComponent().appendingPathComponent("escape")
        #expect(!FileManager.default.fileExists(atPath: outside.path))
    }
}
