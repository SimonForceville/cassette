// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

// MARK: - Stubs

/// A library agent that records what it was told. `isConfigured` and `failure` are the test's switches.
@MainActor
private final class AgentSpy: BadMatchReporting {
    var isConfigured = true
    var displayName = "Agent"
    var failure: Error?
    private(set) var reports: [String] = []

    func reportBadMatch(playlistId: String, songId: String) async throws {
        reports.append("\(playlistId)/\(songId)")
        if let failure { throw failure }
    }
}

/// A playlist service whose removal can be made to fail.
@MainActor
private final class RemovalStub: PlaylistServiceProtocol {
    var removalFails = false
    private(set) var removedIndices: [[Int]] = []

    func listPlaylists() async throws -> [Playlist] { throw URLError(.unknown) }
    func getPlaylist(id: String) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    @discardableResult
    func createPlaylist(name: String, description: String?) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    func renamePlaylist(id: String, newName: String) async throws {}
    func updateDescription(id: String, description: String) async throws {}
    func addTracks(playlistId: String, songs: [Song]) async throws {}
    func removeTracks(playlistId: String, indices: [Int]) async throws {
        if removalFails { throw URLError(.notConnectedToInternet) }
        removedIndices.append(indices)
    }
    func reorderTracks(playlistId: String, orderedSongIds: [String]) async throws {}
    func removeAppendedTracks(playlistId: String, songIds: [String]) async throws -> Bool { true }
    func restoreTracks(playlistId: String, orderedSongIds: [String], restoredSongs: [Song]) async throws {}
    func deletePlaylist(id: String, purgeDownloads: Bool) async throws {}
}

// MARK: - Tests

@Suite("Remove from Playlist as a bad-match signal")
@MainActor
struct PlaylistBadMatchTests {
    /// A unique id per test: the sort is persisted per playlist in UserDefaults.
    private let playlistId = "playlist-\(UUID().uuidString)"

    private func playlist(_ ids: [String]) -> PlaylistWithSongs {
        PlaylistWithSongs(id: playlistId, name: "Mixtape", songCount: ids.count, duration: 0, entry: ids.map { Song(id: $0, title: $0) })
    }

    private func makeLibrary(_ ids: [String]) -> PSLibraryStub {
        let library = PSLibraryStub()
        library.playlistResult = playlist(ids)
        return library
    }

