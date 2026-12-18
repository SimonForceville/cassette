// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

@Observable
@MainActor
final class ArtistListViewModel {
    var indexes: [ArtistIndex] = []
    var isLoading = false
    var error: UserFacingError?

    private let libraryService: any LibraryServiceProtocol
    private let artworkCache: ArtworkImageCache?

    init(libraryService: any LibraryServiceProtocol, artworkCache: ArtworkImageCache? = nil) {
        self.libraryService = libraryService
        self.artworkCache = artworkCache
    }

    func load() async {
        isLoading = true
        error = nil
        do {
            indexes = try await libraryService.artists()
            // Every artist's picture to disk in the background, so scrolling the grid finds them
            // locally. The grid tier also serves the list's small avatars from the same file.
            artworkCache?.prefetch(indexes.flatMap(\.artist).map { $0.coverArt ?? $0.id }, tier: .grid)
        } catch {
            self.error = UserFacingError.from(error)
        }
        isLoading = false
    }
}
