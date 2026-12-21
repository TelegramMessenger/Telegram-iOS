import XCTest
import UIKit
import Display
@testable import ChatMessageInteractiveFileNode

// A voice message's transcription in a bubble 300pt wide: longer than three lines it shows as its preview, two lines and
// a third fading out under the "Show transcript" pill (the mockups of 2026-12-15).
private let font = UIFont.systemFont(ofSize: 17.0)
private let width: CGFloat = 300.0
private let longText = String(repeating: "Hey! Just landed, heading to the hotel now. ", count: 10).trimmingCharacters(in: .whitespaces)

private func layout(_ text: String, isPreview: Bool) -> TextNodeLayout {
    let string = NSAttributedString(string: text, font: font, textColor: .black)
    return TextNode.asyncLayout(nil)(transcriptionTextLayoutArguments(string: string, width: width, isPreview: isPreview)).0
}

/// The longest run of short words that lays out whole in `lines` lines at `width`, followed by `tail`.
private func textFilling(lines: Int, tail: String = "") -> String {
    let words = Array(repeating: "to be or so it is", count: 40).joined(separator: " ").split(separator: " ")
    var text = ""
    for word in words {
        let candidate = text.isEmpty ? String(word) : text + " " + word
        if layout(candidate + tail, isPreview: false).numberOfLines > lines {
            break
        }
        text = candidate
    }
    return text + tail
}

/// One alpha byte a pixel of `draw` on a clear canvas, at 2x.
private struct AlphaImage {
    let pixels: [UInt8]
    let width: Int
    let height: Int

    init(size: CGSize, draw: () -> Void) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = false
        let cgImage = UIGraphicsImageRenderer(size: size, format: format).image { _ in draw() }.cgImage!
        var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height)
        let context = CGContext(data: &pixels, width: cgImage.width, height: cgImage.height, bitsPerComponent: 8, bytesPerRow: cgImage.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)!
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        self.pixels = pixels
        self.width = cgImage.width
        self.height = cgImage.height
    }

    /// `layout` as the text node draws it.
    init(layout: TextNodeLayout, size: CGSize, x: CGFloat = 0.0) {
        self.init(size: size) {
            UIGraphicsGetCurrentContext()!.translateBy(x: x, y: 0.0)
            TextNode.draw(CGRect(origin: CGPoint(), size: layout.size), withParameters: TextNode.DrawingParameters(cachedLayout: layout, renderContentTypes: .all), isCancelled: { false }, isRasterizing: false)
        }
    }

    func alpha(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
        return CGFloat(self.pixels[Int(y * 2.0) * self.width + Int(x * 2.0)]) / 255.0
    }
}

final class TranscriptionTextLayoutTests: XCTestCase {
    private func preview(_ text: String) throws -> TranscriptionPreview {
        return try XCTUnwrap(TranscriptionPreview(layout: layout(text, isPreview: true)))
    }

    // MARK: The preview

    func testATextOfThreeLinesHasNoPreview() {
        for lines in 1 ... 3 {
            let text = textFilling(lines: lines)
            let result = layout(text, isPreview: true)
            XCTAssertEqual(result.numberOfLines, lines)
            XCTAssertFalse(result.truncated)
            XCTAssertNil(TranscriptionPreview(layout: result))
        }
    }

    func testALongerTextHasOne() throws {
        XCTAssertNotNil(TranscriptionPreview(layout: layout(textFilling(lines: 3) + " and more", isPreview: true)))
        // The whole text's layout says so too: what the chevron folds it to.
        XCTAssertEqual(TranscriptionPreview(layout: layout(longText, isPreview: false)), TranscriptionPreview(layout: layout(longText, isPreview: true)))
        // Short lines count as lines.
        XCTAssertNotNil(TranscriptionPreview(layout: layout("One\ntwo\nthree\nfour", isPreview: true)))
    }