    private func makeViewModel(
        library: PSLibraryStub,
        playlists: RemovalStub,
        agent: AgentSpy,
        toast: ToastService
    ) async -> PlaylistDetailViewModel {
        let state = ServerState()
        state.isOnline = true
        state.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "S", baseURL: "https://s.example.com", username: "u", isActive: true
        ))
        let vm = PlaylistDetailViewModel(
            playlistId: playlistId,
            libraryService: library,
            downloadService: PSDownloadStub(),
            playlistService: playlists,
            toastService: toast,
            serverState: state,
            undoManagerProvider: { nil },
            badMatchReporter: agent
        )
        await vm.load()
        return vm
    }

    private func nowPlaying(_ id: String) -> DisplayableSong {
        DisplayableSong(
            id: id, title: id, artist: "Artist", albumId: nil,
            albumName: nil, artistId: nil, genre: nil, duration: 180,
            trackNumber: nil, isDownloaded: false, coverArtId: nil, audioFormat: nil,
            replayGainTrackGain: nil, replayGainTrackPeak: nil,
            replayGainAlbumGain: nil, replayGainAlbumPeak: nil,
            replayGainBaseGain: nil, replayGainFallbackGain: nil
        )
    }

    // MARK: Context menu and swipe (the view model)

    @Test("a successful removal reports the song")
    func reportsAfterSuccess() async {
        let agent = AgentSpy()
        let vm = await makeViewModel(library: makeLibrary(["s1", "s2", "s3"]), playlists: RemovalStub(), agent: agent, toast: ToastService())
        await vm.removeTrack(at: 1)
        await vm.lastBadMatchReport?.value
        #expect(agent.reports == ["\(playlistId)/s2"])
        #expect(vm.songs.map(\.id) == ["s1", "s3"])
    }

    @Test("removing several rows reports each of them")
    func reportsEveryRemovedRow() async {
        let agent = AgentSpy()
        let vm = await makeViewModel(library: makeLibrary(["s1", "s2", "s3"]), playlists: RemovalStub(), agent: agent, toast: ToastService())
        await vm.removeTracks(atDisplayed: [0, 2])
        await vm.lastBadMatchReport?.value
        #expect(agent.reports == ["\(playlistId)/s1", "\(playlistId)/s3"])
    }

    @Test("a failed removal reports nothing")
    func silentAfterFailure() async {
        let agent = AgentSpy()
        let playlists = RemovalStub()
        playlists.removalFails = true
        let vm = await makeViewModel(library: makeLibrary(["s1", "s2"]), playlists: playlists, agent: agent, toast: ToastService())
        await vm.removeTrack(at: 0)
        await vm.removeTracks(atDisplayed: [1])
        #expect(vm.lastBadMatchReport == nil, "no report was even started")
        #expect(agent.reports.isEmpty)
        #expect(vm.songs.map(\.id) == ["s1", "s2"], "the rows come back")
    }

    @Test("an agent that is not configured is never called")
    func silentWhenNotConfigured() async {
        let agent = AgentSpy()
        agent.isConfigured = false
        let vm = await makeViewModel(library: makeLibrary(["s1", "s2"]), playlists: RemovalStub(), agent: agent, toast: ToastService())
        await vm.removeTrack(at: 0)
        #expect(vm.lastBadMatchReport == nil)
        #expect(agent.reports.isEmpty)
    }

    @Test("a failed report shows one quiet info toast and keeps the removal")
    func failedReportToasts() async {
        let agent = AgentSpy()
        agent.failure = URLError(.cannotConnectToHost)
        let toast = ToastService()
        let vm = await makeViewModel(library: makeLibrary(["s1", "s2", "s3"]), playlists: RemovalStub(), agent: agent, toast: toast)
        await vm.removeTracks(atDisplayed: [0, 1])
        await vm.lastBadMatchReport?.value
        #expect(agent.reports.count == 2, "each song was tried once, none retried")
        #expect(toast.current?.message == "Couldn't tell Agent about the removal")
        #expect(toast.current?.style == .info)
        #expect(vm.songs.map(\.id) == ["s3"], "the song stays removed")
    }

    // MARK: Player bar

    @Test("the player bar removes the first occurrence, reports, skips and confirms")
    func barRemovalRemovesFirstOccurrence() async {
        let agent = AgentSpy()
        let playlists = RemovalStub()
        let toast = ToastService()
        var skipped = false
        let manager = UndoManager()
        manager.groupsByEvent = false

        manager.beginUndoGrouping()
        let result = await PlaylistBadMatch.removeNowPlaying(
            song: nowPlaying("s2"),
            playlistId: playlistId,
            playlistName: "Mixtape",
            libraryService: makeLibrary(["s1", "s2", "s3", "s2"]),
            playlistService: playlists,
            reporter: agent,
            toastService: toast,
            undoManager: manager,
            skip: { skipped = true }
        )
        manager.endUndoGrouping()

        #expect(result.removed)
        #expect(playlists.removedIndices == [[1]], "the first of the two copies")
        #expect(skipped)
        #expect(toast.current?.message == "Removed from Mixtape")
        #expect(manager.canUndo, "the removal is undoable like the menu's")
    }

    @Test("the player bar's removal tells the agent")
    func barRemovalReports() async {
        let agent = AgentSpy()
        let result = await PlaylistBadMatch.removeNowPlaying(
            song: nowPlaying("s1"),
            playlistId: playlistId,
            playlistName: "Mixtape",
            libraryService: makeLibrary(["s1", "s2"]),
            playlistService: RemovalStub(),
            reporter: agent,
            toastService: ToastService(),
            undoManager: nil,
            skip: {}
        )
        await result.report?.value
        #expect(agent.reports == ["\(playlistId)/s1"])
    }

    @Test("a failed removal from the player bar neither skips, reports nor confirms")
    func barFailureChangesNothing() async {
        let agent = AgentSpy()
        let playlists = RemovalStub()
        playlists.removalFails = true
        let toast = ToastService()
        var skipped = false
        let result = await PlaylistBadMatch.removeNowPlaying(
            song: nowPlaying("s1"),
            playlistId: playlistId,
            playlistName: "Mixtape",
            libraryService: makeLibrary(["s1", "s2"]),
            playlistService: playlists,
            reporter: agent,
            toastService: toast,
            undoManager: nil,
            skip: { skipped = true }
        )
        #expect(!result.removed)
        #expect(result.report == nil)
        #expect(!skipped)
        #expect(agent.reports.isEmpty)
        #expect(toast.current?.style == .error)
    }

    @Test("a song that is no longer in the playlist is left alone")
    func barSongAlreadyGone() async {
        let playlists = RemovalStub()
        var skipped = false
        let result = await PlaylistBadMatch.removeNowPlaying(
            song: nowPlaying("gone"),
            playlistId: playlistId,
            playlistName: "Mixtape",
            libraryService: makeLibrary(["s1", "s2"]),
            playlistService: playlists,
            reporter: AgentSpy(),
            toastService: ToastService(),
            undoManager: nil,
            skip: { skipped = true }
        )
        #expect(!result.removed)
        #expect(playlists.removedIndices.isEmpty)
        #expect(!skipped)
    }
}
