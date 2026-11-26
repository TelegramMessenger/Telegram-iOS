import CoreGraphics

/// The expanded photo's numbers (F §2.3, §3.5; `ProfileMorph.swift:40-66`, `:108-240`, `:742-855`). Positions on the
/// photo are taken from its bottom, so they hold for any band width: at 402 the name sits at 391, the status at 421 and
/// the buttons' top at 448.
public enum ProfilePhotoMetrics {
    public static let nameAbovePhotoBottom: CGFloat = 11.0
    public static let statusBelowPhotoBottom: CGFloat = 19.0
    public static let buttonsBelowPhotoBottom: CGFloat = 46.0
    /// The buttons' labels' bottom.
    public static let labelsBelowPhotoBottom: CGFloat = 119.0
    /// The room the expanded photo needs below the buttons' labels (today's `peerInfoAvatarExpansionFits`).
    public static let minimumRoomBelow: CGFloat = 44.0

    /// How far the tail (the reflection under the photo and the blur behind the titles: today's, the photo list's own)
    /// reaches below the photo.
    public static let reflectionHeight: CGFloat = 120.0
    /// The fade's elliptical gradient (`HeaderFade`), at 402, in the photo's coordinates.
    public static let fadeRect = CGRect(x: -61.0, y: -193.0, width: 525.0, height: 662.0)
    public static let fadeHalfAxes = CGSize(width: 743.6, height: 331.0)
    public static let fadeBlurRadius: CGFloat = 10.0
    /// The prototype's screen width, which the tail's lengths scale from.
    public static let referenceWidth: CGFloat = 402.0

    /// The stretch: the avatar follows the pull at 0.6 and grows by a 300th of it.
    public static let stretchFollow: CGFloat = 0.6
    public static let stretchGrowth: CGFloat = 1.0 / 300.0
}

/// What the photo's pose depends on.
public struct ProfilePhotoInput: Equatable {
    /// 0 (the avatar) … 1 (the full-width photo); a spring carries it a little past both.
    public var expand: CGFloat
    /// The page's offset; negative is the pull's stretch.
    public var scroll: CGFloat
    /// The avatar at rest, on screen.
    public var restAvatarFrame: CGRect
    /// The round avatar where a scrolled page draws it, on screen (`ProfileCollapse.avatarFrame`): where the photo lands
    /// when it closes while the page scrolls on (one pan). Unused at rest and in a stretch.
    public var scrolledAvatarFrame: CGRect?
    public var bandMinX: CGFloat
    public var bandWidth: CGFloat
    public var screenCornerRadius: CGFloat
    public var restStatusCenterY: CGFloat
    /// The avatar's corner radius over its side: 0.5 round, 0.25 a forum's rounded square (today's `cornerFraction`).
    public var cornerFraction: CGFloat

    public init(expand: CGFloat, scroll: CGFloat, restAvatarFrame: CGRect, scrolledAvatarFrame: CGRect?, bandMinX: CGFloat, bandWidth: CGFloat, screenCornerRadius: CGFloat, restStatusCenterY: CGFloat, cornerFraction: CGFloat = 0.5) {
        self.expand = expand
        self.scroll = scroll
        self.restAvatarFrame = restAvatarFrame
        self.scrolledAvatarFrame = scrolledAvatarFrame
        self.bandMinX = bandMinX
        self.bandWidth = bandWidth
        self.screenCornerRadius = screenCornerRadius
        self.restStatusCenterY = restStatusCenterY
        self.cornerFraction = cornerFraction
    }
}

/// The photo at one moment of its expansion.
public struct ProfilePhotoPose: Equatable {
    /// How far the shape has grown from the circle to the square: it leads the expansion and undershoots on collapse.
    public let photoGrowth: CGFloat
    /// The photo's square, on screen.
    public let photoRect: CGRect
    public let topRadius: CGFloat
    public let bottomRadius: CGFloat
    /// 0…1: the reflection, the blur band and the fade.
    public let tail: CGFloat
    /// 0…1: the header's look over the photo (white glyphs, clear glass, the top dimming).
    public let overPhoto: CGFloat
    /// What everything below the name moves by.
    public let contentShift: CGFloat
    /// The photo is drawn instead of the round avatar.
    public let isShown: Bool
}

