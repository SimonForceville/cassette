// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import Foundation

nonisolated enum SidebarSection: String, Hashable, Identifiable, CaseIterable {
    case home
    case radio
    case freshReleases
    case wrapped
    case albums
    case artists
    case songs
    case playlists
    case favorites
    case downloads

    var id: String { rawValue }

    var displayLabel: String {
        switch self {
        case .home:      return "Home"
        case .radio:         return "Radio"
        case .freshReleases: return "Fresh Releases"
        case .wrapped:       return "Wrapped"
        case .albums:        return "Albums"
        case .artists:   return "Artists"
        case .songs:     return "Songs"
        case .playlists: return "Playlists"
        case .favorites: return "Favorites"
        case .downloads: return "Downloads"
        }
    }

    var systemImage: String {
        switch self {
        case .home:      return "house"
        case .radio:         return "antenna.radiowaves.left.and.right"
        case .freshReleases: return "sparkles"
        case .wrapped:       return "play.square.stack"
        case .albums:        return "square.stack"
        case .artists:   return "music.mic"
        case .songs:     return "music.note"
        case .playlists: return "music.note.list"
        case .favorites: return "star"
        case .downloads: return "arrow.down.circle"
        }
    }
}

// MARK: - Hiding sections

extension SidebarSection {
    /// UserDefaults key of the sections hidden from the sidebar, stored as comma-separated raw
    /// values so `@AppStorage` can hold it.
    static let hiddenSectionsKey = "cassette.sidebar.hiddenSections"

    /// Every section but Home, which stays: it is where the window opens and where the sidebar
    /// falls back to when the section on screen gets hidden.
    static var hideable: [SidebarSection] { allCases.filter { $0 != .home } }

    static func decodeHidden(_ raw: String) -> Set<SidebarSection> {
        Set(raw.split(separator: ",").compactMap { SidebarSection(rawValue: String($0)) })
            .subtracting([.home])
    }

    static func encodeHidden(_ sections: Set<SidebarSection>) -> String {
        sections.subtracting([.home]).map(\.rawValue).sorted().joined(separator: ",")
    }
}

nonisolated enum SidebarDestination: Hashable {
    case section(SidebarSection)
    case pinned(String) // PinnedItem.id — "{type}:{itemId}"
}
#endif
