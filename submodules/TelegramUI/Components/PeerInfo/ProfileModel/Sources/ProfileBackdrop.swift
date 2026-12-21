import CoreGraphics

/// An sRGB colour, components 0…1. The model's colour currency: plain values, so the model needs no UIKit.
public struct ProfileRGB: Equatable {
    public var r: CGFloat
    public var g: CGFloat
    public var b: CGFloat

    public init(r: CGFloat, g: CGFloat, b: CGFloat) {
        self.r = r
        self.g = g
        self.b = b
    }

    public static let white = ProfileRGB(r: 1.0, g: 1.0, b: 1.0)

    /// A 0xRRGGBB colour as the server sends it (a gift's backdrop colours are `Int32`): the top byte is ignored, so a
    /// negative value is read by its bit pattern instead of trapping.
    public init(rgb24 value: Int32) {
        let bits = UInt32(bitPattern: value) & 0xFFFFFF
        self.init(r: CGFloat((bits >> 16) & 0xFF) / 255.0, g: CGFloat((bits >> 8) & 0xFF) / 255.0, b: CGFloat(bits & 0xFF) / 255.0)
    }

    /// Linear in sRGB components, as the prototype mixes (Backdrop.swift:32-37).
    public static func mix(_ a: ProfileRGB, _ b: ProfileRGB, _ t: CGFloat) -> ProfileRGB {
        return ProfileRGB(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t)
    }
}

/// The colours a coloured profile is painted from: a collectible gift's backdrop (centre, edge, text) or a profile
/// colour (centre and edge, no text colour).
public struct ProfileBackdropColors: Equatable {
    public var center: ProfileRGB
    public var edge: ProfileRGB
    /// A collectible's text colour; nil for a profile colour.
    public var text: ProfileRGB?

    public init(center: ProfileRGB, edge: ProfileRGB, text: ProfileRGB?) {
        self.center = center
        self.edge = edge
        self.text = text
    }
}

/// How the profile is painted: over a gradient from backdrop colours, or in the theme's standard look.
public enum ProfileLook: Equatable {
    case colorful(ProfileBackdropColors)
    case standard
}

/// Whether the page turns plain: a standard profile's page does while its tabs are pinned under the bar, so the bar over
/// them is white as today's pinned header (2026-11-12); a coloured profile keeps its look at all times, the tabs pinned
/// too (the user, 2026-11-16).
public func profilePageIsPlain(look: ProfileLook, tabsPinned: Bool) -> Bool {
    if case .colorful = look {
        return false
    }
    return tabsPinned
}

/// The look the page shows: the standard look on a pinned chat tab (Saved, Polls), whose chat's wallpaper the page
/// reveals, a coloured profile's too (the user, 2026-11-17); otherwise the profile's own.
public func profileShownLook(_ look: ProfileLook, tabsPinned: Bool, onChatTab: Bool) -> ProfileLook {
    if tabsPinned && onChatTab {
        return .standard
    }
    return look
}

/// Whether the name over the open photo is white: in the dark theme always (the user, 2026-12-01); in the light theme by
/// the photo under it (`nameOnDark`), a coloured profile's too, whose look turns standard as the photo opens: white was
/// unreadable over a light photo's bottom (@durov, the user, 2026-12-01: "in this case the name should be black"). The
/// status line under the name reads the same decision (the user, 2026-12-08: white like the name in the dark theme, where
/// it had followed the photo), keeping its own alpha.
public func profileNameIsWhiteOverPhoto(nameOnDark: Bool, isDarkTheme: Bool, look: ProfileLook) -> Bool {
    if isDarkTheme {
        return true
    }
    return nameOnDark
}

/// Whether pinning or unpinning the tabs on the open tab switches the page's look (`profileShownLook`,
/// `profilePageIsPlain`): only then does the page's layout take the switch's colour animation. A coloured profile keeps
/// its look off the chat tabs, and an animated layout would only ease its cards' fills from the colours they had while
/// pinned, sampled off the screen above it.
public func profilePinSwitchesLook(look: ProfileLook, onChatTab: Bool) -> Bool {
    let pinned = profileShownLook(look, tabsPinned: true, onChatTab: onChatTab)
    let unpinned = profileShownLook(look, tabsPinned: false, onChatTab: onChatTab)
    return pinned != unpinned || profilePageIsPlain(look: pinned, tabsPinned: true) != profilePageIsPlain(look: unpinned, tabsPinned: false)
}

