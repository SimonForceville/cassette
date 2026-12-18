// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

// MARK: - Reading ArtworkImageCache in body
//
// ArtworkImageCache used to have observed storage, so a body that read it depended on
// the WHOLE cache dictionary: every cover that arrived re-evaluated every view that had
// read it (13 search-history rows × 13 covers = 169 body calls, ~20 parent re-renders).
//
// Its storage is now @ObservationIgnored, so CoverArtViewContent can look up a cover
// already in RAM during body and draw it in the first frame. It still never relies on
// the cache to re-render it: it owns @State cachedImage and a .task that loads exactly
// one id, and only that view re-renders when its own state changes. Keep cache storage
// unobserved — making it observable again brings the cascade back.

/// Async cover art loader. Resolves via ArtworkImageCache (RAM → disk → network).
/// Falls back to the URL/AsyncImage path only if ArtworkImageCache fails entirely.
/// Use `CoverArtCard` in views — it wraps this with clip, shadow, and border handling.
///
/// - Parameters:
///   - size: Requested pixel size, used for the AsyncImage fallback URL only.
///           Tier is auto-detected by `tier(forSize:)`: rows decode small,
///           grid cells at 600 px, anything larger at 1200 px.
///   - tier: Optional explicit tier override. Pass `.hero` for detail-view hero images
///           whose pixel size is below 480 (e.g. macOS DetailHeroView at 280 px).
struct CoverArtView: View {
    let id: String
    let size: Int?
    var tier: ArtworkTier? = nil
    var cornerRadius: CGFloat = 0
    var placeholderSystemImage: String = "music.note"
    var initialImage: PlatformImage? = nil
    /// When false, the artwork load is deferred (placeholder/initial image only) until it flips true —
    /// used to avoid firing artwork tasks for rows mounted but not yet visible (e.g. the inline queue at
    /// opacity 0). Defaults to true so every other call site is unchanged.
    var loadingEnabled: Bool = true

    var body: some View {
        // No artworkCache read here — see guard comment above.
        // CoverArtViewContent's .task handles the initial RAM check without creating
        // an @Observable observation dependency.
        CoverArtViewContent(
            id: id,
            size: size,
            tier: tier,
            cornerRadius: cornerRadius,
            placeholderSystemImage: placeholderSystemImage,
            initialImage: initialImage,
            loadingEnabled: loadingEnabled
        )
    }
}

extension CoverArtView {
    /// Callers pass `size` as roughly twice the point size they display at — a convention from
    /// when screens were @2x. It is left alone deliberately: raising it to the real @3x scale
    /// would push every grid cell past the hero threshold and decode 1200 px for a 180pt tile.
    /// The tiers absorb the difference instead.
    ///
    /// Each tier decodes no more than the view shows: every decoded pixel is held twice (bitmap
    /// and Core Animation copy). `row` and `card` are smaller decodes of the `thumb` and `grid`
    /// files. `card` is macOS-only: on a @3x screen a 160pt circle needs the full grid image.
    static func tier(forSize size: Int) -> ArtworkTier {
        switch size {
        case ..<100: return .row     // rows and the player bar: up to 50pt
        case ..<160: return .thumb   // larger rows and avatars: up to 80pt
        #if os(macOS)
        case ...320: return .card    // artist circles and cards: up to 160pt at @2x
        #endif
        case ..<480: return .grid    // grid cells: 90–180pt, up to 540 px at @3x
        default: return .hero
        }
    }
}

// MARK: - Content

private struct CoverArtViewContent: View {
    let id: String
    let size: Int?
    let tier: ArtworkTier?
    let cornerRadius: CGFloat
    let placeholderSystemImage: String
    let loadingEnabled: Bool

    @Environment(\.appContainer) private var container
    @Environment(ArtworkImageCache.self) private var artworkCache
    /// Global cover-refresh counter (UserDefaults-backed → reliably observed, no @Observable-in-body / optional-
    /// @Environment pitfalls). Bumped by PlaylistCoverManager on any cover change; folded into the load-task key
    /// so a cover change re-resolves the freshly-cached cover on EVERY surface (incl. Home Pinned).
    @AppStorage("coverArtUploadVersion") private var coverArtUploadVersion = 0
    @State private var cachedImage: PlatformImage?
    @State private var url: URL?
    /// The id whose image `cachedImage` currently represents. Lets a track change resolve the
    /// NEW id instead of short-circuiting on a stale image: we only keep the current image when
    /// `displayedId == id`. A failed hero load can therefore never leave the previous track's
    /// artwork on screen — the resolution below clears it and falls back against the current id.
    @State private var displayedId: String?

    init(id: String, size: Int?, tier: ArtworkTier?, cornerRadius: CGFloat, placeholderSystemImage: String, initialImage: PlatformImage?, loadingEnabled: Bool = true) {
        self.id = id
        self.size = size
        self.tier = tier
        self.cornerRadius = cornerRadius
        self.placeholderSystemImage = placeholderSystemImage
        self.loadingEnabled = loadingEnabled
        _cachedImage = State(initialValue: initialImage)
        // A caller-provided image is its best guess for THIS id, so mark it displayed for `id`:
        // it is upgraded by the load step online, but kept (not cleared) when offline.
        _displayedId = State(initialValue: initialImage == nil ? nil : id)
    }

