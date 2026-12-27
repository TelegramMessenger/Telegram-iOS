import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let reactionUpdates = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(0, 0)

private func reactionText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(repeating: 0, count: (4 - (bytes.count + 1) % 4) % 4)
}

private func reactionUserInput(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func reactionChannelInput(_ id: Int64) -> Data {
    wireWords(0x27bcbbfc) + wireLong(id) + wireLong(id + 2000)
}

private func reactionEmoji(_ value: String) -> Data {
    wireWords(0x1b2286b8) + reactionText(value)
}

private func reactionCustom(_ id: Int64) -> Data {
    wireWords(0x8935fc73) + wireLong(id)
}

private func reactionPeerEntry(_ user: Int64, _ timestamp: UInt32, _ reaction: Data) -> Data {
    wireWords(0x8c79b63c, 0, 0x59511722) + wireLong(user) + wireWords(timestamp) + reaction
}

private func reactionList(_ rows: [Data], count: UInt32, nextOffset: String? = nil, users: [Int64] = []) -> Data {
    let peers = users.map { wireWords(0xd3bc4b7a) + wireLong($0) }
    return wireWords(0x31bd492d, nextOffset == nil ? 0 : 1, count) + wireVector(rows) + wireVector([]) + wireVector(peers) + (nextOffset.map(reactionText) ?? Data())
}

final class ReactionNetworkContracts: OfflineAccountCase {
    func testInteractiveReactionsUseAlbumRepresentativeAndSendAsAndApplyNonPremiumLimit() throws {
        try withAccount { account, engine in
            let channel = reactionChannel(41)
            try storeReactionPeers([channel, fixtureUser(42)], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [channel.id]) { _, _ in
                    CachedChannelData().withUpdatedSendAsPeerId(PeerId(42))
                }
            })
            let low = try storeReactionMessage(account, peer: channel.id, id: 10, groupingKey: 80, forwarded: true)
            let high = try storeReactionMessage(account, peer: channel.id, id: 11, groupingKey: 80)
            let solo = try storeReactionMessage(account, peer: channel.id, id: 12)
            let missing = MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 90)
            let reactions: [UpdateMessageReaction] = [.builtin("👍"), .custom(fileId: 600, file: nil), .stars]
            XCTAssertEqual(reactions.map(\.reaction), [.builtin("👍"), .custom(600), .stars])
            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [], reactions: reactions, isLarge: true, storeAsRecentlyUsed: true)))
            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [high, solo, low, missing], reactions: reactions, isLarge: true, storeAsRecentlyUsed: true)))
            for id in [low, solo] {
                let pending = try XCTUnwrap(try readReactionMessage(account, id).attributes.compactMap { $0 as? PendingReactionsMessageAttribute }.first)
                XCTAssertEqual(pending.accountPeerId, account.peerId)
                XCTAssertEqual(pending.reactions, [.init(value: .stars, sendAsPeerId: PeerId(42))])
                XCTAssertTrue(pending.isLarge)
                XCTAssertTrue(pending.storeAsRecentlyUsed)
                XCTAssertFalse(pending.isTags)
                XCTAssertTrue(try first(account.postbox.transaction { $0.getPendingMessageAction(type: .updateReaction, id: id) is UpdateMessageReactionsAction }))
            }
            for id in [high, missing] {
                XCTAssertNil(try first(account.postbox.transaction { $0.getPendingMessageAction(type: .updateReaction, id: id) }))
            }
            XCTAssertEqual(try readReactionMessage(account, low).forwardInfo?.authorSignature, "Fixture source")
            XCTAssertEqual(try recentReactions(account), [.stars, .builtin("👍")])
            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [low], reactions: [.builtin("👋")], isLarge: false, storeAsRecentlyUsed: false)))
            let updated = try readReactionMessage(account, low).attributes.compactMap { $0 as? PendingReactionsMessageAttribute }
            XCTAssertEqual(updated.count, 1)
            XCTAssertEqual(updated.first?.reactions, [.init(value: .builtin("👋"), sendAsPeerId: PeerId(42))])
            XCTAssertEqual(try recentReactions(account), [.stars, .builtin("👍")])
            let expected: [Data] = []
            XCTAssertEqual(engine.payloads("messages.sendReaction"), expected)
        }
    }

    func testAddingReactionsRetainsDistinctEffectiveValuesAndSavedTagsStayOutOfRecents() throws {
        try withAccount { account, _ in
            try storeReactionPeers([fixtureUser(1000).withUpdatedFlags([.isPremium]), fixtureUser(51)], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: .dictionary(["reactions_user_max_premium": .number(4)]), hash: 1)))
            })
            let existing = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [
                MessageReaction(value: .builtin("👍"), count: 2, chosenOrder: 0),
                MessageReaction(value: .builtin("👋"), count: 1, chosenOrder: nil),
                MessageReaction(value: .custom(402), count: 1, chosenOrder: nil),
                MessageReaction(value: .stars, count: 2, chosenOrder: nil)
            ], recentPeers: [], topPeers: [])
            let message = try storeReactionMessage(account, peer: PeerId(51), id: 20, attributes: [existing])
            let saved = try storeReactionMessage(account, peer: account.peerId, id: 21)
            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [message], reactions: [.builtin("👍")], isLarge: false, storeAsRecentlyUsed: true, add: true)))
            let pending = try XCTUnwrap(try readReactionMessage(account, message).attributes.compactMap { $0 as? PendingReactionsMessageAttribute }.first)
            XCTAssertEqual(pending.reactions.map(\.value), [.builtin("👍"), .builtin("👋"), .custom(402), .stars])
            XCTAssertEqual(pending.reactions.map(\.sendAsPeerId), Array(repeating: Optional(account.peerId), count: 4))
            XCTAssertEqual(try recentReactions(account), [.stars, .builtin("👋")])

            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [saved], reactions: [.builtin("💬")], isLarge: false, storeAsRecentlyUsed: true)))
            let tag = try XCTUnwrap(try readReactionMessage(account, saved).attributes.compactMap { $0 as? PendingReactionsMessageAttribute }.first)
            XCTAssertTrue(tag.isTags)
            XCTAssertEqual(tag.reactions.map(\.value), [.builtin("💬")])
            XCTAssertEqual(try recentReactions(account), [.stars, .builtin("👋")])
        }
    }

    func testCustomReactionStoresItsMediaAndReusesTheCachedFileInRecents() throws {
        try withAccount { account, _ in
            let peer = PeerId(53)
            try seedUsers([53], in: account)
            let firstMessage = try storeReactionMessage(account, peer: peer, id: 22)
            let secondMessage = try storeReactionMessage(account, peer: peer, id: 23)
            let fileId = MediaId(namespace: Namespaces.Media.CloudFile, id: 990)
            let file = TelegramMediaFile(fileId: fileId, partialReference: nil, resource: LocalFileMediaResource(fileId: 990),
                                         previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                         mimeType: "image/webp", size: 15, attributes: [], alternativeRepresentations: [])

            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [firstMessage], reactions: [.custom(fileId: 990, file: file)], isLarge: false, storeAsRecentlyUsed: true)))
            let stored = try first(account.postbox.transaction { $0.getMedia(fileId) as? TelegramMediaFile })
            XCTAssertEqual(stored?.fileId, fileId)
            XCTAssertEqual(stored?.size, 15)

            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [secondMessage], reactions: [.builtin("👋")], isLarge: false, storeAsRecentlyUsed: true)))
            XCTAssertEqual(try recentReactions(account).first, .builtin("👋"))
            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [secondMessage], reactions: [.custom(fileId: 990, file: nil)], isLarge: false, storeAsRecentlyUsed: true)))
            let recent = try recentReactions(account)
            XCTAssertEqual(recent.count, 2)
            XCTAssertEqual(recent.last, .builtin("👋"))
            guard case let .custom(media)? = recent.first else {
                XCTFail("Expected the cached custom reaction at the head of recents")
                return
            }
            XCTAssertEqual(media._parse().fileId, fileId)
            XCTAssertEqual(media._parse().mimeType, "image/webp")
        }
    }

    func testReactionSettingsSerializeAndPersistOnSuccessAndChatNotModified() throws {
        try withAccount { account, engine in
            let channel = reactionChannel(61)
            let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(62)), title: "Fixture Group", photo: [], participantCount: 8, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
            let user = fixtureUser(63)
            try storeReactionPeers([channel, group, user], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [channel.id, group.id, user.id]) { id, _ in
                    if id == channel.id { return CachedChannelData() }
                    if id == group.id { return CachedGroupData() }
                    return CachedUserData().withUpdatedIsBlocked(true)
                }
            })
            let all = PeerReactionSettings(allowedReactions: .all, maxReactionCount: 4, starsAllowed: true)
            let list = PeerReactionSettings(allowedReactions: .limited([.builtin("👋"), .custom(9007199254740993), .stars]), maxReactionCount: nil, starsAllowed: false)
            let none = PeerReactionSettings(allowedReactions: .empty, maxReactionCount: nil, starsAllowed: nil)
            engine.enqueue("messages.setChatAvailableReactions", [.value(reactionUpdates), .error("CHAT_NOT_MODIFIED"), .error("BOOSTS_REQUIRED"), .error("UNRELATED"), .value(reactionUpdates), .value(reactionUpdates)])
            XCTAssertTrue(try terminal(_internal_updatePeerReactionSettings(account: account, peerId: channel.id, reactionSettings: all)))
            XCTAssertTrue(try terminal(_internal_updatePeerReactionSettings(account: account, peerId: group.id, reactionSettings: list)))
            XCTAssertEqual(try reactionError(_internal_updatePeerReactionSettings(account: account, peerId: channel.id, reactionSettings: none)), "boostRequired")
            XCTAssertEqual(try reactionError(_internal_updatePeerReactionSettings(account: account, peerId: group.id, reactionSettings: none)), "generic")
            XCTAssertEqual(try reactionSettings(channel.id, in: account), all)
            XCTAssertEqual(try reactionSettings(group.id, in: account), list)
            XCTAssertEqual(try reactionError(_internal_updatePeerReactionSettings(account: account, peerId: PeerId(999), reactionSettings: all)), "generic")
            XCTAssertTrue(try terminal(_internal_updatePeerReactionSettings(account: account, peerId: user.id, reactionSettings: none)))
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: user.id) as? CachedUserData)?.isBlocked }), true)
            XCTAssertTrue(try terminal(_internal_updatePeerReactionSettings(account: account, peerId: channel.id, reactionSettings: none)))
            XCTAssertEqual(try reactionSettings(channel.id, in: account), none)

            let groupInput = wireWords(0x35a95cb9) + wireLong(62)
            let empty = wireWords(0xeafc32bc)
            let expected: [Data] = [
                wireWords(0x864b2581, 3) + reactionChannelInput(61) + wireWords(0x52928bca, 0, 4, 0x997275b5),
                wireWords(0x864b2581, 2) + groupInput + wireWords(0x661d4037) + wireVector([reactionEmoji("👋"), reactionCustom(9007199254740993), wireWords(0x523da4eb)]) + wireWords(0xbc799737),
                wireWords(0x864b2581, 0) + reactionChannelInput(61) + empty,
                wireWords(0x864b2581, 0) + groupInput + empty,
                wireWords(0x864b2581, 0) + reactionUserInput(63) + empty,
                wireWords(0x864b2581, 0) + reactionChannelInput(61) + empty
            ]
            XCTAssertEqual(engine.payloads("messages.setChatAvailableReactions"), expected)
        }
    }

    func testDefaultReactionSendsEveryWireVariantAndCompletesOnRPCError() throws {
        try withAccount { account, engine in
            engine.enqueue("messages.setDefaultReaction", [.value(wireWords(0x997275b5)), .error("REACTION_INVALID"), .value(wireWords(0xbc799737))])
            for value in [MessageReaction.Reaction.builtin("👍"), .custom(9007199254740993), .stars] {
                XCTAssertTrue(try terminal(_internal_updateDefaultReaction(account: account, reaction: value)))
            }
            let expected: [Data] = [reactionEmoji("👍"), reactionCustom(9007199254740993), wireWords(0x523da4eb)].map { wireWords(0x4f47a016) + $0 }
            XCTAssertEqual(engine.payloads("messages.setDefaultReaction"), expected)
        }
    }

    func testLocalReactionListUsesReadTimestampsAndDiscardsIncompleteRows() {
        let firstPeer = EnginePeer(fixtureUser(71))
        let secondPeer = EnginePeer(fixtureUser(72))
        let aggregate = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [
            MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: 0),
            MessageReaction(value: .custom(41), count: 1, chosenOrder: nil)
        ], recentPeers: [
            .init(value: .builtin("👍"), isLarge: false, isUnseen: false, isMy: true, peerId: firstPeer.id, timestamp: nil),
            .init(value: .custom(41), isLarge: false, isUnseen: false, isMy: false, peerId: secondPeer.id, timestamp: 17)
        ], topPeers: [])
        let stats = MessageReadStats(reactionCount: 2, peers: [firstPeer, secondPeer], readTimestamps: [firstPeer.id: 15, secondPeer.id: 16])
        let complete = reactionEngineMessage(peer: PeerId(70), id: 30, attributes: [aggregate], peers: [firstPeer.id: firstPeer, secondPeer.id: secondPeer])
        let incomplete = reactionEngineMessage(peer: PeerId(70), id: 30, attributes: [aggregate], peers: [firstPeer.id: firstPeer])

        let fallback = EngineMessageReactionListContext.Item(peer: firstPeer, reaction: .builtin("👍"), timestamp: 15, timestampIsReaction: false)
        let stamped = EngineMessageReactionListContext.Item(peer: secondPeer, reaction: .custom(41), timestamp: 17, timestampIsReaction: true)
        let all = EngineMessageReactionListContext.State(message: complete, readStats: stats, reaction: nil)
        XCTAssertEqual(all, .init(hasOutgoingReaction: true, totalCount: 2, items: [fallback, stamped], canLoadMore: false))
        XCTAssertEqual(EngineMessageReactionListContext.State(message: complete, readStats: stats, reaction: .custom(41)), .init(hasOutgoingReaction: false, totalCount: 1, items: [stamped], canLoadMore: false))
        XCTAssertEqual(EngineMessageReactionListContext.State(message: incomplete, readStats: stats, reaction: nil), .init(hasOutgoingReaction: true, totalCount: 2, items: [], canLoadMore: true))
        XCTAssertEqual(EngineMessageReactionListContext.State(message: incomplete, readStats: nil, reaction: .stars), .init(hasOutgoingReaction: false, totalCount: 0, items: [], canLoadMore: false))
        XCTAssertNotEqual(fallback, .init(peer: secondPeer, reaction: .builtin("👍"), timestamp: 15, timestampIsReaction: false))
        XCTAssertNotEqual(fallback, .init(peer: firstPeer, reaction: .custom(41), timestamp: 15, timestampIsReaction: false))
        XCTAssertNotEqual(fallback, .init(peer: firstPeer, reaction: .builtin("👍"), timestamp: 16, timestampIsReaction: false))
        XCTAssertNotEqual(fallback, .init(peer: firstPeer, reaction: .builtin("👍"), timestamp: 15, timestampIsReaction: true))
    }

    func testReactionListPaginatesDeduplicatesAndRetainsDistinctReactionsPerPeer() throws {
        try withAccount { account, engine in
            try seedUsers([70, 71, 72], in: account)
            let initial = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 8, chosenOrder: 0)], recentPeers: [], topPeers: [])
            let message = reactionEngineMessage(peer: PeerId(70), id: 31, attributes: [initial])
            engine.enqueue("messages.getMessageReactionsList", [
                .value(reactionList([
                    reactionPeerEntry(71, 10, reactionEmoji("👍")), reactionPeerEntry(71, 11, reactionEmoji("👍")),
                    reactionPeerEntry(999, 12, reactionEmoji("👍")), reactionPeerEntry(72, 13, wireWords(0x79f5d419))
                ], count: 8, nextOffset: "next")),
                .value(reactionList([
                    reactionPeerEntry(71, 20, reactionEmoji("👍")), reactionPeerEntry(71, 21, reactionCustom(42)),
                    reactionPeerEntry(72, 22, wireWords(0x523da4eb))
                ], count: 99)),
                .error("MESSAGE_ID_INVALID")
            ])
            let context = EngineMessageReactionListContext(account: account, message: message, readStats: nil, reaction: nil)
            let page = try first(context.state)
            XCTAssertTrue(page.hasOutgoingReaction)
            XCTAssertTrue(page.canLoadMore)
            XCTAssertEqual(page.totalCount, 8)
            XCTAssertEqual(page.items.map { $0.peer.id }, [PeerId(71)])
            XCTAssertEqual(page.items.map(\.timestamp), [10])
            context.loadMore()
            let finished = try first(context.state |> filter { !$0.canLoadMore })
            XCTAssertEqual(finished.totalCount, 3)
            XCTAssertEqual(finished.items.map { $0.peer.id }, [PeerId(71), PeerId(71), PeerId(72)])
            XCTAssertEqual(finished.items.map(\.reaction), [.builtin("👍"), .custom(42), .stars])
            XCTAssertEqual(finished.items.map(\.timestamp), [10, 21, 22])
            XCTAssertTrue(finished.items.allSatisfy(\.timestampIsReaction))

            let filtered = EngineMessageReactionListContext(account: account, message: message, readStats: nil, reaction: .builtin("👍"))
            XCTAssertEqual(try first(filtered.state), .init(hasOutgoingReaction: true, totalCount: 0, items: [], canLoadMore: false))
            let expected: [Data] = [
                wireWords(0x461b3f48, 0) + reactionUserInput(70) + wireWords(31, 50),
                wireWords(0x461b3f48, 2) + reactionUserInput(70) + wireWords(31) + reactionText("next") + wireWords(100),
                wireWords(0x461b3f48, 1) + reactionUserInput(70) + wireWords(31) + reactionEmoji("👍") + wireWords(50)
            ]
            XCTAssertEqual(engine.payloads("messages.getMessageReactionsList"), expected)
        }
    }

    func testReactionListStopsForMissingPeersAndNonCloudMessages() throws {
        try withAccount { account, engine in
            try seedUsers([73], in: account)
            let pending = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: nil)], recentPeers: [], topPeers: [])
            let missing = reactionEngineMessage(peer: PeerId(999), id: 32, attributes: [pending])
            let local = reactionEngineMessage(peer: PeerId(73), id: 32, namespace: Namespaces.Message.Local, attributes: [pending])
            for message in [missing, local] {
                let context = EngineMessageReactionListContext(account: account, message: message, readStats: nil, reaction: nil)
                XCTAssertEqual(try first(context.state), .init(hasOutgoingReaction: false, totalCount: 0, items: [], canLoadMore: false))
            }
            let expected: [Data] = []
            XCTAssertEqual(engine.payloads("messages.getMessageReactionsList"), expected)
        }
    }

    func testPendingReactionSendCommitsOrRollsBackAndClearsAction() throws {
        try withAccount { account, engine in
            try seedUsers([81, 1000], in: account)
            let baseline = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: .builtin("👋"), count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])
            let successful = try storeReactionMessage(account, peer: PeerId(81), id: 40, forwarded: true, attributes: [baseline])
            let rejected = try storeReactionMessage(account, peer: PeerId(81), id: 41, forwarded: true, attributes: [baseline])
            let local = try storeReactionMessage(account, peer: PeerId(81), id: 42, namespace: Namespaces.Message.Local, attributes: [baseline])
            engine.enqueue("messages.sendReaction", [.value(reactionUpdates), .error("REACTION_INVALID"), .value(reactionUpdates)])
            let worker = managedApplyPendingMessageReactionsActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start()
            defer { worker.dispose() }

            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [successful], reactions: [.builtin("👍")], isLarge: true, storeAsRecentlyUsed: true)))
            try awaitReactionActionRemoval(.updateReaction, id: successful, account: account)
            let sent = try readReactionMessage(account, successful)
            XCTAssertEqual(sent.reactionsAttribute?.reactions.map(\.value), [.builtin("👍")])
            XCTAssertEqual(sent.reactionsAttribute?.reactions.map(\.count), [1])
            XCTAssertEqual(sent.reactionsAttribute?.reactions.map(\.isSelected), [true])
            XCTAssertNil(sent.attributes.first { $0 is PendingReactionsMessageAttribute })
            XCTAssertEqual(sent.forwardInfo?.authorSignature, "Fixture source")

            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [rejected], reactions: [.custom(fileId: 209, file: nil)], isLarge: false, storeAsRecentlyUsed: false)))
            try awaitReactionActionRemoval(.updateReaction, id: rejected, account: account)
            XCTAssertEqual(try readReactionMessage(account, rejected).reactionsAttribute, baseline)
            XCTAssertNil(try readReactionMessage(account, rejected).attributes.first { $0 is PendingReactionsMessageAttribute })
            XCTAssertEqual(try readReactionMessage(account, rejected).forwardInfo?.authorSignature, "Fixture source")

            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [successful], reactions: [], isLarge: true, storeAsRecentlyUsed: true)))
            try awaitReactionActionRemoval(.updateReaction, id: successful, account: account)
            XCTAssertNil(try readReactionMessage(account, successful).reactionsAttribute)
            XCTAssertTrue(try terminal(updateMessageReactionsInteractively(account: account, messageIds: [local], reactions: [.builtin("👍")], isLarge: false, storeAsRecentlyUsed: false)))
            try awaitReactionActionRemoval(.updateReaction, id: local, account: account)
            XCTAssertEqual(try readReactionMessage(account, local).reactionsAttribute, baseline)

            let expected: [Data] = [
                wireWords(0xd30d78d4, 7) + reactionUserInput(81) + wireWords(40) + wireVector([reactionEmoji("👍")]),
                wireWords(0xd30d78d4, 1) + reactionUserInput(81) + wireWords(41) + wireVector([reactionCustom(209)]),
                wireWords(0xd30d78d4, 0) + reactionUserInput(81) + wireWords(40)
            ]
            XCTAssertEqual(engine.payloads("messages.sendReaction"), expected)
        }
    }

    func testQueuedStarsRespectTopPeerAndOverridePrivacyAndCanBeCancelled() throws {
        try withAccount { account, engine in
            try seedUsers([83, 84, 1000], in: account)
            XCTAssertEqual(try first(account.postbox.transaction { _internal_getStarsReactionDefaultPrivacy(transaction: $0) }), .default)
            _ = try first(account.postbox.transaction { _internal_setStarsReactionDefaultPrivacy(privacy: .peer(PeerId(84)), transaction: $0) })
            let fixtures: [(PeerId?, Bool, TelegramPaidReactionPrivacy)] = [
                (PeerId(1000), true, .anonymous), (PeerId(1000), false, .default),
                (PeerId(83), false, .peer(PeerId(83))), (nil, false, .anonymous)
            ]
            for (index, fixture) in fixtures.enumerated() {
                let top = ReactionsMessageAttribute.TopPeer(peerId: fixture.0, count: 2, isTop: true, isMy: true, isAnonymous: fixture.1)
                let baseline = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: .stars, count: 2, chosenOrder: -1)], recentPeers: [], topPeers: [top])
                let id = try storeReactionMessage(account, peer: PeerId(83), id: 50 + Int32(index), forwarded: true, attributes: [baseline])
                XCTAssertEqual(try first(_internal_sendStarsReactionsInteractively(account: account, messageId: id, count: 3, privacy: nil)), fixture.2)
                let pending = try XCTUnwrap(try readReactionMessage(account, id).attributes.compactMap { $0 as? PendingStarsReactionsMessageAttribute }.first)
                XCTAssertEqual(pending.count, 3)
                XCTAssertEqual(pending.privacy, fixture.2)
                XCTAssertEqual(pending.accountPeerId, account.peerId)
                XCTAssertTrue(try first(account.postbox.transaction { $0.getPendingMessageAction(type: .sendStarsReaction, id: id) is SendStarsReactionsAction }))
                XCTAssertTrue(try terminal(cancelPendingSendStarsReactionInteractively(account: account, messageId: id)))
                XCTAssertEqual(try readReactionMessage(account, id).reactionsAttribute, baseline)
                XCTAssertNil(try readReactionMessage(account, id).attributes.first { $0 is PendingStarsReactionsMessageAttribute })
                XCTAssertEqual(try readReactionMessage(account, id).forwardInfo?.authorSignature, "Fixture source")
                XCTAssertNil(try first(account.postbox.transaction { $0.getPendingMessageAction(type: .sendStarsReaction, id: id) }))
            }

            let id = try storeReactionMessage(account, peer: PeerId(83), id: 54)
            XCTAssertEqual(try first(_internal_sendStarsReactionsInteractively(account: account, messageId: id, count: 4, privacy: nil)), .peer(PeerId(84)))
            XCTAssertEqual(try first(_internal_sendStarsReactionsInteractively(account: account, messageId: id, count: 2, privacy: .anonymous)), .anonymous)
            XCTAssertEqual(try first(_internal_sendStarsReactionsInteractively(account: account, messageId: id, count: 1, privacy: nil)), .anonymous)
            let accumulated = try readReactionMessage(account, id).attributes.compactMap { $0 as? PendingStarsReactionsMessageAttribute }
            XCTAssertEqual(accumulated.map(\.count), [7])
            XCTAssertEqual(accumulated.map(\.privacy), [.anonymous])
            XCTAssertEqual(try first(account.postbox.transaction { _internal_getStarsReactionDefaultPrivacy(transaction: $0) }), .anonymous)
            let expected: [Data] = []
            XCTAssertEqual(engine.payloads("messages.sendPaidReaction"), expected)
        }
    }

    func testChangingStarsPrivacyUpdatesOnlyMyTopPeerAndSkipsUnresolvableRequests() throws {
        try withAccount { account, engine in
            try seedUsers([85, 86, 1000], in: account)
            let mine = ReactionsMessageAttribute.TopPeer(peerId: PeerId(1000), count: 2, isTop: true, isMy: true, isAnonymous: false)
            let other = ReactionsMessageAttribute.TopPeer(peerId: PeerId(85), count: 3, isTop: true, isMy: false, isAnonymous: false)
            let reactions = [MessageReaction(value: .stars, count: 5, chosenOrder: -1)]
            let local = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: reactions, recentPeers: [], topPeers: [other, mine])
            let id = try storeReactionMessage(account, peer: PeerId(85), id: 55, forwarded: true, attributes: [local])
            engine.enqueue("messages.togglePaidReactionPrivacy", [.value(wireWords(0x997275b5)), .error("UNRELATED"), .value(wireWords(0xbc799737))])
            let fixtures: [(TelegramPaidReactionPrivacy, PeerId?, Bool)] = [
                (.anonymous, nil, true), (.default, account.peerId, false), (.peer(PeerId(86)), PeerId(86), false), (.peer(PeerId(999)), PeerId(999), false)
            ]
            for (privacy, peer, anonymous) in fixtures {
                XCTAssertTrue(try terminal(_internal_updateStarsReactionPrivacy(account: account, messageId: id, privacy: privacy)))
                let stored = try XCTUnwrap(try readReactionMessage(account, id).reactionsAttribute)
                XCTAssertEqual(stored.reactions, reactions)
                XCTAssertEqual(stored.topPeers, [other, .init(peerId: peer, count: 2, isTop: true, isMy: true, isAnonymous: anonymous)])
                XCTAssertEqual(try first(account.postbox.transaction { _internal_getStarsReactionDefaultPrivacy(transaction: $0) }), privacy)
            }
            let absent = MessageId(peerId: PeerId(999), namespace: Namespaces.Message.Cloud, id: 56)
            XCTAssertTrue(try terminal(_internal_updateStarsReactionPrivacy(account: account, messageId: absent, privacy: .default)))
            XCTAssertEqual(try first(account.postbox.transaction { _internal_getStarsReactionDefaultPrivacy(transaction: $0) }), .default)

            let prefix = wireWords(0x435885b5) + reactionUserInput(85) + wireWords(55)
            let expected: [Data] = [prefix + wireWords(0x1f0c1ad9), prefix + wireWords(0x206ad49e), prefix + wireWords(0xdc6cfcf0) + reactionUserInput(86)]
            XCTAssertEqual(engine.payloads("messages.togglePaidReactionPrivacy"), expected)
        }
    }

    func testManagedPaidReactionsSendAccumulatedCountAndRollBackRejectedDraft() throws {
        try withAccount { account, engine in
            try seedUsers([87, 88, 1000], in: account)
            let success = try storeReactionMessage(account, peer: PeerId(87), id: 60, forwarded: true)
            let failed = try storeReactionMessage(account, peer: PeerId(87), id: 61, forwarded: true)
            let noPrivacyPeer = try storeReactionMessage(account, peer: PeerId(87), id: 62)
            let missing = try storeReactionMessage(account, peer: PeerId(87), id: 63, namespace: Namespaces.Message.Local)
            engine.enqueue("messages.sendPaidReaction", [.value(reactionUpdates), .error("BALANCE_TOO_LOW"), .value(reactionUpdates)])
            let worker = managedApplyPendingMessageStarsReactionsActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start()
            defer { worker.dispose() }

            XCTAssertEqual(try first(_internal_sendStarsReactionsInteractively(account: account, messageId: success, count: 3, privacy: .peer(PeerId(88)))), .peer(PeerId(88)))
            XCTAssertEqual(try first(_internal_sendStarsReactionsInteractively(account: account, messageId: success, count: 2, privacy: nil)), .peer(PeerId(88)))
            try forcePaidReaction(account, id: success)
            let stored = try readReactionMessage(account, success)
            XCTAssertEqual(stored.reactionsAttribute?.reactions, [MessageReaction(value: .stars, count: 5, chosenOrder: -1)])
            XCTAssertEqual(stored.reactionsAttribute?.topPeers, [.init(peerId: PeerId(88), count: 5, isTop: false, isMy: true, isAnonymous: false)])
            XCTAssertEqual(stored.forwardInfo?.authorSignature, "Fixture source")
            XCTAssertNil(stored.attributes.first { $0 is PendingStarsReactionsMessageAttribute })

            XCTAssertEqual(try first(_internal_sendStarsReactionsInteractively(account: account, messageId: failed, count: 4, privacy: .anonymous)), .anonymous)
            try forcePaidReaction(account, id: failed)
            XCTAssertNil(try readReactionMessage(account, failed).reactionsAttribute)
            XCTAssertNil(try readReactionMessage(account, failed).attributes.first { $0 is PendingStarsReactionsMessageAttribute })
            XCTAssertEqual(try readReactionMessage(account, failed).forwardInfo?.authorSignature, "Fixture source")

            for (id, privacy) in [(noPrivacyPeer, TelegramPaidReactionPrivacy.peer(PeerId(999))), (missing, .default)] {
                XCTAssertEqual(try first(_internal_sendStarsReactionsInteractively(account: account, messageId: id, count: 1, privacy: privacy)), privacy)
                try forcePaidReaction(account, id: id)
                XCTAssertNil(try readReactionMessage(account, id).attributes.first { $0 is PendingStarsReactionsMessageAttribute })
            }
            let additional = try storeReactionMessage(account, peer: PeerId(87), id: 64)
            XCTAssertEqual(try first(_internal_sendStarsReactionsInteractively(account: account, messageId: additional, count: 1, privacy: .default)), .default)
            try forcePaidReaction(account, id: additional)

            let actual = try engine.payloads("messages.sendPaidReaction").map { payload -> Data in
                let range = try XCTUnwrap(payload.count >= 44 ? 36..<44 : nil)
                var normalized = payload
                normalized.replaceSubrange(range, with: wireLong(0))
                return normalized
            }
            let prefix = wireWords(0x58bbcb50, 1) + reactionUserInput(87)
            let expected: [Data] = [
                prefix + wireWords(60, 5) + wireLong(0) + wireWords(0xdc6cfcf0) + reactionUserInput(88),
                prefix + wireWords(61, 4) + wireLong(0) + wireWords(0x1f0c1ad9),
                prefix + wireWords(64, 1) + wireLong(0) + wireWords(0x206ad49e)
            ]
            XCTAssertEqual(actual, expected)
        }
    }

    func testStarsPrivacyPreferenceMigratesLegacyBoolean() throws {
        for (legacy, expected) in [("true", TelegramPaidReactionPrivacy.anonymous), ("false", .default)] {
            let decoded = try JSONDecoder().decode(StarsReactionDefaultToPrivateData.self, from: Data("{\"isPrivate\":\(legacy)}".utf8))
            XCTAssertEqual(decoded.privacy, expected)
            let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
            XCTAssertNil(stored["isPrivate"])
            let privacy = try XCTUnwrap(stored["p"] as? [String: Any])
            XCTAssertEqual(Set(privacy.keys), legacy == "true" ? ["a"] : ["d"])
        }
    }

    private func reactionChannel(_ id: Int64) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: .personal(id + 2000), title: "Fixture Channel", username: nil,
            photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
            defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func reactionEngineMessage(peer: PeerId, id: Int32, namespace: MessageId.Namespace = Namespaces.Message.Cloud, attributes: [MessageAttribute], peers: [PeerId: EnginePeer] = [:]) -> EngineMessage {
        EngineMessage(stableId: UInt32(id), stableVersion: 1, id: MessageId(peerId: peer, namespace: namespace, id: id),
            globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 7200, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
            author: nil, text: "Fixture message", attributes: attributes, media: [], peers: peers,
            associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func storeReactionPeers(_ peers: [Peer], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        })
    }

    private func storeReactionMessage(_ account: Account, peer: PeerId, id: Int32, namespace: MessageId.Namespace = Namespaces.Message.Cloud, groupingKey: Int64? = nil, forwarded: Bool = false, attributes: [MessageAttribute] = []) throws -> MessageId {
        let messageId = MessageId(peerId: peer, namespace: namespace, id: id)
        let forward = forwarded ? StoreMessageForwardInfo(authorId: peer, sourceId: peer, sourceMessageId: nil, date: 400, authorSignature: "Fixture source", psaType: nil, flags: []) : nil
        let message = StoreMessage(id: messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: groupingKey, threadId: nil, timestamp: 7200 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: peer, text: "Fixture message", attributes: attributes, media: [])
        _ = try first(account.postbox.transaction { $0.addMessages([message], location: .UpperHistoryBlock) })
        return messageId
    }

    private func readReactionMessage(_ account: Account, _ id: MessageId) throws -> Message {
        try XCTUnwrap(first(account.postbox.transaction { $0.getMessage(id) }))
    }

    private func recentReactions(_ account: Account) throws -> [RecentReactionItem.Content] {
        try first(account.postbox.transaction { transaction in
            transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentReactions).compactMap { $0.contents.get(RecentReactionItem.self)?.content }
        })
    }

    private func reactionSettings(_ id: PeerId, in account: Account) throws -> PeerReactionSettings? {
        try first(account.postbox.transaction { transaction in
            let cache = transaction.getPeerCachedData(peerId: id)
            return (cache as? CachedChannelData)?.reactionSettings.knownValue ?? (cache as? CachedGroupData)?.reactionSettings.knownValue
        })
    }

    private func reactionError<T, E>(_ signal: Signal<T, E>) throws -> String {
        try first(signal
        |> map { _ in "unexpected value" }
        |> `catch` { error -> Signal<String, NoError> in .single(String(describing: error)) })
    }

    private func awaitReactionActionRemoval(_ type: PendingMessageActionType, id: MessageId, account: Account) throws {
        let actionsKey = PostboxViewKey.pendingMessageActions(type: type)
        _ = try first(account.postbox.combinedView(keys: [actionsKey]) |> filter { view in
            guard let actions = view.views[actionsKey] as? PendingMessageActionsView else { return false }
            return !actions.entries.contains { $0.id == id }
        })
    }

    private func forcePaidReaction(_ account: Account, id: MessageId) throws {
        for _ in 0..<2 {
            _ = try first(account.postbox.transaction { _ in true })
        }
        XCTAssertTrue(try terminal(_internal_forceSendPendingSendStarsReaction(account: account, messageId: id)))
        try awaitReactionActionRemoval(.sendStarsReaction, id: id, account: account)
    }
}
