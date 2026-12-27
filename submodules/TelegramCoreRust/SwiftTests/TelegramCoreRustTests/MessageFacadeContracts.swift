import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class MessageFacadeContracts: OfflineAccountCase {
    func testClearCloudDraftsDeduplicatesRequestsAndPreservesUnlistedDraft() throws {
        try withAccount { account, rpc in
            try seedUsers([1301, 1302], in: account)
            for peer in [PeerId(1301), PeerId(1302)] {
                let input = SynchronizeableChatInputState(replySubject: nil, text: "draft", entities: [], timestamp: 7000, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
                _ = try first(account.postbox.transaction {
                    _internal_updateChatInputState(transaction: $0, peerId: peer, threadId: nil, inputState: input)
                })
            }
            let update = wireWords(0xedfc111e, 0, 0x59511722) + wireLong(1301) + wireWords(0x22c44bc8, 0)
            let response = wireWords(0x74ae4240) + wireVector([update, update]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
            rpc.enqueue("messages.getAllDrafts", [.value(response)])
            rpc.enqueue("messages.saveDraft", [.error("PEER_ID_INVALID")])
            XCTAssertTrue(try terminal(TelegramEngine(account: account).messages.clearCloudDraftsInteractively()))
            XCTAssertEqual(rpc.payloads("messages.getAllDrafts"), [wireWords(0x6a3f8d65)])
            let request = wireWords(0xad0fa15c, 0) + inputUserPeer(1301) + wireWords(0)
            XCTAssertEqual(rpc.payloads("messages.saveDraft"), [request])
            let states = try first(account.postbox.transaction { transaction in
                [PeerId(1301), PeerId(1302)].map { transaction.getPeerChatInterfaceState($0)?.data }
            })
            let cleared = try AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: XCTUnwrap(states[0]))
            let retained = try AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: XCTUnwrap(states[1]))
            XCTAssertNil(cleared.synchronizeableInputState)
            XCTAssertEqual(retained.synchronizeableInputState?.text, "draft")
            XCTAssertEqual(retained.synchronizeableInputState?.timestamp, 7000)
        }
    }

    func testConsumeIncomingContentStartsTimersAndQueuesExactlyOneReceipt() throws {
        try withAccount { account, _ in
            try seedUsers([1000, 1301], in: account)
            let peer = PeerId(1301)
            let incoming = id(peer, 31)
            let outgoing = id(peer, 32)
            let started = id(peer, 33)
            let existingCountdown = unixNow() - 5
            let attributes: [MessageAttribute] = [
                ConsumableContentMessageAttribute(consumed: false),
                ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false),
                AutoremoveTimeoutMessageAttribute(timeout: 400, countdownBeginTime: nil),
                AutoclearTimeoutMessageAttribute(timeout: 500, countdownBeginTime: nil)
            ]
            try store([
                message(incoming, author: peer, flags: [.Incoming], attributes: attributes),
                message(outgoing, author: account.peerId, attributes: attributes),
                message(started, author: peer, flags: [.Incoming], attributes: [AutoclearTimeoutMessageAttribute(timeout: 600, countdownBeginTime: existingCountdown)])
            ], in: account)
            let messages = TelegramEngine(account: account).messages
            let before = unixNow()
            for target in [incoming, incoming, outgoing, started, id(peer, 99)] {
                _ = try first(messages.markMessageContentAsConsumedInteractively(messageId: target))
            }
            let after = unixNow()
            let state = try first(account.postbox.transaction { transaction in
                var receipts: [[MessageId]] = []
                transaction.operationLogEnumerateEntries(peerId: peer, tag: OperationLogTags.SynchronizeConsumeMessageContents) {
                    if let operation = $0.contents as? SynchronizeConsumeMessageContentsOperation {
                        receipts.append(operation.messageIds)
                    }
                    return true
                }
                return (
                    transaction.getMessage(incoming),
                    transaction.getMessage(outgoing),
                    transaction.getMessage(started),
                    transaction.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: incoming) is ConsumePersonalMessageAction,
                    receipts
                )
            })
            let opened = try XCTUnwrap(state.0)
            let untouched = try XCTUnwrap(state.1)
            let alreadyStarted = try XCTUnwrap(state.2)
            XCTAssertEqual(attribute(ConsumableContentMessageAttribute.self, in: opened)?.consumed, true)
            XCTAssertEqual(attribute(ConsumablePersonalMentionMessageAttribute.self, in: opened)?.pending, true)
            XCTAssertEqual(attribute(ConsumablePersonalMentionMessageAttribute.self, in: opened)?.consumed, false)
            let remove = try XCTUnwrap(attribute(AutoremoveTimeoutMessageAttribute.self, in: opened))
            let clear = try XCTUnwrap(attribute(AutoclearTimeoutMessageAttribute.self, in: opened))
            XCTAssertEqual(remove.timeout, 400)
            XCTAssertEqual(clear.timeout, 500)
            XCTAssertTrue((before...after).contains(try XCTUnwrap(remove.countdownBeginTime)))
            XCTAssertEqual(clear.countdownBeginTime, remove.countdownBeginTime)
            XCTAssertEqual(attribute(ConsumableContentMessageAttribute.self, in: untouched)?.consumed, false)
            XCTAssertNil(try XCTUnwrap(attribute(AutoremoveTimeoutMessageAttribute.self, in: untouched)).countdownBeginTime)
            XCTAssertNil(try XCTUnwrap(attribute(AutoclearTimeoutMessageAttribute.self, in: untouched)).countdownBeginTime)
            let existing = try XCTUnwrap(attribute(AutoclearTimeoutMessageAttribute.self, in: alreadyStarted))
            XCTAssertEqual(existing.countdownBeginTime, existingCountdown)
            XCTAssertEqual(existing.timeout, 600)
            XCTAssertTrue(state.3)
            XCTAssertEqual(state.4, [[incoming]])
        }
    }

    func testDeletingByAuthorAndForwardAuthorUsesPeerAndNamespace() throws {
        try withAccount { account, _ in
            try seedUsers([1301, 1302, 1303], in: account)
            let peer = PeerId(1301)
            let author = PeerId(1302)
            let other = PeerId(1303)
            let direct = id(peer, 41)
            let forwarded = id(peer, 42)
            let regular = id(peer, 43)
            let scheduled = id(peer, 44, namespace: Namespaces.Message.ScheduledCloud)
            let otherChat = id(other, 45)
            let forwardInfo = StoreMessageForwardInfo(authorId: author, sourceId: nil, sourceMessageId: nil, date: 6900, authorSignature: nil, psaType: nil, flags: [])
            try store([
                message(direct, author: author),
                message(forwarded, author: other, forwardInfo: forwardInfo),
                message(regular, author: other),
                message(scheduled, author: author, forwardInfo: forwardInfo),
                message(otherChat, author: author, forwardInfo: forwardInfo)
            ], in: account)
            let messages = TelegramEngine(account: account).messages
            let tracked = [direct, forwarded, regular, scheduled, otherChat]
            XCTAssertTrue(try terminal(messages.deleteAllMessagesWithAuthor(peerId: peer, authorId: author, namespace: Namespaces.Message.Cloud)))
            XCTAssertEqual(try storedIds(tracked, in: account), [forwarded, regular, scheduled, otherChat])
            XCTAssertTrue(try terminal(messages.deleteAllMessagesWithForwardAuthor(peerId: peer, forwardAuthorId: author, namespace: Namespaces.Message.Cloud)))
            XCTAssertEqual(try storedIds(tracked, in: account), [regular, scheduled, otherChat])
            _ = try first(account.postbox.transaction { messages.deleteMessages(transaction: $0, ids: [scheduled]) })
            XCTAssertEqual(try storedIds(tracked, in: account), [regular, otherChat])
        }
    }

    func testInteractiveDeletionTracksGlobalCloudIdsAndScopedChannelIds() throws {
        try withAccount { account, _ in
            let user = PeerId(1301)
            let cloud = id(user, 51)
            let matchingGlobal = id(PeerId(1302), 51)
            let channel = id(channelPeer(301), 52)
            let differentChannel = id(channelPeer(302), 52)
            let retained = id(user, 53)
            try seedUsers([1301, 1302], in: account)
            try seedChannel(301, in: account)
            try store([message(cloud, author: user), message(channel, author: user), message(retained, author: user)], in: account)
            let messages = TelegramEngine(account: account).messages
            let ids = [matchingGlobal, cloud, differentChannel, channel, retained]
            XCTAssertEqual(messages.synchronouslyIsMessageDeletedInteractively(ids: ids), [])
            XCTAssertTrue(try terminal(messages.deleteMessagesInteractively(messageIds: [cloud, channel], type: .forEveryone)))
            XCTAssertEqual(messages.synchronouslyIsMessageDeletedInteractively(ids: ids), [matchingGlobal, cloud, channel])
            XCTAssertEqual(messages.synchronouslyIsMessageDeletedRemotely(ids: ids), [])
            XCTAssertEqual(try storedIds(ids, in: account), [retained])
        }
    }

    func testLoadMessagesUsesLocalStrategyAndStoresCloudMisses() throws {
        try withAccount { account, rpc in
            let peer = PeerId(1301)
            let local = id(peer, 61)
            let remote = id(peer, 62)
            try seedUsers([1301], in: account)
            try store([message(local, author: peer)], in: account)
            let engine = TelegramEngine(account: account).messages
            let requested = [local, remote]
            XCTAssertEqual(try load(engine.getMessagesLoadIfNecessary(requested, strategy: .local)), ["61:stored"])
            XCTAssertTrue(rpc.payloads("messages.getMessages").isEmpty)

            let serverMessage = wireWords(0xf901a47e, 0, 0, 62, 0x59511722) + wireLong(1301) + wireWords(7001) + tlString("from cloud")
            let response = wireWords(0x1d73e7ea) + wireVector([serverMessage]) + wireVector([]) + wireVector([]) + wireVector([])
            rpc.enqueue("messages.getMessages", [.value(response)])
            XCTAssertEqual(try load(engine.getMessagesLoadIfNecessary(requested)), ["progress", "61:stored,62:from cloud"])
            XCTAssertEqual(try storedIds(requested, in: account), requested)
            XCTAssertEqual(rpc.payloads("messages.getMessages"), [wireWords(0x63c66506) + wireVector([wireWords(0xa676a322, 62)])])

            try seedChannel(301, in: account)
            let privateId = id(channelPeer(301), 63)
            rpc.enqueue("channels.getMessages", [.error("CHANNEL_PRIVATE")])
            let progress = Atomic(value: 0)
            let sawPrivate = Atomic(value: false)
            XCTAssertTrue(try terminal(
                engine.getMessagesLoadIfNecessary([privateId])
                |> beforeNext { value in
                    if case .progress = value { _ = progress.modify { $0 + 1 } }
                }
                |> `catch` { error -> Signal<GetMessagesResult, NoError> in
                    if case .privateChannel = error { _ = sawPrivate.swap(true) }
                    return .complete()
                }
            ))
            XCTAssertEqual(progress.with { $0 }, 1)
            XCTAssertTrue(sawPrivate.with { $0 })
            XCTAssertEqual(rpc.payloads("channels.getMessages"), [wireWords(0xad8c9a23) + inputChannel(301) + wireVector([wireWords(0xa676a322, 63)])])
        }
    }

    func testRequestMessageAuthorStoresReturnedUserAndSkipsUnsupportedIds() throws {
        try withAccount { account, rpc in
            try seedChannel(301, in: account)
            let channel = channelPeer(301)
            let message = id(channel, 71)
            let author = wireWords(0xb1b8cc83, 3, 0) + wireLong(1450) + wireLong(2450) + tlString("Author")
            rpc.enqueue("channels.getMessageAuthor", [.value(author), .error("MESSAGE_ID_INVALID")])
            let engine = TelegramEngine(account: account).messages
            let result = try first(engine.requestMessageAuthor(id: message))
            XCTAssertEqual(result?.id, PeerId(1450))
            let stored = try first(account.postbox.transaction { $0.getPeer(PeerId(1450)) as? TelegramUser })
            XCTAssertEqual(stored?.firstName, "Author")
            XCTAssertEqual(stored?.accessHash, .personal(2450))
            XCTAssertNil(try first(engine.requestMessageAuthor(id: message)))
            XCTAssertNil(try first(engine.requestMessageAuthor(id: id(channel, 72, namespace: Namespaces.Message.Local))))
            XCTAssertNil(try first(engine.requestMessageAuthor(id: id(channelPeer(303), 72))))
            let request = wireWords(0xece2a0e6) + inputChannel(301) + wireWords(71)
            XCTAssertEqual(rpc.payloads("channels.getMessageAuthor"), [request, request])
        }
    }

    func testCancellingLocalLiveLocationExpiresBroadcastAndPreservesStaticMap() throws {
        try withAccount { account, rpc in
            let peer = PeerId(1301)
            let outgoing = id(peer, 81)
            let unrelated = id(peer, 82)
            try seedUsers([1301], in: account)
            let staticMap = TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil)
            let liveMap = TelegramMediaMap(latitude: 4, longitude: 5, heading: 60, accuracyRadius: 7, venue: nil, liveBroadcastingTimeout: 600, liveProximityNotificationRadius: 80)
            let timestamp = unixNow() - 20
            try store([
                message(outgoing, author: account.peerId, timestamp: timestamp, localTags: .OutgoingLiveLocation, media: [liveMap, staticMap]),
                message(unrelated, author: account.peerId, timestamp: timestamp, media: [staticMap])
            ], in: account)
            let engine = TelegramEngine(account: account).messages
            XCTAssertEqual(try first(engine.activeLiveLocationMessages()).map(\.id), [outgoing])
            let before = unixNow()
            XCTAssertTrue(try terminal(engine.requestCancelLiveLocation(ids: [outgoing, id(peer, 99)])))
            let after = unixNow()
            let cancelled = try XCTUnwrap(first(account.postbox.transaction { $0.getMessage(outgoing) }))
            let media = cancelled.media.compactMap { $0 as? TelegramMediaMap }
            XCTAssertEqual(media.count, 2)
            let expired = try XCTUnwrap(media.first)
            XCTAssertTrue(((before - timestamp - 1)...(after - timestamp - 1)).contains(try XCTUnwrap(expired.liveBroadcastingTimeout)))
            XCTAssertEqual(expired.heading, 60)
            XCTAssertEqual(expired.accuracyRadius, 7)
            XCTAssertEqual(expired.latitude, 4)
            XCTAssertEqual(expired.longitude, 5)
            XCTAssertNil(expired.liveProximityNotificationRadius)
            XCTAssertEqual(media.last?.latitude, 1)
            XCTAssertNil(media.last?.liveBroadcastingTimeout)
            XCTAssertEqual(try first(engine.activeLiveLocationMessages()).map(\.id), [outgoing])
            XCTAssertTrue(rpc.payloads("messages.editMessage").isEmpty)
        }
    }

    func testUnsentAndFailedResourcesIncludeNestedMediaAndExcludeSentMessages() throws {
        try withAccount { account, _ in
            try seedUsers([1301, 1302], in: account)
            let pending = id(PeerId(1301), 91, namespace: Namespaces.Message.Local)
            let failed = id(PeerId(1302), 92, namespace: Namespaces.Message.Local)
            let sent = id(PeerId(1302), 93)
            let paid = TelegramMediaPaidContent(amount: 10, extendedMedia: [.full(media: image(802))])
            try store([
                message(pending, author: account.peerId, flags: [.Unsent], media: [image(801)]),
                message(failed, author: account.peerId, flags: [.Unsent, .Failed], media: [paid]),
                message(sent, author: account.peerId, media: [image(803)])
            ], in: account)
            let engine = TelegramEngine(account: account).messages
            let resources = try first(engine.unsentAndFailedMessageResources())
            XCTAssertEqual(resources.map(\.id.stringRepresentation).sorted(), ["telegram-local-file-801", "telegram-local-file-802"])
            XCTAssertTrue(try terminal(engine.deleteMessagesInteractively(messageIds: [pending], type: .forLocalPeer)))
            XCTAssertEqual(try first(engine.unsentAndFailedMessageResources()).map(\.id.stringRepresentation), ["telegram-local-file-802"])
        }
    }

    private func unixNow() -> Int32 {
        Int32(Date().timeIntervalSince1970)
    }

    private func channelPeer(_ value: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(value))
    }

    private func id(_ peer: PeerId, _ id: Int32, namespace: Int32 = Namespaces.Message.Cloud) -> MessageId {
        MessageId(peerId: peer, namespace: namespace, id: id)
    }

    private func message(_ id: MessageId, author: PeerId, timestamp: Int32 = 7000, flags: StoreMessageFlags = [], localTags: LocalMessageTags = [], forwardInfo: StoreMessageForwardInfo? = nil, attributes: [MessageAttribute] = [], media: [Media] = []) -> StoreMessage {
        StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: localTags, forwardInfo: forwardInfo, authorId: author, text: "stored", attributes: attributes, media: media)
    }

    private func store(_ messages: [StoreMessage], in account: Account) throws {
        _ = try first(account.postbox.transaction { $0.addMessages(messages, location: .Random) })
    }

    private func storedIds(_ ids: [MessageId], in account: Account) throws -> [MessageId] {
        try first(account.postbox.transaction { transaction in ids.compactMap { transaction.getMessage($0)?.id } })
    }

    private func attribute<T: MessageAttribute>(_ type: T.Type, in message: Message) -> T? {
        message.attributes.lazy.compactMap { $0 as? T }.first
    }

    private func load(_ signal: Signal<GetMessagesResult, GetMessagesError>) throws -> [String] {
        let values = Atomic<[String]>(value: [])
        XCTAssertTrue(try terminal(signal |> beforeNext { result in
            switch result {
            case .progress:
                _ = values.modify { $0 + ["progress"] }
            case let .result(messages):
                let result = messages.map { "\($0.id.id):\($0.text)" }.joined(separator: ",")
                _ = values.modify { $0 + [result] }
            }
        }))
        return values.with { $0 }
    }

    private func seedChannel(_ id: Int64, in account: Account) throws {
        let channel = TelegramChannel(id: channelPeer(id), accessHash: .personal(id + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        _ = try first(account.postbox.transaction {
            updatePeersCustom(transaction: $0, peers: [channel], update: { _, updated in updated })
        })
    }

    private func image(_ id: Int64) -> TelegramMediaImage {
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func inputUserPeer(_ id: Int64) -> Data {
        wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
    }

    private func inputChannel(_ id: Int64) -> Data {
        wireWords(0xf35aec28) + wireLong(id) + wireLong(id + 2000)
    }

    private func tlString(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        let count = bytes.count + 1
        return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - count % 4) % 4)
    }
}
