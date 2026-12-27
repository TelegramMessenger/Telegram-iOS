import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class PendingContentContracts: OfflineAccountCase {
    private let peer = PeerId(1301)
    private let updates = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
    private let reference = Data([1, 2, 3])
    private let sendMedia = "messages.sendMedia"

    func testImmediateContentPrecedenceAndSecretChatTextFallback() throws {
        try withAccount { account, rpc in
            let forwardId = MessageId(peerId: PeerId(1302), namespace: Namespaces.Message.Cloud, id: 18)
            let forward = ForwardSourceInfoAttribute(messageId: forwardId)
            let bot = OutgoingChatContextResultMessageAttribute(queryId: 491, id: "choice", hideVia: true, webpageUrl: "https://fixture.test")
            let screenshot = TelegramMediaAction(action: .historyScreenshot)
            let contact = TelegramMediaContact(firstName: "Anna", lastName: "Lane", phoneNumber: "+555", peerId: nil, vCardData: nil)
            switch prepare(account, media: [screenshot, contact], attributes: [bot, forward]) {
            case .immediate(.content(let result), .none):
                if case .messageScreenshot = result.content {
                    XCTAssertNil(result.reuploadInfo)
                    XCTAssertNil(result.cacheReferenceKey)
                } else {
                    XCTFail("Expected screenshot content")
                }
            default:
                XCTFail("Expected immediate screenshot")
            }
            switch prepare(account, media: [contact], attributes: [bot, forward]) {
            case .immediate(.content(let result), .text):
                guard case let .forward(value) = result.content else {
                    XCTFail("Expected a forward")
                    return
                }
                XCTAssertEqual(value.messageId, forwardId)
            default:
                XCTFail("Expected immediate forward")
            }
            switch prepare(account, media: [contact], attributes: [bot]) {
            case .immediate(.content(let result), .text):
                guard case let .chatContextResult(value) = result.content else {
                    XCTFail("Expected an inline bot result")
                    return
                }
                XCTAssertEqual(value.queryId, 491)
                XCTAssertEqual(value.id, "choice")
                XCTAssertTrue(value.hideVia)
            default:
                XCTFail("Expected immediate bot result")
            }
            let secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(20))
            let sticker = file(32, resource: cloudDocument(32), attributes: [.Sticker(displayText: "", packReference: .id(id: 70, accessHash: 80), maskData: nil)])
            for media in [[], [sticker as Media]] {
                let value = try content(of: prepare(account, target: secret, media: media, attributes: [forward, bot]))
                guard case let .text(text) = value.content else {
                    XCTFail("Expected text fallback")
                    continue
                }
                XCTAssertEqual(text, "caption")
            }
            XCTAssertTrue(rpc.payloads(sendMedia).isEmpty)
        }
    }

    func testContactsLocationsTodoAndWidgetSerializeWithoutUpload() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let contact = TelegramMediaContact(firstName: "Anna", lastName: "Lane", phoneNumber: "+555", peerId: nil, vCardData: nil)
            let point = TelegramMediaMap(latitude: 1.25, longitude: 2.5, heading: nil, accuracyRadius: nil, venue: nil)
            let venue = TelegramMediaMap(latitude: 1.25, longitude: 2.5, heading: nil, accuracyRadius: 11, venue: MapVenue(title: "Venue", address: nil, provider: "map", id: "spot", type: nil))
            let live = TelegramMediaMap(latitude: 1.25, longitude: 2.5, heading: 45, accuracyRadius: 11, venue: nil, liveBroadcastingTimeout: 90, liveProximityNotificationRadius: 40)
            let todo = TelegramMediaTodo(flags: [.othersCanAppend, .othersCanComplete], text: "List", textEntities: [], items: [.init(text: "One", entities: [MessageTextEntity(range: 0..<3, type: .Bold)], id: 15)])
            let packed = try XCTUnwrap(TelegramMediaWidget(html: "<p>x</p>", width: 120, height: 80))
            let widget = TelegramMediaWidget(width: 120, height: 80, payload: packed.payload, chatData: Data("room".utf8), publicData: Data("public".utf8))
            let noState = TelegramMediaWidget(width: 120, height: 80, payload: packed.payload)

            let requestContact = wireWords(0xf8ab7dfb) + tlString("+555") + tlString("Anna") + tlString("Lane") + tlString("")
            let requestPoint = wireWords(0xf9c44144) + geoPoint(accuracy: nil)
            let requestVenue = wireWords(0xc13d1c11) + geoPoint(accuracy: 11) + tlString("Venue") + tlString("") + tlString("map") + tlString("spot") + tlString("")
            let requestLive = wireWords(0x971fa843, 14) + geoPoint(accuracy: 11) + wireWords(45, 90, 40)
            let todoEntry = wireWords(0xcba9a52f, 15) + textEntities("One", bold: 3)
            let requestTodo = wireWords(0x9fc55fde, 0x49b92a26, 3) + textEntities("List") + wireVector([todoEntry])
            let requestWidget = wireWords(0x44f6c04e, 12, 120, 80) + tlString("<p>x</p>") + tlString("public") + tlString("room")
            let simpleWidget = wireWords(0x44f6c04e, 0, 120, 80) + tlString("<p>x</p>")
            try assertMediaSends(
                [contact, point, venue, live, todo, widget, noState],
                wire: [requestContact, requestPoint, requestVenue, requestLive, requestTodo, requestWidget, simpleWidget],
                account: account,
                rpc: rpc
            )
        }
    }

    func testWebpageStoryDiceAndUnsupportedMediaTakeDistinctPaths() throws {
        try withAccount { account, rpc in
            try seedUsers([1301, 1302], in: account)
            let page = webpage()
            let story = TelegramMediaStory(storyId: StoryId(peerId: PeerId(1302), id: 45), isMention: false)
            let dice = TelegramMediaDice(emoji: "🎲")
            let fullURL = "https://fixture.test/page"
            try assertMediaSends(
                [page, story, dice],
                wire: [wireWords(0xc21b8849, 4) + tlString(fullURL), wireWords(0x89fdd778) + inputPeer(1302) + wireWords(45), wireWords(0xe66fbf7b) + tlString("🎲")],
                captions: ["caption", "", "caption"],
                account: account,
                rpc: rpc
            )
            let storyWithoutPeer = TelegramMediaStory(storyId: StoryId(peerId: PeerId(1303), id: 45), isMention: true)
            let missing = observe(resolve(prepare(account, media: [storyWithoutPeer])))
            XCTAssertNil(missing.error)
            XCTAssertEqual(missing.values.count, 1)
            guard case let .progress(value)? = missing.values.first else {
                XCTFail("Expected unresolvable story progress")
                return
            }
            XCTAssertEqual(value.progress, 0)
            XCTAssertTrue(value.mediaProgress.isEmpty)
            if case .processing = value.phase { XCTFail("Expected upload progress") }

            let invalidWidget = TelegramMediaWidget(width: 12, height: 12, payload: Data([1]))
            let fallback = try content(of: prepare(account, media: [invalidWidget]))
            if case let .text(text) = fallback.content {
                XCTAssertEqual(text, "caption")
            } else {
                XCTFail("Expected malformed widget to fall back to text")
            }
            let stake = observe(resolve(prepare(account, media: [TelegramMediaDice(emoji: "🎲", tonAmount: 10)])))
            XCTAssertTrue(stake.values.isEmpty)
            XCTAssertNotNil(stake.error)
            XCTAssertEqual(rpc.payloads(sendMedia).count, 3)
        }
    }

    func testQuizSerializesCorrectAnswerIndicesEntitiesAndAttachedMedia() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let answerImage = cloudPhoto(61)
            let solutionDocument = file(62, resource: cloudDocument(62))
            let attached = cloudPhoto(63)
            let option1 = TelegramMediaPollOption(text: "A", entities: [], opaqueIdentifier: Data([7]), media: answerImage, date: nil, addedBy: nil)
            let option2 = TelegramMediaPollOption(text: "B", entities: [], opaqueIdentifier: Data([5]), date: nil, addedBy: nil)
            let results = TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: .init(text: "Why", entities: [MessageTextEntity(range: 0..<3, type: .Bold)], media: solutionDocument), hasUnseenVotes: nil, canViewStats: false)
            let quiz = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 64), publicity: .public, kind: .quiz(multipleAnswers: true), text: "Which?", textEntities: [], options: [option1, option2], correctAnswers: [Data([5]), Data([99])], results: results, isClosed: false, deadlineTimeout: 30, deadlineDate: 9000, pollHash: 88, openAnswers: true, revotingDisabled: true, shuffleAnswers: true, hideResultsUntilClose: true, attachedMedia: attached, restrictToSubscribers: true, countries: ["US", "DE"])
            let first = wireWords(0x199fed96, 1) + textEntities("A") + inputMediaPhoto(61)
            let second = wireWords(0x4b7d786a, 0) + textEntities("B") + tlBytes(Data([5]))
            var poll = wireWords(0x966e2dbf) + wireLong(0) + wireWords(0x1bfe)
            poll += textEntities("Which?") + wireVector([first, second]) + wireWords(30, 9000)
            poll += wireVector([tlString("US"), tlString("DE")]) + wireLong(0)
            var expected = wireWords(0x883a4108, 15) + poll + wireVector([wireWords(1)]) + inputMediaPhoto(63)
            expected += tlString("Why") + wireVector([wireWords(0xbd610bc9, 0, 3)]) + inputMediaDocument(62)
            let publicPoll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 65), publicity: .anonymous, kind: .poll(multipleAnswers: true), text: "Multiple", textEntities: [], options: [option2], correctAnswers: nil, results: .init(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 99)
            var simpler = wireWords(0x883a4108, 0, 0x966e2dbf) + wireLong(0) + wireWords(4)
            simpler += textEntities("Multiple") + wireVector([second]) + wireLong(0)
            try assertMediaSends([quiz, publicPoll], wire: [expected, simpler], account: account, rpc: rpc)

            let secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(20))
            let refused = observe(resolve(prepare(account, target: secret, media: [quiz])))
            XCTAssertTrue(refused.values.isEmpty)
            XCTAssertNotNil(refused.error)
        }
    }

    func testEditReusesCloudPhotoAndUploadsRichDocumentWithRemappedIDs() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301, 1302], in: account)
            let target = try storeMessage(account)
            let photo = cloudPhoto(71, modelId: 170)
            let documentResource = LocalFileMediaResource(fileId: 72)
            let file = file(172, resource: documentResource, namespace: Namespaces.Media.LocalFile)
            account.postbox.mediaBox.storeResourceData(documentResource.id, data: reference, synchronous: true)
            rpc.enqueue("upload.saveFilePart", [.value(wireWords(0x997275b5))])
            rpc.enqueue("messages.uploadMedia", [.value(wireDocument(72))])
            rpc.enqueue("messages.editMessage", [.value(updates)])

            let caption = InstantPageCaption(text: .empty, credit: .empty)
            let blocks: [InstantPageBlock] = [
                .paragraph(.textMentionName(text: .plain("Name"), peerId: 1302)),
                .image(id: photo.imageId, caption: caption, url: nil, webpageId: nil, spoiler: true),
                .video(id: file.fileId, caption: caption, autoplay: false, loop: true, spoiler: false)
            ]
            let page = InstantPage(blocks: blocks, media: [photo.imageId: .image(photo), file.fileId: .file(file)], isComplete: true, rtl: true, url: "", views: nil)
            let richText = RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)
            let engine = TelegramEngine(account: account).messages
            let result = observe(engine.requestEditMessage(messageId: target, text: "rich", media: .keep, entities: nil, richText: richText, inlineStickers: [:]))
            XCTAssertNil(result.error)
            XCTAssertEqual(result.values.count, 2)
            guard case .done(true)? = result.values.last else {
                XCTFail("Expected one successful rich edit")
                return
            }
            let title = wireWords(0x467a0766, 0x01a9fbfc, 0x744694e0) + tlString("Name") + wireLong(1302)
            let emptyText = wireWords(0x744694e0) + tlString("")
            let wireCaption = wireWords(0x6f747657) + emptyText + emptyText
            let wirePhoto = wireWords(0x1759c560, 2) + wireLong(71) + wireCaption
            let wireVideo = wireWords(0x7c8fe7b6, 2) + wireLong(72) + wireCaption
            let author = wireWords(0xf21158c6) + wireLong(1302) + wireLong(2302)
            var rich = wireWords(0xe4c449fc, 29) + wireVector([title, wirePhoto, wireVideo])
            rich += wireVector([inputPhoto(71)]) + wireVector([inputDocument(72)]) + wireVector([author])
            let request = wireWords(0x56a3cbbd, 0x00800800) + inputPeer(1301) + wireWords(81) + tlString("rich")
            XCTAssertEqual(rpc.payloads("messages.editMessage"), [request + rich])
            XCTAssertEqual(rpc.payloads("upload.saveFilePart").count, 1)
            XCTAssertEqual(rpc.payloads("messages.uploadMedia").count, 1)
        }
    }

    func testEditRichUploadFailureFallsBackToExactlyOneMediaLessRequest() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301], in: account)
            let target = try storeMessage(account)
            let resource = LocalFileMediaResource(fileId: 73)
            account.postbox.mediaBox.storeResourceData(resource.id, data: reference, synchronous: true)
            let media = file(73, resource: resource, namespace: Namespaces.Media.LocalFile)
            let page = InstantPage(blocks: [.paragraph(.plain("Text"))], media: [media.fileId: .file(media)], isComplete: true, rtl: false, url: "", views: nil)
            let attribute = RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)
            rpc.enqueue("upload.saveFilePart", [.error("FILE_PART_INVALID")])
            rpc.enqueue("messages.editMessage", [.value(updates)])
            let engine = TelegramEngine(account: account).messages
            let result = observe(engine.requestEditMessage(messageId: target, text: "rich", media: .keep, entities: nil, richText: attribute, inlineStickers: [:]))
            XCTAssertNil(result.error)
            XCTAssertEqual(result.values.count, 2)
            guard case .done(true)? = result.values.last else {
                XCTFail("Expected the edit to proceed after media upload failure")
                return
            }
            let paragraph = wireWords(0x467a0766, 0x744694e0) + tlString("Text")
            let rich = wireWords(0xe4c449fc, 0) + wireVector([paragraph])
            let request = wireWords(0x56a3cbbd, 0x00800800) + inputPeer(1301) + wireWords(81) + tlString("rich")
            XCTAssertEqual(rpc.payloads("messages.editMessage"), [request + rich])
            XCTAssertEqual(rpc.payloads("upload.saveFilePart").count, 1)
            XCTAssertTrue(rpc.payloads("messages.uploadMedia").isEmpty)
        }
    }

    func testCloudDocumentAndPhotoUseExistingReferencesWhileLocalFileUsesMultipart() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let cloudFile = file(91, resource: cloudDocument(91))
            let photo = cloudPhoto(92)
            try assertMediaSends([cloudFile, photo], wire: [inputMediaDocument(91), inputMediaPhoto(92)], account: account, rpc: rpc)
            XCTAssertTrue(rpc.payloads("upload.saveFilePart").isEmpty)
            XCTAssertTrue(rpc.payloads("messages.uploadMedia").isEmpty)

            let resource = LocalFileMediaResource(fileId: 93)
            account.postbox.mediaBox.storeResourceData(resource.id, data: reference, synchronous: true)
            let localFile = file(93, resource: resource, namespace: Namespaces.Media.LocalFile, mime: "video/mp4", attributes: [.FileName(fileName: "clip")])
            rpc.enqueue("upload.saveFilePart", [.value(wireWords(0x997275b5))])
            rpc.enqueue(sendMedia, [.value(updates)])
            try assertBatchDone(send([localFile], account: account))
            let part = try XCTUnwrap(rpc.payloads("upload.saveFilePart").first)
            XCTAssertEqual(Data(part.prefix(4)), wireWords(0xb304a621))
            XCTAssertEqual(Data(part.dropFirst(12)), wireWords(0) + tlBytes(reference))
            let uploaded = wireWords(0xf52ff27f) + Data(part.dropFirst(4).prefix(8)) + wireWords(1) + tlString("file.jpg") + tlString("")
            let media = wireWords(0x037c9330, 24) + uploaded + tlString("video/mp4") + wireVector([wireWords(0x15590068) + tlString("clip")])
            try assertMediaRequest(XCTUnwrap(rpc.payloads(sendMedia).last), input: media)
            XCTAssertTrue(rpc.payloads("messages.uploadMedia").isEmpty)
        }
    }

    func testLocalImageTransformMarksStoredMessageAndSkipsDuplicateTransform() throws {
        try withAccount { account, rpc in
            try seedUsers([1000, 1301], in: account)
            let resource = LocalFileMediaResource(fileId: 94)
            let id = MediaId(namespace: Namespaces.Media.LocalImage, id: 94)
            let original = image(id, resource: resource, dimensions: PixelDimensions(width: 10, height: 10))
            let transformed = image(id, resource: resource, dimensions: PixelDimensions(width: 20, height: 20))
            let messageId = try storeMessage(account, media: [original])
            account.postbox.mediaBox.storeResourceData(resource.id, data: reference, synchronous: true)
            rpc.enqueue("upload.saveFilePart", [.value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))])
            let calls = Atomic(value: 0)
            let transform: TransformOutgoingMessageMedia = { _, _, _, _ in
                _ = calls.modify { $0 + 1 }
                return .single(.standalone(media: transformed))
            }
            let ttl = AutoclearTimeoutMessageAttribute(timeout: 30, countdownBeginTime: nil)
            let first = observe(resolve(prepare(account, media: [original], attributes: [ttl, MediaSpoilerMessageAttribute()], messageId: messageId, transform: transform)))
            XCTAssertNil(first.error)
            XCTAssertEqual(first.values.compactMap(progress), [0, 1])
            XCTAssertEqual(first.values.compactMap(content).count, 1)
            let stored = try XCTUnwrap(self.first(account.postbox.transaction { $0.getMessage(messageId) }))
            let storedImage = try XCTUnwrap(stored.media.first as? TelegramMediaImage)
            XCTAssertEqual(storedImage.representations.map(\.dimensions), [PixelDimensions(width: 20, height: 20)])
            let info = try XCTUnwrap(stored.attributes.compactMap { $0 as? OutgoingMessageInfoAttribute }.first)
            XCTAssertTrue(info.flags.contains(.transformedMedia))
            let again = observe(resolve(prepare(account, media: [storedImage], attributes: [ttl, info], messageId: messageId, transform: transform)))
            XCTAssertNil(again.error)
            XCTAssertEqual(again.values.compactMap(progress), [1])
            XCTAssertEqual(again.values.compactMap(content).count, 1)
            XCTAssertEqual(calls.with { $0 }, 1)
            XCTAssertEqual(rpc.payloads("upload.saveFilePart").count, 2)
            XCTAssertTrue(rpc.payloads("messages.uploadMedia").isEmpty)
        }
    }

    func testPaidMediaStagesBothChildrenAndSerializesCloudReferences() throws {
        try withAccount { account, rpc in
            try seedUsers([1301], in: account)
            let photoResource = LocalFileMediaResource(fileId: 96)
            let fileResource = LocalFileMediaResource(fileId: 97)
            account.postbox.mediaBox.storeResourceData(photoResource.id, data: Data([4, 5]), synchronous: true)
            account.postbox.mediaBox.storeResourceData(fileResource.id, data: reference, synchronous: true)
            let photo = image(MediaId(namespace: Namespaces.Media.LocalImage, id: 96), resource: photoResource)
            let document = file(97, resource: fileResource, namespace: Namespaces.Media.LocalFile)
            let paid = TelegramMediaPaidContent(amount: 151, extendedMedia: [.full(media: photo), .full(media: document)])
            rpc.enqueue("upload.saveFilePart", [.value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))])
            rpc.route("messages.uploadMedia") { [photo = self.wirePhoto(96), document = self.wireDocument(97)] payload in
                let constructor = Data(payload.dropFirst(28).prefix(4))
                return .value(constructor == wireWords(0x7d8375da) ? photo : document)
            }
            let wire = wireWords(0xc4103386, 0) + wireLong(151) + wireVector([inputMediaPhoto(96), inputMediaDocument(97)])
            try assertMediaSends([paid], wire: [wire], account: account, rpc: rpc)
            XCTAssertEqual(rpc.payloads("upload.saveFilePart").count, 2)
            let uploadedConstructors = rpc.payloads("messages.uploadMedia").map { Data($0.dropFirst(28).prefix(4)) }
            XCTAssertEqual(Set(uploadedConstructors), Set([wireWords(0x7d8375da), wireWords(0x037c9330)]))
        }
    }

    private func prepare(_ account: Account, target: PeerId? = nil, media: [Media], attributes: [MessageAttribute] = [], messageId: MessageId? = nil, transform: TransformOutgoingMessageMedia? = nil) -> MessageContentToUpload {
        messageContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: transform, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: target ?? peer, messageId: messageId, attributes: attributes, text: "caption", media: media)
    }

    private func resolve(_ value: MessageContentToUpload) -> Signal<PendingMessageUploadedContentResult, PendingMessageUploadError> {
        switch value {
        case let .immediate(result, _): return .single(result)
        case let .signal(signal, _): return signal
        }
    }

    private func content(of prepared: MessageContentToUpload) throws -> PendingMessageUploadedContentAndReuploadInfo {
        let result = observe(resolve(prepared))
        XCTAssertNil(result.error)
        XCTAssertEqual(result.values.count, 1)
        return try XCTUnwrap(result.values.compactMap(content).first)
    }

    private func content(_ event: PendingMessageUploadedContentResult) -> PendingMessageUploadedContentAndReuploadInfo? {
        if case let .content(value) = event { return value }
        return nil
    }

    private func progress(_ event: PendingMessageUploadedContentResult) -> Float? {
        if case let .progress(value) = event { return value.progress }
        return nil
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

    private func send(_ media: [Media], account: Account) -> Signal<StandaloneSendMessageStatus, StandaloneSendMessagesError> {
        let entries = media.map {
            StandaloneSendEnqueueMessage(content: .arbitraryMedia(media: .standalone(media: $0), text: .init(string: "caption", entities: [])), replyToMessageId: nil)
        }
        return standaloneSendEnqueueMessages(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, stateManager: account.stateManager, auxiliaryMethods: account.auxiliaryMethods, peerId: peer, threadId: nil, messages: entries)
    }

    private func assertBatchDone(_ signal: Signal<StandaloneSendMessageStatus, StandaloneSendMessagesError>) throws {
        let result = observe(signal)
        XCTAssertNil(result.error)
        guard case .done? = result.values.last else {
            XCTFail("Expected completed media batch")
            return
        }
        XCTAssertEqual(result.values.filter { value in
            if case .done = value { return true }
            return false
        }.count, 1)
    }

    private func assertMediaSends(_ media: [Media], wire: [Data], captions: [String]? = nil, account: Account, rpc: ScriptedEngine) throws {
        rpc.enqueue(sendMedia, Array(repeating: .value(updates), count: wire.count))
        let before = rpc.payloads(sendMedia).count
        try assertBatchDone(send(media, account: account))
        let payloads = rpc.payloads(sendMedia).dropFirst(before)
        XCTAssertEqual(payloads.count, wire.count)
        let expectedCaptions = captions ?? Array(repeating: "caption", count: wire.count)
        XCTAssertEqual(expectedCaptions.count, wire.count)
        for (payload, expected) in zip(payloads, zip(wire, expectedCaptions)) {
            try assertMediaRequest(payload, input: expected.0, caption: expected.1)
        }
    }

    private func assertMediaRequest(_ payload: Data, input: Data, caption: String = "caption") throws {
        let expected = wireWords(0x57af76ca, 128) + inputPeer(1301) + input + tlString(caption)
        XCTAssertEqual(payload.count, expected.count + 8)
        XCTAssertEqual(Data(payload.dropLast(8)), expected)
    }

    private func storeMessage(_ account: Account, media: [Media] = []) throws -> MessageId {
        let id = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 81)
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 7000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "original", attributes: [], media: media)
        _ = try first(account.postbox.transaction { $0.addMessages([message], location: .Random) })
        return id
    }

    private func webpage() -> TelegramMediaWebpage {
        let content = TelegramMediaWebpageLoadedContent(url: "https://fixture.test/page", displayUrl: "fixture.test", hash: 27, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: false, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)
        return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 58), content: .Loaded(content))
    }

    private func image(_ id: MediaId, resource: TelegramMediaResource, dimensions: PixelDimensions = PixelDimensions(width: 10, height: 10), reference: TelegramMediaImageReference? = nil) -> TelegramMediaImage {
        let representation = TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: id, representations: [representation], immediateThumbnailData: nil, reference: reference, partialReference: nil, flags: [])
    }

    private func cloudPhoto(_ cloudID: Int64, modelId: Int64? = nil) -> TelegramMediaImage {
        let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: cloudID, accessHash: cloudID + 500, sizeSpec: "m", size: 3, fileReference: reference)
        let id = MediaId(namespace: Namespaces.Media.CloudImage, id: modelId ?? cloudID)
        return image(id, resource: resource, reference: .cloud(imageId: cloudID, accessHash: cloudID + 500, fileReference: reference))
    }

    private func cloudDocument(_ value: Int64) -> CloudDocumentMediaResource {
        CloudDocumentMediaResource(datacenterId: 2, fileId: value, accessHash: value + 500, size: 3, fileReference: reference, fileName: nil)
    }

    private func file(_ id: Int64, resource: TelegramMediaResource, namespace: Int32 = Namespaces.Media.CloudFile, mime: String = "application/octet-stream", attributes: [TelegramMediaFileAttribute] = []) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: namespace, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: 3, attributes: attributes, alternativeRepresentations: [])
    }

    private func wirePhoto(_ id: Int64) -> Data {
        let size = wireWords(0x75c78e60) + tlString("m") + wireWords(10, 10, 2)
        var data = wireWords(0xe216eb63, 1, 0xfb197a65, 0) + wireLong(id) + wireLong(id + 500)
        data += tlBytes(reference) + wireWords(7200) + wireVector([size]) + wireWords(2)
        return data
    }

    private func wireDocument(_ id: Int64) -> Data {
        var data = wireWords(0x52d8ccd9, 1, 0x8fd4c4d8, 0) + wireLong(id) + wireLong(id + 500)
        data += tlBytes(reference) + wireWords(7200) + tlString("application/octet-stream") + wireLong(3) + wireWords(2) + wireVector([])
        return data
    }

    private func inputPhoto(_ id: Int64) -> Data {
        wireWords(0x3bb3b94a) + wireLong(id) + wireLong(id + 500) + tlBytes(reference)
    }

    private func inputMediaPhoto(_ id: Int64) -> Data {
        wireWords(0xe3af4434, 0) + inputPhoto(id)
    }

    private func inputDocument(_ id: Int64) -> Data {
        wireWords(0x1abfb575) + wireLong(id) + wireLong(id + 500) + tlBytes(reference)
    }

    private func inputMediaDocument(_ id: Int64) -> Data {
        wireWords(0xa8763ab5, 0) + inputDocument(id)
    }

    private func inputPeer(_ id: Int64) -> Data {
        wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
    }

    private func geoPoint(accuracy: UInt32?) -> Data {
        var data = wireWords(0x48222faf, accuracy == nil ? 0 : 1)
        data += wireLong(Int64(bitPattern: Double(1.25).bitPattern))
        data += wireLong(Int64(bitPattern: Double(2.5).bitPattern))
        if let accuracy { data += wireWords(accuracy) }
        return data
    }

    private func textEntities(_ text: String, bold: UInt32? = nil) -> Data {
        let entities = bold.map { [wireWords(0xbd610bc9, 0, $0)] } ?? []
        return wireWords(0x751f3146) + tlString(text) + wireVector(entities)
    }

    private func tlString(_ value: String) -> Data {
        tlBytes(Data(value.utf8))
    }

    private func tlBytes(_ value: Data) -> Data {
        let count = value.count + 1
        return Data([UInt8(value.count)]) + value + Data(count: (4 - count % 4) % 4)
    }
}