/// Whether a change of the open tab switches the page's look: with the tabs pinned, crossing between a chat tab and
/// another on a coloured profile (the colours switch as the tab changes; only the backdrop follows a swipe).
public func profileTabChangeSwitchesLook(look: ProfileLook, tabsPinned: Bool, fromChatTab: Bool, toChatTab: Bool) -> Bool {
    return profileShownLook(look, tabsPinned: tabsPinned, onChatTab: fromChatTab) != profileShownLook(look, tabsPinned: tabsPinned, onChatTab: toChatTab)
}

/// Whether the bar's glass adapts again to the page at every step of a look switch (`ProfileScreen.fadeAppearance`). UIKit's
/// glass keeps how it adapted to the backdrop when it appeared, and the bar adapts it again only once a capsule that
/// appears settles (0.6 s): a capsule appearing with the switch showed the old backdrop's glass until then and snapped.
/// - On the way to the colour (`pageIsPlain` false): Edit appears over the cover as the tabs unpin.
/// - Where the switch reveals or hides the chat tabs' wallpaper behind the bar (`revealFrom` to `revealTo`): Search,
///   appearing as the tabs pin on a chat tab, came in tinted over the cover and snapped to the light glass over the
///   wallpaper (the user, 2026-11-18).
/// - Not on the way to the plain page otherwise: re-adapting there as Edit leaves flashed the back button light for two
///   frames (measured on Simulator B).
public func profileLookSwitchReadaptsGlass(pageIsPlain: Bool, revealFrom: CGFloat, revealTo: CGFloat) -> Bool {
    return !pageIsPlain || abs(revealTo - revealFrom) > 0.001
}

/// How much of a coloured profile its colours paint.
public enum ProfileColorExtent: Equatable {
    /// The whole page: the header, the cards and the tabs on the gradient.
    case page
    /// The header alone: its gradient fades into the standard page behind the first card, as the expanded photo fades
    /// under the titles; the cards, the tabs and the page under them keep the standard look.
    case header
}

/// The look of the page under the header (its backdrop, the cards, the tabs): the standard look when only the header is
/// coloured, so it turns plain while pinned as a standard profile's (`profilePageIsPlain`, `profilePinSwitchesLook`).
public func profilePageLook(_ look: ProfileLook, extent: ProfileColorExtent) -> ProfileLook {
    switch extent {
    case .page:
        return look
    case .header:
        return .standard
    }
}

/// The edge of the header's colours over the standard page (`ProfileColorExtent.header`): a blurred edge, the erfc of a
/// Gaussian blur (σ 24 pt), its middle 24 pt below the first card's top. The colour holds behind the buttons' labels
/// (17 pt above the card: 0.96) and is gone 72 pt below its middle, behind the card.
public struct ProfileHeaderColorFade: Equatable {
    public static let sigma: CGFloat = 24.0
    public static let middleBelowFirstCard: CGFloat = 24.0

    /// The edge's middle (alpha 0.5), in the page's points.
    public let middleY: CGFloat

    public init(firstCardMinY: CGFloat) {
        self.middleY = firstCardMinY + ProfileHeaderColorFade.middleBelowFirstCard
    }

    /// Where the edge starts (alpha 0.9987) and ends (0.0013): 3σ around its middle.
    public var startY: CGFloat {
        return self.middleY - 3.0 * ProfileHeaderColorFade.sigma
    }

    public var endY: CGFloat {
        return self.middleY + 3.0 * ProfileHeaderColorFade.sigma
    }

    public func alpha(atY y: CGFloat) -> CGFloat {
        let x = Double((y - self.middleY) / (ProfileHeaderColorFade.sigma * CGFloat(2.0).squareRoot()))
        return CGFloat(0.5 * erfc(x))
    }

    /// `count` (at least 2) stops from `startY` to `endY`, evenly spaced, for a gradient mask; 1 above, 0 below.
    public func stops(count: Int) -> [(y: CGFloat, alpha: CGFloat)] {
        let count = max(2, count)
        return (0 ..< count).map { index in
            let y = self.startY + (self.endY - self.startY) * CGFloat(index) / CGFloat(count - 1)
            let alpha: CGFloat
            if index == 0 {
                alpha = 1.0
            } else if index == count - 1 {
                alpha = 0.0
            } else {
                alpha = self.alpha(atY: y)
            }
            return (y, alpha)
        }
    }
}

/// How much of a header-only coloured profile's colours is left as its header collapses: all of them to 40 % of the
/// collapse, none from 90 %, so they are gone by the time the name has become the bar's title (a collapsed header
/// never keeps its colour). The header's look switches by it (`ProfileHeaderColorLatch`), and the colours under the bar
/// and on the page leave with that switch, not with the scroll (the user, 2026-12-01). `collapseProgress`: the page's
/// offset over the collapsed header's, 0 at rest.
public func profileHeaderColorPresence(collapseProgress: CGFloat) -> CGFloat {
    let t = max(0.0, min(1.0, (collapseProgress - 0.4) / 0.5))
    return 1.0 - t * t * (3.0 - 2.0 * t)
}

