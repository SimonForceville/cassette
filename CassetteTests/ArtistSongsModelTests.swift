// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

// MARK: - Stubs

/// Serves albums by id; `failing` ones throw. Everything else is inert.
@MainActor
private final class ASLibraryStub: LibraryServiceProtocol {
    var albums: [String: AlbumID3] = [:]
    var failing: Set<String> = []
    private(set) var albumCalls: [String] = []
    private(set) var ratings: [String: Int] = [:]

    func album(id: String) async throws -> AlbumID3 {
        albumCalls.append(id)
        if failing.contains(id) { throw URLError(.notConnectedToInternet) }
        guard let album = albums[id] else { throw URLError(.fileDoesNotExist) }
        return album
    }
    func setRating(songId: String, rating: Int) async throws { ratings[songId] = rating }
    func artists() async throws -> [ArtistIndex] { throw URLError(.unknown) }
    func artist(id: String) async throws -> ArtistID3 { throw URLError(.unknown) }
    func fetchAllTracks(forArtistID artistID: String) async throws -> [DisplayableSong] { throw URLError(.unknown) }
    func playlists() async throws -> [Playlist] { throw URLError(.unknown) }
    func playlist(id: String) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    func search(_ query: String) async throws -> SearchResult3 { throw URLError(.unknown) }
    func coverArtURL(id: String, size: Int?) async -> URL? { nil }
    func streamURL(songId: String) async -> URL? { nil }
    func star(songIds: [String], albumIds: [String], artistIds: [String]) async throws { throw URLError(.unknown) }
    func unstar(songIds: [String], albumIds: [String], artistIds: [String]) async throws { throw URLError(.unknown) }
    func getStarred2() async throws -> Starred2 { throw URLError(.unknown) }
    func recentlyAddedAlbums(size: Int) async throws -> [AlbumID3] { throw URLError(.unknown) }
    func allAlbums() async throws -> [AlbumID3] { throw URLError(.unknown) }
    func allSongs(offset: Int, count: Int) async throws -> [Song] { [] }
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
private final class ASDownloadStub: DownloadServiceProtocol {
    var albumData: LocalAlbumData? = nil

    let progressStream: AsyncStream<[DownloadProgress]> = AsyncStream { $0.finish() }
    func localAlbumData(albumId: String, serverId: UUID) async -> LocalAlbumData? { albumData }
    func downloadedURL(forSongId songId: String, serverId: UUID) async -> URL? { nil }
    func isDownloaded(songId: String, serverId: UUID) async -> Bool { false }
    func downloadedSongIds(serverId: UUID) async -> Set<String> { [] }
    func localCoverArtURL(forId coverArtId: String) async -> URL? { nil }
    func persistCover(_ data: Data, forId coverArtId: String) async {}
    func removeCover(forId coverArtId: String) async {}
    func clearStreamingCovers() async -> Int { 0 }
    func healMissingCovers(referencedIds: Set<String>) async -> Int { 0 }
    func garbageCollectOrphanedCovers(referencedIds: Set<String>) async -> Int { 0 }
    func localPlaylistData(playlistId: String, serverId: UUID) async -> LocalPlaylistData? { nil }
    func localArtistData(artistId: String, artistName: String?, serverId: UUID) async -> LocalArtistData? { nil }
    func backfillPlaylistSongIds(playlistId: String, serverId: UUID, orderedSongIds: [String]) async {}
    func download(song: Song, serverId: UUID) async throws { throw URLError(.unknown) }
    func download(album: AlbumID3, serverId: UUID) async throws { throw URLError(.unknown) }
    func download(playlist: PlaylistWithSongs, serverId: UUID) async throws { throw URLError(.unknown) }
    func isDownloading(songId: String, serverId: UUID) async -> Bool { false }
    func isDownloadingAlbum(_ albumId: String) async -> Bool { false }
    func isDownloadingPlaylist(_ playlistId: String) async -> Bool { false }
    func cancelDownload(songId: String, serverId: UUID) async {}
    func remove(songId: String, serverId: UUID) async throws { throw URLError(.unknown) }
    func remove(albumId: String, serverId: UUID) async throws { throw URLError(.unknown) }
    func remove(playlistId: String, serverId: UUID) async throws { throw URLError(.unknown) }
}

// MARK: - Tests

@Suite("Artist page: Songs")
@MainActor
struct ArtistSongsModelTests {
    private func album(_ id: String, _ name: String, _ songs: [Song]) -> AlbumID3 {
        AlbumID3(id: id, name: name, songCount: songs.count, duration: 0, song: songs)
    }

