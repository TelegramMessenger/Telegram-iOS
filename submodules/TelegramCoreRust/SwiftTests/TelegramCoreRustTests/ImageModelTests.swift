import XCTest
import Postbox
@testable import TelegramCore

final class ImageModelTests: XCTestCase {
    private let cloud = MediaId(namespace: Namespaces.Media.CloudImage, id: 9_007_199_254_740_993)
    private let reference = TelegramMediaImageReference.cloud(imageId: 9_007_199_254_740_993, accessHash: -17, fileReference: Data([0, 255]))
    private let markup = TelegramMediaImage.EmojiMarkup(content: .emoji(fileId: 1234), backgroundColors: [1, 2, 3])

    private func frame(_ width: Int32, _ height: Int32, sizes: [Int32] = []) -> TelegramMediaImageRepresentation {
        TelegramMediaImageRepresentation(dimensions: .init(width: width, height: height), resource: LocalFileMediaResource(fileId: 77), progressiveSizes: sizes, immediateThumbnailData: nil)
    }

    private func video(_ timestamp: Double?) -> TelegramMediaImage.VideoRepresentation {
        .init(dimensions: .init(width: 640, height: 480), resource: LocalFileMediaResource(fileId: 88), startTimestamp: timestamp)
    }

    private func image(_ frames: [TelegramMediaImageRepresentation] = [], id: MediaId? = nil, videos: [TelegramMediaImage.VideoRepresentation] = [], thumbnail: Data? = nil, emoji: TelegramMediaImage.EmojiMarkup? = nil, source: TelegramMediaImageReference? = nil, flags: TelegramMediaImageFlags = []) -> TelegramMediaImage {
        TelegramMediaImage(imageId: id ?? cloud, representations: frames, videoRepresentations: videos, immediateThumbnailData: thumbnail, emojiMarkup: emoji, reference: source, partialReference: nil, flags: flags)
    }

    func testIdentityIncludesNamespaceAndFullWidthId() {
        let original = image()
        let local = image(id: MediaId(namespace: Namespaces.Media.LocalImage, id: 9_007_199_254_740_993))
        let adjacent = image(id: MediaId(namespace: Namespaces.Media.CloudImage, id: 9_007_199_254_740_992))
        XCTAssertEqual(original.id?.namespace, Namespaces.Media.CloudImage)
        XCTAssertEqual(original.id?.id, 9_007_199_254_740_993)
        XCTAssertTrue(original.peerIds.isEmpty)
        for other in [local, adjacent] {
            XCTAssertNotEqual(original, other)
            XCTAssertFalse(original.isSemanticallyEqual(to: other))
        }
    }

    func testReferenceRefreshDoesNotChangeImageEquality() {
        let original = image(source: reference)
        let refreshed = image(source: .cloud(imageId: cloud.id, accessHash: 91, fileReference: nil))
        XCTAssertNotEqual(original.reference, refreshed.reference)
        XCTAssertEqual(original, refreshed)
        XCTAssertTrue(original.isSemanticallyEqual(to: refreshed))
    }

    func testPartialReferenceUpdateCopiesMediaAndDropsMarkup() {
        let original = image([frame(40, 30)], videos: [video(0.5)], thumbnail: Data([4]), emoji: markup, source: reference, flags: [.hasStickers, .isLivePhoto])
        let updated = original.withUpdatedPartialReference(.savedSticker)
        XCTAssertFalse(original === updated)
        XCTAssertNil(original.partialReference)
        XCTAssertEqual(original.emojiMarkup?.content, .emoji(fileId: 1234))
        XCTAssertNil(updated.emojiMarkup)
        XCTAssertEqual(updated.partialReference, .savedSticker)
        XCTAssertEqual(updated.id, cloud)
        XCTAssertEqual(updated.reference, reference)
        XCTAssertEqual(updated.flags.rawValue, 3)
        XCTAssertEqual(updated.immediateThumbnailData, Data([4]))
        XCTAssertTrue(updated.representations.first === original.representations.first)
        XCTAssertTrue(updated.videoRepresentations.first === original.videoRepresentations.first)
        XCTAssertFalse(original.isSemanticallyEqual(to: updated))
        let cleared = updated.withUpdatedPartialReference(nil)
        XCTAssertNil(cleared.partialReference)
        XCTAssertTrue(original.isSemanticallyEqual(to: cleared))
        XCTAssertNotEqual(original, cleared)
    }

    func testDisplaySelectionRequiresGrowthInBothDimensions() {
        let small = frame(80, 80), wide = frame(400, 60), medium = frame(160, 160), large = frame(320, 320)
        let photo = image([small, wide, medium, large])
        XCTAssertNil(image().representationForDisplayAtSize(.init(width: 1, height: 1)))
        XCTAssertTrue(photo.representationForDisplayAtSize(.init(width: 80, height: 80)) === small)
        XCTAssertTrue(photo.representationForDisplayAtSize(.init(width: 160, height: 60)) === medium)
        XCTAssertTrue(photo.representationForDisplayAtSize(.init(width: 400, height: 400)) === large)
        XCTAssertTrue(image([large, medium]).representationForDisplayAtSize(.init(width: 100, height: 100)) === large)
    }

