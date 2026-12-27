import Foundation
import XCTest
import Postbox
@testable import TelegramCore

final class FileModelTests: XCTestCase {
    private func file(
        id: Int64 = 11,
        namespace: Int32 = Namespaces.Media.CloudFile,
        mimeType: String,
        size: Int64? = nil,
        attributes: [TelegramMediaFileAttribute],
        thumbnails: [TelegramMediaFile.VideoThumbnail] = [],
        alternatives: [TelegramMediaFile] = []
    ) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: namespace, id: id), partialReference: nil,
            resource: LocalFileMediaResource(fileId: id), previewRepresentations: [],
            videoThumbnails: thumbnails, immediateThumbnailData: nil, mimeType: mimeType,
            size: size, attributes: attributes, alternativeRepresentations: alternatives
        )
    }

    func testFileNameOrderAndPassDisplaySizeBoundary() {
        let pass = file(mimeType: "application/octet-stream", attributes: [
            .FileName(fileName: "Boarding.PKPASS"), .FileName(fileName: "receipt.txt")
        ])
        XCTAssertEqual(pass.fileName, "Boarding.PKPASS")
        XCTAssertEqual(pass.indexableText, "Boarding.PKPASS receipt.txt")
        XCTAssertTrue(pass.isPass)
        XCTAssertTrue(pass.isDisplayablePass)
        XCTAssertTrue(pass.withUpdatedSize(1_048_576).isDisplayablePass)
        let oversized = pass.withUpdatedSize(1_048_577)
        XCTAssertTrue(oversized.isPass)
        XCTAssertFalse(oversized.isDisplayablePass)
        let reordered = pass.withUpdatedAttributes([.FileName(fileName: "receipt.txt"), .FileName(fileName: "Boarding.PKPASS")])
        XCTAssertFalse(reordered.isPass)
        XCTAssertEqual(reordered.indexableText, "receipt.txt Boarding.PKPASS")
        XCTAssertTrue(file(mimeType: "application/vnd.apple.pkpass", attributes: []).isPass)
    }

    func testStickerPredicatesRespectSizeMimeTypeAndSecretNamespace() {
        let sticker = TelegramMediaFileAttribute.Sticker(displayText: "⭐", packReference: nil, maskData: nil)
        let staticFile = file(mimeType: "image/webp", attributes: [sticker])
        XCTAssertTrue(staticFile.isStaticSticker)
        XCTAssertTrue(staticFile.withUpdatedSize(307_199).isStaticSticker)
        XCTAssertFalse(staticFile.withUpdatedSize(307_200).isStaticSticker)
        let attributes: [TelegramMediaFileAttribute] = [sticker, .Animated, .FileName(fileName: "motion.tgs")]
        let animated = file(mimeType: "application/x-tgsticker", attributes: attributes)
        XCTAssertTrue(animated.isSticker)
        XCTAssertTrue(animated.isAnimated)
        XCTAssertTrue(animated.isAnimatedSticker)
        XCTAssertFalse(animated.isStaticSticker)
        XCTAssertFalse(animated.withUpdatedAttributes([sticker, .Animated]).isAnimatedSticker)
        let secret = file(namespace: Namespaces.Media.CloudSecretFile, mimeType: "application/x-tgsticker", attributes: attributes)
        XCTAssertFalse(secret.isSticker)
        XCTAssertFalse(secret.isAnimated)
        XCTAssertFalse(secret.isAnimatedSticker)
        XCTAssertFalse(secret.isStaticSticker)
    }

    func testVideoAttributesSuppressMusicAndFirstVideoControlsRoundAndPreload() {
        let dimensions = PixelDimensions(width: 640, height: 360)
        let music = TelegramMediaFileAttribute.Audio(isVoice: false, duration: 21, title: "Track", performer: nil, waveform: nil)
        let voice = TelegramMediaFileAttribute.Audio(isVoice: true, duration: 2, title: nil, performer: nil, waveform: Data([8, 2]))
        let regular = TelegramMediaFileAttribute.Video(duration: 2, size: dimensions, flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: "av01")
        let round = TelegramMediaFileAttribute.Video(duration: 2, size: dimensions, flags: [.instantRoundVideo], preloadSize: 128, coverTime: nil, videoCodec: nil)
        let audio = file(mimeType: "audio/mpeg", attributes: [music])
        XCTAssertTrue(audio.isMusic)
        XCTAssertFalse(audio.isVoice)
        XCTAssertFalse(audio.isVideo)
        let video = audio.withUpdatedAttributes([music, regular, voice, round])
        XCTAssertTrue(video.isVideo)
        XCTAssertFalse(video.isMusic)
        XCTAssertTrue(video.isVoice)
        XCTAssertFalse(video.isInstantVideo)
        XCTAssertNil(video.preloadSize)
        let roundFirst = video.withUpdatedAttributes([round, regular])
        XCTAssertTrue(roundFirst.isInstantVideo)
        XCTAssertEqual(roundFirst.preloadSize, 128)
        XCTAssertFalse(file(mimeType: "video/mp4", attributes: []).isVideo)
    }

    func testEmojiAndPremiumEffectPredicatesUseDifferentAttributesAndResources() {
        let dimensions = PixelDimensions(width: 50, height: 50)
        let ordinary = TelegramMediaFile.VideoThumbnail(dimensions: dimensions, resource: LocalFileMediaResource(fileId: 12))
        let effectResource = CloudDocumentSizeMediaResource(datacenterId: 2, documentId: 15, accessHash: 3, sizeSpec: "f", fileReference: nil)
        let effect = TelegramMediaFile.VideoThumbnail(dimensions: dimensions, resource: effectResource)
        let emoji = TelegramMediaFileAttribute.CustomEmoji(isPremium: false, isSingleColor: true, alt: "⭐", packReference: nil)
        let videoEmoji = file(mimeType: "video/webm", attributes: [emoji, .NoPremium], thumbnails: [ordinary, effect])
        XCTAssertTrue(videoEmoji.isCustomEmoji)
        XCTAssertTrue(videoEmoji.isVideoEmoji)
        XCTAssertTrue(videoEmoji.isVideoSticker)
        XCTAssertFalse(videoEmoji.isSticker)
        XCTAssertFalse(videoEmoji.isStaticEmoji)
        XCTAssertFalse(videoEmoji.isPremiumEmoji)
        XCTAssertFalse(videoEmoji.isCustomTemplateEmoji)
        XCTAssertTrue(videoEmoji.noPremium)
        XCTAssertTrue(videoEmoji.isPremiumSticker)
        XCTAssertEqual(videoEmoji.premiumEffect?.resource.id, effectResource.id)
        let template = TelegramMediaFileAttribute.CustomEmoji(isPremium: true, isSingleColor: false, alt: "⭐", packReference: .id(id: 1_269_403_972_611_866_647, accessHash: 2))
        let staticEmoji = file(mimeType: "image/webp", attributes: [template], thumbnails: [ordinary])
        XCTAssertTrue(staticEmoji.isStaticEmoji)
        XCTAssertTrue(staticEmoji.isPremiumEmoji)
        XCTAssertTrue(staticEmoji.isCustomTemplateEmoji)
        XCTAssertFalse(staticEmoji.isPremiumSticker)
        XCTAssertNil(staticEmoji.premiumEffect)
    }

    func testCopyOperationsPreserveNestedMediaAndOriginalValues() {
        let dimensions = PixelDimensions(width: 40, height: 30)
        let previewResource = LocalFileMediaResource(fileId: 20)
        let preview = TelegramMediaImageRepresentation(dimensions: dimensions, resource: previewResource, progressiveSizes: [4, 8], immediateThumbnailData: nil)
        let thumbnail = TelegramMediaFile.VideoThumbnail(dimensions: dimensions, resource: previewResource)
        let cover = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 21), representations: [preview], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let alternative = file(id: 22, mimeType: "video/webm", attributes: [.FileName(fileName: "alternative.webm")])
        let original = file(mimeType: "video/mp4", size: 19, attributes: [.FileName(fileName: "original.mp4")], thumbnails: [thumbnail], alternatives: [alternative])
            .withUpdatedPartialReference(.savedGif)
            .withUpdatedPreviewRepresentations([preview])
            .withUpdatedVideoCover(cover)
            .withUpdatedImmediateThumnailData(Data([2, 3]))
        let replacement = LocalFileMediaResource(fileId: 33)
        let updated = original.withUpdatedResource(replacement).withUpdatedSize(nil).withUpdatedAttributes([.HasLinkedStickers])
        XCTAssertFalse(updated === original)
        XCTAssertEqual(updated.fileId, MediaId(namespace: Namespaces.Media.CloudFile, id: 11))
        XCTAssertEqual(updated.resource.id, replacement.id)
        XCTAssertEqual(updated.partialReference, .savedGif)
        XCTAssertEqual(updated.previewRepresentations, [preview])
        XCTAssertEqual(updated.videoThumbnails, [thumbnail])
        XCTAssertEqual(updated.videoCover?.imageId, cover.imageId)
        XCTAssertEqual(updated.immediateThumbnailData, Data([2, 3]))
        XCTAssertEqual(updated.alternativeRepresentations.map(\.fileId), [alternative.fileId])
        XCTAssertEqual(updated.mimeType, "video/mp4")
        XCTAssertNil(updated.size)
        XCTAssertNil(updated.fileName)
        XCTAssertTrue(updated.hasLinkedStickers)
        XCTAssertEqual(original.resource.id, LocalFileMediaResource(fileId: 11).id)
        XCTAssertEqual(original.size, 19)
        XCTAssertEqual(original.fileName, "original.mp4")
        XCTAssertFalse(original.hasLinkedStickers)
    }

    func testLegacyPostboxVideoAttributeUsesIntegerDurationAndPreservesCodec() {
        let encoder = PostboxEncoder()
        encoder.encodeInt32(4, forKey: "t")
        encoder.encodeInt32(7, forKey: "du")
        encoder.encodeInt32(320, forKey: "w")
        encoder.encodeInt32(240, forKey: "h")
        encoder.encodeInt32(3, forKey: "f")
        encoder.encodeInt32(512, forKey: "prs")
        encoder.encodeDouble(1.25, forKey: "ct")
        encoder.encodeString("av01", forKey: "vc")
        let decoded = TelegramMediaFileAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertEqual(decoded, .Video(duration: 7, size: PixelDimensions(width: 320, height: 240), flags: [.instantRoundVideo, .supportsStreaming], preloadSize: 512, coverTime: 1.25, videoCodec: "av01"))
    }

    func testCodableAndFlatBuffersKeepVideoCodecAndHandleZeroOptionals() throws {
        initializeAccountManagement()
        let dimensions = PixelDimensions(width: 640, height: 360)
        let video = TelegramMediaFileAttribute.Video(duration: 2.5, size: dimensions, flags: [.supportsStreaming], preloadSize: 0, coverTime: 0, videoCodec: "hvc1")
        let alternative = file(id: 22, mimeType: "video/webm", attributes: [.FileName(fileName: "alternate.webm")])
        let original = file(mimeType: "video/mp4", size: 9_007_199_254_740_993, attributes: [video], alternatives: [alternative])
        let codable = try JSONDecoder().decode(TelegramMediaFile.self, from: JSONEncoder().encode(original))

        let index = ItemCollectionItemIndex(index: 2, id: 11)
        let encoder = PostboxEncoder()
        StickerPackItem(index: index, file: original, indexKeys: []).encode(encoder)
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
        let flatBytes = try XCTUnwrap(decoder.decodeDataForKey("fd"))
        let flat = try XCTUnwrap(StickerPackItem(index: index, serializedFile: flatBytes, indexKeys: [])).file._parse()

        for restored in [codable, flat] {
            XCTAssertEqual(restored.fileId, MediaId(namespace: Namespaces.Media.CloudFile, id: 11))
            XCTAssertEqual(restored.size, 9_007_199_254_740_993)
            XCTAssertEqual(restored.mimeType, "video/mp4")
            XCTAssertEqual(restored.alternativeRepresentations.map(\.fileName), ["alternate.webm"])
        }
        XCTAssertEqual(codable.attributes, [.Video(duration: 2.5, size: dimensions, flags: [.supportsStreaming], preloadSize: 0, coverTime: 0, videoCodec: "hvc1")])
        XCTAssertEqual(flat.attributes, [.Video(duration: 2.5, size: dimensions, flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: "hvc1")])
    }
}
