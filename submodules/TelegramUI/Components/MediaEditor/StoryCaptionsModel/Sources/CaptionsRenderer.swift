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

/// The pieces of one background shape for a group of line rects (the union of each line's visible runs), as the text
/// entity's frame merges lines (`DrawingTextEntityView`'s layout manager): each line is padded, vertically adjacent
/// lines meet without a gap, edges of stacked lines closer than 2.5 corner radii are snapped together, outer corners
/// are convex and a step between two lines gets a concave rounded join. The pieces overlap; fill each one opaquely
/// inside one transparency layer.
func captionsBackgroundPaths(lineRects: [CGRect]) -> [CGPath] {
    let sorted = lineRects.filter { !$0.isEmpty }.sorted { $0.minY < $1.minY }
    if sorted.isEmpty {
        return []
    }
    var lines: [CGRect] = sorted.map { rect in
        rect.insetBy(dx: -rect.height * 0.3, dy: -rect.height * 0.05)
    }
    let radii: [CGFloat] = sorted.map { $0.height * 0.2 }

    // Adjacent: the original rects touch or nearly so (the Highlight animation's gap is half a line).
    var adjacent: [Bool] = []
    for i in 1 ..< max(1, sorted.count) {
        let gap = sorted[i].minY - sorted[i - 1].maxY
        adjacent.append(gap < min(sorted[i].height, sorted[i - 1].height) * 0.25)
    }
    var seams: [CGFloat?] = Array(repeating: nil, count: adjacent.count)
    for i in 0 ..< adjacent.count where adjacent[i] {
        let seam = (sorted[i].maxY + sorted[i + 1].minY) / 2.0
        seams[i] = seam
        lines[i] = CGRect(x: lines[i].minX, y: lines[i].minY, width: lines[i].width, height: seam - lines[i].minY)
        lines[i + 1] = CGRect(x: lines[i + 1].minX, y: seam, width: lines[i + 1].width, height: lines[i + 1].maxY - seam)
    }

    // Snap close edges of adjacent lines to the outer one, repeating until stable (a snap can create another).
    var changed = true
    var passes = 0
    while changed && passes < lines.count * 2 + 2 {
        changed = false
        passes += 1
        for i in 0 ..< seams.count where seams[i] != nil {
            let threshold = min(radii[i], radii[i + 1]) * 2.5
            let upper = lines[i], lower = lines[i + 1]
            if upper.minX != lower.minX && abs(upper.minX - lower.minX) < threshold {
                let x = min(upper.minX, lower.minX)
                lines[i] = CGRect(x: x, y: upper.minY, width: upper.maxX - x, height: upper.height)
                lines[i + 1] = CGRect(x: x, y: lower.minY, width: lower.maxX - x, height: lower.height)
                changed = true
            }
            let upper2 = lines[i], lower2 = lines[i + 1]
            if upper2.maxX != lower2.maxX && abs(upper2.maxX - lower2.maxX) < threshold {
                let x = max(upper2.maxX, lower2.maxX)
                lines[i] = CGRect(x: upper2.minX, y: upper2.minY, width: x - upper2.minX, height: upper2.height)
                lines[i + 1] = CGRect(x: lower2.minX, y: lower2.minY, width: x - lower2.minX, height: lower2.height)
                changed = true
            }
        }
    }

    var paths: [CGPath] = []
    for (index, line) in lines.enumerated() {
        let radius = min(radii[index], line.width / 2.0, line.height / 2.0)
        paths.append(CGPath(roundedRect: line, cornerWidth: radius, cornerHeight: radius, transform: nil))
    }

    /// A concave join at `corner` (on the seam), the narrower line's corner: covers that corner square (inward, -`outward`)
    /// and fills the notch between the wider line's edge and the narrower line's side (outward), into the narrower
    /// line's band (`towardBand`).
    func concaveJoin(corner: CGPoint, outward: CGFloat, towardBand: CGFloat, radius r: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: corner.x + outward * r, y: corner.y))
        path.addLine(to: CGPoint(x: corner.x - outward * r, y: corner.y))
        path.addLine(to: CGPoint(x: corner.x - outward * r, y: corner.y + towardBand * r))
        path.addLine(to: CGPoint(x: corner.x, y: corner.y + towardBand * r))
        path.addArc(tangent1End: corner, tangent2End: CGPoint(x: corner.x + outward * r, y: corner.y), radius: r)
        path.closeSubpath()
        return path
    }

    for i in 0 ..< seams.count {
        guard let seam = seams[i] else {
            continue
        }
        let upper = lines[i], lower = lines[i + 1]
        let r = min(radii[i], radii[i + 1], upper.height / 2.0, lower.height / 2.0)
        // Bridge the seam where both lines run, squaring the corners that face each other.
        let bridgeMinX = max(upper.minX, lower.minX), bridgeMaxX = min(upper.maxX, lower.maxX)
        if bridgeMaxX > bridgeMinX {
            paths.append(CGPath(rect: CGRect(x: bridgeMinX, y: seam - r, width: bridgeMaxX - bridgeMinX, height: r * 2.0), transform: nil))
        } else {
            continue
        }
        if lower.minX > upper.minX {
            paths.append(concaveJoin(corner: CGPoint(x: lower.minX, y: seam), outward: -1.0, towardBand: 1.0, radius: r))
        } else if lower.minX < upper.minX {
            paths.append(concaveJoin(corner: CGPoint(x: upper.minX, y: seam), outward: -1.0, towardBand: -1.0, radius: r))
        }
        if lower.maxX < upper.maxX {
            paths.append(concaveJoin(corner: CGPoint(x: lower.maxX, y: seam), outward: 1.0, towardBand: 1.0, radius: r))
        } else if lower.maxX > upper.maxX {
            paths.append(concaveJoin(corner: CGPoint(x: upper.maxX, y: seam), outward: 1.0, towardBand: -1.0, radius: r))
        }
    }
    return paths
}