    // The mockups' numbers at the default text size: lines 22pt apart, the pill 4pt under the third line's top, 82pt for
    // the text's part of the bubble.
    func testThePreviewsMeasures() throws {
        let preview = try self.preview(longText)
        XCTAssertEqual(preview.fadeTop, 22.0, accuracy: 1.0)
        XCTAssertEqual(preview.lastLineTop, 44.0, accuracy: 1.0)
        XCTAssertEqual(preview.textHeight, 66.0, accuracy: 1.5)
        XCTAssertEqual(preview.height, 82.0, accuracy: 1.0)
    }

    // Opening the preview moves nothing: its three lines draw to the pixel as the whole text's, a right-to-left one's too,
    // though its preview's last line, cut, is wider than any of the whole text's.
    func testThePreviewsLinesAreTheWholeTexts() throws {
        let rightToLeft = String(repeating: "\u{05E9}\u{05DC}\u{05D5}\u{05DD} \u{05E2}\u{05D5}\u{05DC}\u{05DD} \u{05D8}\u{05D5}\u{05D1} \u{05DE}\u{05D0}\u{05D5}\u{05D3} ", count: 16)
        XCTAssertNotEqual(layout(rightToLeft, isPreview: true).size.width, layout(rightToLeft, isPreview: false).size.width)
        for text in [longText, "First.\nSecond one is here.\nThird.\nFourth, and then some more of it.", rightToLeft] {
            let previewLayout = layout(text, isPreview: true)
            let preview = try XCTUnwrap(TranscriptionPreview(layout: previewLayout))
            let wholeLayout = layout(text, isPreview: false)
            let size = CGSize(width: width, height: preview.textHeight)
            let drawnPreview = AlphaImage(layout: previewLayout, size: size, x: transcriptionTextOffset(layout: previewLayout, width: width))
            let drawnWhole = AlphaImage(layout: wholeLayout, size: size, x: transcriptionTextOffset(layout: wholeLayout, width: width))
            XCTAssertTrue(drawnPreview.pixels.contains(where: { $0 > 128 }))
            let differing = zip(drawnPreview.pixels, drawnWhole.pixels).filter({ abs(Int($0) - Int($1)) > 8 }).count
            XCTAssertEqual(differing, 0)
        }
    }

    // MARK: The pill

    func testThePillIsCentredUnderTheSecondLine() throws {
        let preview = try self.preview(longText)
        let frame = preview.pillFrame(width: 158.0, centerX: 150.0, minX: 0.0, dateFrame: nil)
        XCTAssertEqual(frame, CGRect(x: 71.0, y: preview.lastLineTop + 4.0, width: 158.0, height: 30.0))
    }

    // A date beside it (a channel's, with its views and signature, too) pushes it left, never past the text's edge; one on
    // a line below doesn't.
    func testThePillKeepsClearOfTheDate() throws {
        let preview = try self.preview(longText)
        func frame(dateWidth: CGFloat, dateY: CGFloat) -> CGRect {
            return preview.pillFrame(width: 158.0, centerX: 150.0, minX: 0.0, dateFrame: CGRect(x: width - dateWidth, y: dateY, width: dateWidth, height: 14.0))
        }
        XCTAssertEqual(frame(dateWidth: 50.0, dateY: 68.0).minX, 71.0)
        XCTAssertEqual(frame(dateWidth: 100.0, dateY: 68.0).maxX, 192.0)
        XCTAssertEqual(frame(dateWidth: 290.0, dateY: 68.0).minX, 0.0)
        XCTAssertEqual(frame(dateWidth: 100.0, dateY: 86.0).minX, 71.0)
    }

