import XCTest
import Postbox
import TelegramCore
import ChatMessageItemCommon

/// A group message shows its reply count beside the time. A scheduled message has none, whatever reply info it
/// carries: Scheduled Messages showed a group's first scheduled message with "229K".
final class ChatMessageDateReplyCountTests: XCTestCase {
    private let group = makeGroupChannel(id: 10)
    private let author = makeUser(id: 1)
    private let replies = ReplyThreadMessageAttribute(count: 229_000, latestUsers: [], commentsPeerId: nil, maxMessageId: nil, maxReadMessageId: nil)

    func testGroupMessageShowsItsReplyCount() {
        let message = makeMessage(peer: self.group, author: self.author, attributes: [self.replies])
        XCTAssertEqual(chatMessageDateReplyCount(message: message, attribute: self.replies), 229_000)
    }

    func testBroadcastPostShowsNoReplyCount() {
        let channel = makeBroadcastChannel(id: 11, messagesShouldHaveProfiles: false)
        let message = makeMessage(peer: channel, author: nil, attributes: [self.replies])
        XCTAssertEqual(chatMessageDateReplyCount(message: message, attribute: self.replies), 0)
    }

    func testScheduledMessageShowsNoReplyCount() {
        for namespace in [Namespaces.Message.ScheduledCloud, Namespaces.Message.ScheduledLocal] {
            let message = makeMessage(namespace: namespace, peer: self.group, author: self.author, isOutgoing: true, attributes: [self.replies])
            XCTAssertEqual(chatMessageDateReplyCount(message: message, attribute: self.replies), 0, "namespace \(namespace)")
        }
    }

    func testQuickReplyMessageShowsNoReplyCount() {
        let message = makeMessage(namespace: Namespaces.Message.QuickReplyCloud, peer: self.group, author: self.author, isOutgoing: true, attributes: [self.replies])
        XCTAssertEqual(chatMessageDateReplyCount(message: message, attribute: self.replies), 0)
    }
}
