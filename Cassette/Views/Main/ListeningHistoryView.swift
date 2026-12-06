// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import OSLog

/// What was played on this device, newest first, grouped by day: the plays Cassette already records
/// for Wrapped (30 seconds or more, or played to the end). Tap (or double-click on the Mac) plays a
/// song again; the context menu has the usual song actions (Play Next, Add to Queue, Go to Album, …).
struct ListeningHistoryView: View {
    @Environment(\.appContainer) private var container
    @State private var days: [HistoryDay] = []
    @State private var hasLoaded = false

    /// Enough for a few days of listening; the list is built from local data in milliseconds.
    private static let limit = 300

    var body: some View {
        Group {
            if days.isEmpty {
                if hasLoaded {
                    EmptyStateView(
                        systemImage: "clock.arrow.circlepath",
                        title: "No History Yet",
                        subtitle: "Songs you listen to for 30 seconds or more show up here."
                    )
                } else {
                    Color.clear
                }
            } else {
                List {
                    ForEach(days) { day in
                        Section(day.title) {
                            ForEach(day.plays) { play in
                                HistoryRow(play: play)
                                    #if os(iOS)
                                    .listRowBackground(Color.clear)
                                    #endif
                            }
                        }
                    }
                }
                .listStyle(.plain)
                #if os(iOS)
                // Shown over the full player's dominant colour, not a system background.
                .scrollContentBackground(.hidden)
                #endif
            }
        }
        // A play is recorded when its track ends or is skipped, so a track change is when the
        // list can have grown.
        .task(id: container?.playerState.currentTrack?.id) { await load() }
    }

    private func load() async {
        guard let container, let serverId = container.serverState.activeServer?.id else {
            hasLoaded = true
            return
        }
        let events = await container.statsService.recentEvents(limit: Self.limit, serverId: serverId.uuidString)
        days = HistoryDay.group(events, calendar: .current, now: Date())
        hasLoaded = true
    }
}

/// One play, as a song the player and the song menu can use.
struct HistoryPlay: Identifiable, Hashable {
    let id: String
    let song: DisplayableSong
    let playedAt: Date
}

/// The plays of one calendar day.
struct HistoryDay: Identifiable, Hashable {
    let id: Date
    let title: String
    let plays: [HistoryPlay]

    /// Groups `events` (newest first) by day: "Today", "Yesterday", then the date.
    static func group(_ events: [PlaybackEventDTO], calendar: Calendar, now: Date) -> [HistoryDay] {
        var days: [HistoryDay] = []
        var currentDay: Date?
        var plays: [HistoryPlay] = []
        func flush() {
            guard let day = currentDay, !plays.isEmpty else { return }
            days.append(HistoryDay(id: day, title: title(for: day, calendar: calendar, now: now), plays: plays))
        }
        for (index, event) in events.enumerated() {
            let day = calendar.startOfDay(for: event.timestamp)
            if day != currentDay {
                flush()
                currentDay = day
                plays = []
            }
            plays.append(HistoryPlay(
                id: "\(index)-\(event.trackId)-\(event.timestamp.timeIntervalSince1970)",
                song: DisplayableSong(event: event),
                playedAt: event.timestamp
            ))
        }
        flush()
        return days
    }

    static func title(for day: Date, calendar: Calendar, now: Date) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return String(localized: "Today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)),
           calendar.isDate(day, inSameDayAs: yesterday) {
            return String(localized: "Yesterday")
        }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

extension DisplayableSong {
    /// A song rebuilt from a recorded play. Plays keep only what Wrapped needs, so the cover is
    /// looked up by the song's own id (which Navidrome serves) and the rest stays empty.
    nonisolated init(event: PlaybackEventDTO) {
        self.init(
            id: event.trackId,
            title: event.trackTitle,
            artist: event.artistName.isEmpty ? nil : event.artistName,
            albumId: event.albumId,
            albumName: event.albumTitle,
            artistId: event.artistId,
            genre: event.genre,
            duration: event.trackDuration,
            trackNumber: nil,
            isDownloaded: false,
            coverArtId: nil,
            audioFormat: nil,
            replayGainTrackGain: nil,
            replayGainTrackPeak: nil,
            replayGainAlbumGain: nil,
            replayGainAlbumPeak: nil,
            replayGainBaseGain: nil,
            replayGainFallbackGain: nil
        )
    }
}

private struct HistoryRow: View {
    let play: HistoryPlay

    @Environment(\.appContainer) private var container

    var body: some View {
        HStack(spacing: 10) {
            CoverArtView(id: play.song.coverArtId ?? play.song.id, size: 32)
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 2) {
                Text(play.song.title)
                    .font(.system(size: 13))
                    .lineLimit(1)
                if let artist = play.song.artist {
                    Text(artist)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(play.playedAt, format: .dateTime.hour().minute())
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        #if os(macOS)
        .onTapGesture(count: 2) {
            playSong()
        }
        #else
        .onTapGesture {
            HapticFeedback.light.trigger()
            playSong()
        }
        #endif
        .contextMenu {
            SongContextMenuItems(song: play.song)
        }
    }

    /// Named `playSong`, not `play`: `play` is this row's stored `HistoryPlay`, and a method of the
    /// same name is an invalid redeclaration.
    private func playSong() {
        Task {
            do {
                try await container?.playerService.play(tracks: [play.song], startIndex: 0)
            } catch {
                Logger.player.error("[PLAYBACK] play from history failed: \(error, privacy: .public)")
            }
        }
    }
}
