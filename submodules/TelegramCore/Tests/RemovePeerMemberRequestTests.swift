import XCTest
import Postbox
import MtProtoKit
import TelegramApi
@testable import TelegramCore

/// Removing a member from a group's profile (issue #266): a deleted account stored without an access hash was never
/// sent to the server, and a refused request was dropped, so the row came back with nothing said. The member is named
/// with hash 0 when none is stored (as the Android client does), and only a server answer that the user is no longer
/// a member counts as removed; anything else fails the removal.
final class RemovePeerMemberRequestTests: XCTestCase {
    private func user(id: Int64, accessHash: TelegramPeerAccessHash?) -> TelegramUser {
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: accessHash, firstName: nil, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func describe(_ inputUser: Api.InputUser?) -> String {
        guard let inputUser else {
            return "nil"
        }
        switch inputUser {
        case let .inputUser(data):
            return "inputUser(\(data.userId), \(data.accessHash))"
        default:
            return "other"
        }
    }

    private func describe(_ inputPeer: Api.InputPeer?) -> String {
        guard let inputPeer else {
            return "nil"
        }
        switch inputPeer {
        case let .inputPeerUser(data):
            return "inputPeerUser(\(data.userId), \(data.accessHash))"
        case let .inputPeerChannel(data):
            return "inputPeerChannel(\(data.channelId), \(data.accessHash))"
        default:
            return "other"
        }
    }

    func testMemberWithAccessHashIsNamedWithIt() {
        let member = self.user(id: 7, accessHash: .personal(1234))
        XCTAssertEqual(self.describe(removedMemberInputUser(member)), "inputUser(7, 1234)")
        XCTAssertEqual(self.describe(removedMemberInputPeer(member)), "inputPeerUser(7, 1234)")
    }

    func testDeletedMemberWithoutAccessHashIsNamedWithZero() {
        let member = self.user(id: 8, accessHash: nil)
        XCTAssertEqual(self.describe(removedMemberInputUser(member)), "inputUser(8, 0)")
        XCTAssertEqual(self.describe(removedMemberInputPeer(member)), "inputPeerUser(8, 0)")
    }

    func testChannelMemberKeepsItsOwnInputAndIsNeverInvented() {
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(9))
        let withHash = TelegramChannel(id: channelId, accessHash: .personal(55), title: "C", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        XCTAssertEqual(self.describe(removedMemberInputPeer(withHash)), "inputPeerChannel(9, 55)")
        XCTAssertNil(removedMemberInputUser(withHash))
    }

    func testNotParticipantMeansAlreadyRemoved() {
        XCTAssertEqual(removeChatUserFailureOutcome(MTRpcError(errorCode: 400, errorDescription: "USER_NOT_PARTICIPANT")), .alreadyRemoved)
    }

    func testOtherErrorsFailTheRemoval() {
        XCTAssertEqual(removeChatUserFailureOutcome(MTRpcError(errorCode: 400, errorDescription: "USER_ID_INVALID")), .failed)
        XCTAssertEqual(removeChatUserFailureOutcome(MTRpcError(errorCode: 400, errorDescription: "CHAT_ADMIN_REQUIRED")), .failed)
        XCTAssertEqual(removeChatUserFailureOutcome(MTRpcError(errorCode: 500, errorDescription: "INTERNAL")), .failed)
    }
}
