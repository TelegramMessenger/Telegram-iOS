import Foundation
import UIKit
import Display

/// The colors the dictation light is made of: shades of the accent just to either side of it on the hue wheel, so the
/// light reads as one blue glow with the theme. A colorless accent (night themes use white) falls back to Telegram blue.
public func chatInputDictationPalette(accentColor: UIColor) -> [UIColor] {
    var hue: CGFloat = 0.0
    var saturation: CGFloat = 0.0
    var brightness: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    var base = accentColor
    if !accentColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) || saturation < 0.25 {
        base = UIColor(rgb: 0x3e88f7)
        base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
    }
    func shifted(_ delta: CGFloat, saturation saturationFactor: CGFloat = 1.0, brightness brightnessFactor: CGFloat = 1.0) -> UIColor {
        var value = hue + delta
        value -= floor(value)
        return UIColor(hue: value, saturation: min(1.0, saturation * saturationFactor), brightness: min(1.0, brightness * brightnessFactor), alpha: 1.0)
    }
    return [
        base,
        // Deeper, towards indigo.
        shifted(0.025),
        // Pale ice.
        shifted(-0.012, saturation: 0.5, brightness: 1.1),
        base,
        // Azure.
        shifted(-0.035, saturation: 0.9, brightness: 1.1),
        base
    ]
}

/// The colors a sheen of light (`ChatInputDictationSheen`) breaks into either side of the accent, as light through a
/// prism: a cooler one just ahead of its front and a warmer one in its wake. For the glass they are light; for text
/// they are deep enough to read on it (and pale on a dark theme, whose text is light).
public func chatInputDictationSheenColors(accentColor: UIColor, isDark: Bool, forText: Bool) -> (lead: UIColor, wake: UIColor) {
    var hue: CGFloat = 0.0
    var saturation: CGFloat = 0.0
    var brightness: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    if !accentColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) || saturation < 0.25 {
        UIColor(rgb: 0x3e88f7).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
    }
    func shifted(_ delta: CGFloat, saturation saturationFactor: CGFloat, brightness brightnessFactor: CGFloat) -> UIColor {
        var value = hue + delta
        value -= floor(value)
        return UIColor(hue: value, saturation: min(1.0, saturation * saturationFactor), brightness: min(1.0, brightness * brightnessFactor), alpha: 1.0)
    }
    let leadShift: CGFloat = -0.09
    let wakeShift: CGFloat = 0.11
    switch (forText, isDark) {
    case (false, false):
        return (shifted(leadShift, saturation: 0.8, brightness: 1.1), shifted(wakeShift, saturation: 0.9, brightness: 1.0))
    case (false, true):
        return (shifted(leadShift, saturation: 0.7, brightness: 1.15), shifted(wakeShift, saturation: 0.8, brightness: 1.1))
    case (true, false):
        return (shifted(leadShift * 0.9, saturation: 1.0, brightness: 0.8), shifted(wakeShift, saturation: 0.95, brightness: 0.85))
    case (true, true):
        return (shifted(leadShift * 0.9, saturation: 0.55, brightness: 1.2), shifted(wakeShift, saturation: 0.5, brightness: 1.2))
    }
}
