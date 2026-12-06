// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import OSLog
import SwiftUI

/// The library agent's suggestions for a playlist, shown between the playlist's header and its songs.
/// Each song can be played before it is added; playing doesn't touch the playlist.
struct PlaylistSuggestionsPanel: View {
    let model: PlaylistSuggestionsModel
    let playlistName: String
    /// The playlist's songs, never suggested.
    let inPlaylist: Set<String>
    /// Lines the panel up with the page's own content.
    var horizontalPadding: CGFloat = 32

    @Environment(\.appContainer) private var container

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
        }
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, horizontalPadding)
        .padding(.bottom, 12)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Label("Suggestions from \(model.agentName)", systemImage: "sparkles")
                .font(.system(size: 13, weight: .semibold))
                #if os(iOS)
                .lineLimit(1)
                #endif
            #if os(iOS)
            Spacer(minLength: 0)
            // Icons only: three labelled buttons plus the title do not fit a phone's width. The
            // 44 pt frames keep each one a full finger target.
            panelButton("play.fill", label: "Play All") { play(from: 0) }
                .disabled(model.suggestions.isEmpty)
            panelButton("arrow.clockwise", label: "Suggest More") {
                Task { await model.fetch(inPlaylist: inPlaylist) }
            }
            .disabled(model.phase == .loading)
            panelButton("xmark", label: "Close Suggestions") { model.close() }
            #else
            Spacer()
            if !model.suggestions.isEmpty {
                Button {
                    play(from: 0)
                } label: {
                    Label("Play All", systemImage: "play.fill")
                }
                .help("Listen to the suggestions; the playlist doesn't change")
            }
            Button {
                Task { await model.fetch(inPlaylist: inPlaylist) }
            } label: {
                Label("Suggest More", systemImage: "arrow.clockwise")
            }
            .disabled(model.phase == .loading)
            .help("Ask for \(PlaylistSuggestionsModel.batchSize) other songs")
            Button {
                model.close()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Close the suggestions")
            .accessibilityLabel("Close Suggestions")
            #endif
        }
        .controlSize(.small)
    }

    #if os(iOS)
    private func panelButton(_ systemName: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(label))
    }
    #endif

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Asking \(model.agentName)…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
        case .failed(let message):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Text(message)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("Try Again") { Task { await model.fetch(inPlaylist: inPlaylist) } }
                    .controlSize(.small)
            }
            .padding(.vertical, 6)
        case .loaded:
            if model.suggestions.isEmpty {
                Text(model.emptyMessage ?? String(localized: "No more suggestions for now."))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(model.suggestions.enumerated()), id: \.element.id) { index, suggestion in
                        row(suggestion, index: index)
                    }
                }
            }
        }
    }

    private func row(_ suggestion: PlaylistSuggestion, index: Int) -> some View {
        let song = suggestion.song
        let isCurrent = container?.playerState.currentTrack?.id == song.id
        let isAdding = model.addingIds.contains(song.id)
        return HStack(spacing: 10) {
            Button {
                play(from: index)
            } label: {
                ZStack {
                    CoverArtView(id: song.coverArtId ?? song.id, size: 36)
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    Image(systemName: isCurrent ? "speaker.wave.2.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                }
            }
            .buttonStyle(.plain)
            .help("Listen")
            .accessibilityLabel("Play \(song.title)")
            #if os(iOS)
            .frame(minWidth: 44, minHeight: 44)
            #endif

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.cassetteAccent : .primary)
                    .lineLimit(1)
                Text(subtitle(suggestion))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    // The agent's reason can be longer than the row; the full line is a hover away.
                    .help(subtitle(suggestion))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            #if os(macOS)
            .onTapGesture(count: 2) { play(from: index) }
            #else
            // A phone has no hover and double-tap is not a convention here: one tap listens.
            .onTapGesture { play(from: index) }
            #endif

            #if os(macOS)
            if song.duration > 0 {
                Text(Duration.seconds(song.duration).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            #endif

            Button {
                Task { await model.add(suggestion, playlistName: playlistName) }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .controlSize(.small)
            .disabled(isAdding)
            .help("Add to \(playlistName)")
            #if os(iOS)
            .frame(minHeight: 44)
            #endif

            Button {
                model.reject(suggestion)
            } label: {
                Image(systemName: "hand.thumbsdown")
            }
            .buttonStyle(.borderless)
            .disabled(isAdding)
            .help("Not for this playlist: \(model.agentName) won't suggest it here again")
            .accessibilityLabel("Not for This Playlist")
            #if os(iOS)
            .frame(width: 44, height: 44)
            #endif
        }
        .padding(.vertical, 3)
    }

    /// "Artist · Album", then the agent's reason when it gave one.
    private func subtitle(_ suggestion: PlaylistSuggestion) -> String {
        let song = suggestion.song
        var parts = [song.artist, song.albumName].compactMap { $0?.isEmpty == false ? $0 : nil }
        if let reason = suggestion.reason { parts.append(reason) }
        return parts.joined(separator: " · ")
    }

    /// Plays the suggestions still on screen, from `index`. No playback source: the songs are not in
    /// the playlist, so the player bar must not offer to remove them from it.
    private func play(from index: Int) {
        let songs = model.suggestions.map(\.song)
        guard songs.indices.contains(index) else { return }
        Task {
            do {
                try await container?.playerService.play(tracks: songs, startIndex: index, source: nil)
            } catch {
                Logger.player.error("[PLAYBACK] suggestion play failed: \(error, privacy: .public)")
            }
        }
    }
}
