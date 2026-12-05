// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftSonic

@Observable
@MainActor
final class SearchViewModel {
    /// Quiet period between the last keystroke and the actual server request.
    /// SearchView's `.task(id: query)` cancels the previous call on every change,
    /// so only the final query survives this delay.
    static let searchDebounce: Duration = .milliseconds(300)

    /// The server's answer merged with the typo-tolerant matches of the library index.
    var searchResults: LibrarySearchResults?
    var isSearching = false
    var searchError: UserFacingError?
    /// True when the query was answered from downloads instead of the server. The view swaps in the
    /// local results section on this flag — it deliberately does NOT read ServerState itself, because
    /// any extra observation in SearchView's body re-triggers the navigation bug documented there.
    var isOffline = false

    private let libraryService: any LibraryServiceProtocol
    private let serverState: ServerState
    /// Nil searches the server alone, exactly as it matches.
    private let indexProvider: (any LibrarySearchIndexProviding)?

    init(
        libraryService: any LibraryServiceProtocol,
        serverState: ServerState,
        indexProvider: (any LibrarySearchIndexProviding)? = nil
    ) {
        self.libraryService = libraryService
        self.serverState = serverState
        self.indexProvider = indexProvider
    }

    func search(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            // Cleared query: drop stale state immediately — no request, no debounce wait.
            searchResults = nil
            searchError = nil
            isSearching = false
            isOffline = false
            return
        }
        guard serverState.isOnline else {
            // No point debouncing a request we won't make; the view searches downloads instead.
            searchResults = nil
            searchError = nil
            isSearching = false
            isOffline = true
            return
        }
        isOffline = false
        do {
            try await Task.sleep(for: Self.searchDebounce)
            // Spinner reflects the actual in-flight request, not the debounce wait.
            isSearching = true
            searchError = nil
            defer { isSearching = false }
            let server = LibrarySearchResults(try await libraryService.search(trimmed))
            // Superseded between response and assignment — let the newer query win.
            try Task.checkCancellation()
            var index = indexProvider?.cachedIndex()
            var results = await Self.merge(query: trimmed, index: index, server: server)
            try Task.checkCancellation()
            if index == nil, let indexProvider {
                // The index is still being built (first search after launch, or a library never
                // listed before). What the server found is shown meanwhile; when it found
                // nothing the spinner stays, so "No results" is not flashed before a fuzzy match.
                if !results.isEmpty {
                    searchResults = results
                    isSearching = false
                }
                index = await indexProvider.load()
                try Task.checkCancellation()
                if index != nil {
                    results = await Self.merge(query: trimmed, index: index, server: server)
                    try Task.checkCancellation()
                }
            }
            searchResults = results
        } catch where Self.isCancellation(error) {
            // Superseded by a newer query — not a user-facing error.
        } catch {
            searchError = UserFacingError.from(error)
        }
    }

    /// Ranking a large library is too much for the main actor between keystrokes.
    private static func merge(
        query: String, index: LibrarySearchIndex?, server: LibrarySearchResults
    ) async -> LibrarySearchResults {
        guard let index else { return server }
        return await Task.detached(priority: .userInitiated) {
            let started = ContinuousClock.now
            let merged = LibrarySearchIndex.merged(query: query, index: index, server: server)
            // The query itself is not logged: what someone looks for is theirs.
            Logger.library.debug("Search: \(index.songs.count, privacy: .public) songs ranked in \((ContinuousClock.now - started).formatted(.units(allowed: [.milliseconds, .microseconds])), privacy: .public)")
            return merged
        }.value
    }

    /// True for task cancellation or a cancelled in-flight request — whether the
    /// URLError -999 surfaces raw or wrapped in `SwiftSonicError.network`.
    private static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        if let sse = error as? SwiftSonicError, case .network(let urlError) = sse, urlError.code == .cancelled { return true }
        return false
    }
}
