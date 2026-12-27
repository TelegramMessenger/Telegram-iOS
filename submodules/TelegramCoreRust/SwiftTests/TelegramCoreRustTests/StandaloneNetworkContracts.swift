import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class StandaloneNetworkContracts: OfflineAccountCase {
    private let sendMethod = "messages.sendMessage"
    private let editMethod = "messages.editMessage"
    private let emptyUpdates = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)

    func testStandaloneTextSerializesReplyEntitiesScheduleAndSendAs() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301], in: account)
            let target = id(peer: 1301, message: 41)
            let attributes: [MessageAttribute] = [
                OutgoingMessageInfoAttribute(uniqueId: 901, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil),
                ReplyMessageAttribute(messageId: target, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil),
                TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0..<4, type: .Bold)]),
                OutgoingContentInfoMessageAttribute(flags: .disableLinkPreviews),
                OutgoingScheduleInfoMessageAttribute(scheduleTime: 8100, repeatPeriod: 240),
                SendAsMessageAttribute(peerId: account.peerId)
            ]
            rpc.enqueue(sendMethod, [.value(emptyUpdates)])
            let result = observe(standaloneSendMessage(account: account, peerId: target.peerId, text: "Bold", attributes: attributes, media: nil, replyToMessageId: nil, threadId: 33))
            XCTAssertEqual(result.values, [1])
            XCTAssertNil(result.error)
            var expected = wireWords(0xfef48f62, 0x0100248b) + userPeer(1301)
            expected += wireWords(0x75c1ad70, 0, 41) + tlString("Bold") + wireLong(901)
            expected += boldEntity() + wireWords(8100, 240, 0x7da07ec9)
            XCTAssertEqual(rpc.payloads(sendMethod), [expected])
        }
    }

    func testStandaloneTextRefusalAndMissingPeerBothFail() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            rpc.enqueue(sendMethod, [.error("USER_IS_BLOCKED")])
            for target in [PeerId(1301), PeerId(1302), PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(42))] {
                let result = observe(standaloneSendMessage(account: account, peerId: target, text: "blocked", attributes: [], media: nil, replyToMessageId: nil))
                XCTAssertEqual(result.values, [1])
                guard case .some(.generic) = result.error else {
                    XCTFail("Expected a generic send failure for \(target)")
                    continue
                }
            }
            let payload = try XCTUnwrap(rpc.payloads(sendMethod).first)
            let expected = wireWords(0xfef48f62, 128) + userPeer(1301) + tlString("blocked")
            XCTAssertEqual(payload.count, expected.count + 8)
            XCTAssertEqual(Data(payload.prefix(expected.count)), expected)
            XCTAssertEqual(rpc.payloads(sendMethod).count, 1)
        }
    }

    func testBatchTextFailureStopsLaterSendsAndPreservesReason() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let target = id(peer: 1301, message: 51)
            var first = text("first", replyTo: target)
            first.groupingKey = 100
            first.isSilent = true
            var second = text("second")
            second.groupingKey = 100
            rpc.enqueue(sendMethod, [.value(emptyUpdates), .error("CHAT_SEND_PLAIN_FORBIDDEN")])
            let result = observe(sendBatch([first, second, text("third")], target: target.peerId, thread: 23, account: account))
            XCTAssertTrue(result.values.isEmpty)
            let failure = try XCTUnwrap(result.error)
            XCTAssertEqual(failure.peerId, target.peerId)
            guard case .some(.mediaRestricted) = failure.reason else {
                XCTFail("Expected restricted media failure")
                return
            }
            let expectedFirst = wireWords(0xfef48f62, 161) + userPeer(1301) + wireWords(0x75c1ad70, 1, 51, 23) + tlString("first")
            let expectedSecond = wireWords(0xfef48f62, 129) + userPeer(1301) + wireWords(0x75c1ad70, 1, 23, 23) + tlString("second")
            let payloads = rpc.payloads(sendMethod)
            XCTAssertEqual(payloads.map(\.count), [expectedFirst.count + 8, expectedSecond.count + 8])
            XCTAssertEqual(payloads.map { Data($0.dropLast(8)) }, [expectedFirst, expectedSecond])
            XCTAssertTrue(rpc.payloads("messages.sendMultiMedia").isEmpty)
        }
    }

    func testCloudPhotosSendTenAsAlbumAndRemainingPhotoSeparately() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let target = id(peer: 1301, message: 52)
            let order = Atomic<[String]>(value: [])
            for method in ["messages.sendMultiMedia", "messages.sendMedia", sendMethod] {
                rpc.route(method) { [updates = emptyUpdates] _ in
                    _ = order.modify { $0 + [method] }
                    return .value(updates)
                }
            }
            let photos = (1...11).map { index -> StandaloneSendEnqueueMessage in
                var message = StandaloneSendEnqueueMessage(
                    content: .arbitraryMedia(media: .standalone(media: photo(Int64(index))), text: .init(string: "p\(index)", entities: [])),
                    replyToMessageId: index == 1 ? target : nil
                )
                message.groupingKey = 51
                message.isSilent = index == 1
                return message
            }
            let result = observe(sendBatch(photos + [text("end")], target: target.peerId, thread: 20, account: account))
            XCTAssertNil(result.error)
            XCTAssertEqual(result.values.count, 1)
            guard case .some(.done) = result.values.first else {
                XCTFail("Expected one batch completion")
                return
            }
            XCTAssertEqual(order.with { $0 }, ["messages.sendMultiMedia", "messages.sendMedia", sendMethod])
            let album = try XCTUnwrap(rpc.payloads("messages.sendMultiMedia").first)
            var prefix = wireWords(0x1bf89d74, 161) + userPeer(1301)
            prefix += wireWords(0x75c1ad70, 1, 52, 20, 0x1cb5c415, 10)
            XCTAssertEqual(Data(album.prefix(prefix.count)), prefix)
            var offset = prefix.count
            for index in 1...10 {
                let entry = wireWords(0x1cc6e91f, 0) + inputPhoto(Int64(index))
                XCTAssertEqual(Data(album.dropFirst(offset).prefix(entry.count)), entry)
                offset += entry.count + 8
                let caption = tlString("p\(index)")
                XCTAssertEqual(Data(album.dropFirst(offset).prefix(caption.count)), caption)
                offset += caption.count
            }
            XCTAssertEqual(album.count, offset)
            let single = try XCTUnwrap(rpc.payloads("messages.sendMedia").first)
            var expected = wireWords(0x57af76ca, 129) + userPeer(1301) + wireWords(0x75c1ad70, 1, 20, 20)
            expected += inputPhoto(11) + tlString("p11")
            XCTAssertEqual(single.count, expected.count + 8)
            XCTAssertEqual(Data(single.dropLast(8)), expected)
        }
    }

    func testSuccessfulEditAppliesServerTextAndPreservesLocalFlags() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301], in: account)
            let target = id(peer: 1301, message: 61)
            try store(target, in: account, author: account.peerId, localTags: [.OutgoingLiveLocation])
            var wireMessage = wireWords(0xf901a47e, 1 << 8, 0, 61, 0x59511722)
            wireMessage += wireLong(1301) + wireWords(0x59511722) + wireLong(1301) + wireWords(7000)
            wireMessage += tlString("canonical")
            let update = wireWords(0xe40370a3) + wireMessage + wireWords(1, 1)
            let response = wireWords(0x74ae4240) + wireVector([update]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
            rpc.enqueue(editMethod, [.value(response)])
            let result = observe(edit(target, text: "requested", account: account))
            XCTAssertEqual(result.values.map(EditEvent.init), [.progress(0), .done(true)])
            XCTAssertNil(result.error)
            XCTAssertEqual(rpc.payloads(editMethod), [editPrefix(flags: 2048, message: 61) + tlString("requested")])
            let updated = try XCTUnwrap(first(account.postbox.transaction { $0.getMessage(target) }))
            XCTAssertEqual(updated.text, "canonical")
            XCTAssertFalse(updated.flags.contains(.Incoming))
            XCTAssertTrue(updated.localTags.contains(.OutgoingLiveLocation))
        }
    }

    func testEditRetainsScheduledTimestampAndSerializesExplicitRepeatAndQuickReply() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let scheduled = id(peer: 1301, message: 62, namespace: Namespaces.Message.ScheduledCloud)
            let quick = id(peer: 1301, message: 63, namespace: Namespaces.Message.QuickReplyCloud)
            try store(scheduled, in: account, author: account.peerId)
            try store(quick, in: account, author: account.peerId, thread: 17)
            rpc.enqueue(editMethod, Array(repeating: .error("MESSAGE_NOT_MODIFIED"), count: 3))

            let unchangedSchedule = observe(edit(scheduled, text: "scheduled", account: account))
            let newSchedule = observe(edit(scheduled, text: "rescheduled", account: account, schedule: .init(scheduleTime: 9000, repeatPeriod: nil)))
            let quickEdit = observe(edit(quick, text: "quick", account: account, entities: TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0..<4, type: .Bold)]), invert: InvertMediaMessageAttribute(), disablePreview: true))
            for outcome in [unchangedSchedule, newSchedule, quickEdit] {
                XCTAssertEqual(outcome.values.map(EditEvent.init), [.progress(0), .done(false)])
                XCTAssertNil(outcome.error)
            }

            let scheduledPayload = editPrefix(flags: 0x8800, message: 62) + tlString("scheduled") + wireWords(7000)
            let rescheduledPayload = editPrefix(flags: 0x48800, message: 62) + tlString("rescheduled") + wireWords(9000, 0)
            let quickPayload = editPrefix(flags: 0x3080a, message: 63) + tlString("quick") + boldEntity()
            XCTAssertEqual(rpc.payloads(editMethod), [scheduledPayload, rescheduledPayload, quickPayload + wireWords(17)])
        }
    }

    func testWelcomeEditUsesEphemeralMethodAndWelcomeFlags() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let target = id(peer: 1301, message: 64, namespace: Namespaces.Message.WelcomeMessageCloud)
            try store(target, in: account, author: account.peerId)
            rpc.enqueue("ephemeral.editMessage", [.value(emptyUpdates)])
            let result = observe(edit(target, text: "welcome", account: account, entities: TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0..<4, type: .Bold)]), invert: InvertMediaMessageAttribute()))
            XCTAssertEqual(result.values.map(EditEvent.init), [.progress(0), .done(true)])
            XCTAssertNil(result.error)
            var expected = wireWords(0x22bae135, 227) + userPeer(1301) + wireWords(0xb98886cf, 64)
            expected += tlString("welcome") + boldEntity()
            XCTAssertEqual(rpc.payloads("ephemeral.editMessage"), [expected])
            XCTAssertTrue(rpc.payloads(editMethod).isEmpty)
        }
    }

    func testEditErrorMappingAndReferenceRetry() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let target = id(peer: 1301, message: 65)
            try store(target, in: account, author: account.peerId)
            let cases: [(String, EditFailure)] = [
                ("MESSAGE_TOO_LONG", .textTooLong),
                ("MEDIA_GROUPED_INVALID", .invalidGrouping),
                ("CHAT_SEND_PHOTOS_FORBIDDEN", .restricted),
                ("MESSAGE_ID_INVALID", .generic)
            ]
            for (rpcError, expected) in cases {
                rpc.enqueue(editMethod, [.error(rpcError)])
                let result = observe(edit(target, text: "edit", account: account))
                XCTAssertEqual(result.values.map(EditEvent.init), [.progress(0)])
                XCTAssertEqual(result.error.map(EditFailure.init), expected)
            }
            rpc.enqueue(editMethod, [.error("FILE_REFERENCE_EXPIRED"), .error("FILEREF_INVALID")])
            let exhausted = observe(edit(target, text: "retry", account: account))
            XCTAssertEqual(exhausted.values.map(EditEvent.init), [.progress(0), .progress(0)])
            XCTAssertEqual(exhausted.error.map(EditFailure.init), .generic)

            rpc.enqueue(editMethod, [.error("FILEREF_INVALID"), .value(emptyUpdates)])
            let recovered = observe(edit(target, text: "recover", account: account))
            XCTAssertEqual(recovered.values.map(EditEvent.init), [.progress(0), .progress(0), .done(true)])
            XCTAssertNil(recovered.error)
            let payloads = rpc.payloads(editMethod)
            XCTAssertEqual(payloads.count, 8)
            XCTAssertEqual(Array(payloads.dropFirst(4)), ["retry", "retry", "recover", "recover"].map { editPrefix(flags: 2048, message: 65) + tlString($0) })
        }
    }

    func testMissingEditAndEmptyMapCaptionFinishWithoutRPC() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let missing = id(peer: 1301, message: 71)
            let target = id(peer: 1301, message: 72)
            try store(target, in: account, author: account.peerId, media: [map()])
            for outcome in [observe(edit(missing, text: "edit", account: account)), observe(edit(target, text: "", account: account))] {
                XCTAssertEqual(outcome.values.map(EditEvent.init), [.progress(0), .done(false)])
                XCTAssertNil(outcome.error)
            }
            XCTAssertTrue(rpc.payloads(editMethod).isEmpty)
        }
    }

    func testLiveLocationExtendsSendsIndefiniteAndClearsTagOnStopFailure() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let target = id(peer: 1301, message: 81)
            try store(target, in: account, author: account.peerId, localTags: [.OutgoingLiveLocation], media: [map()])
            let messages = TelegramEngine(account: account).messages
            rpc.enqueue(editMethod, [.value(emptyUpdates), .value(emptyUpdates), .error("MESSAGE_ID_INVALID")])
            XCTAssertTrue(try terminal(messages.requestEditLiveLocation(messageId: target, stop: false, coordinate: (3.25, 4.5, 25), heading: 140, proximityNotificationRadius: 44, extendPeriod: 120)))
            XCTAssertTrue(try terminal(messages.requestEditLiveLocation(messageId: target, stop: false, coordinate: nil, heading: nil, proximityNotificationRadius: nil, extendPeriod: liveLocationIndefinitePeriod)))
            let active = try XCTUnwrap(first(account.postbox.transaction { $0.getMessage(target) }))
            XCTAssertTrue(active.localTags.contains(.OutgoingLiveLocation))

            XCTAssertTrue(try terminal(messages.requestEditLiveLocation(messageId: target, stop: true, coordinate: nil, heading: nil, proximityNotificationRadius: nil, extendPeriod: nil)))
            let stopped = try XCTUnwrap(first(account.postbox.transaction { $0.getMessage(target) }))
            XCTAssertFalse(stopped.localTags.contains(.OutgoingLiveLocation))
            XCTAssertEqual((stopped.media.first as? TelegramMediaMap)?.liveBroadcastingTimeout, 600)
            XCTAssertEqual(stopped.text, "original")

            let prefix = editPrefix(flags: 1 << 14, message: 81) + wireWords(0x971fa843)
            let newLocation = prefix + wireWords(14) + geoPoint(3.25, 4.5, accuracy: 25) + wireWords(140, 720, 44)
            let indefinite = prefix + wireWords(2) + geoPoint(1.25, 2.5, accuracy: 15) + wireWords(0x7fffffff)
            let stop = prefix + wireWords(1) + geoPoint(1.25, 2.5, accuracy: nil)
            XCTAssertEqual(rpc.payloads(editMethod), [newLocation, indefinite, stop])
        }
    }

    private enum EditEvent: Equatable {
        case progress(Float)
        case done(Bool)

        init(_ result: RequestEditMessageResult) {
            switch result {
            case let .progress(value): self = .progress(value)
            case let .done(value): self = .done(value)
            }
        }
    }

    private enum EditFailure: Equatable {
        case generic
        case restricted
        case textTooLong
        case invalidGrouping

        init(_ error: RequestEditMessageError) {
            switch error {
            case .generic: self = .generic
            case .restricted: self = .restricted
            case .textTooLong: self = .textTooLong
            case .invalidGrouping: self = .invalidGrouping
            }
        }
    }

    private func observe<T, E>(_ signal: Signal<T, E>) -> (values: [T], error: E?) {
        let ended = expectation(description: "Signal ended")
        let values = Atomic<[T]>(value: [])
        let failure = Atomic<E?>(value: nil)
        let disposable = signal.start(next: { value in
            _ = values.modify { $0 + [value] }
        }, error: { error in
            _ = failure.swap(error)
            ended.fulfill()
        }, completed: {
            ended.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [ended], timeout: 5)
        return (values.with { $0 }, failure.with { $0 })
    }

    private func id(peer: Int64, message: Int32, namespace: Int32 = Namespaces.Message.Cloud) -> MessageId {
        MessageId(peerId: PeerId(peer), namespace: namespace, id: message)
    }

    private func store(_ id: MessageId, in account: Account, author: PeerId, thread: Int64? = nil, localTags: LocalMessageTags = [], media: [Media] = []) throws {
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 7000, flags: [], tags: [], globalTags: [], localTags: localTags, forwardInfo: nil, authorId: author, text: "original", attributes: [], media: media)
        _ = try first(account.postbox.transaction { $0.addMessages([message], location: .Random) })
    }

    private func text(_ value: String, replyTo: MessageId? = nil) -> StandaloneSendEnqueueMessage {
        StandaloneSendEnqueueMessage(content: .text(text: .init(string: value, entities: [])), replyToMessageId: replyTo)
    }

    private func sendBatch(_ messages: [StandaloneSendEnqueueMessage], target: PeerId, thread: Int64?, account: Account) -> Signal<StandaloneSendMessageStatus, StandaloneSendMessagesError> {
        standaloneSendEnqueueMessages(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, stateManager: account.stateManager, auxiliaryMethods: account.auxiliaryMethods, peerId: target, threadId: thread, messages: messages)
    }

    private func edit(_ id: MessageId, text: String, account: Account, entities: TextEntitiesMessageAttribute? = nil, invert: InvertMediaMessageAttribute? = nil, disablePreview: Bool = false, schedule: OutgoingScheduleInfoMessageAttribute? = nil) -> Signal<RequestEditMessageResult, RequestEditMessageError> {
        TelegramEngine(account: account).messages.requestEditMessage(messageId: id, text: text, media: .keep, entities: entities, richText: nil, inlineStickers: [:], invertMediaAttribute: invert, disableUrlPreview: disablePreview, scheduleInfoAttribute: schedule)
    }

    private func userPeer(_ id: Int64) -> Data {
        wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
    }

    private func editPrefix(flags: UInt32, message: UInt32) -> Data {
        wireWords(0x56a3cbbd, flags) + userPeer(1301) + wireWords(message)
    }

    private func tlString(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        let length = bytes.count + 1
        return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - length % 4) % 4)
    }

    private func boldEntity() -> Data {
        wireVector([wireWords(0xbd610bc9, 0, 4)])
    }

    private func map() -> TelegramMediaMap {
        TelegramMediaMap(latitude: 1.25, longitude: 2.5, heading: nil, accuracyRadius: 15, venue: nil, liveBroadcastingTimeout: 600)
    }

    private func geoPoint(_ latitude: Double, _ longitude: Double, accuracy: UInt32?) -> Data {
        var result = wireWords(0x48222faf, accuracy == nil ? 0 : 1)
        result += wireLong(Int64(bitPattern: latitude.bitPattern))
        result += wireLong(Int64(bitPattern: longitude.bitPattern))
        if let accuracy {
            result += wireWords(accuracy)
        }
        return result
    }

    private func photo(_ id: Int64) -> TelegramMediaImage {
        let reference = Data([1, 2, 3])
        let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 500, sizeSpec: "m", size: 40, fileReference: reference)
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: .cloud(imageId: id, accessHash: id + 500, fileReference: reference), partialReference: nil, flags: [])
    }

    private func inputPhoto(_ id: Int64) -> Data {
        wireWords(0xe3af4434, 0, 0x3bb3b94a) + wireLong(id) + wireLong(id + 500) + Data([3, 1, 2, 3])
    }
}
