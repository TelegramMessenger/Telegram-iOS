import Foundation
import XCTest
import Postbox
import TelegramCore
@testable import NotificationServiceExtensionLib

/// A push notification's attachment is drawn in the clear, so a photo sent under a spoiler must not be attached, not
/// even when the server's payload carries it (bugs.telegram.org/c/37234).
final class NotificationMediaAttachmentTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))

    private func photo(_ id: Int64) -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func message(_ attributes: [MessageAttribute], media: [Media]) -> Message {
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes, media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testSpoilerMessageAttachesNothingEvenFromThePayload() {
        let photo = self.photo(1)
        let message = self.message([MediaSpoilerMessageAttribute()], media: [photo])
        XCTAssertNil(notificationMediaAttachment(payloadMedia: photo, message: message))
        XCTAssertNil(notificationMediaAttachment(payloadMedia: nil, message: message))
    }

    func testSelfDestructingMessageAttachesNothing() {
        let photo = self.photo(1)
        let message = self.message([AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)], media: [photo])
        XCTAssertNil(notificationMediaAttachment(payloadMedia: photo, message: message))
    }

    func testPaidMediaMessageAttachesNothing() {
        let photo = self.photo(1)
        let message = self.message([], media: [TelegramMediaPaidContent(amount: 10, extendedMedia: [.full(media: photo)])])
        XCTAssertNil(notificationMediaAttachment(payloadMedia: photo, message: message))
    }

    func testPlainMessagePrefersThePayloadsMedia() {
        let payload = self.photo(1)
        let stored = self.photo(2)
        let message = self.message([], media: [stored])
        XCTAssertTrue(notificationMediaAttachment(payloadMedia: payload, message: message) === payload)
        XCTAssertTrue(notificationMediaAttachment(payloadMedia: nil, message: message) === stored)
    }

    func testWithoutAStoredMessageThePayloadsMediaIsAttached() {
        let payload = self.photo(1)
        XCTAssertTrue(notificationMediaAttachment(payloadMedia: payload, message: nil) === payload)
        XCTAssertNil(notificationMediaAttachment(payloadMedia: nil, message: nil))
    }
}
