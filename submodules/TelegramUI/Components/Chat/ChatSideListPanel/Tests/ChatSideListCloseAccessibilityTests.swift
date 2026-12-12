import XCTest
@testable import ChatSideListPanel

final class ChatSideListCloseAccessibilityTests: XCTestCase {
    func testActivationInvokesCloseAction() {
        let node = ChatSideListCloseAccessibilityNode()
        var didActivate = false
        node.activate = {
            didActivate = true
            return true
        }

        XCTAssertTrue(node.accessibilityActivate())
        XCTAssertTrue(didActivate)
    }

    func testActivationWithoutActionReturnsFalse() {
        let node = ChatSideListCloseAccessibilityNode()

        XCTAssertFalse(node.accessibilityActivate())
    }
}
