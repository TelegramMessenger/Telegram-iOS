import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// A bot's ephemeral reply to a callback button arrives as `updateShort(updateNewEphemeralMessage)`, which carries no
/// users (bugs.telegram.org/c/67210, TelegramMessenger/Telegram-iOS#2415). While `apiEphemeralMessagePeerIds` listed
/// the sender, the receiver and the reply peers in `Api.Update.peerIds`, a bot the account had never opened made the
/// replay's verification (`ReplayRejection.verify`, "missing peers") refuse the batch, and the getDifference that
/// replaced it never returns ephemeral messages: the reply was lost. Only the chat the message is stored in is
/// required now, so an unknown chat still refuses the batch.
final class EphemeralUnknownSenderTests: StateSyncTestCase {
    /// `ephemeralMessage#dd27bee9` from user `fromUserId` in channel `channelId`: `peer_id` flags.9, and
    /// `anchor_msg_id` flags.11 when an anchor is given.
    private func ephemeralMessage(id: Int32, fromUserId: Int64, channelId: Int64, anchorMsgId: Int32?) -> Api.EphemeralMessage {
        var flags: Int32 = 1 << 9
        if anchorMsgId != nil {
            flags |= 1 << 11
        }
        return .ephemeralMessage(.init(flags: flags, id: id, fromId: StateSyncApi.peerUser(fromUserId), peerId: StateSyncApi.peerChannel(channelId), receiverId: StateSyncFixture.accountPeerId.id._internalGetInt64Value(), topMsgId: nil, date: self.baseDate + 2, message: "the post is now unlocked", transcriptionTimestamps: nil, entities: nil, media: nil, replyMarkup: nil, replyTo: nil, richMessage: nil, chatInstance: nil, anchorMsgId: anchorMsgId))
    }

    private func pushEphemeralMessage(_ message: Api.EphemeralMessage) {
        // A refused replay polls: answer it so that the run settles either way.
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 10)))
        self.server.push(StateSyncApi.updateShort(.updateNewEphemeralMessage(.init(message: message)), date: self.baseDate + 2))
        self.drainOperationQueue()
    }

    /// The reported case: a reply anchored to a stored channel post, from a bot that is not stored, replaces the post
    /// and costs no getDifference.
    func testAnchoredReplyFromAnUnstoredBotIsReplayed() {
        let channel = self.seedChannel(337, pts: 50, storedMessageId: 10)
        self.launchIdle()

        self.pushEphemeralMessage(self.ephemeralMessage(id: 1, fromUserId: 9120, channelId: 337, anchorMsgId: 10))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference], "the push's replay was refused and polled again")
        let anchor = self.fixture.message(self.messageId(channel, 10))
        let replacement = anchor?.attributes.first(where: { $0 is EphemeralReplacementMessageAttribute }) as? EphemeralReplacementMessageAttribute
        XCTAssertEqual(replacement?.state, .active, "the ephemeral reply did not replace the post")
    }

    /// A reply with no anchor, from a bot that is not stored, is stored without its author. Its bot is unknown, so it
    /// cannot be replied to (`ephemeralReplyBotPeerId`).
    func testReplyFromAnUnstoredBotIsStoredWithoutItsAuthor() {
        let channel = self.seedChannel(337, pts: 50, storedMessageId: nil)
        self.launchIdle()

        self.pushEphemeralMessage(self.ephemeralMessage(id: 1, fromUserId: 9120, channelId: 337, anchorMsgId: nil))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference], "the push's replay was refused and polled again")
        guard let message = self.fixture.message(MessageId(peerId: channel, namespace: Namespaces.Message.EphemeralLocal, id: 1)) else {
            XCTFail("the ephemeral message was not stored")
            return
        }
        XCTAssertEqual(message.text, "the post is now unlocked")
        XCTAssertNil(message.author)
        XCTAssertNil(ephemeralReplyBotPeerId(message, accountPeerId: StateSyncFixture.accountPeerId))
    }

    /// The chat the message is stored in is still required: in a channel that is not stored, the replay is refused and
    /// polled again, as before.
    func testMessageInAnUnstoredChatIsStillRefused() {
        self.launchIdle()

        self.pushEphemeralMessage(self.ephemeralMessage(id: 1, fromUserId: 9120, channelId: 338, anchorMsgId: 10))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference], "an unknown chat no longer refuses the batch")
    }
}
