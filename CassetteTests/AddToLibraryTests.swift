// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Cassette

@MainActor
private func makeService(_ stub: AgentStub) async throws -> LibraryAgentService {
    let service = LibraryAgentService(keychain: MockKeychain(), client: stub.client)
    try await service.save(LibraryAgentConfig(name: "Agent", baseURL: URL(string: "http://192.0.2.10:8080")!, token: "t"))
    return service
}

private let twoCandidates = """
{"candidates":[
  {"id":"c1","kind":"album","title":"Elephunk","artist":"Example Artist","album":"Elephunk","year":2003,"availability":"new"},
  {"id":"c2","kind":"track","title":"Some Song","artist":"Example Artist","availability":"in_library","navidromeAlbumId":"al-1"}
]}
"""

private let c1 = LibraryAgentCandidate(id: "c1", kind: .album, title: "Elephunk", artist: "Example Artist")

private func paths(_ stub: AgentStub) -> [String] { stub.requests.compactMap { $0.url?.path() } }

@Suite("Add to library: finding candidates")
@MainActor
struct AddToLibraryViewModelTests {
    @Test func nothingIsCalledUntilTheUserFinds() async throws {
        let stub = AgentStub()
        let service = try await makeService(stub)
        let model = AddToLibraryViewModel()
        #expect(model.phase == .idle)
        #expect(stub.requests.isEmpty)

        stub.reply(200, twoCandidates)
        await model.find(query: "elephunk", service: service)
        guard case .results(let candidates) = model.phase else {
            Issue.record("expected results, got \(model.phase)")
            return
        }
        #expect(candidates.map(\.id) == ["c1", "c2"])
        #expect(paths(stub) == ["/api/v1/candidates"])
    }

