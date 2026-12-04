// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

// MARK: - Stubs

/// A library agent that answers each suggestions call with the next canned batch and records what it was told.
@MainActor
private final class SuggestingAgent: PlaylistSuggesting {
    var displayName = "Agent"
    var batches: [LibraryAgentSuggestions] = []
    var suggestionsFailure: Error?
    var reportFailure: Error?
    private(set) var excludes: [[String]] = []
    private(set) var limits: [Int] = []
    private(set) var added: [String] = []
    private(set) var badMatches: [String] = []

    func suggestions(playlistId: String, limit: Int, exclude: [String]) async throws -> LibraryAgentSuggestions {
        excludes.append(exclude)
        limits.append(limit)
        if let suggestionsFailure { throw suggestionsFailure }
        return batches.isEmpty ? LibraryAgentSuggestions(suggestions: []) : batches.removeFirst()
    }

    func reportAdded(playlistId: String, songId: String) async throws {
        added.append("\(playlistId)/\(songId)")
        if let reportFailure { throw reportFailure }
    }

    func reportBadMatch(playlistId: String, songId: String) async throws {
        badMatches.append("\(playlistId)/\(songId)")
        if let reportFailure { throw reportFailure }
    }
}

/// A playlist service that records appended songs; the add can be made to fail.
@MainActor
private final class AppendStub: PlaylistServiceProtocol {
    var addFails = false
    private(set) var appended: [[String]] = []

    func listPlaylists() async throws -> [Playlist] { throw URLError(.unknown) }
    func getPlaylist(id: String) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    @discardableResult
    func createPlaylist(name: String, description: String?) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    func renamePlaylist(id: String, newName: String) async throws {}
    func updateDescription(id: String, description: String) async throws {}
    func addTracks(playlistId: String, songs: [Song]) async throws {
        if addFails { throw URLError(.notConnectedToInternet) }
        appended.append(songs.map(\.id))
    }
    func removeTracks(playlistId: String, indices: [Int]) async throws {}
    func reorderTracks(playlistId: String, orderedSongIds: [String]) async throws {}
    func removeAppendedTracks(playlistId: String, songIds: [String]) async throws -> Bool { true }
    func restoreTracks(playlistId: String, orderedSongIds: [String], restoredSongs: [Song]) async throws {}
    func deletePlaylist(id: String, purgeDownloads: Bool) async throws {}
}

private func batch(_ ids: [String], reason: String? = nil, message: String? = nil) -> LibraryAgentSuggestions {
    LibraryAgentSuggestions(
        suggestions: ids.map { LibraryAgentSuggestion(songId: $0, title: nil, artist: nil, reason: reason) },
        message: message
    )
}

// MARK: - Tests

@Suite("Suggest New Adds on a playlist")
@MainActor
struct PlaylistSuggestionsTests {
    private let playlistId = "pl-1"
    private let agent = SuggestingAgent()
    private let library = PSLibraryStub()
    private let playlists = AppendStub()
    private let toast = ToastService()

    init() {
        for id in ["a", "b", "c", "d", "e", "f", "g", "h"] {
            library.songsById[id] = Song(id: id, title: "Song \(id)", artist: "Artist", duration: 200)
        }
    }

    private func makeModel() -> PlaylistSuggestionsModel {
        PlaylistSuggestionsModel(playlistId: playlistId, agent: agent, libraryService: library,
                                 playlistService: playlists, toastService: toast)
    }

    @Test("a batch asks for five, keeps the agent's order and reads each song from the server")
    func firstBatch() async {
        agent.batches = [batch(["c", "a", "b"], reason: " sounds like the rest ")]
        let model = makeModel()
        await model.fetch(inPlaylist: [])
        #expect(model.phase == .loaded)
        #expect(agent.limits == [5])
        #expect(agent.excludes == [[]])
        #expect(model.suggestions.map(\.id) == ["c", "a", "b"])
        #expect(model.suggestions.first?.song.title == "Song c")
        #expect(model.suggestions.first?.reason == "sounds like the rest")
    }

