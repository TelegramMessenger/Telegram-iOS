import Foundation
import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

/// A story posted with a price: the queue keeps it, the request wraps the media in it, and a refusal is not lost.
final class PaidStoryPostingTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        // A queued story's media is stored as a coded object, which decodes only once its type is declared.
        initializeAccountManagement()
    }

    /// The keys a queued story was stored with before prices.
    private struct StoredBefore: Encodable {
        private enum CodingKeys: CodingKey {
            case stableId, timestamp, media, text, entities, embeddedStickers, pin, privacy, period, randomId
        }

        let item: Stories.PendingItem

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(self.item.stableId, forKey: .stableId)
            try container.encode(self.item.timestamp, forKey: .timestamp)
            let mediaEncoder = PostboxEncoder()
            mediaEncoder.encodeRootObject(self.item.media)
            try container.encode(mediaEncoder.makeData(), forKey: .media)
            try container.encode(self.item.text, forKey: .text)
            try container.encode(self.item.entities, forKey: .entities)
            let stickersEncoder = PostboxEncoder()
            stickersEncoder.encodeObjectArray([] as [TelegramMediaFile], forKey: "stickers")
            try container.encode(stickersEncoder.makeData(), forKey: .embeddedStickers)
            try container.encode(self.item.pin, forKey: .pin)
            try container.encode(self.item.privacy, forKey: .privacy)
            try container.encode(self.item.period, forKey: .period)
            try container.encode(self.item.randomId, forKey: .randomId)
        }
    }

    private struct LocalStateBefore: Encodable {
        let items: [Stories.PendingItem]
    }

    private func pending(stableId: Int32, price: Int64?, uploadInfo: StoryUploadInfo? = nil) -> Stories.PendingItem {
        let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return Stories.PendingItem(target: .myStories, stableId: stableId, timestamp: 1, media: image, mediaAreas: [], text: "t", entities: [], embeddedStickers: [], pin: false, privacy: EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: []), isForwardingDisabled: false, period: 86400, randomId: Int64(stableId), forwardInfo: nil, folders: [], music: nil, uploadInfo: uploadInfo, price: price)
    }

    func testAPendingItemKeepsItsPrice() throws {
        let item = self.pending(stableId: 1, price: 50)
        let decoded = try XCTUnwrap(XCTUnwrap(CodableEntry(item)).get(Stories.PendingItem.self))
        XCTAssertEqual(decoded.price, 50)
        XCTAssertEqual(decoded, item)
        XCTAssertNotEqual(item, self.pending(stableId: 1, price: 60))
    }

    func testAPendingItemStoredBeforeDecodes() throws {
        let stored = StoredBefore(item: self.pending(stableId: 1, price: 50))
        let decoded = try XCTUnwrap(XCTUnwrap(CodableEntry(stored)).get(Stories.PendingItem.self))
        XCTAssertEqual(decoded.stableId, 1)
        XCTAssertNil(decoded.price)
    }

    func testAQueueStoredBeforeDecodes() throws {
        let stored = LocalStateBefore(items: [self.pending(stableId: 1, price: nil)])
        let decoded = try XCTUnwrap(XCTUnwrap(CodableEntry(stored)).get(Stories.LocalState.self))
        XCTAssertEqual(decoded.items.map(\.stableId), [1])
        XCTAssertEqual(decoded.refused, [])
    }

    func testCancellingAnotherUploadKeepsThePrice() {
        var state = Stories.LocalState(items: [
            self.pending(stableId: 1, price: 30, uploadInfo: StoryUploadInfo(groupingId: 7, index: 0, total: 2)),
            self.pending(stableId: 2, price: 50, uploadInfo: StoryUploadInfo(groupingId: 7, index: 1, total: 2))
        ])
        state.cancel(stableId: 1)
        XCTAssertEqual(state.items.map(\.stableId), [2])
        XCTAssertEqual(state.items.first?.price, 50)
        XCTAssertEqual(state.items.first?.uploadInfo, StoryUploadInfo(groupingId: 7, index: 0, total: 1))
    }

    func testThePriceWrapsTheMedia() {
        let media: Api.InputMedia = .inputMediaPhoto(.init(flags: 0, id: .inputPhotoEmpty, ttlSeconds: nil, video: nil))
        guard case let .inputMediaPaidMedia(paid) = paidStoryInputMedia(media, price: 50) else {
            return XCTFail("the media is not paid")
        }
        XCTAssertEqual(paid.starsAmount, 50)
        XCTAssertNil(paid.payload)
        XCTAssertEqual(paid.extendedMedia.count, 1)
        guard case .inputMediaPhoto? = paid.extendedMedia.first else {
            return XCTFail("the paid media is not the story's")
        }
    }

    func testNoPriceSendsTheMediaAsItIs() {
        let media: Api.InputMedia = .inputMediaPhoto(.init(flags: 0, id: .inputPhotoEmpty, ttlSeconds: nil, video: nil))
        for price in [nil, 0] as [Int64?] {
            guard case .inputMediaPhoto = paidStoryInputMedia(media, price: price) else {
                return XCTFail("a free story's media was wrapped")
            }
        }
    }

    func testAStarAreaRoundTrips() throws {
        let coordinates = MediaArea.Coordinates(x: 50.0, y: 40.0, width: 20.0, height: 10.0, rotation: 15.0, cornerRadius: nil)
        let area = MediaArea.reaction(coordinates: coordinates, reaction: .stars, flags: [.isDark])
        let apiAreas = apiMediaAreasFromMediaAreas([area], transaction: nil)
        XCTAssertEqual(apiAreas.count, 1)
        guard case let .mediaAreaSuggestedReaction(data)? = apiAreas.first, case .reactionPaid = data.reaction else {
            return XCTFail("The area is not a paid reaction: \(apiAreas)")
        }
        XCTAssertEqual(try XCTUnwrap(mediaAreaFromApiMediaArea(XCTUnwrap(apiAreas.first))), area)
    }

    func testARefusalLeavesTheQueueAndIsStored() throws {
        var state = Stories.LocalState(items: [self.pending(stableId: 1, price: 50), self.pending(stableId: 2, price: nil)])
        state.finish(stableId: 1, error: "STORY_PAID_DISABLED")
        XCTAssertEqual(state.items.map(\.stableId), [2])
        XCTAssertEqual(state.refused, [Stories.RefusedItem(stableId: 1, price: 50, error: "STORY_PAID_DISABLED")])
        XCTAssertEqual(try XCTUnwrap(XCTUnwrap(CodableEntry(state)).get(Stories.LocalState.self)), state)
    }

    func testARefusedFreeStoryIsNotStored() {
        var state = Stories.LocalState(items: [self.pending(stableId: 1, price: nil)])
        state.finish(stableId: 1, error: "MEDIA_INVALID")
        XCTAssertEqual(state.items, [])
        XCTAssertEqual(state.refused, [])
    }

    func testAPostedStoryLeavesTheQueue() {
        var state = Stories.LocalState(items: [self.pending(stableId: 1, price: 50)])
        state.finish(stableId: 1, error: nil)
        XCTAssertEqual(state.items, [])
        XCTAssertEqual(state.refused, [])
    }
}
