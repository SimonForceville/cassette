// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftSonic

/// What a cached song list belongs to. A list is only reusable for the exact server, scope and
/// connection it was fetched with, so a different key is simply a miss: that is how a server
/// change and a music-folder change invalidate it.
nonisolated struct SongsCacheKey: Hashable, Sendable {
    let serverId: UUID
    /// The music folder browsing was scoped to, or nil for every library.
    let musicFolderId: String?
    /// Distinguishes an edited server (same id, different address or account) from the one the
    /// list was fetched from.
    let fingerprint: String

    init(serverId: UUID, musicFolderId: String?, fingerprint: String) {
        self.serverId = serverId
        self.musicFolderId = musicFolderId
        self.fingerprint = fingerprint
    }

    init(server: ServerSnapshot) {
        self.init(
            serverId: server.id,
            musicFolderId: server.selectedMusicFolderId,
            fingerprint: "\(server.baseURL)|\(server.username)"
        )
    }

    /// One file per server and scope. The folder id is percent-encoded so it cannot escape the
    /// directory, and prefixed so no folder id can collide with the unscoped file.
    var fileName: String {
        let scope: String
        if let musicFolderId {
            let encoded = musicFolderId.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "x"
            scope = "f-\(encoded)"
        } else {
            scope = "all"
        }
        return "songs-\(serverId.uuidString)-\(scope).json"
    }
}

/// A sorted, display-ready list plus its A–Z jump targets: everything the Songs screen shows for
/// one ordering.
nonisolated struct SongsDisplay: Sendable {
    let songs: [DisplayableSong]
    /// The table's optional-column values, one per entry of `songs`.
    var columns: [SongColumnValues]
    /// First row index for each title initial.
    let letterIndex: [String: Int]
    /// Title-order positions of the raw list this was built from, for reuse by the next ordering.
    var ranks: [Int]? = nil

    static let empty = SongsDisplay(songs: [], columns: [], letterIndex: [:])

    /// Sorts and maps `raw`, applying ratings set from this app that the copy predates. Pure, so
    /// callers run it off the main actor. Pass `titleRanks` from an earlier call on the same
    /// `raw` (they are returned in `ranks`) to skip the expensive part.
    static func make(from raw: [Song], sort: SongTableSort, ratings: [String: Int] = [:], titleRanks: [Int]? = nil) -> SongsDisplay {
        let ranks = titleRanks ?? SongTableSort.titleRanks(raw)
        let values = raw.map { SongColumnValues(song: $0, ratingOverride: ratings[$0.id]) }
        let order = sort.order(raw, values: values, titleRanks: ranks)
        let songs = order.map { DisplayableSong(from: raw[$0]) }
        var letterIndex: [String: Int] = [:]
        for (index, song) in songs.enumerated() {
            let letter = alphabetFirstLetter(of: song.title)
            if letterIndex[letter] == nil { letterIndex[letter] = index }
        }
        var display = SongsDisplay(songs: songs, columns: order.map { values[$0] }, letterIndex: letterIndex)
        display.ranks = ranks
        return display
    }
}

/// The library's songs, kept past the life of the Songs screen: in memory for the session and as a
/// snapshot under Caches for the next launch.
///
/// Paging a whole library takes seconds and loading it over and over is hard on the server, so the
/// screen shows what is cached at once and only refetches when the copy is older than
/// ``freshness``. The snapshot is a cache in the strict sense: losing it costs one slow open, never
/// data, and a file that does not decode is deleted rather than reported.
///
/// Main-actor isolated so a screen can read it synchronously; the JSON work runs off-main.
@MainActor
final class SongsLibraryCache {
    /// A cached list.
    struct Entry: Sendable {
        let songs: [Song]
        /// Ratings set from this app that `songs` does not reflect yet, by song id.
        var ratings: [String: Int] = [:]
        let refreshedAt: Date
        /// True when the server had more songs than the loader's safety cap.
        let didTruncate: Bool
        /// Identifies this exact copy, so a display built from an older one is never attached to a newer one.
        let generation: Int
    }

