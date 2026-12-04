// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Where the queue now playing was started from. Only playlists are tracked: they are the one
/// source the player bar can act on ("Remove from Playlist").
nonisolated enum PlaybackSource: Equatable, Sendable {
    case playlist(id: String, name: String)
}

/// What a play call does to the playback source.
nonisolated enum PlaybackSourceChange: Equatable, Sendable {
    /// The queue is the same one continuing (a skip, or a restart from its first track).
    case keep
    /// A new queue replaces the old one. `nil` clears the source: every caller that does not
    /// name one lands here.
    case set(PlaybackSource?)
}

extension PlayerState {
    /// Applies a source change, writing only when the value really changes: the player bar reads
    /// `playbackSource`, and a same-value write would still wake it.
    func apply(_ change: PlaybackSourceChange) {
        guard case .set(let source) = change, playbackSource != source else { return }
        playbackSource = source
    }
}
