// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

/// The real `LibraryService` over a canned server: what a fetch leaves in the cache.
@Suite("LibraryService — page cache")
@MainActor
struct LibraryServicePageCacheTests {

    @Test("a fetched album is a synchronous hit afterwards")
    func albumFetchFillsTheCache() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(songs: ["s1", "s2"]))
        #expect(rig.library.cachedAlbum(id: "al-1", serverId: rig.serverId) == nil)

        _ = try await rig.library.album(id: "al-1")

        #expect(rig.library.cachedAlbum(id: "al-1", serverId: rig.serverId)?.song?.count == 2)
    }

    @Test("every call still asks the server, and the answer replaces the cached copy")
    func revalidationReplacesTheCachedCopy() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(songs: ["s1", "s2"]))
        _ = try await rig.library.album(id: "al-1")

        rig.transport.set("getAlbum", PageCacheJSON.album(songs: ["s1", "s2", "s3"]))
        let fresh = try await rig.library.album(id: "al-1")

        #expect(fresh.song?.count == 3)
        #expect(rig.library.cachedAlbum(id: "al-1", serverId: rig.serverId)?.song?.count == 3)
        #expect(rig.transport.count("getAlbum") == 2)
    }

    @Test("an empty 200 never replaces a good album")
    func emptyAlbumDoesNotPoisonTheCache() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(songs: ["s1", "s2"]))
        _ = try await rig.library.album(id: "al-1")

        rig.transport.set("getAlbum", PageCacheJSON.album(songs: []))
        let answer = try await rig.library.album(id: "al-1")

        #expect((answer.song ?? []).isEmpty)
        #expect(rig.library.cachedAlbum(id: "al-1", serverId: rig.serverId)?.song?.count == 2)
    }

    @Test("an empty 200 is never cached as an album either")
    func emptyAlbumIsNotStoredOnFirstVisit() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(songs: []))
        _ = try await rig.library.album(id: "al-1")
        #expect(rig.library.cachedAlbum(id: "al-1", serverId: rig.serverId) == nil)
    }

    @Test("an artist is cached, and an empty discography never replaces a good one")
    func artistCache() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getArtist", PageCacheJSON.artist(albums: ["a1", "a2"]))
        _ = try await rig.library.artist(id: "ar-1")
        #expect(rig.library.cachedArtist(id: "ar-1", serverId: rig.serverId)?.album?.count == 2)

        rig.transport.set("getArtist", PageCacheJSON.artist(albums: []))
        _ = try await rig.library.artist(id: "ar-1")
        #expect(rig.library.cachedArtist(id: "ar-1", serverId: rig.serverId)?.album?.count == 2)
    }

    @Test("a playlist is cached, and an empty answer drops the old copy instead of keeping it")
    func playlistCache() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getPlaylist", PageCacheJSON.playlist(songs: ["s1", "s2"]))
        _ = try await rig.library.playlist(id: "pl-1")
        #expect(rig.library.cachedPlaylist(id: "pl-1", serverId: rig.serverId)?.entry?.count == 2)

        rig.transport.set("getPlaylist", PageCacheJSON.playlist(songs: []))
        _ = try await rig.library.playlist(id: "pl-1")
        #expect(rig.library.cachedPlaylist(id: "pl-1", serverId: rig.serverId) == nil)
    }

    @Test("nothing is visible under another server's id")
    func otherServerMisses() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(songs: ["s1"]))
        _ = try await rig.library.album(id: "al-1")
        #expect(rig.library.cachedAlbum(id: "al-1", serverId: UUID()) == nil)
    }

    @Test("a star or unstar drops the cached starred list")
    func starInvalidatesStarred() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getStarred2", PageCacheJSON.starred(songs: ["s1"]))
        _ = try await rig.library.getStarred2()
        #expect(rig.library.cachedStarred2(serverId: rig.serverId)?.song?.count == 1)

        try await rig.library.star(songIds: ["s2"], albumIds: [], artistIds: [])
        #expect(rig.library.cachedStarred2(serverId: rig.serverId) == nil)

        _ = try await rig.library.getStarred2()
        try await rig.library.unstar(songIds: ["s1"], albumIds: [], artistIds: [])
        #expect(rig.library.cachedStarred2(serverId: rig.serverId) == nil)
    }

    @Test("two sections asking for the same artist info share one request")
    func artistInfoIsDeduplicated() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getArtistInfo2", PageCacheJSON.artistInfo)

        async let first = rig.library.getArtistInfo(forArtistID: "ar-1", count: 20)
        async let second = rig.library.getArtistInfo(forArtistID: "ar-1", count: 20)
        _ = try await (first, second)

        #expect(rig.transport.count("getArtistInfo2") == 1)
        #expect(rig.library.cachedArtistInfo(forArtistID: "ar-1", serverId: rig.serverId) != nil)
    }
}

