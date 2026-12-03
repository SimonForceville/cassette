// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Lets a detail view build its view model while the first `body` is evaluated instead of in `.task`.
///
/// A view model created in `.task` and kept in `@State` means the screen's first frame is always the
/// empty loading state, even when the view model could already have drawn cached content. This
/// holder is a plain reference, not observable: filling it during `body` changes no state and
/// triggers no second pass, and `@State` keeps the same instance for the view's lifetime.
final class ViewModelHolder<ViewModel: AnyObject> {
    private var viewModel: ViewModel?

    /// The view model, created with `make` on first use. `make` returning nil (no container yet)
    /// leaves the holder empty so a later call can try again.
    func resolve(_ make: () -> ViewModel?) -> ViewModel? {
        if let viewModel { return viewModel }
        viewModel = make()
        return viewModel
    }
}
