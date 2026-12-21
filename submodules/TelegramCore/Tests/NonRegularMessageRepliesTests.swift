import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

/// A group message's `replies` becomes the `ReplyThreadMessageAttribute` whose count the bubble shows beside the time.
/// A scheduled message has no replies: the server sent a group's first scheduled message with a large count (the
/// regular message of the same id's, as it seems), and Scheduled Messages showed it ("229K").
final class NonRegularMessageRepliesTests: XCTestCase {
    private let channelId: Int64 = 300

    private func groupMessage(id: Int32, repliesCount: Int32, quickReplyShortcutId: Int32? = nil) -> Api.Message {
        let replies: Api.MessageReplies = .messageReplies(.init(flags: 0, replies: repliesCount, repliesPts: 1, recentRepliers: nil, channelId: nil, maxId: nil, readMaxId: nil))
        var flags: Int32 = (1 << 1) | (1 << 8) | (1 << 23)
        if quickReplyShortcutId != nil {
            flags |= 1 << 30
        }
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: StateSyncApi.peerUser(1), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(self.channelId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: 1000, message: "testing", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: replies, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: quickReplyShortcutId, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    private func replyCount(_ message: StoreMessage?) -> Int32? {
        return message?.attributes.compactMap({ $0 as? ReplyThreadMessageAttribute }).first?.count
    }

    func testRegularGroupMessageKeepsItsReplies() {
        let message = StoreMessage(apiMessage: self.groupMessage(id: 1, repliesCount: 229_000), accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: false)
        XCTAssertNotNil(message)
        XCTAssertEqual(self.replyCount(message), 229_000)
    }

    func testScheduledGroupMessageStoresNoReplies() {
        let message = StoreMessage(apiMessage: self.groupMessage(id: 1, repliesCount: 229_000), accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: false, namespace: Namespaces.Message.ScheduledCloud)
        XCTAssertNotNil(message)
        XCTAssertNil(self.replyCount(message), "a scheduled message stored the server's reply count")
    }

    /// A quick reply arrives without a namespace; its shortcut id makes it one.
    func testQuickReplyMessageStoresNoReplies() {
        let message = StoreMessage(apiMessage: self.groupMessage(id: 1, repliesCount: 229_000, quickReplyShortcutId: 5), accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: false)
        guard let message, case let .Id(id) = message.id else {
            return XCTFail("the quick reply was not parsed")
        }
        XCTAssertEqual(id.namespace, Namespaces.Message.QuickReplyCloud)
        XCTAssertNil(self.replyCount(message), "a quick reply stored the server's reply count")
    }
}
