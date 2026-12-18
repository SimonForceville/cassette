// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Observation
import OSLog
import SwiftSonic

@Observable
@MainActor
final class AlbumListViewModel {
    var albums: [AlbumID3] = []
    var isLoading = false
    var error: UserFacingError?

    private let libraryService: any LibraryServiceProtocol
    private let artworkCache: ArtworkImageCache?

    init(libraryService: any LibraryServiceProtocol, artworkCache: ArtworkImageCache? = nil) {
        self.libraryService = libraryService
        self.artworkCache = artworkCache
    }

    func load() async {
        Logger.boot.notice("🟣 AlbumListViewModel.load() called")
        isLoading = true
        error = nil
        do {
            let result = try await libraryService.allAlbums()
            Logger.boot.notice("🟣 allAlbums() returned \(result.count, privacy: .public) items")
            albums = result
            // Every cover to disk in the background, so scrolling the grid finds them locally
            // rather than waiting on the server cell by cell.
            artworkCache?.prefetch(result.map { $0.coverArt ?? $0.id }, tier: .grid)
        } catch {
            Logger.boot.error("🔴 allAlbums() failed: \(error, privacy: .public)")
            self.error = UserFacingError.from(error)
        }
        isLoading = false
    }
}
