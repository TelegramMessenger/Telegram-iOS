import XCTest
import UIKit
import Display
import TelegramCore
@testable import InstantPageUI

/// Which item of a page's previous layout each item of its next one continues (`instantPageV2MatchItems`), and what
/// `InstantPageV2View.update` and the reveal carry do with that. The case they exist for: a streamed reply whose final
/// message drops the thinking block and quotes the prompt above the reply, where matching by position paired the
/// reply's paragraph with the quote's text.
final class InstantPageV2ItemMatchingTests: XCTestCase {
    private let width: CGFloat = 300.0
    private let theme = InstantPageTheme.chatMessageGeometryTheme()

    private func textItem(_ string: String) -> (InstantPageTextItem, CGSize) {
        let attributed = NSAttributedString(string: string, attributes: [.font: UIFont.systemFont(ofSize: 17.0)])
        let (item, _, size) = layoutTextItem(attributed, boundingWidth: self.width, offset: .zero, computeRevealCharacterRects: true)
        guard let item else {
            preconditionFailure("layoutTextItem produced no item")
        }
        return (item, size)
    }

    private func text(_ string: String, y: CGFloat = 0.0) -> InstantPageV2LaidOutItem {
        let (item, size) = self.textItem(string)
        return .text(InstantPageV2TextItem(frame: CGRect(origin: CGPoint(x: 0.0, y: y), size: size), textItem: item))
    }

    private func thinking(_ string: String) -> InstantPageV2LaidOutItem {
        let (item, size) = self.textItem(string)
        return .thinking(InstantPageV2ThinkingItem(frame: CGRect(origin: .zero, size: size), textItem: item))
    }

    private func quoteFrame(height: CGFloat) -> InstantPageV2LaidOutItem {
        return .quoteFrame(InstantPageV2QuoteFrameItem(frame: CGRect(x: 0.0, y: 0.0, width: self.width, height: height), accentColor: .blue, barWidth: 3.0, cornerRadius: 4.0, fillAlpha: 0.1, barOnTrailing: false, collapseState: .notCollapsible, path: [0]))
    }

