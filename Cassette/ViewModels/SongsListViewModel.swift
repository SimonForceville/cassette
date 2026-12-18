// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation
import OSLog
import SwiftSonic

@Observable
@MainActor
final class SongsListViewModel {
    /// The sorted, display-ready list — from the cache at once when there is one, else the first page,
    /// then the whole library once loading finishes (and again when the sort changes).
    private(set) var displaySongs: [DisplayableSong] = []
    /// The table's optional-column values, aligned with `displaySongs`.
    private(set) var displayColumns: [SongColumnValues] = []
    /// First row index for each title initial, for the A–Z jump bar. Built off-main with
    /// `displaySongs`: deriving it in the view meant a pass over the whole library on every render.
    private(set) var titleLetterIndex: [String: Int] = [:]
    /// The column browser's picks (macOS) and the columns it shows for them.
    private(set) var browserSelection: SongBrowserSelection = .all
    private(set) var browser: SongBrowserColumns = .empty
    /// Whether the browser is on screen; while it is not, the table shows every song.
    private(set) var isBrowserVisible = false
    /// Live count while paging, for the progress indicator.
    private(set) var loadedCount = 0
    /// True while pages are still being fetched.
    private(set) var isLoading = false
    /// True if the safety cap was hit (server has more songs than we loaded) — surfaced to the user.
    private(set) var didTruncate = false
    var error: UserFacingError?
    /// How many tracks in the list are still missing locally — drives the download-all button's
    /// enabled state. Refreshed after a load, after a batch, and again on tap.
    private(set) var pendingDownloadCount = 0
    /// True while a download-all batch is queueing.
    private(set) var isDownloadingAll = false
    /// Song ids whose own download is in flight, driving the per-row spinner. A bulk batch does
    /// not populate this: there, rows flip as each file lands, through the list's `@Query` — the
    /// same behaviour the album and playlist lists have.
    private(set) var downloadingIds: Set<String> = []

    /// True while a cold load shows only the first page(s) and more are still being fetched.
    private(set) var isLoadingMore = false
    /// Bumped whenever `displaySongs` is replaced by a different list, so the view can drop a
    /// selection that was made in positions that no longer mean the same songs.
    private(set) var listRevision = 0
    /// Each album's own cover id, by album id, so every row of an album shows one shared cover.
    /// A track's own cover id is unique to that track on servers that serve embedded art (and
    /// changes whenever the file's tags do), which made a library-sized list one server fetch
    /// per row; the album's id is shared with the album grid and its prefetched files.
    private(set) var albumCoverIds: [String: String] = [:]
    private var albumCoversKey: SongsCacheKey?

    /// The whole ordered list; `displaySongs` is it, or the browser's part of it.
    private var fullDisplay: SongsDisplay = .empty
    /// For a filtered table: each shown row's position in `fullDisplay`.
    private var shownRows: [Int]?
    private var browserSerial = 0

    private var rawSongs: [Song] = []
    /// Which cached list `rawSongs` is, or nil while it is a partial or uncached one.
    private var rawKey: SongsCacheKey?
    private var rawGeneration: Int?
    /// Title-order positions of `rawSongs` for the copy `generation`, reused by every re-sort.
    private var titleRanks: (generation: Int, ranks: [Int])?
    /// Identifies the latest `load`; an older one that wakes up after an `await` bails out.
    private var loadGeneration = 0
    /// Identifies the latest display computation, for the same reason.
    private var displaySerial = 0
    private var currentSort: SongTableSort = .title
    private let libraryService: any LibraryServiceProtocol
    private let downloadService: any DownloadServiceProtocol
    private let toastService: ToastService
    private let serverState: ServerState
    private let cache: SongsLibraryCache
    private let artworkCache: ArtworkImageCache?

    /// Pages fetched in parallel after the first. Enough to cut the wait, few enough to be gentle
    /// on a small self-hosted server.
    private static let pageConcurrency = 3

    /// 1000/page keeps the number of round-trips low while staying responsive. The cap is only a backstop
    /// against a server that ignores `songOffset` (metadata is light, so memory isn't the limit).
    private static let pageSize = 1000
    private static let safetyCap = 200_000

