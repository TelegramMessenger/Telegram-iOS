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

/// Whether pinning or unpinning the tabs switches the page's look (`profilePageIsPlain`): only then does the page's layout
/// take the switch's colour animation. A coloured profile keeps its look, and an animated layout would only ease its
/// cards' fills from the colours they had while pinned, sampled off the screen above it.
public func profilePinSwitchesLook(look: ProfileLook) -> Bool {
    return profilePageIsPlain(look: look, tabsPinned: true) != profilePageIsPlain(look: look, tabsPinned: false)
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
