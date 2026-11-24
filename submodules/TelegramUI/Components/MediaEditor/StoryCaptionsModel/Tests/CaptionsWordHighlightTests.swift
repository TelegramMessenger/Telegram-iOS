import XCTest
import CoreGraphics
@testable import StoryCaptionsModel

private let white = CaptionsColor(red: 1, green: 1, blue: 1, alpha: 1)

private func highlightStyle(background: CaptionsBackground = .regular, fontSize: CGFloat = 20) -> CaptionsStyle {
    return CaptionsStyle(animation: .wordHighlight, alignment: .center, background: background, fontName: nil, fontSize: fontSize, color: white)
}

private let defaultItems: [(String, Double, Double)] = [("a", 0, 0.5), ("b", 0.5, 1.0), ("c.", 1.0, 1.5), ("d", 3.0, 3.4)]

private func highlightLayout(_ items: [(String, Double, Double)] = defaultItems, width: CGFloat = 100) -> CaptionsLayout {
    return CaptionsLayout(words: words(items), style: highlightStyle(), width: width, measurer: FakeMeasurer())
}

private func alphaPlane(_ image: CGImage) -> (width: Int, alpha: [UInt8]) {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    var alpha = [UInt8](repeating: 0, count: image.width * image.height)
    for i in 0 ..< alpha.count {
        alpha[i] = data[i * 4 + 3]
    }
    return (image.width, alpha)
}

final class CaptionsWordHighlightTests: XCTestCase {
    func testRawValueIsAppendedLast() {
        XCTAssertEqual(CaptionsAnimation.wordHighlight.rawValue, 4)
        XCTAssertEqual(CaptionsAnimation.allCases.last, .wordHighlight)
    }

    func testRunsLikePhrases() {
        let highlight = highlightLayout()
        let phrases = CaptionsLayout(words: words(defaultItems), style: CaptionsStyle(animation: .phrases, alignment: .center, background: .regular, fontName: nil, fontSize: 20, color: white), width: 100, measurer: FakeMeasurer())
        for t in [0.0, 0.075, 0.2, 1.2, 2.5, 3.1] {
            XCTAssertEqual(highlight.state(at: t, trimRange: nil).runs, phrases.state(at: t, trimRange: nil).runs, "t \(t)")
        }
        XCTAssertEqual(highlight.state(at: 0.2, trimRange: nil).runs.first?.face, .system(bold: true))
    }

    func testHighlightIsWordContainingTime() {
        let l = highlightLayout()
        let state = l.state(at: 0.7, trimRange: nil)
        let b = state.runs.first(where: { $0.text == "b" })!
        XCTAssertEqual(state.highlight?.rect, b.frame)
        XCTAssertEqual(state.highlight?.alpha, 1.0)
        let early = l.state(at: 0.075, trimRange: nil)
        XCTAssertEqual(early.highlight?.rect, early.runs[0].frame)
        XCTAssertEqual(early.highlight?.alpha ?? -1, early.runs[0].alpha, accuracy: 1e-9)
        XCTAssertEqual(l.state(at: 3.1, trimRange: nil).highlight?.rect, l.state(at: 3.1, trimRange: nil).runs[0].frame)
    }

    func testHighlightStaysOnPreviousWordInGap() {
        let l = highlightLayout([("one", 0, 0.4), ("two", 0.6, 1.0)])
        let state = l.state(at: 0.5, trimRange: nil)
        XCTAssertEqual(state.runs.count, 2)
        XCTAssertEqual(state.highlight?.rect, state.runs[0].frame)
    }

    func testHighlightOnLastWordDuringLinger() {
        let state = highlightLayout().state(at: 2.0, trimRange: nil)
        XCTAssertEqual(state.highlight?.rect, state.runs.first(where: { $0.text == "c." })!.frame)
    }

    func testNoHighlightBeforeFirstWordAndInPlaceholder() {
        let l = highlightLayout([("a", 1.0, 1.5), ("b", 1.5, 2.0)])
        XCTAssertNil(l.state(at: 0.5, trimRange: nil).highlight)
        let placeholder = l.placeholderState(near: 0.5)
        XCTAssertFalse(placeholder.isEmpty)
        XCTAssertNil(placeholder.highlight)
        XCTAssertNil(l.placeholderState(near: 1.7).highlight)
        // Other animations never have a plate.
        let phrases = CaptionsLayout(words: words(defaultItems), style: CaptionsStyle(animation: .phrases, alignment: .center, background: .regular, fontName: nil, fontSize: 20, color: white), width: 100, measurer: FakeMeasurer())
        XCTAssertNil(phrases.state(at: 0.7, trimRange: nil).highlight)
    }

    func testRightToLeftHighlightIsThatWordsRun() {
        let items: [(String, Double, Double)] = [("سلام", 0, 0.5), ("دنیا", 0.5, 1.0), ("خوش", 1.0, 1.5)]
        let l = CaptionsLayout(words: words(items), style: highlightStyle(fontSize: 24), width: 400, measurer: CoreTextCaptionsMeasurer())
        let state = l.state(at: 0.7, trimRange: nil)
        XCTAssertEqual(state.runs[1].text, "دنیا")
        XCTAssertEqual(state.highlight?.rect, state.runs[1].frame)
        // The second spoken word is left of the first one on a right-to-left line.
        XCTAssertLessThan(state.highlight!.rect.maxX, state.runs[0].frame.minX + 0.5)
    }

