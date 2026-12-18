// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation
import OSLog

/// The app's connection to a library agent: its saved address and token, and the calls the
/// features make. Nothing touches the network until the user has set the agent up.
@Observable
final class LibraryAgentService {
    static let keychainKey = "library-agent.config"

    private(set) var config: LibraryAgentConfig?

    var isConfigured: Bool { config != nil }
    var displayName: String { config?.displayName ?? String(localized: "Library Agent") }

    @ObservationIgnored private let keychain: any KeychainServiceProtocol
    @ObservationIgnored private let client: LibraryAgentClient

    init(keychain: any KeychainServiceProtocol, client: LibraryAgentClient = .live) {
        self.keychain = keychain
        self.client = client
    }

    func loadPersistedConfig() async {
        do {
            config = try await keychain.retrieve(LibraryAgentConfig.self, forKey: Self.keychainKey)
        } catch {
            Logger.integrations.error("[AGENT] couldn't read the saved agent settings: \(error, privacy: .public)")
        }
    }

    func save(_ newConfig: LibraryAgentConfig) async throws {
        try await keychain.store(newConfig, forKey: Self.keychainKey)
        config = newConfig
    }

    func forget() async {
        try? await keychain.delete(forKey: Self.keychainKey)
        config = nil
    }

    /// Checks `candidate` settings before they are saved.
    func testConnection(_ candidate: LibraryAgentConfig) async throws -> LibraryAgentHealth {
        try await client.health(candidate)
    }

    // MARK: - Calls

    func candidates(for query: String) async throws -> [LibraryAgentCandidate] {
        try await client.candidates(query: query, config: requireConfig())
    }

    func startAcquisition(candidateId: String) async throws -> String {
        try await client.startAcquisition(candidateId: candidateId, config: requireConfig())
    }

    func albumCompletion(albumId: String) async throws -> LibraryAgentAlbumCompletion {
        try await client.albumCompletion(albumId: albumId, config: requireConfig())
    }

    func playlistFromSong(songId: String) async throws -> String {
        try await client.playlistFromSong(songId: songId, config: requireConfig())
    }

    func playlistFromPrompt(_ prompt: String) async throws -> String {
        try await client.playlistFromPrompt(prompt, config: requireConfig())
    }

    func job(id: String) async throws -> LibraryAgentJob {
        try await client.job(id: id, config: requireConfig())
    }

    func activeJobs(kind: LibraryAgentJob.Kind) async throws -> [LibraryAgentJob] {
        try await client.activeJobs(kind: kind, config: requireConfig())
    }

    func keepPlaylist(id: String) async throws {
        try await client.keepPlaylist(id: id, config: requireConfig())
    }

    func reportBadMatch(playlistId: String, songId: String) async throws {
        try await client.reportBadMatch(playlistId: playlistId, songId: songId, config: requireConfig())
    }

    func suggestions(playlistId: String, limit: Int, exclude: [String]) async throws -> LibraryAgentSuggestions {
        try await client.suggestions(playlistId: playlistId, limit: limit, exclude: exclude, config: requireConfig())
    }

    func reportAdded(playlistId: String, songId: String) async throws {
        try await client.reportAdded(playlistId: playlistId, songId: songId, config: requireConfig())
    }

    private func requireConfig() throws -> LibraryAgentConfig {
        guard let config else { throw LibraryAgentError.notConfigured }
        return config
    }
}
