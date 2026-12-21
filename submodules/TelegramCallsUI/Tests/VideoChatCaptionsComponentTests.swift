import Foundation
import UIKit
import XCTest
import TelegramCore
@testable import TelegramCallsUI

private let captionTestPeer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))

final class VideoChatCaptionsComponentTests: XCTestCase {
    private func alpha(_ text: NSAttributedString, at index: Int) -> CGFloat? {
        guard let color = text.attribute(.foregroundColor, at: index, effectiveRange: nil) as? UIColor else {
            return nil
        }
        var alpha: CGFloat = 0.0
        color.getWhite(nil, alpha: &alpha)
        return alpha
    }

    func testParagraphsAreLinesWithTheVolatileTailDimmed() {
        let text = VideoChatCaptionsComponent.attributedText(.bubbles([
            CaptionBubble(id: 0, peerId: captionTestPeer, settled: "Hello there.", volatile: "", isFinished: false),
            CaptionBubble(id: 0, peerId: captionTestPeer, settled: "", volatile: "", isFinished: false),
            CaptionBubble(id: 0, peerId: captionTestPeer, settled: "How are", volatile: "you doing", isFinished: false)
        ]))
        XCTAssertEqual(text.string, "Hello there.\nHow are you doing")
        XCTAssertEqual(self.alpha(text, at: 0), VideoChatCaptionsComponent.settledAlpha)
        XCTAssertEqual(self.alpha(text, at: (text.string as NSString).range(of: "How").location), VideoChatCaptionsComponent.settledAlpha)
        XCTAssertEqual(self.alpha(text, at: (text.string as NSString).range(of: "doing").location), VideoChatCaptionsComponent.volatileAlpha)
    }

    func testAVolatileOnlyParagraphHasNoLeadingSpace() {
        let text = VideoChatCaptionsComponent.attributedText(.bubbles([CaptionBubble(id: 0, peerId: captionTestPeer, settled: "", volatile: "Typing", isFinished: false)]))
        XCTAssertEqual(text.string, "Typing")
        XCTAssertEqual(self.alpha(text, at: 0), VideoChatCaptionsComponent.volatileAlpha)
    }

    func testAStatusIsOneDimmedLine() {
        let text = VideoChatCaptionsComponent.attributedText(.status(.downloading(percent: 40)))
        XCTAssertEqual(text.string, "Downloading speech model… 40%")
        XCTAssertEqual(self.alpha(text, at: 0), VideoChatCaptionsComponent.statusAlpha)
    }

    func testHiddenHasNoText() {
        XCTAssertEqual(VideoChatCaptionsComponent.attributedText(.hidden).length, 0)
    }

    /// A right-to-left line aligns to the right edge of the text view, so the view spans the whole text area.
    func testTheTextSpansTheWholeTextAreaWidth() {
        let layout = VideoChatCaptionsComponent.layout(availableWidth: 300.0, textSize: CGSize(width: 120.0, height: 20.0))
        XCTAssertEqual(layout.textFrame.width, 300.0 - VideoChatCaptionsComponent.insets.left - VideoChatCaptionsComponent.insets.right)
        XCTAssertEqual(layout.clipFrame.width, layout.textFrame.width)
    }

    /// A right-to-left paragraph aligns right whatever its line ends with (a number, a Latin word), as a label's
    /// paragraph does; per-line judging would move such a line to the left edge as it streams in.
    func testARightToLeftCaptionAlignsRightWhateverItsLineEndsWith() {
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: "قیمت این کتاب 250"), .right)
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: "قیمت این کتاب ۲۵۰"), .right)
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: "من از Telegram"), .right)
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: "שלום לכולם"), .right)
    }

    func testALeftToRightCaptionAlignsLeft() {
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: "Hello there 250"), .left)
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: "250, Привет"), .left)
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: "250 300"), .left)
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: ""), .left)
    }

    /// The newest paragraph, the one being spoken, decides for the block.
    func testTheNewestParagraphDecides() {
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: "Hello there.\nسلام به همه"), .right)
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: "سلام به همه\nHello there."), .left)
        XCTAssertEqual(VideoChatCaptionsComponent.horizontalAlignment(for: "سلام به همه\n250"), .right)
    }

    func testThreeLinesShowWhole() {
        let height = VideoChatCaptionsComponent.maxVisibleHeight
        let layout = VideoChatCaptionsComponent.layout(availableWidth: 300.0, textSize: CGSize(width: 272.0, height: height))
        XCTAssertFalse(layout.isClipped)
        XCTAssertEqual(layout.textFrame.minY, 0.0)
        XCTAssertEqual(layout.clipFrame.height, height)
    }

    func testLongerTextKeepsItsNewestLinesAtTheBottom() {
        let height = VideoChatCaptionsComponent.maxVisibleHeight
        let layout = VideoChatCaptionsComponent.layout(availableWidth: 300.0, textSize: CGSize(width: 272.0, height: height + 40.0))
        XCTAssertTrue(layout.isClipped)
        XCTAssertEqual(layout.clipFrame.height, height)
        XCTAssertEqual(layout.textFrame.maxY, layout.clipFrame.height)
        XCTAssertEqual(layout.size.height, height + VideoChatCaptionsComponent.insets.top + VideoChatCaptionsComponent.insets.bottom)
    }

    func testAShortLineKeepsTheMinimumHeight() {
        let layout = VideoChatCaptionsComponent.layout(availableWidth: 300.0, textSize: CGSize(width: 80.0, height: 10.0))
        XCTAssertEqual(layout.size, CGSize(width: 300.0, height: VideoChatCaptionsComponent.minHeight))
        XCTAssertEqual(layout.clipFrame.midY, VideoChatCaptionsComponent.minHeight * 0.5)
    }

    func testThreeLinesAreTallerThanTwoAndShorterThanFour() {
        let lineHeight = VideoChatCaptionsComponent.font.lineHeight
        XCTAssertGreaterThan(VideoChatCaptionsComponent.maxVisibleHeight, lineHeight * 2.5)
        XCTAssertLessThan(VideoChatCaptionsComponent.maxVisibleHeight, lineHeight * 3.5)
    }
}
