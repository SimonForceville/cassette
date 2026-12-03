// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import SwiftSonic
@testable import Cassette

/// A server that answers from a table of canned bodies keyed by endpoint name (`getAlbum`, ...) and
/// records every request, so tests can count round trips. Anything not in the table answers a bare
/// `ok`. An optional gate lets a test hold one endpoint until another has been asked for.
final class PageCacheTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [String: Data] = [:]
    private var log: [String] = []
    private var gates: [String: (waitingFor: String, continuation: CheckedContinuation<Void, Never>?)] = [:]
    private var arrived: Set<String> = []

    static let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)

    func set(_ endpoint: String, _ body: Data) { lock.withLock { bodies[endpoint] = body } }

    /// `endpoint` does not answer until a request for `waitingFor` has been seen.
    func hold(_ endpoint: String, until waitingFor: String) {
        lock.withLock { gates[endpoint] = (waitingFor, nil) }
    }

    var requests: [String] { lock.withLock { log } }
    func count(_ endpoint: String) -> Int { lock.withLock { log.filter { $0 == endpoint }.count } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let endpoint = (request.url?.lastPathComponent ?? "").replacingOccurrences(of: ".view", with: "")
        let release: [CheckedContinuation<Void, Never>] = lock.withLock {
            log.append(endpoint)
            arrived.insert(endpoint)
            // Anything held for this endpoint can go.
            var ready: [CheckedContinuation<Void, Never>] = []
            for (name, gate) in gates where gate.waitingFor == endpoint {
                if let continuation = gate.continuation { ready.append(continuation) }
                gates[name] = (gate.waitingFor, nil)
            }
            return ready
        }
        release.forEach { $0.resume() }

        let mustWait: Bool = lock.withLock {
            guard let gate = gates[endpoint] else { return false }
            return !arrived.contains(gate.waitingFor)
        }
        if mustWait {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow: Bool = lock.withLock {
                    guard let gate = gates[endpoint] else { return true }
                    if arrived.contains(gate.waitingFor) { return true }
                    gates[endpoint] = (gate.waitingFor, continuation)
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        }

        let body = lock.withLock { bodies[endpoint] ?? Self.ok }
        let url = request.url ?? URL(string: "https://stub.example.com")!
        return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

/// Hands services a real `SwiftSonicClient` on a `PageCacheTransport` and an active server, so
/// the tests drive the real decoding, the real cache wiring and the real service code.
@MainActor
final class PageCacheServerStub: ServerServiceProtocol {
    let state = ServerState()
    let transport: PageCacheTransport

    init(transport: PageCacheTransport = PageCacheTransport(), isOnline: Bool = true) {
        self.transport = transport
        state.isOnline = isOnline
        state.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "S", baseURL: "https://s.example.com", username: "u", isActive: true
        ))
    }

    var serverId: UUID { state.activeServer?.id ?? UUID() }

    func makeSwiftSonicClient() async throws -> SwiftSonicClient {
        SwiftSonicClient(
            configuration: ServerConfiguration(
                serverURL: URL(string: "https://stub.example.com")!, username: "u", password: "p"
            ),
            transport: transport,
            retryPolicy: .none
        )
    }

    func addServer(displayName: String, baseURL: String, username: String, password: String, customHeaders: [String: String]) async throws {}
    func removeServer(id: UUID) async throws {}
    func setActiveServer(id: UUID) async throws {}
    func updateCustomHeaders(_ headers: [String: String], forServer id: UUID) async throws {}
    func updateServer(id: UUID, displayName: String, baseURL: String, username: String, password: String, customHeaders: [String: String]) async throws {}
    func setMusicFolderScope(serverId: UUID, folderId: String?) async throws {}
    func setHiddenPlaylistKinds(serverId: UUID, kinds: Set<PlaylistKind>) async throws {}
    func setPlaylistKindHidden(serverId: UUID, kind: PlaylistKind, isHidden: Bool) async throws {}
    func setAudioMuseConfig(serverId: UUID, urlString: String?, token: String?) async throws {}
    func testConnection() async throws {}
    func testConnection(url: String, username: String, password: String, customHeaders: [String: String]) async throws {}
    func activeCredentials() async throws -> ServerCredentials { throw URLError(.unknown) }
    func loadPersistedState() async {}
}

