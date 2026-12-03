// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

/// What a page shows on its first frame and after it revalidates, with the real services behind it.
@Suite("Detail view models — stale-while-revalidate")
@MainActor
struct PageCacheViewModelTests {

    private func albumVM(_ rig: PageCacheRig) -> AlbumDetailViewModel {
        AlbumDetailViewModel(
            albumId: "al-1", libraryService: rig.library, downloadService: rig.downloads,
            toastService: ToastService(), serverState: rig.server.state
        )
    }

    private func playlistVM(_ rig: PageCacheRig, id: String = "pl-1") -> PlaylistDetailViewModel {
        PlaylistDetailViewModel(
            playlistId: id, libraryService: rig.library, downloadService: rig.downloads,
            playlistService: rig.playlists, toastService: ToastService(), serverState: rig.server.state,
            undoManagerProvider: { nil }
        )
    }

    private func artistVM(_ rig: PageCacheRig) -> ArtistDetailViewModel {
        ArtistDetailViewModel(
            artistId: "ar-1", artistName: "Artist", libraryService: rig.library,
            downloadService: rig.downloads, recommendationService: RecommendationService(providers: []),
            imageResolver: ExternalArtistImageResolver(), serverState: rig.server.state
        )
    }

    // MARK: Album

    @Test("a first visit starts on the loading state, with nothing to draw")
    func albumFirstVisit() throws {
        let rig = try PageCacheRig()
        let vm = albumVM(rig)
        #expect(vm.songs.isEmpty)
        #expect(vm.isLoading)
    }

