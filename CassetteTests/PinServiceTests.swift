// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
@testable import Cassette

/// Pinning against a real in-memory store. The id is "{type}:{itemId}", so the same server id
/// pinned as an artist and as an album must be two separate pins.
@Suite("PinService — artist pins")
@MainActor
struct PinServiceArtistTests {

    private let serverId = UUID()

    private func makeService() throws -> (service: PinService, container: ModelContainer) {
        let container = try ModelContainer.cassette(inMemory: true)
        return (PinService(modelContainer: container), container)
    }

    private func pinArtist(_ service: PinService, id: String, name: String = "Artist") throws {
        try service.pin(
            itemType: .artist, itemId: id, displayName: name,
            displaySubtitle: "Artist", coverArtId: "ar-\(id)", serverId: serverId
        )
    }

    @Test("Pinning an artist stores it under an artist-prefixed id and reports it pinned")
    func pinArtistRoundTrip() throws {
        let (service, container) = try makeService()
        try pinArtist(service, id: "42", name: "Portishead")

        #expect(service.isPinned(itemType: .artist, itemId: "42"))
        #expect(!service.isPinned(itemType: .album, itemId: "42"))

        let stored = try ModelContext(container).fetch(FetchDescriptor<PinnedItem>())
        #expect(stored.count == 1)
        #expect(stored.first?.id == "artist:42")
        #expect(stored.first?.itemType == "artist")
        #expect(PinnedItemType(rawValue: stored.first?.itemType ?? "") == .artist)
        #expect(stored.first?.displayName == "Portishead")
    }

    @Test("Renaming a pinned item updates the name the pin shows; an unpinned one is left alone")
    func renameUpdatesThePin() throws {
        let (service, container) = try makeService()
        try pinArtist(service, id: "42", name: "Portishead")

        service.updateDisplayName(itemType: .artist, itemId: "42", newName: "Beak>")
        service.updateDisplayName(itemType: .artist, itemId: "nope", newName: "Nobody")

        let stored = try ModelContext(container).fetch(FetchDescriptor<PinnedItem>())
        #expect(stored.map(\.displayName) == ["Beak>"])
    }

    @Test("An artist and an album sharing a server id are separate pins")
    func artistAndAlbumDoNotCollide() throws {
        let (service, _) = try makeService()
        try pinArtist(service, id: "7")
        try service.pin(
            itemType: .album, itemId: "7", displayName: "Dummy",
            displaySubtitle: "Portishead", coverArtId: nil, serverId: serverId
        )
        #expect(service.currentPinnedCount() == 2)

        service.unpin(itemType: .artist, itemId: "7")
        #expect(!service.isPinned(itemType: .artist, itemId: "7"))
        #expect(service.isPinned(itemType: .album, itemId: "7"))
    }

    @Test("Unpinning an artist closes the gap in sort order")
    func unpinRenumbers() throws {
        let (service, container) = try makeService()
        try pinArtist(service, id: "a")
        try pinArtist(service, id: "b")
        try pinArtist(service, id: "c")

        service.unpin(itemType: .artist, itemId: "a")

        let stored = try ModelContext(container).fetch(
            FetchDescriptor<PinnedItem>(sortBy: [SortDescriptor(\PinnedItem.sortOrder)])
        )
        #expect(stored.map(\.itemId) == ["b", "c"])
        #expect(stored.map(\.sortOrder) == [0, 1])
    }

    @Test("Artists count toward the six-pin limit")
    func limitApplies() throws {
        let (service, _) = try makeService()
        for n in 1...6 { try pinArtist(service, id: "\(n)") }

        #expect(throws: PinError.self) { try pinArtist(service, id: "7") }
        #expect(service.currentPinnedCount() == 6)
    }
}
