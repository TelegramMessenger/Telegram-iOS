import XCTest
import Postbox
import SwiftSignalKit
internal import TelegramApi
@testable import TelegramCore

final class BotInviteTests: XCTestCase {
    private func user(_ id: Int64, botFlags: BotUserInfoFlags? = nil, accessHash: Int64? = 42, deleted: Bool = false) -> TelegramUser {
        return TelegramUser(
            id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
            accessHash: accessHash.map { .personal($0) }, firstName: deleted ? nil : "User", lastName: nil, username: nil, phone: nil,
            photo: [], botInfo: botFlags.map { BotUserInfo(flags: $0, inlinePlaceholder: nil) }, restrictionInfo: nil, flags: [],
            emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        )
    }

    func testAcceptedBatchSendsOnceInSelectionOrder() {
        let bot = user(42, botFlags: .canEdit)
        let users = (1 ... 10).reversed().map { user(Int64($0)) }
        var calls = 0
        var accepted = false
        let peers: [PeerId: Peer] = Dictionary(uniqueKeysWithValues: ([bot] + users).map { ($0.id, $0) })
        _ = inviteUsersToBot(botPeerId: bot.id, userPeerIds: users.map(\.id), accountPeerId: user(99).id, loadPeers: { requested in
            XCTAssertEqual(requested, [bot.id] + users.map(\.id))
            return .single(peers)
        }, request: { inputBot, recipients in
            calls += 1
            guard case let .inputUser(data) = inputBot else {
                XCTFail("Unexpected bot")
                return .fail(.failed)
            }
            XCTAssertEqual(data.userId, 42)
            XCTAssertEqual(recipients.compactMap { recipient -> Int64? in
                if case let .inputUser(data) = recipient { return data.userId }
                return nil
            }, Array((1 ... 10).reversed()).map(Int64.init))
            return .single(.boolTrue)
        }).start(next: { accepted = true }, error: { XCTFail("Unexpected error: \($0)") })
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(accepted)
    }

