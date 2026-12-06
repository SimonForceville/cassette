// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Address, token and name of the library agent. Saved only after a successful connection test.
struct LibraryAgentSettingsView: View {
    @Environment(\.appContainer) private var container
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var address = ""
    @State private var token = ""
    @State private var status: Status = .idle
    @State private var didLoad = false

    private enum Status: Equatable {
        case idle
        case testing
        case connected(String?)
        case failed(String)
    }

    private var service: LibraryAgentService? { container?.libraryAgentService }
    private var parsedAddress: URL? { LibraryAgentConfig.parseAddress(address) }
    private var canSave: Bool {
        parsedAddress != nil && !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && status != .testing
    }

    var body: some View {
        Form {
            Section {
                Text("A library agent is a self-hosted assistant that adds music to your server and builds playlists on it. With one set up, search offers to add what your library doesn't have, a song's menu can start a playlist from it, and removing a song from a playlist tells the agent it didn't fit.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                TextField("Name", text: $name, prompt: Text("Library Agent"))
                TextField("Address", text: $address, prompt: Text(verbatim: "http://192.0.2.10:8080"))
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                SecureField("Token", text: $token)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
            } header: {
                Text("Connection")
            } footer: {
                statusLine
            }

            Section {
                HStack {
                    if service?.isConfigured == true {
                        Button("Forget", role: .destructive) {
                            Task {
                                await service?.forget()
                                name = ""; address = ""; token = ""; status = .idle
                            }
                        }
                    }
                    Spacer()
                    Button("Test & Save") { Task { await testAndSave() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canSave)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Library Agent")
        .navigationBarTitleDisplayModeInline()
        #if os(macOS)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
        #endif
        .task {
            guard !didLoad, let config = service?.config else { return }
            didLoad = true
            name = config.name
            address = config.baseURL.absoluteString
            token = config.token
            status = .connected(nil)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch status {
        case .idle:
            EmptyView()
        case .testing:
            Label("Connecting…", systemImage: "hourglass")
                .foregroundStyle(.secondary)
        case .connected(let version):
            Label(version.map { String(localized: "Connected (version \($0))") } ?? String(localized: "Connected"),
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }

    private func testAndSave() async {
        guard let service, let url = parsedAddress else { return }
        let config = LibraryAgentConfig(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            baseURL: url,
            token: token.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        status = .testing
        do {
            let health = try await service.testConnection(config)
            guard health.ok else {
                status = .failed(String(localized: "The agent says it isn't ready."))
                return
            }
            try await service.save(config)
            status = .connected(health.version)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }
}
