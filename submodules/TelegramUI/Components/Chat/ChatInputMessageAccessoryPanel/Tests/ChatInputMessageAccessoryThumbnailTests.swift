import XCTest
import TelegramCore
import ChatInputMessageAccessoryPanel

private func makeRepresentation(width: Int32, height: Int32) -> TelegramMediaImageRepresentation {
    return TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: width, height: height), resource: LocalFileMediaResource(fileId: Int64(width) * 10000 + Int64(height)), progressiveSizes: [], immediateThumbnailData: nil)
}

private func makeImage(representations: [TelegramMediaImageRepresentation]) -> TelegramMediaImage {
    return TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 1), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func makeFile(mimeType: String, previewRepresentations: [TelegramMediaImageRepresentation] = [], immediateThumbnailData: Data? = nil, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
    return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 2), previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: immediateThumbnailData, mimeType: mimeType, size: 1024, attributes: attributes, alternativeRepresentations: [])
}

private func videoAttribute(width: Int32, height: Int32, flags: TelegramMediaVideoFlags = []) -> TelegramMediaFileAttribute {
    return .Video(duration: 3.0, size: PixelDimensions(width: width, height: height), flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil)
}

final class ChatInputMessageAccessoryThumbnailTests: XCTestCase {
    func testPhotoShowsItsLargestRepresentation() {
        let image = makeImage(representations: [makeRepresentation(width: 90, height: 60), makeRepresentation(width: 1280, height: 853)])
        let thumbnail = chatInputMessageAccessoryThumbnail(media: [image])
        XCTAssertTrue(thumbnail?.media === image)
        XCTAssertEqual(thumbnail?.dimensions, CGSize(width: 1280.0, height: 853.0))
        XCTAssertEqual(thumbnail?.isRound, false)
    }

    func testVideoWithPreviewShowsAThumbnail() {
        let file = makeFile(mimeType: "video/mp4", previewRepresentations: [makeRepresentation(width: 320, height: 180)], attributes: [videoAttribute(width: 1280, height: 720)])
        let thumbnail = chatInputMessageAccessoryThumbnail(media: [file])
        XCTAssertTrue(thumbnail?.media === file)
        XCTAssertEqual(thumbnail?.dimensions, CGSize(width: 1280.0, height: 720.0))
        XCTAssertEqual(thumbnail?.isRound, false)

        // Without its own dimensions, a video takes its preview's.
        let withoutDimensions = makeFile(mimeType: "video/mp4", previewRepresentations: [makeRepresentation(width: 320, height: 180)], attributes: [videoAttribute(width: 0, height: 0)])
        XCTAssertEqual(chatInputMessageAccessoryThumbnail(media: [withoutDimensions])?.dimensions, CGSize(width: 320.0, height: 180.0))
    }

    // #35: a video that carries no preview representation (only a stripped thumbnail, or nothing; its first frame is
    // drawn once the file is local) showed no thumbnail, although the reply header in the bubble shows one.
    func testVideoWithoutPreviewShowsAThumbnailAtTheVideosAspect() {
        let file = makeFile(mimeType: "video/mp4", attributes: [videoAttribute(width: 720, height: 1280)])
        let thumbnail = chatInputMessageAccessoryThumbnail(media: [file])
        XCTAssertTrue(thumbnail?.media === file)
        XCTAssertEqual(thumbnail?.dimensions, CGSize(width: 720.0, height: 1280.0))
        XCTAssertEqual(thumbnail?.isRound, false)
    }

    func testVideoWithOnlyAStrippedThumbnailShowsAThumbnail() {
        let file = makeFile(mimeType: "video/mp4", immediateThumbnailData: Data([1, 2, 3]), attributes: [videoAttribute(width: 1280, height: 720)])
        XCTAssertTrue(chatInputMessageAccessoryThumbnail(media: [file])?.media === file)
    }

