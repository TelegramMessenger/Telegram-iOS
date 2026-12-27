import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class StandaloneSendEdgesContracts: OfflineAccountCase {
    private let target = PeerId(1301)
    private let textMethod = "messages.sendMessage"
    private let mediaMethod = "messages.sendMedia"
    private let partMethod = "upload.saveFilePart"
    private let uploadMethod = "messages.uploadMedia"
    private let albumMethod = "messages.sendMultiMedia"
    private let forwardMethod = "messages.forwardMessages"
    private let screenMethod = "messages.sendScreenshotNotification"
    private let emptyUpdates = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
    private let partAccepted = wireWords(0x997275b5)
    private let bytes = Data([1, 3, 5])

    func testSingleImageAndFileSendUploadedMediaWithStoryAndSuggestedPost() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301, 1302], in: account)
            rpc.enqueue(partMethod, [.value(partAccepted), .value(partAccepted)])
            rpc.enqueue(mediaMethod, [.value(emptyUpdates), .value(emptyUpdates)])
            let story = ReplyStoryAttribute(storyId: StoryId(peerId: PeerId(1302), id: 61))
            let photo = observe(standaloneSendMessage(account: account, peerId: target, text: "photo", attributes: [outgoing(701), story], media: .image(bytes), replyToMessageId: nil))
            XCTAssertEqual(photo.values, [1, 1])
            XCTAssertNil(photo.error)

            let reply = ReplyMessageAttribute(messageId: cloudId(62), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
            let stars = PaidStarsMessageAttribute(stars: StarsAmount(value: 7, nanos: 0), postponeSending: false)
            let suggested = SuggestedPostMessageAttribute(amount: CurrencyAmount(amount: StarsAmount(value: 9, nanos: 0), currency: .stars), timestamp: nil, state: .accepted)
            let sendAs = SendAsMessageAttribute(peerId: account.peerId)
            let file = StandaloneMedia.file(data: bytes, mimeType: "application/x-fixture", attributes: [.FileName(fileName: "fixture.bin")])
            let document = observe(standaloneSendMessage(account: account, peerId: target, text: "file", attributes: [outgoing(702), story, reply, stars, suggested, sendAs], media: file, replyToMessageId: nil))
            XCTAssertEqual(document.values, [1, 1])
            XCTAssertNil(document.error)

            let parts = rpc.payloads(partMethod)
            XCTAssertEqual(parts.count, 2)
            let uploadedPhoto = wireWords(0x7d8375da, 0) + inputFile(try XCTUnwrap(parts.first))
            let uploadedDocument = wireWords(0x037c9330, 0) + inputFile(try XCTUnwrap(parts.last)) + tlString("application/x-fixture") + wireVector([wireWords(0x15590068) + tlString("fixture.bin")])
            var expectedPhoto = wireWords(0x57af76ca, 129) + userPeer(1301) + wireWords(0x5881323a) + userPeer(1302) + wireWords(61)
            expectedPhoto += uploadedPhoto + tlString("photo") + wireLong(701)
            var expectedDocument = wireWords(0x57af76ca, 0x00602081) + userPeer(1301) + wireWords(0x75c1ad70, 0, 62)
            expectedDocument += uploadedDocument + tlString("file") + wireLong(702)
            expectedDocument += wireWords(0x7da07ec9) + wireLong(7) + wireWords(0x0e8e37e5, 10, 0xbbb6b4a3) + wireLong(9) + wireWords(0)
            XCTAssertEqual(rpc.payloads(mediaMethod), [expectedPhoto, expectedDocument])
            XCTAssertTrue(rpc.payloads(uploadMethod).isEmpty)
            XCTAssertTrue(rpc.payloads(textMethod).isEmpty)
        }
    }

    func testSingleMediaDistinguishesByteUploadFailureFromSendRefusal() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            rpc.enqueue(partMethod, [.error("FILE_PART_INVALID"), .error("FILE_PART_INVALID"), .value(partAccepted)])
            rpc.enqueue(mediaMethod, [.error("CHAT_SEND_MEDIA_FORBIDDEN")])
            let file = StandaloneMedia.file(data: bytes, mimeType: "text/plain", attributes: [])
            let media: [StandaloneMedia] = [.image(bytes), file, file]
            let expectedProgress: [[Float]] = [[], [], [1, 1]]
            for (index, value) in media.enumerated() {
                let result = observe(standaloneSendMessage(account: account, peerId: target, text: "caption", attributes: [outgoing(703)], media: value, replyToMessageId: nil))
                XCTAssertEqual(result.values, expectedProgress[index])
                guard case .some(.generic) = result.error else {
                    XCTFail("Expected a generic failure for media attempt \(index)")
                    return
                }
            }
            let parts = rpc.payloads(partMethod)
            XCTAssertEqual(parts.count, 3)
            let document = wireWords(0x037c9330, 0) + inputFile(try XCTUnwrap(parts.last)) + tlString("text/plain") + wireVector([])
            let expected = wireWords(0x57af76ca, 128) + userPeer(1301) + document + tlString("caption") + wireLong(703)
            XCTAssertEqual(rpc.payloads(mediaMethod), [expected])
            XCTAssertTrue(rpc.payloads(uploadMethod).isEmpty)
        }
    }

    func testSingleRichTextIncludesMentionedUserAndOmitsUnresolvedStoryReply() throws {
        try withAccount { account, rpc in
            try seedUsers([1301, 1302], in: account)
            let rich = RichTextMessageAttribute(instantPage: InstantPage(
                blocks: [.paragraph(.textMentionName(text: .plain("Name"), peerId: 1302))],
                media: [:], isComplete: true, rtl: true, url: "", views: nil
            ), fullInstantPage: nil)
            let existing = ReplyStoryAttribute(storyId: StoryId(peerId: PeerId(1302), id: 63))
            let missing = ReplyStoryAttribute(storyId: StoryId(peerId: PeerId(1303), id: 64))
            let price = PaidStarsMessageAttribute(stars: StarsAmount(value: 3, nanos: 0), postponeSending: false)
            rpc.enqueue(textMethod, [.value(emptyUpdates), .value(emptyUpdates)])
            for (story, random) in [(existing, Int64(711)), (missing, 712)] {
                let result = observe(standaloneSendMessage(account: account, peerId: target, text: "rich", attributes: [outgoing(random), story, rich, price], media: nil, replyToMessageId: nil))
                XCTAssertEqual(result.values, [1])
                XCTAssertNil(result.error)
            }
            let paragraph = wireWords(0x467a0766, 0x01a9fbfc, 0x744694e0) + tlString("Name") + wireLong(1302)
            let mentioned = wireWords(0xf21158c6) + wireLong(1302) + wireLong(2302)
            let inputRich = wireWords(0xe4c449fc, 17) + wireVector([paragraph]) + wireVector([mentioned])
            let storyPrefix = wireWords(0xfef48f62, 0x00a00081) + userPeer(1301) + wireWords(0x5881323a) + userPeer(1302) + wireWords(63)
            let noStoryPrefix = wireWords(0xfef48f62, 0x00a00080) + userPeer(1301)
            XCTAssertEqual(rpc.payloads(textMethod), [
                storyPrefix + tlString("rich") + wireLong(711) + wireLong(3) + inputRich,
                noStoryPrefix + tlString("rich") + wireLong(712) + wireLong(3) + inputRich
            ])
        }
    }

    func testBatchLocalImageStagesCloudPhotoAndReportsProgressAlongsideText() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let resource = LocalFileMediaResource(fileId: 301)
            account.postbox.mediaBox.storeResourceData(resource.id, data: bytes, synchronous: true)
            let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
            let image = StandaloneSendEnqueueMessage(content: .image(image: .init(representation: representation), text: .init(string: "image", entities: [MessageTextEntity(range: 0..<5, type: .Bold)])), replyToMessageId: nil)
            rpc.enqueue(partMethod, [.value(partAccepted)])
            rpc.enqueue(uploadMethod, [.value(photoResponse(301))])
            rpc.enqueue(mediaMethod, [.value(emptyUpdates)])
            rpc.enqueue(textMethod, [.value(emptyUpdates)])
            let result = observe(send([image, text("last")], account: account))
            XCTAssertNil(result.error)
            XCTAssertEqual(result.values.count, 2)
            guard case let .progress(progress)? = result.values.first, case .done? = result.values.last else {
                XCTFail("Expected upload progress followed by batch completion")
                return
            }
            XCTAssertEqual(progress, 0.5)
            let parts = rpc.payloads(partMethod)
            XCTAssertEqual(parts.count, 1)
            let file = inputFile(try XCTUnwrap(parts.first))
            XCTAssertEqual(rpc.payloads(uploadMethod), [wireWords(0x14967978, 0) + userPeer(1301) + wireWords(0x7d8375da, 0) + file])
            let media = try XCTUnwrap(rpc.payloads(mediaMethod).first)
            let prefix = wireWords(0x57af76ca, 136) + userPeer(1301) + inputPhoto(301) + tlString("image")
            let entities = wireVector([wireWords(0xbd610bc9, 0, 5)])
            assertRandomField(in: media, prefix: prefix, suffix: entities)
            let last = try XCTUnwrap(rpc.payloads(textMethod).first)
            assertRandomField(in: last, prefix: wireWords(0xfef48f62, 128) + userPeer(1301) + tlString("last"))
        }
    }

    func testBatchForwardsUseSourceNamespaceThreadAndPaidPrice() throws {
        try withAccount { account, rpc in
            try seedUsers([1301, 1302], in: account)
            let ordinary = MessageId(peerId: PeerId(1302), namespace: Namespaces.Message.Cloud, id: 65)
            let ephemeral = MessageId(peerId: PeerId(1302), namespace: Namespaces.Message.EphemeralAnchored, id: 66)
            let missing = MessageId(peerId: PeerId(1303), namespace: Namespaces.Message.Cloud, id: 67)
            let plain = StandaloneSendEnqueueMessage(content: .forward(forward: .init(sourceId: ordinary, threadId: nil)), replyToMessageId: nil)
            var paid = StandaloneSendEnqueueMessage(content: .forward(forward: .init(sourceId: ephemeral, threadId: nil)), replyToMessageId: nil)
            paid.isSilent = true
            paid.sendPaidMessageStars = StarsAmount(value: 8, nanos: 0)
            let unavailable = StandaloneSendEnqueueMessage(content: .forward(forward: .init(sourceId: missing, threadId: nil)), replyToMessageId: nil)
            rpc.enqueue(forwardMethod, [.value(emptyUpdates), .value(emptyUpdates)])
            assertDone(observe(send([plain], account: account)))
            assertDone(observe(send([paid], thread: 68, account: account)))
            let failed = observe(send([unavailable], account: account))
            XCTAssertTrue(failed.values.isEmpty)
            let error = try XCTUnwrap(failed.error)
            XCTAssertEqual(error.peerId, target)
            XCTAssertNil(error.reason)

            let payloads = rpc.payloads(forwardMethod)
            XCTAssertEqual(payloads.count, 2)
            let ordinaryPrefix = wireWords(0x13704a7c, 0) + userPeer(1302) + wireVector([wireWords(65)]) + wireWords(0x1cb5c415, 1)
            let ephemeralPrefix = wireWords(0x13704a7c, 0x02200220) + userPeer(1302) + wireVector([wireWords(66)]) + wireWords(0x1cb5c415, 1)
            assertRandomField(in: try XCTUnwrap(payloads.first), prefix: ordinaryPrefix, suffix: userPeer(1301))
            assertRandomField(in: try XCTUnwrap(payloads.last), prefix: ephemeralPrefix, suffix: userPeer(1301) + wireWords(68) + wireLong(8))
            XCTAssertTrue(rpc.payloads(textMethod).isEmpty)
        }
    }

    func testBatchScreenshotRoutesThroughItsOwnRPCAndDefaultsReplyToZero() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let screenshot = TelegramMediaAction(action: .historyScreenshot)
            let entries = [cloudId(69), nil].map { reply in
                StandaloneSendEnqueueMessage(content: .arbitraryMedia(media: .standalone(media: screenshot), text: .init(string: "ignored", entities: [])), replyToMessageId: reply)
            }
            rpc.enqueue(screenMethod, [.value(emptyUpdates), .error("CHAT_SEND_PLAIN_FORBIDDEN")])
            let outcome = observe(send(entries, account: account))
            XCTAssertTrue(outcome.values.isEmpty)
            let failure = try XCTUnwrap(outcome.error)
            XCTAssertEqual(failure.peerId, target)
            guard case .mediaRestricted? = failure.reason else {
                XCTFail("Expected the screenshot refusal to preserve its restriction reason")
                return
            }
            let prefix = wireWords(0xa1405817) + userPeer(1301) + wireWords(0x75c1ad70, 0)
            let actual = rpc.payloads(screenMethod)
            XCTAssertEqual(actual.count, 2)
            assertRandomField(in: try XCTUnwrap(actual.first), prefix: prefix + wireWords(69))
            assertRandomField(in: try XCTUnwrap(actual.last), prefix: prefix + wireWords(0))
            XCTAssertTrue(rpc.payloads(mediaMethod).isEmpty)
        }
    }

    @MainActor
    func testMonoforumAlbumUsesExplicitRecipientAndOnlyDebitsSuccessfulSend() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1302], in: account)
            let channel = channelId(401)
            try seedMonoforum(account)
            let balanceReply = wireWords(0x6c9ce8ed, 0, 0xbbb6b4a3) + wireLong(100) + wireWords(0) + wireVector([]) + wireVector([])
            rpc.enqueue("payments.getStarsStatus", [.value(balanceReply)])
            let stars = StarsContext(account: account, ton: false)
            account.stateManager.starsContext = stars
            let initial = try first(stars.state |> filter { $0?.balance == StarsAmount(value: 100, nanos: 0) })
            XCTAssertEqual(initial?.balance, StarsAmount(value: 100, nanos: 0))

            let reply = MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: 70)
            var firstPhoto = photo(311, key: 900, reply: reply, caption: "one")
            var secondPhoto = photo(312, key: 900, caption: "two")
            firstPhoto.sendPaidMessageStars = StarsAmount(value: 7, nanos: 0)
            secondPhoto.sendPaidMessageStars = StarsAmount(value: 7, nanos: 0)
            firstPhoto.isSilent = true
            let thread = PeerId(1302).toInt64()
            rpc.enqueue(albumMethod, [.value(emptyUpdates), .error("FILE_REFERENCE_EXPIRED")])
            assertDone(observe(send([firstPhoto, secondPhoto], target: channel, thread: thread, account: account)))
            let debited = try first(stars.state |> filter { $0?.balance == StarsAmount(value: 86, nanos: 0) })
            XCTAssertEqual(debited?.transactions.count, 2)
            XCTAssertEqual(debited?.transactions.map { $0.count }, [
                CurrencyAmount(amount: StarsAmount(value: -7, nanos: 0), currency: .stars),
                CurrencyAmount(amount: StarsAmount(value: -7, nanos: 0), currency: .stars)
            ])

            firstPhoto.replyToMessageId = nil
            let refused = observe(send([firstPhoto, secondPhoto], target: channel, thread: thread, account: account))
            XCTAssertTrue(refused.values.isEmpty)
            let failure = try XCTUnwrap(refused.error)
            XCTAssertEqual(failure.peerId, channel)
            XCTAssertNil(failure.reason)
            XCTAssertEqual(stars.currentState?.balance, StarsAmount(value: 86, nanos: 0))
            XCTAssertEqual(stars.currentState?.transactions.count, 2)

            let payloads = rpc.payloads(albumMethod)
            XCTAssertEqual(payloads.count, 2)
            let prefix = wireWords(0x1bf89d74, 0x002000a1, 0x27bcbbfc) + wireLong(401) + wireLong(2401)
            let replyTo = wireWords(0x75c1ad70, 32, 70) + userPeer(1302)
            let recipientOnly = wireWords(0x69d66c45) + userPeer(1302)
            assertAlbum(try XCTUnwrap(payloads.first), prefix: prefix + replyTo)
            assertAlbum(try XCTUnwrap(payloads.last), prefix: prefix + recipientOnly)
        }
    }

    func testBatchMissingTargetAndTerminatedSecretChatCompleteDifferently() throws {
        try withAccount { account, rpc in
            let unknown = PeerId(1304)
            assertDone(observe(send([text("unaddressed")], target: unknown, account: account)))
            let grouped = observe(send([photo(321, key: 7, caption: "one"), photo(322, key: 7, caption: "two")], target: unknown, account: account))
            XCTAssertTrue(grouped.values.isEmpty)
            let groupFailure = try XCTUnwrap(grouped.error)
            XCTAssertEqual(groupFailure.peerId, unknown)
            XCTAssertNil(groupFailure.reason)

            let secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(40))
            let end = SecretChatState(role: .creator, embeddedState: .terminated, keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: nil)
            for hasState in [false, true] {
                if hasState {
                    _ = try first(account.postbox.transaction { $0.setPeerChatState(secret, state: end) })
                }
                let result = observe(send([text("secret")], target: secret, account: account))
                XCTAssertTrue(result.values.isEmpty)
                let failure = try XCTUnwrap(result.error)
                XCTAssertEqual(failure.peerId, secret)
                XCTAssertNil(failure.reason)
            }
            XCTAssertTrue(rpc.payloads(textMethod).isEmpty)
            XCTAssertTrue(rpc.payloads(albumMethod).isEmpty)
            XCTAssertTrue(rpc.payloads(partMethod).isEmpty)
        }
    }

    private func observe<T, E>(_ signal: Signal<T, E>) -> (values: [T], error: E?) {
        let finished = expectation(description: "Signal terminated")
        let values = Atomic<[T]>(value: [])
        let failure = Atomic<E?>(value: nil)
        let disposable = signal.start(next: { value in
            _ = values.modify { $0 + [value] }
        }, error: { error in
            _ = failure.swap(error)
            finished.fulfill()
        }, completed: {
            finished.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [finished], timeout: 5)
        return (values.with { $0 }, failure.with { $0 })
    }

    private func assertDone(_ result: (values: [StandaloneSendMessageStatus], error: StandaloneSendMessagesError?)) {
        XCTAssertNil(result.error)
        XCTAssertEqual(result.values.count, 1)
        if case .done? = result.values.first { return }
        XCTFail("Expected one completion event")
    }

    private func assertRandomField(in payload: Data, prefix: Data, suffix: Data = Data()) {
        XCTAssertEqual(payload.count, prefix.count + 8 + suffix.count)
        XCTAssertEqual(Data(payload.prefix(prefix.count)), prefix)
        XCTAssertEqual(Data(payload.dropFirst(prefix.count + 8)), suffix)
    }

    private func assertAlbum(_ actual: Data, prefix: Data) {
        var head = prefix + wireWords(0x1cb5c415, 2, 0x1cc6e91f, 0) + inputPhoto(311)
        XCTAssertEqual(Data(actual.prefix(head.count)), head)
        let firstNonce = Data(actual.dropFirst(head.count).prefix(8))
        head += firstNonce + tlString("one") + wireWords(0x1cc6e91f, 0) + inputPhoto(312)
        assertRandomField(in: actual, prefix: head, suffix: tlString("two") + wireLong(14))
    }

    private func send(_ entries: [StandaloneSendEnqueueMessage], target: PeerId? = nil, thread: Int64? = nil, account: Account) -> Signal<StandaloneSendMessageStatus, StandaloneSendMessagesError> {
        standaloneSendEnqueueMessages(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, stateManager: account.stateManager, auxiliaryMethods: account.auxiliaryMethods, peerId: target ?? self.target, threadId: thread, messages: entries)
    }

    private func outgoing(_ value: Int64) -> OutgoingMessageInfoAttribute {
        OutgoingMessageInfoAttribute(uniqueId: value, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)
    }

    private func cloudId(_ id: Int32) -> MessageId {
        MessageId(peerId: target, namespace: Namespaces.Message.Cloud, id: id)
    }

    private func text(_ value: String) -> StandaloneSendEnqueueMessage {
        StandaloneSendEnqueueMessage(content: .text(text: .init(string: value, entities: [])), replyToMessageId: nil)
    }

    private func photo(_ id: Int64, key: Int64, reply: MessageId? = nil, caption: String) -> StandaloneSendEnqueueMessage {
        let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 500, sizeSpec: "m", size: 3, fileReference: bytes)
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
        let mediaId = MediaId(namespace: Namespaces.Media.CloudImage, id: id)
        let image = TelegramMediaImage(imageId: mediaId, representations: [representation], immediateThumbnailData: nil, reference: .cloud(imageId: id, accessHash: id + 500, fileReference: bytes), partialReference: nil, flags: [])
        var entry = StandaloneSendEnqueueMessage(content: .arbitraryMedia(media: .standalone(media: image), text: .init(string: caption, entities: [])), replyToMessageId: reply)
        entry.groupingKey = key
        return entry
    }

    private func channelId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id))
    }

    private func seedMonoforum(_ account: Account) throws {
        let channel = TelegramChannel(id: channelId(401), accessHash: .personal(2401), title: "Direct posts", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isMonoforum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        _ = try first(account.postbox.transaction {
            updatePeersCustom(transaction: $0, peers: [channel], update: { _, updated in updated })
        })
    }

    private func inputFile(_ payload: Data) -> Data {
        XCTAssertEqual(Data(payload.prefix(4)), wireWords(0xb304a621))
        XCTAssertEqual(Data(payload.dropFirst(12)), wireWords(0) + tlBytes(bytes))
        let id = Data(payload.dropFirst(4).prefix(8))
        return wireWords(0xf52ff27f) + id + wireWords(1) + tlString("file.jpg") + tlString("")
    }

    private func photoResponse(_ id: Int64) -> Data {
        let size = wireWords(0x75c78e60) + tlString("m") + wireWords(10, 20, 3)
        var payload = wireWords(0xe216eb63, 1, 0xfb197a65, 0) + wireLong(id) + wireLong(id + 500)
        payload += tlBytes(bytes) + wireWords(7200) + wireVector([size]) + wireWords(2)
        return payload
    }

    private func inputPhoto(_ id: Int64) -> Data {
        wireWords(0xe3af4434, 0, 0x3bb3b94a) + wireLong(id) + wireLong(id + 500) + tlBytes(bytes)
    }

    private func userPeer(_ id: Int64) -> Data {
        wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
    }

    private func tlString(_ value: String) -> Data {
        tlBytes(Data(value.utf8))
    }

    private func tlBytes(_ data: Data) -> Data {
        let length = data.count + 1
        return Data([UInt8(data.count)]) + data + Data(count: (4 - length % 4) % 4)
    }
}
