import XCTest
import Postbox
import SwiftSignalKit
import NetworkPrimitives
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
        let withoutHash = StateSyncFixture.makeChannel(id: channelId, accessHash: nil, title: "C")
        XCTAssertNil(removedMemberInputPeer(withoutHash))
        XCTAssertNil(removedMemberInputUser(withoutHash))
    }

    func testNotParticipantMeansAlreadyRemoved() {
        XCTAssertEqual(removeMemberFailureOutcome(MTRpcError(errorCode: 400, errorDescription: "USER_NOT_PARTICIPANT")), .alreadyRemoved)
    }

    func testOtherErrorsFailTheRemoval() {
        XCTAssertEqual(removeMemberFailureOutcome(MTRpcError(errorCode: 400, errorDescription: "USER_ID_INVALID")), .failed)
        XCTAssertEqual(removeMemberFailureOutcome(MTRpcError(errorCode: 400, errorDescription: "CHAT_ADMIN_REQUIRED")), .failed)
        XCTAssertEqual(removeMemberFailureOutcome(MTRpcError(errorCode: 500, errorDescription: "INTERNAL")), .failed)
    }
}

/// The removal against a real Postbox, with the server played by a closure: what is sent, what the local list keeps,
/// and how a refusal reaches the caller.
final class RemovePeerMemberFlowTests: XCTestCase {
    private enum Outcome: Equatable {
        case completed
        case failed
    }

    private let accountPeerId = StateSyncFixture.accountPeerId
    private let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(500))
    private let channelId = StateSyncFixture.channelPeerId(600)
    private let deletedId = StateSyncFixture.userPeerId(700)
    private var fixture: StateSyncFixture!

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.fixture = try StateSyncFixture(name: "remove-member")
        let deleted = TelegramUser(id: self.deletedId, accessHash: nil, firstName: nil, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let group = TelegramGroup(id: self.groupId, title: "G", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        let channel = StateSyncFixture.makeChannel(id: self.channelId, accessHash: 66, title: "S", isBroadcast: false)
        self.fixture.seedPeers([StateSyncFixture.makeUser(id: self.accountPeerId, accessHash: 1, firstName: "Owner"), deleted, group, channel])
        let accountPeerId = self.accountPeerId
        let deletedId = self.deletedId
        self.fixture.transaction { transaction -> Void in
            transaction.updatePeerCachedData(peerIds: Set([self.groupId]), update: { _, _ in
                return CachedGroupData().withUpdatedParticipants(CachedGroupParticipants(participants: [
                    .creator(id: accountPeerId, rank: nil),
                    .member(id: deletedId, invitedBy: accountPeerId, invitedAt: 0, rank: nil)
                ], version: 1))
            })
        }
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func run<T>(_ signal: Signal<T, RemovePeerMemberError>) -> Outcome? {
        let result = Atomic<Outcome?>(value: nil)
        let done = DispatchSemaphore(value: 0)
        let disposable = signal.start(error: { _ in
            let _ = result.swap(.failed)
            done.signal()
        }, completed: {
            let _ = result.swap(.completed)
            done.signal()
        })
        if done.wait(timeout: .now() + 10.0) == .timedOut {
            XCTFail("the removal did not finish")
        }
        disposable.dispose()
        return result.with { $0 }
    }

    private func groupParticipantIds() -> [PeerId] {
        let groupId = self.groupId
        return self.fixture.transaction { transaction -> [PeerId] in
            return (transaction.getPeerCachedData(peerId: groupId) as? CachedGroupData)?.participants?.participants.map(\.peerId) ?? []
        } ?? []
    }

    private static let emptyUpdates: Api.Updates = .updates(.init(updates: [], users: [], chats: [], date: 0, seq: 0))

    func testBasicGroupDeletedMemberWithoutHashIsSentAndDropped() {
        var sent: [String] = []
        var appliedUpdates = 0
        let outcome = self.run(removeGroupMember(postbox: self.fixture.postbox, peerId: self.groupId, memberId: self.deletedId, sendDeleteChatUser: { chatId, inputUser in
            if case let .inputUser(data) = inputUser {
                sent.append("deleteChatUser(\(chatId), \(data.userId), \(data.accessHash))")
            }
            return .single(RemovePeerMemberFlowTests.emptyUpdates)
        }, addUpdates: { _ in
            appliedUpdates += 1
        }))
        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(sent, ["deleteChatUser(500, 700, 0)"])
        XCTAssertEqual(appliedUpdates, 1)
        XCTAssertEqual(self.groupParticipantIds(), [self.accountPeerId])
    }

    func testBasicGroupRefusalFailsAndKeepsTheMember() {
        var appliedUpdates = 0
        let outcome = self.run(removeGroupMember(postbox: self.fixture.postbox, peerId: self.groupId, memberId: self.deletedId, sendDeleteChatUser: { _, _ in
            return .fail(MTRpcError(errorCode: 400, errorDescription: "USER_ID_INVALID"))
        }, addUpdates: { _ in
            appliedUpdates += 1
        }))
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(appliedUpdates, 0)
        XCTAssertEqual(self.groupParticipantIds(), [self.accountPeerId, self.deletedId])
    }

    func testBasicGroupNotParticipantDropsTheStaleMember() {
        let outcome = self.run(removeGroupMember(postbox: self.fixture.postbox, peerId: self.groupId, memberId: self.deletedId, sendDeleteChatUser: { _, _ in
            return .fail(MTRpcError(errorCode: 400, errorDescription: "USER_NOT_PARTICIPANT"))
        }, addUpdates: { _ in
        }))
        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(self.groupParticipantIds(), [self.accountPeerId])
    }

    func testBasicGroupUnknownMemberFailsWithoutARequest() {
        var requests = 0
        let outcome = self.run(removeGroupMember(postbox: self.fixture.postbox, peerId: self.groupId, memberId: StateSyncFixture.userPeerId(999), sendDeleteChatUser: { _, _ in
            requests += 1
            return .single(RemovePeerMemberFlowTests.emptyUpdates)
        }, addUpdates: { _ in
        }))
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(requests, 0)
    }

    func testSupergroupDeletedMemberWithoutHashIsSent() {
        var sent: [String] = []
        let outcome = self.run(removeChannelMember(postbox: self.fixture.postbox, accountPeerId: self.accountPeerId, peerId: self.channelId, memberId: self.deletedId, rights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max), currentParticipant: .single(nil), sendEditBanned: { inputChannel, inputPeer, _ in
            if case let .inputChannel(channelData) = inputChannel, case let .inputPeerUser(userData) = inputPeer {
                sent.append("editBanned(\(channelData.channelId), \(userData.userId), \(userData.accessHash))")
            }
            return .single(RemovePeerMemberFlowTests.emptyUpdates)
        }, addUpdates: { _ in
        }))
        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(sent, ["editBanned(600, 700, 0)"])
    }

    func testSupergroupRefusalFailsOnceInsteadOfRetrying() {
        var requests = 0
        let outcome = self.run(removeChannelMember(postbox: self.fixture.postbox, accountPeerId: self.accountPeerId, peerId: self.channelId, memberId: self.deletedId, rights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max), currentParticipant: .single(nil), sendEditBanned: { _, _, _ in
            requests += 1
            return .fail(MTRpcError(errorCode: 400, errorDescription: "USER_ID_INVALID"))
        }, addUpdates: { _ in
        }))
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(requests, 1)
    }
}