/// Whether a header-only coloured profile's header shows the standard look as it collapses (the title, the status bar,
/// the bar's glass): once less than half of its colours is left (`profileHeaderColorPresence`), back once more than
/// `returnPresence` is, so a page resting at the line does not flicker.
public struct ProfileHeaderColorLatch: Equatable {
    public static let leavePresence: CGFloat = 0.5
    public static let returnPresence: CGFloat = 0.62

    public private(set) var hasLeft = false

    public init() {
    }

    public mutating func update(presence: CGFloat) -> Bool {
        if self.hasLeft {
            if presence > ProfileHeaderColorLatch.returnPresence {
                self.hasLeft = false
            }
        } else if presence <= ProfileHeaderColorLatch.leavePresence {
            self.hasLeft = true
        }
        return self.hasLeft
    }

    public mutating func reset() {
        self.hasLeft = false
    }
}

/// How far the page's backdrop has faded to reveal the chat tabs' wallpaper: 0 opaque, 1 transparent. Only with the tabs
/// pinned; during a swipe it moves from the open tab's value toward the neighbour's by the swipe's fraction.
public func profileChatWallpaperReveal(tabsPinned: Bool, onChatTab: Bool, swipeFraction: CGFloat, swipeNeighbourIsChat: Bool) -> CGFloat {
    guard tabsPinned else {
        return 0.0
    }
    let current: CGFloat = onChatTab ? 1.0 : 0.0
    let neighbour: CGFloat = swipeNeighbourIsChat ? 1.0 : 0.0
    let fraction = max(0.0, min(1.0, swipeFraction))
    return current + (neighbour - current) * fraction
}

/// The look of a profile colour without a collectible, in today's direction (`PeerInfoCoverComponent`): its `secondary`
/// on top, fading to `main` at the bottom (`main` alone when it has one colour). Spec §6.4 leaves the mapping to today's.
public func profileColorLook(main: ProfileRGB, secondary: ProfileRGB?) -> ProfileLook {
    return .colorful(ProfileBackdropColors(center: secondary ?? main, edge: main, text: nil))
}

/// The header's vertical gradient (F §2.0, 2.1; prototype ProfileMorph.swift:73, Backdrop.swift:32-37).
public struct ProfileGradient: Equatable {
    /// The middle stop, in points from the screen's top (35.016 % of 874).
    public static let midY: CGFloat = 306.0
    /// The edge stop, in points from the screen's top (50 % of 874); the edge colour continues below it.
    public static let edgeY: CGFloat = 437.0
    /// The top stop is the centre colour darkened by 8.5 % (Figma #CA70C6 → #B966B6).
    public static let topDarkening: CGFloat = 0.915
    /// The middle stop is three quarters of the way from the top to the edge (Figma #9F63CD).
    public static let midFraction: CGFloat = 0.75

    public let top: ProfileRGB
    public let mid: ProfileRGB
    public let bottom: ProfileRGB

    public init(_ backdrop: ProfileBackdropColors) {
        let k = ProfileGradient.topDarkening
        let top = ProfileRGB(r: backdrop.center.r * k, g: backdrop.center.g * k, b: backdrop.center.b * k)
        self.top = top
        self.mid = ProfileRGB.mix(top, backdrop.edge, ProfileGradient.midFraction)
        self.bottom = backdrop.edge
    }

    /// The colour at `y` points from the screen's top: the top colour above 0, linear between the stops, the edge
    /// colour below `edgeY`.
    public func color(atY y: CGFloat) -> ProfileRGB {
        if y <= 0.0 {
            return self.top
        } else if y <= ProfileGradient.midY {
            return ProfileRGB.mix(self.top, self.mid, y / ProfileGradient.midY)
        } else if y <= ProfileGradient.edgeY {
            return ProfileRGB.mix(self.mid, self.bottom, (y - ProfileGradient.midY) / (ProfileGradient.edgeY - ProfileGradient.midY))
        } else {
            return self.bottom
        }
    }
}

/// The status line's colour over a coloured header: a collectible's text colour at 0.75 (F §2.5,
/// Backdrop.swift:39-41), or white at 0.6 over a profile colour (spec §6.4).
public func profileStatusColor(_ backdrop: ProfileBackdropColors) -> (color: ProfileRGB, alpha: CGFloat) {
    if let text = backdrop.text {
        return (text, 0.75)
    } else {
        return (ProfileRGB.white, 0.6)
    }
}