    func testWordHiddenByTrimIsNeverHighlighted() {
        let l = highlightLayout()
        // "a" (0 ..< 0.5) lies outside the trim: at 0.4 it is the spoken word, but hidden.
        let hidden = l.state(at: 0.4, trimRange: 0.6 ..< 10)
        XCTAssertFalse(hidden.isEmpty)
        XCTAssertNil(hidden.highlight)
        let later = l.state(at: 0.7, trimRange: 0.6 ..< 10)
        XCTAssertEqual(later.highlight?.rect, later.runs.first(where: { $0.text == "b" })!.frame)
    }

    func testStateEqualWithinOneWord() {
        let l = highlightLayout()
        XCTAssertEqual(l.state(at: 0.6, trimRange: nil), l.state(at: 0.9, trimRange: nil))
        XCTAssertNotEqual(l.state(at: 0.45, trimRange: nil), l.state(at: 0.55, trimRange: nil))
    }

    func testOffsetMovesPlate() {
        let state = highlightLayout().state(at: 0.7, trimRange: nil)
        let moved = state.offsetBy(dx: 5, dy: 7)
        XCTAssertEqual(moved.highlight?.rect, state.highlight!.rect.offsetBy(dx: 5, dy: 7))
        XCTAssertEqual(moved.highlight?.alpha, state.highlight?.alpha)
    }

    func testPlateAtBoxEdgeIsNotClipped() {
        // Left-aligned, the first word's frame starts at the box's left edge: its plate reaches 0.18 × font size into
        // the canvas margin and must be drawn there, not clipped.
        let fontSize: CGFloat = 40
        let style = CaptionsStyle(animation: .wordHighlight, alignment: .left, background: .regular, fontName: nil, fontSize: fontSize, color: white)
        let layout = CaptionsLayout(words: words([("Hello", 0, 1), ("there", 1, 2)]), style: style, width: 400, measurer: CoreTextCaptionsMeasurer())
        let state = layout.state(at: 0.5, trimRange: nil)
        XCTAssertEqual(state.highlight?.rect.minX, 0)
        let image = CaptionsCanvas.image(state, style: style, boxSize: layout.boxSize, scale: 1.0)!
        let (width, alpha) = alphaPlane(image)
        let margin = CaptionsCanvas.margin(style: style)
        let rect = state.highlight!.rect
        let y = Int(rect.midY + margin)
        // Inside the plate's outset, left of the box: plate ink. At the canvas edge: nothing.
        XCTAssertGreaterThan(alpha[y * width + Int(margin - fontSize * 0.1)], 50)
        XCTAssertGreaterThan(alpha[y * width + Int(margin - fontSize * 0.16)], 30)
        XCTAssertEqual(alpha[y * width + 0], 0)
    }

    func testRendererDrawsPlateBehindHighlightedWordOnly() {
        let fontSize: CGFloat = 24
        let style = highlightStyle(fontSize: fontSize)
        let items: [(String, Double, Double)] = [("Hello", 0, 0.5), ("brave", 0.5, 1.0), ("world", 1.0, 1.5)]
        let layout = CaptionsLayout(words: words(items), style: style, width: 400, measurer: CoreTextCaptionsMeasurer())
        let state = layout.state(at: 0.7, trimRange: nil)
        XCTAssertEqual(state.runs.count, 3)
        let image = CaptionsCanvas.image(state, style: style, boxSize: layout.boxSize, scale: 2.0)!
        let (width, alpha) = alphaPlane(image)
        let margin = CaptionsCanvas.margin(style: style)
        func at(_ point: CGPoint) -> UInt8 {
            let x = Int(((point.x + margin) * 2.0).rounded(.down))
            let y = Int(((point.y + margin) * 2.0).rounded(.down))
            return alpha[y * width + x]
        }
        // Left of the highlighted word's glyphs, inside the plate's outset: the plate's ink (0.3 of opaque).
        let brave = state.runs[1].frame
        let plateInk = at(CGPoint(x: brave.minX - fontSize * 0.1, y: brave.midY))
        XCTAssertGreaterThan(plateInk, 50)
        XCTAssertLessThan(plateInk, 110)
        // The plate's horizontal outset ends at 0.18 × font size (the previous word's shadow may reach here faintly).
        XCTAssertLessThan(at(CGPoint(x: brave.minX - fontSize * 0.25, y: brave.midY)), 15)
        // Around the other words: no plate.
        let world = state.runs[2].frame
        XCTAssertLessThan(at(CGPoint(x: world.maxX + fontSize * 0.1, y: world.midY)), 10)
        let hello = state.runs[0].frame
        XCTAssertLessThan(at(CGPoint(x: hello.minX - fontSize * 0.1, y: hello.midY)), 10)

        // Without the plate the same point is clear.
        var plain = state
        plain.highlight = nil
        let plainImage = CaptionsCanvas.image(plain, style: style, boxSize: layout.boxSize, scale: 2.0)!
        let (_, plainAlpha) = alphaPlane(plainImage)
        let x = Int(((brave.minX - fontSize * 0.1 + margin) * 2.0).rounded(.down))
        let y = Int(((brave.midY + margin) * 2.0).rounded(.down))
        XCTAssertLessThan(plainAlpha[y * width + x], 10)
    }
}
