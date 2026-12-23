import Foundation
import UIKit
import Display

/// How a cached syntax highlight is coloured on the surface its code block is drawn on.
///
/// `CachedMessageSyntaxHighlight` stores colours, not token kinds, and they are always libprisma's LIGHT palette
/// (`asyncUpdateMessageSyntaxHighlight` runs the engine with `dark: false`): dark hues made for dark text on a light
/// page. Shown as stored under light text, on a dark or coloured bubble, they vanish into it (the Night theme's
/// purple-to-blue outgoing bubble put them at 1.0–2.3:1, issue #136). Each of the seven stored colours names one
/// token kind, so the kind is recovered from it and recoloured here, at display time: the cache, which is persisted
/// and shared by every theme, stays as it is.
///
/// Under light text each kind starts from libprisma's own DARK palette and is lightened, hue kept, brightness first and
/// then saturation, just far enough to reach `minimumContrast` against every background the block can be drawn on (the
/// bubble's gradient stops and the points between them, under the block's fill). Where libprisma's dark palette
/// already reads, on a near-black bubble, it is used as is. Where the text itself reads below that, the target is a
/// little under the text's own contrast. How far apart the kinds stay depends on the room the bubble leaves between
/// its own colour and white: on the Night theme's gradient that room is why a code block takes a 20% black fill.
///
/// Under dark text the bubble is light, which is what the stored palette was made for, and there is no palette: the
/// stored colours are shown unchanged. Nor is there one where the target would fall below `minimumTarget`, the light
/// text itself reading below 3.75:1, as white does on the Day theme's blue outgoing bubble (2.2:1): there is no room
/// between that bubble and white, and the tokens would only turn into pastels as faint as the text, so they keep the
/// stored colours.
public struct MessageSyntaxHighlightPalette {
    /// WCAG AA for body text.
    public static let minimumContrast: CGFloat = 4.5
    /// Where the text reads below `minimumContrast`, the share of the text's contrast the tokens are kept to.
    static let textContrastFraction: CGFloat = 0.8
    /// A target below this leaves no room for a palette: the stored colours are shown.
    static let minimumTarget: CGFloat = 3.0

    private let colors: [UInt32: UIColor]

    /// `bubbleFills` are the fills the bubble can take (with and without a wallpaper), each a gradient's stops in
    /// order; a translucent fill is taken over black, as light text implies a dark backdrop. `blockFillColor` is the
    /// code block's own fill drawn over it. Nil under dark text, and where the target is below `minimumTarget`.
    ///
    /// Hosts build one on every layout pass, so the result is memoized by its inputs.
    public init?(textColor: UIColor, bubbleFills: [[UIColor]], blockFillColor: UIColor?) {
        guard messageSyntaxHighlightLuminance(textColor) > 0.5 else {
            return nil
        }
        let key = MessageSyntaxHighlightPaletteKey(textColor: textColor.argb, bubbleFills: bubbleFills.map { $0.map(\.argb) }, blockFillColor: blockFillColor?.argb)
        messageSyntaxHighlightPaletteCacheLock.lock()
        let cached = messageSyntaxHighlightPaletteCache[key]
        messageSyntaxHighlightPaletteCacheLock.unlock()
        if let cached {
            guard let cached else {
                return nil
            }
            self = cached
            return
        }
        let palette = MessageSyntaxHighlightPalette(computingFor: textColor, bubbleFills: bubbleFills, blockFillColor: blockFillColor)
        messageSyntaxHighlightPaletteCacheLock.lock()
        if messageSyntaxHighlightPaletteCache.count >= 64 {
            messageSyntaxHighlightPaletteCache.removeAll()
        }
        messageSyntaxHighlightPaletteCache[key] = .some(palette)
        messageSyntaxHighlightPaletteCacheLock.unlock()
        guard let palette else {
            return nil
        }
        self = palette
    }

    private init?(computingFor textColor: UIColor, bubbleFills: [[UIColor]], blockFillColor: UIColor?) {
        let backgrounds = bubbleFills.flatMap { messageSyntaxHighlightBackgrounds(bubbleColors: $0, blockFillColor: blockFillColor) }
        guard !backgrounds.isEmpty else {
            return nil
        }
        let opaqueText = messageSyntaxHighlightComposite(textColor, over: .black)
        func minimumContrast(_ color: UIColor) -> CGFloat {
            return backgrounds.map { messageSyntaxHighlightContrast(color, $0) }.min() ?? 0.0
        }
        let target = min(MessageSyntaxHighlightPalette.minimumContrast, minimumContrast(opaqueText) * MessageSyntaxHighlightPalette.textContrastFraction)
        guard target >= MessageSyntaxHighlightPalette.minimumTarget else {
            return nil
        }

        var colors: [UInt32: UIColor] = [:]
        for (stored, dark) in messageSyntaxHighlightTokenColors {
            let base = UIColor(rgb: dark)
            if minimumContrast(base) >= target {
                colors[stored] = base
                continue
            }
            // Keep the hue: first brighten at the same saturation (`step` 0...1), then, at full brightness, take
            // saturation out (1...2, ending in white). Bisect for the least step that reaches the target. White is the
            // lightest colour there is, so under light text on a darker bubble the last step always reads.
            var hue: CGFloat = 0.0
            var saturation: CGFloat = 0.0
            var brightness: CGFloat = 0.0
            var alpha: CGFloat = 0.0
            base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            func color(step: CGFloat) -> UIColor {
                if step <= 1.0 {
                    return UIColor(hue: hue, saturation: saturation, brightness: brightness + (1.0 - brightness) * step, alpha: 1.0)
                } else {
                    return UIColor(hue: hue, saturation: saturation * (2.0 - step), brightness: 1.0, alpha: 1.0)
                }
            }
            var lower: CGFloat = 0.0
            var upper: CGFloat = 2.0
            for _ in 0 ..< 20 {
                let middle = (lower + upper) * 0.5
                if minimumContrast(color(step: middle)) >= target {
                    upper = middle
                } else {
                    lower = middle
                }
            }
            colors[stored] = color(step: upper)
        }
        self.colors = colors
    }

