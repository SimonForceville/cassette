// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

// The wire types of a library agent: a self-hosted assistant that adds music to the server's
// library and builds playlists on it (docs/library-agent-api.md has the full contract).
// Cassette only talks to it when the user has entered its address and token in Settings.

/// Where the agent lives and how to reach it. Stored in the Keychain as one value.
nonisolated struct LibraryAgentConfig: Codable, Sendable, Equatable {
    /// What the UI calls the agent ("Ask <name>"); empty falls back to a generic name.
    var name: String
    var baseURL: URL
    var token: String

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "Library Agent") : trimmed
    }

    /// An http(s) URL with a host, from what the user typed ("host:8080" gets http://).
    static func parseAddress(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") { trimmed = "http://" + trimmed }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty
        else { return nil }
        return url
    }
}

nonisolated struct LibraryAgentHealth: Decodable, Sendable, Equatable {
    let ok: Bool
    let version: String?
}

/// Something the agent can add to the library: a track or an album it found.
nonisolated struct LibraryAgentCandidate: Decodable, Sendable, Hashable, Identifiable {
    enum Kind: String, Decodable, Sendable { case album, track }

    /// Whether the library already has it, it is on its way, or it is new.
    enum Availability: String, Decodable, Sendable {
        case inLibrary = "in_library"
        case queued
        case new
    }

    /// Opaque; the agent forgets it after an hour, so it is used right after a search.
    let id: String
    let kind: Kind
    let title: String
    let artist: String
    let album: String?
    let year: Int?
    let coverUrl: URL?
    let source: String?
    /// Albums: "album", "ep", "single" or "compile".
    let recordType: String?
    let availability: Availability
    /// The library's own ids when `availability` is `inLibrary`.
    let navidromeAlbumId: String?
    let navidromeSongIds: [String]?

    private enum CodingKeys: String, CodingKey {
        case id, kind, title, artist, album, year, coverUrl, source, recordType, availability, navidromeAlbumId, navidromeSongIds
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        album = try c.decodeIfPresent(String.self, forKey: .album)
        year = try c.decodeIfPresent(Int.self, forKey: .year)
        // A malformed cover URL loses the cover, not the candidate.
        coverUrl = (try? c.decodeIfPresent(String.self, forKey: .coverUrl)).flatMap { $0.flatMap(URL.init(string:)) }
        source = try c.decodeIfPresent(String.self, forKey: .source)
        recordType = try c.decodeIfPresent(String.self, forKey: .recordType)
        availability = (try? c.decodeIfPresent(Availability.self, forKey: .availability)) ?? .new
        navidromeAlbumId = try c.decodeIfPresent(String.self, forKey: .navidromeAlbumId)
        navidromeSongIds = try c.decodeIfPresent([String].self, forKey: .navidromeSongIds)
    }

    init(id: String, kind: Kind, title: String, artist: String, album: String? = nil, year: Int? = nil,
         coverUrl: URL? = nil, source: String? = nil, recordType: String? = nil, availability: Availability = .new,
         navidromeAlbumId: String? = nil, navidromeSongIds: [String]? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.artist = artist
        self.album = album
        self.year = year
        self.coverUrl = coverUrl
        self.source = source
        self.recordType = recordType
        self.availability = availability
        self.navidromeAlbumId = navidromeAlbumId
        self.navidromeSongIds = navidromeSongIds
    }
}

/// A long-running piece of work on the agent: adding music (minutes to hours) or building a playlist.
nonisolated struct LibraryAgentJob: Decodable, Sendable, Hashable, Identifiable {
    enum Kind: String, Decodable, Sendable { case acquisition, playlist, unknown }

    enum State: String, Decodable, Sendable {
        case queued, running, downloading, importing, done, partial, failed, unknown

        /// Nothing more will happen to the job.
        var isFinished: Bool { self == .done || self == .partial || self == .failed }
    }

    let id: String
    let kind: Kind
    let state: State
    let message: String?
    /// Album acquisitions: tracks that landed out of the album's total.
    let landed: Int?
    let total: Int?
    /// Playlist jobs, once done.
    let playlistId: String?
    let name: String?
    /// Acquisitions, once the server has the songs.
    let navidromeAlbumId: String?
    let navidromeSongIds: [String]?

    private enum CodingKeys: String, CodingKey {
        case id, jobId, kind, state, message, landed, total, playlistId, name, navidromeAlbumId, navidromeSongIds
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? c.decodeIfPresent(String.self, forKey: .jobId) ?? ""
        // Unknown kinds and states (a newer agent) decode rather than fail the whole response.
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .unknown
        state = (try? c.decodeIfPresent(State.self, forKey: .state)) ?? .unknown
        message = try c.decodeIfPresent(String.self, forKey: .message)
        landed = try c.decodeIfPresent(Int.self, forKey: .landed)
        total = try c.decodeIfPresent(Int.self, forKey: .total)
        playlistId = try c.decodeIfPresent(String.self, forKey: .playlistId)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        navidromeAlbumId = try c.decodeIfPresent(String.self, forKey: .navidromeAlbumId)
        navidromeSongIds = try c.decodeIfPresent([String].self, forKey: .navidromeSongIds)
    }

    init(id: String, kind: Kind, state: State, message: String? = nil, landed: Int? = nil, total: Int? = nil,
         playlistId: String? = nil, name: String? = nil, navidromeAlbumId: String? = nil, navidromeSongIds: [String]? = nil) {
        self.id = id
        self.kind = kind
        self.state = state
        self.message = message
        self.landed = landed
        self.total = total
        self.playlistId = playlistId
        self.name = name
        self.navidromeAlbumId = navidromeAlbumId
        self.navidromeSongIds = navidromeSongIds
    }
}

