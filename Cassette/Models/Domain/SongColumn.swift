// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// The optional columns of the Songs table (macOS). Title and artist are always there; these are
/// what the header's context menu turns on and off. Every value comes from the server (Navidrome):
/// the table only shows it, and only the rating can be changed from here.
nonisolated enum SongColumn: String, CaseIterable, Sendable, Identifiable {
    case album, genre, year, rating, plays, lastPlayed, added, bpm, mood, energy, valence, format

    var id: String { rawValue }

    var label: String {
        switch self {
        case .album: return String(localized: "Album")
        case .genre: return String(localized: "Genre")
        case .year: return String(localized: "Year")
        case .rating: return String(localized: "Rating")
        case .plays: return String(localized: "Plays")
        case .lastPlayed: return String(localized: "Last Played")
        case .added: return String(localized: "Added")
        case .bpm: return String(localized: "BPM")
        case .mood: return String(localized: "Mood")
        case .energy: return String(localized: "Energy")
        case .valence: return String(localized: "Valence")
        case .format: return String(localized: "Format")
        }
    }

    /// Fixed widths keep every row's cells under the header without measuring anything.
    var width: CGFloat {
        switch self {
        case .album: return 170
        case .genre: return 110
        case .year: return 40
        case .rating: return 66
        case .plays: return 40
        case .lastPlayed, .added: return 78
        case .bpm: return 36
        case .mood: return 130
        case .energy, .valence: return 52
        case .format: return 84
        }
    }

    /// Numbers line up on the right, text on the left.
    var isNumeric: Bool {
        switch self {
        case .year, .plays, .bpm: return true
        default: return false
        }
    }

    var sortKey: SongSortKey {
        switch self {
        case .album: return .album
        case .genre: return .genre
        case .year: return .year
        case .rating: return .rating
        case .plays: return .plays
        case .lastPlayed: return .lastPlayed
        case .added: return .added
        case .bpm: return .bpm
        case .mood: return .mood
        case .energy: return .energy
        case .valence: return .valence
        case .format: return .format
        }
    }

    static let defaultVisible: [SongColumn] = [.album, .rating, .plays, .added]

    /// Visible columns as stored in user defaults: raw values, comma-separated, in table order.
    /// Unknown names (a column removed in a later version) are skipped.
    static func decode(_ stored: String) -> [SongColumn] {
        let names = Set(stored.split(separator: ",").map(String.init))
        return allCases.filter { names.contains($0.rawValue) }
    }

    static func encode(_ columns: [SongColumn]) -> String {
        columns.map(\.rawValue).joined(separator: ",")
    }
}

/// What the Songs table can be ordered by: the two fixed columns plus every optional one.
nonisolated enum SongSortKey: String, CaseIterable, Sendable {
    case title, artist, album, genre, year, rating, plays, lastPlayed, added, bpm, mood, energy, valence, format

    /// The direction a first click on the header picks: A to Z for text, highest or newest first
    /// for numbers and dates.
    var defaultAscending: Bool {
        switch self {
        case .title, .artist, .album, .genre, .mood: return true
        default: return false
        }
    }
}

