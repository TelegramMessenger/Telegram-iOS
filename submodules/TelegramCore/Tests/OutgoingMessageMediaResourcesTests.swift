import Foundation
import XCTest
import Postbox
@testable import TelegramCore

// The resources an unsent or failed message uploads from, which the stale converted media cleanup keeps: a file, a
// photo with its Live Photo video, either of them inside paid content, and a rich message's page media.
final class OutgoingMessageMediaResourcesTests: XCTestCase {
    private func resource(_ path: String) -> LocalFileReferenceMediaResource {
        return LocalFileReferenceMediaResource(localFilePath: path, randomId: Int64.random(in: Int64.min ... Int64.max))
    }

    private func file(_ path: String, thumbnail: String? = nil) -> TelegramMediaFile {
        let previewRepresentations = thumbnail.flatMap { [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 90), resource: self.resource($0), progressiveSizes: [], immediateThumbnailData: nil)] } ?? []
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: 1 ... Int64.max)), partialReference: nil, resource: self.resource(path), previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [], alternativeRepresentations: [])
    }

    private func livePhoto(_ imagePath: String, video videoPath: String) -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: 1 ... Int64.max)), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1280, height: 960), resource: self.resource(imagePath), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [], video: self.file(videoPath))
    }

    private func paths(_ media: [Media], attributes: [MessageAttribute] = []) -> Set<String> {
        return Set(outgoingMessageMediaResources(media: media, attributes: attributes).compactMap { ($0 as? LocalFileReferenceMediaResource)?.localFilePath })
    }

    func testCollectsFilesAndLivePhotoVideos() {
        XCTAssertEqual(self.paths([self.file("gif.mp4", thumbnail: "gif.jpg"), self.livePhoto("live.jpg", video: "live.mp4")]), ["gif.mp4", "gif.jpg", "live.jpg", "live.mp4"])
    }

    func testCollectsTheMediaInsidePaidContent() {
        let paid = TelegramMediaPaidContent(amount: 10, extendedMedia: [
            .full(media: self.file("paid-gif.mp4")),
            .full(media: self.livePhoto("paid-live.jpg", video: "paid-live.mp4")),
            .preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)
        ])
        XCTAssertEqual(self.paths([paid]), ["paid-gif.mp4", "paid-live.jpg", "paid-live.mp4"])
    }

    func testCollectsTheMediaOfARichMessagesPages() {
        let gif = self.file("rich-gif.mp4")
        let live = self.livePhoto("rich-live.jpg", video: "rich-live.mp4")
        let page = InstantPage(blocks: [], media: [gif.fileId: .file(gif)], isComplete: true, rtl: false, url: "", views: nil)
        let fullPage = InstantPage(blocks: [], media: [live.imageId: .image(live)], isComplete: true, rtl: false, url: "", views: nil)
        let attribute = RichTextMessageAttribute(instantPage: page, fullInstantPage: fullPage)
        XCTAssertEqual(self.paths([], attributes: [attribute]), ["rich-gif.mp4", "rich-live.jpg", "rich-live.mp4"])
    }
}
