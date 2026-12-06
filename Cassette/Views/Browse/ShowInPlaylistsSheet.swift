// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Lists the playlists that contain one song; picking one closes the sheet and opens that playlist.
struct ShowInPlaylistsSheet: View {
    let song: DisplayableSong
    /// Overrides the app-wide presenter, for a surface presented above the sheet's host (the full
    /// player shows its own). Called before the sheet dismisses itself.
    var onSelect: ((PlaylistMembership) -> Void)? = nil

    @Environment(\.appContainer) private var container
    @Environment(\.dismiss) private var dismiss
    @State private var vm: ShowInPlaylistsViewModel?

    var body: some View {
        Group {
            #if os(macOS)
            macOSBody
            #else
            iOSBody
            #endif
        }
        .task {
            guard vm == nil, let container else { return }
            let newVM = ShowInPlaylistsViewModel(song: song, index: container.playlistMembership)
            vm = newVM
            await newVM.load(isOnline: container.serverState.isOnline)
        }
    }

    // MARK: - macOS

    #if os(macOS)
    private var macOSBody: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show in Playlists")
                        .font(.headline)
                    Text(subtitle)
                        .font(.cassetteCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let vm, vm.isLoading, vm.result != nil {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
            Divider()
            Group {
                if let vm {
                    content(vm)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let vm, let result = vm.result, result.isStale {
                Divider()
                footer(result)
            }
        }
        .frame(minWidth: 400, minHeight: 380)
    }
    #endif

    // MARK: - iOS

    #if os(iOS)
    private var iOSBody: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Group {
                    if let vm {
                        content(vm)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let vm, let result = vm.result, result.isStale {
                    Divider()
                    footer(result)
                }
            }
            .navigationTitle("Show in Playlists")
            .navigationBarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if let vm, vm.isLoading, vm.result != nil {
                    ToolbarItem(placement: .primaryAction) {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
        }
    }
    #endif

    // MARK: - Shared content

    private var subtitle: String {
        if let artist = song.artist, !artist.isEmpty { return "\(song.title) — \(artist)" }
        return song.title
    }

    @ViewBuilder
    private func content(_ vm: ShowInPlaylistsViewModel) -> some View {
        if let result = vm.result {
            if result.playlists.isEmpty {
                if vm.isLoading {
                    checking(vm)
                } else {
                    EmptyStateView(
                        systemImage: "list.bullet.rectangle",
                        title: "Not in any playlist",
                        subtitle: "This song is not in any of your playlists."
                    )
                }
            } else {
                #if os(iOS)
                List {
                    Section {
                        ForEach(result.playlists) { playlist in
                            Button {
                                open(playlist)
                            } label: {
                                ShowInPlaylistsRow(playlist: playlist)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(subtitle)
                            .font(.cassetteCaption)
                    }
                }
                .cassetteSheetListStyle()
                #else
                List(result.playlists) { playlist in
                    Button {
                        open(playlist)
                    } label: {
                        ShowInPlaylistsRow(playlist: playlist)
                    }
                    .buttonStyle(.plain)
                }
                .cassetteSheetListStyle()
                #endif
            }
        } else {
            checking(vm)
        }
    }

    private func checking(_ vm: ShowInPlaylistsViewModel) -> some View {
        VStack(spacing: CassetteSpacing.m) {
            ProgressView()
            if vm.progress.total > 0 {
                Text("Checking playlists… \(vm.progress.done) of \(vm.progress.total)")
                    .font(.cassetteCaption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func footer(_ result: MembershipResult) -> some View {
        Group {
            if let asOf = result.asOf {
                Text("Offline — last checked \(asOf, format: .relative(presentation: .named))")
            } else {
                Text("Offline — not checked yet")
            }
        }
        .font(.cassetteCaption)
        .foregroundStyle(.secondary)
        .padding(CassetteSpacing.s)
    }

    private func open(_ playlist: PlaylistMembership) {
        if let onSelect {
            onSelect(playlist)
            dismiss()
        } else {
            container?.showInPlaylists.open(playlist)
        }
    }
}

/// Presents the sheet for whichever song `presenter.song` names. Applied once per window root (the
/// macOS root, the iOS tab view).
struct ShowInPlaylistsPresentation: ViewModifier {
    let presenter: ShowInPlaylistsPresenter?
    /// Opens the picked playlist. The root pushes it onto the stack on screen: switching section first (what
    /// `postNavigateToPlaylist` does) loses the push when the current section already shows a pushed page.
    let openPlaylist: (PlaylistMembership) -> Void

    func body(content: Content) -> some View {
        // Read in `body`, so Observation re-renders this modifier when a menu sets the song.
        let song = presenter?.song
        content.sheet(
            item: Binding(get: { song }, set: { presenter?.song = $0 }),
            onDismiss: {
                guard let playlist = presenter?.takePendingPlaylist() else { return }
                openPlaylist(playlist)
            }
        ) { song in
            ShowInPlaylistsSheet(song: song)
        }
    }
}

private struct ShowInPlaylistsRow: View {
    let playlist: PlaylistMembership

    var body: some View {
        HStack(spacing: CassetteSpacing.m) {
            PlaylistCoverThumbnail(
                playlistId: playlist.id,
                serverId: nil,
                coverArtId: playlist.coverArt ?? playlist.id,
                title: playlist.name,
                size: 44
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.cassetteCellTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(playlist.songCount) songs")
                    .font(.cassetteCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if playlist.occurrences > 1 {
                Text("×\(playlist.occurrences)")
                    .font(.cassetteCaption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, CassetteSpacing.xs)
        .contentShape(Rectangle())
    }
}
