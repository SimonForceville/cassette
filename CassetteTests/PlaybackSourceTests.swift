// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import Observation
@testable import Cassette

private nonisolated final class Flag: @unchecked Sendable { var value = false }

/// The rules for the player's playback source. `PlayerService` is an actor that owns an audio engine and a dozen
/// services, so it is not built in tests; it routes every queue change through `PlayerState.apply(_:)`, which is
/// where the rules live: a play call that names a source sets it, one that names none clears it, and a skip passes
/// `.keep`. Queue edits (play next, add to queue) never touch the source at all.
@Suite("Playback source")
@MainActor
struct PlaybackSourceTests {
    private let mixtape = PlaybackSource.playlist(id: "pl-1", name: "Mixtape")
    private let other = PlaybackSource.playlist(id: "pl-2", name: "Other")

    @Test("a play call from a playlist sets the source")
    func playlistPlaySets() {
        let state = PlayerState()
        state.apply(.set(mixtape))
        #expect(state.playbackSource == mixtape)
    }

    @Test("another play call, naming no source, clears it")
    func otherPlayClears() {
        let state = PlayerState()
        state.apply(.set(mixtape))
        state.apply(.set(nil))
        #expect(state.playbackSource == nil)
    }

    @Test("playing a different playlist replaces it")
    func differentPlaylistReplaces() {
        let state = PlayerState()
        state.apply(.set(mixtape))
        state.apply(.set(other))
        #expect(state.playbackSource == other)
    }

    @Test("a skip or a restart of the same queue keeps it")
    func skipKeeps() {
        let state = PlayerState()
        state.apply(.set(mixtape))
        state.apply(.keep)
        #expect(state.playbackSource == mixtape)

        let empty = PlayerState()
        empty.apply(.keep)
        #expect(empty.playbackSource == nil, "keeping nothing leaves nothing")
    }

    @Test("queue edits leave the source alone")
    func queueEditsKeep() {
        let state = PlayerState()
        state.apply(.set(mixtape))
        // What play next and add to queue do to the state: they edit the queue and nothing else.
        state.queue.append(song("a"))
        state.queue.insert(song("b"), at: 0)
        #expect(state.playbackSource == mixtape)
    }

    @Test("writing the same source again does not wake observers")
    func sameValueIsSilent() {
        let state = PlayerState()
        state.apply(.set(mixtape))
        let fired = Flag()
        withObservationTracking {
            _ = state.playbackSource
        } onChange: {
            fired.value = true
        }
        state.apply(.set(mixtape))
        state.apply(.keep)
        #expect(!fired.value, "the player bar reads this; only a real change may re-render it")

        state.apply(.set(nil))
        #expect(fired.value)
    }

    @Test("a caller that names no source passes nil to the player")
    func legacyPlayOverloadClears() async throws {
        let player = MockPlayerService()
        try await player.play(tracks: [song("a")], startIndex: 0)
        try await player.playShuffled(tracks: [song("a")])
        try await player.play(tracks: [song("a")], startIndex: 0, source: mixtape)
        #expect(player.playedSources == [nil, nil, mixtape])
    }

    private func song(_ id: String) -> DisplayableSong {
        DisplayableSong(
            id: id, title: id, artist: "Artist", albumId: nil,
            albumName: nil, artistId: nil, genre: nil, duration: 180,
            trackNumber: nil, isDownloaded: false, coverArtId: nil, audioFormat: nil,
            replayGainTrackGain: nil, replayGainTrackPeak: nil,
            replayGainAlbumGain: nil, replayGainAlbumPeak: nil,
            replayGainBaseGain: nil, replayGainFallbackGain: nil
        )
    }
}
