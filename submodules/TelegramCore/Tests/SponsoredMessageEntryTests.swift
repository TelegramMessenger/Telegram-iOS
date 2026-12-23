import Foundation
import Postbox
import XCTest
@testable import TelegramCore

/// The parsed sponsored message both ad contexts share (a channel's, `AdMessagesHistoryContext`; a News feed's): its
/// stored form, and the message a feed shows it as (the design of 2026-11-30).
final class SponsoredMessageEntryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // The media inside an entry decode through Postbox's registry.
        initializeAccountManagement()
    }

    private func photo(id: Int64) -> TelegramMediaImage {
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 160, height: 160), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func file(id: Int64) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [], alternativeRepresentations: [])
    }

    private func entry(opaqueId: UInt8 = 1, media: [Media]? = nil, contentMedia: [Media]? = nil) -> SponsoredMessageEntry {
        return SponsoredMessageEntry(
            opaqueId: Data([opaqueId]),
            messageType: .sponsored,
            title: "Durger King",
            text: "Flame-grilled Classic Durger",
            textEntities: [MessageTextEntity(range: 0 ..< 5, type: .Bold), MessageTextEntity(range: 6 ..< 12, type: .Italic)],
            media: media ?? [self.photo(id: 10)],
            contentMedia: contentMedia ?? [self.photo(id: 20)],
            color: PeerNameColor(rawValue: 3),
            backgroundEmojiId: 77,
            url: "https://telegram.org/ads",
            buttonText: "Order",
            sponsorInfo: "Durger King Ltd.",
            additionalInfo: "Ad delivered on behalf of Durger King Ltd.",
            canReport: true,
            minDisplayDuration: 5,
            maxDisplayDuration: 10
        )
    }

    /// The channel ads' stored form (`cachedAdMessageStates`) is this type's Codable form: it must round-trip.
    func testAChannelEntryStillDecodesAfterTheMove() throws {
        let entry = self.entry(contentMedia: [self.file(id: 30)])
        let decoded = try XCTUnwrap(CodableEntry(entry)?.get(SponsoredMessageEntry.self))
        XCTAssertEqual(decoded.media.count, 1)
        XCTAssertEqual(decoded.contentMedia.count, 1)
        XCTAssertEqual(decoded, entry)
        XCTAssertEqual(decoded.color, entry.color)
        XCTAssertEqual(decoded.backgroundEmojiId, 77)
        XCTAssertEqual(decoded.minDisplayDuration, 5)
    }

    func testAFeedMessageHasTheSponsorAsAuthorWithItsPhoto() throws {
        let sponsorPhoto = self.photo(id: 10)
        let content = self.photo(id: 20)
        let message = self.entry(media: [sponsorPhoto], contentMedia: [content]).toFeedMessage(index: 0)
        XCTAssertEqual(message.author?.id, feedSponsorPeerId)
        let author = try XCTUnwrap(message.author as? TelegramChannel)
        XCTAssertEqual(author.title, "Durger King")
        guard case .broadcast = author.info else {
            return XCTFail("The sponsor is a broadcast channel")
        }
        XCTAssertEqual(author.photo, sponsorPhoto.representations)
        XCTAssertEqual(message.media.count, 1)
        XCTAssertTrue(message.media.first?.isEqual(to: content) ?? false)
        let attribute = try XCTUnwrap(message.attributes.compactMap { $0 as? AdMessageAttribute }.first)
        XCTAssertEqual(attribute.opaqueId, Data([1]))
        XCTAssertEqual(attribute.url, "https://telegram.org/ads")
        XCTAssertEqual(attribute.buttonText, "Order")
        XCTAssertTrue(attribute.canReport)
        XCTAssertEqual(message.text, "Flame-grilled Classic Durger")
        XCTAssertEqual(message.textEntitiesAttribute?.entities.count, 2)
    }

    func testFeedMessagesOfOneAnswerHaveDistinctIds() {
        let entry = self.entry()
        let first = entry.toFeedMessage(index: 0)
        let second = entry.toFeedMessage(index: 1)
        XCTAssertNotEqual(first.id, second.id)
        for message in [first, second] {
            XCTAssertEqual(message.id.namespace, Namespaces.Message.Local)
            XCTAssertEqual(message.id.peerId, feedSponsorPeerId)
        }
    }

    func testAFeedMessageWithoutContentMediaHasNoMedia() {
        let message = self.entry(contentMedia: []).toFeedMessage(index: 0)
        XCTAssertTrue(message.media.isEmpty)
        XCTAssertEqual((message.author as? TelegramChannel)?.photo.count, 1)
    }
}
