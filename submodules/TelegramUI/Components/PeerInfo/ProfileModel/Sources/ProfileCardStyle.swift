import Foundation
import CoreGraphics

extension ProfileRGB {
    /// An overlay blend of `blend` at `amount`, per sRGB channel, as Figma and SwiftUI draw it (Info.swift:231-238).
    public func overlay(_ blend: ProfileRGB, _ amount: CGFloat) -> ProfileRGB {
        func channel(_ base: CGFloat, _ source: CGFloat) -> CGFloat {
            let overlaid = base < 0.5 ? 2.0 * base * source : 1.0 - 2.0 * (1.0 - base) * (1.0 - source)
            return base + (overlaid - base) * amount
        }
        return ProfileRGB(r: channel(self.r, blend.r), g: channel(self.g, blend.g), b: channel(self.b, blend.b))
    }

    /// WCAG relative luminance.
    public var relativeLuminance: CGFloat {
        func linear(_ c: CGFloat) -> CGFloat {
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(self.r) + 0.7152 * linear(self.g) + 0.0722 * linear(self.b)
    }

    /// HSV saturation, 0…1.
    public var saturation: CGFloat {
        let high = max(self.r, self.g, self.b)
        let low = min(self.r, self.g, self.b)
        return high > 0.0 ? (high - low) / high : 0.0
    }

    /// CIELAB L*, 0…100.
    public var lightness: CGFloat {
        let y = self.relativeLuminance
        return y > 0.008856 ? 116.0 * pow(y, 1.0 / 3.0) - 16.0 : 903.3 * y
    }

    /// WCAG contrast ratio, 1…21.
    public func contrast(with other: ProfileRGB) -> CGFloat {
        let a = self.relativeLuminance
        let b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// The info card over a coloured backdrop (F §2.9, Info.swift:125-227): drawn as layers over the gradient (black in
/// overlay blend, black, white), with a soft label lifted toward white until it reads.
public struct ProfileCardStyle: Equatable {
    /// Black in overlay blend, at this alpha.
    public let darken: CGFloat
    /// Black, normal blend.
    public let shade: CGFloat
    /// White, normal blend: the darkest backdrops get a card lighter than the page.
    public let lift: CGFloat
    public let label: ProfileRGB
    public let value: ProfileRGB
    /// White at this alpha.
    public let separatorAlpha: CGFloat

    public init(darken: CGFloat, shade: CGFloat, lift: CGFloat, label: ProfileRGB, value: ProfileRGB, separatorAlpha: CGFloat) {
        self.darken = darken
        self.shade = shade
        self.lift = lift
        self.label = label
        self.value = value
        self.separatorAlpha = separatorAlpha
    }

    /// The card's colour where the page under it is `background`.
    public func cardColor(over background: ProfileRGB) -> ProfileRGB {
        let black = ProfileRGB(r: 0.0, g: 0.0, b: 0.0)
        return ProfileRGB.mix(ProfileRGB.mix(background.overlay(black, self.darken), black, self.shade), .white, self.lift)
    }

    /// An action row's text (Add to Contacts, Block User, …) on this card: the value colour, destructive rows
    /// included. The theme's red reads at 1.06–1.52:1 on most coloured cards; the row's title says what it does.
    public func actionColor(isDestructive: Bool) -> ProfileRGB {
        return self.value
    }

    /// The prototype darkens to this share of the Figma mock's depth (Info.swift:146).
    static let depth: CGFloat = 0.6
}

/// The card's style for a look; nil for the standard look, which uses the theme's list colours.
public func profileCardStyle(_ look: ProfileLook) -> ProfileCardStyle? {
    guard case let .colorful(backdrop) = look else {
        return nil
    }
    // The card lies below the middle of the screen: on the gradient's edge colour.
    let edge = backdrop.edge
    let lightness = edge.lightness
    let darken: CGFloat
    let shade: CGFloat
    let lift: CGFloat
    if lightness < 26.0 {
        darken = 0.0
        shade = 0.0
        lift = 0.06
    } else {
        let x = min(max((lightness - 52.0) / (66.0 - 52.0), 0.0), 1.0)
        let t = x * x * (3.0 - 2.0 * x)
        darken = 0.2 * ProfileCardStyle.depth
        shade = (0.1 + 0.08 * t) * ProfileCardStyle.depth
        lift = 0.0
    }
    let provisional = ProfileCardStyle(darken: darken, shade: shade, lift: lift, label: .white, value: .white, separatorAlpha: 0.15)
    let card = provisional.cardColor(over: edge)
    let soft = card.overlay(.white, 1.0).overlay(.white, 0.5)
    var label = soft
    var k: CGFloat = 0.0
    while (label.saturation > 0.3 || label.contrast(with: card) < 3.5) && k < 0.7 {
        k += 0.02
        label = ProfileRGB.mix(soft, .white, k)
    }
    return ProfileCardStyle(darken: darken, shade: shade, lift: lift, label: label, value: .white, separatorAlpha: 0.15)
}
