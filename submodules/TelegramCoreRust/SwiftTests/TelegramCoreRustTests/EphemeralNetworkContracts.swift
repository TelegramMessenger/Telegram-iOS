import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let ephemeralGroup = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(63))
private let ephemeralInput = wireWords(0x35a95cb9) + wireLong(63)
private let ephemeralBot = wireWords(0xf21158c6) + wireLong(42) + wireLong(1042)
private let ephemeralSend = "ephemeral.sendMessage"
private let welcomeFetch = "ephemeral.getWelcomeMessages"
private let welcomeClear = "ephemeral.deleteAllWelcomeMessages"
private let welcomeCloud = Namespaces.Message.WelcomeMessageCloud
private let welcomeLocal = Namespaces.Message.WelcomeMessageLocal
private let temporaryLocal = Namespaces.Message.EphemeralLocal

private func transientId(_ id: Int32, _ space: Int32 = temporaryLocal, peer: PeerId = ephemeralGroup) -> MessageId {
    MessageId(peerId: peer, namespace: space, id: id)
}

private func ephemeralText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func ephemeralRecord(_ id: UInt32, _ text: String, welcome: Bool = true, receiver: Int64 = 42, channel: Bool = false) -> Data {
    var record = wireWords(0xfb9b5858, welcome ? 0x12a6 : 0x207, id, 0x59511722) + wireLong(1000)
    record.append(channel ? wireWords(0xa2a5371e) + wireLong(64) : wireWords(0x36c6019a) + wireLong(63))
    record.append(wireLong(receiver) + wireWords(17, 200) + ephemeralText(text))
    record.append(wireVector([wireWords(0xbd610bc9, 0, 2)]))
    return record
}

private func welcomePage(_ messages: [Data]) -> Data {
    wireWords(0x104fc872) + wireLong(101) + wireVector(messages)
}

private func shortEphemeral(_ message: Data) -> Data {
    wireWords(0x78d4dec1, 0x20bcbba1) + message + wireWords(201)
}

private func outgoingMarker(_ random: Int64, welcome: Bool = false, state: EphemeralOutgoingMessageAttribute.State = .failed, bot: Int64 = 42) -> EphemeralOutgoingMessageAttribute {
    EphemeralOutgoingMessageAttribute(botPeerId: PeerId(bot), randomId: random, state: state, isWelcomeTemplate: welcome)
}

