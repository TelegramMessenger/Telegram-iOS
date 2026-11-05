import XCTest
import UIKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ContextUI
@testable import InstantPageUI

/// The article viewer selects a range across all of the page's text, not one text item at a time: the page's
/// selectable text is gathered, in reading order and at the place each item is drawn, into one
/// `InstantPageMultiTextAdapter` that the shared `TextSelectionNode` drives.
final class InstantPageSelectableTextTests: XCTestCase {
    private func textItem(_ string: String, frame: CGRect) -> InstantPageTextItem {
        let attributed = NSAttributedString(string: string, attributes: [.font: UIFont.systemFont(ofSize: 17.0), .foregroundColor: UIColor.black])
        let (item, _, _) = layoutTextItemWithString(attributed, boundingWidth: frame.width, offset: frame.origin)
        return item!
    }

    func testTopLevelTextKeepsReadingOrderAtItsEffectiveOrigin() {
        let first = self.textItem("First paragraph", frame: CGRect(x: 17.0, y: 10.0, width: 300.0, height: 0.0))
        let second = self.textItem("Second paragraph", frame: CGRect(x: 17.0, y: 60.0, width: 300.0, height: 0.0))
        // A collapsed details block above the second paragraph moves it up; the page reports where it is now.
        let shifted: [ObjectIdentifier: CGFloat] = [ObjectIdentifier(second): -20.0]

        let entries = instantPageSelectableTextEntries(
            items: [first, second],
            effectiveFrame: { item in
                var frame = item.frame
                if let item = item as? InstantPageTextItem, let dy = shifted[ObjectIdentifier(item)] {
                    frame.origin.y += dy
                }
                return frame
            },
            scrollableContentOffset: { _ in CGPoint() },
            detailsNode: { _ in nil }
        )

        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries[0].item === first)
        XCTAssertEqual(entries[0].frameOrigin, CGPoint(x: 17.0, y: 10.0))
        XCTAssertTrue(entries[1].item === second)
        XCTAssertEqual(entries[1].frameOrigin, CGPoint(x: 17.0, y: 40.0))
    }

    func testUnselectableAndEmptyTextIsSkipped() {
        let marker = self.textItem("1.", frame: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 0.0))
        marker.selectable = false
        let empty = InstantPageTextItem(frame: CGRect(x: 0.0, y: 20.0, width: 300.0, height: 0.0), attributedString: NSAttributedString(), alignment: .natural, opaqueBackground: false, lines: [])
        let body = self.textItem("Body", frame: CGRect(x: 0.0, y: 40.0, width: 300.0, height: 0.0))

        let entries = instantPageSelectableTextEntries(items: [marker, empty, body], effectiveFrame: { $0.frame }, scrollableContentOffset: { _ in CGPoint() }, detailsNode: { _ in nil })

        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(entries[0].item === body)
    }

    func testScrollableTextFollowsItsHorizontalScroll() {
        let inner = self.textItem("A wide table cell", frame: CGRect(x: 5.0, y: 3.0, width: 300.0, height: 0.0))
        let scrollable = FakeScrollableItem(frame: CGRect(x: 0.0, y: 100.0, width: 375.0, height: 40.0), horizontalInset: 17.0, textItems: [inner])

        let entries = instantPageSelectableTextEntries(items: [scrollable], effectiveFrame: { $0.frame }, scrollableContentOffset: { _ in CGPoint(x: 30.0, y: 0.0) }, detailsNode: { _ in nil })

        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(entries[0].item === inner)
        // Drawn at the scroll node's origin + the content's horizontal inset + the item's own origin, minus the scroll.
        XCTAssertEqual(entries[0].frameOrigin, CGPoint(x: 0.0 + 17.0 + 5.0 - 30.0, y: 100.0 + 3.0))
    }

    func testCopiedTextSeparatesParagraphs() {
        let first = self.textItem("Hello world", frame: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 0.0))
        let second = self.textItem("Second one", frame: CGRect(x: 0.0, y: 100.0, width: 300.0, height: 0.0))
        let entries = instantPageSelectableTextEntries(items: [first, second], effectiveFrame: { $0.frame }, scrollableContentOffset: { _ in CGPoint() }, detailsNode: { _ in nil })
        let adapter = InstantPageMultiTextAdapter(entries: entries)

        // "world" through "Second": a selection that starts inside one paragraph and ends inside the next.
        let text = adapter.currentText!.string as NSString
        XCTAssertEqual(text.substring(with: NSRange(location: 6, length: 13)), "world\n\nSecond")

        // A point on the second paragraph resolves into the second paragraph's part of the combined text.
        let point = CGPoint(x: second.lines[0].frame.minX + 2.0, y: 100.0 + second.lines[0].frame.midY)
        XCTAssertEqual(adapter.attributesAtPoint(point, orNearest: false)?.0, 13)
    }
}

private final class FakeScrollableItem: InstantPageScrollableItem {
    var frame: CGRect
    let horizontalInset: CGFloat
    let textItems: [InstantPageTextItem]
    let wantsNode: Bool = true
    let medias: [InstantPageMedia] = []
    let separatesTiles: Bool = false
    let isRTL: Bool = false

    var contentSize: CGSize {
        return self.frame.size
    }

    init(frame: CGRect, horizontalInset: CGFloat, textItems: [InstantPageTextItem]) {
        self.frame = frame
        self.horizontalInset = horizontalInset
        self.textItems = textItems
    }

    func textItemAtLocation(_ location: CGPoint) -> (InstantPageTextItem, CGPoint)? {
        return nil
    }

    func selectableTextItems() -> [(item: InstantPageTextItem, origin: CGPoint)] {
        return self.textItems.map { (item: $0, origin: CGPoint(x: self.horizontalInset + $0.frame.minX, y: $0.frame.minY)) }
    }

    func matchesAnchor(_ anchor: String) -> Bool {
        return false
    }

    func drawInTile(context: CGContext) {
    }

    func node(context: AccountContext, strings: PresentationStrings, nameDisplayOrder: PresentationPersonNameOrder, theme: InstantPageTheme, sourceLocation: InstantPageSourceLocation, openMedia: @escaping (InstantPageMedia) -> Void, longPressMedia: @escaping (InstantPageMedia) -> Void, activatePinchPreview: ((PinchSourceContainerNode) -> Void)?, pinchPreviewFinished: ((InstantPageNode) -> Void)?, openPeer: @escaping (EnginePeer) -> Void, openUrl: @escaping (InstantPageUrlItem) -> Void, updateWebEmbedHeight: @escaping (CGFloat) -> Void, updateDetailsExpanded: @escaping (Bool) -> Void, currentExpandedDetails: [Int : Bool]?, getPreloadedResource: @escaping (String) -> Data?) -> InstantPageNode? {
        return nil
    }

    func matchesNode(_ node: InstantPageNode) -> Bool {
        return false
    }

    func linkSelectionRects(at point: CGPoint) -> [CGRect] {
        return []
    }

    func distanceThresholdGroup() -> Int? {
        return nil
    }

    func distanceThresholdWithGroupCount(_ count: Int) -> CGFloat {
        return 0.0
    }
}
