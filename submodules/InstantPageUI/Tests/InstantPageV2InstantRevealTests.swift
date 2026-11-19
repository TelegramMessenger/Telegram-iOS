import XCTest
import UIKit
import TelegramCore
@testable import InstantPageUI

/// Items of a block from a `no_animate` group (`InstantPage.noAnimatePaths`) carry `revealsInstantly`: a streamed
/// reveal spends no time on them and shows them whole, unanimated, when the cursor reaches them. `layoutInstantPageV2`
/// needs `PresentationStrings`, which a test process cannot build, so the layout's marking (`layoutBlock`) is covered
/// by the build; the parse's paths are pinned in TelegramCore's `InstantPageGroupTests`.
final class InstantPageV2InstantRevealTests: XCTestCase {
    private let width: CGFloat = 300.0

    private func text(_ string: String, y: CGFloat) -> InstantPageV2LaidOutItem {
        let attributed = NSAttributedString(string: string, attributes: [.font: UIFont.systemFont(ofSize: 17.0)])
        let (item, _, size) = layoutTextItem(attributed, boundingWidth: self.width, offset: .zero, computeRevealCharacterRects: true)
        guard let item else {
            preconditionFailure("layoutTextItem produced no item")
        }
        return .text(InstantPageV2TextItem(frame: CGRect(origin: CGPoint(x: 0.0, y: y), size: size), textItem: item))
    }

    private func media(y: CGFloat) -> InstantPageV2LaidOutItem {
        return .mediaPlaceholder(InstantPageV2MediaPlaceholderItem(frame: CGRect(x: 0.0, y: y, width: self.width, height: 120.0), kind: .image, cornerRadius: 0.0))
    }

    private func layout(_ items: [InstantPageV2LaidOutItem]) -> InstantPageV2Layout {
        let height = items.map { $0.frame.maxY }.max() ?? 0.0
        return InstantPageV2Layout(contentSize: CGSize(width: self.width, height: height), items: items, detailsIndices: [])
    }

    func testTheFlagIsSetAndKeptThroughAnOffset() {
        let item = self.text("Already written.", y: 0.0)
        XCTAssertFalse(item.revealsInstantly)
        let marked = item.revealingInstantly()
        XCTAssertTrue(marked.revealsInstantly)
        XCTAssertTrue(marked.offsetBy(CGPoint(x: 0.0, y: 40.0)).revealsInstantly)
        XCTAssertTrue(self.media(y: 0.0).revealingInstantly().revealsInstantly)
    }

    /// The reveal spends no time on marked items, so what follows them is reached as if they were not there.
    func testMarkedItemsCostNothing() {
        let first = self.text("The question, as it was asked.", y: 0.0)
        let last = self.text("And the answer, written as it streams.", y: 200.0)
        let plain = self.layout([first, self.text("A table of results.", y: 40.0), self.media(y: 70.0), last])
        let marked = self.layout([first, self.text("A table of results.", y: 40.0).revealingInstantly(), self.media(y: 70.0).revealingInstantly(), last])
        let onlyAnimated = self.layout([first, last])
        XCTAssertLessThan(marked.computeRevealCostMap().total, plain.computeRevealCostMap().total)
        XCTAssertEqual(marked.computeRevealCostMap().total, onlyAnimated.computeRevealCostMap().total)
    }

    /// A marked item takes no room until the cursor reaches it, then its whole frame at once.
    func testAMarkedItemAppearsWholeWhenTheCursorReachesIt() {
        let first = self.text("The question, as it was asked.", y: 0.0)
        let instantMedia = self.media(y: 40.0).revealingInstantly()
        let layout = self.layout([first, instantMedia, self.text("And the answer.", y: 170.0)])
        let map = layout.computeRevealCostMap()
        // Where the cursor is once the first text is done: the marked item is reached there.
        let firstEnd = self.layout([first]).computeRevealCostMap().total
        XCTAssertGreaterThan(firstEnd, 0)
        XCTAssertLessThan(map.revealedItemsMaxY(revealedCount: firstEnd - 1, layout: layout), instantMedia.frame.minY)
        XCTAssertEqual(map.revealedItemsMaxY(revealedCount: firstEnd, layout: layout), instantMedia.frame.maxY)
    }

    /// A marked item at the top of the page is shown from the first frame.
    func testAMarkedItemAtTheTopIsShownAtOnce() {
        let instantText = self.text("Already written.", y: 0.0).revealingInstantly()
        let layout = self.layout([instantText, self.text("Being written.", y: 40.0)])
        XCTAssertEqual(layout.computeRevealCostMap().revealedItemsMaxY(revealedCount: 0, layout: layout), instantText.frame.maxY)
    }

    /// Marked text counts no characters for the carry between layouts, symmetrically, so a position still maps to the
    /// same characters and back.
    func testMarkedTextIsLeftOutOfTheCharacterCarry() {
        let layout = self.layout([
            self.text("Once upon a time there was a clock that did not tick.", y: 0.0),
            self.text("Already written.", y: 40.0).revealingInstantly(),
            self.text("It only waited for someone to look up.", y: 80.0)
        ])
        let map = layout.computeRevealCostMap()
        let total = map.revealedCharacterCount(revealedCount: map.total, layout: layout)
        XCTAssertEqual(total, 53 + 38)
        for characters in [0, 5, 52, 53, 54, 70, total] {
            let position = map.revealedCount(forCharacterCount: characters, layout: layout)
            XCTAssertEqual(map.revealedCharacterCount(revealedCount: position, layout: layout), characters, "\(characters) characters")
        }
    }

    /// The final message can mark a block the drafts streamed, or the reverse; the position carries either way and
    /// stays within the new layout.
    func testThePositionCarriesWhenABlockBecomesMarked() {
        let draft = self.layout([
            self.text("Once upon a time there was a clock that did not tick.", y: 0.0),
            self.text("It only waited for someone to look up.", y: 40.0)
        ])
        let final = self.layout([
            self.text("Once upon a time there was a clock that did not tick.", y: 0.0).revealingInstantly(),
            self.text("It only waited for someone to look up.", y: 40.0)
        ])
        let draftMap = draft.computeRevealCostMap()
        let finalMap = final.computeRevealCostMap()
        for position in stride(from: 0, through: draftMap.total, by: 41) {
            let carried = instantPageV2RevealedCount(carrying: position, from: draftMap, layout: draft, to: finalMap, layout: final)
            XCTAssertGreaterThanOrEqual(carried, 0)
            XCTAssertLessThanOrEqual(carried, finalMap.total)
            let back = instantPageV2RevealedCount(carrying: carried, from: finalMap, layout: final, to: draftMap, layout: draft)
            XCTAssertLessThanOrEqual(back, draftMap.total)
        }
    }
}
