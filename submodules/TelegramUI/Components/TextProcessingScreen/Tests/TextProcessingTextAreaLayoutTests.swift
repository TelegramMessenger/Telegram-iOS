import XCTest
@testable import TextProcessingScreen

final class TextProcessingTextAreaLayoutTests: XCTestCase {
    private let rowWidth: CGFloat = 338.0
    private let emojifyWidth: CGFloat = 73.0
    private let copyButtonHeight: CGFloat = 24.0

    func testTitleLeavesRoomForTheEmojifyToggle() {
        let titleWidth = TextProcessingTextAreaLayout.titleWidth(rowWidth: self.rowWidth, emojifyWidth: self.emojifyWidth)
        let titleEnd = titleWidth + TextProcessingTextAreaLayout.titleArrowWidth
        let emojifyStart = self.rowWidth - self.emojifyWidth
        XCTAssertEqual(emojifyStart - titleEnd, TextProcessingTextAreaLayout.titleToEmojifySpacing)
    }

    func testTitleWithoutTheEmojifyToggleTakesTheRowLessItsArrow() {
        XCTAssertEqual(TextProcessingTextAreaLayout.titleWidth(rowWidth: self.rowWidth, emojifyWidth: nil), self.rowWidth - 10.0)
    }

    func testTitleWidthIsNeverNegative() {
        XCTAssertEqual(TextProcessingTextAreaLayout.titleWidth(rowWidth: 50.0, emojifyWidth: self.emojifyWidth), 0.0)
    }

    func testCopyButtonStaysBelowTheTitleRowForAnEmptyText() {
        // An empty result measures 0: the button, anchored to the text's bottom, would rise into the title row.
        let height = TextProcessingTextAreaLayout.textContainerHeight(textHeight: 0.0, copyButtonHeight: self.copyButtonHeight)
        let copyButtonMinY = height - self.copyButtonHeight - TextProcessingTextAreaLayout.copyButtonBottomInset
        XCTAssertGreaterThanOrEqual(copyButtonMinY, 0.0)
    }

    func testCopyButtonStaysBelowTheTitleRowForATextShorterThanTheButton() {
        let height = TextProcessingTextAreaLayout.textContainerHeight(textHeight: 12.0, copyButtonHeight: self.copyButtonHeight)
        XCTAssertEqual(height, self.copyButtonHeight + TextProcessingTextAreaLayout.copyButtonBottomInset)
    }

    func testTextTallerThanTheCopyButtonKeepsItsHeight() {
        XCTAssertEqual(TextProcessingTextAreaLayout.textContainerHeight(textHeight: 66.0, copyButtonHeight: self.copyButtonHeight), 66.0)
    }

    func testTextWithoutCopyButtonKeepsItsHeight() {
        XCTAssertEqual(TextProcessingTextAreaLayout.textContainerHeight(textHeight: 0.0, copyButtonHeight: nil), 0.0)
    }
}
