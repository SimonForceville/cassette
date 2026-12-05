// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Asks for a playlist in words; the library agent picks the songs. The sheet only collects the
/// description: the request itself belongs to the app's coordinator, so it carries on after the
/// sheet closes and reports through toasts, like a playlist built from a song.
struct DescribePlaylistSheet: View {
    /// The user's name for their library agent.
    let agentName: String
    let onSubmit: (String) -> Void

    /// The agent reads the first 500 characters.
    static let maxLength = 500

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var prompt: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Playlist from a Description")
                .font(.title3.weight(.semibold))

            Text("Say what you want to hear. \(agentName) picks the songs from your library.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Soft morning jazz with female vocals for waking up", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...6)
                .focused($isFocused)
                .onSubmit(submit)
                .onChange(of: text) { _, new in
                    if new.count > Self.maxLength { text = String(new.prefix(Self.maxLength)) }
                }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(prompt.isEmpty)
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 440)
        #else
        .presentationDetents([.medium])
        #endif
        .onAppear { isFocused = true }
    }

    private func submit() {
        guard !prompt.isEmpty else { return }
        onSubmit(prompt)
        dismiss()
    }
}
