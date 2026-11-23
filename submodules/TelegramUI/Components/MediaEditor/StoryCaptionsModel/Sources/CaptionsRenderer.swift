import Foundation
import CoreGraphics
import CoreText

public func captionsCTFont(face: CaptionsFace, fontSize: CGFloat) -> CTFont {
    func systemFont(weight: CGFloat) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, fontSize, nil) ?? CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        if weight == 0.0 {
            return base
        }
        let traits: [CFString: Any] = [kCTFontWeightTrait: weight]
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), [kCTFontTraitsAttribute: traits] as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, fontSize, nil)
    }

    switch face {
    case let .system(bold):
        return systemFont(weight: bold ? 0.4 : 0.0)
    case .heavy:
        return systemFont(weight: 0.56)
    case .monospaced:
        if let font = CTFontCreateUIFontForLanguage(.userFixedPitch, fontSize, nil) {
            return font
        }
        return CTFontCreateWithName("Menlo" as CFString, fontSize, nil)
    case let .named(name):
        return CTFontCreateWithName(name as CFString, fontSize, nil)
    }
}

private func captionsLine(text: String, font: CTFont) -> CTLine {
    let attributes: [CFString: Any] = [
        kCTFontAttributeName: font,
        kCTForegroundColorFromContextAttributeName: true
    ]
    return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary))
}

/// Typographic widths (trailing spaces included), as drawn by `CaptionsRenderer`.
public struct CoreTextCaptionsMeasurer: CaptionsTextMeasurer {
    public init() {
    }

    public func width(of text: String, face: CaptionsFace, fontSize: CGFloat) -> CGFloat {
        if text.isEmpty {
            return 0.0
        }
        let line = captionsLine(text: text, font: captionsCTFont(face: face, fontSize: fontSize))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    public func lineHeight(face: CaptionsFace, fontSize: CGFloat) -> CGFloat {
        let font = captionsCTFont(face: face, fontSize: fontSize)
        return CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
    }
}

private func captionsLightness(_ color: CaptionsColor) -> CGFloat {
    return (max(color.red, color.green, color.blue) + min(color.red, color.green, color.blue)) / 2.0
}

private func captionsCGColor(_ color: CaptionsColor, alpha: CGFloat = 1.0) -> CGColor {
    return CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha * alpha)
}

public enum CaptionsRenderer {
    /// Internal: relies on a bitmap context whose base space is bottom-left (the shadow offset is not CTM-relative), which `image` guarantees.
    /// Top-left origin; `scale` = pixels per layout point.
    static func draw(_ state: CaptionsFrameState, style: CaptionsStyle, in context: CGContext, size: CGSize, scale: CGFloat) {
        if state.isEmpty {
            return
        }
        context.saveGState()
        defer {
            context.restoreGState()
        }
        context.scaleBy(x: scale, y: scale)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(false)
        context.setShouldSmoothFonts(false)

        let color = style.color
        let light = captionsLightness(color) > 0.99
        var textColor = color
        var backgroundColor: CGColor?
        switch style.background {
        case .regular:
            break
        case .filled:
            textColor = light ? CaptionsColor(red: 0, green: 0, blue: 0, alpha: 1) : CaptionsColor(red: 1, green: 1, blue: 1, alpha: 1)
            backgroundColor = captionsCGColor(color)
        case .semi:
            let frame: CaptionsColor = captionsLightness(color) > 0.7 ? CaptionsColor(red: 0, green: 0, blue: 0, alpha: 0.75) : CaptionsColor(red: 1, green: 1, blue: 1, alpha: 0.75)
            backgroundColor = captionsCGColor(frame)
        case .stroke:
            textColor = light ? CaptionsColor(red: 0, green: 0, blue: 0, alpha: 1) : CaptionsColor(red: 1, green: 1, blue: 1, alpha: 1)
        }

        if let backgroundColor = backgroundColor {
            // Pills of equal alpha share one path and one fill: overlapping padded lines do not double a translucent colour.
            var alphas: [CGFloat] = []
            for (index, _) in state.backgroundRects.enumerated() {
                let alpha = index < state.backgroundAlphas.count ? state.backgroundAlphas[index] : 1.0
                if !alphas.contains(alpha) {
                    alphas.append(alpha)
                }
            }
            for alpha in alphas {
                let path = CGMutablePath()
                for (index, rect) in state.backgroundRects.enumerated() {
                    let rectAlpha = index < state.backgroundAlphas.count ? state.backgroundAlphas[index] : 1.0
                    if rectAlpha != alpha {
                        continue
                    }
                    let radius = rect.height * 0.2
                    let horizontal = rect.height * 0.3
                    let vertical = rect.height * 0.05
                    let padded = rect.insetBy(dx: -horizontal, dy: -vertical)
                    path.addPath(CGPath(roundedRect: padded, cornerWidth: min(radius, padded.width / 2.0), cornerHeight: min(radius, padded.height / 2.0), transform: nil))
                }
                context.setFillColor(backgroundColor.copy(alpha: backgroundColor.alpha * alpha) ?? backgroundColor)
                context.addPath(path)
                context.fillPath(using: .winding)
            }
        }

        for run in state.runs {
            let font = captionsCTFont(face: run.face, fontSize: run.fontSize)
            let line = captionsLine(text: run.text, font: font)
            let ascent = CTFontGetAscent(font)
            let leading = CTFontGetLeading(font)
            let position = CGPoint(x: run.frame.minX, y: run.frame.minY + leading / 2.0 + ascent)

            // Opaque ink inside a transparency layer, composited once at the run's alpha: a fade is uniform.
            context.saveGState()
            context.setAlpha(run.alpha)
            if style.background == .regular {
                let offset = run.fontSize * 0.08 * scale
                context.setShadow(offset: CGSize(width: 0.0, height: -offset), blur: run.fontSize * 0.08 * scale, color: CGColor(gray: 0.0, alpha: 0.4))
            }
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
            context.textPosition = position
            if style.background == .stroke {
                context.setStrokeColor(captionsCGColor(color))
                context.setLineJoin(.round)
                context.setLineWidth(run.fontSize / 9.0)
                context.setTextDrawingMode(.stroke)
                CTLineDraw(line, context)
                context.textPosition = position
            }
            context.setTextDrawingMode(.fill)
            context.setFillColor(captionsCGColor(textColor))
            CTLineDraw(line, context)
            context.endTransparencyLayer()
            context.restoreGState()
        }

        if let cursor = state.cursor {
            context.setFillColor(captionsCGColor(textColor))
            context.fill(cursor)
        }
    }

    /// Premultiplied BGRA; nil when `state.isEmpty`.
    public static func image(_ state: CaptionsFrameState, style: CaptionsStyle, size: CGSize, scale: CGFloat) -> CGImage? {
        if state.isEmpty {
            return nil
        }
        let width = Int((size.width * scale).rounded(.up))
        let height = Int((size.height * scale).rounded(.up))
        if width <= 0 || height <= 0 {
            return nil
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        context.translateBy(x: 0.0, y: CGFloat(height))
        context.scaleBy(x: 1.0, y: -1.0)
        self.draw(state, style: style, in: context, size: size, scale: scale)
        return context.makeImage()
    }
}