/// A library song the agent thinks fits a playlist. Only the id matters: Cassette reads the song
/// itself from the music server, so title and artist are a fallback for logs.
nonisolated struct LibraryAgentSuggestion: Decodable, Sendable, Hashable {
    let songId: String
    let title: String?
    let artist: String?
    /// One short line on why it fits ("sounds like X and Y"), if the agent gives one.
    let reason: String?
}

/// Up to the asked number of suggestions; `message` says why there are none, when there are none.
nonisolated struct LibraryAgentSuggestions: Decodable, Sendable {
    let suggestions: [LibraryAgentSuggestion]
    let message: String?

    private enum CodingKeys: String, CodingKey { case suggestions, message }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A malformed row (a newer agent) is dropped rather than failing the whole answer.
        suggestions = (try c.decodeIfPresent([Lossy<LibraryAgentSuggestion>].self, forKey: .suggestions) ?? []).compactMap(\.value)
        message = try c.decodeIfPresent(String.self, forKey: .message)
    }

    init(suggestions: [LibraryAgentSuggestion], message: String? = nil) {
        self.suggestions = suggestions
        self.message = message
    }
}

/// One track of a release the agent looked up, and whether the library has it.
nonisolated struct LibraryAgentReleaseTrack: Decodable, Sendable, Hashable, Identifiable {
    /// 1-based, in release order.
    let position: Int
    let title: String
    let artist: String?
    let durationMs: Int?
    let availability: LibraryAgentCandidate.Availability

    var id: Int { position }

    private enum CodingKeys: String, CodingKey { case position, title, artist, durationMs, availability }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        position = try c.decode(Int.self, forKey: .position)
        title = try c.decode(String.self, forKey: .title)
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs)
        availability = (try? c.decodeIfPresent(LibraryAgentCandidate.Availability.self, forKey: .availability)) ?? .new
    }

    init(position: Int, title: String, artist: String? = nil, durationMs: Int? = nil, availability: LibraryAgentCandidate.Availability) {
        self.position = position
        self.title = title
        self.artist = artist
        self.durationMs = durationMs
        self.availability = availability
    }
}

/// The full release of an album the library holds part of. `candidate` is what to add to fetch the
/// missing tracks; nil when the agent found no release, and `message` says why.
nonisolated struct LibraryAgentAlbumCompletion: Decodable, Sendable, Equatable {
    let candidate: LibraryAgentCandidate?
    let tracks: [LibraryAgentReleaseTrack]
    let message: String?

    private enum CodingKeys: String, CodingKey { case candidate, tracks, message }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        candidate = try c.decodeIfPresent(LibraryAgentCandidate.self, forKey: .candidate)
        // A malformed row (a newer agent) is dropped rather than failing the whole answer.
        tracks = (try c.decodeIfPresent([Lossy<LibraryAgentReleaseTrack>].self, forKey: .tracks) ?? []).compactMap(\.value)
        message = try c.decodeIfPresent(String.self, forKey: .message)
    }

    init(candidate: LibraryAgentCandidate?, tracks: [LibraryAgentReleaseTrack], message: String? = nil) {
        self.candidate = candidate
        self.tracks = tracks
        self.message = message
    }
}

/// Decodes one element of an array, or nothing when that element doesn't decode.
private nonisolated struct Lossy<T: Decodable & Sendable>: Decodable, Sendable {
    let value: T?

    init(from decoder: any Decoder) throws {
        value = try? T(from: decoder)
    }
}

nonisolated enum LibraryAgentError: LocalizedError, Sendable {
    case notConfigured
    case unauthorized
    case notFound
    /// The agent is up but cannot reach the music server.
    case unavailable(String?)
    case http(statusCode: Int, message: String?)
    case network(String)
    case decoding

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return String(localized: "Set up the library agent in Settings › Integrations.")
        case .unauthorized:
            return String(localized: "The library agent refused the token. Check it in Settings › Integrations.")
        case .notFound:
            return String(localized: "The library agent no longer knows this item. Try again.")
        case .unavailable(let message):
            return message ?? String(localized: "The library agent can't reach the music server right now.")
        case .http(let status, let message):
            return message ?? String(localized: "The library agent answered with an error (\(status)).")
        case .network(let message):
            return message
        case .decoding:
            return String(localized: "The library agent sent a reply Cassette doesn't understand.")
        }
    }
}

// MARK: - Response envelopes

nonisolated struct LibraryAgentCandidatesResponse: Decodable, Sendable {
    let candidates: [LibraryAgentCandidate]
}

nonisolated struct LibraryAgentJobsResponse: Decodable, Sendable {
    let jobs: [LibraryAgentJob]
}

nonisolated struct LibraryAgentJobStarted: Decodable, Sendable {
    let jobId: String
}

nonisolated struct LibraryAgentErrorResponse: Decodable, Sendable {
    struct Body: Decodable, Sendable {
        let code: String?
        let message: String?
    }
    let error: Body
}