final class EphemeralNetworkContracts: OfflineAccountCase {
    private func seed(_ account: Account) throws {
        try seedUsers([41, 42, 1000], in: account)
        let group = TelegramGroup(id: ephemeralGroup, title: "Welcome", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        _ = try first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: [group], update: { _, updated in updated })
            tx.updatePeerCachedData(peerIds: [group.id]) { _, _ in CachedGroupData().withUpdatedFlags([.translationHidden]) }
            tx.setPreferencesEntry(key: PreferencesKeys.pendingEphemeralSendPeers, value: PreferencesEntry(PendingEphemeralSendPeers(peerIds: [])))
        })
    }

    private func row(_ id: MessageId, _ attributes: [MessageAttribute] = [], thread: Int64? = nil, media: [Media] = [], flags: StoreMessageFlags = []) -> StoreMessage {
        StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 100,
            flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(1000), text: "Draft", attributes: attributes, media: media)
    }

    private func insert(_ rows: [StoreMessage], in account: Account) throws {
        _ = try first(account.postbox.transaction { tx in _ = tx.addMessages(rows, location: .Random) })
    }

    private func lookup(_ id: MessageId, in account: Account) throws -> Message? {
        try first(account.postbox.transaction { $0.getMessage(id) })
    }

    private func marker(_ id: MessageId, in account: Account) throws -> EphemeralOutgoingMessageAttribute {
        try XCTUnwrap(lookup(id, in: account)?.attributes.compactMap { $0 as? EphemeralOutgoingMessageAttribute }.first)
    }

    private func flags(_ account: Account) throws -> CachedGroupFlags {
        try XCTUnwrap(try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: ephemeralGroup) as? CachedGroupData)?.flags }))
    }

    private func pending(_ account: Account) throws -> [Int64]? {
        try first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.pendingEphemeralSendPeers)?.get(PendingEphemeralSendPeers.self)?.peerIds })
    }

    @MainActor
    func testRefreshPreservesStableIdentityWhileReplacingOnlyCloudWelcomeMessages() throws {
        try withAccount { account, network in
            try seed(account)
            let messages = TelegramEngine(account: account).messages
            let kept = transientId(10, welcomeCloud)
            let stale = transientId(11, welcomeCloud)
            let local = transientId(-1, welcomeLocal)
            try insert([row(kept), row(stale), row(local), row(transientId(10))], in: account)
            let before = try XCTUnwrap(lookup(kept, in: account))
            network.enqueue(welcomeFetch, [
                .value(welcomePage([ephemeralRecord(10, "Updated"), ephemeralRecord(12, "New")])),
                .value(wireWords(0x59ffdb31)), .error("DENIED"), .value(welcomePage([]))
            ])
            try first(messages.refreshWelcomeMessages(peerId: ephemeralGroup))
            XCTAssertNil(try lookup(stale, in: account))
            let updated = try XCTUnwrap(lookup(kept, in: account))
            XCTAssertEqual(updated.stableId, before.stableId)
            XCTAssertEqual(updated.text, "Updated")
            XCTAssertEqual(updated.author?.id, ephemeralGroup)
            XCTAssertEqual(updated.threadId, 17)
            XCTAssertEqual(updated.timestamp, 201)
            XCTAssertTrue(updated.flags.contains(.Incoming))
            XCTAssertTrue(updated.invertMedia)
            let template = try XCTUnwrap(updated.attributes.first as? EphemeralMessageAttribute)
            XCTAssertEqual(template.receiverId, 42)
            XCTAssertTrue(template.isWelcomeTemplate)
            XCTAssertTrue(template.isForwardingDisabled)
            XCTAssertNil(template.anchorMessageId)
            let entities = try XCTUnwrap(updated.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first)
            XCTAssertEqual(entities.entities, [MessageTextEntity(range: 0..<2, type: .Bold)])
            for _ in 0..<2 {
                XCTAssertTrue(try terminal(messages.refreshWelcomeMessages(peerId: ephemeralGroup)))
                XCTAssertEqual(try lookup(kept, in: account)?.stableId, before.stableId)
                XCTAssertEqual(try lookup(transientId(12, welcomeCloud), in: account)?.text, "New")
                XCTAssertEqual(try flags(account), [.hasWelcomeMessages, .translationHidden])
            }
            try first(messages.refreshWelcomeMessages(peerId: ephemeralGroup))
            XCTAssertNil(try lookup(kept, in: account))
            XCTAssertNil(try lookup(transientId(12, welcomeCloud), in: account))
            XCTAssertEqual(try lookup(local, in: account)?.text, "Draft")
            XCTAssertEqual(try lookup(transientId(10), in: account)?.text, "Draft")
            XCTAssertEqual(try flags(account), [.translationHidden])
            let expected: [Data] = Array(repeating: wireWords(0xdb9ac18d) + ephemeralInput + wireLong(0), count: 4)
            XCTAssertEqual(network.payloads(welcomeFetch), expected)
        }
    }

    @MainActor
    func testDeleteAllWaitsForTrueAndPreservesOtherNamespacesAndPeers() throws {
        try withAccount { account, network in
            try seed(account)
            let messages = TelegramEngine(account: account).messages
            let local = transientId(-9, welcomeLocal)
            let cloud = transientId(17, welcomeCloud)
            let others = [transientId(17), transientId(17, Namespaces.Message.Cloud), transientId(17, welcomeCloud, peer: PeerId(41))]
            try insert([row(local), row(cloud)] + others.map { row($0) }, in: account)
            _ = try first(account.postbox.transaction { tx in
                tx.updatePeerCachedData(peerIds: [ephemeralGroup]) { _, _ in CachedGroupData().withUpdatedFlags([.translationHidden, .hasWelcomeMessages]) }
            })
            network.enqueue(welcomeClear, [.value(wireWords(0xbc799737)), .error("DENIED"), .value(wireWords(0x997275b5))])
            XCTAssertTrue(try terminal(messages.refreshWelcomeMessages(peerId: PeerId(99))))
            XCTAssertTrue(try terminal(messages.deleteAllWelcomeMessages(peerId: PeerId(99))))
            XCTAssertTrue(network.payloads(welcomeFetch).isEmpty)
            for _ in 0..<2 {
                XCTAssertTrue(try terminal(messages.deleteAllWelcomeMessages(peerId: ephemeralGroup)))
                XCTAssertEqual(try flags(account), [.translationHidden, .hasWelcomeMessages])
                for id in [local, cloud] { XCTAssertEqual(try lookup(id, in: account)?.text, "Draft") }
            }
            try first(messages.deleteAllWelcomeMessages(peerId: ephemeralGroup))
            XCTAssertEqual(try flags(account), [.translationHidden])
            for id in [local, cloud] { XCTAssertNil(try lookup(id, in: account)) }
            for id in others { XCTAssertEqual(try lookup(id, in: account)?.text, "Draft") }
            let expected: [Data] = Array(repeating: wireWords(0x734f9721) + ephemeralInput, count: 3)
            XCTAssertEqual(network.payloads(welcomeClear), expected)
        }
    }

    @MainActor
    func testLaunchSweepFailsSendingRowsOnlyInIndexedChatsThenResetsTheIndex() throws {
        try withAccount { account, _ in
            try seed(account)
            let local = transientId(-9)
            let welcome = transientId(-10, welcomeLocal)
            let other = transientId(-11, peer: PeerId(41))
            let sent = transientId(13, welcomeCloud)
            let failed = transientId(-14)
            try insert([
                row(local, [outgoingMarker(9, state: .sending)], thread: 22, flags: [.Sending]),
                row(welcome, [outgoingMarker(10, welcome: true, state: .sending)], flags: [.Sending]),
                row(other, [outgoingMarker(11, state: .sending)], flags: [.Sending]),
                row(sent, [outgoingMarker(13, welcome: true, state: .sending)]),
                row(failed, [outgoingMarker(14)])
            ], in: account)
            let version = try XCTUnwrap(lookup(failed, in: account)).stableVersion
            _ = try first(account.postbox.transaction { tx in
                markPendingEphemeralSend(transaction: tx, peerId: ephemeralGroup)
                markPendingEphemeralSend(transaction: tx, peerId: ephemeralGroup)
            })
            XCTAssertEqual(try pending(account), [ephemeralGroup.toInt64()])
            try first(_internal_failStaleEphemeralOutgoingMessages(postbox: account.postbox))
            XCTAssertEqual(try pending(account), [])
            for id in [local, welcome] {
                XCTAssertEqual(try marker(id, in: account).state, .failed)
                let message = try XCTUnwrap(lookup(id, in: account))
                XCTAssertTrue(message.flags.intersection([.Failed, .Unsent, .Sending]).isEmpty)
                XCTAssertEqual(message.text, "Draft")
            }
            XCTAssertEqual(try lookup(local, in: account)?.threadId, 22)
            XCTAssertTrue(try marker(welcome, in: account).isWelcomeTemplate)
            XCTAssertEqual(try marker(other, in: account).state, .sending)
            XCTAssertEqual(try marker(sent, in: account).state, .sending)
            XCTAssertEqual(try lookup(failed, in: account)?.stableVersion, version)
            try first(_internal_failStaleEphemeralOutgoingMessages(postbox: account.postbox))
            XCTAssertEqual(try marker(other, in: account).state, .sending)
            _ = try first(account.postbox.transaction { tx in
                tx.setPreferencesEntry(key: PreferencesKeys.pendingEphemeralSendPeers, value: nil)
                markPendingEphemeralSend(transaction: tx, peerId: PeerId(41))
            })
            XCTAssertNil(try pending(account))
            try first(_internal_failStaleEphemeralOutgoingMessages(postbox: account.postbox))
            XCTAssertEqual(try pending(account), [])
        }
    }

    @MainActor
    func testRetryRejectsInvalidRowsBeforeMutationAndUnsupportedContentBeforeRpc() throws {
        try withAccount { account, network in
            try seed(account)
            let messages = TelegramEngine(account: account).messages
            let ids = [transientId(-1), transientId(-2), transientId(-3), transientId(4, welcomeCloud), transientId(-5, peer: PeerId(99))]
            try insert([
                row(ids[0]), row(ids[1], [outgoingMarker(0)]), row(ids[2], [outgoingMarker(3, bot: 99)]),
                row(ids[3], [outgoingMarker(4)]), row(ids[4], [outgoingMarker(5)])
            ], in: account)
            for id in ids {
                let version = try XCTUnwrap(lookup(id, in: account)).stableVersion
                XCTAssertNil(try first(messages.retryEphemeralOutgoingMessage(messageId: id)))
                XCTAssertEqual(try lookup(id, in: account)?.stableVersion, version)
            }
            XCTAssertNil(try first(_internal_sendEphemeralOutgoingMessage(account: account, messageId: transientId(-8))))
            XCTAssertEqual(try pending(account), [])
            let unsupported = transientId(-6)
            try insert([row(unsupported, [outgoingMarker(6, state: .sending)], media: [TelegramMediaAction(action: .historyScreenshot)])], in: account)
            XCTAssertEqual(try first(_internal_sendEphemeralOutgoingMessage(account: account, messageId: unsupported)), unsupported)
            XCTAssertEqual(try marker(unsupported, in: account).state, .failed)
            XCTAssertTrue(network.payloads(ephemeralSend).isEmpty)
        }
    }

    @MainActor
    func testRetryEncodesCrossPeerQuoteAndTaskThenRestoresFailureWithoutLosingMetadata() throws {
        try withAccount { account, network in
            try seed(account)
            let messages = TelegramEngine(account: account).messages
            let id = transientId(-7)
            let entity = MessageTextEntity(range: 0..<2, type: .Bold)
            let quote = EngineMessageReplyQuote(text: "Hi", offset: 9, entities: [entity], media: nil)
            let reply = ReplyMessageAttribute(messageId: transientId(65, Namespaces.Message.Cloud, peer: PeerId(41)), threadMessageId: nil, quote: quote, isQuote: true, innerSubject: .todoItem(15))
            let random: Int64 = 9007199254740993
            let attrs: [MessageAttribute] = [outgoingMarker(random), reply, InvertMediaMessageAttribute(), TextEntitiesMessageAttribute(entities: [entity])]
            try insert([row(id, attrs, thread: 23, flags: [.Failed])], in: account)
            network.enqueue(ephemeralSend, [.error("DENIED")])
            XCTAssertEqual(try first(messages.retryEphemeralOutgoingMessage(messageId: id)), id)
            var request = wireWords(0xf3d2c453, 0x162) + ephemeralInput + ephemeralBot + ephemeralText("Draft")
            let entities = wireVector([wireWords(0xbd610bc9, 0, 2)])
            request.append(entities + wireLong(random))
            request.append(wireWords(0x75c1ad70, 0x5f, 65, 23, 0xdde8a54c) + wireLong(41) + wireLong(1041))
            request.append(ephemeralText("Hi") + entities + wireWords(9, 15))
            let expected: [Data] = [request]
            XCTAssertEqual(network.payloads(ephemeralSend), expected)
            XCTAssertEqual(try pending(account), [ephemeralGroup.toInt64()])
            let stored = try XCTUnwrap(lookup(id, in: account))
            XCTAssertEqual(stored.threadId, 23)
            XCTAssertEqual(stored.text, "Draft")
            XCTAssertTrue(stored.flags.intersection([.Failed, .Sending, .Unsent]).isEmpty)
            let retained = try XCTUnwrap(stored.attributes.compactMap { $0 as? ReplyMessageAttribute }.first)
            XCTAssertEqual(retained.quote, quote)
            XCTAssertEqual(retained.innerSubject, .todoItem(15))
            let state = try marker(id, in: account)
            XCTAssertEqual(state.state, .failed)
            XCTAssertEqual(state.randomId, random)
            XCTAssertEqual(state.botPeerId, PeerId(42))
        }
    }

    @MainActor
    func testReplyVariantsAndWrongReceiverResponsesLeaveEachOriginalPendingIdFailed() throws {
        try withAccount { account, network in
            try seed(account)
            let messages = TelegramEngine(account: account).messages
            let bad = shortEphemeral(ephemeralRecord(97, "Other", welcome: false, receiver: 41))
            let empty = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(100, 0)
            let subjects = [
                transientId(77), transientId(0), transientId(79, Namespaces.Message.Local),
                transientId(80, Namespaces.Message.Cloud, peer: PeerId(99)), transientId(81, Namespaces.Message.Cloud)
            ]
            let replies: [Data] = [wireWords(0x4119b95e, 77), Data(), Data(), Data(), wireWords(0x75c1ad70, 128, 81, 0x00020102)]
            network.enqueue(ephemeralSend, [.value(bad), .value(empty), .value(empty), .value(empty), .value(empty)])
            var expected: [Data] = []
            for (i, subject) in subjects.enumerated() {
                let id = transientId(-10 - Int32(i))
                let reply = ReplyMessageAttribute(messageId: subject, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: .pollOption(Data([1, 2])))
                let random = Int64(100 + i)
                try insert([row(id, [outgoingMarker(random), reply])], in: account)
                XCTAssertEqual(try first(messages.retryEphemeralOutgoingMessage(messageId: id)), id)
                XCTAssertEqual(try marker(id, in: account).state, .failed)
                let retained = try XCTUnwrap(lookup(id, in: account)?.attributes.compactMap { $0 as? ReplyMessageAttribute }.first)
                XCTAssertEqual(retained.messageId, subject)
                XCTAssertEqual(retained.innerSubject, .pollOption(Data([1, 2])))
                var request = wireWords(0xf3d2c453, replies[i].isEmpty ? 256 : 288) + ephemeralInput + ephemeralBot
                request.append(ephemeralText("Draft") + wireLong(random) + replies[i])
                expected.append(request)
            }
            XCTAssertEqual(network.payloads(ephemeralSend), expected)
            XCTAssertEqual(try pending(account), [ephemeralGroup.toInt64()])
        }
    }

    @MainActor
    func testContactSendReplacesLocalMessageWithMatchingOutgoingServerMessage() throws {
        try withAccount { account, network in
            try seed(account)
            let id = transientId(-4)
            let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lee", phoneNumber: "123", peerId: nil, vCardData: nil)
            try insert([row(id, [outgoingMarker(74, state: .sending)], media: [contact], flags: [.Sending])], in: account)
            network.enqueue(ephemeralSend, [.value(shortEphemeral(ephemeralRecord(74, "Server", welcome: false)))])
            let server = transientId(74)
            XCTAssertEqual(try first(_internal_sendEphemeralOutgoingMessage(account: account, messageId: id)), server)
            var request = wireWords(0xf3d2c453, 260) + ephemeralInput + ephemeralBot + ephemeralText("Draft")
            request.append(wireWords(0xf8ab7dfb) + ephemeralText("123") + ephemeralText("Ada") + ephemeralText("Lee"))
            request.append(ephemeralText("") + wireLong(74))
            let expected: [Data] = [request]
            XCTAssertEqual(network.payloads(ephemeralSend), expected)
            XCTAssertNil(try lookup(id, in: account))
            let stored = try XCTUnwrap(lookup(server, in: account))
            XCTAssertEqual(stored.author?.id, account.peerId)
            XCTAssertEqual(stored.text, "Server")
            XCTAssertEqual(stored.timestamp, 200)
            XCTAssertEqual(stored.threadId, 17)
            XCTAssertFalse(stored.flags.contains(.Incoming))
            XCTAssertTrue(stored.media.isEmpty)
            XCTAssertFalse(stored.attributes.contains { $0 is EphemeralOutgoingMessageAttribute })
            XCTAssertEqual((stored.attributes.first as? EphemeralMessageAttribute)?.receiverId, 42)
        }
    }

    @MainActor
    func testWelcomeRetryMatchesShortAndFullUpdateFormsAndReconcilesExistingServerRows() throws {
        try withAccount { account, network in
            try seed(account)
            let messages = TelegramEngine(account: account).messages
            let firstUpdate = shortEphemeral(ephemeralRecord(51, "Short"))
            let secondUpdate = wireWords(0x20bcbba1) + ephemeralRecord(52, "Full")
            let thirdUpdate = wireWords(0x20bcbba1) + ephemeralRecord(53, "Combined")
            let peers = wireVector([]) + wireVector([])
            let full = wireWords(0x74ae4240) + wireVector([secondUpdate]) + peers + wireWords(201, 0)
            let combined = wireWords(0x725b04c3) + wireVector([thirdUpdate]) + peers + wireWords(202, 0, 0)
            network.enqueue(ephemeralSend, [.value(firstUpdate), .value(full), .value(combined)])
            try insert([row(transientId(52, welcomeCloud))], in: account)
            var expected: [Data] = []
            for (i, text) in ["Short", "Full", "Combined"].enumerated() {
                let local = transientId(-51 - Int32(i), welcomeLocal)
                let server = transientId(51 + Int32(i), welcomeCloud)
                let random = Int64(151 + i)
                try insert([row(local, [outgoingMarker(random, welcome: true, bot: 99)])], in: account)
                XCTAssertEqual(try first(messages.retryEphemeralOutgoingMessage(messageId: local)), server)
                let request = wireWords(0xf3d2c453, 384) + ephemeralInput + wireWords(0xb98886cf)
                expected.append(request + ephemeralText("Draft") + wireLong(random))
                XCTAssertNil(try lookup(local, in: account))
                let stored = try XCTUnwrap(lookup(server, in: account))
                XCTAssertEqual(stored.text, text)
                XCTAssertEqual(stored.author?.id, ephemeralGroup)
                XCTAssertEqual((stored.attributes.first as? EphemeralMessageAttribute)?.isWelcomeTemplate, true)
                XCTAssertFalse(stored.attributes.contains { $0 is EphemeralOutgoingMessageAttribute })
                XCTAssertEqual(try flags(account), [.translationHidden, .hasWelcomeMessages])
            }
            XCTAssertEqual(network.payloads(ephemeralSend), expected)
        }
    }

    @MainActor
    func testRevertDeletesReplacementLocallyOnceEvenWhenReceiverIsMissingOrRpcFails() throws {
        try withAccount { account, network in
            try seed(account)
            let messages = TelegramEngine(account: account).messages
            let method = "ephemeral.deleteMessage"
            network.enqueue(method, [.error("DENIED"), .value(wireWords(0x997275b5))])
            for (i, receiver) in [Int64(42), 1000, 99].enumerated() {
                let original = transientId(10 + Int32(i), Namespaces.Message.Cloud)
                let replacement = transientId(20 + Int32(i), Namespaces.Message.EphemeralAnchored)
                let active = EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: replacement, receiverId: receiver)
                try insert([row(original, [active, InvertMediaMessageAttribute()], thread: 44), row(replacement)], in: account)
                XCTAssertTrue(try terminal(messages.revertAnchoredEphemeralMessage(messageId: original)))
                XCTAssertNil(try lookup(replacement, in: account))
                let message = try XCTUnwrap(lookup(original, in: account))
                XCTAssertEqual(message.threadId, 44)
                XCTAssertEqual(message.text, "Draft")
                XCTAssertTrue(message.invertMedia)
                let reverted = try XCTUnwrap(message.attributes.last as? EphemeralReplacementMessageAttribute)
                XCTAssertEqual(reverted.state, .reverted)
                XCTAssertEqual(reverted.replacementMessageId, replacement)
                XCTAssertEqual(reverted.receiverId, receiver)
                XCTAssertTrue(reverted.associatedMessageIds.isEmpty)
                XCTAssertTrue(try terminal(messages.revertAnchoredEphemeralMessage(messageId: original)))
                XCTAssertEqual(try lookup(original, in: account)?.stableVersion, message.stableVersion)
            }
            let prefix = wireWords(0x92f6e797, 1) + ephemeralInput
            let expected: [Data] = [prefix + ephemeralBot + wireWords(20), prefix + wireWords(0xf7c1b13f, 21)]
            XCTAssertEqual(network.payloads(method), expected)
        }
    }

    @MainActor
    func testChannelWelcomeFlagTracksServerDataWhileKeepingOtherFlags() throws {
        try withAccount { account, network in
            let id = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(64))
            let channel = TelegramChannel(
                id: id, accessHash: .personal(2064), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1,
                participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
                bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
            )
            _ = try first(account.postbox.transaction { tx in
                updatePeersCustom(transaction: tx, peers: [channel], update: { _, updated in updated })
                tx.updatePeerCachedData(peerIds: [id]) { _, _ in CachedChannelData().withUpdatedFlags([.translationHidden]) }
            })
            func channelFlags() throws -> CachedChannelFlags {
                try XCTUnwrap(try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: id) as? CachedChannelData)?.flags }))
            }
            network.enqueue(welcomeFetch, [.value(welcomePage([ephemeralRecord(11, "Welcome", channel: true)]))])
            network.enqueue(welcomeClear, [.value(wireWords(0x997275b5))])
            let messages = TelegramEngine(account: account).messages
            let cloud = transientId(11, welcomeCloud, peer: id)
            try first(messages.refreshWelcomeMessages(peerId: id))
            XCTAssertEqual(try channelFlags(), [.translationHidden, .hasWelcomeMessages])
            XCTAssertEqual(try lookup(cloud, in: account)?.author?.id, id)
            try first(messages.deleteAllWelcomeMessages(peerId: id))
            XCTAssertEqual(try channelFlags(), [.translationHidden])
            XCTAssertNil(try lookup(cloud, in: account))
            let input = wireWords(0x27bcbbfc) + wireLong(64) + wireLong(2064)
            let fetch: [Data] = [wireWords(0xdb9ac18d) + input + wireLong(0)]
            let clear: [Data] = [wireWords(0x734f9721) + input]
            XCTAssertEqual(network.payloads(welcomeFetch), fetch)
            XCTAssertEqual(network.payloads(welcomeClear), clear)
        }
    }
}
