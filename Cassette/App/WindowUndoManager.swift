// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
#if os(macOS)
import AppKit
#endif

extension PlaylistUndo {
    /// The undo manager Edit ▸ Undo talks to. macOS only; iOS has no Edit menu and gets nil, which registers nothing.
    ///
    /// The main window, not the key window: the Add to Playlist sheet is a key window of its own and is gone a
    /// moment after it adds, which would take its undo history with it. The key window is only the fallback.
    static func windowUndoManager() -> UndoManager? {
        #if os(macOS)
        NSApp?.mainWindow?.undoManager ?? NSApp?.keyWindow?.undoManager
        #else
        nil
        #endif
    }
}
