// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

// The "Add to Library" part of search, on both platforms: asks the library agent for candidates
// when the user clicks, and follows the additions it starts.
//
// Both views here read @Observable state (the agent service, the tracker, the view model), so they
// must stay children: SearchView's body must never observe any of it (see the warning at the top of
// SearchView.swift). Nothing here talks to the agent until the user clicks.

/// The section itself, shown after the other results once the local search has finished.
struct AddToLibrarySection: View {
    let query: String

    @Environment(\.appContainer) private var container
    @State private var model = AddToLibraryViewModel()

    var body: some View {
        if let container, container.libraryAgentService.isConfigured, !query.isEmpty {
            Section("Add to Library") {
                content(container)
            }
            .onChange(of: query) { model.reset() }
        }
    }

    @ViewBuilder
    private func content(_ container: AppContainer) -> some View {
        let agent = container.libraryAgentService
        switch model.phase {
        case .idle, .searching:
            Button {
                Task { await model.find(query: query, service: agent) }
            } label: {
                AddToLibraryRow(
                    title: String(localized: "Find \"\(query)\""),
                    subtitle: String(localized: "Ask \(agent.displayName) to add it to your library")
                ) {
                    IconTile(systemImage: "plus.magnifyingglass")
                } trailing: {
                    if case .searching = model.phase { ProgressView().controlSize(.small) }
                }
            }
            .buttonStyle(.plain)
            .disabled(model.phase == .searching)
        case .results(let candidates):
            if candidates.isEmpty {
                AddToLibraryRow(
                    title: String(localized: "\(agent.displayName) found nothing for \"\(query)\""),
                    subtitle: nil
                ) {
                    IconTile(systemImage: "magnifyingglass")
                } trailing: {
                    EmptyView()
                }
            } else {
                ForEach(candidates) { candidate in
                    CandidateRow(candidate: candidate, tracker: container.acquisitionTracker)
                }
            }
        case .failed(let message):
            AddToLibraryRow(title: message, subtitle: nil) {
                IconTile(systemImage: "exclamationmark.triangle")
            } trailing: {
                Button("Try Again") { Task { await model.find(query: query, service: agent) } }
            }
        }
    }
}

/// Keeps the tracked jobs fresh while search is on screen. Zero-sized, placed behind the results
/// list so it exists whether or not the section has been scrolled into view. The task restarts when
/// a job is added and ends by itself once every job is finished.
struct AcquisitionPoller: View {
    @Environment(\.appContainer) private var container

    var body: some View {
        let tracker = container?.acquisitionTracker
        Color.clear
            .frame(width: 0, height: 0)
            .task(id: tracker?.hasUnfinished ?? false) {
                await tracker?.pollUntilSettled()
            }
    }
}

/// The empty-results state of search, with the section under it when the agent is set up.
struct SearchNoResultsView: View {
    let query: String

    @Environment(\.appContainer) private var container

    var body: some View {
        let empty = EmptyStateView(
            systemImage: "magnifyingglass",
            title: "No results",
            subtitle: "Try a different search term."
        )
        if container?.libraryAgentService.isConfigured == true {
            List {
                empty.listRowSeparator(.hidden)
                AddToLibrarySection(query: query)
            }
            .listStyle(.plain)
            .miniPlayerBottomMargin()
        } else {
            empty
        }
    }
}

// MARK: - Rows

/// Same layout as the album and song rows: 56 pt leading tile, two text lines, trailing control.
private struct AddToLibraryRow<Leading: View, Trailing: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: CassetteSpacing.m) {
            leading()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.cassetteCellTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.cassetteCellSubtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.vertical, CassetteSpacing.xs)
        .contentShape(Rectangle())
    }
}

private struct IconTile: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.title2)
            .foregroundStyle(.secondary)
            .frame(width: Self.size, height: Self.size)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: CassetteCornerRadius.standard))
    }

    static let size: CGFloat = 56
}

private struct CandidateRow: View {
    let candidate: LibraryAgentCandidate
    let tracker: AcquisitionTracker

    @Environment(\.appContainer) private var container
    #if os(macOS)
    @Environment(\.pushHomeDestination) private var pushHomeDestination
    #endif

    private var subtitle: String {
        AddToLibraryViewModel.subtitle(for: candidate)
    }

    private var openableAlbumId: String? {
        candidate.availability == .inLibrary ? candidate.navidromeAlbumId : nil
    }

    var body: some View {
        let row = AddToLibraryRow(title: candidate.title, subtitle: subtitle) {
            cover
        } trailing: {
            trailing
        }
        if let albumId = openableAlbumId {
            let destination = HomeDestination.albumById(
                id: albumId, name: candidate.album ?? candidate.title,
                subtitle: "", coverArtId: nil, hasZoomSource: false
            )
            #if os(macOS)
            Button {
                pushHomeDestination?(destination)
            } label: { row }
            .buttonStyle(.plain)
            #else
            NavigationLink(value: destination) { row }
            #endif
        } else {
            row
        }
    }

    private var cover: some View {
        AsyncImage(url: candidate.coverUrl) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "music.note")
                .font(.title2)
                .foregroundStyle(.secondary)
        }
        .frame(width: IconTile.size, height: IconTile.size)
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: CassetteCornerRadius.standard))
        .cassetteCoverStyle()
    }

    @ViewBuilder
    private var trailing: some View {
        if candidate.availability == .inLibrary {
            HStack(spacing: CassetteSpacing.xs) {
                Text("In Library")
                #if os(macOS)
                // On iOS the NavigationLink draws the system chevron for the whole row.
                if openableAlbumId != nil { Image(systemName: "chevron.right") }
                #endif
            }
            .font(.cassetteCaption)
            .foregroundStyle(.secondary)
        } else if let entry = tracker.entry(for: candidate) {
            Text(AcquisitionTracker.statusText(for: entry.job))
                .font(.cassetteCaption)
                .foregroundStyle(entry.job?.state == .failed ? Color.red : .secondary)
                .help(entry.job?.state == .failed ? (entry.job?.message ?? "") : "")
        } else if tracker.isStarting(candidate) {
            ProgressView().controlSize(.small)
        } else if candidate.availability == .queued {
            Text("Queued")
                .font(.cassetteCaption)
                .foregroundStyle(.secondary)
        } else {
            Button("Add") {
                Task {
                    do {
                        try await tracker.start(candidate)
                    } catch {
                        container?.toastService.showError(error.localizedDescription)
                    }
                }
            }
            #if os(iOS)
            // The row is 56 pt tall; a bare text label would leave a target well under 44 pt.
            .frame(minWidth: 44, minHeight: 44)
            #endif
        }
    }
}