/// How far the photo's shape has grown from the circle to the square at `expand`: it leads the expansion
/// (`x + 0.8x(1 − x)`) and undershoots on a collapse's overshoot below 0.
public func profilePhotoGrowth(expand: CGFloat) -> CGFloat {
    let x = max(expand, 0.0)
    return x + 0.8 * x * (1.0 - x) + min(expand, 0.0) * 0.8
}

public func profilePhoto(_ input: ProfilePhotoInput) -> ProfilePhotoPose {
    typealias C = ProfileCurve
    typealias M = ProfilePhotoMetrics

    let expand = input.expand
    let clamped = min(max(expand, 0.0), 1.0)
    let stretch = max(0.0, -input.scroll)
    // On a page scrolling on, the close's undershoot is not drawn: below the round avatar's circle the photo would shrink
    // inside the suction's.
    let isScrolledOn = input.scroll > 0.0 && input.scrolledAvatarFrame != nil
    let growth = isScrolledOn ? max(0.0, profilePhotoGrowth(expand: expand)) : profilePhotoGrowth(expand: expand)

    let rest = input.restAvatarFrame
    let diameter = rest.width * (1.0 + stretch * M.stretchGrowth)
    let circleCenter = CGPoint(x: rest.midX, y: rest.midY + M.stretchFollow * stretch)
    var circle = CGRect(x: circleCenter.x - diameter / 2.0, y: circleCenter.y - diameter / 2.0, width: diameter, height: diameter)
    // Closing while the page scrolls on: the circle is the round avatar where the page draws it, and the square rides the
    // page up.
    let scrolled = max(0.0, input.scroll)
    if scrolled > 0.0, let scrolledAvatarFrame = input.scrolledAvatarFrame {
        circle = scrolledAvatarFrame
    }
    let side = input.bandWidth + stretch
    let square = CGRect(x: input.bandMinX - stretch / 2.0, y: -scrolled, width: side, height: side)
    let width = C.mix(circle.width, square.width, growth)
    let photoRect = CGRect(x: C.mix(circle.minX, square.minX, growth), y: C.mix(circle.minY, square.minY, growth), width: width, height: width)

    // The avatar's corners (a circle's, or a forum's rounded square's), to the screen's at the top and square at the bottom.
    let radius = width * min(max(input.cornerFraction, 0.0), 0.5)
    let bottomRadius = radius * (1.0 - clamped)
    let topRadius = C.mix(radius, min(radius, input.screenCornerRadius), clamped)
    let tail = C.smooth(C.ramp(clamped, 0.05, 0.55))
    let overPhoto = C.smooth(C.ramp(growth, 0.72, 0.98))
    let contentShift = ((input.bandWidth + M.statusBelowPhotoBottom) - input.restStatusCenterY) * expand

    return ProfilePhotoPose(
        photoGrowth: growth,
        photoRect: photoRect,
        topRadius: topRadius,
        bottomRadius: bottomRadius,
        tail: tail,
        overPhoto: overPhoto,
        contentShift: contentShift,
        isShown: abs(expand) > 0.0005
    )
}

/// How much of the island's suction shows while the photo closes on a scrolled page: none while the photo is large, all
/// of it once the photo has become the round avatar, fading in over the last quarter of its growth, where the photo's
/// circle (which the suction then draws around) is close to the avatar's; so the bridge does not pop in at the hand-over.
public func profileSuctionVisibility(photoGrowth: CGFloat, isPhotoShown: Bool) -> CGFloat {
    guard isPhotoShown else {
        return 1.0
    }
    return 1.0 - ProfileCurve.smooth(ProfileCurve.ramp(photoGrowth, 0.0, 0.25))
}

