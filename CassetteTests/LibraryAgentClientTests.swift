// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Cassette

/// Records requests and answers each with a canned status and body.
nonisolated final class AgentStub: @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private var _status = 200
    private var _body = Data("{}".utf8)

    var requests: [URLRequest] { lock.withLock { _requests } }

    func reply(_ status: Int, _ json: String) {
        lock.withLock {
            _status = status
            _body = Data(json.utf8)
        }
    }

    var client: LibraryAgentClient {
        LibraryAgentClient { [self] request in
            let (status, body) = lock.withLock {
                _requests.append(request)
                return (_status, _body)
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (body, response)
        }
    }
}

@Suite("Library agent client")
struct LibraryAgentClientTests {
    private let config = LibraryAgentConfig(name: "Agent", baseURL: URL(string: "http://192.0.2.10:8080")!, token: "secret")

    @Test func candidatesSendQueryAndBearerToken() async throws {
        let stub = AgentStub()
        stub.reply(200, """
        {"candidates":[
          {"id":"c1","kind":"track","title":"Where Is the Love","artist":"Black Eyed Peas","year":2003,"availability":"new","coverUrl":"https://example.com/c.jpg"},
          {"id":"c2","kind":"album","title":"Elephunk","artist":"Black Eyed Peas","availability":"in_library","navidromeAlbumId":"al-1"}
        ]}
        """)
        let result = try await stub.client.candidates(query: "is the love", config: config)
        #expect(result.map(\.id) == ["c1", "c2"])
        #expect(result[0].kind == .track && result[0].availability == .new && result[0].year == 2003)
        #expect(result[1].availability == .inLibrary && result[1].navidromeAlbumId == "al-1")
        let request = try #require(stub.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        let url = try #require(request.url)
        #expect(url.path() == "/api/v1/candidates")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "q", value: "is the love")))
    }

