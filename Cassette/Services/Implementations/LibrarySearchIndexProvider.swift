// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftSonic

/// Hands search the fuzzy index of the library being browsed.
protocol LibrarySearchIndexProviding: AnyObject {
    /// The index if it is already built, without waiting. Also starts a refresh in the background
    /// when the copy it was built from has aged, so a later search sees a newer one.
    func cachedIndex() -> LibrarySearchIndex?

    /// The index, built first if need be: from the cached song list when there is one, otherwise
    /// by paging the library (seconds on a large one). Nil when there is no server, or the library
    /// could not be read.
    func load() async -> LibrarySearchIndex?
}

/// Builds the search index from ``SongsLibraryCache`` — the song list the Songs screen keeps — and
/// keeps that list fresh enough for search when the Songs screen is not doing it.
@MainActor
final class LibrarySearchIndexProvider: LibrarySearchIndexProviding {
    /// After a refresh that failed, how long before the next try. A search runs on every pause in
    /// typing; an unreachable server must not be paged each time.
    nonisolated static let retryInterval: TimeInterval = 60
    /// How old the song list may get before search pages the library again. Much longer than the
    /// Songs screen allows itself: reading a whole library is heavy on a small server, and search
    /// does not depend on it — whatever the server finds is merged in, so an older list only
    /// costs typo tolerance on the newest additions.
    nonisolated static let defaultMaxAge: TimeInterval = 6 * 60 * 60

    private let libraryService: any LibraryServiceProtocol
    private let serverState: ServerState
    private let cache: SongsLibraryCache
    private let now: @Sendable () -> Date
    private let maxAge: TimeInterval

    private var built: (key: SongsCacheKey, generation: Int, index: LibrarySearchIndex)?
    private var loading: (key: SongsCacheKey, task: Task<LibrarySearchIndex?, Never>)?
    /// The refresh in flight, if any. Exposed so tests await the work instead of the clock.
    private(set) var refreshTask: Task<Void, Never>?
    private var nextRefreshAllowed: Date = .distantPast

    init(
        libraryService: any LibraryServiceProtocol,
        serverState: ServerState,
        cache: SongsLibraryCache,
        maxAge: TimeInterval = LibrarySearchIndexProvider.defaultMaxAge,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.maxAge = maxAge
        self.libraryService = libraryService
        self.serverState = serverState
        self.cache = cache
        self.now = now
    }

    private var activeKey: SongsCacheKey? {
        serverState.activeServer.map(SongsCacheKey.init(server:))
    }

    func cachedIndex() -> LibrarySearchIndex? {
        guard let key = activeKey, let built, built.key == key else { return nil }
        if refreshTask == nil, loading == nil {
            // Picks up a list the Songs screen fetched since, and refreshes an aged one.
            refreshTask = Task { [weak self] in
                _ = await self?.build(for: key)
                self?.refreshTask = nil
            }
        }
        return built.index
    }

    func load() async -> LibrarySearchIndex? {
        guard let key = activeKey else { return nil }
        if let loading, loading.key == key { return await loading.task.value }
        let task = Task { await build(for: key) }
        loading = (key, task)
        let index = await task.value
        if loading?.task == task { loading = nil }
        return index
    }

    /// The index for the newest cached list of `key`, fetching the list when there is none or it
    /// has aged. A failed fetch keeps the index built from the older list.
    private func build(for key: SongsCacheKey) async -> LibrarySearchIndex? {
        var entry = await cache.restore(for: key)
        let isStale = entry.map { entry in
            let age = now().timeIntervalSince(entry.refreshedAt)
            return age < 0 || age >= maxAge
        } ?? true
        if isStale, serverState.isOnline, now() >= nextRefreshAllowed {
            if let entry {
                // Search with the older list now; the newer one replaces it when it is in.
                let index = await adopt(entry, for: key)
                if let fetched = await fetch(for: key) { return await adopt(fetched, for: key) }
                return index
            }
            entry = await fetch(for: key)
        }
        guard let entry else { return nil }
        return await adopt(entry, for: key)
    }

    private func adopt(_ entry: SongsLibraryCache.Entry, for key: SongsCacheKey) async -> LibrarySearchIndex {
        if let built, built.key == key, built.generation == entry.generation { return built.index }
        let songs = entry.songs
        let started = ContinuousClock.now
        let index = await Task.detached(priority: .userInitiated) { LibrarySearchIndex(songs: songs) }.value
        Logger.library.info("Search index: \(songs.count, privacy: .public) songs indexed in \((ContinuousClock.now - started).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        built = (key, entry.generation, index)
        return index
    }

    private func fetch(for key: SongsCacheKey) async -> SongsLibraryCache.Entry? {
        do {
            let library = try await LibrarySongPager.fetchAll(from: libraryService)
            // The server or the scope changed while paging: this is not that library's list.
            guard activeKey == key else { return nil }
            // An empty answer is more often a proxy's empty 200 than an empty library; either way
            // there is nothing to search, and it must not be cached over a good list.
            guard !library.songs.isEmpty else { return nil }
            return cache.store(songs: library.songs, didTruncate: library.didTruncate, for: key)
        } catch {
            Logger.library.warning("Search index: could not load the library: \(error, privacy: .public)")
            nextRefreshAllowed = now().addingTimeInterval(Self.retryInterval)
            return nil
        }
    }
}

/// Reads every song of the library, page by page.
@MainActor
enum LibrarySongPager {
    nonisolated static let pageSize = 1000
    /// Pages fetched in parallel after the first: enough to cut the wait, few enough to be gentle
    /// on a small self-hosted server.
    nonisolated static let pageConcurrency = 3
    /// A backstop against a server that ignores the offset, not a memory limit.
    nonisolated static let safetyCap = 200_000

    /// The whole library in server order, or an error: a partial list is never returned, since the
    /// caller would cache it as the library.
    static func fetchAll(
        from service: any LibraryServiceProtocol,
        pageSize: Int = LibrarySongPager.pageSize
    ) async throws -> (songs: [Song], didTruncate: Bool) {
        var songs: [Song] = []
        var seen = Set<String>()

        /// Adds a page; returns whether the walk should go on. An empty page, one adding no new
        /// song (a server ignoring the offset) and a short page each end it.
        func ingest(_ page: [Song]) -> Bool {
            let fresh = page.filter { seen.insert($0.id).inserted }
            if fresh.isEmpty { return false }
            songs.append(contentsOf: fresh)
            return page.count >= pageSize
        }

        var keepGoing = ingest(try await service.allSongs(offset: 0, count: pageSize))
        var nextPage = 1
        while keepGoing && songs.count < safetyCap {
            try Task.checkCancellation()
            let first = nextPage
            let pages: [[Song]] = try await withThrowingTaskGroup(of: (Int, [Song]).self) { group in
                for slot in 0..<pageConcurrency {
                    let offset = (first + slot) * pageSize
                    group.addTask { (slot, try await service.allSongs(offset: offset, count: pageSize)) }
                }
                var ordered = [[Song]](repeating: [], count: pageConcurrency)
                for try await (slot, page) in group { ordered[slot] = page }
                return ordered
            }
            nextPage += pageConcurrency
            for page in pages where keepGoing {
                keepGoing = ingest(page)
            }
        }
        return (songs, songs.count >= safetyCap)
    }
}
