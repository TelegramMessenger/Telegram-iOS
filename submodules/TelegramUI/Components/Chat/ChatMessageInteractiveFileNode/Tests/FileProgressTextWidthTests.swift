import XCTest
import UIKit
@testable import ChatMessageInteractiveFileNode

// A file with a preview in a bubble, at the default text size: the preview is (-1, -7, 74, 74), the text column starts at
// 86pt, a name line is 20pt and the size line 16pt, centred in 64pt. The date's line is 14pt and, trailing the preview,
// rides up to end at the preview's bottom (67), right-aligned in the bubble.
private func descriptionFrame(titleLines: Int) -> CGRect {
    let titleHeight = 20.0 * CGFloat(titleLines)
    let titleY = floor((64.0 - (titleHeight - 1.0 + 16.0)) / 2.0)
    return CGRect(x: 86.0, y: titleY + titleHeight - 1.0, width: 40.0, height: 16.0)
}

private let trailingDate = CGRect(x: 200.0, y: 53.0, width: 60.0, height: 14.0)

final class FileProgressTextWidthTests: XCTestCase {
    // #381: a name on two lines brings the size line (y 43..59) down into the date's line (53..67). The progress text
    // ends 2pt before the date, so "5,2 MB / 5,8 MB" gives way to "5,2 MB" rather than run under it.
    func testTwoLineNameStopsTheProgressBeforeTheDate() {
        let frame = descriptionFrame(titleLines: 2)
        XCTAssertEqual(frame, CGRect(x: 86.0, y: 43.0, width: 40.0, height: 16.0))
        XCTAssertEqual(chatMessageFileProgressTextMaxWidth(descriptionFrame: frame, dateFrame: trailingDate, dateTrailsContent: true), 200.0 - 2.0 - 86.0)
    }

    // A one-line name's size line (y 33..49) ends above the date's line: no limit, as before.
    func testOneLineNameLeavesTheProgressAlone() {
        XCTAssertNil(chatMessageFileProgressTextMaxWidth(descriptionFrame: descriptionFrame(titleLines: 1), dateFrame: trailingDate, dateTrailsContent: true))
    }

    // A size line ending where the date's line begins, or a date below it (on a line of its own under the preview, or
    // after reaction buttons, below the node's top), leaves it alone too.
    func testDateBelowTheSizeLineLeavesTheProgressAlone() {
        let frame = descriptionFrame(titleLines: 2)
        XCTAssertNil(chatMessageFileProgressTextMaxWidth(descriptionFrame: frame, dateFrame: trailingDate.offsetBy(dx: 0.0, dy: frame.maxY - trailingDate.minY), dateTrailsContent: true))
        XCTAssertNil(chatMessageFileProgressTextMaxWidth(descriptionFrame: frame, dateFrame: CGRect(x: 180.0, y: 74.0, width: 60.0, height: 14.0), dateTrailsContent: true))
    }

    // At the largest text sizes a date on a line of its own (a voice message's, a file's without a preview) overlaps the
    // size line's frame by its padding, 1-4pt, while its text is below the line's: no limit, or a voice message's
    // duration was cut to "…".
    func testDateOnItsOwnLineLeavesTheProgressAlone() {
        let duration = CGRect(x: 60.0, y: 22.0, width: 40.0, height: 20.0)
        let date = CGRect(x: 68.0, y: 39.0, width: 93.0, height: 17.0)
        XCTAssertNil(chatMessageFileProgressTextMaxWidth(descriptionFrame: duration, dateFrame: date, dateTrailsContent: false))
        XCTAssertNil(chatMessageFileProgressTextMaxWidth(descriptionFrame: descriptionFrame(titleLines: 2), dateFrame: trailingDate, dateTrailsContent: false))
    }

    // The date's limit applies to the full progress text only: the compact form and the countdown keep the name's width,
    // so a limit narrower than "5,2 MB" never cuts it to "5,2…".
    func testTheDateLimitNeverCutsTheCompactForm() {
        let tight = chatMessageFileProgressTextWidths(statusWidth: 180.0, dateLimit: 35.0)
        XCTAssertEqual(tight.full, 35.0)
        XCTAssertEqual(tight.compact, 180.0)
        let wide = chatMessageFileProgressTextWidths(statusWidth: 120.0, dateLimit: 160.0)
        XCTAssertEqual(wide.full, 120.0)
        XCTAssertEqual(wide.compact, 120.0)
        let none = chatMessageFileProgressTextWidths(statusWidth: 120.0, dateLimit: nil)
        XCTAssertEqual(none.full, 120.0)
        XCTAssertEqual(none.compact, 120.0)
    }

    // No date (a file without a status, an attached content block) or a date not laid out yet: no limit.
    func testNoDateLeavesTheProgressAlone() {
        let frame = descriptionFrame(titleLines: 2)
        XCTAssertNil(chatMessageFileProgressTextMaxWidth(descriptionFrame: frame, dateFrame: nil, dateTrailsContent: true))
        XCTAssertNil(chatMessageFileProgressTextMaxWidth(descriptionFrame: frame, dateFrame: .zero, dateTrailsContent: true))
    }

    // A date starting at or before the size line is no date the line runs into (it is above or below it in every layout
    // that has one); and the limit is never negative.
    func testDateLeftOfTheSizeLineAndTightBubbles() {
        let frame = descriptionFrame(titleLines: 2)
        XCTAssertNil(chatMessageFileProgressTextMaxWidth(descriptionFrame: frame, dateFrame: CGRect(x: 86.0, y: 53.0, width: 60.0, height: 14.0), dateTrailsContent: true))
        XCTAssertEqual(chatMessageFileProgressTextMaxWidth(descriptionFrame: frame, dateFrame: CGRect(x: 87.0, y: 53.0, width: 60.0, height: 14.0), dateTrailsContent: true), 0.0)
    }
}
