// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftUI

/// "Complete Album": the album's full release as the library agent found it, between the album's
/// header and its songs. Every track says whether the library has it, and one button has the agent
/// fetch the missing ones.
struct AlbumCompletionPanel: View {
    let model: AlbumCompletionModel
    /// Called once when the download ends with songs added, so the page can show them.
    let onAdded: () -> Void
    /// Lines the panel up with the page's own content.
    var horizontalPadding: CGFloat = 32

    @Environment(\.pushHomeDestination) private var pushHomeDestination

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
        }
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, horizontalPadding)
        .padding(.bottom, 12)
        // Follows the download while the panel is open; ends by itself once the job is finished.
        .background(AcquisitionPoller())
        // Only a download seen running from here: a job that had already ended (started earlier, or
        // seen again after the page reloaded) must not reload the page over and over.
        .onChange(of: addedState) { old, new in
            if old == false && new == true { onAdded() }
        }
    }

    /// Nil without a running or added download, false while one runs, true once it added songs.
    private var addedState: Bool? {
        guard let entry = model.job else { return nil }
        guard let state = entry.job?.state, state.isFinished else { return false }
        return state == .done || state == .partial ? true : nil
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Label("Complete Album with \(model.agentName)", systemImage: "rectangle.stack.badge.plus")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Button {
                model.close()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Close")
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking up the full album…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        case .failed(let message):
            HStack(spacing: 10) {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Try Again") { Task { await model.open() } }
            }
        case .loaded(let found):
            if let candidate = found.candidate {
                release(candidate)
            } else {
                Text(found.message ?? String(localized: "\(model.agentName) found no release of this album."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func release(_ candidate: LibraryAgentCandidate) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: releaseLine(candidate))
                    .font(.system(size: 12, weight: .medium))
                Text(verbatim: AlbumCompletionModel.summary(
                    inLibrary: model.inLibrary, missing: model.missing.count, onTheirWay: model.onTheirWay))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            trackList(artist: candidate.artist)
            footer(candidate)
        }
    }

    /// "Lonerism · Tame Impala · Album · 2012 · 12 tracks"
    private func releaseLine(_ candidate: LibraryAgentCandidate) -> String {
        let subtitle = AddToLibraryViewModel.subtitle(for: candidate)
        return [candidate.title, subtitle, String(localized: "\(model.tracks.count) tracks")]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private func trackList(artist: String) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.tracks) { track in
                    ReleaseTrackRow(track: track, albumArtist: artist)
                }
            }
        }
        .frame(maxHeight: 220)
        .fixedSize(horizontal: false, vertical: model.tracks.count <= 8)
    }

    // MARK: - Footer

    @ViewBuilder
    private func footer(_ candidate: LibraryAgentCandidate) -> some View {
        HStack(spacing: 10) {
            if let entry = model.job {
                jobStatus(entry)
            } else if model.isStarting {
                ProgressView().controlSize(.small)
                Text("Asking \(model.agentName)…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else if model.missing.isEmpty {
                Text(model.onTheirWay > 0 ? "The rest of the album is already on its way." : "You have every track of this album.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    Task { await model.downloadMissing() }
                } label: {
                    Label(downloadTitle, systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.cassetteAccent)
                .help("\(model.agentName) fetches the missing tracks; the ones you have are not fetched again")
            }
            Spacer()
        }
        if let error = model.startError {
            Text(error)
                .font(.system(size: 12))
                .foregroundStyle(.red)
        }
    }

    private var downloadTitle: String {
        let count = model.missing.count
        return count == 1 ? String(localized: "Download 1 Missing Song") : String(localized: "Download \(count) Missing Songs")
    }

    @ViewBuilder
    private func jobStatus(_ entry: AcquisitionTracker.Entry) -> some View {
        if !entry.isFinished {
            ProgressView().controlSize(.small)
        }
        Text(AcquisitionTracker.statusText(for: entry.job))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(entry.job?.state == .failed ? Color.red : .primary)
        if let message = entry.job?.message, !message.isEmpty {
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        // The new songs can land in an album of their own when their tags name the release
        // differently from the songs that were already here.
        if entry.isFinished, let landedIn = entry.job?.navidromeAlbumId, landedIn != model.albumId {
            Button("Show Added Songs") {
                pushHomeDestination?(.albumById(id: landedIn, name: model.completion?.candidate?.title ?? "",
                                                subtitle: "", coverArtId: nil, hasZoomSource: false))
            }
        }
    }
}

/// One track of the release: position, title, length, and whether the library has it.
private struct ReleaseTrackRow: View {
    let track: LibraryAgentReleaseTrack
    let albumArtist: String

    private var isMissing: Bool { track.availability == .new }

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: String(track.position))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 22, alignment: .trailing)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: track.title)
                    .font(.system(size: 12))
                    .foregroundStyle(isMissing ? .primary : .secondary)
                    .lineLimit(1)
                if let artist = track.artist, !artist.isEmpty,
                   artist.localizedCaseInsensitiveCompare(albumArtist) != .orderedSame {
                    Text(verbatim: artist)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let ms = track.durationMs, ms > 0 {
                Text(Duration.milliseconds(ms).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            status
                .frame(width: 16)
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private var status: some View {
        switch track.availability {
        case .inLibrary:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.secondary)
                .help("In your library")
                .accessibilityLabel("In your library")
        case .queued:
            Image(systemName: "clock")
                .foregroundStyle(.secondary)
                .help("Already on its way")
                .accessibilityLabel("Already on its way")
        case .new:
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(Color.cassetteAccent)
                .help("Missing")
                .accessibilityLabel("Missing")
        }
    }
}
#endif
