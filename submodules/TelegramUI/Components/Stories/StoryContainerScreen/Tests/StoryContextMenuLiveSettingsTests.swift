import XCTest
import TelegramCore
@testable import StoryContainerScreen

final class StoryContextMenuLiveSettingsTests: XCTestCase {
    private let liveStream: EngineMedia = .liveStream(TelegramMediaLiveStream(call: GroupCallReference(id: 1, accessHash: 2), kind: .rtc))
    private let image: EngineMedia = .image(TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))
    private let video: EngineMedia = .file(TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.Video(duration: 5.0, size: PixelDimensions(width: 720, height: 1280), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: []))

    // A normal photo or video story of a channel or group its admin can post to has no stream to configure (#244).
    func testNormalStoryOfAdminedChannelHasNoLiveSettings() {
        XCTAssertFalse(storyContextMenuOffersLiveSettings(media: self.image, canPostStories: true))
        XCTAssertFalse(storyContextMenuOffersLiveSettings(media: self.video, canPostStories: true))
    }

    func testLiveStoryOfAdminedChannelHasLiveSettings() {
        XCTAssertTrue(storyContextMenuOffersLiveSettings(media: self.liveStream, canPostStories: true))
    }

    func testLiveStoryWithoutPostingRightsHasNoLiveSettings() {
        XCTAssertFalse(storyContextMenuOffersLiveSettings(media: self.liveStream, canPostStories: false))
    }
}