/// An ordering of the Songs table: a key and a direction. Stored in user defaults as
/// "key:asc" / "key:desc".
nonisolated struct SongTableSort: Hashable, Sendable, RawRepresentable {
    var key: SongSortKey
    var ascending: Bool

    init(key: SongSortKey, ascending: Bool) {
        self.key = key
        self.ascending = ascending
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: ":")
        guard parts.count == 2, let key = SongSortKey(rawValue: String(parts[0])) else { return nil }
        self.init(key: key, ascending: parts[1] == "asc")
    }

    var rawValue: String { "\(key.rawValue):\(ascending ? "asc" : "desc")" }

    // The four orderings the sort menu has always offered.
    static let title = SongTableSort(key: .title, ascending: true)
    static let artist = SongTableSort(key: .artist, ascending: true)
    static let recentlyAdded = SongTableSort(key: .added, ascending: false)
    static let releaseDate = SongTableSort(key: .year, ascending: false)

    init(_ sort: SongSort) {
        switch sort {
        case .title: self = .title
        case .artist: self = .artist
        case .recentlyAdded: self = .recentlyAdded
        case .releaseDate: self = .releaseDate
        }
    }

    /// The sort-menu entry this ordering is, if it is one of the four.
    var menuSort: SongSort? {
        switch self {
        case .title: return .title
        case .artist: return .artist
        case .recentlyAdded: return .recentlyAdded
        case .releaseDate: return .releaseDate
        default: return nil
        }
    }

    /// What a click on `key`'s header does: flip the direction if it is already the ordering,
    /// else order by it in its natural direction.
    func toggled(to key: SongSortKey) -> SongTableSort {
        key == self.key
            ? SongTableSort(key: key, ascending: !ascending)
            : SongTableSort(key: key, ascending: key.defaultAscending)
    }

    /// Each song's position in title order (`SongSort.title`: sortName, then title). The one
    /// expensive step of any ordering — a locale-aware compare per pair — so callers compute it
    /// once per library copy and pass it to `order`.
    static func titleRanks(_ songs: [Song]) -> [Int] {
        let keys = songs.map { $0.sortName ?? $0.title }
        let order = keys.indices.sorted { keys[$0].localizedStandardCompare(keys[$1]) == .orderedAscending }
        var ranks = [Int](repeating: 0, count: songs.count)
        for (rank, index) in order.enumerated() { ranks[index] = rank }
        return ranks
    }

    /// Positions of `songs` in this ordering. Songs missing the value sort last in either
    /// direction; ties fall back to title order. Text columns are ranked over their distinct
    /// values first, so the sort itself compares integers only.
    func order(_ songs: [Song], values: [SongColumnValues], titleRanks: [Int]) -> [Int] {
        let asc = ascending
        let indices = Array(songs.indices)
        /// Rank of each distinct non-empty string, locale-aware; empty strings get nil.
        func textRanks(_ strings: [String]) -> [Int?] {
            let distinct = Array(Set(strings.filter { !$0.isEmpty }))
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let rank = Dictionary(uniqueKeysWithValues: distinct.enumerated().map { ($1, $0) })
            return strings.map { rank[$0] }
        }
        /// Sorts by `primary` (nil last, either direction), then `secondary` ascending, then title.
        func sort(_ primary: [Double?], secondary: [Double]? = nil) -> [Int] {
            indices.sorted { a, b in
                switch (primary[a], primary[b]) {
                case (nil, nil): break
                case (nil, _): return false
                case (_, nil): return true
                case let (x?, y?): if x != y { return (x < y) == asc }
                }
                if let secondary, secondary[a] != secondary[b] { return secondary[a] < secondary[b] }
                return titleRanks[a] < titleRanks[b]
            }
        }
        func numbers(_ f: (SongColumnValues) -> Int?) -> [Double?] { values.map { f($0).map(Double.init) } }
        func positive(_ f: (SongColumnValues) -> Int) -> [Double?] { values.map { let v = f($0); return v > 0 ? Double(v) : nil } }
        func ranked(_ strings: [String]) -> [Double?] { textRanks(strings).map { $0.map(Double.init) } }

        switch key {
        case .title:
            return indices.sorted { asc ? titleRanks[$0] < titleRanks[$1] : titleRanks[$0] > titleRanks[$1] }
        case .artist:
            // Artist then title, the whole order flipped for descending (as the menu always did).
            let artist = textRanks(songs.map { $0.artist ?? "" }).map { $0 ?? -1 }
            return indices.sorted { a, b in
                let ka = (artist[a], titleRanks[a]), kb = (artist[b], titleRanks[b])
                return asc ? ka < kb : ka > kb
            }
        case .album:
            // Within an album, disc and track order (always first to last). Albums sharing a
            // name are kept apart by id.
            let names = textRanks(values.map(\.albumSortKey))
            let ids = textRanks(songs.map { $0.albumId ?? "" })
            let primary: [Double?] = indices.map { i in
                names[i].map { Double($0) * 1_000_000 + Double(ids[i] ?? 0) }
            }
            let tracks = songs.map { Double(($0.discNumber ?? 1) * 10_000 + ($0.track ?? 0)) }
            return sort(primary, secondary: tracks)
        case .genre: return sort(ranked(values.map(\.genre)))
        case .mood: return sort(ranked(values.map(\.mood)))
        case .year: return sort(numbers(\.year))
        case .rating: return sort(positive(\.rating))
        case .plays: return sort(positive(\.plays))
        case .lastPlayed: return sort(values.map { $0.lastPlayed?.timeIntervalSince1970 })
        case .added: return sort(values.map { $0.added?.timeIntervalSince1970 })
        case .bpm: return sort(numbers(\.bpm))
        case .energy: return sort(numbers(\.energy.rank))
        case .valence: return sort(numbers(\.valence.rank))
        case .format: return sort(positive(\.quality))
        }
    }
}

