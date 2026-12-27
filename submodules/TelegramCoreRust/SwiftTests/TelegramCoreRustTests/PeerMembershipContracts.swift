import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private enum MembershipReply<Value, Failure> {
    case value(Value)
    case failure(Failure)
}

final class PeerMembershipContracts: OfflineAccountCase {
    func testGroupInvitationAppendsExactlyOnceUsingServiceMessageDate() throws {
        try withAccount { account, script in
            let group = fixtureGroup(101)
            let user = fixtureUser(102)
            let owner = GroupParticipant.creator(id: PeerId(1000), rank: "Owner")
            let initial = CachedGroupData().withUpdatedParticipants(.init(participants: [owner], version: 9))
            try seed([group, user], cached: [group.id: initial], in: account)
            let peers = TelegramEngine(account: account).peers
            let message = wireWords(0x7a800e0a, 0, 51, 0x36c6019a) + wireLong(101)
                + wireWords(7654, 0x15cefd00) + wireVector([wireLong(102)])
            let newMessage = wireWords(0x1f2b0afd) + message + wireWords(21, 1)
            let inviteReply = invited(updates: updates([newMessage]))
            script.enqueue("messages.addChatUser", [.value(inviteReply), .value(inviteReply)])

            for _ in 0 ..< 2 {
                XCTAssertTrue(try terminal(peers.addGroupMember(peerId: group.id, memberId: user.id)))
                let stored: CachedGroupData? = try cached(group.id, in: account)
                XCTAssertEqual(stored?.participants?.version, 9)
                XCTAssertEqual(stored?.participants?.participants, [
                    owner, .member(id: user.id, invitedBy: PeerId(1000), invitedAt: 7654, rank: nil)
                ])
            }
            let payload = wireWords(0xcbc6d107) + wireLong(101) + inputUser(102) + wireWords(100)
            XCTAssertEqual(script.payloads("messages.addChatUser"), [payload, payload])
        }
    }

    func testGroupInviteFailuresPreserveRosterAndReturnKnownPrivacyFlags() throws {
        try withAccount { account, script in
            let group = fixtureGroup(111)
            let user = fixtureUser(112)
            let initial = CachedGroupData().withUpdatedParticipants(.init(participants: [], version: 3))
            try seed([group, user], cached: [group.id: initial], in: account)
            let peers = TelegramEngine(account: account).peers
            script.enqueue("messages.addChatUser", [
                .error("USERS_TOO_MUCH"), .error("USER_CHANNELS_TOO_MUCH"), .error("USER_PRIVACY_RESTRICTED"),
                .error("USER_NOT_MUTUAL_CONTACT"), .error("CHAT_ADMIN_REQUIRED"),
                .value(invited(missing: [missingInvitee(112, flags: 3), missingInvitee(999, flags: 1)]))
            ])

            func add() -> Signal<Void, AddGroupMemberError> {
                peers.addGroupMember(peerId: group.id, memberId: user.id)
            }
            XCTAssertEqual(try failureName(add()), "groupFull")
            XCTAssertEqual(try failureName(add()), "tooManyChannels")
            for _ in 0 ..< 2 {
                guard case .failure(.privacy(nil)) = try observed(add()) else {
                    XCTFail("Expected a privacy error without invitee details")
                    return
                }
            }
            XCTAssertEqual(try failureName(add()), "generic")
            guard case let .failure(.privacy(.some(details))) = try observed(add()) else {
                XCTFail("Expected an invitee privacy result")
                return
            }
            XCTAssertEqual(details.forbiddenPeers.map(\.peer.id), [user.id])
            XCTAssertEqual(details.forbiddenPeers.map(\.canInviteWithPremium), [true])
            XCTAssertEqual(details.forbiddenPeers.map(\.premiumRequiredToContact), [true])
            XCTAssertEqual(try failureName(peers.addGroupMember(peerId: group.id, memberId: PeerId(999))), "generic")
            XCTAssertEqual(try failureName(peers.addGroupMember(peerId: user.id, memberId: user.id)), "generic")
            let stored: CachedGroupData? = try cached(group.id, in: account)
            XCTAssertEqual(stored?.participants?.version, 3)
            XCTAssertEqual(stored?.participants?.participants, [])
            XCTAssertEqual(script.payloads("messages.addChatUser"), Array(repeating: wireWords(0xcbc6d107) + wireLong(111) + inputUser(112) + wireWords(100), count: 6))
        }
    }