    func testRoundVideoIsRound() {
        let withPreview = makeFile(mimeType: "video/mp4", previewRepresentations: [makeRepresentation(width: 240, height: 240)], attributes: [videoAttribute(width: 384, height: 384, flags: [.instantRoundVideo])])
        XCTAssertEqual(chatInputMessageAccessoryThumbnail(media: [withPreview])?.isRound, true)

        let withoutPreview = makeFile(mimeType: "video/mp4", attributes: [videoAttribute(width: 384, height: 384, flags: [.instantRoundVideo])])
        XCTAssertEqual(chatInputMessageAccessoryThumbnail(media: [withoutPreview])?.isRound, true)
    }

    func testGifShowsAThumbnail() {
        let file = makeFile(mimeType: "video/mp4", attributes: [.Animated, videoAttribute(width: 480, height: 270)])
        let thumbnail = chatInputMessageAccessoryThumbnail(media: [file])
        XCTAssertTrue(thumbnail?.media === file)
        XCTAssertEqual(thumbnail?.dimensions, CGSize(width: 480.0, height: 270.0))
    }

    func testDocumentWithPreviewShowsItsPreview() {
        let file = makeFile(mimeType: "application/pdf", previewRepresentations: [makeRepresentation(width: 90, height: 120)], attributes: [.FileName(fileName: "a.pdf")])
        XCTAssertEqual(chatInputMessageAccessoryThumbnail(media: [file])?.dimensions, CGSize(width: 90.0, height: 120.0))
    }

    func testFileWithNothingToDrawShowsNone() {
        let document = makeFile(mimeType: "application/pdf", attributes: [.FileName(fileName: "a.pdf")])
        XCTAssertNil(chatInputMessageAccessoryThumbnail(media: [document]))

        // An image sent as a file has dimensions but no preview; only a video has a frame to draw.
        let imageDocument = makeFile(mimeType: "image/png", attributes: [.ImageSize(size: PixelDimensions(width: 800, height: 600)), .FileName(fileName: "a.png")])
        XCTAssertNil(chatInputMessageAccessoryThumbnail(media: [imageDocument]))

        let emptyVideo = makeFile(mimeType: "video/mp4", attributes: [videoAttribute(width: 0, height: 0)])
        XCTAssertNil(chatInputMessageAccessoryThumbnail(media: [emptyVideo]))
    }

    func testStickersShowNone() {
        let sticker = makeFile(mimeType: "image/webp", previewRepresentations: [makeRepresentation(width: 128, height: 128)], attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))])
        XCTAssertNil(chatInputMessageAccessoryThumbnail(media: [sticker]))

        let animatedSticker = makeFile(mimeType: "application/x-tgsticker", previewRepresentations: [makeRepresentation(width: 128, height: 128)], attributes: [.FileName(fileName: "sticker.tgs")])
        XCTAssertNil(chatInputMessageAccessoryThumbnail(media: [animatedSticker]))

        let videoSticker = makeFile(mimeType: "video/webm", previewRepresentations: [makeRepresentation(width: 128, height: 128)], attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), videoAttribute(width: 512, height: 512)])
        XCTAssertNil(chatInputMessageAccessoryThumbnail(media: [videoSticker]))

        let customEmoji = makeFile(mimeType: "video/webm", attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: "", packReference: nil), videoAttribute(width: 100, height: 100)])
        XCTAssertNil(chatInputMessageAccessoryThumbnail(media: [customEmoji]))
    }

    func testFirstVisualMediaWins() {
        let image = makeImage(representations: [makeRepresentation(width: 100, height: 100)])
        let video = makeFile(mimeType: "video/mp4", attributes: [videoAttribute(width: 1280, height: 720)])
        XCTAssertTrue(chatInputMessageAccessoryThumbnail(media: [video, image])?.media === video)
        XCTAssertNil(chatInputMessageAccessoryThumbnail(media: []))
    }
}