public enum CaptionsRenderer {
    /// The word-highlight plate around a word's run frame: 0.18 × font size of padding at the sides, 0.06 × at top
    /// and bottom. Drawn with a corner radius of 0.22 × its height, in the text's colour at 0.3 × the plate's alpha.
    public static func highlightPlateRect(_ rect: CGRect, fontSize: CGFloat) -> CGRect {
        return rect.insetBy(dx: -fontSize * 0.18, dy: -fontSize * 0.06)
    }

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
            // Lines of equal alpha form one group, drawn as one shape and composited once: overlaps inside a group do
            // not double a translucent colour, and lines of different groups (the Highlight animation's two phrases)
            // stay separate shapes.
            var alphas: [CGFloat] = []
            for (index, _) in state.backgroundRects.enumerated() {
                let alpha = index < state.backgroundAlphas.count ? state.backgroundAlphas[index] : 1.0
                if !alphas.contains(alpha) {
                    alphas.append(alpha)
                }
            }
            let opaqueBackground = backgroundColor.copy(alpha: 1.0) ?? backgroundColor
            for alpha in alphas {
                var rects: [CGRect] = []
                for (index, rect) in state.backgroundRects.enumerated() {
                    let rectAlpha = index < state.backgroundAlphas.count ? state.backgroundAlphas[index] : 1.0
                    if rectAlpha == alpha {
                        rects.append(rect)
                    }
                }
                context.saveGState()
                context.setAlpha(backgroundColor.alpha * alpha)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                context.setFillColor(opaqueBackground)
                for path in captionsBackgroundPaths(lineRects: rects) {
                    context.addPath(path)
                    context.fillPath(using: .winding)
                }
                context.endTransparencyLayer()
                context.restoreGState()
            }
        }

        if let highlight = state.highlight, highlight.alpha > 0.0 {
            // Under the text, above the pills; no shadow. The nearest run's font size sets the padding (the plate is
            // on a run, or sliding between two).
            func distance(_ run: CaptionsFrameState.Run) -> CGFloat {
                return abs(run.frame.midX - highlight.rect.midX) + abs(run.frame.midY - highlight.rect.midY)
            }
            let fontSize = state.runs.min(by: { distance($0) < distance($1) })?.fontSize ?? style.fontSize
            let plate = CaptionsRenderer.highlightPlateRect(highlight.rect, fontSize: fontSize)
            let radius = min(plate.height * 0.22, plate.width / 2.0)
            context.setFillColor(captionsCGColor(textColor, alpha: 0.3 * highlight.alpha))
            context.addPath(CGPath(roundedRect: plate, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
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
