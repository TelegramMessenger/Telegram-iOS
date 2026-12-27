import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class PendingManagerEdgesContracts: OfflineAccountCase {
    private let peer = PeerId(1301)
    private let sender = PeerId(1000)
    private let textMethod = "messages.sendMessage"
    private let forwardMethod = "messages.forwardMessages"
    private let albumMethod = "messages.sendMultiMedia"

    func testSuccessfulTextSendSerializesCrossPeerReplyAndPublishesDelivery() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301, 1302], in: account)
            let local = id(21)
            let remote = id(81, namespace: Namespaces.Message.Cloud)
            let reply = ReplyMessageAttribute(messageId: id(15, peer: PeerId(1302), namespace: Namespaces.Message.Cloud), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: .todoItem(17))
            let attributes: [MessageAttribute] = [
                reply,
                NotificationInfoMessageAttribute(flags: .muted),
                OutgoingContentInfoMessageAttribute(flags: .disableLinkPreviews),
                TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0..<4, type: .Bold)]),
                SendAsMessageAttribute(peerId: sender),
                EffectMessageAttribute(id: 901)
            ]
            let result = sentUpdates([wireWords(0x4e90bfd6, 81) + wireLong(701), serverMessage(81, text: "canonical", silent: true)])
            rpc.enqueue(textMethod, [.value(result)])

            let delivered = expectation(description: "Canonical message delivered")
            let events = Atomic<[PeerPendingMessageDelivered]>(value: [])
            let watch = (account.pendingMessageManager.deliveredMessageEvents(peerId: peer) |> take(1)).start(next: { event in
                _ = events.swap(event)
                delivered.fulfill()
            })
            defer { watch.dispose() }
            _ = try first(account.postbox.transaction {
                $0.closeHistoryRange(peerId: self.peer, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1...81)
                return $0.addMessages([self.pending(local, random: 701, text: "Bold text", correlation: 7001, attributes: attributes)], location: .Random)
            })
            wait(for: [delivered], timeout: 5)
            let values = events.with { $0 }
            XCTAssertEqual(values.map(\.id), [remote])
            XCTAssertEqual(values.map(\.isSilent), [true])
            XCTAssertEqual(values.map(\.isPendingProcessing), [false])
            XCTAssertEqual(account.pendingMessageManager.synchronouslyLookupCorrelationId(correlationId: 7001), remote)
            let stored = try first(account.postbox.transaction { ($0.getMessage(local), $0.getMessage(remote)) })
            XCTAssertNil(stored.0)
            let message = try XCTUnwrap(stored.1)
            XCTAssertEqual(message.text, "canonical")
            XCTAssertEqual(message.timestamp, 7200)
            XCTAssertFalse(message.flags.contains(.Unsent))
            XCTAssertFalse(message.flags.contains(.Failed))

            var request = wireWords(0xfef48f62, 0x000420ab) + inputPeer(1301)
            request += wireWords(0x75c1ad70, 66, 15) + inputPeer(1302) + wireWords(17)
            request += tlString("Bold text") + wireLong(701) + wireVector([wireWords(0xbd610bc9, 0, 4)])
            request += wireWords(0x7da07ec9) + wireLong(901)
            XCTAssertEqual(rpc.payloads(textMethod), [request])
        }
    }

    func testRetryExhaustionPublishesMappedFailureAndPersistsServerError() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301], in: account)
            let local = id(22)
            rpc.enqueue(textMethod, [.error("FILE_REFERENCE_EXPIRED"), .error("PRIVACY_PREMIUM_REQUIRED")])
            let received = expectation(description: "Final failure observed")
            let codes = Atomic<[String]>(value: [])
            let watcher = (account.pendingMessageManager.failedMessageErrorEvents(peerId: peer, isScheduled: false) |> take(1)).start(next: { code in
                _ = codes.modify { $0 + [code] }
                received.fulfill()
            })
            defer { watcher.dispose() }
            let states = Atomic<[(PendingMessageStatus?, PendingMessageFailureReason?)]>(value: [])
            let statuses = account.pendingMessageManager.pendingMessageStatus(local).start(next: { status in
                _ = states.modify { $0 + [status] }
            })
            defer { statuses.dispose() }
            try store([pending(local, random: 702, text: "Retry")], in: account)
            wait(for: [received], timeout: 5)
            let failed = try failedMessage(local, account: account, code: "PRIVACY_PREMIUM_REQUIRED")
            XCTAssertEqual(failed.text, "Retry")
            _ = try first(account.pendingMessageManager.pendingMessageCount |> filter { $0[self.peer] == nil })
            XCTAssertEqual(codes.with { $0 }, ["PRIVACY_PREMIUM_REQUIRED"])
            let statusEvents = states.with { $0 }
            XCTAssertTrue(statusEvents.contains { $0.0?.isRunning == true && $0.0?.progress.progress == 0 })
            XCTAssertTrue(statusEvents.contains { value in
                if case .some(.nonPremiumMessagesForbidden) = value.1 { return true }
                return false
            })
            XCTAssertNil(statusEvents.last?.0)
            let request = textRequest(peer: 1301, text: "Retry", random: 702)
            XCTAssertEqual(rpc.payloads(textMethod), [request, request])
        }
    }

    func testTypingDraftGatesLocalSendsUntilClearedAndCancelsRemovedDraft() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301, 1302], in: account)
            let kept = id(23)
            let removed = id(24)
            let other = id(25, peer: PeerId(1302))
            let firstRequest = textRequest(peer: 1301, text: "keep", random: 703)
            let otherRequest = textRequest(peer: 1302, text: "other", random: 705)
            rpc.route(textMethod) { request in
                if request == firstRequest { return .error("PEER_FLOOD") }
                if request == otherRequest { return .error("MESSAGE_ID_INVALID") }
                return .error("UNEXPECTED_REQUEST")
            }

            let draft = PeerAndThreadId(peerId: peer, threadId: nil)
            let timestamp = Int32(Date().timeIntervalSince1970)
            _ = try first(account.postbox.transaction {
                $0.combineTypingDrafts(locations: [draft]) { _, _ in
                    (900, Namespaces.Message.Cloud, nil, self.peer, timestamp, "incoming draft", [], false)
                }
            })
            try store([
                pending(kept, random: 703, text: "keep"),
                pending(removed, random: 704, text: "remove"),
                pending(other, random: 705, text: "other")
            ], in: account)
            _ = try first(account.pendingMessageManager.pendingMessageStatus(kept) |> filter { $0.0?.isRunning == true })
            _ = try first(account.pendingMessageManager.pendingMessageStatus(removed) |> filter { $0.0?.isRunning == true })
            _ = try failedMessage(other, account: account, code: "MESSAGE_ID_INVALID")
            XCTAssertEqual(rpc.payloads(textMethod), [otherRequest])
            let parked = try first(account.postbox.transaction { ($0.getMessage(kept), $0.getMessage(removed)) })
            XCTAssertEqual(parked.0?.flags.contains(.Unsent), true)
            XCTAssertEqual(parked.1?.flags.contains(.Unsent), true)

            _ = try first(account.postbox.transaction { transaction in
                transaction.deleteMessages([removed], forEachMedia: { _ in })
            })
            let remaining = try first(account.pendingMessageManager.pendingMessageCount |> filter { $0[self.peer] == 1 })
            XCTAssertEqual(remaining, [peer: 1])
            _ = try first(account.postbox.transaction {
                $0.combineTypingDrafts(locations: [draft]) { _, _ in nil }
            })
            _ = try failedMessage(kept, account: account, code: "PEER_FLOOD")
            XCTAssertEqual(rpc.payloads(textMethod), [otherRequest, firstRequest])
            XCTAssertNil(try first(account.postbox.transaction { $0.getMessage(removed) }))
        }
    }

    func testAlbumRetriesIndexedExpiredReferenceOnceAndFailsBothMembers() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301, 1302], in: account)
            let first = id(31)
            let second = id(32)
            let reference = ReplyMessageAttribute(messageId: id(40, peer: PeerId(1302), namespace: Namespaces.Message.Cloud), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: .pollOption(Data([6])))
            let options: [MessageAttribute] = [
                reference,
                NotificationInfoMessageAttribute(flags: .muted),
                InvertMediaMessageAttribute(),
                PaidStarsMessageAttribute(stars: StarsAmount(value: 7, nanos: 0), postponeSending: false),
                TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0..<3, type: .Bold)])
            ]
            rpc.enqueue(albumMethod, [.error("FILE_REFERENCE_1_EXPIRED"), .error("FILE_REFERENCE_1_EXPIRED")])
            try store([
                pending(first, random: 731, text: "one", grouping: 77, attributes: options, media: [cloudPhoto(201)]),
                pending(second, random: 732, text: "two", grouping: 77, media: [cloudPhoto(202)])
            ], in: account)
            _ = try failedMessage(first, account: account, code: "FILE_REFERENCE_1_EXPIRED")
            _ = try failedMessage(second, account: account, code: "FILE_REFERENCE_1_EXPIRED")
            var request = wireWords(0x1bf89d74, 0x2100a1) + inputPeer(1301)
            request += wireWords(0x75c1ad70, 130, 40) + inputPeer(1302) + tlBytes(Data([6]))
            let a = wireWords(0x1cc6e91f, 1) + inputPhoto(201) + wireLong(731) + tlString("one") + wireVector([wireWords(0xbd610bc9, 0, 3)])
            let b = wireWords(0x1cc6e91f, 0) + inputPhoto(202) + wireLong(732) + tlString("two")
            request += wireVector([a, b]) + wireLong(14)
            XCTAssertEqual(rpc.payloads(albumMethod), [request, request])
            XCTAssertTrue(rpc.payloads("messages.uploadMedia").isEmpty)
        }
    }

    func testForwardBatchSeparatesEphemeralAndOrdinarySourcesAndKeepsOrderWithinAlbum() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301, 1302], in: account)
            let first = id(41)
            let second = id(42)
            let ephemeral = id(43)
            let source = PeerId(1302)
            let firstSource = ForwardSourceInfoAttribute(messageId: id(61, peer: source, namespace: Namespaces.Message.Cloud))
            let secondSource = ForwardSourceInfoAttribute(messageId: id(62, peer: source, namespace: Namespaces.Message.Cloud))
            let ephemeralSource = ForwardSourceInfoAttribute(messageId: id(63, peer: source, namespace: Namespaces.Message.EphemeralAnchored))
            let options = ForwardOptionsMessageAttribute(hideNames: true, hideCaptions: true)
            rpc.enqueue(forwardMethod, [.error("CHAT_SEND_PLAIN_FORBIDDEN"), .error("CHAT_SEND_PLAIN_FORBIDDEN")])
            try store([
                pending(first, random: 741, text: "one", grouping: 71, attributes: [firstSource, options, ForwardVideoTimestampAttribute(timestamp: 22)]),
                pending(second, random: 742, text: "two", grouping: 71, attributes: [secondSource]),
                pending(ephemeral, random: 743, text: "three", attributes: [ephemeralSource])
            ], in: account)
            for target in [first, second, ephemeral] {
                _ = try failedMessage(target, account: account, code: "CHAT_SEND_PLAIN_FORBIDDEN")
            }
            var firstBatch = wireWords(0x13704a7c, 0x101900) + inputPeer(1302)
            firstBatch += wireVector([wireWords(61), wireWords(62)]) + wireVector([wireLong(741), wireLong(742)]) + inputPeer(1301) + wireWords(22)
            var secondBatch = wireWords(0x13704a7c, 1 << 25) + inputPeer(1302)
            secondBatch += wireVector([wireWords(63)]) + wireVector([wireLong(743)]) + inputPeer(1301)
            let payloads = rpc.payloads(forwardMethod)
            XCTAssertEqual(payloads.count, 2)
            XCTAssertEqual(Set(payloads), Set([firstBatch, secondBatch]))
            XCTAssertTrue(rpc.payloads(textMethod).isEmpty)
        }
    }

    func testInlineResultAndScreenshotUseDifferentRequestsAndStoryReplies() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301, 1302], in: account)
            let inlineId = id(51)
            let screenshotId = id(52)
            let fallbackId = id(53)
            let inline = OutgoingChatContextResultMessageAttribute(queryId: 950, id: "game", hideVia: true, webpageUrl: nil)
            let story = ReplyStoryAttribute(storyId: StoryId(peerId: PeerId(1302), id: 60))
            let missing = ReplyStoryAttribute(storyId: StoryId(peerId: PeerId(1303), id: 61))
            let media = TelegramMediaAction(action: .historyScreenshot)
            let inlineMethod = "messages.sendInlineBotResult"
            let screenshotMethod = "messages.sendScreenshotNotification"
            rpc.enqueue(inlineMethod, [.error("QUERY_ID_INVALID")])
            rpc.enqueue(screenshotMethod, [.error("MESSAGE_ID_INVALID"), .error("MESSAGE_ID_INVALID")])
            try store([
                pending(inlineId, random: 751, text: "bot", attributes: [inline, story, SendAsMessageAttribute(peerId: sender)]),
                pending(screenshotId, random: 752, text: "", attributes: [story], media: [media]),
                pending(fallbackId, random: 753, text: "", attributes: [missing], media: [media])
            ], in: account)
            _ = try failedMessage(inlineId, account: account, code: "QUERY_ID_INVALID")
            _ = try failedMessage(screenshotId, account: account, code: "MESSAGE_ID_INVALID")
            _ = try failedMessage(fallbackId, account: account, code: "MESSAGE_ID_INVALID")
            let storyReply = wireWords(0x5881323a) + inputPeer(1302) + wireWords(60)
            var inlineRequest = wireWords(0xc0cf7646, 0x2881) + inputPeer(1301) + storyReply
            inlineRequest += wireLong(751) + wireLong(950) + tlString("game") + wireWords(0x7da07ec9)
            XCTAssertEqual(rpc.payloads(inlineMethod), [inlineRequest])
            let screenshot = wireWords(0xa1405817) + inputPeer(1301) + storyReply + wireLong(752)
            let fallback = wireWords(0xa1405817) + inputPeer(1301) + wireWords(0x75c1ad70, 0, 0) + wireLong(753)
            let payloads = rpc.payloads(screenshotMethod)
            XCTAssertEqual(payloads.count, 2)
            XCTAssertEqual(Set(payloads), Set([screenshot, fallback]))
        }
    }

    func testPostponedPaidSendQueuesActionBeforeForcingOnlyMatchingPeer() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301, 1302], in: account)
            let worker = managedApplyPendingPaidMessageActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start()
            defer { worker.dispose() }
            let target = id(54)
            let cost = PaidStarsMessageAttribute(stars: StarsAmount(value: 9, nanos: 0), postponeSending: true)
            rpc.enqueue(textMethod, [.error("BALANCE_TOO_LOW")])
            try store([pending(target, random: 754, text: "paid", attributes: [cost])], in: account)
            let actionKey = PostboxViewKey.pendingMessageActions(type: .sendPostponedPaidMessage)
            let queued = try first(account.postbox.combinedView(keys: [actionKey])
                |> map { ($0.views[actionKey] as? PendingMessageActionsView)?.entries ?? [] }
                |> filter { $0.contains(where: { $0.id == target }) })
            XCTAssertEqual(queued.map(\.id), [target])
            XCTAssertTrue(queued.first?.action is PostponeSendPaidMessageAction)
            XCTAssertTrue(rpc.payloads(textMethod).isEmpty)
            let count = try first(account.pendingMessageManager.pendingMessageCount |> filter { $0[self.peer] == 1 })
            XCTAssertEqual(count, [peer: 1])
            _ = try first(account.postbox.transaction { $0.getPendingMessageAction(type: .sendPostponedPaidMessage, id: target) })
            TelegramEngine(account: account).messages.forceSendPostponedPaidMessage(peerId: PeerId(1302))
            XCTAssertTrue(rpc.payloads(textMethod).isEmpty)
            TelegramEngine(account: account).messages.forceSendPostponedPaidMessage(peerId: peer)
            _ = try failedMessage(target, account: account, code: "BALANCE_TOO_LOW", timeout: 4)
            let final = try first(account.postbox.combinedView(keys: [actionKey])
                |> map { ($0.views[actionKey] as? PendingMessageActionsView)?.entries ?? [] }
                |> filter { $0.isEmpty })
            XCTAssertTrue(final.isEmpty)
            let request = textRequest(peer: 1301, text: "paid", random: 754, flags: 0x200080) + wireLong(9)
            XCTAssertEqual(rpc.payloads(textMethod), [request])
        }
    }

    private func id(_ value: Int32, peer: PeerId? = nil, namespace: Int32 = Namespaces.Message.Local) -> MessageId {
        MessageId(peerId: peer ?? self.peer, namespace: namespace, id: value)
    }

    private func pending(_ id: MessageId, random: Int64, text: String, correlation: Int64? = nil, grouping: Int64? = nil, attributes: [MessageAttribute] = [], media: [Media] = []) -> StoreMessage {
        let info = OutgoingMessageInfoAttribute(uniqueId: random, flags: [], acknowledged: false, correlationId: correlation, bubbleUpEmojiOrStickersets: [], partialReference: nil)
        return StoreMessage(id: id, customStableId: nil, globallyUniqueId: random, groupingKey: grouping, threadId: nil, timestamp: 7000 + id.id, flags: [.Unsent], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: sender, text: text, attributes: [info] + attributes, media: media)
    }

    private func store(_ messages: [StoreMessage], in account: Account) throws {
        _ = try first(account.postbox.transaction { $0.addMessages(messages, location: .Random) })
    }

    private func failedMessage(_ id: MessageId, account: Account, code: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) throws -> Message {
        let result = Atomic<Message?>(value: nil)
        let arrived = expectation(description: "Send failure persisted")
        let subscription = (account.postbox.messageView(id)
            |> filter { $0.message?.flags.contains(.Failed) == true }
            |> take(1)).start(next: { view in
                _ = result.swap(view.message)
                arrived.fulfill()
            })
        defer { subscription.dispose() }
        wait(for: [arrived], timeout: timeout)
        let message = try XCTUnwrap(result.with { $0 }, file: file, line: line)
        XCTAssertEqual(message.flags, [.Failed], file: file, line: line)
        let info = try XCTUnwrap(message.attributes.compactMap { $0 as? OutgoingMessageInfoAttribute }.first, file: file, line: line)
        XCTAssertEqual(info.sendErrorCode, code, file: file, line: line)
        return message
    }

    private func textRequest(peer: Int64, text: String, random: Int64, flags: UInt32 = 128) -> Data {
        wireWords(0xfef48f62, flags) + inputPeer(peer) + tlString(text) + wireLong(random)
    }

    private func inputPeer(_ id: Int64) -> Data {
        wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
    }

    private func sentUpdates(_ entries: [Data]) -> Data {
        wireWords(0x74ae4240) + wireVector(entries) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
    }

    private func serverMessage(_ id: UInt32, text: String, silent: Bool) -> Data {
        var message = wireWords(0xf901a47e, silent ? 0x2102 : 0x102, 0, id, 0x59511722) + wireLong(1000)
        message += wireWords(0x59511722) + wireLong(1301) + wireWords(7200) + tlString(text)
        return wireWords(0x1f2b0afd) + message + wireWords(1, 1)
    }

    private func cloudPhoto(_ id: Int64) -> TelegramMediaImage {
        let reference = Data([1, 2])
        let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 500, sizeSpec: "m", size: 3, fileReference: reference)
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: .cloud(imageId: id, accessHash: id + 500, fileReference: reference), partialReference: nil, flags: [])
    }

    private func inputPhoto(_ id: Int64) -> Data {
        wireWords(0xe3af4434, 0, 0x3bb3b94a) + wireLong(id) + wireLong(id + 500) + tlBytes(Data([1, 2]))
    }

    private func tlString(_ value: String) -> Data {
        tlBytes(Data(value.utf8))
    }

    private func tlBytes(_ data: Data) -> Data {
        let length = data.count + 1
        return Data([UInt8(data.count)]) + data + Data(count: (4 - length % 4) % 4)
    }
}
