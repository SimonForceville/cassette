// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import OSLog

/// One playlist that contains a given song.
nonisolated struct PlaylistMembership: Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let coverArt: String?
    let songCount: Int
    /// How many times the song appears in the playlist.
    let occurrences: Int
}

/// The answer to "which playlists contain this song?".
nonisolated struct MembershipResult: Sendable, Equatable {
    /// Sorted by name.
    let playlists: [PlaylistMembership]
    /// When the index was last refreshed successfully; nil when it never was.
    let asOf: Date?
    /// True when the refresh failed and this comes from the saved snapshot (or there is nothing at all).
    let isStale: Bool
}

/// Answers "which playlists contain this song?" for one server at a time.
///
/// Subsonic has no such call, so the index holds every playlist's song ids. A lookup lists the playlists
/// once and refetches only those whose `changed` or `songCount` moved, so the answer is correct as of that
/// call and a warm lookup costs one request. The index is saved per server, so a lookup while offline still
/// answers from the last known state.
actor PlaylistMembershipIndex {
    typealias ProgressHandler = @Sendable (_ done: Int, _ total: Int) -> Void

    /// Refetches in flight at once during a refresh.
    nonisolated static let maxConcurrentFetches = 4

    // MARK: - Stored shape

    nonisolated struct Entry: Codable, Sendable, Equatable {
        var id: String
        var name: String
        var coverArt: String?
        var songCount: Int
        var changed: Date?
        var songIds: [String]
    }

    nonisolated struct Snapshot: Codable, Sendable, Equatable {
        var refreshedAt: Date
        var playlists: [String: Entry]
    }

    // MARK: - Dependencies

    private let listPlaylists: @Sendable () async throws -> [Playlist]
    private let fetchPlaylist: @Sendable (String) async throws -> PlaylistWithSongs
    private let activeServerId: @Sendable () async -> UUID?
    private let directory: URL?

    // MARK: - State

    private var snapshots: [UUID: Snapshot] = [:]
    private var loadedFromDisk: Set<UUID> = []
    private var inFlight: [UUID: Task<Bool, Never>] = [:]
    private var progressObservers: [UUID: [UUID: ProgressHandler]] = [:]
    /// Lookups that joined a refresh already running instead of starting one. Read by tests.
    private(set) var coalescedLookups = 0

    init(
        listPlaylists: @escaping @Sendable () async throws -> [Playlist],
        fetchPlaylist: @escaping @Sendable (String) async throws -> PlaylistWithSongs,
        activeServerId: @escaping @Sendable () async -> UUID?,
        directory: URL?
    ) {
        self.listPlaylists = listPlaylists
        self.fetchPlaylist = fetchPlaylist
        self.activeServerId = activeServerId
        self.directory = directory
    }

    /// The index wired to the app's server: SwiftSonic for the two calls, Caches for the saved snapshots.
    nonisolated static func make(serverService: any ServerServiceProtocol, directory: URL?) -> PlaylistMembershipIndex {
        let provider = ClientProvider(serverService: serverService)
        return PlaylistMembershipIndex(
            listPlaylists: { try await provider.client().getPlaylists() },
            fetchPlaylist: { id in try await provider.client().getPlaylist(id: id) },
            activeServerId: { await provider.activeServerId() },
            directory: directory
        )
    }

    /// `<Caches>/app.cassette/playlist-membership`.
    nonisolated static var defaultDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("app.cassette/playlist-membership", isDirectory: true)
    }

    // MARK: - Lookup

    /// The answer from the saved snapshot, without any network. Nil when the active server has none.
    func cached(containing songId: String) async -> MembershipResult? {
        guard let server = await activeServerId(), let snapshot = snapshot(for: server) else { return nil }
        return Self.result(from: snapshot, containing: songId, isStale: false)
    }

    /// Refreshes the index (one list call, refetching only what changed) and answers from it. If the list
    /// call fails, answers from the saved snapshot with `isStale` set. Concurrent lookups share one refresh.
    func playlists(containing songId: String, progress: ProgressHandler? = nil) async -> MembershipResult {
        guard let server = await activeServerId() else {
            return MembershipResult(playlists: [], asOf: nil, isStale: true)
        }
        let observerId = UUID()
        if let progress { progressObservers[server, default: [:]][observerId] = progress }

        let task: Task<Bool, Never>
        if let running = inFlight[server] {
            coalescedLookups += 1
            task = running
        } else {
            task = Task { await self.refresh(server: server) }
            inFlight[server] = task
        }
        let refreshed = await task.value
        progressObservers[server]?[observerId] = nil

        let snapshot = snapshot(for: server)
        return Self.result(
            from: snapshot ?? Snapshot(refreshedAt: .distantPast, playlists: [:]),
            asOf: snapshot?.refreshedAt,
            containing: songId,
            isStale: !refreshed
        )
    }

    // MARK: - Refresh

    /// Returns false when the playlist list could not be fetched (the snapshot is left as it was).
    private func refresh(server: UUID) async -> Bool {
        defer { inFlight[server] = nil }
        let listed: [Playlist]
        do {
            listed = try await listPlaylists()
        } catch {
            Logger.playlist.error("PlaylistMembershipIndex: could not list playlists: \(error.localizedDescription, privacy: .public)")
            return false
        }

        let old = snapshot(for: server)?.playlists ?? [:]
        // Empty-success guard, as in `PageCache`: a captive proxy answers 200 with nothing. An empty list
        // never wipes a non-empty index; the rare user who really deleted every playlist sees the old
        // answer until the next lookup that lists something.
        if listed.isEmpty && !old.isEmpty {
            Logger.playlist.error("PlaylistMembershipIndex: empty playlist list over a non-empty index, keeping the index")
            return false
        }
        var kept: [String: Entry] = [:]
        var toFetch: [Playlist] = []
        for playlist in listed {
            if let entry = old[playlist.id], entry.changed == playlist.changed, entry.songCount == playlist.songCount {
                kept[playlist.id] = entry
            } else {
                toFetch.append(playlist)
            }
        }

        let total = toFetch.count
        var done = 0
        if total > 0 { report(server: server, done: 0, total: total) }
        let fetch = fetchPlaylist
        var fetched: [String: Entry] = [:]
        await withTaskGroup(of: (Playlist, PlaylistWithSongs?).self) { group in
            var next = 0
            func addNext() {
                guard next < toFetch.count else { return }
                let playlist = toFetch[next]
                next += 1
                group.addTask {
                    do {
                        return (playlist, try await fetch(playlist.id))
                    } catch {
                        Logger.playlist.error("PlaylistMembershipIndex: could not fetch playlist \(playlist.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
                        return (playlist, nil)
                    }
                }
            }
            for _ in 0..<Self.maxConcurrentFetches { addNext() }
            while let (playlist, detail) = await group.next() {
                // A playlist that lists songs but comes back without any is a bad answer, not an empty
                // playlist: treat it like a failed fetch.
                if let detail, !(detail.entry ?? []).isEmpty || playlist.songCount == 0 {
                    fetched[playlist.id] = Entry(
                        id: playlist.id,
                        name: playlist.name,
                        coverArt: playlist.coverArt,
                        songCount: playlist.songCount,
                        changed: playlist.changed,
                        songIds: (detail.entry ?? []).map(\.id)
                    )
                }
                done += 1
                report(server: server, done: done, total: total)
                addNext()
            }
        }

        var merged = kept
        for playlist in toFetch {
            // A failed refetch keeps the old entry, if any; it is retried on the next lookup because its
            // `changed` still differs from the server's.
            if let entry = fetched[playlist.id] ?? old[playlist.id] { merged[playlist.id] = entry }
        }
        let snapshot = Snapshot(refreshedAt: Date(), playlists: merged)
        snapshots[server] = snapshot
        loadedFromDisk.insert(server)
        save(snapshot, for: server)
        return true
    }

    private func report(server: UUID, done: Int, total: Int) {
        guard let observers = progressObservers[server] else { return }
        for handler in observers.values { handler(done, total) }
    }

    // MARK: - Answer

    private nonisolated static func result(
        from snapshot: Snapshot,
        asOf: Date? = nil,
        containing songId: String,
        isStale: Bool
    ) -> MembershipResult {
        let found = snapshot.playlists.values.compactMap { entry -> PlaylistMembership? in
            let count = entry.songIds.reduce(0) { $1 == songId ? $0 + 1 : $0 }
            guard count > 0 else { return nil }
            return PlaylistMembership(id: entry.id, name: entry.name, coverArt: entry.coverArt, songCount: entry.songCount, occurrences: count)
        }
        let sorted = found.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        let date = asOf ?? (snapshot.refreshedAt == .distantPast ? nil : snapshot.refreshedAt)
        return MembershipResult(playlists: sorted, asOf: date, isStale: isStale)
    }

    // MARK: - Persistence

    private func snapshot(for server: UUID) -> Snapshot? {
        if !loadedFromDisk.contains(server) {
            loadedFromDisk.insert(server)
            if let loaded = load(server) { snapshots[server] = loaded }
        }
        return snapshots[server]
    }

    private nonisolated func fileURL(for server: UUID) -> URL? {
        directory?.appendingPathComponent("\(server.uuidString).json")
    }

    private nonisolated static func makeEncoder() -> JSONEncoder {
        // Default date strategy: lossless, so a `changed` with fractions still compares equal after a relaunch.
        JSONEncoder()
    }

    private nonisolated static func makeDecoder() -> JSONDecoder {
        JSONDecoder()
    }

    /// A missing, unreadable or corrupt file is an empty index.
    private func load(_ server: UUID) -> Snapshot? {
        guard let url = fileURL(for: server), let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try Self.makeDecoder().decode(Snapshot.self, from: data)
        } catch {
            Logger.playlist.error("PlaylistMembershipIndex: ignoring unreadable saved index")
            return nil
        }
    }

    private func save(_ snapshot: Snapshot, for server: UUID) {
        guard let directory, let url = fileURL(for: server) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Self.makeEncoder().encode(snapshot).write(to: url, options: .atomic)
        } catch {
            Logger.playlist.error("PlaylistMembershipIndex: could not save the index: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - Production client

/// Builds the SwiftSonic client once per server, like `PlaylistService.client()`.
private actor ClientProvider {
    private let serverService: any ServerServiceProtocol
    private var cachedClient: SwiftSonicClient?
    private var cachedServerId: UUID?

    init(serverService: any ServerServiceProtocol) {
        self.serverService = serverService
    }

    func activeServerId() async -> UUID? {
        await MainActor.run { serverService.state.activeServer?.id }
    }

    func client() async throws -> SwiftSonicClient {
        let activeId = await activeServerId()
        if let cachedClient, cachedServerId == activeId, activeId != nil { return cachedClient }
        let fresh = try await serverService.makeSwiftSonicClient()
        cachedClient = fresh
        cachedServerId = activeId
        return fresh
    }
}
