import CoreGraphics
import XCTest
@testable import ProfileModel

final class ProfileNameLinesTests: XCTestCase {
    /// 10 pt per character, spaces included.
    private func measure(_ text: String) -> CGFloat {
        return CGFloat(text.count) * 10.0
    }

    private func texts(_ title: String, maxWidth: CGFloat = 100.0, badgeRoom: CGFloat = 0.0) -> [String] {
        return ProfileNameLines.make(title: title, maxWidth: maxWidth, badgeRoom: badgeRoom, measure: self.measure).lines.map { $0.text }
    }

    func test_fits_oneLine() {
        let lines = ProfileNameLines.make(title: "Peter Isaac", maxWidth: 200.0, badgeRoom: 36.0, measure: self.measure)
        XCTAssertEqual(lines.lines, [ProfileNameLines.Line(text: "Peter Isaac", width: 110.0)])
    }

    func test_tooWide_greedyTwoLines() {
        // "aaaa bbbb cccc" is 140: line 1 takes words while they fit in 100.
        XCTAssertEqual(texts("aaaa bbbb cccc"), ["aaaa bbbb", "cccc"])
    }

    func test_fitsWithoutBadge_butNotWith_lastWordMovesDown() {
        // 90 pt fits 100 alone, not with a 30 pt badge room.
        XCTAssertEqual(texts("aaaa bbbb", badgeRoom: 30.0), ["aaaa", "bbbb"])
    }

    func test_singleLongWord_staysOnOneOverflowingLine() {
        let lines = ProfileNameLines.make(title: "abcdefghijklmnop", maxWidth: 100.0, badgeRoom: 0.0, measure: self.measure)
        XCTAssertEqual(lines.lines, [ProfileNameLines.Line(text: "abcdefghijklmnop", width: 160.0)])
    }

    func test_longFirstWord_takesLineOneAlone() {
        XCTAssertEqual(texts("abcdefghijklmnop qq"), ["abcdefghijklmnop", "qq"])
    }

    func test_neverMoreThanTwoLines_restGoesOnLineTwo() {
        XCTAssertEqual(texts("aaaa bbbb cccc dddd eeee ffff"), ["aaaa bbbb", "cccc dddd eeee ffff"])
    }
}
