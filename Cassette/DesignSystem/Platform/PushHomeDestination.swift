// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

extension EnvironmentValues {
    /// Pushes onto the navigation stack on screen, for views that cannot use a NavigationLink: a
    /// context menu action, or the full player presented over the tabs. Set by the macOS detail
    /// column and by every iOS stack that can show song rows; nil where nothing can push.
    @Entry var pushHomeDestination: PushHomeDestinationAction? = nil
}

/// A push onto the stack on screen, carrying the same destinations a Home row would.
struct PushHomeDestinationAction {
    let push: (HomeDestination) -> Void
    func callAsFunction(_ destination: HomeDestination) { push(destination) }
}
