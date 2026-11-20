import CoreGraphics

/// The pull's resistance (F §3.6, `ProfileApp.swift:1157-1182`): `d` points of finger travel past the top stretch the
/// page by `0.55·d / (1 + d/600)`.
public func profilePullResistance(_ distance: CGFloat) -> CGFloat {
    let distance = max(0.0, distance)
    return 0.55 * distance / (1.0 + distance / 600.0)
}

/// The finger travel that stretches the page by `stretch`: the inverse of `profilePullResistance`, so a touch that lands
/// on a stretch still returning carries on from it.
public func profilePullDistance(forStretch stretch: CGFloat) -> CGFloat {
    let stretch = max(0.0, stretch)
    return stretch / max(0.55 - stretch / 600.0, 0.000001)
}

/// The page's drag where the pull is off (edit mode, a search, the expansion's loan), each end as a `UIScrollView`'s
/// with the pull's resistance (`profilePullResistance`) where it overscrolls, else held there. The end overscrolls where
/// the page has no pin (today's turns its bounce off with tabs pinned at the end); the top where no pull owns it (the
/// edit page; a search and the loan hold it).
public func profileClampedDragOffset(raw: CGFloat, maxOffset: CGFloat, rubberBandsAtEnd: Bool, rubberBandsAtTop: Bool = false) -> CGFloat {
    let maxOffset = max(0.0, maxOffset)
    if raw < 0.0 {
        return rubberBandsAtTop ? -profilePullResistance(-raw) : 0.0
    }
    if raw > maxOffset {
        return rubberBandsAtEnd ? maxOffset + profilePullResistance(raw - maxOffset) : maxOffset
    }
    return raw
}

/// The proposed offset that shows `offset` in that drag: a drag that begins on an overscroll still returning starts
/// from the travel that made it, as the pull's start does.
public func profileClampedDragRaw(offset: CGFloat, maxOffset: CGFloat, rubberBandsAtTop: Bool = false) -> CGFloat {
    let maxOffset = max(0.0, maxOffset)
    if offset > maxOffset {
        return maxOffset + profilePullDistance(forStretch: min(offset - maxOffset, ProfilePull.maximumStartOverscroll))
    }
    if offset < 0.0 && rubberBandsAtTop {
        return -profilePullDistance(forStretch: min(-offset, ProfilePull.maximumStartOverscroll))
    }
    return offset
}

/// What a pull does to the photo: on every move past its threshold in the photo's other state (a declined expand, no
/// photo or no room, is asked for again and declined again by the screen's guard).
public enum ProfilePhotoToggle: Equatable {
    case expand
    case collapse
}

/// One finger move: the page offset the pull holds and the photo's toggle, if this move made one.
public struct ProfilePullStep: Equatable {
    /// The offset the page holds for the whole drag: a scroll (positive, up to the page's end, and past it rubber-banded
    /// where the page has no pin), a stretch (`−stretch`), or 0 where the page may not scroll.
    public var offset: CGFloat
    public var toggle: ProfilePhotoToggle?
    /// A drag that began on the expanded photo stretched it `ProfilePull.galleryStretch`: the gallery opens (once).
    public var opensGallery: Bool

    public init(offset: CGFloat, toggle: ProfilePhotoToggle?, opensGallery: Bool = false) {
        self.offset = offset
        self.toggle = toggle
        self.opensGallery = opensGallery
    }
}

/// The finger lifts: the photo's toggle from the fling, if any, and whether a stretch returns to rest.
public struct ProfilePullEnd: Equatable {
    public var toggle: ProfilePhotoToggle?
    public var releasesStretch: Bool

    public init(toggle: ProfilePhotoToggle?, releasesStretch: Bool) {
        self.toggle = toggle
        self.releasesStretch = releasesStretch
    }
}

/// One drag on the profile's page (F §4.2, `ProfileApp.swift:937-1018`). The finger's raw travel scrolls the page above
/// its top and stretches it below, and rubber-bands it past its end where the page has no pin; past 120 pt of pull the
/// photo expands, and 50 pt up from the top it collapses. The expanded photo holds the page at its top; once it
/// collapses, the page scrolls on from its top in the same drag, so one pan opens the photo, closes it and scrolls to
/// the tabs (the user's request, 2026-11-11, over the prototype's once per gesture and "a drag begun on the photo never
/// scrolls"). The pull replaces UIKit's own tracking 1:1, so the page passes between scrolling and stretching without a
/// jump.
public struct ProfilePull {
    /// The pull distance (finger space) past which the photo expands.
    public static let expandDistance: CGFloat = 120.0
    /// The pull distance above the top past which the expanded photo collapses.
    public static let collapseDistance: CGFloat = -50.0
    /// The fling's projection, as the scroll snap's: `pull + 0.2·velocity`.
    public static let flingProjection: CGFloat = 0.2
    /// The stretch (shown points) past which a drag that began on the expanded photo opens the gallery, counted from
    /// where the drag began (today's `offsetY <= -32.0` with `canOpenAvatarByDragging`, `PeerInfoScreen.swift`).
    public static let galleryStretch: CGFloat = 32.0

    /// The page offset at the start, in finger space: a stretch or an end overscroll still returning counts as the travel
    /// that made it.
    private let start: CGFloat
    private let maxOffset: CGFloat
    private let rubberBandsAtEnd: Bool
    /// Where the page's top is in finger space: 0, until the photo collapses, when it moves to the finger's place, so the
    /// page scrolls on from its top without a jump.
    private var top: CGFloat = 0.0
    private var didToggle = false
    /// The offset at or below which this drag opens the gallery: set for a drag that began on the expanded photo, cleared
    /// by a toggle and by the gallery opening.
    private var galleryOffset: CGFloat?