    @Test("a revisit has its rows before it has asked the server anything")
    func albumRevisitDrawsFromTheCacheSynchronously() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(name: "Cached name", songs: ["s1", "s2"]))
        _ = try await rig.library.album(id: "al-1")
        let requestsBefore = rig.transport.count("getAlbum")

        let vm = albumVM(rig)

        #expect(vm.songs.map(\.id) == ["s1", "s2"])
        #expect(vm.albumName == "Cached name")
        #expect(!vm.isLoading)
        #expect(rig.transport.count("getAlbum") == requestsBefore)
    }

    @Test("revalidating replaces stale rows with what the server says now")
    func albumRevalidationReplacesStaleContent() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(songs: ["s1", "s2"]))
        _ = try await rig.library.album(id: "al-1")
        let vm = albumVM(rig)
        #expect(vm.songs.count == 2)

        rig.transport.set("getAlbum", PageCacheJSON.album(name: "Renamed", songs: ["s1", "s2", "s3"]))
        await vm.load()

        #expect(vm.songs.map(\.id) == ["s1", "s2", "s3"])
        #expect(vm.albumName == "Renamed")
        #expect(rig.library.cachedAlbum(id: "al-1", serverId: rig.serverId)?.song?.count == 3)
    }

    @Test("an empty 200 does not blank the rows that were already on screen")
    func albumEmptyAnswerKeepsTheCachedRows() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(songs: ["s1", "s2"]))
        _ = try await rig.library.album(id: "al-1")
        let vm = albumVM(rig)

        rig.transport.set("getAlbum", PageCacheJSON.album(songs: []))
        await vm.load()

        #expect(vm.songs.map(\.id) == ["s1", "s2"])
    }

    @Test("a failed revalidation keeps the cached rows on screen")
    func albumFailureKeepsTheCachedRows() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(songs: ["s1", "s2"]))
        _ = try await rig.library.album(id: "al-1")
        let vm = albumVM(rig)

        rig.transport.set("getAlbum", PageCacheJSON.failure)
        await vm.load()

        #expect(vm.songs.map(\.id) == ["s1", "s2"])
    }

    @Test("offline, the cache is not used: the downloaded copy stays the only source")
    func albumOfflineIgnoresTheCache() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(songs: ["s1", "s2"]))
        _ = try await rig.library.album(id: "al-1")
        rig.server.state.isOnline = false

        #expect(albumVM(rig).songs.isEmpty)
    }

    @Test("another server's page is not drawn")
    func albumOtherServerIsNotDrawn() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getAlbum", PageCacheJSON.album(songs: ["s1"]))
        _ = try await rig.library.album(id: "al-1")
        rig.server.state.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "Other", baseURL: "https://other.example.com", username: "u", isActive: true
        ))

        #expect(albumVM(rig).songs.isEmpty)
    }

    // MARK: Playlist

    @Test("a playlist revisit draws its rows before it has asked the server anything")
    func playlistRevisitDrawsFromTheCache() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getPlaylist", PageCacheJSON.playlist(songs: ["s1", "s2"]))
        _ = try await rig.library.playlist(id: "pl-1")
        let requestsBefore = rig.transport.count("getPlaylist")

        let vm = playlistVM(rig)

        #expect(vm.songs.map(\.id) == ["s1", "s2"])
        #expect(vm.name == "Mixtape")
        #expect(!vm.isLoading)
        #expect(rig.transport.count("getPlaylist") == requestsBefore)
    }

    @Test("a playlist revalidation replaces stale rows")
    func playlistRevalidationReplacesStaleContent() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getPlaylist", PageCacheJSON.playlist(songs: ["s1", "s2"]))
        _ = try await rig.library.playlist(id: "pl-1")
        let vm = playlistVM(rig)

        rig.transport.set("getPlaylist", PageCacheJSON.playlist(songs: ["s2", "s3", "s4"]))
        await vm.load()

        #expect(vm.songs.map(\.id) == ["s2", "s3", "s4"])
    }

    @Test("removing a track is what the next visit draws, with no stale row in between")
    func playlistEditIsWhatTheNextVisitDraws() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getPlaylist", PageCacheJSON.playlist(songs: ["s1", "s2", "s3"]))
        _ = try await rig.library.playlist(id: "pl-1")
        let first = playlistVM(rig)
        await first.load()

        await first.removeTrack(at: 0)
        // The server still answers with the old list, as a replica that has not caught up would.
        let revisit = playlistVM(rig)

        #expect(revisit.songs.map(\.id) == ["s2", "s3"])
    }

    @Test("deleting a playlist leaves nothing for the next visit to draw")
    func playlistDeleteLeavesNothingToDraw() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getPlaylist", PageCacheJSON.playlist(songs: ["s1", "s2"]))
        _ = try await rig.library.playlist(id: "pl-1")

        try await rig.playlists.deletePlaylist(id: "pl-1", purgeDownloads: false)

        #expect(playlistVM(rig).songs.isEmpty)
    }

    @Test("a playlist the server now reports empty is shown empty, and its old copy is gone")
    func playlistEmptiedElsewhere() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getPlaylist", PageCacheJSON.playlist(songs: ["s1", "s2"]))
        _ = try await rig.library.playlist(id: "pl-1")
        let vm = playlistVM(rig)

        rig.transport.set("getPlaylist", PageCacheJSON.playlist(songs: []))
        await vm.load()

        #expect(vm.songs.isEmpty)
        #expect(rig.library.cachedPlaylist(id: "pl-1", serverId: rig.serverId) == nil)
    }

    // MARK: Artist

    @Test("an artist revisit has its albums and biography on the first frame")
    func artistRevisitDrawsFromTheCache() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getArtist", PageCacheJSON.artist(albums: ["a1", "a2"]))
        rig.transport.set("getArtistInfo2", PageCacheJSON.artistInfo)
        _ = try await rig.library.artist(id: "ar-1")
        _ = try await rig.library.getArtistInfo(forArtistID: "ar-1", count: 20)

        let vm = artistVM(rig)

        #expect(vm.artist?.album?.map(\.id) == ["a1", "a2"])
        #expect(vm.biography == "A bio")
        #expect(!vm.isLoadingArtistInfo)
    }

    @Test("an artist revalidation replaces a stale discography")
    func artistRevalidationReplaces() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getArtist", PageCacheJSON.artist(albums: ["a1"]))
        _ = try await rig.library.artist(id: "ar-1")
        let vm = artistVM(rig)

        rig.transport.set("getArtist", PageCacheJSON.artist(albums: ["a1", "a2"]))
        await vm.load()

        #expect(vm.artist?.album?.map(\.id) == ["a1", "a2"])
    }

    @Test("the artist page asks for its sections together, not one after the other")
    func artistSectionsLoadInParallel() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getArtist", PageCacheJSON.artist(albums: ["a1"]))
        rig.transport.set("getArtistInfo2", PageCacheJSON.artistInfo)
        rig.transport.set("getTopSongs", Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","topSongs":{}}}"#.utf8))
        rig.transport.set("getStarred2", PageCacheJSON.starred(songs: []))
        // The discography cannot answer until the biography has been asked for. Run in order, the
        // biography is only asked for after the discography answers, and this never finishes.
        rig.transport.hold("getArtist", until: "getArtistInfo2")
        let vm = artistVM(rig)

        await vm.loadAll(includeTopAndLikedSongs: true)

        #expect(vm.artist?.album?.count == 1)
        #expect(vm.biography == "A bio")
        #expect(rig.transport.count("getTopSongs") == 1)
        #expect(rig.transport.count("getStarred2") == 1)
        #expect(!vm.isLoadingTopSongs && !vm.isLoadingLikedSongs && !vm.isLoadingArtistInfo)
    }

    @Test("offline, the artist page asks the server for nothing")
    func artistOfflineAsksNothing() async throws {
        let rig = try PageCacheRig(isOnline: false)
        let vm = artistVM(rig)

        await vm.loadAll(includeTopAndLikedSongs: true)

        #expect(rig.transport.requests.isEmpty)
    }

    // MARK: Best of

    @Test("the best-of page draws from the cached starred list and a star drops it")
    func bestOfSeedsFromStarred() async throws {
        let rig = try PageCacheRig()
        rig.transport.set("getStarred2", PageCacheJSON.starred(songs: ["s1", "s2"]))
        _ = try await rig.library.getStarred2()

        let vm = ArtistBestOfViewModel(
            artistId: "ar-1", artistName: "Artist", libraryService: rig.library,
            downloadService: rig.downloads, serverState: rig.server.state
        )
        #expect(vm.songs.map(\.id).sorted() == ["s1", "s2"])

        try await rig.library.star(songIds: ["s3"], albumIds: [], artistIds: [])
        #expect(rig.library.cachedStarred2(serverId: rig.serverId) == nil)
    }
}

@Suite("ViewModelHolder")
@MainActor
struct ViewModelHolderTests {
    private final class Model {}

    @Test("builds once and hands back the same instance")
    func buildsOnce() {
        let holder = ViewModelHolder<Model>()
        var builds = 0
        let first = holder.resolve { builds += 1; return Model() }
        let second = holder.resolve { builds += 1; return Model() }
        #expect(first === second)
        #expect(builds == 1)
    }

    @Test("stays empty, and tries again later, while there is nothing to build from")
    func staysEmptyUntilItCanBuild() {
        let holder = ViewModelHolder<Model>()
        #expect(holder.resolve { nil } == nil)
        #expect(holder.resolve { Model() } != nil)
    }
}