    /// How long a refreshed list is trusted before the next visit refetches it.
    nonisolated static let defaultFreshness: TimeInterval = 10 * 60
    /// Bumped when `Song`'s encoding changes in a way old snapshots cannot satisfy.
    nonisolated static let snapshotVersion = 1
    /// Lists kept in memory (the active scope and the one just left).
    private static let maxMemoryEntries = 2

    nonisolated private struct Snapshot: Codable, Sendable {
        var version: Int
        var fingerprint: String
        var refreshedAt: Date
        var didTruncate: Bool
        var songs: [Song]
        /// Optional, so snapshots written before ratings could be set still decode.
        var ratings: [String: Int]?
    }

    let freshness: TimeInterval
    private let directory: URL?
    private let now: @Sendable () -> Date
    private var entries: [SongsCacheKey: Entry] = [:]
    /// Most recently used last.
    private var recency: [SongsCacheKey] = []
    private var displays: [SongsCacheKey: [SongTableSort: SongsDisplay]] = [:]
    private var writes: [SongsCacheKey: Task<Void, Never>] = [:]
    private var nextGeneration = 0

    /// - Parameters:
    ///   - directory: where snapshots live, or nil for a memory-only cache.
    ///   - now: the clock; tests inject one so freshness never depends on real time.
    init(
        directory: URL? = nil,
        freshness: TimeInterval = SongsLibraryCache.defaultFreshness,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.directory = directory
        self.freshness = freshness
        self.now = now
    }

