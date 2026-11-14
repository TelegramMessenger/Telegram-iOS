import CoreGraphics
import XCTest
@testable import ProfileModel

/// Where a one-line `UILabel` draws its baseline in its box, which `ProfileTintText` (TextNode text) reproduces. The cases
/// were measured on the iOS 27 simulator at 3x (2026-11-14): a label showing "H" in the system font, rendered, its bottom
/// ink row read; each pairs the font's `ascender` and `lineHeight` with the box's height and the baseline's pixel row.
final class ProfileLabelBaselineTests: XCTestCase {
    private struct Case {
        let size: CGFloat
        let box: CGFloat
        let ascender: CGFloat
        let lineHeight: CGFloat
        let baselinePixel: Int
    }

    private let cases: [Case] = [
        Case(size: 17.0, box: 22.0, ascender: 16.1865, lineHeight: 20.2871, baselinePixel: 52),
        Case(size: 28.0, box: 34.0, ascender: 26.6602, lineHeight: 33.4141, baselinePixel: 81),
        Case(size: 12.0, box: 15.0, ascender: 11.4258, lineHeight: 14.3203, baselinePixel: 35),
        Case(size: 11.0, box: 14.0, ascender: 10.4736, lineHeight: 13.1270, baselinePixel: 32),
        Case(size: 15.0, box: 18.0, ascender: 14.2822, lineHeight: 17.9004, baselinePixel: 43),
        Case(size: 15.0, box: 20.0, ascender: 14.2822, lineHeight: 17.9004, baselinePixel: 46),
        Case(size: 16.0, box: 20.0, ascender: 15.2344, lineHeight: 19.0938, baselinePixel: 47),
        Case(size: 17.0, box: 21.0, ascender: 16.1865, lineHeight: 20.2871, baselinePixel: 50),
        Case(size: 17.0, box: 24.0, ascender: 16.1865, lineHeight: 20.2871, baselinePixel: 55),
        Case(size: 13.0, box: 16.0, ascender: 12.3779, lineHeight: 15.5137, baselinePixel: 38),
        Case(size: 14.0, box: 17.0, ascender: 13.3301, lineHeight: 16.7070, baselinePixel: 40),
        Case(size: 17.0, box: 61.0 / 3.0, ascender: 16.1865, lineHeight: 20.2871, baselinePixel: 49),
        Case(size: 12.0, box: 43.0 / 3.0, ascender: 11.4258, lineHeight: 14.3203, baselinePixel: 34),
        Case(size: 20.0, box: 24.0, ascender: 19.0430, lineHeight: 23.8672, baselinePixel: 57)
    ]

    func testTheBaselineIsWhereALabelDrawsIt() {
        for item in self.cases {
            let baseline = profileLabelBaseline(boxHeight: item.box, ascender: item.ascender, lineHeight: item.lineHeight, scale: 3.0)
            XCTAssertEqual(baseline * 3.0, CGFloat(item.baselinePixel), accuracy: 0.001, "\(item.size) pt in \(item.box) pt")
        }
    }
}
