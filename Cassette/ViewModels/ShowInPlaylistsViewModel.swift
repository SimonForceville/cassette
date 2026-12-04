// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

/// Which song the "Show in Playlists" sheet is open for. Owned by `AppContainer` so every menu can open the
/// one sheet the macOS root presents, without threading callbacks through the views.
@MainActor
@Observable
final class ShowInPlaylistsPresenter {
    var song: DisplayableSong?
    /// The playlist the user picked, opened once the sheet has gone, so the page is not pushed underneath a
    /// sheet that is still closing.
    private var pendingPlaylist: PlaylistMembership?

    func present(_ song: DisplayableSong) { self.song = song }
    func dismiss() { song = nil }

    /// Closes the sheet and remembers which playlist to open after it.
    func open(_ playlist: PlaylistMembership) {
        pendingPlaylist = playlist
        song = nil
    }

    /// The playlist picked before the sheet closed, if any; cleared by reading it.
    func takePendingPlaylist() -> PlaylistMembership? {
        defer { pendingPlaylist = nil }
        return pendingPlaylist
    }
}

/// State behind the "Show in Playlists" sheet: draws the saved answer at once, then replaces it with the
/// refreshed one.
@MainActor
@Observable
final class ShowInPlaylistsViewModel {
    let song: DisplayableSong
    private(set) var result: MembershipResult?
    /// A refresh is running (over a saved answer, or with nothing to show yet).
    private(set) var isLoading = false
    /// Refetches done and to do during a refresh that has to read playlists; total is 0 until known.
    private(set) var progress: (done: Int, total: Int) = (0, 0)

    private let index: PlaylistMembershipIndex

    init(song: DisplayableSong, index: PlaylistMembershipIndex) {
        self.song = song
        self.index = index
    }

    /// `isOnline` false answers from the saved index only, marked stale, instead of waiting for requests
    /// that cannot succeed to time out.
    func load(isOnline: Bool = true) async {
        isLoading = true
        defer { isLoading = false }
        let saved = await index.cached(containing: song.id)
        guard isOnline else {
            result = MembershipResult(playlists: saved?.playlists ?? [], asOf: saved?.asOf, isStale: true)
            return
        }
        if let saved { result = saved }
        let songId = song.id
        result = await index.playlists(containing: songId, progress: { [weak self] done, total in
            guard let self else { return }
            Task { @MainActor in self.progress = (done, total) }
        })
    }
}
