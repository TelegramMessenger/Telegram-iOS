import Foundation
import XCTest
import TelegramCore
@testable import ShareItems

/// `shareItemGroupingKeys`: which shared items the share extension sends as albums (`standaloneSendEnqueueMessages`
/// sends a run of one key as one `messages.sendMultiMedia`).
final class ShareItemGroupingKeysTests: XCTestCase {
    private func keys(_ kinds: [ShareItemGroupingKind]) -> [Int64?] {
        var nextKey: Int64 = 0
        return shareItemGroupingKeys(kinds: kinds, makeKey: {
            nextKey += 1
            return nextKey
        })
    }

    func testPhotosAndVideosShareOneAlbum() {
        XCTAssertEqual(self.keys([.visualMedia, .visualMedia, .visualMedia]), [1, 1, 1])
    }

    func testMoreThanTenAreSplitIntoAlbumsOfTenInOrder() {
        let result = self.keys(Array(repeating: .visualMedia, count: 12))
        XCTAssertEqual(result, Array(repeating: 1, count: 10) + [2, 2])

        let twentyFive = self.keys(Array(repeating: .visualMedia, count: 25))
        XCTAssertEqual(twentyFive, Array(repeating: 1, count: 10) + Array(repeating: 2, count: 10) + Array(repeating: 3, count: 5))
    }

    func testASingleItemIsNotGrouped() {
        XCTAssertEqual(self.keys([.visualMedia]), [nil])
        XCTAssertEqual(self.keys([]), [])
    }

    func testFilesAndMusicAreGroupedOnlyAmongThemselves() {
        XCTAssertEqual(self.keys([.file, .file]), [1, 1])
        XCTAssertEqual(self.keys([.music, .music, .music]), [1, 1, 1])
        XCTAssertEqual(self.keys([.visualMedia, .visualMedia, .file]), [nil, nil, nil])
        XCTAssertEqual(self.keys([.music, .file]), [nil, nil])
    }

    /// A GIF, sticker or voice message among the photos is sent alone; the photos around it still form albums.
    func testAStandaloneItemIsSentAloneAndTheRestStillGroup() {
        XCTAssertEqual(self.keys([.visualMedia, .visualMedia, .standalone]), [1, 1, nil])
        XCTAssertEqual(self.keys([.visualMedia, .visualMedia, .standalone, .visualMedia, .visualMedia]), [1, 1, nil, 2, 2])
        XCTAssertEqual(self.keys([.visualMedia, .standalone]), [nil, nil])
        XCTAssertEqual(self.keys([.standalone, .standalone]), [nil, nil])
    }

    /// An album ends at a standalone item; the photos after it start a new one, not the 10th place of the old one.
    func testAStandaloneItemEndsAnAlbum() {
        let kinds: [ShareItemGroupingKind] = Array(repeating: .visualMedia, count: 9) + [.standalone] + Array(repeating: .visualMedia, count: 2)
        XCTAssertEqual(self.keys(kinds), Array(repeating: 1, count: 9) + [nil, 2, 2])
    }

    func testTextItemsHaveNoKey() {
        XCTAssertEqual(self.keys([.visualMedia, .text, .visualMedia]), [1, nil, 2])
        XCTAssertEqual(self.keys([.text, .text]), [nil, nil])
    }

    private func item(_ media: EngineRawMedia) -> PreparedShareItemContent {
        return .media(.media(.standalone(media: media)))
    }

    private func file(mimeType: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attributes, alternativeRepresentations: [])
    }

    private func video(flags: TelegramMediaVideoFlags) -> TelegramMediaFile {
        return self.file(mimeType: "video/mp4", attributes: [.Video(duration: 1.0, size: PixelDimensions(width: 100, height: 100), flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil)])
    }

    func testPhotosAndVideosAreVisualMedia() {
        let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        XCTAssertEqual(shareItemGroupingKind(self.item(image)), .visualMedia)
        XCTAssertEqual(shareItemGroupingKind(self.item(self.video(flags: [.supportsStreaming]))), .visualMedia)
    }

    /// A square video shared from a Telegram video message is sent as a round video, which is never part of an album.
    func testARoundVideoIsStandalone() {
        XCTAssertEqual(shareItemGroupingKind(self.item(self.video(flags: [.supportsStreaming, .instantRoundVideo]))), .standalone)
    }

    func testGifsAndStickersAreStandalone() {
        XCTAssertEqual(shareItemGroupingKind(self.item(self.file(mimeType: "video/mp4", attributes: [.Animated]))), .standalone)
        // A shared GIF converted to mp4 (`preparedShareItem`) carries a video attribute too.
        let convertedGif = self.file(mimeType: "video/mp4", attributes: [.Video(duration: 1.0, size: PixelDimensions(width: 100, height: 100), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil), .Animated, .FileName(fileName: "animation.mp4")])
        XCTAssertEqual(shareItemGroupingKind(self.item(convertedGif)), .standalone)
        XCTAssertEqual(shareItemGroupingKind(self.item(self.file(mimeType: "image/webp", attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)]))), .standalone)
    }

    func testDocumentsAndMusicAndText() {
        XCTAssertEqual(shareItemGroupingKind(self.item(self.file(mimeType: "application/pdf", attributes: [.FileName(fileName: "a.pdf")]))), .file)
        XCTAssertEqual(shareItemGroupingKind(self.item(self.file(mimeType: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 1, title: "t", performer: "p", waveform: nil)]))), .music)
        XCTAssertEqual(shareItemGroupingKind(.text("hello")), .text)
    }

    /// An mp3 or m4a without an audio attribute is music by its name's extension, so it does not join an album of
    /// documents.
    func testMusicIsRecognizedByItsFileExtension() {
        XCTAssertEqual(shareItemGroupingKind(self.item(self.file(mimeType: "application/octet-stream", attributes: [.FileName(fileName: "Track.MP3")]))), .music)
        XCTAssertEqual(shareItemGroupingKind(self.item(self.file(mimeType: "application/octet-stream", attributes: [.FileName(fileName: "Song.m4a")]))), .music)
        XCTAssertEqual(shareItemGroupingKind(self.item(self.file(mimeType: "application/octet-stream", attributes: [.FileName(fileName: ".mp3 notes.txt")]))), .file)
    }
}