    private func image(index: Int, id: Int64, y: CGFloat = 0.0) -> InstantPageV2LaidOutItem {
        let image = TelegramMediaImage(
            imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: id),
            representations: [],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
        let media = InstantPageMedia(index: index, media: .image(image), url: nil, caption: nil, credit: nil)
        let webpage = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: 1), content: .Pending(0, nil))
        return .mediaImage(InstantPageV2MediaImageItem(frame: CGRect(x: 0.0, y: y, width: self.width, height: 120.0), cornerRadius: 0.0, media: media, webPage: webpage, attributes: []))
    }

    private func layout(_ items: [InstantPageV2LaidOutItem]) -> InstantPageV2Layout {
        let height = items.map { $0.frame.maxY }.max() ?? 0.0
        return InstantPageV2Layout(contentSize: CGSize(width: self.width, height: height), items: items, detailsIndices: [])
    }

    private var animated: ListViewItemUpdateAnimation {
        return .System(duration: 0.3, transition: ControlledTransition(duration: 0.3, curve: .easeInOut, interactive: false))
    }

    private let prompt = "Tell me about the clock in the tower."
    private let draftReply = "The clock in the tower stopped at noon"
    private let finalReply = "The clock in the tower stopped at noon, the day the river froze."

    // MARK: Matching

    func testTheFinalMessageQuotingThePromptContinuesTheReply() {
        let old = [self.thinking("Thinking..."), self.text(self.draftReply)]
        let new = [self.quoteFrame(height: 40.0), self.text(self.prompt), self.text(self.finalReply, y: 50.0)]

        XCTAssertEqual(instantPageV2MatchItems(from: old, to: new), [nil, nil, 1], "the reply continues; the thinking block is gone")
    }

    func testAParagraphGrowingContinuesAndOneAddedAfterItIsNew() {
        let old = [self.text("First paragraph."), self.text("Second, still being wr")]
        let new = [self.text("First paragraph."), self.text("Second, still being written."), self.text("Third")]

        XCTAssertEqual(instantPageV2MatchItems(from: old, to: new), [0, 1, nil])
    }

    func testTextThatChangedOtherThanByGrowingIsANewItem() {
        XCTAssertEqual(instantPageV2MatchItems(from: [self.text("Hello world")], to: [self.text("Goodbye, world")]), [nil])
    }

    /// The drafts show markdown that the final message formats (or a list item's dash that becomes a marker).
    func testTextWhoseFormattingChangedContinues() {
        XCTAssertEqual(instantPageV2MatchItems(from: [self.text("Here is **the** answ")], to: [self.text("Here is the answer.")]), [0])
        XCTAssertEqual(instantPageV2MatchItems(from: [self.text("- the clock")], to: [self.text("the clock")]), [0])
        XCTAssertEqual(instantPageV2MatchItems(from: [self.text("12. the clock")], to: [self.text("the clock")]), [0])
        XCTAssertEqual(instantPageV2MatchItems(from: [self.text("- [x] the clock")], to: [self.text("the clock")]), [0])
        // Digits that start a sentence are text.
        XCTAssertEqual(instantPageV2MatchItems(from: [self.text("1990 was the year")], to: [self.text("was the year")]), [nil])
        // Without letters, text would continue anything.
        XCTAssertEqual(instantPageV2MatchItems(from: [self.text("—")], to: [self.text("– and then")]), [nil])
    }

    func testListMarkersStayWithTheirTextWhenTheQuoteIsInsertedAbove() {
        let bullet = InstantPageV2LaidOutItem.listMarker(InstantPageV2ListMarkerItem(frame: CGRect(x: 0.0, y: 0.0, width: 8.0, height: 8.0), kind: .bullet, color: .black, checkboxPath: nil))
        let old = [bullet, self.text("the clock"), bullet, self.text("the ri")]
        let new = [self.quoteFrame(height: 40.0), self.text(self.prompt), bullet, self.text("the clock"), bullet, self.text("the river")]

        XCTAssertEqual(instantPageV2MatchItems(from: old, to: new), [nil, nil, 0, 1, 2, 3])
    }

    func testAThinkingBlockContinuesWhenItsTitleChanges() {
        let old = [self.thinking("Searching the web"), self.text("The")]
        let new = [self.thinking("Reading three pages"), self.text("The answer")]

        XCTAssertEqual(instantPageV2MatchItems(from: old, to: new), [0, 1])
    }

    func testAnImageContinuesUnderAnotherIndexAndUnderAnotherId() {
        // An image inserted above shifts the index; the id stays.
        XCTAssertEqual(instantPageV2MatchItems(from: [self.image(index: 0, id: 10)], to: [self.image(index: 0, id: 20), self.image(index: 1, id: 10)]), [nil, 0])
        // The Local→Cloud flip gives the image a new id; the index stays.
        XCTAssertEqual(instantPageV2MatchItems(from: [self.image(index: 0, id: 10)], to: [self.image(index: 0, id: 11)]), [0])
        // Neither: another image.
        XCTAssertEqual(instantPageV2MatchItems(from: [self.image(index: 0, id: 10)], to: [self.image(index: 1, id: 20)]), [nil])
    }

    // MARK: Views

    func testTheReplyKeepsItsViewWhenTheQuoteIsInsertedAboveIt() {
        let pageView = InstantPageV2View(renderContext: nil)
        pageView.update(layout: self.layout([self.thinking("Thinking..."), self.text(self.draftReply, y: 30.0)]), theme: self.theme, animation: .None)
        let replyView = pageView.itemViews.last
        XCTAssertTrue(replyView is InstantPageV2TextView)

        pageView.update(layout: self.layout([self.quoteFrame(height: 40.0), self.text(self.prompt), self.text(self.finalReply, y: 50.0)]), theme: self.theme, animation: .None)

        XCTAssertTrue(pageView.itemViews.last === replyView, "the reply's view, not the quote's")
        XCTAssertEqual(replyView?.itemFrame.minY, 50.0)
        XCTAssertEqual(pageView.itemViews.count, 3)
    }

    func testATextViewWhoseTextChangedIsReplacedAtOnce() {
        let pageView = InstantPageV2View(renderContext: nil)
        pageView.update(layout: self.layout([self.text("Hello world")]), theme: self.theme, animation: .None)
        let oldView = pageView.itemViews.first

        pageView.update(layout: self.layout([self.text("Goodbye, world")]), theme: self.theme, animation: self.animated)

        XCTAssertNil(oldView?.superview, "the old text must not stay on screen over the new")
        XCTAssertEqual(pageView.subviews.filter { $0 is InstantPageV2TextView }.count, 1)
    }

    func testAThinkingBlockThePageNoLongerHasFadesOut() {
        let pageView = InstantPageV2View(renderContext: nil)
        pageView.update(layout: self.layout([self.thinking("Thinking..."), self.text(self.draftReply, y: 30.0)]), theme: self.theme, animation: .None)
        let thinkingView = pageView.subviews.first { $0 is InstantPageV2ThinkingView }
        XCTAssertNotNil(thinkingView)

        pageView.update(layout: self.layout([self.text(self.finalReply)]), theme: self.theme, animation: self.animated)

        XCTAssertTrue(thinkingView?.superview === pageView, "it fades out where it was")
        XCTAssertNotNil(thinkingView?.layer.animation(forKey: "opacity"))
        XCTAssertFalse(pageView.itemViews.contains { $0 === thinkingView })
    }

    func testAThinkingBlockFadesOutAlsoWhereTheQuoteTakesItsPlace() {
        let pageView = InstantPageV2View(renderContext: nil)
        pageView.update(layout: self.layout([self.thinking("Thinking..."), self.text(self.draftReply, y: 30.0)]), theme: self.theme, animation: .None)
        let thinkingView = pageView.subviews.first { $0 is InstantPageV2ThinkingView }
        XCTAssertNotNil(thinkingView)

        pageView.update(layout: self.layout([self.quoteFrame(height: 40.0), self.text(self.prompt), self.text(self.finalReply, y: 50.0)]), theme: self.theme, animation: self.animated)

        XCTAssertTrue(thinkingView?.superview === pageView, "it fades out where it was")
        XCTAssertNotNil(thinkingView?.layer.animation(forKey: "opacity"))
    }

    func testAParagraphGoesAtOnceWhereANewItemTakesItsPlace() {
        let pageView = InstantPageV2View(renderContext: nil)
        pageView.update(layout: self.layout([self.text("Hello world")]), theme: self.theme, animation: .None)
        let oldView = pageView.itemViews.first

        pageView.update(layout: self.layout([self.quoteFrame(height: 40.0), self.text(self.prompt)]), theme: self.theme, animation: self.animated)

        XCTAssertNil(oldView?.superview, "the old text must not fade over the quote")
    }

    func testAParagraphThePageNoLongerHasFadesOut() {
        let pageView = InstantPageV2View(renderContext: nil)
        pageView.update(layout: self.layout([self.text("First paragraph."), self.text("A paragraph the next draft drops.", y: 30.0)]), theme: self.theme, animation: .None)
        let droppedView = pageView.itemViews.last

        pageView.update(layout: self.layout([self.text("First paragraph.")]), theme: self.theme, animation: self.animated)

        XCTAssertTrue(droppedView?.superview === pageView, "it fades out where it was")
        XCTAssertNotNil(droppedView?.layer.animation(forKey: "opacity"))
        XCTAssertEqual(pageView.itemViews.count, 1)
    }

    // MARK: Reveal position

    /// The final message adds the quote before the reveal position: the reply keeps what it showed, rather than the
    /// position landing the quote's length earlier in it.
    func testTheQuoteInsertedAboveTheReplyHidesNothingOfIt() {
        let draft = self.layout([self.thinking("Thinking..."), self.text(self.draftReply, y: 30.0)])
        let final = self.layout([self.quoteFrame(height: 40.0), self.text(self.prompt), self.text(self.finalReply, y: 50.0)])
        let draftMap = draft.computeRevealCostMap()
        let finalMap = final.computeRevealCostMap()
        let promptCharacters = self.prompt.count

        for shownCharacters in [10, 25, self.draftReply.count] {
            let position = draftMap.revealedCount(forCharacterCount: shownCharacters, layout: draft)
            let carried = instantPageV2RevealedCount(carrying: position, from: draftMap, layout: draft, to: finalMap, layout: final)
            let shown = finalMap.revealedCharacterCount(revealedCount: carried, layout: final)
            // The quote is shown whole, and the reply as far as before (a space after the last character comes with it).
            XCTAssertGreaterThanOrEqual(shown, promptCharacters + shownCharacters, "\(shownCharacters) characters")
            XCTAssertLessThanOrEqual(shown, promptCharacters + shownCharacters + 1, "\(shownCharacters) characters")
        }
    }

    /// As above, with the final message also formatting what the drafts showed as markdown: the reply still keeps what
    /// it showed (a little more, as the markers are gone).
    func testTheQuoteInsertedAboveAReformattedReplyHidesNothingOfIt() {
        let draftText = "**Note:** the clock in the tower stopped at noon"
        let draft = self.layout([self.thinking("Thinking..."), self.text(draftText, y: 30.0)])
        let final = self.layout([self.quoteFrame(height: 40.0), self.text(self.prompt), self.text("Note: the clock in the tower stopped at noon, the day the river froze.", y: 50.0)])
        let draftMap = draft.computeRevealCostMap()
        let finalMap = final.computeRevealCostMap()

        for shownCharacters in [12, 30, draftText.count] {
            let position = draftMap.revealedCount(forCharacterCount: shownCharacters, layout: draft)
            let carried = instantPageV2RevealedCount(carrying: position, from: draftMap, layout: draft, to: finalMap, layout: final)
            let shown = finalMap.revealedCharacterCount(revealedCount: carried, layout: final)
            XCTAssertGreaterThanOrEqual(shown, self.prompt.count + shownCharacters - 4, "\(shownCharacters) characters")
            XCTAssertLessThanOrEqual(shown, self.prompt.count + shownCharacters + 1, "\(shownCharacters) characters")
        }
    }

    /// The thinking block, which costs nothing to reveal, is dropped before the position: the reply shows what it did.
    func testDroppingTheThinkingBlockKeepsWhatTheReplyShowed() {
        let draft = self.layout([self.thinking("Thinking..."), self.text(self.draftReply, y: 30.0)])
        let final = self.layout([self.text(self.finalReply)])
        let draftMap = draft.computeRevealCostMap()
        let finalMap = final.computeRevealCostMap()

        for shownCharacters in [10, 25, self.draftReply.count] {
            let position = draftMap.revealedCount(forCharacterCount: shownCharacters, layout: draft)
            let carried = instantPageV2RevealedCount(carrying: position, from: draftMap, layout: draft, to: finalMap, layout: final)
            let shown = finalMap.revealedCharacterCount(revealedCount: carried, layout: final)
            XCTAssertGreaterThanOrEqual(shown, shownCharacters, "\(shownCharacters) characters")
            XCTAssertLessThanOrEqual(shown, shownCharacters + 1, "\(shownCharacters) characters")
        }
    }
}