    /// The overscroll a start past the end counts as at most, below the resistance's asymptote (330 pt): a page left far
    /// past its end (content that shrank) starts from it and can be brought back.
    public static let maximumStartOverscroll: CGFloat = 300.0

    /// `rubberBandsAtEnd`: false where the page ends at the tabs' pin, where today's profile stops dead (its bounce is off
    /// with tabs). `startsExpanded`: the drag began on the expanded photo, with a gallery to open; `galleryStretch` further
    /// down than where it began (a drag that catches a stretch still returning included) opens it.
    public init(startOffset: CGFloat, maxOffset: CGFloat, rubberBandsAtEnd: Bool = true, startsExpanded: Bool = false) {
        let maxOffset = max(0.0, maxOffset)
        self.maxOffset = maxOffset
        self.rubberBandsAtEnd = rubberBandsAtEnd
        self.galleryOffset = startsExpanded ? min(startOffset, 0.0) - ProfilePull.galleryStretch : nil
        if startOffset < 0.0 {
            self.start = -profilePullDistance(forStretch: -startOffset)
        } else if startOffset > maxOffset {
            // An overscroll past the end still returning: the travel that made it.
            self.start = maxOffset + profilePullDistance(forStretch: min(startOffset - maxOffset, ProfilePull.maximumStartOverscroll))
        } else {
            self.start = startOffset
        }
    }

    /// `translation`: the finger's vertical travel since the gesture began, down positive. `isExpanded`: the photo's state
    /// before this move.
    /// The proposed (unbanded) offset that shows `offset` now: the inverse of `offset(forRaw:)`, as `init` maps its
    /// start (the page's engine places a drag that begins on a stretch or an end overscroll with it).
    public func raw(forOffset offset: CGFloat) -> CGFloat {
        let base: CGFloat
        if offset < 0.0 {
            base = -profilePullDistance(forStretch: -offset)
        } else if offset > self.maxOffset {
            base = self.maxOffset + profilePullDistance(forStretch: min(offset - self.maxOffset, ProfilePull.maximumStartOverscroll))
        } else {
            base = offset
        }
        return base + self.top
    }

    /// The offset a proposed (unbanded) offset shows, exactly as `move` computes it, with no toggle and no re-base: the
    /// page engine's drag mapping.
    public func offset(forRaw raw: CGFloat, isExpanded: Bool) -> CGFloat {
        let scroll = raw - self.top
        if scroll > 0.0 {
            if isExpanded {
                return 0.0
            } else if scroll > self.maxOffset {
                return self.rubberBandsAtEnd ? self.maxOffset + profilePullResistance(scroll - self.maxOffset) : self.maxOffset
            } else {
                return scroll
            }
        } else {
            return -profilePullResistance(-scroll)
        }
    }

    public mutating func move(translation: CGFloat, isExpanded: Bool) -> ProfilePullStep {
        return self.move(raw: self.start - translation, isExpanded: isExpanded)
    }

    /// One drag frame at the proposed offset `raw` (`start − translation`; the page engine's `proposedDragOffset`).
    public mutating func move(raw: CGFloat, isExpanded: Bool) -> ProfilePullStep {
        let offset = self.offset(forRaw: raw, isExpanded: isExpanded)
        let pull = -(raw - self.top)
        var toggle: ProfilePhotoToggle?
        if !isExpanded && pull > ProfilePull.expandDistance {
            toggle = .expand
        } else if isExpanded && pull < ProfilePull.collapseDistance {
            toggle = .collapse
            self.top = raw
        }
        var opensGallery = false
        if toggle != nil {
            self.didToggle = true
            self.galleryOffset = nil
        } else if isExpanded, let galleryOffset = self.galleryOffset, offset <= galleryOffset {
            // The drag's one action: the gallery opens once, and the release toggles nothing.
            opensGallery = true
            self.didToggle = true
            self.galleryOffset = nil
        }
        return ProfilePullStep(offset: offset, toggle: toggle, opensGallery: opensGallery)
    }

    /// `end(translation:velocity:…)` from the engine's release: the proposed offset and the recognizer's offset-signed
    /// velocity (the finger's velocity is its negation).
    public mutating func end(raw: CGFloat, dragVelocity: CGFloat, offset: CGFloat, isExpanded: Bool) -> ProfilePullEnd {
        return self.end(translation: self.start - raw, velocity: -dragVelocity, offset: offset, isExpanded: isExpanded)
    }

    public mutating func end(translation: CGFloat, velocity: CGFloat, offset: CGFloat, isExpanded: Bool) -> ProfilePullEnd {
        if self.didToggle {
            return ProfilePullEnd(toggle: nil, releasesStretch: true)
        }
        if offset > 0.5 && !isExpanded {
            // A scrolled page: the scroll's snap governs.
            return ProfilePullEnd(toggle: nil, releasesStretch: true)
        }
        // No toggle yet, so the page's top is still the start's.
        let pull = translation - self.start
        let predicted = pull + ProfilePull.flingProjection * velocity
        var toggle: ProfilePhotoToggle?
        if !isExpanded && predicted > 320.0 {
            toggle = .expand
        } else if isExpanded && predicted < -160.0 {
            toggle = .collapse
        }
        if toggle != nil {
            self.didToggle = true
        }
        return ProfilePullEnd(toggle: toggle, releasesStretch: true)
    }
}
