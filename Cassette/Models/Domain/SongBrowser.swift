// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// What the Songs column browser has picked: a genre, then an artist within it, then an album
/// of that artist. Each nil means "All". Picking higher up clears what is below.
nonisolated struct SongBrowserSelection: Hashable, Sendable {
    /// The genre, lowercased (genres are matched case-insensitively).
    var genre: String?
    /// The artist's id, or `name:<artist>` for a song without one.
    var artist: String?
    var album: String?

    static let all = SongBrowserSelection()

    var isAll: Bool { genre == nil && artist == nil && album == nil }

    func picking(genre: String?) -> SongBrowserSelection {
        SongBrowserSelection(genre: genre, artist: nil, album: nil)
    }

    func picking(artist: String?) -> SongBrowserSelection {
        SongBrowserSelection(genre: genre, artist: artist, album: nil)
    }

    func picking(album: String?) -> SongBrowserSelection {
        SongBrowserSelection(genre: genre, artist: artist, album: album)
    }
}

/// One line of a browser column.
nonisolated struct SongBrowserEntry: Hashable, Sendable, Identifiable {
    let id: String
    let name: String
    let count: Int
}

/// The three columns' contents for a selection, plus which rows of the table it keeps.
/// Everything comes from the song list already loaded: no requests, so it follows every click.
nonisolated struct SongBrowserColumns: Sendable, Equatable {
    var genres: [SongBrowserEntry] = []
    var artists: [SongBrowserEntry] = []
    var albums: [SongBrowserEntry] = []
    /// Positions in the full list that the selection keeps, in order.
    var keptRows: [Int] = []
    var totalSongs = 0

    static let empty = SongBrowserColumns()

    static func artistKey(_ song: DisplayableSong) -> String {
        song.artistId ?? "name:\(song.artist ?? "")"
    }

    /// Builds the columns for `selection` over `songs` (with their `columns` values, aligned).
    /// Pure, so callers run it off the main actor; ~10k songs take a few milliseconds.
    static func make(
        songs: [DisplayableSong],
        columns: [SongColumnValues],
        selection: SongBrowserSelection
    ) -> SongBrowserColumns {
        var result = SongBrowserColumns()
        result.totalSongs = songs.count
        /// Keyed case-insensitively ("Jazz" and "jazz" are one genre), named by the first spelling met.
        var genreCounts: [String: (name: String, count: Int)] = [:]
        var artistCounts: [String: (name: String, count: Int)] = [:]
        var albumCounts: [String: (name: String, count: Int)] = [:]
        var kept: [Int] = []

        for index in songs.indices {
            let song = songs[index]
            let genres = columns.indices.contains(index) ? columns[index].genres : []
            let genreKeys = genres.map { $0.lowercased() }
            for (key, name) in zip(genreKeys, genres) { genreCounts[key, default: (name, 0)].count += 1 }

            if let genre = selection.genre, !genreKeys.contains(genre) { continue }
            let artist = artistKey(song)
            let artistName = song.artist ?? ""
            artistCounts[artist, default: (artistName, 0)].count += 1

            if let picked = selection.artist, picked != artist { continue }
            if let albumId = song.albumId {
                albumCounts[albumId, default: (song.albumName ?? "", 0)].count += 1
            }

            if let picked = selection.album, picked != song.albumId { continue }
            kept.append(index)
        }

        func sortedEntries(_ pairs: [(id: String, name: String, count: Int)]) -> [SongBrowserEntry] {
            pairs
                .map { SongBrowserEntry(id: $0.id, name: $0.name, count: $0.count) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        result.genres = sortedEntries(genreCounts.map { ($0.key, $0.value.name, $0.value.count) })
        result.artists = sortedEntries(artistCounts.map { ($0.key, $0.value.name, $0.value.count) })
        result.albums = sortedEntries(albumCounts.map { ($0.key, $0.value.name, $0.value.count) })
        result.keptRows = kept
        return result
    }
}
