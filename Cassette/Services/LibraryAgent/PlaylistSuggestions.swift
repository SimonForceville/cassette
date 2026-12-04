// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation
import OSLog
import SwiftSonic

/// What the suggestions panel needs from the library agent, so a test can stand in for it.
@MainActor
protocol PlaylistSuggesting: AnyObject {
    var displayName: String { get }
    func suggestions(playlistId: String, limit: Int, exclude: [String]) async throws -> LibraryAgentSuggestions
    func reportAdded(playlistId: String, songId: String) async throws
    func reportBadMatch(playlistId: String, songId: String) async throws
}

extension LibraryAgentService: PlaylistSuggesting {}

/// A library song the agent suggested for the playlist, read from the music server so it plays like any other.
struct PlaylistSuggestion: Identifiable, Equatable, Sendable {
    let song: DisplayableSong
    let reason: String?
    var id: String { song.id }
}

/// "Suggest New Adds" on a playlist page: asks the library agent for a few library songs that would fit,
/// lets the user listen to them, and adds the ones they keep.
///
/// Each batch leaves out every song shown before in this panel, so "Suggest More" brings new ones.
/// Adding a song appends it to the playlist through the music server, then tells the agent so it keeps
/// it; "Not for This Playlist" tells the agent it doesn't fit, as removing a song from a playlist does.
/// Telling the agent never holds the edit up and is never retried.
@MainActor
@Observable
final class PlaylistSuggestionsModel {
    static let batchSize = 5

    enum Phase: Equatable {
        /// The panel is closed.
        case idle
        case loading
        case loaded
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var suggestions: [PlaylistSuggestion] = []
    /// Why the agent had nothing to suggest, when it said.
    private(set) var emptyMessage: String?
    /// Songs being added right now; their buttons are disabled.
    private(set) var addingIds: Set<String> = []

    var isOpen: Bool { phase != .idle }
    var agentName: String { agent.displayName }

    /// The latest report to the agent, so a test can await it instead of sleeping.
    @ObservationIgnored private(set) var lastReport: Task<Void, Never>?
    /// Every song shown since the panel opened: sent as `exclude`, so a new batch is new.
    @ObservationIgnored private var shownIds: [String] = []
    /// Bumped by `close()`, so an answer that arrives after the panel closed is dropped.
    @ObservationIgnored private var generation = 0

    private let playlistId: String
    private let agent: any PlaylistSuggesting
    private let libraryService: any LibraryServiceProtocol
    private let playlistService: any PlaylistServiceProtocol
    private let toastService: ToastService

    init(
        playlistId: String,
        agent: any PlaylistSuggesting,
        libraryService: any LibraryServiceProtocol,
        playlistService: any PlaylistServiceProtocol,
        toastService: ToastService
    ) {
        self.playlistId = playlistId
        self.agent = agent
        self.libraryService = libraryService
        self.playlistService = playlistService
        self.toastService = toastService
    }

    /// Asks for the next batch, replacing the songs on screen. `inPlaylist` are the playlist's songs,
    /// which are never shown even if the agent offers them.
    func fetch(inPlaylist: Set<String>) async {
        guard phase != .loading else { return }
        phase = .loading
        let generation = generation
        let answer: LibraryAgentSuggestions
        do {
            answer = try await agent.suggestions(playlistId: playlistId, limit: Self.batchSize, exclude: shownIds)
        } catch {
            Logger.integrations.error("[AGENT] suggestions failed: \(error.localizedDescription, privacy: .public)")
            guard generation == self.generation else { return } // closed meanwhile
            phase = .failed(error.localizedDescription)
            return
        }

        guard generation == self.generation else { return }
        var seen = Set(shownIds).union(inPlaylist)
        let fresh = answer.suggestions.filter { seen.insert($0.songId).inserted }.prefix(Self.batchSize)
        shownIds += fresh.map(\.songId)
        let resolved = await resolve(Array(fresh))
        guard generation == self.generation else { return } // closed meanwhile
        suggestions = resolved
        let message = answer.message?.trimmingCharacters(in: .whitespacesAndNewlines)
        emptyMessage = (message?.isEmpty ?? true) ? nil : message
        phase = .loaded
    }

    /// Closes the panel. The next open starts afresh.
    func close() {
        generation += 1
        phase = .idle
        suggestions = []
        emptyMessage = nil
        shownIds = []
    }

    /// Appends the song to the playlist, then tells the agent. The row leaves the panel once the server
    /// has the song; a failed add keeps it.
    func add(_ suggestion: PlaylistSuggestion, playlistName: String) async {
        guard !addingIds.contains(suggestion.id) else { return }
        addingIds.insert(suggestion.id)
        defer { addingIds.remove(suggestion.id) }
        do {
            try await playlistService.addTracks(playlistId: playlistId, songs: [suggestion.song.asSong()])
        } catch {
            Logger.playlist.error("PlaylistSuggestions: add failed for playlist \(self.playlistId, privacy: .public): \(error)")
            toastService.showError(String(localized: "Failed to add to \(playlistName)"))
            return
        }
        suggestions.removeAll { $0.id == suggestion.id }
        // The open playlist page reloads on this, and so does the playlist list's count.
        postPlaylistContentsChanged(playlistId: playlistId)
        toastService.showConfirmation(String(localized: "Added to \(playlistName)"), subtitle: suggestion.song.title,
                                      coverArtId: suggestion.song.coverArtId)
        let playlistId = playlistId, agent = agent
        lastReport = Task {
            do {
                try await agent.reportAdded(playlistId: playlistId, songId: suggestion.id)
            } catch {
                Logger.integrations.error("[AGENT] couldn't report an added suggestion: \(error.localizedDescription, privacy: .public)")
                self.toastService.show(String(localized: "Couldn't tell \(agent.displayName) about the addition"), style: .info)
            }
        }
    }

    /// Takes the song off the panel and tells the agent it doesn't fit this playlist.
    func reject(_ suggestion: PlaylistSuggestion) {
        suggestions.removeAll { $0.id == suggestion.id }
        let playlistId = playlistId, agent = agent
        lastReport = Task {
            do {
                try await agent.reportBadMatch(playlistId: playlistId, songId: suggestion.id)
            } catch {
                Logger.integrations.error("[AGENT] couldn't report a rejected suggestion: \(error.localizedDescription, privacy: .public)")
                self.toastService.show(String(localized: "Couldn't tell \(agent.displayName) about it"), style: .info)
            }
        }
    }

    /// Reads each suggested song from the music server, in the agent's order. A song the server no longer
    /// has is left out.
    private func resolve(_ items: [LibraryAgentSuggestion]) async -> [PlaylistSuggestion] {
        let library = libraryService
        let songs = await withTaskGroup(of: (Int, Song?).self) { group in
            for (index, item) in items.enumerated() {
                group.addTask {
                    do {
                        return (index, try await library.song(id: item.songId))
                    } catch {
                        Logger.integrations.error("[AGENT] suggested song isn't on the server: \(error.localizedDescription, privacy: .public)")
                        return (index, nil)
                    }
                }
            }
            var byIndex: [Int: Song] = [:]
            for await (index, song) in group {
                if let song { byIndex[index] = song }
            }
            return byIndex
        }
        return items.enumerated().compactMap { index, item in
            guard let song = songs[index] else { return nil }
            let reason = item.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            return PlaylistSuggestion(song: DisplayableSong(from: song), reason: (reason?.isEmpty ?? true) ? nil : reason)
        }
    }
}
