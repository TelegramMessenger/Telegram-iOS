import XCTest
@testable import ChatListV2Model

/// The stories strip's order while stories are viewed (`ChatListControllerImpl.fixedStorySubscriptionOrder`): the peers
/// keep their places, new ones go after them, gone ones leave.
final class ChatListV2StoryOrderTests: XCTestCase {
    func test_notFixed_theServersOrder() {
        XCTAssertEqual(chatListV2OrderedStoryPeers(raw: [3, 1, 2], fixed: [1, 2, 3], keepsFixedOrder: false), [3, 1, 2])
    }

    func test_fixed_peersKeepTheirPlaces() {
        XCTAssertEqual(chatListV2OrderedStoryPeers(raw: [3, 1, 2], fixed: [1, 2, 3], keepsFixedOrder: true), [1, 2, 3])
    }

    func test_fixed_newPeersGoAfterInTheServersOrder() {
        XCTAssertEqual(chatListV2OrderedStoryPeers(raw: [5, 3, 1, 4, 2], fixed: [1, 2, 3], keepsFixedOrder: true), [1, 2, 3, 5, 4])
    }

    func test_fixed_gonePeersLeave() {
        XCTAssertEqual(chatListV2OrderedStoryPeers(raw: [3, 1], fixed: [1, 2, 3], keepsFixedOrder: true), [1, 3])
    }
}