/// A low / mid / high bucket from a prefixed mood tag ("energy:high"), as the library's analysis
/// writes them.
nonisolated enum SongLevel: String, Sendable, Hashable {
    case none, low, mid, high

    var rank: Int? {
        switch self {
        case .none: return nil
        case .low: return 1
        case .mid: return 2
        case .high: return 3
        }
    }

    var label: String {
        switch self {
        case .none: return ""
        case .low: return String(localized: "Low")
        case .mid: return String(localized: "Mid")
        case .high: return String(localized: "High")
        }
    }
}

/// One song's optional-column values, worked out once when the list is built (off the main actor)
/// so a row only formats what it shows.
nonisolated struct SongColumnValues: Hashable, Sendable {
    /// 0 = unrated, else 1...5. The only value the table edits.
    var rating: Int
    let plays: Int
    let lastPlayed: Date?
    let added: Date?
    let year: Int?
    let bpm: Int?
    let album: String
    /// `album` for sorting: Navidrome's "[Unknown Album]" placeholder counts as missing, so it
    /// sorts last instead of first.
    var albumSortKey: String { album.hasPrefix("[Unknown") ? "" : album }
    let genre: String
    /// Every genre of the song, for the column browser (`genre` is these, joined).
    let genres: [String]
    /// Plain mood tags, comma-separated; the prefixed energy/valence buckets are split out.
    let mood: String
    let energy: SongLevel
    let valence: SongLevel
    /// "FLAC 24/96", "MP3 320".
    let format: String
    /// Sort weight for `format`: kbps for lossy, bit depth x kHz for lossless.
    let quality: Int

    static let empty = SongColumnValues(song: nil)

    init(song: Song?, ratingOverride: Int? = nil) {
        rating = ratingOverride ?? song?.userRating ?? 0
        plays = song?.playCount ?? 0
        lastPlayed = song?.played
        added = song?.created
        year = (song?.year).flatMap { $0 > 0 ? $0 : nil }
        bpm = (song?.bpm).flatMap { $0 > 0 ? $0 : nil }
        album = song?.album ?? ""
        let tagged = song?.genres?.map(\.name).filter { !$0.isEmpty } ?? []
        let genres = tagged.isEmpty ? [song?.genre ?? ""].filter { !$0.isEmpty } : tagged
        self.genres = genres
        genre = genres.joined(separator: ", ")

        var plain: [String] = []
        var energy = SongLevel.none
        var valence = SongLevel.none
        for tag in song?.moods ?? [] {
            let lower = tag.lowercased()
            if lower.hasPrefix("energy:") {
                energy = SongLevel(rawValue: String(lower.dropFirst("energy:".count))) ?? .none
            } else if lower.hasPrefix("valence:") {
                valence = SongLevel(rawValue: String(lower.dropFirst("valence:".count))) ?? .none
            } else if !tag.isEmpty {
                plain.append(tag)
            }
        }
        mood = plain.joined(separator: ", ")
        self.energy = energy
        self.valence = valence

        let suffix = song?.suffix?.uppercased() ?? ""
        if let depth = song?.bitDepth, depth > 0, let rate = song?.samplingRate, rate > 0 {
            let khz = Double(rate) / 1000
            let khzText = khz.rounded() == khz ? String(Int(khz)) : String(format: "%.1f", khz)
            format = "\(suffix) \(depth)/\(khzText)".trimmingCharacters(in: .whitespaces)
            quality = 10_000 + depth * rate / 1000
        } else if let kbps = song?.bitRate, kbps > 0 {
            format = "\(suffix) \(kbps)".trimmingCharacters(in: .whitespaces)
            quality = kbps
        } else {
            format = suffix
            quality = 0
        }
    }
}
