import XCTest
import UIKit
import TelegramUIPreferences
@testable import SettingsUI

/// The Text Size screen's previews: two pages on every width, chat history then chat list, the slider editing the
/// visible page's size. On iPad they used to sit side by side, which left the chat list's size unreachable (#314).
final class TextSizeSelectionPagesTests: XCTestCase {
    private func assertPages(_ previews: TextSizeSelectionPreviewLayout, width: CGFloat, height: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(previews.chatFrame, CGRect(x: 0.0, y: 0.0, width: width, height: height), file: file, line: line)
        XCTAssertEqual(previews.chatListFrame, CGRect(x: width, y: 0.0, width: width, height: height), file: file, line: line)
        XCTAssertEqual(previews.contentSize, CGSize(width: width * 2.0, height: height), file: file, line: line)
    }

    func testThePreviewsArePagesAtEveryWidth() {
        // The layout takes only the size, so no width class can split the previews; the controller has no width-class
        // branch of its own either. An iPhone, then a form sheet on a regular-width iPad.
        self.assertPages(TextSizeSelectionPreviewLayout(size: CGSize(width: 402.0, height: 874.0)), width: 402.0, height: 874.0)
        self.assertPages(TextSizeSelectionPreviewLayout(size: CGSize(width: 704.0, height: 940.0)), width: 704.0, height: 940.0)
    }

    func testTheVisiblePageIsTheOneTheSliderEdits() {
        XCTAssertEqual(TextSizeSelectionPage(contentOffsetX: 0.0, pageWidth: 704.0), .chat)
        XCTAssertEqual(TextSizeSelectionPage(contentOffsetX: 351.0, pageWidth: 704.0), .chat)
        XCTAssertEqual(TextSizeSelectionPage(contentOffsetX: 353.0, pageWidth: 704.0), .list)
        XCTAssertEqual(TextSizeSelectionPage(contentOffsetX: 704.0, pageWidth: 704.0), .list)
        // Before the first layout.
        XCTAssertEqual(TextSizeSelectionPage(contentOffsetX: 0.0, pageWidth: 0.0), .chat)
    }

    func testEachPageHasItsRestingOffset() {
        // Where layout puts the pager back after the sheet resizes on an iPad (rotation, split view), so the page being
        // edited stays on screen and is still the one read back from the offset.
        let previews = TextSizeSelectionPreviewLayout(size: CGSize(width: 820.0, height: 700.0))
        XCTAssertEqual(previews.contentOffsetX(showing: .chat), 0.0)
        XCTAssertEqual(previews.contentOffsetX(showing: .list), 820.0)
        XCTAssertEqual(TextSizeSelectionPage(contentOffsetX: previews.contentOffsetX(showing: .list), pageWidth: 820.0), .list)
    }

    func testEachPageEditsItsOwnSize() {
        var settings = PresentationThemeSettings.defaultSettings
        settings.fontSize = .regular
        settings.listsFontSize = .regular

        TextSizeSelectionPage.chat.setFontSize(.large, in: &settings)
        XCTAssertEqual(settings.fontSize, .large)
        XCTAssertEqual(settings.listsFontSize, .regular)
        XCTAssertEqual(TextSizeSelectionPage.chat.fontSize(in: settings), .large)

        TextSizeSelectionPage.list.setFontSize(.small, in: &settings)
        XCTAssertEqual(settings.fontSize, .large)
        XCTAssertEqual(settings.listsFontSize, .small)
        XCTAssertEqual(TextSizeSelectionPage.list.fontSize(in: settings), .small)
    }
}
