// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
import ImageIO
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
@testable import Cassette

/// Serves a PNG for every cover path except the ones told to fail, and counts requests per path.
private final class CoverStubProtocol: URLProtocol, @unchecked Sendable {
    static let lock = NSLock()
    nonisolated(unsafe) static var requests: [String: Int] = [:]
    nonisolated(unsafe) static var bodies: [String: Data] = [:]
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg==")!

    static func reset() { lock.withLock { requests = [:]; bodies = [:] } }
    static func serve(_ body: Data, at path: String) { lock.withLock { bodies[path] = body } }
    static func requestCount(_ path: String) -> Int { lock.withLock { requests[path] ?? 0 } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let body = Self.lock.withLock {
            Self.requests[path, default: 0] += 1
            return Self.bodies[path] ?? Self.png
        }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Locks the local cover cache: covers come from disk whenever any usable file is there, and the
/// background prefetch fills the disk without ever saving something that is not an image.
@Suite("Artwork local cache", .serialized)
@MainActor
struct ArtworkLocalCacheTests {
    private let imageData = CoverStubProtocol.png

    private struct Fixture {
        let directory: URL
        let downloads: DownloadService
        let cache: ArtworkImageCache
    }

    private func makeFixture(network: Bool = false) throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("artwork-local-\(UUID().uuidString)", isDirectory: true)
        let downloads = DownloadService(
            serverService: MockServerService(),
            modelContainer: try ModelContainer.cassette(inMemory: true),
            toastService: ToastService(),
            cacheSettings: CacheSettings(),
            baseDirectory: directory
        )
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CoverStubProtocol.self]
        let cache = ArtworkImageCache(
            downloadService: downloads,
            libraryService: CoverTestLibraryService(
                coverBaseURL: network ? URL(string: "http://covers.invalid/cover") : nil
            ),
            revalidationStore: CoverRevalidationStore(fileURL: directory.appendingPathComponent("revalidation.json")),
            session: URLSession(configuration: config)
        )
        return Fixture(directory: directory, downloads: downloads, cache: cache)
    }

    private nonisolated func removeFixture(_ fixture: Fixture) {
        try? FileManager.default.removeItem(at: fixture.directory)
    }

    // MARK: - Larger files on disk

    @Test("a row thumb is decoded from the grid file on disk, not fetched")
    func thumbComesFromGridFile() async throws {
        let fixture = try makeFixture()
        defer { removeFixture(fixture) }
        await fixture.downloads.persistCover(imageData, forId: "album@grid")

        // The library service has no URL to give, so only the disk can answer.
        #expect(await fixture.cache.load(coverArtId: "album", tier: .thumb) != nil)
        #expect(fixture.cache.cachedImage(for: "album", tier: .thumb) != nil)
    }

    @Test("a grid cell is served by a hero file saved by an earlier build")
    func gridComesFromHeroFile() async throws {
        let fixture = try makeFixture()
        defer { removeFixture(fixture) }
        await fixture.downloads.persistCover(imageData, forId: "album@hero")

        #expect(await fixture.cache.load(coverArtId: "album", tier: .grid) != nil)
    }

    @Test("a smaller file is never used for a larger tier")
    func smallerFileIsNotUpscaled() async throws {
        let fixture = try makeFixture()
        defer { removeFixture(fixture) }
        await fixture.downloads.persistCover(imageData, forId: "album@thumb")

        #expect(await fixture.cache.load(coverArtId: "album", tier: .grid) == nil)
    }

    // MARK: - Decode-only tiers