    init(
        libraryService: any LibraryServiceProtocol,
        downloadService: any DownloadServiceProtocol,
        toastService: ToastService,
        serverState: ServerState,
        cache: SongsLibraryCache,
        artworkCache: ArtworkImageCache? = nil
    ) {
        self.libraryService = libraryService
        self.downloadService = downloadService
        self.toastService = toastService
        self.serverState = serverState
        self.cache = cache
        self.artworkCache = artworkCache
    }

    /// Shows the library, as fast as what is at hand allows:
    ///
    /// 1. A cached copy (memory, else the snapshot on disk) is shown at once. If it was refreshed
    ///    within the cache's freshness window and `force` is false, that is all: no network.
    /// 2. Otherwise the library is paged. With nothing cached, the first page is published as soon
    ///    as it arrives (`isLoadingMore` marks the list as partial) and the full sorted list
    ///    replaces it when the remaining pages are in. With a cached copy on screen, the refresh
    ///    is silent and swaps in atomically at the end.
    ///
    /// A failed refresh never replaces a cached list with a partial one.
    func load(sort: SongTableSort, force: Bool = false) async {
        currentSort = sort
        loadGeneration += 1
        let generation = loadGeneration
        error = nil
        isLoading = true
        defer {
            if generation == loadGeneration {
                isLoading = false
                isLoadingMore = false
            }
        }

        let key = serverState.activeServer.map(SongsCacheKey.init(server:))
        if key == nil || key != rawKey {
            // Another server or music folder (or none): what is on screen is a different library.
            resetList()
        }
        if albumCoversKey != key || force {
            // Alongside the songs rather than after them: a cold library load takes seconds.
            Task { await loadAlbumCovers(for: key) }
        }

        let entry: SongsLibraryCache.Entry?
        if let key { entry = await cache.restore(for: key) } else { entry = nil }
        guard generation == loadGeneration else { return }
        if let key, let entry, rawGeneration != entry.generation {
            await adopt(entry, key: key)
            guard generation == loadGeneration else { return }
        }
        let hasCachedList = entry != nil
        if let entry, !force, cache.isFresh(entry) {
            Logger.library.info("All Songs: cached list is fresh, skipping refresh")
            await refreshPendingDownloadCount()
            return
        }

        loadedCount = rawSongs.count
        let outcome = await fetchLibrary(generation: generation, publishFirstPage: !hasCachedList)
        guard generation == loadGeneration, !outcome.wasCancelled else { return }

        if let failure = outcome.failure {
            Logger.library.error("All Songs load failed: \(failure, privacy: .public)")
            if hasCachedList { return } // keep the last good list rather than a partial one
            self.error = UserFacingError.from(failure)
            // Show whatever did arrive, uncached: it is not the whole library.
            rawSongs = outcome.songs
            rawKey = nil
            rawGeneration = nil
            didTruncate = outcome.didTruncate
            await recomputeDisplay()
        } else {
            Logger.library.info("All Songs loaded \(outcome.songs.count, privacy: .public) songs (truncated=\(outcome.didTruncate, privacy: .public))")
            if let key {
                let entry = cache.store(songs: outcome.songs, didTruncate: outcome.didTruncate, for: key)
                await adopt(entry, key: key)
            } else {
                rawSongs = outcome.songs
                rawKey = nil
                rawGeneration = nil
                didTruncate = outcome.didTruncate
                await recomputeDisplay()
            }
        }
        guard generation == loadGeneration else { return }
        await refreshPendingDownloadCount()
    }

    /// Fetches the album list for its cover ids, and queues those covers for download to disk.
    /// Best effort: on failure rows keep their own cover ids, as before.
    private func loadAlbumCovers(for key: SongsCacheKey?) async {
        guard let key else {
            albumCoversKey = nil
            albumCoverIds = [:]
            return
        }
        albumCoversKey = key
        guard let albums = try? await libraryService.allAlbums() else {
            albumCoversKey = nil
            return
        }
        guard albumCoversKey == key else { return }
        var ids: [String: String] = [:]
        for album in albums {
            ids[album.id] = album.coverArt ?? album.id
        }
        if ids != albumCoverIds { albumCoverIds = ids }
        artworkCache?.prefetch(albums.map { $0.coverArt ?? $0.id }, tier: .grid)
    }

