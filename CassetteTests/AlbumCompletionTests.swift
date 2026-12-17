// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Cassette

private let release = """
{"candidate":{"id":"c9","kind":"album","title":"Example Album","artist":"Example Artist","availability":"new","trackCount":4},
 "tracks":[
   {"position":1,"title":"One","availability":"in_library"},
   {"position":2,"title":"Two","availability":"new"},
   {"position":3,"title":"Three","availability":"queued"},
   {"position":4,"title":"Four","availability":"new"}
 ],"message":null}
"""

@Suite("Complete album")
@MainActor
struct AlbumCompletionTests {
    private func makeModel(_ stub: AgentStub) async throws -> AlbumCompletionModel {
        let service = LibraryAgentService(keychain: MockKeychain(), client: stub.client)
        try await service.save(LibraryAgentConfig(name: "Agent", baseURL: URL(string: "http://192.0.2.10:8080")!, token: "t"))
        return AlbumCompletionModel(albumId: "al-1", agent: service, tracker: AcquisitionTracker(service: service))
    }

    private func paths(_ stub: AgentStub) -> [String] { stub.requests.compactMap { $0.url?.path() } }

    @Test func nothingIsAskedUntilOpenedThenTheReleaseIsCounted() async throws {
        let stub = AgentStub()
        let model = try await makeModel(stub)
        #expect(!model.isOpen && stub.requests.isEmpty)

        stub.reply(200, release)
        await model.open()
        #expect(paths(stub) == ["/api/v1/albums/al-1/completion"])
        #expect(model.isOpen && model.completion?.candidate?.id == "c9")
        #expect(model.missing.map(\.title) == ["Two", "Four"])
        #expect(model.inLibrary == 1 && model.onTheirWay == 1)
        #expect(model.job == nil && !model.isStarting)

        model.close()
        #expect(!model.isOpen && model.completion == nil)
    }

    @Test func downloadingAddsTheCandidateAndTheJobIsFollowed() async throws {
        let stub = AgentStub()
        let model = try await makeModel(stub)
        stub.reply(200, release)
        await model.open()

        stub.reply(202, #"{"jobId":"j1","state":"queued"}"#)
        await model.downloadMissing()
        #expect(paths(stub).last == "/api/v1/acquisitions")
        let body = try JSONSerialization.jsonObject(with: try #require(stub.requests.last?.httpBody)) as? [String: Any]
        #expect(body?["candidateId"] as? String == "c9")
        #expect(model.job?.jobId == "j1" && model.startError == nil)

        // The same release looked up again (the page reloaded) still shows its download.
        stub.reply(200, release)
        await model.open()
        #expect(model.job?.jobId == "j1")
    }

    @Test func aRefusedDownloadSaysWhy() async throws {
        let stub = AgentStub()
        let model = try await makeModel(stub)
        stub.reply(200, release)
        await model.open()
        stub.reply(503, #"{"error":{"code":"disk_full","message":"Not now: only 10 GB free on the music disk."}}"#)
        await model.downloadMissing()
        #expect(model.job == nil && model.startError == "Not now: only 10 GB free on the music disk.")
    }

    @Test func noReleaseShowsTheAgentsMessageAndNothingCanBeDownloaded() async throws {
        let stub = AgentStub()
        let model = try await makeModel(stub)
        stub.reply(200, #"{"candidate":null,"tracks":[],"message":"Found no release that holds these songs."}"#)
        await model.open()
        #expect(model.completion?.message == "Found no release that holds these songs.")
        await model.downloadMissing()
        #expect(paths(stub) == ["/api/v1/albums/al-1/completion"])
    }

    @Test func anAgentWithoutTheEndpointOrTheAlbumFailsWithAPlainMessage() async throws {
        let stub = AgentStub()
        let model = try await makeModel(stub)
        stub.reply(404, #"{"error":{"code":"not_found","message":"No such album."}}"#)
        await model.open()
        #expect(model.phase == .failed("Agent doesn't know this album, or can't complete albums yet."))
        stub.reply(200, release)
        await model.open()
        #expect(model.completion != nil)
    }

    @Test func theSummaryLeavesOutWhatIsNotThere() {
        #expect(AlbumCompletionModel.summary(inLibrary: 3, missing: 9, onTheirWay: 1) == "You have 3 · 9 missing · 1 on the way")
        #expect(AlbumCompletionModel.summary(inLibrary: 12, missing: 0, onTheirWay: 0) == "You have 12")
    }
}