    @Test("Suggest More leaves out every song shown before")
    func moreExcludesShown() async {
        agent.batches = [batch(["a", "b"]), batch(["c", "a"])]
        let model = makeModel()
        await model.fetch(inPlaylist: [])
        await model.fetch(inPlaylist: [])
        #expect(agent.excludes == [[], ["a", "b"]])
        #expect(model.suggestions.map(\.id) == ["c"], "a repeat from the agent is not shown again")
    }

    @Test("songs already in the playlist, or gone from the server, are not shown")
    func filtersPlaylistAndMissing() async {
        agent.batches = [batch(["a", "zz", "b"])]
        let model = makeModel()
        await model.fetch(inPlaylist: ["b"])
        #expect(model.suggestions.map(\.id) == ["a"])
    }

    @Test("an empty answer shows the agent's reason")
    func emptyWithMessage() async {
        agent.batches = [batch([], message: "This playlist needs more analysed songs.")]
        let model = makeModel()
        await model.fetch(inPlaylist: [])
        #expect(model.phase == .loaded)
        #expect(model.suggestions.isEmpty)
        #expect(model.emptyMessage == "This playlist needs more analysed songs.")
    }

    @Test("a failed call shows the error")
    func failure() async {
        agent.suggestionsFailure = LibraryAgentError.unavailable("The music server is down.")
        let model = makeModel()
        await model.fetch(inPlaylist: [])
        #expect(model.phase == .failed("The music server is down."))
    }

    @Test("adding appends the song, takes it off the panel and tells the agent")
    func addReports() async {
        agent.batches = [batch(["a", "b"])]
        let model = makeModel()
        await model.fetch(inPlaylist: [])
        await model.add(model.suggestions[0], playlistName: "Mixtape")
        await model.lastReport?.value
        #expect(playlists.appended == [["a"]])
        #expect(model.suggestions.map(\.id) == ["b"])
        #expect(agent.added == ["pl-1/a"])
        #expect(agent.badMatches.isEmpty)
        #expect(toast.current?.message == "Added to Mixtape")
    }

    @Test("a failed add keeps the row and tells the agent nothing")
    func failedAdd() async {
        agent.batches = [batch(["a"])]
        playlists.addFails = true
        let model = makeModel()
        await model.fetch(inPlaylist: [])
        await model.add(model.suggestions[0], playlistName: "Mixtape")
        #expect(model.lastReport == nil)
        #expect(model.suggestions.map(\.id) == ["a"])
        #expect(agent.added.isEmpty)
        #expect(toast.current?.style == .error)
    }

    @Test("Not for This Playlist takes the row off and reports a bad match")
    func rejectReports() async {
        agent.batches = [batch(["a", "b"])]
        let model = makeModel()
        await model.fetch(inPlaylist: [])
        model.reject(model.suggestions[1])
        await model.lastReport?.value
        #expect(model.suggestions.map(\.id) == ["a"])
        #expect(agent.badMatches == ["pl-1/b"])
        #expect(playlists.appended.isEmpty)
    }

    @Test("a failed report shows a quiet info toast and keeps the add")
    func failedReport() async {
        agent.batches = [batch(["a"])]
        agent.reportFailure = URLError(.cannotConnectToHost)
        let model = makeModel()
        await model.fetch(inPlaylist: [])
        await model.add(model.suggestions[0], playlistName: "Mixtape")
        await model.lastReport?.value
        #expect(playlists.appended == [["a"]])
        #expect(toast.current?.message == "Couldn't tell Agent about the addition")
        #expect(toast.current?.style == .info)
    }

    @Test("closing forgets what was shown, so the next open starts afresh")
    func closeResets() async {
        agent.batches = [batch(["a"]), batch(["a"])]
        let model = makeModel()
        await model.fetch(inPlaylist: [])
        model.close()
        #expect(!model.isOpen)
        await model.fetch(inPlaylist: [])
        #expect(agent.excludes == [[], []])
        #expect(model.suggestions.map(\.id) == ["a"])
    }
}