    func testProgressiveMetadataChangesSemanticComparisonOnly() {
        let plain = frame(100, 100), progressive = frame(100, 100, sizes: [12, 48])
        XCTAssertEqual(plain, progressive)
        XCTAssertFalse(plain.isSemanticallyEqual(to: progressive))
        XCTAssertEqual(image([plain]), image([progressive]))
        XCTAssertFalse(image([plain]).isSemanticallyEqual(to: image([progressive])))
    }

    func testSemanticComparisonCountsVideosButIgnoresStartTimesAndThumbnails() {
        let original = image(videos: [video(nil)])
        let shifted = image(videos: [video(0.25)])
        let preview = image(videos: [video(nil)], thumbnail: Data([1]))
        for variant in [shifted, preview] {
            XCTAssertNotEqual(original, variant)
            XCTAssertTrue(original.isSemanticallyEqual(to: variant))
        }
        XCTAssertFalse(original.isSemanticallyEqual(to: image()))
        XCTAssertFalse(original.isSemanticallyEqual(to: image(videos: [video(nil)], flags: .isLivePhoto)))
    }

    func testPostboxReadsLegacyImageWithOnlyItsIdentifier() {
        let fields = PostboxEncoder()
        let bytes = WriteBuffer()
        cloud.encodeToBuffer(bytes)
        fields.encodeBytes(bytes, forKey: "i")
        let decoded = TelegramMediaImage(decoder: PostboxDecoder(buffer: MemoryBuffer(data: fields.makeData())))
        XCTAssertEqual(decoded.id, cloud)
        XCTAssertTrue(decoded.representations.isEmpty)
        XCTAssertTrue(decoded.videoRepresentations.isEmpty)
        XCTAssertEqual(decoded.flags.rawValue, 0)
        XCTAssertNil(decoded.immediateThumbnailData)
        XCTAssertNil(decoded.reference)
        XCTAssertNil(decoded.partialReference)
        XCTAssertNil(decoded.emojiMarkup)
        XCTAssertNil(decoded.video)
    }

    func testPostboxPreservesRepresentationMetadataAndResource() throws {
        initializeAccountManagement()
        let original = TelegramMediaImageRepresentation(dimensions: .init(width: 720, height: 480), resource: LocalFileMediaResource(fileId: 77, size: 5_000_000_000), progressiveSizes: [1, 7, 500], immediateThumbnailData: Data([9, 8]), hasVideo: true, isPersonal: true, typeHint: .animated)
        let fields = PostboxEncoder()
        original.encode(fields)
        let decoded = TelegramMediaImageRepresentation(decoder: PostboxDecoder(buffer: MemoryBuffer(data: fields.makeData())))
        let resource = try XCTUnwrap(decoded.resource as? LocalFileMediaResource)
        XCTAssertEqual(resource.fileId, 77)
        XCTAssertEqual(resource.size, 5_000_000_000)
        XCTAssertEqual(decoded.dimensions, PixelDimensions(width: 720, height: 480))
        XCTAssertEqual(decoded.progressiveSizes, [1, 7, 500])
        XCTAssertEqual(decoded.immediateThumbnailData, Data([9, 8]))
        XCTAssertEqual(decoded.typeHint, .animated)
        XCTAssertTrue(decoded.isPersonal)
        XCTAssertTrue(decoded.hasVideo)
    }

    func testCodableRejectsAValidPostboxRootOfAnotherType() throws {
        initializeAccountManagement()
        let encoder = PostboxEncoder()
        encoder.encodeRootObject(LocalFileMediaResource(fileId: 99))
        let envelope = try JSONEncoder().encode(["data": encoder.makeData()])
        XCTAssertThrowsError(try JSONDecoder().decode(TelegramMediaImage.self, from: envelope)) { error in
            XCTAssertTrue(error is TelegramMediaImageDecodingError)
        }
    }

    func testCodableCarriesCloudReferenceMarkupAndVideoPrecision() throws {
        initializeAccountManagement()
        let original = image([frame(40, 30)], videos: [video(nil), video(0.1)], thumbnail: Data([2, 3]), emoji: markup, source: reference, flags: [.hasStickers, .isLivePhoto])
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(TelegramMediaImage.self, from: data)
        XCTAssertEqual(decoded.id, cloud)
        XCTAssertEqual(decoded.reference, .cloud(imageId: 9_007_199_254_740_993, accessHash: -17, fileReference: Data([0, 255])))
        XCTAssertEqual(decoded.emojiMarkup?.backgroundColors, [1, 2, 3])
        XCTAssertEqual(decoded.emojiMarkup?.content, .emoji(fileId: 1234))
        XCTAssertEqual(decoded.immediateThumbnailData, Data([2, 3]))
        XCTAssertEqual(decoded.flags.rawValue, 3)
        XCTAssertEqual(decoded.representations.map { $0.dimensions }, [PixelDimensions(width: 40, height: 30)])
        XCTAssertEqual(decoded.videoRepresentations.map { $0.startTimestamp }, [nil, 0.10000000149011612])
    }
}