    /// The colour to draw a token in, from the colour the cache stored for it. A colour the cache could not have
    /// produced is drawn as stored.
    public func color(forStoredColor storedColor: Int32) -> UIColor {
        let rgb = UInt32(bitPattern: storedColor)
        return self.colors[rgb] ?? UIColor(rgb: rgb)
    }
}

private struct MessageSyntaxHighlightPaletteKey: Hashable {
    let textColor: UInt32
    let bubbleFills: [[UInt32]]
    let blockFillColor: UInt32?
}

private let messageSyntaxHighlightPaletteCacheLock = NSLock()
private var messageSyntaxHighlightPaletteCache: [MessageSyntaxHighlightPaletteKey: MessageSyntaxHighlightPalette?] = [:]

/// libprisma's light palette (what the cache stores) to its dark palette, one entry per token kind. Where the dark
/// palette splits a kind the light one shares (number / constant, string / builtin), the first is taken. The comment is
/// a slate gray rather than the dark palette's neutral 999999: lightened, two neutral grays meet, and comments would
/// read as punctuation. Keep in step with `third-party/libprisma/Sources/Syntaxer.mm`.
private let messageSyntaxHighlightTokenColors: [(stored: UInt32, dark: UInt32)] = [
    (0x708090, 0x8e9db0), // comment, prolog, doctype, cdata
    (0x999999, 0xcccccc), // punctuation
    (0x990055, 0xf08d49), // number, boolean, constant, property, tag, symbol, deleted
    (0x669900, 0x7ec699), // string, char, builtin, selector, attr-name, inserted
    (0x9AAE6C, 0x67cdcc), // operator, entity, url
    (0x0077AA, 0xcc99cd), // keyword, atrule, attr-value, function-definition
    (0xDD4A68, 0xf8c555)  // class-name
]

/// The opaque colours a code block's text can sit on: each gradient stop and the midpoint of each pair, under the
/// block's fill.
func messageSyntaxHighlightBackgrounds(bubbleColors: [UIColor], blockFillColor: UIColor?) -> [UIColor] {
    var samples: [UIColor] = []
    for i in 0 ..< bubbleColors.count {
        samples.append(bubbleColors[i])
        if i + 1 < bubbleColors.count {
            samples.append(messageSyntaxHighlightMix(bubbleColors[i], bubbleColors[i + 1], fraction: 0.5))
        }
    }
    return samples.map { sample in
        let opaque = messageSyntaxHighlightComposite(sample, over: .black)
        if let blockFillColor {
            return messageSyntaxHighlightComposite(blockFillColor, over: opaque)
        } else {
            return opaque
        }
    }
}

private func messageSyntaxHighlightComponents(_ color: UIColor) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
    var r: CGFloat = 0.0
    var g: CGFloat = 0.0
    var b: CGFloat = 0.0
    var a: CGFloat = 0.0
    if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
        return (r, g, b, a)
    }
    var white: CGFloat = 0.0
    if color.getWhite(&white, alpha: &a) {
        return (white, white, white, a)
    }
    return (0.0, 0.0, 0.0, 1.0)
}

/// A straight mix in sRGB, alpha included: `fraction` 0 is `from`, 1 is `to`.
private func messageSyntaxHighlightMix(_ from: UIColor, _ to: UIColor, fraction: CGFloat) -> UIColor {
    let f = messageSyntaxHighlightComponents(from)
    let t = messageSyntaxHighlightComponents(to)
    return UIColor(
        red: f.r + (t.r - f.r) * fraction,
        green: f.g + (t.g - f.g) * fraction,
        blue: f.b + (t.b - f.b) * fraction,
        alpha: f.a + (t.a - f.a) * fraction
    )
}

/// Source-over in sRGB, as the layers draw it.
private func messageSyntaxHighlightComposite(_ color: UIColor, over background: UIColor) -> UIColor {
    let c = messageSyntaxHighlightComponents(color)
    let b = messageSyntaxHighlightComponents(background)
    return UIColor(
        red: c.r * c.a + b.r * (1.0 - c.a),
        green: c.g * c.a + b.g * (1.0 - c.a),
        blue: c.b * c.a + b.b * (1.0 - c.a),
        alpha: 1.0
    )
}

/// WCAG relative luminance.
func messageSyntaxHighlightLuminance(_ color: UIColor) -> CGFloat {
    let c = messageSyntaxHighlightComponents(color)
    func linear(_ value: CGFloat) -> CGFloat {
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
}

/// WCAG contrast ratio of two opaque colours.
func messageSyntaxHighlightContrast(_ lhs: UIColor, _ rhs: UIColor) -> CGFloat {
    let l1 = messageSyntaxHighlightLuminance(lhs)
    let l2 = messageSyntaxHighlightLuminance(rhs)
    return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
}