/// The real `PlaylistService` over a canned server: every edit must leave the shared cache right.
@Suite("PlaylistService — shared page cache")
@MainActor
struct PlaylistServicePageCacheTests {

    private func rigWithPlaylist(songs: [String] = ["s1", "s2", "s3"]) async throws -> PageCacheRig {
        let rig = try PageCacheRig()
        rig.transport.set("getPlaylist", PageCacheJSON.playlist(songs: songs))
        rig.transport.set("createPlaylist", PageCacheJSON.playlist(songs: songs))
        // The page opens first, as it does in the app: this is what fills the cache.
        _ = try await rig.library.playlist(id: "pl-1")
        return rig
    }

    private func cachedIds(_ rig: PageCacheRig) -> [String]? {
        rig.library.cachedPlaylist(id: "pl-1", serverId: rig.serverId)?.entry?.map(\.id)
    }

    @Test("what the page fetched answers getPlaylist with no round trip")
    func pageFetchSatisfiesTheSheet() async throws {
        let rig = try await rigWithPlaylist()
        let playlist = try await rig.playlists.getPlaylist(id: "pl-1")
        #expect(playlist.entry?.count == 3)
        #expect(rig.transport.count("getPlaylist") == 1)
    }

    @Test("a snapshot from a previous launch is drawn but never trusted: getPlaylist asks the server")
    func oldSnapshotIsNotTrustedByTheService() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pagecache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let firstLaunch = try PageCacheRig(pages: PageCache(directory: directory))
        firstLaunch.transport.set("getPlaylist", PageCacheJSON.playlist(songs: ["s1", "s2"]))
        _ = try await firstLaunch.library.playlist(id: "pl-1")
        firstLaunch.pages.flush()

        let secondLaunch = try PageCacheRig(pages: PageCache(directory: directory))
        secondLaunch.server.state.activeServer = firstLaunch.server.state.activeServer
        secondLaunch.transport.set("getPlaylist", PageCacheJSON.playlist(songs: ["s1", "s2", "s9"]))
        #expect(secondLaunch.library.cachedPlaylist(id: "pl-1", serverId: firstLaunch.serverId)?.entry?.count == 2)

        let answer = try await secondLaunch.playlists.getPlaylist(id: "pl-1")