    @Test func noCandidatesIsAnEmptyResult() async throws {
        let stub = AgentStub()
        stub.reply(200, #"{"candidates":[]}"#)
        let model = AddToLibraryViewModel()
        await model.find(query: "zzz", service: try await makeService(stub))
        #expect(model.phase == .results([]))
    }

    @Test func anErrorShowsItsMessageAndTryAgainWorks() async throws {
        let stub = AgentStub()
        let service = try await makeService(stub)
        let model = AddToLibraryViewModel()

        stub.reply(503, #"{"error":{"code":"navidrome_down","message":"Music server unreachable"}}"#)
        await model.find(query: "elephunk", service: service)
        #expect(model.phase == .failed("Music server unreachable"))

        stub.reply(200, twoCandidates)
        await model.find(query: "elephunk", service: service)
        guard case .results(let candidates) = model.phase else {
            Issue.record("expected results after retry, got \(model.phase)")
            return
        }
        #expect(candidates.count == 2)
    }

    @Test func aNewQueryResetsToTheFindRow() async throws {
        let stub = AgentStub()
        stub.reply(200, twoCandidates)
        let model = AddToLibraryViewModel()
        await model.find(query: "elephunk", service: try await makeService(stub))
        #expect(model.phase != .idle)
        model.reset()
        #expect(model.phase == .idle)
    }

    @Test func tracksAndAlbumsAreBothKept() async throws {
        let stub = AgentStub()
        // The agent sends up to 3 tracks, then up to 3 albums.
        let tracks = (1...3).map { #"{"id":"t\#($0)","kind":"track","title":"T\#($0)","artist":"A"}"# }
        let albums = (1...4).map { #"{"id":"a\#($0)","kind":"album","title":"L\#($0)","artist":"A"}"# }
        stub.reply(200, #"{"candidates":[\#((tracks + albums).joined(separator: ","))]}"#)
        let model = AddToLibraryViewModel()
        await model.find(query: "t", service: try await makeService(stub))
        guard case .results(let candidates) = model.phase else {
            Issue.record("no results")
            return
        }
        #expect(candidates.count == 6)
        #expect(candidates.filter { $0.kind == .album }.count == 3)
        // The agent sends tracks first; that order is what the section shows.
        #expect(candidates.map(\.kind) == [.track, .track, .track, .album, .album, .album])
    }

    @Test func subtitlesNameTheAlbumOrTheReleaseType() {
        let track = LibraryAgentCandidate(id: "t", kind: .track, title: "Song", artist: "Artist", album: "Record")
        let bareTrack = LibraryAgentCandidate(id: "t2", kind: .track, title: "Song", artist: "Artist")
        let ep = LibraryAgentCandidate(id: "a", kind: .album, title: "Record", artist: "Artist", year: 2004, recordType: "ep")
        let album = LibraryAgentCandidate(id: "a2", kind: .album, title: "Record", artist: "Artist")
        #expect(AddToLibraryViewModel.subtitle(for: track) == "Artist · Record")
        #expect(AddToLibraryViewModel.subtitle(for: bareTrack) == "Artist")
        #expect(AddToLibraryViewModel.subtitle(for: ep) == "Artist · EP · 2004")
        #expect(AddToLibraryViewModel.subtitle(for: album) == "Artist · Album")
    }
}

@Suite("Add to library: following an addition")
@MainActor
struct AcquisitionTrackerTests {
    private func makeTracker(_ stub: AgentStub, added: @escaping @MainActor (String) -> Void = { _ in }) async throws -> AcquisitionTracker {
        AcquisitionTracker(service: try await makeService(stub), onAdded: added)
    }

    @Test func addingStartsAJobAndPollingFollowsItToDone() async throws {
        let stub = AgentStub()
        var toasts: [String] = []
        let tracker = try await makeTracker(stub) { toasts.append($0) }

        stub.reply(202, #"{"jobId":"j1"}"#)
        try await tracker.start(c1)
        #expect(paths(stub) == ["/api/v1/acquisitions"])
        #expect(tracker.hasUnfinished)
        #expect(AcquisitionTracker.statusText(for: tracker.entry(for: c1)?.job) == "Queued")

        stub.reply(200, #"{"id":"j1","kind":"acquisition","state":"downloading"}"#)
        await tracker.refresh()
        #expect(tracker.entry(for: c1)?.job?.state == .downloading)
        #expect(AcquisitionTracker.statusText(for: tracker.entry(for: c1)?.job) == "Downloading…")
        #expect(toasts.isEmpty)

        stub.reply(200, #"{"id":"j1","kind":"acquisition","state":"done"}"#)
        await tracker.pollUntilSettled(interval: .milliseconds(1))
        #expect(tracker.entry(for: c1)?.job?.state == .done)
        #expect(!tracker.hasUnfinished)
        #expect(toasts == ["Elephunk"])

        // Settled: polling is over, no more requests, and the toast is not repeated.
        let before = stub.requests.count
        await tracker.pollUntilSettled(interval: .milliseconds(1))
        await tracker.refresh()
        #expect(stub.requests.count == before)
        #expect(toasts == ["Elephunk"])
    }

    @Test func partialAndFailedJobsAreLabelled() async throws {
        let stub = AgentStub()
        var toasts: [String] = []
        let tracker = try await makeTracker(stub) { toasts.append($0) }
        stub.reply(202, #"{"jobId":"j1"}"#)
        try await tracker.start(c1)
        stub.reply(200, #"{"id":"j1","kind":"acquisition","state":"partial","landed":3,"total":10}"#)
        await tracker.refresh()
        let partialText = AcquisitionTracker.statusText(for: tracker.entry(for: c1)?.job)
        #expect(partialText.hasSuffix("3/10"))
        #expect(toasts == ["Elephunk"])

        let other = LibraryAgentCandidate(id: "c9", kind: .track, title: "Other", artist: "Someone")
        stub.reply(202, #"{"jobId":"j2"}"#)
        try await tracker.start(other)
        stub.reply(200, #"{"id":"j2","kind":"acquisition","state":"failed","message":"No source found"}"#)
        await tracker.refresh()
        let failed = try #require(tracker.entry(for: other)?.job)
        #expect(AcquisitionTracker.statusText(for: failed) == "Failed")
        #expect(failed.message == "No source found")
        #expect(toasts == ["Elephunk"])
        #expect(!tracker.hasUnfinished)
    }

    @Test func aJobTheAgentForgotEndsAsFailed() async throws {
        let stub = AgentStub()
        let tracker = try await makeTracker(stub)
        stub.reply(202, #"{"jobId":"j1"}"#)
        try await tracker.start(c1)
        stub.reply(404, #"{"error":{"code":"not_found","message":"unknown job"}}"#)
        await tracker.refresh()
        #expect(tracker.entry(for: c1)?.job?.state == .failed)
        #expect(!tracker.hasUnfinished)
    }

    @Test func aTransientErrorKeepsPolling() async throws {
        let stub = AgentStub()
        let tracker = try await makeTracker(stub)
        stub.reply(202, #"{"jobId":"j1"}"#)
        try await tracker.start(c1)
        stub.reply(503, #"{"error":{"code":"navidrome_down","message":"down"}}"#)
        await tracker.refresh()
        #expect(tracker.hasUnfinished)
    }

    @Test func aJobSurvivesANewSearchAndIsFoundAgainByName() async throws {
        let stub = AgentStub()
        let tracker = try await makeTracker(stub)
        stub.reply(202, #"{"jobId":"j1"}"#)
        try await tracker.start(c1)

        // Re-searching gives the same album a new candidate id and different casing.
        let again = LibraryAgentCandidate(id: "c77", kind: .album, title: " elephunk ", artist: "EXAMPLE ARTIST")
        #expect(tracker.entry(for: again)?.jobId == "j1")

        // And adding it twice does not start a second job.
        try await tracker.start(again)
        #expect(paths(stub) == ["/api/v1/acquisitions"])
    }

    @Test func aRefusedStartTracksNothing() async throws {
        let stub = AgentStub()
        let tracker = try await makeTracker(stub)
        stub.reply(401, #"{"error":{"code":"unauthorized","message":"bad token"}}"#)
        await #expect(throws: LibraryAgentError.self) { try await tracker.start(c1) }
        #expect(tracker.entry(for: c1) == nil)
        #expect(!tracker.isStarting(c1))
        #expect(!tracker.hasUnfinished)
    }

    @Test func cancellingEndsPolling() async throws {
        let stub = AgentStub()
        let tracker = try await makeTracker(stub)
        stub.reply(202, #"{"jobId":"j1"}"#)
        try await tracker.start(c1)
        let task = Task { await tracker.pollUntilSettled(interval: .seconds(3600)) }
        task.cancel()
        await task.value // returns instead of waiting out the hour
        #expect(tracker.hasUnfinished)
    }
}
