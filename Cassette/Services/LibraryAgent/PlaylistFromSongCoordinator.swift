// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// What the user should hear about while the agent builds a playlist, from a song or from a description.
nonisolated enum PlaylistFromSongEvent: Equatable, Sendable {
    /// The agent accepted the request and is working on it.
    case started(songTitle: String)
    /// The same, for a playlist described in words.
    case startedFromPrompt
    /// The playlist exists on the music server. `note` is what the agent said about it, if anything
    /// (a description it could only partly follow, say).
    case created(playlistId: String, name: String, note: String? = nil)
    /// The agent is taking longer than the app will wait; the playlist may still turn up later.
    case stillWorking
    case failed(String)
}

/// Builds playlists with the library agent, from a song or from a description in words: starts the
/// job, polls it until it finishes, keeps the playlist, and reports each step.
///
/// The app owns one of these, so a poll survives the context menu that started it. Each request gets
/// its own task, and a task ends as soon as its job does. Nothing here touches the toast, the
/// playlist list or navigation: those are the `report` and `refreshPlaylists` closures, so tests can
/// watch them.
@MainActor
final class PlaylistFromSongCoordinator {
    /// How long a request may keep polling before it reports `.stillWorking`.
    nonisolated static let defaultTimeout: Duration = .seconds(300)
    nonisolated static let defaultPollInterval: Duration = .seconds(3)
    /// Poll failures in a row that end a request. A dropped connection must not lose a job that is fine.
    static let maxConsecutivePollFailures = 3

    private let agent: LibraryAgentService
    private let pollInterval: Duration
    private let timeout: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let refreshPlaylists: (_ playlistId: String) async -> Void
    private let report: (PlaylistFromSongEvent) -> Void

    private var tasks: [UUID: Task<Void, Never>] = [:]

    /// What a playlist is built from.
    private enum Seed {
        case song(id: String, title: String)
        case prompt(String)

        var isPrompt: Bool {
            if case .prompt = self { true } else { false }
        }
    }

    /// Requests still being polled.
    var activeCount: Int { tasks.count }

    init(
        agent: LibraryAgentService,
        pollInterval: Duration = PlaylistFromSongCoordinator.defaultPollInterval,
        timeout: Duration = PlaylistFromSongCoordinator.defaultTimeout,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        refreshPlaylists: @escaping (_ playlistId: String) async -> Void,
        report: @escaping (PlaylistFromSongEvent) -> Void
    ) {
        self.agent = agent
        self.pollInterval = max(pollInterval, .milliseconds(1))
        self.timeout = timeout
        self.sleep = sleep
        self.refreshPlaylists = refreshPlaylists
        self.report = report
    }

    /// Starts building a playlist from `songId` and returns at once. The returned task finishes when
    /// the request does; the app ignores it, tests await it.
    @discardableResult
    func start(songId: String, songTitle: String) -> Task<Void, Never> {
        start(.song(id: songId, title: songTitle))
    }

    /// Starts building a playlist the user described in words ("soft morning jazz") and returns at
    /// once, like `start(songId:songTitle:)`.
    @discardableResult
    func start(prompt: String) -> Task<Void, Never> {
        start(.prompt(prompt))
    }

    private func start(_ seed: Seed) -> Task<Void, Never> {
        let key = UUID()
        let task = Task { [weak self] in
            await self?.run(seed)
            self?.tasks[key] = nil
        }
        tasks[key] = task
        return task
    }

    private func run(_ seed: Seed) async {
        let jobId: String
        do {
            switch seed {
            case .song(let id, _): jobId = try await agent.playlistFromSong(songId: id)
            case .prompt(let prompt): jobId = try await agent.playlistFromPrompt(prompt)
            }
        } catch LibraryAgentError.notFound where seed.isPrompt {
            // Not "the agent forgot this item": an agent that predates the endpoint answers 404 too.
            report(.failed(String(localized: "The library agent can't build playlists from a description yet.")))
            return
        } catch {
            fail(with: error)
            return
        }
        switch seed {
        case .song(_, let title): report(.started(songTitle: title))
        case .prompt: report(.startedFromPrompt)
        }

        // Counted in polls rather than measured on a clock, so the wait is the same however the
        // sleeping is done.
        let maxPolls = min(10_000, max(1, Int((timeout / pollInterval).rounded(.up))))
        var failedPolls = 0
        for _ in 0..<maxPolls {
            do {
                try await sleep(pollInterval)
            } catch {
                return // cancelled
            }
            let job: LibraryAgentJob
            do {
                job = try await agent.job(id: jobId)
                failedPolls = 0
            } catch {
                if Task.isCancelled { return }
                failedPolls += 1
                if failedPolls >= Self.maxConsecutivePollFailures || !Self.isWorthRetrying(error) {
                    fail(with: error)
                    return
                }
                continue
            }
            if job.state.isFinished {
                await finish(job)
                return
            }
        }
        report(.stillWorking)
    }

    private func finish(_ job: LibraryAgentJob) async {
        guard job.state != .failed else {
            let message = job.message.flatMap { $0.isEmpty ? nil : $0 }
                ?? String(localized: "The library agent couldn't build the playlist.")
            report(.failed(message))
            return
        }
        guard let playlistId = job.playlistId, !playlistId.isEmpty else {
            report(.failed(String(localized: "The library agent finished without making a playlist.")))
            return
        }
        // The agent drops its own suggestions after a while; one the user asked for stays.
        do {
            try await agent.keepPlaylist(id: playlistId)
        } catch {
            Logger.integrations.error("[AGENT] couldn't keep playlist \(playlistId, privacy: .private): \(error.localizedDescription, privacy: .public)")
        }
        await refreshPlaylists(playlistId)
        let trimmed = job.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let note = job.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        report(.created(
            playlistId: playlistId,
            name: trimmed.isEmpty ? String(localized: "Playlist") : trimmed,
            note: note.isEmpty ? nil : note
        ))
    }

    private func fail(with error: any Error) {
        Logger.integrations.error("[AGENT] building a playlist failed: \(error.localizedDescription, privacy: .public)")
        report(.failed(error.localizedDescription))
    }

    /// A job the agent doesn't know, or a token it refuses, will not get better by asking again.
    private static func isWorthRetrying(_ error: any Error) -> Bool {
        switch error as? LibraryAgentError {
        case .notFound, .unauthorized, .notConfigured: false
        default: true
        }
    }
}
