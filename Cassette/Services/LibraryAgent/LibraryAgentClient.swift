// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// Stateless HTTP calls to a library agent (docs/library-agent-api.md). The token is sent as a
/// bearer header and never logged; logs carry the path and status only.
nonisolated struct LibraryAgentClient: Sendable {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    let send: Send

    init(send: @escaping Send) {
        self.send = send
    }

    /// URLSession with short request timeouts: every call answers in seconds (long work is a job).
    static let live: LibraryAgentClient = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        return LibraryAgentClient { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, http)
        }
    }()

    // MARK: - Endpoints

    func health(_ config: LibraryAgentConfig) async throws -> LibraryAgentHealth {
        try await decode(LibraryAgentHealth.self, request("GET", ["health"], config: config))
    }

    /// Up to `limit` (the agent caps it at 3) tracks and albums matching `query`, each saying
    /// whether the library already has it.
    func candidates(query: String, limit: Int = 3, config: LibraryAgentConfig) async throws -> [LibraryAgentCandidate] {
        let items = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: String(limit))]
        return try await decode(LibraryAgentCandidatesResponse.self, request("GET", ["candidates"], query: items, config: config)).candidates
    }

    /// Queues `candidateId` for the library; returns the job to follow.
    func startAcquisition(candidateId: String, config: LibraryAgentConfig) async throws -> String {
        try await decode(LibraryAgentJobStarted.self,
                         request("POST", ["acquisitions"], body: ["candidateId": candidateId], config: config)).jobId
    }

    /// The full release of a library album, each track marked as in the library, on its way or
    /// missing. Its candidate goes to `startAcquisition` to fetch what is missing.
    func albumCompletion(albumId: String, config: LibraryAgentConfig) async throws -> LibraryAgentAlbumCompletion {
        try await decode(LibraryAgentAlbumCompletion.self, request("GET", ["albums", albumId, "completion"], config: config))
    }

    /// Asks for a playlist seeded by `songId`; returns the job to follow.
    func playlistFromSong(songId: String, size: Int? = nil, config: LibraryAgentConfig) async throws -> String {
        var body: [String: AgentBodyValue] = ["songId": AgentBodyValue(songId)]
        if let size { body["size"] = AgentBodyValue(size) }
        return try await decode(LibraryAgentJobStarted.self,
                                request("POST", ["playlists", "from-song"], body: body, config: config)).jobId
    }

    /// Asks for a playlist described in words ("soft morning jazz"); returns the job to follow.
    func playlistFromPrompt(_ prompt: String, config: LibraryAgentConfig) async throws -> String {
        try await decode(LibraryAgentJobStarted.self,
                         request("POST", ["playlists", "from-prompt"], body: ["prompt": prompt], config: config)).jobId
    }

    func job(id: String, config: LibraryAgentConfig) async throws -> LibraryAgentJob {
        try await decode(LibraryAgentJob.self, request("GET", ["jobs", id], config: config))
    }

    /// Jobs still running, of one kind (to show pending additions after a relaunch).
    func activeJobs(kind: LibraryAgentJob.Kind, config: LibraryAgentConfig) async throws -> [LibraryAgentJob] {
        let items = [URLQueryItem(name: "kind", value: kind.rawValue), URLQueryItem(name: "active", value: "1")]
        return try await decode(LibraryAgentJobsResponse.self, request("GET", ["jobs"], query: items, config: config)).jobs
    }

    /// Keeps a playlist the agent made from expiring.
    func keepPlaylist(id: String, config: LibraryAgentConfig) async throws {
        try await perform(request("POST", ["playlists", id, "keep"], config: config))
    }

    /// Tells the agent a song was removed from a playlist because it didn't fit there.
    func reportBadMatch(playlistId: String, songId: String, config: LibraryAgentConfig) async throws {
        try await perform(request("POST", ["feedback", "bad-match"],
                                  body: ["playlistId": playlistId, "songId": songId], config: config))
    }

    /// Up to `limit` library songs that would fit the playlist, leaving out `exclude` (songs already
    /// shown). Answers in seconds: the agent ranks songs it has already analysed.
    func suggestions(playlistId: String, limit: Int, exclude: [String], config: LibraryAgentConfig) async throws -> LibraryAgentSuggestions {
        let body: [String: AgentBodyValue] = ["limit": AgentBodyValue(limit), "exclude": AgentBodyValue(exclude)]
        return try await decode(LibraryAgentSuggestions.self,
                                request("POST", ["playlists", playlistId, "suggestions"], body: body, config: config))
    }

    /// Tells the agent a song it suggested was added to the playlist, so it keeps it there.
    func reportAdded(playlistId: String, songId: String, config: LibraryAgentConfig) async throws {
        try await perform(request("POST", ["feedback", "added"],
                                  body: ["playlistId": playlistId, "songId": songId], config: config))
    }

    // MARK: - Plumbing

    /// `<base>/api/v1/<path...>`, each path part percent-encoded on its own.
    static func url(base: URL, path: [String], query: [URLQueryItem] = []) -> URL {
        var url = base.appending(path: "api/v1")
        for part in path { url = url.appending(component: part) }
        if !query.isEmpty { url = url.appending(queryItems: query) }
        return url
    }

    private func request(
        _ method: String,
        _ path: [String],
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil,
        config: LibraryAgentConfig
    ) throws -> URLRequest {
        var request = URLRequest(url: Self.url(base: config.baseURL, path: path, query: query))
        request.httpMethod = method
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return request
    }

    @discardableResult
    private func perform(_ request: URLRequest) async throws -> Data {
        let path = request.url?.path() ?? ""
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await send(request)
        } catch {
            Logger.integrations.error("[AGENT] \(request.httpMethod ?? "", privacy: .public) \(path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            throw LibraryAgentError.network(error.localizedDescription)
        }
        Logger.integrations.info("[AGENT] \(request.httpMethod ?? "", privacy: .public) \(path, privacy: .public) → \(response.statusCode, privacy: .public)")
        switch response.statusCode {
        case 200..<300:
            return data
        default:
            let message = (try? JSONDecoder().decode(LibraryAgentErrorResponse.self, from: data))?.error.message
            switch response.statusCode {
            case 401, 403: throw LibraryAgentError.unauthorized
            case 404: throw LibraryAgentError.notFound
            case 503: throw LibraryAgentError.unavailable(message)
            default: throw LibraryAgentError.http(statusCode: response.statusCode, message: message)
            }
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ request: URLRequest) async throws -> T {
        let data = try await perform(request)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            Logger.integrations.error("[AGENT] undecodable reply for \(request.url?.path() ?? "", privacy: .public): \(error, privacy: .public)")
            throw LibraryAgentError.decoding
        }
    }
}

/// Lets a request body mix strings and numbers.
private nonisolated struct AgentBodyValue: Encodable, Sendable {
    private let encodeValue: @Sendable (any Encoder) throws -> Void

    init<T: Encodable & Sendable>(_ value: T) {
        encodeValue = { try value.encode(to: $0) }
    }

    func encode(to encoder: any Encoder) throws {
        try encodeValue(encoder)
    }
}
