// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// What a search shows: one list per section.
nonisolated struct LibrarySearchResults: Sendable {
    var artists: [ArtistID3] = []
    var albums: [AlbumID3] = []
    var songs: [Song] = []

    init(artists: [ArtistID3] = [], albums: [AlbumID3] = [], songs: [Song] = []) {
        self.artists = artists
        self.albums = albums
        self.songs = songs
    }

    init(_ result: SearchResult3) {
        self.init(artists: result.artist ?? [], albums: result.album ?? [], songs: result.song ?? [])
    }

    /// Artists with an album of their own. One that only appears on other people's tracks has an
    /// empty page, so it is not offered.
    var visibleArtists: [ArtistID3] { artists.filter { ($0.albumCount ?? 0) > 0 } }

    var isEmpty: Bool { visibleArtists.isEmpty && albums.isEmpty && songs.isEmpty }
}

/// The library's songs, albums and artists, searchable with typos (see `FuzzySearch.swift`).
///
/// Built from the whole-library song list the Songs screen already keeps, so it costs no request
/// of its own. Albums and artists are derived from the songs: they are what the server would
/// list, minus what only it knows (an artist's album count is counted from the songs).
nonisolated struct LibrarySearchIndex: Sendable {
    static let artistLimit = 20
    static let albumLimit = 20
    static let songLimit = 30

    /// What a result only the server found is ranked as: below a clean match found here, above a
    /// misspelt one. The server matched it on something this index does not hold (a sort name,
    /// an album artist).
    private static let serverOnlyScore: Float = 0.75

    let songs: [Song]
    let albums: [AlbumID3]
    let artists: [ArtistID3]
    private let songIndex: FuzzyIndex
    private let albumIndex: FuzzyIndex
    private let artistIndex: FuzzyIndex

    init(songs: [Song]) {
        self.songs = songs
        let albums = Self.albums(from: songs)
        let artists = Self.artists(from: songs)
        self.albums = albums
        self.artists = artists
        songIndex = FuzzyIndex(documents: songs.map(Self.fields(for:)))
        albumIndex = FuzzyIndex(documents: albums.map(Self.fields(for:)))
        artistIndex = FuzzyIndex(documents: artists.map(Self.fields(for:)))
    }

    // MARK: - Searching

    /// The best matches for `query` in this index alone.
    func search(_ query: String) -> LibrarySearchResults {
        Self.merged(query: query, index: self, server: LibrarySearchResults())
    }

    /// The server's answer and this index's, as one ranked list per section.
    ///
    /// Both are scored the same way, so a track the server found and the index does not hold yet
    /// (added a minute ago) ranks where it deserves. When both hold an item the server's copy is
    /// shown: it is the fresher one. With no index the server's answer is returned as it came.
    static func merged(query text: String, index: LibrarySearchIndex?, server: LibrarySearchResults) -> LibrarySearchResults {
        let query = FuzzyQuery(text)
        guard let index, !query.isEmpty else { return server }
        return LibrarySearchResults(
            artists: rank(
                query: query, local: index.artists, in: index.artistIndex,
                server: server.artists, serverIndex: FuzzyIndex(documents: server.artists.map(fields(for:))),
                limit: artistLimit
            ) { lhs, rhs in
                let lhsAlbums = lhs.albumCount ?? 0, rhsAlbums = rhs.albumCount ?? 0
                if lhsAlbums != rhsAlbums { return lhsAlbums > rhsAlbums }
                return (lhs.name, lhs.id) < (rhs.name, rhs.id)
            },
            albums: rank(
                query: query, local: index.albums, in: index.albumIndex,
                server: server.albums, serverIndex: FuzzyIndex(documents: server.albums.map(fields(for:))),
                limit: albumLimit
            ) { lhs, rhs in
                (lhs.name, lhs.id) < (rhs.name, rhs.id)
            },
            songs: rank(
                query: query, local: index.songs, in: index.songIndex,
                server: server.songs, serverIndex: FuzzyIndex(documents: server.songs.map(fields(for:))),
                limit: songLimit
            ) { lhs, rhs in
                // Among equals (every song of the artist typed), the ones played most come first.
                let lhsPlays = lhs.playCount ?? 0, rhsPlays = rhs.playCount ?? 0
                if lhsPlays != rhsPlays { return lhsPlays > rhsPlays }
                return (lhs.title, lhs.id) < (rhs.title, rhs.id)
            }
        )
    }

    private static func rank<Item: Identifiable>(
        query: FuzzyQuery,
        local: [Item], in localIndex: FuzzyIndex,
        server: [Item], serverIndex: FuzzyIndex,
        limit: Int,
        tieBreak: (Item, Item) -> Bool
    ) -> [Item] where Item.ID == String {
        // Scores in thousandths, so equal matches really tie and the tie-break decides.
        func points(_ score: Float) -> Int { Int((score * 1000).rounded()) }

        // A one-letter query matches half the library. Only the hits that can still make the
        // list are ordered by name: comparing numbers is cheap, comparing titles is not.
        var hits = localIndex.search(query).map { (document: $0.document, points: points($0.score)) }
        if hits.count > limit {
            let cutoff = hits.map(\.points).sorted(by: >)[limit - 1]
            hits.removeAll { $0.points < cutoff }
        }

        var entries: [String: (item: Item, points: Int, isFromServer: Bool)] = [:]
        for hit in hits {
            let item = local[hit.document]
            entries[item.id] = (item, hit.points, false)
        }
        var serverPoints = [Int](repeating: points(serverOnlyScore), count: server.count)
        for hit in serverIndex.search(query) { serverPoints[hit.document] = points(hit.score) }
        for (position, item) in server.enumerated() where entries[item.id]?.isFromServer != true {
            entries[item.id] = (item, max(entries[item.id]?.points ?? 0, serverPoints[position]), true)
        }
        let ordered = entries.values.sorted { lhs, rhs in
            if lhs.points != rhs.points { return lhs.points > rhs.points }
            return tieBreak(lhs.item, rhs.item)
        }
        return ordered.prefix(limit).map(\.item)
    }

    // MARK: - Fields

    private static func fields(for song: Song) -> [(text: String?, weight: Float)] {
        [(song.title, 1), (song.displayArtist ?? song.artist, 0.95), (song.album, 0.85)]
    }

    private static func fields(for album: AlbumID3) -> [(text: String?, weight: Float)] {
        [(album.name, 1), (album.displayArtist ?? album.artist, 0.9)]
    }

    private static func fields(for artist: ArtistID3) -> [(text: String?, weight: Float)] {
        [(artist.name, 1)]
    }

    // MARK: - Deriving albums and artists

    private static func albums(from songs: [Song]) -> [AlbumID3] {
        struct Draft {
            var first: Song
            var songCount = 0
            var duration = 0
        }
        var order: [String] = []
        var drafts: [String: Draft] = [:]
        for song in songs {
            guard let albumId = song.albumId, let name = song.album, !name.isEmpty else { continue }
            if drafts[albumId] == nil {
                drafts[albumId] = Draft(first: song)
                order.append(albumId)
            }
            drafts[albumId]?.songCount += 1
            drafts[albumId]?.duration += song.duration ?? 0
        }
        return order.compactMap { albumId in
            guard let draft = drafts[albumId] else { return nil }
            let song = draft.first
            let albumArtist = song.albumArtists?.first
            return AlbumID3(
                id: albumId,
                name: song.album ?? albumId,
                songCount: draft.songCount,
                duration: draft.duration,
                artist: song.displayAlbumArtist ?? albumArtist?.name ?? song.artist,
                artistId: albumArtist?.id ?? song.artistId,
                coverArt: song.coverArt,
                year: song.year
            )
        }
    }

    /// Artists who have an album: the album artists where the server names them, else the track
    /// artist. `albumCount` is the number of albums seen under each.
    private static func artists(from songs: [Song]) -> [ArtistID3] {
        var order: [String] = []
        var names: [String: String] = [:]
        var albumIds: [String: Set<String>] = [:]
        for song in songs {
            guard let albumId = song.albumId else { continue }
            var credited: [(id: String, name: String)] = (song.albumArtists ?? []).map { ($0.id, $0.name) }
            if credited.isEmpty, let id = song.artistId, let name = song.artist { credited = [(id, name)] }
            for artist in credited where !artist.name.isEmpty {
                if names[artist.id] == nil {
                    names[artist.id] = artist.name
                    order.append(artist.id)
                }
                albumIds[artist.id, default: []].insert(albumId)
            }
        }
        return order.map { id in
            ArtistID3(id: id, name: names[id] ?? id, albumCount: albumIds[id]?.count ?? 0)
        }
    }
}