    /// Re-sorts the already-loaded songs (no network) when the user changes the sort.
    func changeSort(_ sort: SongTableSort) async {
        guard sort != currentSort else { return }
        currentSort = sort
        await recomputeDisplay()
    }

    // MARK: - Rating

    /// Sets a song's rating (0 clears it) on the server — the library owns ratings — showing it
    /// at once and putting the old value back if the server refuses. The list is not re-sorted,
    /// so the row stays under the pointer.
    func setRating(_ rating: Int, at index: Int) async {
        guard displaySongs.indices.contains(index), displayColumns.indices.contains(index) else { return }
        let songId = displaySongs[index].id
        let previous = displayColumns[index].rating
        guard rating != previous else { return }
        displayColumns[index].rating = rating
        patchFull(index: index, songId: songId, rating: rating)
        do {
            try await libraryService.setRating(songId: songId, rating: rating)
            if let key = rawKey { cache.recordRating(rating, songId: songId, for: key) }
        } catch {
            Logger.library.error("Setting rating of '\(songId, privacy: .public)' failed: \(error, privacy: .public)")
            if displaySongs.indices.contains(index), displaySongs[index].id == songId {
                displayColumns[index].rating = previous
                patchFull(index: index, songId: songId, rating: previous)
            }
            toastService.showError(String(localized: "Couldn't save the rating"))
        }
    }

    /// Mirrors a rating change of shown row `index` into the whole list behind a filtered table.
    private func patchFull(index: Int, songId: String, rating: Int) {
        let fullIndex = shownRows.map { $0.indices.contains(index) ? $0[index] : -1 } ?? index
        guard fullDisplay.songs.indices.contains(fullIndex), fullDisplay.songs[fullIndex].id == songId else { return }
        fullDisplay.columns[fullIndex].rating = rating
    }

    // MARK: - Download all

    /// Recomputes how many tracks are still missing locally and returns it. Called on tap as well
    /// as after a load, so a confirmation prompt quotes a live number rather than a cached one.
    @discardableResult
    func refreshPendingDownloadCount() async -> Int {
        pendingDownloadCount = await pendingDownloads().count
        return pendingDownloadCount
    }

    /// Queues every not-yet-downloaded track in the list through the shared download pipeline.
    func downloadAll() async {
        guard !isDownloadingAll, let serverId = serverState.activeServer?.id else { return }
        let missing = await pendingDownloads()
        guard !missing.isEmpty else { return }
        isDownloadingAll = true
        defer { isDownloadingAll = false }
        toastService.show(String(localized: "Downloading \(missing.count) tracks"))
        Logger.download.info("All Songs: queueing \(missing.count, privacy: .public) tracks for download")
        await BulkDownload.run(missing, serverId: serverId, using: downloadService)
        await refreshPendingDownloadCount()
    }

    /// Downloads one track, mirroring the album and playlist detail views' row action.
    func downloadSong(id: String) async {
        guard let song = rawSongs.first(where: { $0.id == id }),
              let serverId = serverState.activeServer?.id else { return }
        downloadingIds.insert(id)
        defer { downloadingIds.remove(id) }
        do {
            try await downloadService.download(song: song, serverId: serverId)
        } catch {
            Logger.download.error("All Songs: download of '\(id, privacy: .public)' failed: \(error, privacy: .public)")
            toastService.showError(String(localized: "Download failed"))
        }
        await refreshPendingDownloadCount()
    }

    /// Removes one downloaded track, so the row's context menu matches the detail views'.
    func removeDownload(id: String) async {
        guard let serverId = serverState.activeServer?.id else { return }
        do {
            try await downloadService.remove(songId: id, serverId: serverId)
        } catch {
            Logger.download.error("All Songs: removing download of '\(id, privacy: .public)' failed: \(error, privacy: .public)")
        }
        await refreshPendingDownloadCount()
    }

