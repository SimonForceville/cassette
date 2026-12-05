// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Cassette

/// Stands in for the pause between polls: instead of waiting it changes what the agent stub answers, so
/// each poll sees the next step of a job's life. The last step repeats.
private nonisolated final class PollScript: @unchecked Sendable {
    private let lock = NSLock()
    private let stub: AgentStub
    private let steps: [(Int, String)]
    private var _pauses = 0

    init(_ stub: AgentStub, steps: [(Int, String)]) {
        self.stub = stub
        self.steps = steps
    }

    var pauses: Int { lock.withLock { _pauses } }

    func pause() {
        let step = lock.withLock { () -> (Int, String)? in
            defer { _pauses += 1 }
            return steps.isEmpty ? nil : steps[min(_pauses, steps.count - 1)]
        }
        if let step { stub.reply(step.0, step.1) }
    }
}

private func jobJSON(_ state: String, extra: String = "") -> String {
    #"{"id":"j1","kind":"playlist","state":"\#(state)"\#(extra)}"#
}

@Suite("Playlist from song coordinator")
@MainActor
struct PlaylistFromSongCoordinatorTests {
    private let config = LibraryAgentConfig(name: "Agent", baseURL: URL(string: "http://192.0.2.10:8080")!, token: "secret")

    private final class Recorder {
        var events: [PlaylistFromSongEvent] = []
        var refreshed: [String] = []
    }

    private struct Rig {
        let coordinator: PlaylistFromSongCoordinator
        let stub: AgentStub
        let script: PollScript
        let recorder: Recorder

        var jobPolls: Int { stub.requests.filter { $0.httpMethod == "GET" && $0.url?.path().hasSuffix("/jobs/j1") == true }.count }
        var keeps: [String] { stub.requests.compactMap { $0.url?.path() }.filter { $0.hasSuffix("/keep") } }
    }