    func testRejectsInvalidInputsBeforeNetwork() {
        let bot = user(42, botFlags: .canEdit)
        let recipient = user(1)
        let selfId = user(99).id
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1))
        let invalid: [([PeerId], InviteUsersToBotError)] = [
            ([], .invalidUsers),
            ([recipient.id, recipient.id], .invalidUsers),
            ((1 ... 11).map { user(Int64($0)).id }, .tooManyUsers),
            ([selfId], .invalidUsers),
            ([bot.id], .invalidUsers),
            ([channelId], .invalidUsers)
        ]
        for (ids, expected) in invalid {
            var received: InviteUsersToBotError?
            _ = inviteUsersToBot(botPeerId: bot.id, userPeerIds: ids, accountPeerId: selfId, loadPeers: { _ in
                XCTFail("Unexpected peer load")
                return .single([:])
            }, request: { _, _ in
                XCTFail("Unexpected RPC")
                return .single(.boolFalse)
            }).start(error: { received = $0 })
            XCTAssertEqual(received, expected)
        }
    }

    func testMissingDeletedBotAndNonOwnerPeers() {
        let accountId = user(99).id
        let owned = user(42, botFlags: .canEdit)
        let unowned = user(42, botFlags: [])
        let recipient = user(1)
        let invalidRecipients: [TelegramUser?] = [nil, user(1, botFlags: []), user(1, accessHash: nil), user(1, deleted: true)]
        let inputs = invalidRecipients.map { (owned, $0, InviteUsersToBotError.invalidUsers) }
            + [(unowned, recipient, .notOwner), (user(42, botFlags: .canEdit, deleted: true), recipient, .notOwner)]
        for (bot, candidate, expected) in inputs {
            var received: InviteUsersToBotError?
            _ = inviteUsersToBot(botPeerId: bot.id, userPeerIds: [recipient.id], accountPeerId: accountId, loadPeers: { _ in
                var peers: [PeerId: Peer] = [bot.id: bot]
                peers[recipient.id] = candidate
                return .single(peers)
            }, request: { _, _ in
                XCTFail("Unexpected RPC")
                return .single(.boolFalse)
            }).start(error: { received = $0 })
            XCTAssertEqual(received, expected)
        }
    }

    func testFalseAndRpcErrorsDoNotConfirm() {
        let bot = user(42, botFlags: .canEdit)
        let recipient = user(1)
        let errors: [(String, InviteUsersToBotError)] = [
            ("BOT_INVITE_USERS_INVALID", .invalidUsers), ("BOT_INVITE_TOO_MANY", .tooManyUsers),
            ("BOT_INVITE_ALREADY_STARTED", .alreadyStarted), ("BOT_INVITE_FAILED", .failed),
            ("USER_BOT_INVALID", .notOwner), ("USER_PRIVACY_RESTRICTED", .privacyRestricted),
            ("FLOOD_WAIT_8", .rateLimited), ("PEER_FLOOD", .rateLimited)
        ]
        let fixtures: [(Signal<Api.Bool, InviteUsersToBotError>, InviteUsersToBotError)] =
            errors.map { (.fail(InviteUsersToBotError(rpcError: $0.0)), $0.1) } + [(.single(.boolFalse), .failed)]
        for (response, expected) in fixtures {
            var received: InviteUsersToBotError?
            _ = inviteUsersToBot(botPeerId: bot.id, userPeerIds: [recipient.id], accountPeerId: user(99).id, loadPeers: { _ in
                return .single([bot.id: bot, recipient.id: recipient])
            }, request: { _, _ in response }).start(next: { XCTFail("Unexpected success") }, error: { received = $0 })
            XCTAssertEqual(received, expected)
        }
    }

    func testBothDialogsStoreTheIncomingServiceAction() throws {
        let inviterId = user(33).id
        let botId = user(42, botFlags: .canEdit).id
        let recipientId = user(1).id
        for (accountId, senderId) in [(recipientId, botId), (botId, recipientId)] {
            let peer: Api.Peer = .peerUser(.init(userId: senderId.id._internalGetInt64Value()))
            let action: Api.MessageAction = .messageActionBotInvite(.init(inviterId: 33))
            let message: Api.Message = .messageService(.init(
                flags: 1 << 8, id: 1, fromId: peer, peerId: peer, savedPeerId: nil,
                replyTo: nil, date: 100, action: action, reactions: nil, ttlPeriod: nil
            ))
            let stored = try XCTUnwrap(StoreMessage(apiMessage: message, accountPeerId: accountId, peerIsForum: false))
            XCTAssertTrue(stored.flags.contains(.Incoming))
            XCTAssertEqual(stored.authorId, senderId)
            XCTAssertTrue(stored.text.isEmpty)
            XCTAssertEqual(stored.media.count, 1)
            XCTAssertEqual((stored.media.first as? TelegramMediaAction)?.action, .botInvite(inviterId: inviterId))
            XCTAssertEqual(apiMessagePeerIds(message), [senderId])
        }
    }

    func testCachesOriginalInviterAndChangedOwnerIndependently() {
        let inviter = user(1).id
        let owner = user(2).id
        let settings = PeerStatusSettings(flags: [.canReport, .canBlock], botInviterId: inviter, botOwnerId: owner)
        let encoder = PostboxEncoder()
        settings.encode(encoder)
        let decoded = PeerStatusSettings(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
        XCTAssertEqual(decoded, settings)
        let cached = CachedUserData().withUpdatedPeerStatusSettings(decoded)
        XCTAssertEqual(cached.peerIds, [inviter, owner])
        XCTAssertNil(PeerStatusSettings(decoder: PostboxDecoder(buffer: PostboxEncoder().makeReadBufferAndReset())).botInviterId)

        let action = TelegramMediaActionType.botInvite(inviterId: inviter)
        let actionEncoder = PostboxEncoder()
        action.encode(actionEncoder)
        let decodedAction = TelegramMediaActionType(decoder: PostboxDecoder(buffer: actionEncoder.makeReadBufferAndReset()))
        XCTAssertEqual(decodedAction, action)
        XCTAssertEqual(decodedAction.peerIds, [inviter])
    }
}