    private var resolvedTier: ArtworkTier {
        tier ?? CoverArtView.tier(forSize: size ?? 0)
    }

    /// What to draw now. A cover already in RAM is drawn in the view's very first frame, rather
    /// than after the `.task` below has run: in a scrolled grid or list that is the difference
    /// between cells arriving drawn and cells flashing empty for a frame each. Reading the cache
    /// here is safe — its storage is not observed (see `ArtworkImageCache`) — and it is a
    /// dictionary lookup, no decode and no fetch.
    private var imageToDraw: PlatformImage? {
        if displayedId == id, let cachedImage { return cachedImage }
        return artworkCache.cachedImage(for: id, tier: resolvedTier) ?? cachedImage
    }

    var body: some View {
        ZStack {
            if let image = imageToDraw {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let url {
                // AsyncImage safety fallback — reached only when artworkCache.load() fails.
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure:
                        placeholder
                    case .empty:
                        loadingFill
                    @unknown default:
                        EmptyView()
                    }
                }
            } else {
                loadingFill
            }
        }
        // Keyed on (loadingEnabled, id) so deferring/undeferring re-runs the load: a deferred row shows its
        // placeholder/initial image and fires NO artwork task until it becomes visible (loadingEnabled flips).
        .task(id: "\(loadingEnabled):\(id):\(coverArtUploadVersion)") {
            guard loadingEnabled else { return }
            url = nil
            let t = resolvedTier
            let online = container?.serverState.isOnline ?? true

            // Resolution runs against the CURRENT id only; each successful step sets both
            // `cachedImage` and `displayedId = id`, so an image whose id != current id is never
            // shown. The previous image stays visible while we resolve (no flash) — it is only
            // swapped atomically on success, or cleared at the end if nothing resolves.

            // 1. RAM hit for the requested tier. `cached` (not `cachedImage`) so the hit counts as
            //    a use and the cover on screen is the last one evicted.
            if let ram = artworkCache.cached(for: id, tier: t) {
                apply(ram, for: id)
                return
            }

            // Reuse another cached size immediately while the requested tier loads. This writes
            // `displayedId = id`, so the "already correct for this id" guard below would otherwise
            // read it as a finished resolution and skip the disk fallbacks — leaving a thumb on
            // screen while a hero sits on disk. The flag keeps the two states apart.
            var showingOtherTier = false
            if displayedId != id, let ram = artworkCache.cachedImage(for: id) {
                apply(ram, for: id)
                showingOtherTier = true
            }

            // 2. Tiered load (RAM → disk `{id}@{tier}` → network). Network is online-only — offline
            //    we skip straight to the local fallbacks rather than wait on a doomed fetch.
            if online, let image = await artworkCache.load(coverArtId: id, tier: t) {
                guard !Task.isCancelled else { return }
                apply(image, for: id)
                return
            }

            // The image already on screen is correct for this id (a caller-provided initialImage,
            // or an unchanged id) — keep it rather than fall back to a lower tier or clear it.
            // A stand-in from another tier does not count: a better one may still be on disk.
            if displayedId == id, !showingOtherTier { return }

            // 3. Decode a local file off-main, including the grid tier if no hero or download exists.
            if let image = await artworkCache.localImage(for: id, tier: t) {
                guard !Task.isCancelled else { return }
                apply(image, for: id)
                return
            }
            guard !Task.isCancelled else { return }

            // 4. Nothing local resolved. Clear the image only when it belongs to a PREVIOUS id —
            //    a stand-in from another tier is this track's own cover, just not at the requested
            //    size, and wiping it would trade a slightly soft cover for an empty square.
            if !showingOtherTier {
                cachedImage = nil
                displayedId = nil
            }
            let fallbackURL = await container?.libraryService.coverArtURL(id: id, size: size)
            guard !Task.isCancelled else { return }
            url = fallbackURL
        }
    }

    /// Atomically swaps in a resolved image and records the id it belongs to.
    private func apply(_ image: PlatformImage, for resolvedId: String) {
        cachedImage = image
        displayedId = resolvedId
        url = nil
    }

    /// Shown while a cover loads. Deliberately still: this used to be a pulsing skeleton inside a
    /// GeometryReader inside an AsyncImage, and every cell waiting on the network kept its own
    /// `repeatForever` animation running — a screen of loading covers redrew on every frame,
    /// which is exactly when the user is scrolling. Same fill as the skeleton's resting state.
    private var loadingFill: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.05))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [CassetteColors.accent.opacity(0.25), CassetteColors.accent.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: placeholderSystemImage)
                .font(.title2)
                .foregroundStyle(.secondary)
        }
    }
}
