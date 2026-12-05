// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
import SwiftSonic
@testable import Cassette

/// A playlist service that records renames and can be made to refuse them.
@MainActor
private final class RenameStub: PlaylistServiceProtocol {
    var renameFails = false
    private(set) var renames: [String] = []

    func listPlaylists() async throws -> [Playlist] { throw URLError(.unknown) }
    func getPlaylist(id: String) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    @discardableResult
    func createPlaylist(name: String, description: String?) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    func renamePlaylist(id: String, newName: String) async throws {
        if renameFails { throw URLError(.notConnectedToInternet) }
        renames.append("\(id)=\(newName)")
    }
    func updateDescription(id: String, description: String) async throws {}
    func addTracks(playlistId: String, songs: [Song]) async throws {}
    func removeTracks(playlistId: String, indices: [Int]) async throws {}
    func reorderTracks(playlistId: String, orderedSongIds: [String]) async throws {}
    func removeAppendedTracks(playlistId: String, songIds: [String]) async throws -> Bool { true }
    func restoreTracks(playlistId: String, orderedSongIds: [String], restoredSongs: [Song]) async throws {}
    func deletePlaylist(id: String, purgeDownloads: Bool) async throws {}
}

@Suite("Renaming a playlist", .serialized)
@MainActor
struct PlaylistRenamerTests {
    private let config = LibraryAgentConfig(name: "Agent", baseURL: URL(string: "http://192.0.2.10:8080")!, token: "secret")
    private let serverId = UUID()

    private func makeAgent(_ stub: AgentStub, configured: Bool = true) async throws -> LibraryAgentService {
        let service = LibraryAgentService(keychain: MockKeychain(), client: stub.client)
        if configured { try await service.save(config) }
        return service
    }

    private func makePins() throws -> (PinService, ModelContainer) {
        let container = try ModelContainer.cassette(inMemory: true)
        let pins = PinService(modelContainer: container)
        try pins.pin(itemType: .playlist, itemId: "p1", displayName: "Old Name",
                     displaySubtitle: "Playlist", coverArtId: nil, serverId: serverId)
        return (pins, container)
    }

    /// Renames posted for `playlistId` while `body` runs.
    private func renamedPosts(for playlistId: String, during body: () async throws -> Void) async rethrows -> Int {
        var count = 0
        let token = NotificationCenter.default.addObserver(forName: .cassettePlaylistRenamed, object: nil, queue: nil) { note in
            if note.userInfo?["playlistId"] as? String == playlistId { count += 1 }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        try await body()
        return count
    }

    @Test func aRenameReachesTheServerThePinTheListAndTheAgent() async throws {
        let playlists = RenameStub()
        let stub = AgentStub()
        stub.reply(204, "")
        let agent = try await makeAgent(stub)
        let (pins, container) = try makePins()

        let posts = try await renamedPosts(for: "p1") {
            try await PlaylistRenamer.rename(playlistId: "p1", to: "New Name",
                                             playlistService: playlists, pinService: pins, agent: agent)
        }

        #expect(playlists.renames == ["p1=New Name"])
        #expect(posts == 1)
        let pin = try #require(try ModelContext(container).fetch(FetchDescriptor<PinnedItem>()).first)
        #expect(pin.displayName == "New Name")
        // The agent is asked to keep the list: a renamed playlist is one the user took over.
        #expect(stub.requests.map { "\($0.httpMethod ?? "") \($0.url?.path() ?? "")" } == ["POST /api/v1/playlists/p1/keep"])
    }

    @Test func aPlaylistTheAgentDoesNotKnowIsRenamedAllTheSame() async throws {
        let playlists = RenameStub()
        let stub = AgentStub()
        stub.reply(404, #"{"error":{"code":"not_found","message":"Not a playlist the agent made."}}"#)
        let agent = try await makeAgent(stub)

        try await PlaylistRenamer.rename(playlistId: "p1", to: "New Name",
                                         playlistService: playlists, pinService: nil, agent: agent)

        #expect(playlists.renames == ["p1=New Name"])
    }

    @Test func anAgentThatIsDownDoesNotFailTheRename() async throws {
        let playlists = RenameStub()
        let stub = AgentStub()
        stub.reply(503, #"{"error":{"code":"unavailable","message":"down"}}"#)
        let agent = try await makeAgent(stub)

        try await PlaylistRenamer.rename(playlistId: "p1", to: "New Name",
                                         playlistService: playlists, pinService: nil, agent: agent)

        #expect(playlists.renames == ["p1=New Name"])
    }

    @Test func withoutAnAgentNothingIsCalled() async throws {
        let playlists = RenameStub()
        let stub = AgentStub()
        let agent = try await makeAgent(stub, configured: false)

        try await PlaylistRenamer.rename(playlistId: "p1", to: "New Name",
                                         playlistService: playlists, pinService: nil, agent: agent)

        #expect(playlists.renames == ["p1=New Name"])
        #expect(stub.requests.isEmpty)
    }

    @Test func aRefusedRenameChangesNothingElse() async throws {
        let playlists = RenameStub()
        playlists.renameFails = true
        let stub = AgentStub()
        let agent = try await makeAgent(stub)
        let (pins, container) = try makePins()

        let posts = await renamedPosts(for: "p1") {
            await #expect(throws: URLError.self) {
                try await PlaylistRenamer.rename(playlistId: "p1", to: "New Name",
                                                 playlistService: playlists, pinService: pins, agent: agent)
            }
        }

        #expect(posts == 0)
        #expect(stub.requests.isEmpty)
        let pin = try #require(try ModelContext(container).fetch(FetchDescriptor<PinnedItem>()).first)
        #expect(pin.displayName == "Old Name")
    }
}