/// Whether the expanded photo fits (today's `peerInfoAvatarExpansionFits` in v2's numbers): portrait, with at least
/// 44 pt below the buttons' labels.
public func profilePhotoExpansionFits(containerSize: CGSize, bandWidth: CGFloat) -> Bool {
    if containerSize.width > containerSize.height {
        return false
    }
    return containerSize.height - (bandWidth + ProfilePhotoMetrics.labelsBelowPhotoBottom) >= ProfilePhotoMetrics.minimumRoomBelow
}

/// The look over the photo is on (`overPhoto` ≥ 0.5): a function of the expansion alone, so a layout knows it before it
/// builds its colours and the bar's glass.
public func profilePhotoIsOver(expand: CGFloat) -> Bool {
    return ProfileCurve.smooth(ProfileCurve.ramp(profilePhotoGrowth(expand: expand), 0.72, 0.98)) >= 0.5
}

/// Collapsing from a later page, the round avatar's photo fades in over it during the first third of the collapse
/// (expand 1 → 0.65), while the photo is still large: the circle lands on the avatar without a long double exposure.
public func profileCollapseOverlayAlpha(expand: CGFloat) -> CGFloat {
    return ProfileCurve.smooth(ProfileCurve.ramp(1.0 - expand, 0.0, 0.35))
}

/// Whether the stand-in under the photo list (the round avatar's small photo) shows: only until the list's first page
/// has drawn a picture of its own, which then upgrades itself (its thumbnail, then the full photo), so one picture shows
/// at a time and a page the gallery hides leaves a hole, not a lower-quality copy (the user, 2026-11-20). Before the list
/// has a page (its photos still loading; the chat's expansion lends the square at once) it is all there is; it is the
/// main photo, so never under another page. `currentPageIndex`: the list's shown page, nil while it has none;
/// `currentPageHasPicture`: that page has drawn a picture.
public func profilePhotoStandInShows(currentPageIndex: Int?, currentPageHasPicture: Bool) -> Bool {
    guard let currentPageIndex else {
        return true
    }
    return currentPageIndex == 0 && !currentPageHasPicture
}

/// The header stands at its rest pose: no scroll, no stretch, no photo shift (within half a point). Only then may a
/// layout animate the header's moved views to their rest places (final review C1).
public func profileHeaderIsAtRest(scroll: CGFloat, photoShift: CGFloat) -> Bool {
    return abs(scroll) <= 0.5 && abs(photoShift) <= 0.5
}

/// Who takes a drag that starts on the photo.
public enum ProfilePhotoGesture: Equatable {
    /// The photo list pages.
    case pager
    /// The page pulls, scrolls or collapses the photo.
    case page
}

/// Sideways drags on the shown photo page through the photos; every other drag is the page's. A tie goes to the page.
public func profilePhotoGesture(velocity: CGPoint, isPhotoShown: Bool) -> ProfilePhotoGesture {
    if isPhotoShown && abs(velocity.x) > abs(velocity.y) {
        return .pager
    }
    return .page
}

/// The expanded photo's page strip (the photos' position lines), its top in the photo's coordinates (the photo's top is
/// the screen's): under the status bar as today's header puts it, 2 pt below a short one and 3 pt into a tall one, and at
/// least 6 pt below a cutout's bottom. On a Dynamic Island the strip sat 1.5 pt under the island (the user, 2026-11-17);
/// a notch already clears it. `cutoutBottom`: nil without a cutout, or where the page does not reach the screen's top.
public func profilePhotoStripY(statusBarHeight: CGFloat, cutoutBottom: CGFloat?) -> CGFloat {
    let underStatusBar = statusBarHeight < 25.0 ? (statusBarHeight + 2.0) : (statusBarHeight - 3.0)
    guard let cutoutBottom else {
        return underStatusBar
    }
    return max(underStatusBar, cutoutBottom + 6.0)
}