    /// A square PNG of `pixels` × `pixels`, to see what size a tier actually decodes.
    private func squarePNG(_ pixels: Int) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func pixelWidth(_ image: PlatformImage) -> Int {
        #if canImport(UIKit)
        return image.cgImage?.width ?? 0
        #else
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)?.width ?? 0
        #endif
    }

    @Test("a row decodes a grid file at row size, not at the file's size")
    func rowDecodesSmall() async throws {
        let fixture = try makeFixture()
        defer { removeFixture(fixture) }
        await fixture.downloads.persistCover(try squarePNG(600), forId: "album@grid")

        let row = try #require(await fixture.cache.load(coverArtId: "album", tier: .row))
        #expect(pixelWidth(row) == ArtworkTier.row.decodePixels)
        let card = try #require(await fixture.cache.load(coverArtId: "album", tier: .card))
        #expect(pixelWidth(card) == ArtworkTier.card.decodePixels)
    }

    @Test("a row fetched from the server is saved as the thumb file, not a file of its own")
    func rowSavesTheThumbFile() async throws {
        CoverStubProtocol.reset()
        let fixture = try makeFixture(network: true)
        defer { removeFixture(fixture) }

        #expect(await fixture.cache.load(coverArtId: "song", tier: .row) != nil)
        #expect(CoverStubProtocol.requestCount("/cover/song") == 1)
        #expect(await fixture.downloads.localCoverArtURL(forId: "song@thumb") != nil)
        #expect(await fixture.downloads.localCoverArtURL(forId: "song@row") == nil)

        // A thumb then comes from that file, with no second request.
        #expect(await fixture.cache.load(coverArtId: "song", tier: .thumb) != nil)
        #expect(CoverStubProtocol.requestCount("/cover/song") == 1)
    }

    // MARK: - Prefetch

    @Test("prefetch saves missing covers and skips the ones already on disk")
    func prefetchFillsOnlyTheGaps() async throws {
        CoverStubProtocol.reset()
        let fixture = try makeFixture(network: true)
        defer { removeFixture(fixture) }
        await fixture.downloads.persistCover(imageData, forId: "kept@grid")
        await fixture.downloads.persistCover(imageData, forId: "bigger@hero")

        fixture.cache.prefetch(["kept", "bigger", "missing-1", "missing-2"], tier: .grid)
        await fixture.cache.waitForPrefetch()

        #expect(await fixture.downloads.localCoverArtURL(forId: "missing-1@grid") != nil)
        #expect(await fixture.downloads.localCoverArtURL(forId: "missing-2@grid") != nil)
        #expect(CoverStubProtocol.requestCount("/cover/missing-1") == 1)
        #expect(CoverStubProtocol.requestCount("/cover/kept") == 0)
        #expect(CoverStubProtocol.requestCount("/cover/bigger") == 0)
        // Bytes go to disk only: prefetch must not push on-screen covers out of RAM.
        #expect(fixture.cache.cachedImage(for: "missing-1") == nil)
    }

    @Test("prefetch never saves a body that is not an image")
    func prefetchRejectsNonImages() async throws {
        CoverStubProtocol.reset()
        CoverStubProtocol.serve(Data("<subsonic-response status=\"failed\"/>".utf8), at: "/cover/broken")
        let fixture = try makeFixture(network: true)
        defer { removeFixture(fixture) }

        fixture.cache.prefetch(["broken"], tier: .grid)
        await fixture.cache.waitForPrefetch()

        #expect(CoverStubProtocol.requestCount("/cover/broken") == 1)
        #expect(await fixture.downloads.localCoverArtURL(forId: "broken@grid") == nil)
    }

    @Test("a prefetched cover then loads without another request")
    func prefetchedCoverLoadsFromDisk() async throws {
        CoverStubProtocol.reset()
        let fixture = try makeFixture(network: true)
        defer { removeFixture(fixture) }

        fixture.cache.prefetch(["album"], tier: .grid)
        await fixture.cache.waitForPrefetch()
        #expect(await fixture.cache.load(coverArtId: "album", tier: .thumb) != nil)

        #expect(CoverStubProtocol.requestCount("/cover/album") == 1)
    }

    @Test("an unreachable server drops the rest of the queue")
    func unreachableServerStopsPrefetch() async throws {
        let fixture = try makeFixture(network: false)
        defer { removeFixture(fixture) }

        fixture.cache.prefetch((0..<50).map { "album-\($0)" }, tier: .grid)
        await fixture.cache.waitForPrefetch()

        // Returning at all is the point: no worker is left grinding through 50 doomed fetches.
        #expect(await fixture.downloads.localCoverArtURL(forId: "album-49@grid") == nil)
    }
}

/// Locks the order the fetch gate hands out slots.
@Suite("Cover fetch gate")
struct CoverFetchGateTests {
    /// Records the order waiters got their slot.
    private actor Log {
        var order: [String] = []
        func add(_ name: String) { order.append(name) }
    }

    private func waitUntil(_ gate: CoverFetchGate, hasWaiting count: Int) async {
        while await gate.waiting < count { await Task.yield() }
    }

    @Test("covers on screen are served newest first, and prefetch only after them")
    func onScreenNewestFirstThenPrefetch() async {
        let gate = CoverFetchGate(limit: 1)
        let log = Log()
        await gate.acquire()   // the one slot is busy

        var tasks: [Task<Void, Never>] = []
        tasks.append(Task { await gate.acquire(.prefetch); await log.add("prefetch") })
        await waitUntil(gate, hasWaiting: 1)
        for name in ["scrolled-past", "older", "newest"] {
            let expected = await gate.waiting + 1
            tasks.append(Task { await gate.acquire(); await log.add(name) })
            await waitUntil(gate, hasWaiting: expected)
        }

        // Each release hands the slot to exactly one waiter; wait for it to log before the next.
        for served in 1...4 {
            await gate.release()
            while await log.order.count < served { await Task.yield() }
        }
        for task in tasks { await task.value }

        #expect(await log.order == ["newest", "older", "scrolled-past", "prefetch"])
    }

    @Test("prefetch does not take a free slot while a cover on screen is waiting")
    func prefetchYieldsToWaitingOnScreen() async {
        let gate = CoverFetchGate(limit: 1)
        await gate.acquire()
        let onScreen = Task { await gate.acquire() }
        await waitUntil(gate, hasWaiting: 1)

        await gate.release()       // goes straight to the on-screen waiter
        await onScreen.value
        let prefetch = Task { await gate.acquire(.prefetch) }
        await waitUntil(gate, hasWaiting: 1)
        #expect(await gate.waiting == 1)

        await gate.release()
        await prefetch.value
        #expect(await gate.waiting == 0)
    }
}
