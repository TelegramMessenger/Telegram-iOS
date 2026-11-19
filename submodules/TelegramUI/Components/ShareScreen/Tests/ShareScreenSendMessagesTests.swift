import XCTest
import TelegramCore
import AccountContext
@testable import ShareScreen

final class ShareScreenSendMessagesTests: XCTestCase {
    private let recipientId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(3))

    private func user(_ id: Int64) -> TelegramUser {
        return TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(id)), accessHash: .personal(id), firstName: "User \(id)", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private var sourceMessageId: EngineMessage.Id {
        return EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: 108)
    }

    /// A GIF as the gallery hands it to the share sheet: a message-referenced media, not the message.
    private func galleryGifSubject() -> ShareScreenSubject {
        let author = self.user(1)
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.Animated, .Video(duration: 2.0, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        let message = MessageReference(peer: author, author: author, id: self.sourceMessageId, timestamp: 0, incoming: true, secret: false, threadId: nil)
        return .media(.message(message: message, media: file))
    }

    private func messages(_ subject: ShareScreenSubject, caption: String = "", hidesSenderNames: Bool) -> [EnqueueMessage] {
        var correlationIds: [Int64] = []
        return ShareScreenSendCoordinator.outgoingMessages(subject: subject, peerId: self.recipientId, threadId: nil, caption: NSAttributedString(string: caption), stars: nil, silently: false, hidesSenderNames: hidesSenderNames, mediaStartTimestamp: nil, correlationIds: &correlationIds)
    }

    private func forwardOptions(_ message: EnqueueMessage) -> ForwardOptionsMessageAttribute? {
        guard case let .forward(_, _, _, attributes, _) = message else {
            return nil
        }
        return attributes.compactMap { $0 as? ForwardOptionsMessageAttribute }.first
    }

    func testGalleryGifIsForwardedFromItsSourceMessage() {
        let messages = self.messages(self.galleryGifSubject(), hidesSenderNames: false)
        XCTAssertEqual(messages.count, 1)
        guard case let .forward(source, _, _, _, _) = messages[0] else {
            return XCTFail("expected a forward, got \(messages[0])")
        }
        XCTAssertEqual(source, self.sourceMessageId)
        XCTAssertNil(self.forwardOptions(messages[0]))
    }

    func testHiddenSenderNameReachesGalleryGifForward() {
        let messages = self.messages(self.galleryGifSubject(), hidesSenderNames: true)
        XCTAssertEqual(messages.count, 1)
        let options = self.forwardOptions(messages[0])
        XCTAssertEqual(options?.hideNames, true)
        XCTAssertEqual(options?.hideCaptions, false)
    }

    func testHiddenSenderNameReachesForwardAfterCaption() {
        let messages = self.messages(self.galleryGifSubject(), caption: "look", hidesSenderNames: true)
        XCTAssertEqual(messages.count, 2)
        guard case .message = messages[0] else {
            return XCTFail("expected the caption first, got \(messages[0])")
        }
        XCTAssertEqual(self.forwardOptions(messages[1])?.hideNames, true)
    }
}
