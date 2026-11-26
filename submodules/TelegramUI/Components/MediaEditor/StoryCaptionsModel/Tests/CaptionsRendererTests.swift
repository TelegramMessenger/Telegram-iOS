import XCTest
import CoreGraphics
@testable import StoryCaptionsModel

private let white = CaptionsColor(red: 1, green: 1, blue: 1, alpha: 1)

private func style(_ animation: CaptionsAnimation = .phrases, background: CaptionsBackground = .regular, color: CaptionsColor = white, fontSize: CGFloat = 24) -> CaptionsStyle {
    return CaptionsStyle(animation: animation, alignment: .center, background: background, fontName: nil, fontSize: fontSize, color: color)
}

private struct Pixels {
    let width: Int
    let height: Int
    let alpha: [UInt8]

    init(_ image: CGImage) {
        self.width = image.width
        self.height = image.height
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var alpha = [UInt8](repeating: 0, count: image.width * image.height)
        for i in 0 ..< alpha.count {
            alpha[i] = data[i * 4 + 3]
        }
        self.alpha = alpha
    }

    func at(_ x: Int, _ y: Int) -> UInt8 {
        return self.alpha[y * self.width + x]
    }

    var maxAlpha: UInt8 {
        return self.alpha.max() ?? 0
    }

    /// Bounding box (top-left origin, pixels) of pixels with alpha above `threshold`.
    func inkBounds(threshold: UInt8 = 128) -> CGRect? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0 ..< self.height {
            for x in 0 ..< self.width where self.at(x, y) > threshold {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        if maxX < 0 {
            return nil
        }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}

private func singleRun(_ text: String, alpha: CGFloat = 1.0, fontSize: CGFloat = 24, origin: CGPoint = CGPoint(x: 20, y: 20), face: CaptionsFace = .system(bold: true)) -> CaptionsFrameState {
    let measurer = CoreTextCaptionsMeasurer()
    let frame = CGRect(origin: origin, size: CGSize(width: measurer.width(of: text, face: face, fontSize: fontSize), height: measurer.lineHeight(face: face, fontSize: fontSize)))
    return CaptionsFrameState(runs: [CaptionsFrameState.Run(text: text, frame: frame, face: face, fontSize: fontSize, alpha: alpha)], cursor: nil, backgroundRects: [frame])
}

final class CaptionsRendererTests: XCTestCase {
    private let canvas = CGSize(width: 300, height: 120)

    func testImageNilForEmptyState() {
        XCTAssertNil(CaptionsRenderer.image(CaptionsFrameState(), style: style(), size: self.canvas, scale: 2.0))
    }

    func testDrawsOpaquePixelsInsideRunFrame() {
        let state = singleRun("Hello")
        let image = CaptionsRenderer.image(state, style: style(), size: self.canvas, scale: 2.0)!
        XCTAssertEqual(image.width, 600)
        let pixels = Pixels(image)
        let frame = state.runs[0].frame
        var inside: UInt8 = 0
        for y in Int(frame.minY * 2) ..< Int(frame.maxY * 2) {
            for x in Int(frame.minX * 2) ..< Int(frame.maxX * 2) {
                inside = max(inside, pixels.at(x, y))
            }
        }
        XCTAssertGreaterThan(inside, 200)
        XCTAssertEqual(pixels.at(590, 230), 0)
        XCTAssertEqual(pixels.at(2, 2), 0)
    }

    func testAlphaScalesInk() {
        let full = Pixels(CaptionsRenderer.image(singleRun("Hello", alpha: 1.0), style: style(), size: self.canvas, scale: 2.0)!)
        let half = Pixels(CaptionsRenderer.image(singleRun("Hello", alpha: 0.5), style: style(), size: self.canvas, scale: 2.0)!)
        XCTAssertEqual(Double(half.maxAlpha), Double(full.maxAlpha) * 0.5, accuracy: Double(full.maxAlpha) * 0.1)
    }

    func testFilledBackgroundCoversLineRect() {
        let state = singleRun("Hello")
        let red = CaptionsColor(red: 1, green: 0, blue: 0, alpha: 1)
        let pixels = Pixels(CaptionsRenderer.image(state, style: style(background: .filled, color: red), size: self.canvas, scale: 1.0)!)
        let rect = state.backgroundRects[0]
        // Corners of the line rect (inset by the corner radius) and the padding on both sides are solid.
        XCTAssertEqual(pixels.at(Int(rect.minX) + 1, Int(rect.midY)), 255)
        XCTAssertEqual(pixels.at(Int(rect.minX - rect.height * 0.2), Int(rect.midY)), 255)
        XCTAssertEqual(pixels.at(Int(rect.maxX) - 1, Int(rect.minY) + 2), 255)
        XCTAssertEqual(pixels.at(Int(rect.maxX) - 1, Int(rect.maxY) - 2), 255)
        XCTAssertEqual(pixels.at(Int(rect.midX), Int(rect.minY) + 1), 255)
        XCTAssertEqual(pixels.at(290, 110), 0)
    }

    func testMeasurerMatchesDrawnWidth() {
        let measurer = CoreTextCaptionsMeasurer()
        for text in ["Hello", "MMMM", "iii", "Wave"] {
            let state = singleRun(text, fontSize: 40, origin: CGPoint(x: 10, y: 10))
            let canvas = CGSize(width: 400, height: 100)
            let pixels = Pixels(CaptionsRenderer.image(state, style: style(fontSize: 40), size: canvas, scale: 4.0)!)
            let ink = pixels.inkBounds()!
            let measured = measurer.width(of: text, face: .system(bold: true), fontSize: 40)
            let inkWidth = ink.width / 4.0
            // The ink lies inside the advance box and fills it up to side bearings (<= 0.2 em).
            XCTAssertLessThanOrEqual(inkWidth, measured + 1.0, text)
            XCTAssertGreaterThanOrEqual(inkWidth, measured - 8.0, text)
        }
        // Trailing whitespace is part of the typographic width.
        let plain = measurer.width(of: "Hello", face: .system(bold: true), fontSize: 24)
        let spaced = measurer.width(of: "Hello ", face: .system(bold: true), fontSize: 24)
        XCTAssertGreaterThan(spaced, plain + 2.0)
    }

    func testWordsOnALineDoNotOverlap() {
        let layout = CaptionsLayout(words: words([("Hello", 0, 0.5), ("world", 0.5, 1.0)]), style: style(), width: 300, measurer: CoreTextCaptionsMeasurer())
        let state = layout.state(at: 0.9, trimRange: nil)
        XCTAssertEqual(state.runs.count, 2)
        XCTAssertGreaterThanOrEqual(state.runs[1].frame.minX, state.runs[0].frame.maxX)
        XCTAssertGreaterThan(state.runs[1].frame.minX - state.runs[0].frame.maxX, 1.0)
    }

    func testRTLLineDrawsInsideBox() {
        let items: [(String, Double, Double)] = [("سلام", 0, 0.5), ("دنیا", 0.5, 1.0), ("خوش", 1.0, 1.5), ("آمدید", 1.5, 2.0)]
        let layout = CaptionsLayout(words: words(items), style: style(), width: 400, measurer: CoreTextCaptionsMeasurer())
        let state = layout.state(at: 0.2, trimRange: nil)
        XCTAssertEqual(state.runs.map { $0.text }, items.map { $0.0 })
        // Visual order: the first spoken word is the rightmost run on its line, the last the leftmost.
        let byX = state.runs.sorted(by: { $0.frame.minX > $1.frame.minX }).map { $0.text }
        XCTAssertEqual(byX, items.map { $0.0 })
        // Each word's ink lies in its own frame: the first word's ink is right of the second word's frame.
        let pad: CGFloat = 20
        let box = layout.boxSize
        let size = CGSize(width: box.width + pad * 2, height: box.height + pad * 2)
        let first = state.runs[0]
        let only = CaptionsFrameState(runs: [first], cursor: nil, backgroundRects: []).offsetBy(dx: pad, dy: pad)
        let ink = Pixels(CaptionsRenderer.image(only, style: style(), size: size, scale: 2.0)!).inkBounds()!
        XCTAssertGreaterThanOrEqual(ink.minX / 2.0, state.runs[1].frame.maxX + pad)
        // All ink stays within the canvas margin around the box (descenders may pass the line box).
        let all = Pixels(CaptionsRenderer.image(state.offsetBy(dx: pad, dy: pad), style: style(), size: size, scale: 2.0)!).inkBounds()!
        let margin = CaptionsCanvas.margin(style: style()) * 2.0
        let boxPixels = CGRect(x: pad * 2, y: pad * 2, width: box.width * 2, height: box.height * 2)
        XCTAssertTrue(boxPixels.insetBy(dx: -margin, dy: -margin).contains(all), "\(all) not in \(boxPixels)")
    }

    func testRTLAdjacentLinePillsMerge() {
        // Two right-to-left lines (the wrap is narrow): their pills merge like left-to-right ones, from the same rects.
        let items: [(String, Double, Double)] = [("سلام", 0, 0.5), ("دنیا", 0.5, 1.0), ("خوش", 1.0, 1.5), ("آمدید", 1.5, 2.0)]
        let red = CaptionsColor(red: 1, green: 0, blue: 0, alpha: 1)
        let filled = style(background: .filled, color: red)
        let measurer = CoreTextCaptionsMeasurer()
        let width = max(measurer.width(of: "سلام دنیا", face: .system(bold: true), fontSize: 24), measurer.width(of: "خوش آمدید", face: .system(bold: true), fontSize: 24)) + 2.0
        let layout = CaptionsLayout(words: words(items), style: filled, width: width, measurer: measurer)
        let state = layout.state(at: 1.8, trimRange: nil)
        XCTAssertEqual(state.backgroundRects.count, 2)
        for run in state.runs {
            XCTAssertTrue(state.backgroundRects.contains(where: { $0.insetBy(dx: -0.5, dy: -0.5).contains(run.frame) }), run.text)
        }
        let pad: CGFloat = 20
        let size = CGSize(width: layout.boxSize.width + pad * 2, height: layout.boxSize.height + pad * 2)
        let pixels = Pixels(CaptionsRenderer.image(state.offsetBy(dx: pad, dy: pad), style: filled, size: size, scale: 2.0)!)
        let upper = state.backgroundRects[0], lower = state.backgroundRects[1]
        let seam = Int((upper.maxY + pad) * 2.0)
        let fromX = Int((max(upper.minX, lower.minX) + pad) * 2.0) + 2
        let toX = Int((min(upper.maxX, lower.maxX) + pad) * 2.0) - 2
        XCTAssertLessThan(fromX, toX)
        for x in stride(from: fromX, to: toX, by: 2) {
            XCTAssertEqual(pixels.at(x, seam - 1), 255, "x \(x)")
            XCTAssertEqual(pixels.at(x, seam), 255, "x \(x)")
        }
    }

    func testPillAlphaScalesInk() {
        var state = singleRun("Hello")
        let red = CaptionsColor(red: 1, green: 0, blue: 0, alpha: 1)
        let rect = state.backgroundRects[0]
        let full = Pixels(CaptionsRenderer.image(state, style: style(background: .filled, color: red), size: self.canvas, scale: 1.0)!)
        state.backgroundAlphas = [0.5]
        let half = Pixels(CaptionsRenderer.image(state, style: style(background: .filled, color: red), size: self.canvas, scale: 1.0)!)
        let x = Int(rect.minX) - 3, y = Int(rect.midY)
        XCTAssertEqual(Double(half.at(x, y)), Double(full.at(x, y)) * 0.5, accuracy: 255 * 0.1)
    }

    func testStyleStrokeSemiRegularDrawInk() {
        for background in [CaptionsBackground.stroke, .semi, .regular] {
            let pixels = Pixels(CaptionsRenderer.image(singleRun("Hello"), style: style(background: background), size: self.canvas, scale: 2.0)!)
            XCTAssertGreaterThan(pixels.maxAlpha, 200, "\(background)")
        }
    }

    func testStrokeFadeHasNoInnerRing() {
        // At alpha 0.5 no pixel is more opaque than 0.5 (stroke and fill are composited once).
        let pixels = Pixels(CaptionsRenderer.image(singleRun("Hello", alpha: 0.5), style: style(background: .stroke), size: self.canvas, scale: 2.0)!)
        XCTAssertLessThanOrEqual(Int(pixels.maxAlpha), 135)
    }

    func testFilledTextColourDiffersFromPill() {
        let red = CaptionsColor(red: 1, green: 0, blue: 0, alpha: 1)
        let state = singleRun("Hello")
        let image = CaptionsRenderer.image(state, style: style(background: .filled, color: red), size: self.canvas, scale: 1.0)!
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        // BGRA: a white-ish text pixel has a high blue channel; the pill is pure red (blue 0).
        var hasWhite = false
        for i in stride(from: 0, to: data.count, by: 4) where data[i] > 200 && data[i + 1] > 200 && data[i + 2] > 200 {
            hasWhite = true
            break
        }
        XCTAssertTrue(hasWhite)
    }
    /// Two stacked line rects (the second narrower and centred) with an invisible run, so only the pills draw.
    private func stackedLines(alphas: [CGFloat]) -> CaptionsFrameState {
        let upper = CGRect(x: 20, y: 20, width: 240, height: 40)
        let lower = CGRect(x: 80, y: 60, width: 120, height: 40)
        let run = CaptionsFrameState.Run(text: ".", frame: CGRect(x: 0, y: 0, width: 1, height: 1), face: .system(bold: true), fontSize: 24, alpha: 0.0)
        return CaptionsFrameState(runs: [run], cursor: nil, backgroundRects: [upper, lower], backgroundAlphas: alphas)
    }

    func testAdjacentLinePillsMergeIntoOneShape() {
        let red = CaptionsColor(red: 1, green: 0, blue: 0, alpha: 1)
        let size = CGSize(width: 300, height: 130)
        let pixels = Pixels(CaptionsRenderer.image(self.stackedLines(alphas: [1.0, 1.0]), style: style(background: .filled, color: red), size: size, scale: 2.0)!)
        // Radius 8, horizontal padding 12: the narrower line's padded left edge is x = 68, the seam y = 60.
        // (a) No transparent gap on the seam within the narrower line's x-range.
        for x in stride(from: 70 * 2, to: 210 * 2, by: 2) {
            XCTAssertEqual(pixels.at(x, 119), 255, "x \(x)")
            XCTAssertEqual(pixels.at(x, 120), 255, "x \(x)")
        }
        // (b) Concave join: just outside the narrower line (by 1 pt < radius / 2), right under the wider line, below
        // where a separate pill of the wider line would end (y 62).
        XCTAssertGreaterThan(pixels.at(134, 126), 128)
        // Same on the right side.
        XCTAssertGreaterThan(pixels.at(2 * 212 + 1, 126), 128)
        // (c) Well outside both lines.
        XCTAssertEqual(pixels.at(40, 180), 0)
        XCTAssertEqual(pixels.at(560, 180), 0)
    }

    func testDifferentAlphaGroupsStaySeparate() {
        let red = CaptionsColor(red: 1, green: 0, blue: 0, alpha: 1)
        let size = CGSize(width: 300, height: 130)
        let pixels = Pixels(CaptionsRenderer.image(self.stackedLines(alphas: [1.0, 0.5]), style: style(background: .filled, color: red), size: size, scale: 2.0)!)
        // No concave join between lines of different groups: each line is its own pill.
        XCTAssertEqual(pixels.at(134, 126), 0)
        XCTAssertEqual(pixels.at(2 * 212 + 1, 126), 0)
        // Each group keeps its own alpha.
        XCTAssertEqual(pixels.at(2 * 140, 2 * 30), 255)
        XCTAssertEqual(Double(pixels.at(2 * 140, 2 * 85)), 255 * 0.5, accuracy: 255 * 0.05)
    }
}
