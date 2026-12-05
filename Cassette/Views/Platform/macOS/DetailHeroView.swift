// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftUI

struct DetailHeroView<Accessory: View>: View {
    let coverArtId: String?
    let title: String
    let primaryLine: String?
    let secondaryLine: String?
    /// Label and value rows under the lines above; empty for a page that has none.
    var facts: [DetailFact] = []
    /// Set for a page whose title can be changed: a double-click on the title edits it in place,
    /// Return or a click elsewhere saves, Escape leaves it as it was.
    var onRename: ((String) -> Void)? = nil
    let primaryAction: () -> Void
    let secondaryAction: () -> Void
    /// More buttons after Play and Shuffle, in the same row.
    @ViewBuilder let accessory: () -> Accessory

    @State private var isRenaming = false
    @State private var draftTitle = ""
    @FocusState private var titleFieldFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            coverSection
            metadataSection
        }
        .padding(32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: CassetteMacOSLayout.heroHeight)
    }

    private var coverSection: some View {
        Group {
            if let id = coverArtId {
                CoverArtView(id: id, size: Int(CassetteMacOSLayout.heroCoverArtSize), tier: .hero)
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.15))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 60))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: CassetteMacOSLayout.heroCoverArtSize, height: CassetteMacOSLayout.heroCoverArtSize)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                titleView

                if let primaryLine {
                    Text(primaryLine)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.cassetteAccent)
                        .lineLimit(1)
                }

                if let secondaryLine {
                    Text(secondaryLine)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .padding(.top, 2)
                }

                if !facts.isEmpty {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
                        ForEach(facts) { fact in
                            GridRow {
                                Text(fact.label)
                                    .foregroundStyle(.secondary)
                                Text(fact.value)
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .font(.system(size: 13))
                    .padding(.top, 14)
                }
            }

            Spacer()

            HStack(spacing: 12) {
                Button(action: primaryAction) {
                    Label("Play", systemImage: "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(Color.cassetteAccent)

                Button(action: secondaryAction) {
                    Label("Shuffle", systemImage: "shuffle")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                accessory()
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: CassetteMacOSLayout.heroCoverArtSize)
    }
}

extension DetailHeroView {
    private static var titleFont: Font { .system(size: 28, weight: .bold) }

    @ViewBuilder
    fileprivate var titleView: some View {
        if isRenaming {
            TextField("Name", text: $draftTitle)
                .textFieldStyle(.plain)
                .font(Self.titleFont)
                .focused($titleFieldFocused)
                .onAppear { titleFieldFocused = true }
                .onSubmit { commitRename() }
                .onExitCommand { isRenaming = false }
                // A click anywhere else saves, as in Finder.
                .onChange(of: titleFieldFocused) { _, focused in
                    if !focused { commitRename() }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                .padding(.leading, -6)
        } else if onRename != nil {
            Text(title)
                .font(Self.titleFont)
                .lineLimit(2)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    draftTitle = title
                    isRenaming = true
                }
                .help("Double-click to rename")
        } else {
            Text(title)
                .font(Self.titleFont)
                .lineLimit(2)
        }
    }

    /// Runs once per edit: Return removes the field, which also takes its focus away.
    private func commitRename() {
        guard isRenaming else { return }
        isRenaming = false
        let name = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != title { onRename?(name) }
    }
}

extension DetailHeroView where Accessory == EmptyView {
    init(
        coverArtId: String?,
        title: String,
        primaryLine: String?,
        secondaryLine: String?,
        primaryAction: @escaping () -> Void,
        secondaryAction: @escaping () -> Void
    ) {
        self.init(coverArtId: coverArtId, title: title, primaryLine: primaryLine, secondaryLine: secondaryLine,
                  primaryAction: primaryAction, secondaryAction: secondaryAction, accessory: { EmptyView() })
    }
}
#endif