    @Test func startingAJobPostsJSONAndReturnsItsId() async throws {
        let stub = AgentStub()
        stub.reply(202, #"{"jobId":"j9"}"#)
        let id = try await stub.client.playlistFromSong(songId: "s1", size: 40, config: config)
        #expect(id == "j9")
        let request = try #require(stub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v1/playlists/from-song")
        let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
        #expect(body?["songId"] as? String == "s1")
        #expect(body?["size"] as? Int == 40)
    }

    @Test func aPlaylistFromADescriptionPostsThePrompt() async throws {
        let stub = AgentStub()
        stub.reply(202, #"{"jobId":"j7","state":"running"}"#)
        let id = try await stub.client.playlistFromPrompt("soft morning jazz", config: config)
        #expect(id == "j7")
        let request = try #require(stub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v1/playlists/from-prompt")
        let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
        #expect(body?["prompt"] as? String == "soft morning jazz")
    }

    @Test func jobsDecodeUnknownStatesWithoutFailing() async throws {
        let stub = AgentStub()
        stub.reply(200, #"{"id":"j1","kind":"acquisition","state":"teleporting","landed":3,"total":10}"#)
        let job = try await stub.client.job(id: "j1", config: config)
        #expect(job.state == .unknown && job.kind == .acquisition && job.landed == 3)
        #expect(!job.state.isFinished)
    }

    @Test func albumCompletionDecodesTheReleaseAndDropsBadRows() async throws {
        let stub = AgentStub()
        stub.reply(200, """
        {"candidate":{"id":"c9","kind":"album","title":"Example Album","artist":"Example Artist","availability":"new","trackCount":3},
         "tracks":[
           {"position":1,"title":"One","artist":"Example Artist","durationMs":201000,"availability":"in_library"},
           {"position":2,"title":"Two","availability":"queued"},
           {"title":"no position"},
           {"position":3,"title":"Three","availability":"teleported"}
         ],"message":null}
        """)
        let found = try await stub.client.albumCompletion(albumId: "al 1", config: config)
        #expect(stub.requests.first?.url?.path() == "/api/v1/albums/al%201/completion")
        #expect(found.candidate?.id == "c9" && found.message == nil)
        #expect(found.tracks.map(\.position) == [1, 2, 3])
        #expect(found.tracks.map(\.availability) == [.inLibrary, .queued, .new])
        #expect(found.tracks[0].durationMs == 201000 && found.tracks[1].artist == nil)

        stub.reply(200, #"{"candidate":null,"tracks":[],"message":"No release holds these songs."}"#)
        let none = try await stub.client.albumCompletion(albumId: "al-2", config: config)
        #expect(none.candidate == nil && none.tracks.isEmpty && none.message == "No release holds these songs.")
    }

    @Test func idsInPathsAreEncoded() {
        let url = LibraryAgentClient.url(base: URL(string: "http://192.0.2.10:8080/agent")!, path: ["playlists", "a b/c", "keep"])
        #expect(url.absoluteString == "http://192.0.2.10:8080/agent/api/v1/playlists/a%20b%2Fc/keep")
    }

    @Test func errorsMapToCases() async {
        let stub = AgentStub()
        stub.reply(401, #"{"error":{"code":"unauthorized","message":"bad token"}}"#)
        await #expect(throws: LibraryAgentError.self) { try await stub.client.health(config) }
        do {
            _ = try await stub.client.health(config)
        } catch LibraryAgentError.unauthorized {
        } catch {
            Issue.record("expected unauthorized, got \(error)")
        }
        stub.reply(503, #"{"error":{"code":"navidrome_down","message":"Music server unreachable"}}"#)
        do {
            try await stub.client.reportBadMatch(playlistId: "p", songId: "s", config: config)
            Issue.record("expected a throw")
        } catch LibraryAgentError.unavailable(let message) {
            #expect(message == "Music server unreachable")
        } catch {
            Issue.record("expected unavailable, got \(error)")
        }
    }

    @Test func suggestionsPostLimitAndExcludeAndDropBadRows() async throws {
        let stub = AgentStub()
        stub.reply(200, """
        {"suggestions":[
          {"songId":"s1","title":"One","artist":"A","reason":"close to Two and Three"},
          {"title":"no id"},
          {"songId":"s2"}
        ],"message":null}
        """)
        let answer = try await stub.client.suggestions(playlistId: "pl/1", limit: 5, exclude: ["s9"], config: config)
        #expect(answer.suggestions.map(\.songId) == ["s1", "s2"])
        #expect(answer.suggestions.first?.reason == "close to Two and Three")
        let request = try #require(stub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path(percentEncoded: true) == "/api/v1/playlists/pl%2F1/suggestions")
        let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
        #expect(body?["limit"] as? Int == 5)
        #expect(body?["exclude"] as? [String] == ["s9"])
    }

    @Test func noSuggestionsCarryTheAgentsReason() async throws {
        let stub = AgentStub()
        stub.reply(200, #"{"suggestions":[],"message":"Too few analysed songs."}"#)
        let answer = try await stub.client.suggestions(playlistId: "p", limit: 5, exclude: [], config: config)
        #expect(answer.suggestions.isEmpty && answer.message == "Too few analysed songs.")
    }

    @Test func reportingAnAddPostsPlaylistAndSong() async throws {
        let stub = AgentStub()
        stub.reply(204, "")
        try await stub.client.reportAdded(playlistId: "p1", songId: "s1", config: config)
        let request = try #require(stub.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v1/feedback/added")
        let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: String]
        #expect(body == ["playlistId": "p1", "songId": "s1"])
    }

    @Test func addressesAreParsedLeniently() {
        #expect(LibraryAgentConfig.parseAddress("192.0.2.10:8080")?.absoluteString == "http://192.0.2.10:8080")
        #expect(LibraryAgentConfig.parseAddress("https://agent.example.com")?.host() == "agent.example.com")
        #expect(LibraryAgentConfig.parseAddress("ftp://example.com") == nil)
        #expect(LibraryAgentConfig.parseAddress("  ") == nil)
    }
}

@Suite("Library agent service")
@MainActor
struct LibraryAgentServiceTests {
    @Test func callsBeforeSetupThrowNotConfigured() async {
        let service = LibraryAgentService(keychain: MockKeychain(), client: AgentStub().client)
        do {
            _ = try await service.candidates(for: "x")
            Issue.record("expected a throw")
        } catch LibraryAgentError.notConfigured {
        } catch {
            Issue.record("expected notConfigured, got \(error)")
        }
    }

    @Test func savedConfigSurvivesARelaunchAndForgetClearsIt() async throws {
        let keychain = MockKeychain()
        let config = LibraryAgentConfig(name: " ", baseURL: URL(string: "http://192.0.2.10:8080")!, token: "t")
        try await LibraryAgentService(keychain: keychain, client: AgentStub().client).save(config)

        let relaunched = LibraryAgentService(keychain: keychain, client: AgentStub().client)
        await relaunched.loadPersistedConfig()
        #expect(relaunched.config == config)
        #expect(relaunched.displayName == "Library Agent")
        await relaunched.forget()
        #expect(!relaunched.isConfigured)
    }
}
