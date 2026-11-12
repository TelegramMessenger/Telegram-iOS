import XCTest
@testable import TextProcessingScreen

final class TextProcessingTextAreaLayoutTests: XCTestCase {
    private let rowWidth: CGFloat = 338.0
    private let emojifyWidth: CGFloat = 73.0
    // As measured on the simulator: the title and the Emojify toggle are 16pt tall (13pt semibold, a 16pt check), one
    // line of the 17pt text is 23pt. The floor for a 24pt button is 19pt, so one line clears it by only 4pt: a larger
    // `copyButtonMinimumSpacingBelowTitleRow` would make every one-line result taller.
    private let titleRowHeight: CGFloat = 16.0
    private let oneLineTextHeight: CGFloat = 23.0
    private let copyButtonHeight: CGFloat = 24.0

    /// The copy button's top, relative to the title row's top, for a text container of `textContainerHeight`.
    private func copyButtonMinY(textContainerHeight: CGFloat) -> CGFloat {
        return TextProcessingTextAreaLayout.copyButtonMinY(textContainerMaxY: TextProcessingTextAreaLayout.titleRowAdvance + textContainerHeight, copyButtonHeight: self.copyButtonHeight)
    }

    private func textContainerHeight(textHeight: CGFloat) -> CGFloat {
        return TextProcessingTextAreaLayout.textContainerHeight(textHeight: textHeight, copyButtonHeight: self.copyButtonHeight, titleRowHeight: self.titleRowHeight)
    }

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
        // An empty result measures 0: the button, anchored to the text's bottom, would rise over the Emojify toggle.
        let minY = self.copyButtonMinY(textContainerHeight: self.textContainerHeight(textHeight: 0.0))
        XCTAssertEqual(minY, self.titleRowHeight + TextProcessingTextAreaLayout.copyButtonMinimumSpacingBelowTitleRow)
    }

    func testOneLineTextKeepsItsHeight() {
        // One line already keeps the button below the row: its layout must not change.
        XCTAssertEqual(self.textContainerHeight(textHeight: self.oneLineTextHeight), self.oneLineTextHeight)
        XCTAssertGreaterThan(self.copyButtonMinY(textContainerHeight: self.oneLineTextHeight), self.titleRowHeight)
    }

    func testTextTallerThanTheCopyButtonKeepsItsHeight() {
        XCTAssertEqual(self.textContainerHeight(textHeight: 66.0), 66.0)
    }

    func testTextWithoutCopyButtonKeepsItsHeight() {
        XCTAssertEqual(TextProcessingTextAreaLayout.textContainerHeight(textHeight: 0.0, copyButtonHeight: nil, titleRowHeight: self.titleRowHeight), 0.0)
    }
}