    /// `Caches/app.cassette/songs`, or nil if the system gives no Caches directory.
    nonisolated static func defaultDirectory() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("app.cassette", isDirectory: true)
            .appendingPathComponent("songs", isDirectory: true)
    }

    // MARK: - Reading

    /// The cached list for `key`: from memory, else from the snapshot on disk (decoded off-main).
    func restore(for key: SongsCacheKey) async -> Entry? {
        if let entry = entries[key] {
            touch(key)
            return entry
        }
        guard let url = fileURL(for: key) else { return nil }
        let version = Self.snapshotVersion
        let fingerprint = key.fingerprint
        let snapshot = await Task.detached(priority: .userInitiated) {
            Self.readSnapshot(at: url, version: version, fingerprint: fingerprint)
        }.value
        // A store may have landed while the file was being read; it is newer than the file.
        if let entry = entries[key] { return entry }
        guard let snapshot else { return nil }
        return insert(
            songs: snapshot.songs,
            ratings: snapshot.ratings ?? [:],
            refreshedAt: snapshot.refreshedAt,
            didTruncate: snapshot.didTruncate,
            for: key
        )
    }

    /// True while `entry` is recent enough that a visit need not refetch. A timestamp from the
    /// future (the clock moved) counts as stale.
    func isFresh(_ entry: Entry) -> Bool {
        let age = now().timeIntervalSince(entry.refreshedAt)
        return age >= 0 && age < freshness
    }

    /// The display already built for `entry` in `sort`, if any.
    func display(for key: SongsCacheKey, sort: SongTableSort, generation: Int) -> SongsDisplay? {
        guard entries[key]?.generation == generation else { return nil }
        return displays[key]?[sort]
    }

    /// Ratings set from this app that the cached copy for `key` does not reflect yet.
    func ratings(for key: SongsCacheKey) -> [String: Int] {
        entries[key]?.ratings ?? [:]
    }

    // MARK: - Writing

    /// Records a freshly fetched list and persists it. Returns the entry so the caller can hang
    /// displays off its `generation`.
    @discardableResult
    func store(songs: [Song], didTruncate: Bool, for key: SongsCacheKey) -> Entry {
        // A rating set here is kept until the server's copy agrees with it.
        var ratings = entries[key]?.ratings ?? [:]
        if !ratings.isEmpty {
            for song in songs where ratings[song.id] == (song.userRating ?? 0) {
                ratings[song.id] = nil
            }
        }
        let entry = insert(songs: songs, ratings: ratings, refreshedAt: now(), didTruncate: didTruncate, for: key)
        persist(entry, for: key)
        return entry
    }

    /// Keeps the display built for `generation`; ignored if that copy has since been replaced.
    func storeDisplay(_ display: SongsDisplay, for key: SongsCacheKey, sort: SongTableSort, generation: Int) {
        guard entries[key]?.generation == generation else { return }
        displays[key, default: [:]][sort] = display
    }

    /// Records a rating set from this app: patched into every display already built (no re-sort)
    /// and into the snapshot, so it shows on the next visit and after a relaunch before the
    /// server's copy is fetched again.
    func recordRating(_ rating: Int, songId: String, for key: SongsCacheKey) {
        guard var entry = entries[key] else { return }
        entry.ratings[songId] = rating
        entries[key] = entry
        if var byKey = displays[key] {
            for (sort, var display) in byKey {
                for index in display.songs.indices where display.songs[index].id == songId {
                    display.columns[index].rating = rating
                }
                byKey[sort] = display
            }
            displays[key] = byKey
        }
        persist(entry, for: key)
    }

    // MARK: - Invalidation

    /// Forgets the list for `key`, in memory and on disk.
    func invalidate(_ key: SongsCacheKey) {
        entries[key] = nil
        displays[key] = nil
        recency.removeAll { $0 == key }
        let pending = writes[key]
        writes[key] = nil
        pending?.cancel()
        if let url = fileURL(for: key) { try? FileManager.default.removeItem(at: url) }
    }

    /// Forgets every list of one server, whatever its scope — for when the server is removed.
    func invalidate(serverId: UUID) {
        let keys = Set(entries.keys.filter { $0.serverId == serverId })
        for key in keys { invalidate(key) }
        guard let directory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let prefix = "songs-\(serverId.uuidString)-"
        for name in names where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Completes once every snapshot write started so far has finished. For tests, which must not
    /// poll the disk or sleep.
    func flushWrites() async {
        for task in Array(writes.values) { await task.value }
    }

    // MARK: - Internals

    private func insert(songs: [Song], ratings: [String: Int] = [:], refreshedAt: Date, didTruncate: Bool, for key: SongsCacheKey) -> Entry {
        nextGeneration += 1
        let entry = Entry(songs: songs, ratings: ratings, refreshedAt: refreshedAt, didTruncate: didTruncate, generation: nextGeneration)
        entries[key] = entry
        displays[key] = nil
        touch(key)
        while recency.count > Self.maxMemoryEntries {
            let evicted = recency.removeFirst()
            entries[evicted] = nil
            displays[evicted] = nil
        }
        return entry
    }

    private func touch(_ key: SongsCacheKey) {
        recency.removeAll { $0 == key }
        recency.append(key)
    }

    private func fileURL(for key: SongsCacheKey) -> URL? {
        directory?.appendingPathComponent(key.fileName)
    }

    /// Writes happen in order per key, off-main and atomically, so a crash mid-write leaves the
    /// previous snapshot intact.
    private func persist(_ entry: Entry, for key: SongsCacheKey) {
        guard let url = fileURL(for: key), let directory else { return }
        let previous = writes[key]
        let snapshot = Snapshot(
            version: Self.snapshotVersion,
            fingerprint: key.fingerprint,
            refreshedAt: entry.refreshedAt,
            didTruncate: entry.didTruncate,
            songs: entry.songs,
            ratings: entry.ratings.isEmpty ? nil : entry.ratings
        )
        writes[key] = Task.detached(priority: .utility) {
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: url, options: .atomic)
            } catch {
                Logger.library.warning("Songs cache: could not write snapshot: \(error, privacy: .public)")
            }
        }
    }

    nonisolated private static func readSnapshot(at url: URL, version: Int, fingerprint: String) -> Snapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            guard snapshot.version == version, snapshot.fingerprint == fingerprint else {
                // Written for another server address or an older format: no use to anyone.
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            return snapshot
        } catch {
            Logger.library.warning("Songs cache: discarding unreadable snapshot: \(error, privacy: .public)")
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }
}