    // The first line whole, the second fading, the third nearly gone, nothing below it and nothing under the pill.
    func testTheMaskFadesTheTextAndLeavesThePillClear() throws {
        let preview = try self.preview(longText)
        let pill = preview.pillFrame(width: 158.0, centerX: 150.0, minX: 0.0, dateFrame: nil)
        let size = CGSize(width: width + 8.0, height: preview.height)
        let image = try XCTUnwrap(preview.maskImage(size: size, inset: 4.0, pillFrame: pill))
        let mask = AlphaImage(size: size) { image.draw(at: CGPoint()) }
        XCTAssertEqual(mask.alpha(10.0, 1.0), 1.0, accuracy: 0.01)
        XCTAssertEqual(mask.alpha(10.0, preview.fadeTop - 1.0), 1.0, accuracy: 0.01)
        XCTAssertEqual(mask.alpha(10.0, preview.lastLineTop), 0.5, accuracy: 0.05)
        XCTAssertEqual(mask.alpha(10.0, preview.textHeight + 1.0), 0.0, accuracy: 0.01)
        XCTAssertEqual(mask.alpha(pill.midX + 4.0, pill.minY + 2.0), 0.0, accuracy: 0.01)
        XCTAssertEqual(mask.alpha(pill.minX + 4.0 + 2.0, pill.midY), 0.0, accuracy: 0.01)
        XCTAssertGreaterThan(mask.alpha(pill.minX + 4.0 - 2.0, pill.midY), 0.05)
    }

    // MARK: In-chat search

    // An in-chat search's query in the shown transcription, matched as text bubbles match it (`findSubstringRanges`): one
    // rect set a match, in the layout's coordinates.
    func testSearchFindsTheQueryInTheText() {
        let matches = transcriptionSearchMatches(layout: layout("Hey! Just landed, heading to the hotel now.", isPreview: true), preview: nil, query: "hotel")
        XCTAssertEqual(matches.rects.count, 1)
        XCTAssertFalse(matches.hidden)
    }

    // Matches on the preview's first two lines read; one on the faded third or past it opens the text.
    func testAMatchThePreviewHides() throws {
        func matches(_ text: String, _ query: String) throws -> (rects: [[CGRect]], hidden: Bool) {
            return transcriptionSearchMatches(layout: layout(text, isPreview: true), preview: try self.preview(text), query: query)
        }
        let shown = try matches("Pineapple. " + longText, "pineapple")
        XCTAssertEqual(shown.rects.count, 1)
        XCTAssertFalse(shown.hidden)

        let second = textFilling(lines: 2, tail: " zebra") + " and then some more words after it, enough for several lines of a message like this one."
        XCTAssertFalse(try matches(second, "zebra").hidden)
        let third = textFilling(lines: 3, tail: " zebra") + " and then some more words after it, enough for several lines of a message like this one."
        XCTAssertTrue(try matches(third, "zebra").hidden)

        let past = try matches(longText + " Pineapple.", "pineapple")
        XCTAssertTrue(past.rects.isEmpty)
        XCTAssertTrue(past.hidden)
    }

    // The whole text hides nothing.
    func testTheWholeTextHidesNoMatch() {
        let matches = transcriptionSearchMatches(layout: layout(longText, isPreview: false), preview: nil, query: "landed")
        XCTAssertEqual(matches.rects.count, 10)
        XCTAssertFalse(matches.hidden)
    }

    // A transcription folded away is searched by its words, as the shown one is.
    func testAFoldedTranscriptionIsSearchedByItsText() {
        XCTAssertTrue(transcriptionMatches(text: longText, query: "hotel"))
        XCTAssertFalse(transcriptionMatches(text: longText, query: "lisbon"))
        XCTAssertFalse(transcriptionMatches(text: longText, query: ""))
    }

    // An in-chat search opens a text whose match is hidden, once a query (the review of 2026-12-14, finding 2).
    func testAHiddenMatchOpensTheTextOncePerQuery() {
        var opening = TranscriptionSearchOpening()
        XCTAssertTrue(opening.opens(query: "lisbon", isCurrentResult: true, matchHidden: true, isWhole: false))
        XCTAssertFalse(opening.opens(query: "lisbon", isCurrentResult: true, matchHidden: true, isWhole: false))
        XCTAssertTrue(opening.opens(query: "noon", isCurrentResult: true, matchHidden: true, isWhole: false))
    }

