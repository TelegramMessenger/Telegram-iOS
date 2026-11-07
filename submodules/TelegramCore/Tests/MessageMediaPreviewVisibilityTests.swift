import XCTest
import Postbox
@testable import TelegramCore

/// `mediaPreviewVisibility` decides how a message's media may be drawn outside its bubble: the in-app notification
/// banner's thumbnail and the push notification's attachment. Media sent under a spoiler was drawn there in the clear
/// while the bubble covered it (bugs.telegram.org/c/37234).
final class MessageMediaPreviewVisibilityTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))

    private func photo() -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func video() -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.Video(duration: 10.0, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
    }

    private func message(_ attributes: [MessageAttribute], media: [Media]) -> Message {
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes, media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testPlainPhotoAndVideoAreVisible() {
        XCTAssertEqual(self.message([], media: [self.photo()]).mediaPreviewVisibility, .visible)
        XCTAssertEqual(self.message([], media: [self.video()]).mediaPreviewVisibility, .visible)
    }

    func testSpoilerPhotoAndVideoAreBlurred() {
        XCTAssertEqual(self.message([MediaSpoilerMessageAttribute()], media: [self.photo()]).mediaPreviewVisibility, .blurred)
        XCTAssertEqual(self.message([MediaSpoilerMessageAttribute()], media: [self.video()]).mediaPreviewVisibility, .blurred)
    }

    func testSelfDestructingMediaIsHiddenEvenUnderASpoiler() {
        let timer = AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)
        XCTAssertEqual(self.message([timer], media: [self.photo()]).mediaPreviewVisibility, .hidden)
        XCTAssertEqual(self.message([timer, MediaSpoilerMessageAttribute()], media: [self.photo()]).mediaPreviewVisibility, .hidden)
    }

    func testPaidMediaIsHidden() {
        let paid = TelegramMediaPaidContent(amount: 10, extendedMedia: [.full(media: self.photo())])
        XCTAssertEqual(self.message([], media: [paid]).mediaPreviewVisibility, .hidden)
    }
}
