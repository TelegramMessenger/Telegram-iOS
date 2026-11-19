import XCTest
import CoreGraphics
@testable import ChatListV2Model

/// The list's scroll indicator (`ListViewImpl`'s, ListView.swift:4594-4712): estimated from the visible rows' indices with
/// 44 pt per row.
final class ChatListV2ScrollIndicatorTests: XCTestCase {
    private let size = CGSize(width: 402.0, height: 874.0)
    private let insets = ChatListV2EdgeInsets(top: 150.0, bottom: 83.0)

    private func frame(top: (Int, CGFloat, CGFloat), bottom: (Int, CGFloat, CGFloat), count: Int, followsOverscroll: Bool = true) -> CGRect? {
        return chatListV2ScrollIndicatorFrame(
            size: self.size,
            insets: self.insets,
            indicatorInsets: self.insets,
            sideInset: 0.0,
            topItem: ChatListV2ScrollIndicatorItem(index: top.0, offset: top.1, height: top.2),
            bottomItem: ChatListV2ScrollIndicatorItem(index: bottom.0, offset: bottom.1, height: bottom.2),
            itemCount: count,
            followsOverscroll: followsOverscroll
        )
    }

    /// At the top: the indicator starts at the indicator insets' top plus 3 pt, 3 pt wide at the right edge.
    func test_atTheTop_startsBelowTheTopInset() throws {
        let frame = try XCTUnwrap(self.frame(top: (0, 150.0, 76.0), bottom: (8, 834.0, 76.0), count: 200))
        XCTAssertEqual(frame.minX, 402.0 - 3.0 - 3.0, accuracy: 0.01)
        XCTAssertEqual(frame.width, 3.0)
        XCTAssertEqual(frame.minY, 150.0 + 3.0, accuracy: 1.0)
    }

    /// Further down, further down (the estimate's progress).
    func test_furtherDown_movesDown() throws {
        let top = try XCTUnwrap(self.frame(top: (0, 150.0, 76.0), bottom: (8, 834.0, 76.0), count: 200))
        let middle = try XCTUnwrap(self.frame(top: (100, 150.0, 76.0), bottom: (108, 834.0, 76.0), count: 200))
        XCTAssertGreaterThan(middle.minY, top.minY + 100.0)
    }

    /// A list that fits shows none.
    func test_aListThatFits_hasNone() {
        XCTAssertNil(self.frame(top: (0, 150.0, 76.0), bottom: (2, 378.0, 76.0), count: 3))
    }

    /// The height is the visible share of the estimated content, at least 12 pt.
    func test_heightIsTheVisibleShare() throws {
        let frame = try XCTUnwrap(self.frame(top: (100, 150.0, 76.0), bottom: (108, 834.0, 76.0), count: 1000))
        // floor((874 - 233 - 6) * (874 - 233) / (1000 * 44)) = floor(635 * 641 / 44000) = 9 → 12
        XCTAssertEqual(frame.height, 12.0, accuracy: 0.01)
    }
}
