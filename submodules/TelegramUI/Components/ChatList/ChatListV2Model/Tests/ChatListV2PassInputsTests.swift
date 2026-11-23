import XCTest
@testable import ChatListV2Model

/// The header's recording is made again only when what its pass draws changed (`ChatListV2PassInputs`): on a busy
/// account the chat list's data re-renders the screen several times a second, and a flight toward the top re-recorded
/// the whole header at each update, 9-14 times (the cost of a fling's header, 2026-11-21).
final class ChatListV2PassInputsTests: XCTestCase {
    func testTheFirstInputsAreAChange() {
        var inputs = ChatListV2PassInputs<Int>()
        XCTAssertTrue(inputs.update(1))
    }

    func testEqualInputsAreNoChange() {
        var inputs = ChatListV2PassInputs<Int>()
        let _ = inputs.update(1)
        XCTAssertFalse(inputs.update(1))
        XCTAssertFalse(inputs.update(1))
    }

    func testDifferentInputsAreAChangeOnce() {
        var inputs = ChatListV2PassInputs<Int>()
        let _ = inputs.update(1)
        XCTAssertTrue(inputs.update(2))
        XCTAssertFalse(inputs.update(2))
        XCTAssertTrue(inputs.update(1))
    }
}
