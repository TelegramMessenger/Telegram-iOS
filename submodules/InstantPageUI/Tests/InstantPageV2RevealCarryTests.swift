import XCTest
import UIKit
import TelegramCore
@testable import InstantPageUI

/// A streamed reply's page is laid out anew with each update, and the final message can be formatted or structured
/// differently from the drafts (bold that only closes at the end, lines that become a list or a quote). The reveal
/// position is a count of ink-width points, which means nothing across layouts; it is carried by the characters of
/// text it reveals (`instantPageV2RevealedCount(carrying:…)`), so nothing already shown is hidden again.
final class InstantPageV2RevealCarryTests: XCTestCase {
    private let width: CGFloat = 300.0

    private func text(_ string: String, bold: Set<String> = [], y: CGFloat = 0.0) -> InstantPageV2LaidOutItem {
        let regular = UIFont.systemFont(ofSize: 17.0)
        let heavy = UIFont.boldSystemFont(ofSize: 17.0)
        let attributed = NSMutableAttributedString(string: string, attributes: [.font: regular])
        for word in bold {
            let range = (string as NSString).range(of: word)
            if range.location != NSNotFound {
                attributed.addAttribute(.font, value: heavy, range: range)
            }
        }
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

    func testACharacterCountMapsToAPositionAndBack() {
        let layout = self.layout([
            self.text("Once upon a time there was a clock that did not tick."),
            self.media(y: 40.0),
            self.text("It only waited for someone to look up.", y: 170.0)
        ])
        let map = layout.computeRevealCostMap()
        let total = map.revealedCharacterCount(revealedCount: map.total, layout: layout)
        XCTAssertEqual(total, 53 + 38)
        for characters in [0, 1, 5, 20, 52, 53, 54, 70, total] {
            let position = map.revealedCount(forCharacterCount: characters, layout: layout)
            XCTAssertEqual(map.revealedCharacterCount(revealedCount: position, layout: layout), characters, "\(characters) characters")
        }
    }

    func testWithinOneLayoutThePositionStaysWhereItWas() {
        let layout = self.layout([
            self.text("Once upon a time there was a clock that did not tick."),
            self.text("It only waited for someone to look up.", y: 40.0)
        ])
        let map = layout.computeRevealCostMap()
        for position in stride(from: 0, through: map.total, by: 37) {
            XCTAssertEqual(instantPageV2RevealedCount(carrying: position, from: map, layout: layout, to: map, layout: layout), position, "at \(position)")
        }
    }

    func testFormattingThatArrivesWithTheFinalPageKeepsWhatWasShown() {
        // The drafts had the text plain; the final message makes two words bold, which are wider.
        let draft = self.layout([self.text("Here is a story about a clock and the rain that it remembered.")])
        let final = self.layout([self.text("Here is a story about a clock and the rain that it remembered.", bold: ["story", "clock"])])
        let draftMap = draft.computeRevealCostMap()
        let finalMap = final.computeRevealCostMap()
        XCTAssertGreaterThan(finalMap.total, draftMap.total, "precondition: the bold words cost more")
        // Past the bold words ("story" at 10, "clock" at 24), where they have moved the rest along.
        for characters in [30, 40, 50] {
            let draftPosition = draftMap.revealedCount(forCharacterCount: characters, layout: draft)
            let carried = instantPageV2RevealedCount(carrying: draftPosition, from: draftMap, layout: draft, to: finalMap, layout: final)
            // A space right after the last character has no ink and comes with it.
            let shown = finalMap.revealedCharacterCount(revealedCount: carried, layout: final)
            XCTAssertGreaterThanOrEqual(shown, characters, "\(characters) characters")
            XCTAssertLessThanOrEqual(shown, characters + 1, "\(characters) characters")
            // The raw position, the old behaviour, reveals fewer: what was shown is hidden again.
            XCTAssertLessThan(finalMap.revealedCharacterCount(revealedCount: draftPosition, layout: final), characters, "precondition at \(characters)")
        }
    }

    func testStructureThatArrivesWithTheFinalPageKeepsWhatWasShown() {
        // The drafts read the list as plain lines with their markers; the final page lays it out as a list, whose
        // markers are drawn, not text, and whose items are indented.
        let draft = self.layout([
            self.text("Things to remember:"),
            self.text("- the clock", y: 24.0),
            self.text("- the rain", y: 48.0),
            self.text("- the map", y: 72.0)
        ])
        let final = self.layout([
            self.text("Things to remember:"),
            self.text("the clock", y: 24.0),
            self.text("the rain", y: 48.0),
            self.text("the map", y: 72.0)
        ])
        let draftMap = draft.computeRevealCostMap()
        let finalMap = final.computeRevealCostMap()
        // Shown in the draft: the heading and the first two lines.
        let shown = draftMap.revealedCount(forCharacterCount: 19 + 11 + 10, layout: draft)
        let carried = instantPageV2RevealedCount(carrying: shown, from: draftMap, layout: draft, to: finalMap, layout: final)
        // Without the markers' four characters the final page reaches a little further, never less far: the
        // heading and both items stay shown.
        XCTAssertGreaterThanOrEqual(finalMap.revealedCharacterCount(revealedCount: carried, layout: final), 19 + 9 + 8)
    }
}