/// Real services over a `PageCacheServerStub`, sharing one `PageCache` the way `AppContainer` wires them.
@MainActor
struct PageCacheRig {
    let server: PageCacheServerStub
    let pages: PageCache
    let library: LibraryService
    let playlists: PlaylistService
    let downloads: DownloadService

    var transport: PageCacheTransport { server.transport }
    var serverId: UUID { server.serverId }

    init(pages: PageCache = PageCache(), isOnline: Bool = true) throws {
        let server = PageCacheServerStub(isOnline: isOnline)
        let container = try ModelContainer.cassette(inMemory: true)
        let downloads = DownloadService(
            serverService: server,
            modelContainer: container,
            toastService: ToastService(),
            cacheSettings: CacheSettings()
        )
        self.server = server
        self.pages = pages
        self.downloads = downloads
        self.library = LibraryService(
            serverService: server,
            modelContainer: container,
            downloadService: downloads,
            statsService: StatsService(modelContainer: container),
            pages: pages
        )
        self.playlists = PlaylistService(
            serverService: server,
            modelContainer: container,
            downloadService: downloads,
            pages: pages
        )
    }
}

// MARK: - Canned server bodies

enum PageCacheJSON {
    private static func wrap(_ payload: String) -> Data {
        Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1",\#(payload)}}"#.utf8)
    }

    private static func songs(_ ids: [String], album: String?) -> String {
        ids.map { id in
            let albumPart = album.map { #","albumId":"\#($0)","album":"Album","artistId":"ar-1","artist":"Artist""# } ?? ""
            return #"{"id":"\#(id)","title":"Title \#(id)","isDir":false,"duration":100\#(albumPart)}"#
        }.joined(separator: ",")
    }

    static func album(id: String = "al-1", name: String = "Album", songs ids: [String]) -> Data {
        wrap(#""album":{"id":"\#(id)","name":"\#(name)","artist":"Artist","artistId":"ar-1","songCount":\#(ids.count),"duration":\#(ids.count * 100),"coverArt":"\#(id)","song":[\#(songs(ids, album: id))]}"#)
    }

    static func artist(id: String = "ar-1", name: String = "Artist", albums ids: [String]) -> Data {
        let albums = ids.map { #"{"id":"\#($0)","name":"Album \#($0)","artist":"\#(name)","artistId":"\#(id)","songCount":3,"duration":300,"year":2020,"coverArt":"\#($0)"}"# }
        return wrap(#""artist":{"id":"\#(id)","name":"\#(name)","albumCount":\#(ids.count),"coverArt":"\#(id)","album":[\#(albums.joined(separator: ","))]}"#)
    }

    static func playlist(id: String = "pl-1", name: String = "Mixtape", songs ids: [String]) -> Data {
        wrap(#""playlist":{"id":"\#(id)","name":"\#(name)","songCount":\#(ids.count),"duration":\#(ids.count * 100),"entry":[\#(songs(ids, album: nil))]}"#)
    }

    static func starred(songs ids: [String], artistId: String = "ar-1") -> Data {
        let entries = ids.map { #"{"id":"\#($0)","title":"Title \#($0)","isDir":false,"duration":100,"artistId":"\#(artistId)","artist":"Artist"}"# }
        return wrap(#""starred2":{"song":[\#(entries.joined(separator: ","))]}"#)
    }

    static let artistInfo = wrap(#""artistInfo2":{"biography":"A bio"}"#)

    static let failure = Data(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":0,"message":"nope"}}}"#.utf8)
}
