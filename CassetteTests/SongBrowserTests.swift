// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

@Suite("Songs column browser")
struct SongBrowserTests {
    private let raw: [Song] = [
        Song(id: "1", title: "A", album: "Kind of Blue", artist: "Miles Davis", albumId: "kob", artistId: "md", genres: [ItemGenre(name: "Jazz")]),
        Song(id: "2", title: "B", album: "Bitches Brew", artist: "Miles Davis", albumId: "bb", artistId: "md", genres: [ItemGenre(name: "Jazz"), ItemGenre(name: "Fusion")]),
        Song(id: "3", title: "C", album: "Head Hunters", artist: "Herbie Hancock", albumId: "hh", artistId: "hh-a", genres: [ItemGenre(name: "Fusion")]),
        Song(id: "4", title: "D", album: "Loose", artist: "Nobody", genre: "Pop", albumId: "lo"),
    ]

    private func make(_ selection: SongBrowserSelection) -> SongBrowserColumns {
        let display = SongsDisplay.make(from: raw, sort: .title)
        return SongBrowserColumns.make(songs: display.songs, columns: display.columns, selection: selection)
    }

    @Test func allShowsEveryGenreArtistAndAlbum() {
        let c = make(.all)
        #expect(c.genres.map(\.name) == ["Fusion", "Jazz", "Pop"])
        #expect(c.genres.map(\.count) == [2, 2, 1])
        #expect(c.artists.map(\.name) == ["Herbie Hancock", "Miles Davis", "Nobody"])
        #expect(c.albums.count == 4)
        #expect(c.keptRows.count == 4)
    }

    @Test func aGenreNarrowsArtistsAlbumsAndRows() {
        let c = make(SongBrowserSelection.all.picking(genre: "fusion"))
        #expect(c.genres.count == 3) // the genre column itself is never narrowed
        #expect(c.artists.map(\.name) == ["Herbie Hancock", "Miles Davis"])
        #expect(c.albums.map(\.name) == ["Bitches Brew", "Head Hunters"])
        #expect(c.keptRows.count == 2)
    }

    @Test func artistThenAlbumNarrowFurther() {
        let byArtist = SongBrowserSelection.all.picking(genre: "jazz").picking(artist: "md")
        let c = make(byArtist)
        #expect(c.albums.map(\.name) == ["Bitches Brew", "Kind of Blue"])
        #expect(c.keptRows.count == 2)
        let byAlbum = make(byArtist.picking(album: "kob"))
        #expect(byAlbum.keptRows.count == 1)
    }

    @Test func pickingHigherUpClearsWhatIsBelow() {
        let deep = SongBrowserSelection(genre: "Jazz", artist: "md", album: "kob")
        #expect(deep.picking(genre: "Pop") == SongBrowserSelection(genre: "Pop"))
        #expect(deep.picking(artist: nil) == SongBrowserSelection(genre: "Jazz"))
    }

    @Test func genresDifferingOnlyInCaseAreOne() {
        let songs = raw + [Song(id: "5", title: "E", genre: "jazz")]
        let display = SongsDisplay.make(from: songs, sort: .title)
        let c = SongBrowserColumns.make(songs: display.songs, columns: display.columns, selection: .all.picking(genre: "jazz"))
        #expect(c.genres.filter { $0.id == "jazz" }.map(\.count) == [3])
        #expect(c.keptRows.count == 3)
    }

    @Test func songsWithoutArtistIdAreGroupedByName() {
        let c = make(.all)
        #expect(c.artists.contains { $0.id == "name:Nobody" })
    }
}