        #expect(answer.entry?.count == 3)
        #expect(secondLaunch.transport.count("getPlaylist") == 1)
    }

    @Test("adding tracks updates the cached playlist")
    func addUpdatesTheCache() async throws {
        let rig = try await rigWithPlaylist()
        try await rig.playlists.addTracks(playlistId: "pl-1", songs: [Song(id: "s4", title: "Four", duration: 100)])
        #expect(cachedIds(rig) == ["s1", "s2", "s3", "s4"])
        #expect(rig.library.cachedPlaylist(id: "pl-1", serverId: rig.serverId)?.songCount == 4)
    }

    @Test("removing tracks updates the cached playlist")
    func removeUpdatesTheCache() async throws {
        let rig = try await rigWithPlaylist()
        try await rig.playlists.removeTracks(playlistId: "pl-1", indices: [1])
        #expect(cachedIds(rig) == ["s1", "s3"])
        #expect(rig.library.cachedPlaylist(id: "pl-1", serverId: rig.serverId)?.songCount == 2)
    }

    @Test("reordering updates the cached playlist")
    func reorderUpdatesTheCache() async throws {
        let rig = try await rigWithPlaylist()
        try await rig.playlists.reorderTracks(playlistId: "pl-1", orderedSongIds: ["s3", "s1", "s2"])
        #expect(cachedIds(rig) == ["s3", "s1", "s2"])
    }

    @Test("a whole-list write with songs the cache has never seen drops the copy instead of keeping a partial one")
    func reorderWithUnknownSongsDropsTheCopy() async throws {
        let rig = try await rigWithPlaylist()
        try await rig.playlists.reorderTracks(playlistId: "pl-1", orderedSongIds: ["s1", "s2", "s3", "new"])
        #expect(cachedIds(rig) == nil)
    }

    @Test("renaming updates the cached playlist")
    func renameUpdatesTheCache() async throws {
        let rig = try await rigWithPlaylist()
        try await rig.playlists.renamePlaylist(id: "pl-1", newName: "Renamed")
        #expect(rig.library.cachedPlaylist(id: "pl-1", serverId: rig.serverId)?.name == "Renamed")
    }

    @Test("a new description updates the cached playlist")
    func descriptionUpdatesTheCache() async throws {
        let rig = try await rigWithPlaylist()
        try await rig.playlists.updateDescription(id: "pl-1", description: "Fresh words")
        #expect(rig.library.cachedPlaylist(id: "pl-1", serverId: rig.serverId)?.comment == "Fresh words")
    }

    @Test("deleting removes the cached playlist")
    func deleteRemovesFromTheCache() async throws {
        let rig = try await rigWithPlaylist()
        try await rig.playlists.deletePlaylist(id: "pl-1", purgeDownloads: false)
        #expect(cachedIds(rig) == nil)
    }

    @Test("undoing a removal rewrites the list and drops the cached copy")
    func restoreDropsTheCache() async throws {
        let rig = try await rigWithPlaylist()
        try await rig.playlists.removeTracks(playlistId: "pl-1", indices: [0])
        try await rig.playlists.restoreTracks(
            playlistId: "pl-1", orderedSongIds: ["s1", "s2", "s3"],
            restoredSongs: [Song(id: "s1", title: "One", duration: 100)]
        )
        #expect(cachedIds(rig) == nil)
    }

    @Test("a failed edit puts the cached playlist back as it was")
    func failedEditRollsBack() async throws {
        let rig = try await rigWithPlaylist()
        rig.transport.set("updatePlaylist", PageCacheJSON.failure)

        await #expect(throws: (any Error).self) {
            try await rig.playlists.removeTracks(playlistId: "pl-1", indices: [0])
        }
        await #expect(throws: (any Error).self) {
            try await rig.playlists.renamePlaylist(id: "pl-1", newName: "Nope")
        }

        #expect(cachedIds(rig) == ["s1", "s2", "s3"])
        #expect(rig.library.cachedPlaylist(id: "pl-1", serverId: rig.serverId)?.name == "Mixtape")
    }

    @Test("an edit made while only an old snapshot exists drops the snapshot")
    func editDropsAnOldSnapshot() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pagecache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let firstLaunch = try PageCacheRig(pages: PageCache(directory: directory))
        firstLaunch.transport.set("getPlaylist", PageCacheJSON.playlist(songs: ["s1", "s2"]))
        _ = try await firstLaunch.library.playlist(id: "pl-1")
        firstLaunch.pages.flush()

        let secondLaunch = try PageCacheRig(pages: PageCache(directory: directory))
        secondLaunch.server.state.activeServer = firstLaunch.server.state.activeServer
        try await secondLaunch.playlists.removeTracks(playlistId: "pl-1", indices: [0])
        secondLaunch.pages.flush()

        #expect(secondLaunch.library.cachedPlaylist(id: "pl-1", serverId: firstLaunch.serverId) == nil)
        #expect(PageCache(directory: directory).playlist(id: "pl-1", server: firstLaunch.serverId) == nil)
    }
}