    /// `start` is the agent's answer to the request; `steps` are its answers to successive polls.
    private func makeRig(
        start: (Int, String) = (202, #"{"jobId":"j1"}"#),
        steps: [(Int, String)],
        timeout: Duration = .seconds(300)
    ) async throws -> Rig {
        let stub = AgentStub()
        stub.reply(start.0, start.1)
        let service = LibraryAgentService(keychain: MockKeychain(), client: stub.client)
        try await service.save(config)
        let script = PollScript(stub, steps: steps)
        let recorder = Recorder()
        let coordinator = PlaylistFromSongCoordinator(
            agent: service,
            pollInterval: .seconds(3),
            timeout: timeout,
            sleep: { _ in script.pause() },
            refreshPlaylists: { recorder.refreshed.append($0) },
            report: { recorder.events.append($0) }
        )
        return Rig(coordinator: coordinator, stub: stub, script: script, recorder: recorder)
    }

    @Test func pollsUntilDoneThenKeepsRefreshesAndReportsTheNewPlaylist() async throws {
        let rig = try await makeRig(steps: [
            (200, jobJSON("running")),
            (200, jobJSON("done", extra: #","playlistId":"p1","name":"Late Night Mix""#)),
        ])
        await rig.coordinator.start(songId: "s1", songTitle: "Song").value

        #expect(rig.recorder.events == [
            .started(songTitle: "Song"),
            .created(playlistId: "p1", name: "Late Night Mix"),
        ])
        #expect(rig.jobPolls == 2)
        #expect(rig.keeps == ["/api/v1/playlists/p1/keep"])
        #expect(rig.recorder.refreshed == ["p1"])
        #expect(rig.coordinator.activeCount == 0)
    }

    @Test func aDescriptionIsPostedPolledKeptAndReportedWithTheAgentsNote() async throws {
        let rig = try await makeRig(steps: [
            (200, jobJSON("running")),
            (200, jobJSON("done", extra: #","playlistId":"p2","name":"Cool Jazz","message":"Low energy was relaxed.""#)),
        ])
        await rig.coordinator.start(prompt: "soft morning jazz").value

        let start = try #require(rig.stub.requests.first)
        #expect(start.url?.path() == "/api/v1/playlists/from-prompt")
        let body = try JSONSerialization.jsonObject(with: try #require(start.httpBody)) as? [String: Any]
        #expect(body?["prompt"] as? String == "soft morning jazz")
        #expect(rig.recorder.events == [
            .startedFromPrompt,
            .created(playlistId: "p2", name: "Cool Jazz", note: "Low energy was relaxed."),
        ])
        #expect(rig.keeps == ["/api/v1/playlists/p2/keep"])
        #expect(rig.recorder.refreshed == ["p2"])
    }

    @Test func aDescriptionTheAgentCannotFollowReportsItsAnswer() async throws {
        let rig = try await makeRig(steps: [
            (200, jobJSON("failed", extra: #","message":"No tracks fit those words.""#)),
        ])
        await rig.coordinator.start(prompt: "polka").value

        #expect(rig.recorder.events == [.startedFromPrompt, .failed("No tracks fit those words.")])
        #expect(rig.keeps.isEmpty)
    }

    @Test func anAgentWithoutTheEndpointSaysSoInsteadOfForgotten() async throws {
        let rig = try await makeRig(start: (404, #"{"error":{"code":"not_found","message":"Not found."}}"#), steps: [])
        await rig.coordinator.start(prompt: "soft morning jazz").value

        #expect(rig.recorder.events == [.failed("The library agent can't build playlists from a description yet.")])
        #expect(rig.jobPolls == 0)
    }

    @Test func aFailedJobReportsItsMessageAndKeepsNothing() async throws {
        let rig = try await makeRig(steps: [
            (200, jobJSON("failed", extra: #","message":"No similar songs found""#)),
        ])
        await rig.coordinator.start(songId: "s1", songTitle: "Song").value

        #expect(rig.recorder.events == [.started(songTitle: "Song"), .failed("No similar songs found")])
        #expect(rig.keeps.isEmpty)
        #expect(rig.recorder.refreshed.isEmpty)
    }

    @Test func aDoneJobWithoutAPlaylistIsAFailure() async throws {
        let rig = try await makeRig(steps: [(200, jobJSON("done"))])
        await rig.coordinator.start(songId: "s1", songTitle: "Song").value

        guard case .failed = rig.recorder.events.last else {
            Issue.record("expected a failure, got \(rig.recorder.events)")
            return
        }
        #expect(rig.keeps.isEmpty)
    }

    @Test func anAgentErrorOnStartIsReportedAndNothingIsPolled() async throws {
        let rig = try await makeRig(
            start: (503, #"{"error":{"code":"navidrome_down","message":"Music server unreachable"}}"#),
            steps: []
        )
        await rig.coordinator.start(songId: "s1", songTitle: "Song").value

        #expect(rig.recorder.events == [.failed("Music server unreachable")])
        #expect(rig.script.pauses == 0)
        #expect(rig.coordinator.activeCount == 0)
    }

    @Test func aJobThatNeverFinishesStopsPollingAfterTheTimeout() async throws {
        let rig = try await makeRig(steps: [(200, jobJSON("running"))], timeout: .seconds(9))
        await rig.coordinator.start(songId: "s1", songTitle: "Song").value

        #expect(rig.recorder.events == [.started(songTitle: "Song"), .stillWorking])
        #expect(rig.jobPolls == 3)
        #expect(rig.keeps.isEmpty)
    }

    @Test func aDroppedPollIsRetried() async throws {
        let rig = try await makeRig(steps: [
            (503, ""),
            (200, jobJSON("done", extra: #","playlistId":"p1","name":"Mix""#)),
        ])
        await rig.coordinator.start(songId: "s1", songTitle: "Song").value

        #expect(rig.recorder.events.last == .created(playlistId: "p1", name: "Mix"))
        #expect(rig.jobPolls == 2)
    }

    @Test func repeatedPollFailuresEndTheRequest() async throws {
        let rig = try await makeRig(steps: [(503, #"{"error":{"message":"Music server unreachable"}}"#)])
        await rig.coordinator.start(songId: "s1", songTitle: "Song").value

        #expect(rig.recorder.events == [.started(songTitle: "Song"), .failed("Music server unreachable")])
        #expect(rig.jobPolls == PlaylistFromSongCoordinator.maxConsecutivePollFailures)
    }

    @Test func anUnknownJobEndsTheRequestAtOnce() async throws {
        let rig = try await makeRig(steps: [(404, "")])
        await rig.coordinator.start(songId: "s1", songTitle: "Song").value

        #expect(rig.jobPolls == 1)
        #expect(rig.recorder.events.last == .failed(LibraryAgentError.notFound.localizedDescription))
    }

    @Test func requestsAreIndependent() async throws {
        // One canned answer that is both a started-job reply and a finished job, so the two
        // requests don't depend on which of them the stub has moved on for.
        let rig = try await makeRig(
            start: (200, jobJSON("done", extra: #","jobId":"j1","playlistId":"p1","name":"Mix""#)),
            steps: []
        )
        let first = rig.coordinator.start(songId: "s1", songTitle: "One")
        let second = rig.coordinator.start(songId: "s2", songTitle: "Two")
        #expect(rig.coordinator.activeCount == 2)
        await first.value
        await second.value

        #expect(rig.recorder.events.filter { if case .created = $0 { true } else { false } }.count == 2)
        #expect(rig.coordinator.activeCount == 0)
    }
}
