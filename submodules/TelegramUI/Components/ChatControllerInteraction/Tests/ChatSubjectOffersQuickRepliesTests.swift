import XCTest
import AccountContext
@testable import ChatControllerInteraction

final class ChatSubjectOffersQuickRepliesTests: XCTestCase {
    // A quick reply is sent at once, so the scheduled messages of a chat must not offer one (#259, bugs.telegram.org c/67961).
    func testScheduledMessagesOfferNoQuickReplies() {
        XCTAssertFalse(chatSubjectOffersQuickReplies(.scheduledMessages))
    }

    // The chat itself keeps offering them, whether opened plainly or at a message.
    func testTheChatItselfOffersQuickReplies() {
        XCTAssertTrue(chatSubjectOffersQuickReplies(nil))
        XCTAssertTrue(chatSubjectOffersQuickReplies(.message(id: .timestamp(0), highlight: nil, timecode: nil, setupReply: false)))
    }
}