    private func song(_ id: String, _ title: String, album: String, albumId: String, track: Int) -> Song {
        Song(id: id, title: title, album: album, artist: "Artist", track: track, albumId: albumId)
    }

    private func makeModel() -> (ArtistSongsModel, ASLibraryStub) {
        let state = ServerState()
        state.isOnline = true
        state.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "S", baseURL: "https://s.example.com", username: "u", isActive: true
        ))
        let library = ASLibraryStub()
        library.albums = [
            "a1": album("a1", "Second Album", [
                song("s1", "Zebra", album: "Second Album", albumId: "a1", track: 1),
                song("s2", "apple", album: "Second Album", albumId: "a1", track: 2),
            ]),
            "a2": album("a2", "First Album", [
                song("s3", "Mango", album: "First Album", albumId: "a2", track: 1),
                song("s1", "Zebra", album: "First Album", albumId: "a2", track: 2),
            ]),
        ]
        let model = ArtistSongsModel(
            libraryService: library,
            downloadService: ASDownloadStub(),
            toastService: ToastService(),
            serverState: state
        )
        return (model, library)
    }

    private var discography: [AlbumID3] {
        [AlbumID3(id: "a1", name: "Second Album", songCount: 2, duration: 0),
         AlbumID3(id: "a2", name: "First Album", songCount: 2, duration: 0)]
    }

    @Test func everyAlbumsSongsInOneListByTitleOnceEach() async {
        let (model, library) = makeModel()
        await model.load(albums: discography, offlineSongs: nil, sort: .title)
        #expect(Set(library.albumCalls) == ["a1", "a2"])
        #expect(model.songs.map(\.title) == ["apple", "Mango", "Zebra"])
        #expect(model.columns.map(\.album) == ["Second Album", "First Album", "Second Album"])
        #expect(model.hasLoaded && !model.isLoading && model.error == nil)
    }

    @Test func theTableHeaderReordersWithoutRefetching() async {
        let (model, library) = makeModel()
        await model.load(albums: discography, offlineSongs: nil, sort: .title)
        model.changeSort(SongTableSort(key: .album, ascending: true))
        #expect(model.songs.map(\.id) == ["s3", "s1", "s2"])
        model.changeSort(SongTableSort(key: .title, ascending: false))
        #expect(model.songs.map(\.title) == ["Zebra", "Mango", "apple"])
        #expect(library.albumCalls.count == 2)
    }

    @Test func theSameDiscographyIsReadOnceUnlessForced() async {
        let (model, library) = makeModel()
        await model.load(albums: discography, offlineSongs: nil, sort: .title)
        await model.load(albums: discography, offlineSongs: nil, sort: .title)
        #expect(library.albumCalls.count == 2)
        await model.load(albums: discography, offlineSongs: nil, sort: .title, force: true)
        #expect(library.albumCalls.count == 4)
    }

    @Test func oneFailingAlbumLeavesTheOthersAndAllFailingSaysSo() async {
        let (model, library) = makeModel()
        library.failing = ["a2"]
        await model.load(albums: discography, offlineSongs: nil, sort: .title)
        #expect(model.songs.map(\.title) == ["apple", "Zebra"] && model.error == nil)

        let (empty, emptyLibrary) = makeModel()
        emptyLibrary.failing = ["a1", "a2"]
        await empty.load(albums: discography, offlineSongs: nil, sort: .title)
        #expect(empty.songs.isEmpty && empty.error != nil && empty.hasLoaded)
    }

    @Test func offlineTheDownloadedSongsAreTheList() async {
        let (model, library) = makeModel()
        let downloaded = DisplayableSong(from: Song(id: "s9", title: "Kept", album: "First Album", albumId: "a2"), isDownloaded: true)
        await model.load(albums: discography, offlineSongs: [downloaded], sort: .title)
        #expect(model.songs.map(\.id) == ["s9"] && library.albumCalls.isEmpty)
        // Back online, the same albums are read from the server.
        await model.load(albums: discography, offlineSongs: nil, sort: .title)
        #expect(library.albumCalls.count == 2 && model.songs.count == 3)
    }

    @Test func aRatingShowsAtOnceAndReachesTheServer() async {
        let (model, library) = makeModel()
        await model.load(albums: discography, offlineSongs: nil, sort: .title)
        await model.setRating(4, at: 1)
        #expect(model.columns[1].rating == 4 && library.ratings == ["s3": 4])
    }
}
