import XCTest
import UIKit
import TelegramCore
@testable import InstantPageUI

/// A details block's title is a text view inside `InstantPageV2DetailsView`, not a top-level item,
/// and the page hosts the inline emoji and images of exactly the text views
/// `inlineAttachmentHostTextView(of:)` names. The title was missing from it, so a custom emoji in
/// a details title never got a layer and was not drawn at all (#197).
final class InstantPageV2DetailsTitleEmojiTests: XCTestCase {
    private let theme = InstantPageTheme.chatMessageGeometryTheme()

    private func makeTitle() -> NSAttributedString {
        let font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
        let title = NSMutableAttributedString(string: "Spoiler ", attributes: [.font: font, .foregroundColor: UIColor.black])
        title.append(makeBodyTextEmojiPlaceholder(font: font, fileId: 5368324170671202286))
        return title
    }

    private func render(isExpanded: Bool) throws -> (InstantPageV2View, InstantPageV2DetailsView) {
        let (titleItem, _, _) = layoutTextItem(self.makeTitle(), boundingWidth: 280.0, offset: CGPoint())
        let titleTextItem = try XCTUnwrap(titleItem)
        XCTAssertEqual(titleTextItem.lines.flatMap(\.emojiItems).count, 1, "the title layout must carry the emoji")

        let details = InstantPageV2LaidOutItem.details(InstantPageV2DetailsItem(
            frame: CGRect(x: 0.0, y: 0.0, width: 320.0, height: 44.0),
            index: 0,
            sideInset: 17.0,
            titleTextItem: titleTextItem,
            titleFrame: CGRect(x: 0.0, y: 0.0, width: 320.0, height: 44.0),
            separatorColor: .clear,
            isExpanded: isExpanded,
            innerLayout: isExpanded ? InstantPageV2Layout(contentSize: .zero, items: [], detailsIndices: []) : nil,
            defaultExpanded: isExpanded,
            rtl: false
        ))
        let pageView = InstantPageV2View(renderContext: nil)
        pageView.update(
            layout: InstantPageV2Layout(contentSize: CGSize(width: 320.0, height: 44.0), items: [details], detailsIndices: [0]),
            theme: self.theme,
            animation: .None
        )
        let detailsView = try XCTUnwrap(pageView.itemViews.compactMap { $0 as? InstantPageV2DetailsView }.first)
        return (pageView, detailsView)
    }

    func testTheCollapsedTitleHostsInlineAttachments() throws {
        let (_, detailsView) = try self.render(isExpanded: false)
        XCTAssertTrue(InstantPageV2View.inlineAttachmentHostTextView(of: detailsView) === detailsView.titleTextView)
    }

    func testTheExpandedTitleHostsInlineAttachments() throws {
        let (_, detailsView) = try self.render(isExpanded: true)
        XCTAssertTrue(InstantPageV2View.inlineAttachmentHostTextView(of: detailsView) === detailsView.titleTextView)
    }
}
