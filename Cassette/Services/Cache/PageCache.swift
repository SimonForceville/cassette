// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// The last server answer for the pages that open from a click: album, artist, playlist.
///
/// A page that waits for the network before drawing anything feels slow on every visit, not only
/// the first. This keeps what the server last said, in memory for the session and as a small JSON
/// snapshot under Caches, so a revisit (or a first visit after relaunch) draws at once and the
/// view model then revalidates in the background and replaces the content if it changed.
///
/// It is deliberately **synchronous and lock-protected, not an actor**: a view model seeds itself
/// in `init`, before the first frame, and an actor hop there would put the empty state back on
/// screen for a frame or two, which is the flash this exists to remove.
///
/// Rules that keep it correct:
/// - Entries are keyed by server id, so another server never sees them. `clear(server:)` drops one.
/// - Only server answers and explicit mutations write. Callers keep empty answers out (the
///   "empty success" a captive proxy returns) so a bad answer can never replace a good one.
/// - A fetch captures `beginFetch()` before it goes out and stores with that token. A mutation that
///   lands in between bumps the slot, so the older answer is dropped instead of undoing the edit.
/// - Disk snapshots are never trusted as fresh: `freshPlaylist` (what `PlaylistService` edits and
///   reads for duplicate checks) only returns entries written this session.
/// - Star and download state are not cached here; callers overlay them live.
nonisolated final class PageCache: @unchecked Sendable {
    nonisolated enum Kind: String, Sendable { case album, artist, playlist, artistInfo, starred }

    nonisolated struct Slot: Hashable, Sendable {
        let kind: Kind
        let server: UUID
        let id: String
    }

    nonisolated private struct Entry<Value> {
        var value: Value
        var tick: Int
        /// Written this session by a server answer or a mutation, as opposed to read back from disk.
        var isFresh: Bool
    }

    /// A small LRU: lookups and inserts stamp a tick, the lowest tick goes first.
    nonisolated private struct Bucket<Value> {
        var items: [Slot: Entry<Value>] = [:]
        let limit: Int

        mutating func get(_ slot: Slot, tick: Int) -> Entry<Value>? {
            guard var entry = items[slot] else { return nil }
            entry.tick = tick
            items[slot] = entry
            return entry
        }

        mutating func put(_ slot: Slot, _ value: Value, fresh: Bool, tick: Int) {
            items[slot] = Entry(value: value, tick: tick, isFresh: fresh)
            while items.count > limit, let oldest = items.min(by: { $0.value.tick < $1.value.tick })?.key {
                items[oldest] = nil
            }
        }

        mutating func remove(_ slot: Slot) { items[slot] = nil }
        mutating func removeAll(server: UUID?) {
            guard let server else { items = [:]; return }
            items = items.filter { $0.key.server != server }
        }
    }

    nonisolated private struct State {
        var albums = Bucket<AlbumID3>(limit: 80)
        var artists = Bucket<ArtistID3>(limit: 60)
        var playlists = Bucket<PlaylistWithSongs>(limit: 24)
        var artistInfos = Bucket<ArtistInfo>(limit: 60)
        var starred = Bucket<Starred2>(limit: 4)
        var tick = 0
        /// Bumped by every invalidation; a fetch token is the value at the time the fetch began.
        var generation = 0
        var invalidatedAt: [Slot: Int] = [:]
        var clearedAt = 0
    }

    private let lock = NSLock()
    private var state = State()
    private let directory: URL?
    private let diskQueue = DispatchQueue(label: "app.cassette.pagecache.disk", qos: .utility)
    private var writesSinceTrim = 0
    private static let maxFilesOnDisk = 400

    /// `directory` nil keeps everything in memory (tests, previews).
    init(directory: URL? = nil) {
        self.directory = directory
    }

    /// The app's snapshot directory, versioned so a change to the stored shape starts clean.
    static func defaultDirectory() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("app.cassette/pages-v1", isDirectory: true)
    }

    // MARK: - Fetch tokens

    /// Call right before the network request; pass the result to the matching `store…`.
    func beginFetch() -> Int { locked { $0.generation } }

    // MARK: - Reads (synchronous)

    func album(id: String, server: UUID) -> AlbumID3? {
        read(Slot(kind: .album, server: server, id: id), \.albums) { (try? JSONDecoder().decode(AlbumID3.self, from: $0)) }
    }

    func artist(id: String, server: UUID) -> ArtistID3? {
        read(Slot(kind: .artist, server: server, id: id), \.artists) { (try? JSONDecoder().decode(ArtistID3.self, from: $0)) }
    }

    /// Any copy, including one read back from disk. For drawing now; always revalidate afterwards.
    func playlist(id: String, server: UUID) -> PlaylistWithSongs? {
        read(Slot(kind: .playlist, server: server, id: id), \.playlists) {
            (try? JSONDecoder().decode(PlaylistSnapshot.self, from: $0))?.model
        }
    }

    /// Only a copy written this session: safe to edit optimistically and to answer from without a
    /// round trip. A snapshot from a previous launch is not.
    func freshPlaylist(id: String, server: UUID) -> PlaylistWithSongs? {
        let slot = Slot(kind: .playlist, server: server, id: id)
        return locked { s in
            s.tick += 1
            guard let entry = s.playlists.get(slot, tick: s.tick), entry.isFresh else { return nil }
            return entry.value
        }
    }

    func artistInfo(id: String, server: UUID) -> ArtistInfo? {
        let slot = Slot(kind: .artistInfo, server: server, id: id)
        return locked { s in s.tick += 1; return s.artistInfos.get(slot, tick: s.tick)?.value }
    }

    func starred(server: UUID) -> Starred2? {
        let slot = Slot(kind: .starred, server: server, id: "")
        return locked { s in s.tick += 1; return s.starred.get(slot, tick: s.tick)?.value }
    }

    // MARK: - Writes from a server answer

    @discardableResult
    func storeAlbum(_ album: AlbumID3, server: UUID, token: Int) -> Bool {
        let slot = Slot(kind: .album, server: server, id: album.id)
        guard put(slot, token: token, { $0.albums.put(slot, album, fresh: true, tick: $1) }) else { return false }
        persist(slot, album)
        return true
    }

    @discardableResult
    func storeArtist(_ artist: ArtistID3, server: UUID, token: Int) -> Bool {
        let slot = Slot(kind: .artist, server: server, id: artist.id)
        guard put(slot, token: token, { $0.artists.put(slot, artist, fresh: true, tick: $1) }) else { return false }
        persist(slot, artist)
        return true
    }

    @discardableResult
    func storePlaylist(_ playlist: PlaylistWithSongs, server: UUID, token: Int) -> Bool {
        let slot = Slot(kind: .playlist, server: server, id: playlist.id)
        guard put(slot, token: token, { $0.playlists.put(slot, playlist, fresh: true, tick: $1) }) else { return false }
        persist(slot, PlaylistSnapshot(playlist))
        return true
    }

    func storeArtistInfo(_ info: ArtistInfo, id: String, server: UUID, token: Int) {
        let slot = Slot(kind: .artistInfo, server: server, id: id)
        _ = put(slot, token: token) { $0.artistInfos.put(slot, info, fresh: true, tick: $1) }
    }

    func storeStarred(_ starred: Starred2, server: UUID, token: Int) {
        let slot = Slot(kind: .starred, server: server, id: "")
        _ = put(slot, token: token) { $0.starred.put(slot, starred, fresh: true, tick: $1) }
    }

    // MARK: - Mutations

    /// Replaces (or with nil, removes) the playlist's entry after a local edit. Bumps the slot, so a
    /// fetch that began before this call cannot put an older copy back.
    func setPlaylist(_ playlist: PlaylistWithSongs?, id: String, server: UUID) {
        let slot = Slot(kind: .playlist, server: server, id: id)
        locked { s in
            s.generation += 1
            s.invalidatedAt[slot] = s.generation
            s.tick += 1
            if let playlist {
                s.playlists.put(slot, playlist, fresh: true, tick: s.tick)
            } else {
                s.playlists.remove(slot)
            }
        }
        if let playlist {
            persist(slot, PlaylistSnapshot(playlist))
        } else {
            removeFile(slot)
        }
    }

    /// The starred list changed (a star or unstar went out): the cached one is wrong now.
    func invalidateStarred(server: UUID) {
        let slot = Slot(kind: .starred, server: server, id: "")
        locked { s in
            s.generation += 1
            s.invalidatedAt[slot] = s.generation
            s.starred.remove(slot)
        }
    }

    /// Drops everything for one server, or every server when nil, from memory and disk.
    func clear(server: UUID? = nil) {
        locked { s in
            s.generation += 1
            s.clearedAt = s.generation
            s.albums.removeAll(server: server)
            s.artists.removeAll(server: server)
            s.playlists.removeAll(server: server)
            s.artistInfos.removeAll(server: server)
            s.starred.removeAll(server: server)
        }
        guard let directory else { return }
        let target = server.map { directory.appendingPathComponent($0.uuidString, isDirectory: true) } ?? directory
        diskQueue.async { try? FileManager.default.removeItem(at: target) }
    }

    /// Waits for queued snapshot writes. Tests use it instead of waiting on the clock.
    func flush() { diskQueue.sync {} }

    // MARK: - Internals

    private func locked<R>(_ body: (inout State) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&state)
    }

    /// Inserts unless an invalidation or `clear` happened after `token`.
    private func put(_ slot: Slot, token: Int, _ insert: (inout State, Int) -> Void) -> Bool {
        locked { s in
            guard token >= s.clearedAt, token >= (s.invalidatedAt[slot] ?? 0) else { return false }
            s.tick += 1
            insert(&s, s.tick)
            return true
        }
    }

    private func read<Value>(
        _ slot: Slot,
        _ bucket: WritableKeyPath<State, Bucket<Value>>,
        decode: (Data) -> Value?
    ) -> Value? {
        let (hit, generation): (Value?, Int) = locked { s in
            s.tick += 1
            return (s[keyPath: bucket].get(slot, tick: s.tick)?.value, s.generation)
        }
        if let hit { return hit }
        guard let url = fileURL(slot), let data = try? Data(contentsOf: url) else { return nil }
        guard let value = decode(data) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        // Keep it only if nothing invalidated the slot while the file was being read, and never
        // over an entry a fetch wrote in the meantime.
        return locked { s in
            guard generation >= s.clearedAt, generation >= (s.invalidatedAt[slot] ?? 0) else { return nil }
            if let existing = s[keyPath: bucket].items[slot] { return existing.value }
            s.tick += 1
            s[keyPath: bucket].put(slot, value, fresh: false, tick: s.tick)
            return value
        }
    }

    // MARK: Disk

    private func fileURL(_ slot: Slot) -> URL? {
        guard let directory, slot.kind == .album || slot.kind == .artist || slot.kind == .playlist else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_")
        let name = slot.id.addingPercentEncoding(withAllowedCharacters: allowed) ?? slot.id.unicodeScalars.map { String($0.value) }.joined()
        return directory
            .appendingPathComponent(slot.server.uuidString, isDirectory: true)
            .appendingPathComponent("\(slot.kind.rawValue)-\(name).json")
    }

    private func persist<Value: Encodable & Sendable>(_ slot: Slot, _ value: Value) {
        guard let url = fileURL(slot) else { return }
        diskQueue.async { [self] in
            guard let data = try? JSONEncoder().encode(value) else { return }
            let fm = FileManager.default
            // Revalidation rewrites the same answer on most visits: skip the write when nothing changed.
            if let existing = try? Data(contentsOf: url), existing == data {
                try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
                return
            }
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
            writesSinceTrim += 1
            if writesSinceTrim >= 25 { writesSinceTrim = 0; trimDisk() }
        }
    }

    private func removeFile(_ slot: Slot) {
        guard let url = fileURL(slot) else { return }
        diskQueue.async { try? FileManager.default.removeItem(at: url) }
    }

    /// Runs on `diskQueue`. Keeps the newest `maxFilesOnDisk` snapshots.
    private func trimDisk() {
        guard let directory else { return }
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        var files: [(url: URL, date: Date)] = []
        for case let url as URL in enumerator where url.pathExtension == "json" {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            files.append((url, date))
        }
        guard files.count > Self.maxFilesOnDisk else { return }
        for file in files.sorted(by: { $0.date < $1.date }).prefix(files.count - Self.maxFilesOnDisk) {
            try? fm.removeItem(at: file.url)
        }
    }
}

/// `PlaylistWithSongs` only decodes; the snapshot mirrors it field for field so it can be written.
private nonisolated struct PlaylistSnapshot: Codable, Sendable {
    let id: String
    let name: String
    let comment: String?
    let owner: String?
    let isPublic: Bool?
    let songCount: Int
    let duration: Int
    let created: Date?
    let changed: Date?
    let coverArt: String?
    let entry: [Song]?

    init(_ p: PlaylistWithSongs) {
        id = p.id; name = p.name; comment = p.comment; owner = p.owner; isPublic = p.isPublic
        songCount = p.songCount; duration = p.duration; created = p.created; changed = p.changed
        coverArt = p.coverArt; entry = p.entry
    }

    var model: PlaylistWithSongs {
        PlaylistWithSongs(
            id: id, name: name, songCount: songCount, duration: duration, comment: comment,
            owner: owner, isPublic: isPublic, created: created, changed: changed, coverArt: coverArt,
            entry: entry
        )
    }
}