    // Two results on screen: only the one being looked at opens (the other, growing, pushed it away: the review of
    // 2026-12-15), and the other opens once the search steps to it.
    func testOnlyTheResultBeingLookedAtOpens() {
        var opening = TranscriptionSearchOpening()
        XCTAssertFalse(opening.opens(query: "lisbon", isCurrentResult: false, matchHidden: true, isWhole: false))
        XCTAssertTrue(opening.opens(query: "lisbon", isCurrentResult: true, matchHidden: true, isWhole: false))
    }

    func testOnlyAHiddenMatchInAFoldedTextOpens() {
        var opening = TranscriptionSearchOpening()
        XCTAssertFalse(opening.opens(query: "lisbon", isCurrentResult: true, matchHidden: false, isWhole: false))
        XCTAssertFalse(opening.opens(query: "lisbon", isCurrentResult: true, matchHidden: true, isWhole: true))
        XCTAssertTrue(opening.opens(query: "lisbon", isCurrentResult: true, matchHidden: true, isWhole: false))
    }

    // The chevron while a query is searched keeps the text folded for that query, whoever opened it; another query opens
    // it.
    func testFoldingDuringASearchKeepsTheTextFolded() {
        var opening = TranscriptionSearchOpening()
        opening.folded(during: "lisbon")
        XCTAssertFalse(opening.opens(query: "lisbon", isCurrentResult: true, matchHidden: true, isWhole: false))
        XCTAssertTrue(opening.opens(query: "noon", isCurrentResult: true, matchHidden: true, isWhole: false))
    }

    // A search ended (or another message in the node) forgets the query: the next search of it opens the text again.
    func testAnEndedSearchForgetsItsQuery() {
        var opening = TranscriptionSearchOpening()
        XCTAssertTrue(opening.opens(query: "lisbon", isCurrentResult: true, matchHidden: true, isWhole: false))
        opening.reset()
        XCTAssertTrue(opening.opens(query: "lisbon", isCurrentResult: true, matchHidden: true, isWhole: false))
    }

    // MARK: The spoken word's tint

    func testTheTintIsAroundItsWord() throws {
        let text = "Hey! Just landed"
        let result = layout(text, isPreview: true)
        let rects = transcriptionWordTintRects(layout: result, range: (text as NSString).range(of: "Just"))
        XCTAssertEqual(rects.count, 1)
        let before = NSAttributedString(string: "Hey! ", font: font, textColor: .black).size().width
        let word = NSAttributedString(string: "Just", font: font, textColor: .black).size().width
        XCTAssertEqual(rects[0].minX, before - 3.0, accuracy: 1.5)
        XCTAssertEqual(rects[0].width, word + 6.0, accuracy: 2.0)
        XCTAssertEqual(rects[0].height, 20.0, accuracy: 1.5)
        XCTAssertEqual(rects[0].minY, 0.0, accuracy: 1.0)
    }

    // A right-to-left text's first word is at its right.
    func testTheTintOfARightToLeftWord() throws {
        let text = "\u{05E9}\u{05DC}\u{05D5}\u{05DD} \u{05E2}\u{05D5}\u{05DC}\u{05DD} \u{05D8}\u{05D5}\u{05D1}"
        let result = layout(text, isPreview: true)
        let first = try XCTUnwrap(transcriptionWordTintRects(layout: result, range: NSRange(location: 0, length: 4)).first)
        let last = try XCTUnwrap(transcriptionWordTintRects(layout: result, range: NSRange(location: 10, length: 3)).first)
        XCTAssertGreaterThan(first.minX, last.maxX - 3.0)
        XCTAssertEqual(first.maxX, result.size.width + 3.0, accuracy: 2.0)
    }

    // A word past the preview has nothing to tint.
    func testAWordPastThePreviewHasNoTint() {
        let text = longText + " Pineapple."
        let range = (text as NSString).range(of: "Pineapple.")
        XCTAssertTrue(transcriptionWordTintRects(layout: layout(text, isPreview: true), range: range).isEmpty)
        XCTAssertEqual(transcriptionWordTintRects(layout: layout(text, isPreview: false), range: range).count, 1)
    }
}
