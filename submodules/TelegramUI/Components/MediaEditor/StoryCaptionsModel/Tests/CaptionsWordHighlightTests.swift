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
        let state = l.state(at: 0.9, trimRange: nil)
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
        // The plate covers "c", not the full stop after it.
        let run = state.runs.first(where: { $0.text == "c." })!.frame
        XCTAssertEqual(state.highlight?.rect, CGRect(x: run.minX, y: run.minY, width: FakeMeasurer().width(of: "c", face: .system(bold: true), fontSize: 20), height: run.height))
    }

    // MARK: - The plate leaves punctuation out

    /// The settled plate on the second word of "to <word> and", and that word's run frame.
    private func settledPlate(_ word: String, measurer: CaptionsTextMeasurer = FakeMeasurer()) -> (plate: CGRect, run: CGRect) {
        let l = CaptionsLayout(words: words([("to", 0, 0.5), (word, 0.5, 1.0), ("and", 1.0, 1.5)]), style: highlightStyle(), width: 400, measurer: measurer)
        let state = l.state(at: 0.9, trimRange: nil)
        return (state.highlight!.rect, state.runs.first(where: { $0.text == word })!.frame)
    }

    private func fakeWidth(_ text: String) -> CGFloat {
        return FakeMeasurer().width(of: text, face: .system(bold: true), fontSize: 20)
    }

    func testPlateLeavesTrailingCommaOut() {
        let (plate, run) = self.settledPlate("upload,")
        XCTAssertEqual(plate.minX, run.minX, accuracy: 1e-6)
        XCTAssertEqual(plate.maxX, run.minX + self.fakeWidth("upload"), accuracy: 1e-6)
        XCTAssertLessThan(plate.maxX, run.maxX)
        XCTAssertEqual(plate.minY, run.minY)
        XCTAssertEqual(plate.height, run.height)
    }

    func testPlateLeavesQuotesOnBothSidesOut() {
        let (plate, run) = self.settledPlate("«привет»,")
        XCTAssertEqual(plate.minX, run.minX + self.fakeWidth("«"), accuracy: 1e-6)
        XCTAssertEqual(plate.width, self.fakeWidth("привет"), accuracy: 1e-6)
    }

    func testPlateKeepsInnerPunctuation() {
        let (plate, run) = self.settledPlate("по-русски,")
        XCTAssertEqual(plate.minX, run.minX, accuracy: 1e-6)
        XCTAssertEqual(plate.width, self.fakeWidth("по-русски"), accuracy: 1e-6)
        let (apostrophe, apostropheRun) = self.settledPlate("(don't)")
        XCTAssertEqual(apostrophe.minX, apostropheRun.minX + self.fakeWidth("("), accuracy: 1e-6)
        XCTAssertEqual(apostrophe.width, self.fakeWidth("don't"), accuracy: 1e-6)
    }

    func testAllPunctuationWordKeepsItsFrame() {
        let (plate, run) = self.settledPlate("—")
        XCTAssertEqual(plate, run)
        let (dots, dotsRun) = self.settledPlate("...")
        XCTAssertEqual(dots, dotsRun)
    }

    func testWordWithoutPunctuationKeepsItsFrame() {
        let (plate, run) = self.settledPlate("upload")
        XCTAssertEqual(plate, run)
    }

    func testRightToLeftPlateLeavesTrailingCommaOut() {
        // On a right-to-left line the trailing Arabic comma is drawn left of the letters: the plate hugs the letters
        // from the word's right edge.
        let measurer = CoreTextCaptionsMeasurer()
        let l = CaptionsLayout(words: words([("سلام", 0, 0.5), ("دنیا،", 0.5, 1.0), ("خوش", 1.0, 1.5)]), style: highlightStyle(fontSize: 24), width: 400, measurer: measurer)
        let state = l.state(at: 0.9, trimRange: nil)
        let run = state.runs[1].frame
        let plate = state.highlight!.rect
        XCTAssertEqual(plate.maxX, run.maxX, accuracy: 0.5)
        XCTAssertEqual(plate.width, measurer.width(of: "دنیا", face: .system(bold: true), fontSize: 24), accuracy: 0.5)
        XCTAssertGreaterThan(plate.minX, run.minX + 1.0)
    }

    func testPlateSlidesBetweenCores() {
        let l = self.lineLayout([("«aaaa»", 0, 0.5), ("bb,", 0.5, 1.0)])
        let settled = l.state(at: 0.9, trimRange: nil)
        let a = self.frame(settled, "«aaaa»"), b = self.frame(settled, "bb,")
        let w = self.fakeWidth("x")
        let aCore = CGRect(x: a.minX + w, y: a.minY, width: a.width - 2.0 * w, height: a.height)
        let bCore = CGRect(x: b.minX, y: b.minY, width: b.width - w, height: b.height)
        XCTAssertEqual(l.state(at: 0.4, trimRange: nil).highlight?.rect, aCore)
        XCTAssertEqual(l.state(at: 0.5, trimRange: nil).highlight?.rect, aCore)
        XCTAssertEqual(settled.highlight?.rect, bCore)
        let mid = l.state(at: 0.55, trimRange: nil).highlight!.rect
        XCTAssertEqual(mid.midX, aCore.midX + (bCore.midX - aCore.midX) * captionsPlateProgress(elapsed: 0.05), accuracy: 1e-6)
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
        let state = l.state(at: 0.9, trimRange: nil)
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
        // Once the plate has settled (0.32 s after the word's start) nothing changes until the next word.
        XCTAssertEqual(l.state(at: 0.85, trimRange: nil), l.state(at: 0.95, trimRange: nil))
        XCTAssertNotEqual(l.state(at: 0.45, trimRange: nil), l.state(at: 0.55, trimRange: nil))
    }

    // MARK: - The plate slides between words

    private func lineLayout(_ items: [(String, Double, Double)]) -> CaptionsLayout {
        return highlightLayout(items, width: 300)
    }

    private func frame(_ state: CaptionsFrameState, _ text: String) -> CGRect {
        return state.runs.first(where: { $0.text == text })!.frame
    }

    func testPlateStartsOnPreviousWordAndSettlesOnCurrent() {
        let l = self.lineLayout([("aaaa", 0, 0.5), ("bb", 0.5, 1.0), ("cccccc", 1.0, 1.5)])
        let settled = l.state(at: 0.9, trimRange: nil)
        let a = self.frame(settled, "aaaa"), b = self.frame(settled, "bb")
        XCTAssertEqual(l.state(at: 0.5, trimRange: nil).highlight?.rect, a)
        XCTAssertEqual(l.state(at: 0.82, trimRange: nil).highlight?.rect, b)
        XCTAssertEqual(l.state(at: 0.95, trimRange: nil).highlight?.rect, b)
        // Ease-out: the centre is more than half way after a third of the slide, and between the two words.
        let mid = l.state(at: 0.55, trimRange: nil).highlight!.rect
        XCTAssertGreaterThan(mid.midX - a.midX, (b.midX - a.midX) * 0.5)
        XCTAssertLessThan(mid.midX, b.midX)
    }

    func testCentreFollowsPositionInterpolation() {
        let l = self.lineLayout([("aaaa", 0, 0.5), ("bb", 0.5, 1.0)])
        let settled = l.state(at: 0.9, trimRange: nil)
        let a = self.frame(settled, "aaaa"), b = self.frame(settled, "bb")
        for tau in stride(from: 0.0, through: 0.4, by: 0.01) {
            let rect = l.state(at: 0.5 + tau, trimRange: nil).highlight!.rect
            let p = captionsPlateProgress(elapsed: tau)
            XCTAssertEqual(rect.midX, a.midX + (b.midX - a.midX) * p, accuracy: 1e-6, "tau \(tau)")
            XCTAssertEqual(rect.midY, a.midY, accuracy: 1e-6, "tau \(tau)")
        }
    }

    func testPlateShrinksInFlight() {
        let l = self.lineLayout([("aaaa", 0, 0.5), ("bb", 0.5, 1.0)])
        let a = self.frame(l.state(at: 0.9, trimRange: nil), "aaaa"), b = self.frame(l.state(at: 0.9, trimRange: nil), "bb")
        let rect = l.state(at: 0.5 + captionsPlateShrinkDuration, trimRange: nil).highlight!.rect
        let p = captionsPlateProgress(elapsed: captionsPlateShrinkDuration)
        let interpolatedWidth = a.width + (b.width - a.width) * p
        XCTAssertEqual(rect.height, a.height * captionsPlateInFlightScale, accuracy: a.height * 0.01)
        XCTAssertEqual(rect.width, interpolatedWidth * captionsPlateInFlightScale, accuracy: interpolatedWidth * 0.01)
        XCTAssertLessThan(rect.height, a.height)
    }

    func testPlateOvershootsOnArrival() {
        let l = self.lineLayout([("aaaa", 0, 0.5), ("bb", 0.5, 1.0)])
        let b = self.frame(l.state(at: 0.9, trimRange: nil), "bb")
        let rect = l.state(at: 0.5 + captionsPlateOvershootTime, trimRange: nil).highlight!.rect
        XCTAssertGreaterThan(rect.height, b.height)
        XCTAssertLessThanOrEqual(rect.height, b.height * 1.06 + 1e-6)
        XCTAssertGreaterThan(rect.width, b.width)
        XCTAssertLessThanOrEqual(rect.width, b.width * 1.06 + 1e-6)
        // Settled from 0.32 s on, exactly the word's frame.
        XCTAssertEqual(l.state(at: 0.5 + captionsPlateSettleTime, trimRange: nil).highlight?.rect, b)
    }

    func testFirstWordOfPhraseDoesNotSlide() {
        let l = self.lineLayout([("aaaa", 0, 0.5), ("bb.", 0.5, 1.0), ("cc", 3.0, 3.5), ("dddd", 3.5, 4.0)])
        // Scale 1 throughout: no flight, no bounce.
        for t in stride(from: 0.0, to: 0.5, by: 0.01) {
            let state = l.state(at: t, trimRange: nil)
            XCTAssertEqual(state.highlight?.rect, self.frame(state, "aaaa"), "t \(t)")
        }
        // The next phrase's first word: no slide in from the previous phrase.
        for t in stride(from: 3.0, to: 3.5, by: 0.01) {
            let state = l.state(at: t, trimRange: nil)
            XCTAssertEqual(state.highlight?.rect, self.frame(state, "cc"), "t \(t)")
        }
    }

    func testStateChangesInsideTransitionOnly() {
        let l = self.lineLayout([("aaaa", 0, 0.5), ("bb", 0.5, 1.0)])
        XCTAssertNotEqual(l.state(at: 0.52, trimRange: nil), l.state(at: 0.58, trimRange: nil))
        XCTAssertNotEqual(l.state(at: 0.7, trimRange: nil), l.state(at: 0.78, trimRange: nil))
        XCTAssertEqual(l.state(at: 0.83, trimRange: nil), l.state(at: 0.95, trimRange: nil))
    }

    func testShortWordGivesContinuousPath() {
        // "b" lasts 0.05 s: the plate is still in flight, shrunk, when "cccccc" starts, and goes on from there as it was.
        let l = self.lineLayout([("aaaa", 0, 0.5), ("b", 0.5, 0.55), ("cccccc", 0.55, 1.5)])
        let settled = l.state(at: 1.2, trimRange: nil)
        let a = self.frame(settled, "aaaa"), b = self.frame(settled, "b"), c = self.frame(settled, "cccccc")
        XCTAssertLessThan(l.state(at: 0.55, trimRange: nil).highlight!.rect.midX, b.midX)
        // One 1/120 s step at the ease-out's peak speed (3 / 0.15 s) covers 1/6 of a distance, plus one 1/16 step of
        // quantization; the scale adds a few percent of the size.
        let positionBound = (c.midX - a.midX) / 4.0
        let widths = [a.width, b.width, c.width]
        let sizeBound = (widths.max()! - widths.min()!) / 4.0 + widths.max()! * 0.05
        var previous: CGRect?
        var t = 0.4
        while t < 1.2 {
            let rect = l.state(at: t, trimRange: nil).highlight!.rect
            if let previous {
                XCTAssertLessThanOrEqual(abs(rect.midX - previous.midX), positionBound, "t \(t)")
                XCTAssertLessThanOrEqual(abs(rect.width - previous.width), sizeBound, "t \(t)")
                XCTAssertLessThanOrEqual(abs(rect.height - previous.height), a.height * 0.1, "t \(t)")
            }
            previous = rect
            t += 1.0 / 120.0
        }
        XCTAssertEqual(previous, c)
    }

    func testOvershootStaysInsideCanvas() {
        // Right-aligned, a long second word ends at the box's right edge; at the overshoot's peak the plate must stay
        // inside the canvas margin.
        let fontSize: CGFloat = 40
        let style = CaptionsStyle(animation: .wordHighlight, alignment: .right, background: .regular, fontName: nil, fontSize: fontSize, color: white)
        let layout = CaptionsLayout(words: words([("a", 0, 0.5), ("Extraordinarily", 0.5, 2.0)]), style: style, width: 600, measurer: CoreTextCaptionsMeasurer())
        let state = layout.state(at: 0.5 + captionsPlateOvershootTime, trimRange: nil)
        let word = state.runs.first(where: { $0.text == "Extraordinarily" })!.frame
        XCTAssertEqual(word.maxX, layout.boxSize.width, accuracy: 1e-6)
        XCTAssertGreaterThan(state.highlight!.rect.width, word.width)
        let image = CaptionsCanvas.image(state, style: style, boxSize: layout.boxSize, scale: 1.0)!
        let (width, alpha) = alphaPlane(image)
        let margin = CaptionsCanvas.margin(style: style)
        let y = Int(word.midY + margin)
        // The plate's ink right of the box, and nothing in the canvas' last column.
        XCTAssertGreaterThan(alpha[y * width + Int(margin + word.maxX + fontSize * 0.1)], 30)
        XCTAssertEqual(alpha[y * width + width - 1], 0)
    }

    func testOneLinePerPhraseInWordHighlight() {
        let text = "Stories with captions are easier to follow when the sound is off and the words appear one by one as they are spoken in the video"
        let items: [(String, Double, Double)] = text.split(separator: " ").enumerated().map { (String($0.element), Double($0.offset) * 0.3, Double($0.offset) * 0.3 + 0.25) }
        for fontSize: CGFloat in [16, 24, 40, 60] {
            func phrasesLineCounts(_ animation: CaptionsAnimation) -> (phrases: [CaptionsPhrase], lines: [Int]) {
                let style = CaptionsStyle(animation: animation, alignment: .center, background: .regular, fontName: nil, fontSize: fontSize, color: white)
                let layout = CaptionsLayout(words: words(items), style: style, width: 300, measurer: CoreTextCaptionsMeasurer())
                let lines = layout.phrases.map { phrase in
                    Set(layout.state(at: phrase.start + 0.01, trimRange: nil).runs.map { $0.frame.minY }).count
                }
                return (layout.phrases, lines)
            }
            let highlight = phrasesLineCounts(.wordHighlight)
            XCTAssertEqual(highlight.lines.max(), 1, "font \(fontSize)")
            let phrases = phrasesLineCounts(.phrases)
            XCTAssertLessThanOrEqual(phrases.lines.max() ?? 0, 3, "font \(fontSize)")
            XCTAssertGreaterThan(phrases.lines.max() ?? 0, 1, "font \(fontSize)")
            XCTAssertNotEqual(highlight.phrases, phrases.phrases, "font \(fontSize)")
        }
    }

    func testOversizedWordStillShrinksToOneLine() {
        let style = CaptionsStyle(animation: .wordHighlight, alignment: .center, background: .regular, fontName: nil, fontSize: 20, color: white)
        let layout = CaptionsLayout(words: words([("abcdefghijklmnop", 0, 1), ("x", 1, 2)]), style: style, width: 100, measurer: FakeMeasurer())
        XCTAssertEqual(layout.phrases.count, 2)
        let run = layout.state(at: 0.5, trimRange: nil).runs[0]
        XCTAssertLessThan(run.fontSize, 20)
        XCTAssertLessThanOrEqual(run.frame.width, 100 + 1e-6)
    }

    func testTrimmedWordIsNotAStartingPoint() {
        let l = self.lineLayout([("aaaa", 0, 0.5), ("bb", 0.5, 1.0)])
        // "aaaa" is outside the trim: "bb" is the first visible word and does not slide.
        let state = l.state(at: 0.52, trimRange: 0.6 ..< 10)
        XCTAssertEqual(state.highlight?.rect, self.frame(state, "bb"))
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
        let state = layout.state(at: 0.9, trimRange: nil)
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