    func testChannelReinviteClearsBanAndUpdatesCountsWhileKeepingParticipantMetadata() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(121)
            let user = fixtureUser(122)
            let initial = CachedChannelData().withUpdatedParticipantsSummary(.init(memberCount: 14, adminCount: 2, bannedCount: 5, kickedCount: 1))
            try seed([channel, user], cached: [channel.id: initial], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerPresencesInternal(presences: [
                    user.id: TelegramUserPresence(status: .recently(isHidden: false), lastActivity: 3600)
                ], merge: { _, updated in updated })
            })
            let peers = TelegramEngine(account: account).peers
            let banned = wireWords(0xd5f0ad91, 5, 0x59511722) + wireLong(122) + wireLong(1000)
                + wireWords(3550, 0x9f120418, 1, 9000) + tlText("Guide")
            let member = wireWords(0x1bd54456, 5) + wireLong(122) + wireWords(3550, 9800) + tlText("Guide")
            script.enqueue("channels.getParticipant", [.value(participantReply(banned)), .value(participantReply(member))])
            script.enqueue("channels.inviteToChannel", [.value(invited()), .value(invited())])

            let admitted = try value(peers.addChannelMember(peerId: channel.id, memberId: user.id))
            XCTAssertEqual(admitted.0?.peerId, user.id)
            XCTAssertEqual(admitted.0?.rank, "Guide")
            XCTAssertEqual(admitted.1.participant, .member(id: user.id, invitedAt: 3550, adminInfo: nil, banInfo: nil, rank: "Guide", subscriptionUntilDate: nil))
            XCTAssertEqual(admitted.1.peer.id, user.id)
            XCTAssertEqual(admitted.1.peers[user.id]?.id, user.id)
            XCTAssertEqual((admitted.1.presences[user.id] as? TelegramUserPresence)?.lastActivity, 3600)
            let readmitted = try value(peers.addChannelMember(peerId: channel.id, memberId: user.id))
            XCTAssertEqual(readmitted.0, .member(id: user.id, invitedAt: 3550, adminInfo: nil, banInfo: nil, rank: "Guide", subscriptionUntilDate: 9800))
            XCTAssertEqual(readmitted.1.participant, readmitted.0)
            let stored: CachedChannelData? = try cached(channel.id, in: account)
            XCTAssertEqual(stored?.participantsSummary.memberCount, 15)
            XCTAssertEqual(stored?.participantsSummary.kickedCount, 0)
            XCTAssertEqual(stored?.participantsSummary.adminCount, 2)
            XCTAssertEqual(stored?.participantsSummary.bannedCount, 5)
            XCTAssertEqual(script.payloads("channels.getParticipant"), Array(repeating: wireWords(0xa0ab6cc6) + inputChannel(121) + inputPeerUser(122), count: 2))
            XCTAssertEqual(script.payloads("channels.inviteToChannel"), Array(repeating: wireWords(0xc9e33d54) + inputChannel(121) + wireVector([inputUser(122)]), count: 2))
        }
    }

    func testChannelInviteDistinguishesSingleAndBatchFailuresAndFiltersInputs() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(131)
            let group = fixtureGroup(132)
            let one = fixtureUser(133)
            let two = fixtureUser(134)
            try seed([channel, group, one, two], in: account)
            let peers = TelegramEngine(account: account).peers
            let singleFailures = ["USER_CHANNELS_TOO_MUCH", "USERS_TOO_MUCH", "USER_NOT_MUTUAL_CONTACT", "USER_KICKED", "BOT_GROUPS_BLOCKED", "BOTS_TOO_MUCH", "USER_BOT", "USER_PRIVACY_RESTRICTED", "CHANNEL_PRIVATE"]
            script.enqueue("channels.getParticipant", Array(repeating: .error("USER_NOT_PARTICIPANT"), count: singleFailures.count + 1))
            script.enqueue("channels.inviteToChannel", singleFailures.map { .error($0) } + [
                .value(invited(missing: [missingInvitee(133, flags: 2)]))
            ])
            func add() -> Signal<(ChannelParticipant?, RenderedChannelParticipant), AddChannelMemberError> {
                peers.addChannelMember(peerId: channel.id, memberId: one.id)
            }
            for error in ["tooMuchJoined", "limitExceeded", "notMutualContact", "kicked", "botDoesntSupportGroups", "tooMuchBots"] {
                XCTAssertEqual(try failureName(add()), error)
            }
            guard case let .failure(.bot(botId)) = try observed(add()), botId == one.id,
                  case .failure(.restricted(nil)) = try observed(add()) else {
                XCTFail("Expected single-invite bot ID and privacy errors")
                return
            }
            XCTAssertEqual(try failureName(add()), "generic")
            guard case let .failure(.restricted(.some(invitee))) = try observed(add()) else {
                XCTFail("Expected restricted invitee details")
                return
            }
            XCTAssertEqual(invitee.peer.id, one.id)
            XCTAssertFalse(invitee.canInviteWithPremium)
            XCTAssertTrue(invitee.premiumRequiredToContact)

            script.enqueue("channels.inviteToChannel", [
                .value(invited(missing: [missingInvitee(134, flags: 1), missingInvitee(999, flags: 3), missingInvitee(133, flags: 2)])),
                .error("CHANNELS_TOO_MUCH"), .error("USER_PRIVACY_RESTRICTED"), .error("USER_NOT_MUTUAL_CONTACT"),
                .error("USERS_TOO_MUCH"), .error("USER_KICKED"), .error("BOT_GROUPS_BLOCKED")
            ])
            func batch() -> Signal<TelegramInvitePeersResult, AddChannelMemberError> {
                peers.addChannelMembers(peerId: channel.id, memberIds: [two.id, group.id, PeerId(999), one.id])
            }
            let result = try value(batch())
            XCTAssertEqual(result.forbiddenPeers.map(\.peer.id), [two.id, one.id])
            XCTAssertEqual(result.forbiddenPeers.map(\.canInviteWithPremium), [true, false])
            XCTAssertEqual(result.forbiddenPeers.map(\.premiumRequiredToContact), [false, true])
            XCTAssertEqual(try failureName(batch()), "tooMuchJoined")
            guard case .failure(.restricted(nil)) = try observed(batch()) else {
                XCTFail("Expected batch-invite privacy error")
                return
            }
            for error in ["notMutualContact", "limitExceeded", "kicked", "generic"] {
                XCTAssertEqual(try failureName(batch()), error)
            }
            XCTAssertEqual(try failureName(peers.addChannelMembers(peerId: group.id, memberIds: [one.id])), "generic")
            let prefix = wireWords(0xc9e33d54) + inputChannel(131)
            XCTAssertEqual(script.payloads("channels.inviteToChannel"),
                Array(repeating: prefix + wireVector([inputUser(133)]), count: 10)
                + Array(repeating: prefix + wireVector([inputUser(134), inputUser(133)]), count: 7))
        }
    }

    func testTitleEditingPersistsServerPeersAndRoutesGroupsSeparately() throws {
        try withAccount { account, script in
            let group = fixtureGroup(141)
            let channel = fixtureChannel(142)
            let user = fixtureUser(143)
            try seed([group, channel, user], in: account)
            let peers = TelegramEngine(account: account).peers
            let wireGroup = wireWords(0x41cbf256, 0) + wireLong(141) + tlText("Saved group")
                + wireWords(0x37c1011c, 9, 12, 3)
            script.enqueue("messages.editChatTitle", [.value(updates(chats: [wireGroup])), .error("CHAT_ADMIN_REQUIRED")])
            script.enqueue("channels.editTitle", [.value(updates(chats: [channelWire(142, title: "Saved channel")])), .value(updates())])

            XCTAssertTrue(try terminal(peers.updatePeerTitle(peerId: group.id, title: "Requested group")))
            XCTAssertTrue(try terminal(peers.updatePeerTitle(peerId: channel.id, title: "Requested channel")))
            XCTAssertEqual(try failureName(peers.updatePeerTitle(peerId: group.id, title: "Denied")), "generic")
            XCTAssertTrue(try terminal(peers.updatePeerTitle(peerId: channel.id, title: "No returned chat")))
            XCTAssertEqual(try failureName(peers.updatePeerTitle(peerId: user.id, title: "Wrong kind")), "generic")
            XCTAssertEqual(try failureName(peers.updatePeerTitle(peerId: PeerId(999), title: "Unknown")), "generic")
            let storedGroup: TelegramGroup? = try stored(group.id, in: account)
            let storedChannel: TelegramChannel? = try stored(channel.id, in: account)
            XCTAssertEqual(storedGroup?.title, "Saved group")
            XCTAssertEqual(storedGroup?.participantCount, 9)
            XCTAssertEqual(storedGroup?.version, 3)
            XCTAssertEqual(storedChannel?.title, "Saved channel")
            XCTAssertEqual(script.payloads("messages.editChatTitle"), [
                wireWords(0x73783ffd) + wireLong(141) + tlText("Requested group"),
                wireWords(0x73783ffd) + wireLong(141) + tlText("Denied")
            ])
            XCTAssertEqual(script.payloads("channels.editTitle"), [
                wireWords(0x566decd0) + inputChannel(142) + tlText("Requested channel"),
                wireWords(0x566decd0) + inputChannel(142) + tlText("No returned chat")
            ])
        }
    }

    func testDescriptionChangesOnlyAfterTrueReplyAndClearsUsingEmptyWireString() throws {
        try withAccount { account, script in
            let group = fixtureGroup(151)
            let channel = fixtureChannel(152)
            let withoutCache = fixtureGroup(153)
            let user = fixtureUser(154)
            try seed([group, channel, withoutCache, user], cached: [
                group.id: CachedGroupData().withUpdatedAbout("Group before"),
                channel.id: CachedChannelData().withUpdatedAbout("Channel before")
            ], in: account)
            let peers = TelegramEngine(account: account).peers
            let yes = wireWords(0x997275b5)
            script.enqueue("messages.editChatAbout", [
                .value(wireWords(0xbc799737)), .value(yes), .value(yes), .error("CHAT_ADMIN_REQUIRED"), .value(yes)
            ])
            XCTAssertTrue(try terminal(peers.updatePeerDescription(peerId: group.id, description: "Rejected value")))
            let unchanged: CachedGroupData? = try cached(group.id, in: account)
            XCTAssertEqual(unchanged?.about, "Group before")
            XCTAssertTrue(try terminal(peers.updatePeerDescription(peerId: group.id, description: "Accepted group")))
            XCTAssertTrue(try terminal(peers.updatePeerDescription(peerId: channel.id, description: nil)))
            XCTAssertEqual(try failureName(peers.updatePeerDescription(peerId: channel.id, description: "Denied")), "generic")
            XCTAssertTrue(try terminal(peers.updatePeerDescription(peerId: withoutCache.id, description: "No cache")))
            XCTAssertEqual(try failureName(peers.updatePeerDescription(peerId: user.id, description: nil)), "generic")
            XCTAssertEqual(try failureName(peers.updatePeerDescription(peerId: PeerId(999), description: nil)), "generic")

            let savedGroup: CachedGroupData? = try cached(group.id, in: account)
            let savedChannel: CachedChannelData? = try cached(channel.id, in: account)
            let missing: CachedGroupData? = try cached(withoutCache.id, in: account)
            XCTAssertEqual(savedGroup?.about, "Accepted group")
            XCTAssertNotNil(savedChannel)
            XCTAssertNil(savedChannel?.about)
            XCTAssertNil(missing)
            let prefix = wireWords(0xdef60797)
            let groupInput = wireWords(0x35a95cb9) + wireLong(151)
            let channelInput = wireWords(0x27bcbbfc) + wireLong(152) + wireLong(1152)
            var expectedAbout: [Data] = []
            expectedAbout.append(prefix + groupInput + tlText("Rejected value"))
            expectedAbout.append(prefix + groupInput + tlText("Accepted group"))
            expectedAbout.append(prefix + channelInput + wireWords(0))
            expectedAbout.append(prefix + channelInput + tlText("Denied"))
            expectedAbout.append(prefix + wireWords(0x35a95cb9) + wireLong(153) + tlText("No cache"))
            XCTAssertEqual(script.payloads("messages.editChatAbout"), expectedAbout)
        }
    }

    func testNameAndProfileColorPersistServerUpdatesAndPrioritizeBoostRequirement() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(161)
            let group = fixtureGroup(162)
            try seed([channel, group], in: account)
            let peers = TelegramEngine(account: account).peers
            let nameColor = wireWords(0xb54b5acf, 3, 5) + wireLong(7001)
            let profileColor = wireWords(0xb54b5acf, 3, 3) + wireLong(7002)
            let nameChat = channelWire(161, title: "Name color applied", flags2: 128) + nameColor
            let bothChat = channelWire(161, title: "Profile color applied", flags2: 384) + nameColor + profileColor
            script.enqueue("channels.updateColor", [
                .value(updates(chats: [nameChat])),
                .value(updates(chats: [bothChat], combined: true)),
                .error("CHAT_NOT_MODIFIED")
            ])
            XCTAssertTrue(try terminal(peers.updatePeerNameColor(peerId: channel.id, nameColor: .blue, backgroundEmojiId: 7001)))
            let before: TelegramChannel? = try stored(channel.id, in: account)
            XCTAssertEqual(before?.nameColor, .blue)
            XCTAssertEqual(before?.backgroundEmojiId, 7001)
            XCTAssertNil(before?.profileColor)
            XCTAssertTrue(try terminal(peers.updatePeerProfileColor(peerId: channel.id, profileColor: .green, profileBackgroundEmojiId: 7002)))
            XCTAssertTrue(try terminal(peers.updatePeerProfileColor(peerId: channel.id, profileColor: nil, profileBackgroundEmojiId: nil)))

            script.enqueue("channels.updateColor", [.error("INTERNAL"), .error("BOOSTS_REQUIRED_2")])
            XCTAssertEqual(try failureName(peers.updatePeerNameColorAndEmoji(
                peerId: channel.id, nameColor: .red, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: 7003
            )), "channelBoostRequired")
            script.enqueue("channels.updateColor", [.error("CHAT_NOT_MODIFIED"), .error("CHAT_NOT_MODIFIED"), .error("INTERNAL"), .error("CHAT_NOT_MODIFIED")])
            XCTAssertTrue(try terminal(peers.updatePeerNameColorAndEmoji(
                peerId: channel.id, nameColor: .pink, backgroundEmojiId: nil, profileColor: .orange, profileBackgroundEmojiId: nil
            )))
            XCTAssertEqual(try failureName(peers.updatePeerNameColorAndEmoji(
                peerId: channel.id, nameColor: .cyan, backgroundEmojiId: nil, profileColor: .violet, profileBackgroundEmojiId: nil
            )), "generic")
            XCTAssertEqual(try failureName(peers.updatePeerNameColor(peerId: group.id, nameColor: .red, backgroundEmojiId: nil)), "generic")

            let saved: TelegramChannel? = try stored(channel.id, in: account)
            XCTAssertEqual(saved?.nameColor, .blue)
            XCTAssertEqual(saved?.backgroundEmojiId, 7001)
            XCTAssertEqual(saved?.profileColor, .green)
            XCTAssertEqual(saved?.profileBackgroundEmojiId, 7002)
            let payloads = script.payloads("channels.updateColor")
            XCTAssertEqual(payloads.count, 9)
            XCTAssertEqual(Array(payloads.prefix(3)), [
                wireWords(0xd8aa3671, 5) + inputChannel(161) + wireWords(5) + wireLong(7001),
                wireWords(0xd8aa3671, 7) + inputChannel(161) + wireWords(3) + wireLong(7002),
                wireWords(0xd8aa3671, 2) + inputChannel(161)
            ])
            XCTAssertEqual(Set(payloads.dropFirst(3).prefix(2)), [
                wireWords(0xd8aa3671, 4) + inputChannel(161) + wireWords(0),
                wireWords(0xd8aa3671, 3) + inputChannel(161) + wireLong(7003)
            ])
        }
    }

    func testEmojiStatusStoresOptionalExpiryAndHandlesServerNoChange() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(171)
            let group = fixtureGroup(172)
            try seed([channel, group], in: account)
            let peers = TelegramEngine(account: account).peers
            script.enqueue("channels.updateEmojiStatus", [
                .value(updates()), .error("CHAT_NOT_MODIFIED"), .error("EMOJI_STATUS_INVALID"), .value(updates())
            ])
            XCTAssertTrue(try terminal(peers.updatePeerEmojiStatus(peerId: channel.id, fileId: 8123, expirationDate: 9876)))
            let firstStatus: TelegramChannel? = try stored(channel.id, in: account)
            XCTAssertEqual(firstStatus?.emojiStatus?.content, .emoji(fileId: 8123))
            XCTAssertEqual(firstStatus?.emojiStatus?.expirationDate, 9876)
            XCTAssertTrue(try terminal(peers.updatePeerEmojiStatus(peerId: channel.id, fileId: 8124, expirationDate: nil)))
            XCTAssertFalse(try terminal(peers.updatePeerEmojiStatus(peerId: channel.id, fileId: 8999, expirationDate: nil)))
            let secondStatus: TelegramChannel? = try stored(channel.id, in: account)
            XCTAssertEqual(secondStatus?.emojiStatus?.content, .emoji(fileId: 8124))
            XCTAssertNil(secondStatus?.emojiStatus?.expirationDate)
            XCTAssertTrue(try terminal(peers.updatePeerEmojiStatus(peerId: channel.id, fileId: nil, expirationDate: nil)))
            XCTAssertFalse(try terminal(peers.updatePeerEmojiStatus(peerId: group.id, fileId: nil, expirationDate: nil)))
            let thirdStatus: TelegramChannel? = try stored(channel.id, in: account)
            XCTAssertNotNil(thirdStatus)
            XCTAssertNil(thirdStatus?.emojiStatus)
            let prefix = wireWords(0xf0d3e6a8) + inputChannel(171)
            XCTAssertEqual(script.payloads("channels.updateEmojiStatus"), [
                prefix + wireWords(0xe7ff068a, 1) + wireLong(8123) + wireWords(9876),
                prefix + wireWords(0xe7ff068a, 0) + wireLong(8124),
                prefix + wireWords(0xe7ff068a, 0) + wireLong(8999),
                prefix + wireWords(0x2de11aae)
            ])
        }
    }

    func testBotRequestedPeersUseMessageOrWebViewFlagsAndDropMissingSelections() throws {
        try withAccount { account, script in
            let bot = fixtureUser(181)
            let user = fixtureUser(182)
            let group = fixtureGroup(183)
            try seed([bot, user, group], in: account)
            let peers = TelegramEngine(account: account).peers
            let message = MessageId(peerId: bot.id, namespace: Namespaces.Message.Cloud, id: 25)
            script.enqueue("messages.sendBotRequestedPeer", [.value(updates()), .error("BUTTON_ID_INVALID")])
            XCTAssertTrue(try terminal(peers.sendBotRequestedPeer(
                messageId: message, buttonId: 4, requestedPeerIds: [user.id, PeerId(999), group.id]
            )))
            XCTAssertEqual(try failureName(peers.sendBotRequestedPeer(
                peerId: bot.id, requestId: "request-7", buttonId: 8, requestedPeerIds: [group.id]
            )), "generic")
            XCTAssertTrue(try terminal(peers.sendBotRequestedPeer(messageId: message, buttonId: 4, requestedPeerIds: [PeerId(999)])))
            XCTAssertTrue(try terminal(peers.sendBotRequestedPeer(peerId: PeerId(999), requestId: "missing", buttonId: 8, requestedPeerIds: [user.id])))
            let groupInput = wireWords(0x35a95cb9) + wireLong(183)
            XCTAssertEqual(script.payloads("messages.sendBotRequestedPeer"), [
                wireWords(0x6c5cf2a7, 1) + inputPeerUser(181) + wireWords(25, 4) + wireVector([inputPeerUser(182), groupInput]),
                wireWords(0x6c5cf2a7, 2) + inputPeerUser(181) + tlText("request-7") + wireWords(8) + wireVector([groupInput])
            ])
        }
    }

    func testBotCreationStoresServerUserAndMapsCreationErrors() throws {
        try withAccount { account, script in
            let manager = fixtureUser(191)
            try seed([manager], in: account)
            let peers = TelegramEngine(account: account).peers
            let bot = wireWords(0xb1b8cc83, 0x400b, 0) + wireLong(192) + wireLong(6192)
                + tlText("Server Helper") + tlText("server_helper_bot") + wireWords(7)
            script.enqueue("bots.createBot", [
                .value(bot), .error("BOT_CREATE_LIMIT_EXCEEDED"), .error("USERNAME_OCCUPIED"),
                .error("USERNAME_SUFFIX_MISSING"), .error("USERNAME_PREMIUM_REQUIRED"),
                .error("USERNAME_PREMIUM_SUFFIX_LIMIT_2"), .error("USERNAME_PURCHASE_AVAILABLE")
            ])
            func create(viaDeeplink: Bool = false) -> Signal<EnginePeer, CreateBotError> {
                peers.createBot(name: "Helper", username: "helper_bot", managerPeerId: manager.id, viaDeeplink: viaDeeplink)
            }
            XCTAssertEqual(try value(create(viaDeeplink: true)).id, PeerId(192))
            let saved: TelegramUser? = try stored(PeerId(192), in: account)
            XCTAssertEqual(saved?.firstName, "Server Helper")
            XCTAssertEqual(saved?.username, "server_helper_bot")
            XCTAssertNotNil(saved?.botInfo)
            for expected in ["limitExceeded", "occupied", "suffixNotAllowed", "premiumRequired"] {
                XCTAssertEqual(try failureName(create()), expected)
            }
            guard case .failure(.suffixLimitExceeded(limit: 2)) = try observed(create()) else {
                XCTFail("Expected the server suffix limit")
                return
            }
            XCTAssertEqual(try failureName(create()), "generic")
            XCTAssertEqual(try failureName(peers.createBot(name: "Missing", username: "missing_bot", managerPeerId: PeerId(999), viaDeeplink: false)), "generic")
            let fields = tlText("Helper") + tlText("helper_bot") + inputUser(191)
            XCTAssertEqual(script.payloads("bots.createBot"), [wireWords(0xe5b17f2b, 1) + fields]
                + Array(repeating: wireWords(0xe5b17f2b, 0) + fields, count: 6))
        }
    }

    func testRequestedWebViewButtonConvertsStyleAndAction() throws {
        try withAccount { account, script in
            let bot = fixtureUser(201)
            try seed([bot], in: account)
            let peers = TelegramEngine(account: account).peers
            let button = wireWords(0x2f67a72f, 0x400, 0x4fdd3430, 12) + wireLong(4901)
                + tlText("Send contact") + wireWords(0xdf3d36f9)
            script.enqueue("bots.getRequestedWebViewButton", [.value(button), .error("WEBAPP_REQUEST_ID_INVALID")])
            let actual = try value(peers.getRequestedWebViewButton(botId: bot.id, requestId: "web-4"))
            XCTAssertEqual(actual.title, "Send contact")
            XCTAssertEqual(actual.action, .requestPhone)
            XCTAssertNil(actual.titleWhenForwarded)
            XCTAssertEqual(actual.style?.color, .success)
            XCTAssertEqual(actual.style?.iconFileId, 4901)
            XCTAssertEqual(try failureName(peers.getRequestedWebViewButton(botId: bot.id, requestId: "expired")), "generic")
            XCTAssertEqual(try failureName(peers.getRequestedWebViewButton(botId: PeerId(999), requestId: "missing")), "generic")
            XCTAssertEqual(script.payloads("bots.getRequestedWebViewButton"), [
                wireWords(0xbf25b7f3) + inputUser(201) + tlText("web-4"),
                wireWords(0xbf25b7f3) + inputUser(201) + tlText("expired")
            ])
        }
    }

    func testCollectibleEmojiStatusRequiresArtworkAndStoresBothFiles() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(211)
            try seed([channel], in: account)
            let peers = TelegramEngine(account: account).peers
            let model = giftFile(9101)
            let pattern = giftFile(9102)
            let backdrop: StarGift.UniqueGift.Attribute = .backdrop(
                name: "Ink", id: 6, innerColor: 11, outerColor: 12, patternColor: 13, textColor: 14, rarity: .rare
            )
            let artwork: [StarGift.UniqueGift.Attribute] = [
                .model(name: "Start", file: model, rarity: .rare, crafted: false),
                .pattern(name: "Dots", file: pattern, rarity: .uncommon)
            ]
            XCTAssertFalse(try terminal(peers.updatePeerStarGiftStatus(peerId: channel.id, starGift: gift(artwork), expirationDate: nil)))
            XCTAssertEqual(script.payloads("channels.updateEmojiStatus"), [])
            script.enqueue("channels.updateEmojiStatus", [.error("CHAT_NOT_MODIFIED")])
            XCTAssertTrue(try terminal(peers.updatePeerStarGiftStatus(
                peerId: channel.id, starGift: gift(artwork + [backdrop]), expirationDate: 9900
            )))
            let saved: TelegramChannel? = try stored(channel.id, in: account)
            XCTAssertEqual(saved?.emojiStatus?.expirationDate, 9900)
            XCTAssertEqual(saved?.emojiStatus?.content, .starGift(
                id: 9001, fileId: 9101, title: "Paper Star", slug: "paper-4", patternFileId: 9102,
                innerColor: 11, outerColor: 12, patternColor: 13, textColor: 14
            ))
            let files = try first(account.postbox.transaction { transaction in
                (transaction.getMedia(model.fileId) as? TelegramMediaFile,
                 transaction.getMedia(pattern.fileId) as? TelegramMediaFile)
            })
            XCTAssertEqual(files.0?.fileId.id, 9101)
            XCTAssertEqual(files.1?.fileId.id, 9102)
            XCTAssertEqual(script.payloads("channels.updateEmojiStatus"), [
                wireWords(0xf0d3e6a8) + inputChannel(211) + wireWords(0x07141dbf, 1) + wireLong(9001) + wireWords(9900)
            ])
        }
    }

    private func observed<T, E>(_ signal: Signal<T, E>) throws -> MembershipReply<T, E> {
        try first(signal |> map { MembershipReply<T, E>.value($0) }
            |> `catch` { error -> Signal<MembershipReply<T, E>, NoError> in .single(.failure(error)) })
    }

    private func value<T, E>(_ signal: Signal<T, E>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let result = try observed(signal)
        let payload: T?
        switch result {
        case let .value(value):
            payload = value
        case .failure:
            payload = nil
        }
        return try XCTUnwrap(payload, file: file, line: line)
    }

    private func failureName<T, E>(_ signal: Signal<T, E>) throws -> String? {
        let result = try observed(signal)
        guard case let .failure(error) = result else { return nil }
        return String(describing: error)
    }

    private func seed(_ peers: [Peer], cached: [PeerId: CachedPeerData] = [:], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: Set(cached.keys)) { id, _ in cached[id] }
        })
    }

    private func cached<T>(_ id: PeerId, in account: Account) throws -> T? {
        try first(account.postbox.transaction { $0.getPeerCachedData(peerId: id) as? T })
    }

    private func stored<T>(_ id: PeerId, in account: Account) throws -> T? {
        try first(account.postbox.transaction { $0.getPeer(id) as? T })
    }

    private func gift(_ attributes: [StarGift.UniqueGift.Attribute]) -> StarGift.UniqueGift {
        StarGift.UniqueGift(
            id: 9001, giftId: 8, title: "Paper Star", number: 4, slug: "paper-4", owner: nil, attributes: attributes,
            availability: .init(issued: 4, total: 10), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false,
            releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil,
            peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil
        )
    }

    private func giftFile(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: "image/png", size: 24, attributes: [], alternativeRepresentations: []
        )
    }

    private func fixtureGroup(_ id: Int64) -> TelegramGroup {
        TelegramGroup(
            id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id)),
            title: "Original group", photo: [], participantCount: 7, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 12, version: 1
        )
    }

    private func fixtureChannel(_ id: Int64) -> TelegramChannel {
        TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)),
            accessHash: .personal(id + 1000), title: "Original channel", username: nil, photo: [],
            creationDate: 19, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }

    private func updates(_ rows: [Data] = [], chats: [Data] = [], combined: Bool = false) -> Data {
        let header = wireWords(combined ? 0x725b04c3 : 0x74ae4240)
        let footer = combined ? wireWords(7200, 0, 0) : wireWords(7200, 0)
        return header + wireVector(rows) + wireVector([]) + wireVector(chats) + footer
    }

    private func channelWire(_ id: Int64, title: String, flags2: UInt32 = 0) -> Data {
        wireWords(0x7ad15240, 0x2100, flags2) + wireLong(id) + wireLong(id + 1000) + tlText(title) + wireWords(0x37c1011c, 19)
    }

    private func invited(updates value: Data? = nil, missing: [Data] = []) -> Data {
        wireWords(0x7f5defa6) + (value ?? updates()) + wireVector(missing)
    }

    private func missingInvitee(_ id: Int64, flags: UInt32) -> Data {
        wireWords(0x628c9224, flags) + wireLong(id)
    }

    private func participantReply(_ participant: Data) -> Data {
        wireWords(0xdfb80317) + participant + wireVector([]) + wireVector([])
    }

    private func inputChannel(_ id: Int64) -> Data {
        wireWords(0xf35aec28) + wireLong(id) + wireLong(id + 1000)
    }

    private func inputPeerUser(_ id: Int64) -> Data {
        wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
    }

    private func inputUser(_ id: Int64) -> Data {
        wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
    }

    private func tlText(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
    }
}