    /// The whole paged library minus what is already on disk — not just the rows scrolled into
    /// view, since `load` pages the entire list up front.
    private func pendingDownloads() async -> [Song] {
        guard let serverId = serverState.activeServer?.id else { return [] }
        let downloadedIds = await downloadService.downloadedSongIds(serverId: serverId)
        return BulkDownload.missing(from: rawSongs, downloadedIds: downloadedIds)
    }

    // MARK: - Display

    /// Makes `entry` the list on screen.
    private func adopt(_ entry: SongsLibraryCache.Entry, key: SongsCacheKey) async {
        rawSongs = entry.songs
        rawKey = key
        rawGeneration = entry.generation
        didTruncate = entry.didTruncate
        loadedCount = entry.songs.count
        await recomputeDisplay()
    }

    private func resetList() {
        rawSongs = []
        rawKey = nil
        rawGeneration = nil
        didTruncate = false
        loadedCount = 0
        displaySerial += 1
        browser = .empty
        fullDisplay = .empty
        show(.empty, rows: nil)
    }

    /// Builds the display for `rawSongs` in the current sort — reusing the cache's copy when it
    /// has one, otherwise sorting off the main actor so large libraries never hitch the UI.
    private func recomputeDisplay() async {
        displaySerial += 1
        let serial = displaySerial
        let raw = rawSongs
        let sort = currentSort
        let key = rawKey
        let generation = rawGeneration
        let ratings = key.map { cache.ratings(for: $0) } ?? [:]
        if let key, let generation, let cached = cache.display(for: key, sort: sort, generation: generation) {
            publish(cached)
            return
        }
        let ranks = titleRanks?.generation == generation && generation != nil ? titleRanks?.ranks : nil
        let started = ContinuousClock.now
        let display = await Task.detached(priority: .userInitiated) {
            SongsDisplay.make(from: raw, sort: sort, ratings: ratings, titleRanks: ranks)
        }.value
        Logger.library.info("All Songs: ordered \(raw.count, privacy: .public) songs by \(sort.rawValue, privacy: .public) in \((ContinuousClock.now - started).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        if let generation, let ranks = display.ranks { titleRanks = (generation, ranks) }
        // A newer recompute (a sort change mid-load, say) owns the screen.
        guard serial == displaySerial else { return }
        if let key, let generation {
            cache.storeDisplay(display, for: key, sort: sort, generation: generation)
        }
        publish(display)
    }

    /// Takes a new ordered list: shown as is, or through the column browser when it is on screen.
    private func publish(_ display: SongsDisplay) {
        fullDisplay = display
        if isBrowserVisible {
            Task { await refreshBrowser() }
        } else {
            show(display, rows: nil)
        }
    }

    /// Swaps the list in, but only when it differs: an unchanged refresh must not re-render a
    /// huge list or discard the user's selection.
    private func show(_ display: SongsDisplay, rows: [Int]?) {
        shownRows = rows
        guard display.songs != displaySongs || display.columns != displayColumns else { return }
        if display.songs == displaySongs {
            // Same rows, new values (plays, ratings): no need to drop the selection.
            displayColumns = display.columns
            return
        }
        displaySongs = display.songs
        displayColumns = display.columns
        titleLetterIndex = display.letterIndex
        listRevision += 1
    }

    // MARK: - Column browser

    /// Shows or hides the browser. Hiding it shows every song again (its picks are kept for
    /// when it comes back).
    func setBrowserVisible(_ visible: Bool) async {
        guard visible != isBrowserVisible else { return }
        isBrowserVisible = visible
        await refreshBrowser()
    }

    func selectInBrowser(_ selection: SongBrowserSelection) async {
        guard selection != browserSelection else { return }
        browserSelection = selection
        await refreshBrowser()
    }

    /// Rebuilds the browser's columns off the main actor and filters the table to its picks.
    private func refreshBrowser() async {
        browserSerial += 1
        let serial = browserSerial
        guard isBrowserVisible else {
            browser = .empty
            show(fullDisplay, rows: nil)
            return
        }
        let full = fullDisplay
        var selection = browserSelection
        var columns = await Task.detached(priority: .userInitiated) {
            SongBrowserColumns.make(songs: full.songs, columns: full.columns, selection: selection)
        }.value
        guard serial == browserSerial else { return }
        // A pick the library no longer has (a refresh removed it) falls back to All.
        let stale = (selection.genre.map { g in !columns.genres.contains { $0.id == g } } ?? false)
            || (selection.artist.map { a in !columns.artists.contains { $0.id == a } } ?? false)
            || (selection.album.map { a in !columns.albums.contains { $0.id == a } } ?? false)
        if stale {
            selection = .all
            browserSelection = .all
            columns = await Task.detached(priority: .userInitiated) {
                SongBrowserColumns.make(songs: full.songs, columns: full.columns, selection: .all)
            }.value
            guard serial == browserSerial else { return }
        }
        browser = columns
        if selection.isAll {
            show(full, rows: nil)
        } else {
            show(Self.subset(of: full, rows: columns.keptRows), rows: columns.keptRows)
        }
    }

    /// The rows `rows` of `display`, with A–Z targets of their own.
    private static func subset(of display: SongsDisplay, rows: [Int]) -> SongsDisplay {
        let songs = rows.map { display.songs[$0] }
        var letterIndex: [String: Int] = [:]
        for (index, song) in songs.enumerated() {
            let letter = alphabetFirstLetter(of: song.title)
            if letterIndex[letter] == nil { letterIndex[letter] = index }
        }
        return SongsDisplay(songs: songs, columns: rows.map { display.columns[$0] }, letterIndex: letterIndex)
    }

    // MARK: - Paging

    private struct FetchOutcome {
        var songs: [Song] = []
        var didTruncate = false
        var failure: Error?
        var wasCancelled = false
    }

    /// Pages the library in server order. The first page is fetched alone (so it can be shown at
    /// once); the rest follow `pageConcurrency` at a time. Keeps the termination guards of the
    /// old sequential loop: an empty page, a page adding no new ids (a server ignoring the
    /// offset) and a short page each end the walk, and so does the safety cap.
    private func fetchLibrary(generation: Int, publishFirstPage: Bool) async -> FetchOutcome {
        var outcome = FetchOutcome()
        var seen = Set<String>()
        let service = libraryService
        let pageSize = Self.pageSize

        /// Adds a page; returns whether the walk should go on.
        func ingest(_ page: [Song]) -> Bool {
            if page.isEmpty { return false }
            let fresh = page.filter { seen.insert($0.id).inserted }
            if fresh.isEmpty { return false }
            outcome.songs.append(contentsOf: fresh)
            return page.count >= pageSize
        }

        do {
            var keepGoing = ingest(try await service.allSongs(offset: 0, count: pageSize))
            loadedCount = outcome.songs.count
            if publishFirstPage && keepGoing {
                // Sorted on its own: good enough until the rest arrives.
                rawSongs = outcome.songs
                rawKey = nil
                rawGeneration = nil
                isLoadingMore = true
                await recomputeDisplay()
            }
            var nextPage = 1
            while keepGoing && outcome.songs.count < Self.safetyCap {
                guard generation == loadGeneration, !Task.isCancelled else {
                    outcome.wasCancelled = true
                    return outcome
                }
                let first = nextPage
                let count = Self.pageConcurrency
                let pages: [[Song]] = try await withThrowingTaskGroup(of: (Int, [Song]).self) { group in
                    for slot in 0..<count {
                        let offset = (first + slot) * pageSize
                        group.addTask { (slot, try await service.allSongs(offset: offset, count: pageSize)) }
                    }
                    var ordered = [[Song]](repeating: [], count: count)
                    for try await (slot, page) in group { ordered[slot] = page }
                    return ordered
                }
                nextPage += count
                for page in pages where keepGoing {
                    keepGoing = ingest(page)
                }
                loadedCount = outcome.songs.count
            }
            outcome.didTruncate = outcome.songs.count >= Self.safetyCap
        } catch is CancellationError {
            outcome.wasCancelled = true
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                outcome.wasCancelled = true
            } else {
                outcome.failure = error
            }
        }
        return outcome
    }
}
