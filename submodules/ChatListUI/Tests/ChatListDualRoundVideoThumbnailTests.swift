import XCTest
import TelegramCore
import DualRoundVideoModel
import DualRoundVideoMessageData
@testable import ChatListUI

/// A dual round video message's thumbnail is the message at its start drawn over its canvas: the sender's drawn start,
/// or a picture of the file's whole frame (the server's thumbnails, of its first frame) cut to the camera in the big
/// circle at the start. The chat list cuts it to the shape the message starts in, so no white shows around a heart or a
/// hexagon.
final class ChatListDualRoundVideoThumbnailTests: XCTestCase {
    /// A message whose display metadata fails its check is logged once; a test process has no shared logger otherwise.
    private static let loggerInstalled: Bool = {
        let path = NSTemporaryDirectory() + "ChatListDualRoundVideoThumbnailTests-logs"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        return true
    }()

    override func setUp() {
        super.setUp()
        let _ = Self.loggerInstalled
    }

    private let heart = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [DualRoundVideoTimedInput(time: 0.0, input: .setShape(.heart, animated: false))], reactions: [], flips: [])

    private func message(derivedData: [String: Data]?, media: [EngineMedia] = []) -> EngineMessage {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
        var attributes: [EngineMessage.Attribute] = []
        if let derivedData {
            attributes.append(DerivedDataMessageAttribute(data: derivedData.mapValues { EngineCodableEntry(data: $0) }))
        }
        return EngineMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes, media: media, peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testADualMessagesThumbnailIsCutToTheShapeItStartsIn() throws {
        let size = CGSize(width: 40.0, height: 40.0)
        let message = self.message(derivedData: [DualRoundVideoMetadata.derivedDataKey: self.heart.encodedData()])
        let cut = try XCTUnwrap(chatListDualRoundVideoThumbnailCut(message: message, size: size))
        let outline = try XCTUnwrap(cut.outline)
        self.assertRect(cut.wholeFrameContentsRect, CGRect(x: 0.0, y: 0.0, width: 576.0 / 848.0, height: 576.0 / 848.0))
        let expected = self.heart.startOutline(inCanvas: CGRect(origin: CGPoint(), size: size))
        XCTAssertEqual(outline.boundingBoxOfPath, expected.boundingBoxOfPath)
        XCTAssertTrue(outline.contains(CGPoint(x: 20.0, y: 20.0)))
        // The canvas's corners and the heart's cleft are white in the thumbnail.
        XCTAssertFalse(outline.contains(CGPoint(x: 1.0, y: 1.0)))
        XCTAssertFalse(outline.contains(CGPoint(x: 39.0, y: 39.0)))
        let square = DualRoundVideoLayout.square(in: CGRect(origin: CGPoint(), size: size))
        let cleft = DualRoundVideoShape.heart.profile.radius(at: -.pi / 2.0)
        XCTAssertFalse(outline.contains(CGPoint(x: square.midX, y: square.midY - square.width / 2.0 * (cleft + 1.0) / 2.0)))
    }

    func testAnyOtherMessagesThumbnailIsLeftAsItIs() {
        let size = CGSize(width: 40.0, height: 40.0)
        XCTAssertNil(chatListDualRoundVideoThumbnailCut(message: self.message(derivedData: nil), size: size), "a plain video")
        XCTAssertNil(chatListDualRoundVideoThumbnailCut(message: self.message(derivedData: ["widgetStorage": self.heart.encodedData()]), size: size), "another derived data entry")
        XCTAssertNil(chatListDualRoundVideoThumbnailCut(message: self.message(derivedData: [DualRoundVideoMetadata.derivedDataKey: Data("garbage".utf8)]), size: size), "an entry this build cannot read")
    }

    private func assertRect(_ rect: CGRect, _ expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rect.minX, expected.minX, accuracy: 0.0005, file: file, line: line)
        XCTAssertEqual(rect.minY, expected.minY, accuracy: 0.0005, file: file, line: line)
        XCTAssertEqual(rect.width, expected.width, accuracy: 0.0005, file: file, line: line)
        XCTAssertEqual(rect.height, expected.height, accuracy: 0.0005, file: file, line: line)
    }

    /// The heart sent with display metadata (the recorder's rects: the main side's circle, the secondary side's).
    private func video(events: [DualRoundVideoDisplayEvent]) -> TelegramMediaFile {
        let attribute: TelegramMediaFileAttribute = .Video(duration: 2.0, size: PixelDimensions(width: 848, height: 848), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: TelegramMediaVideoDisplayMetadata(events))
        return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [attribute], alternativeRepresentations: [])
    }

    private var sentEvents: [DualRoundVideoDisplayEvent] {
        return [
            DualRoundVideoDisplayEvent(pts: 0, isInstant: true, data: .trackMap(primary: DualRoundVideoDisplayRect(x: 480, y: 480, w: 4800, h: 4800), secondary: DualRoundVideoDisplayRect(x: 5987, y: 227, w: 2267, h: 2267))),
            DualRoundVideoDisplayEvent(pts: 0, isInstant: true, data: .layout(swapped: false, pip: true)),
            DualRoundVideoDisplayEvent(pts: 0, isInstant: true, data: .shape(.heart)),
            DualRoundVideoDisplayEvent(pts: 0, isInstant: true, data: .pipCorner(left: false, bottom: false))
        ]
    }

    /// A received copy has only the server's thumbnails, of the file's whole frame: cut to the main side (the camera in
    /// the big circle at the start, with the canvas around it), then to the heart.
    func testAReceivedMessagesThumbnailIsCutToTheStartsLargePicture() throws {
        let size = CGSize(width: 40.0, height: 40.0)
        let message = self.message(derivedData: nil, media: [.file(self.video(events: self.sentEvents))])
        let layout = try XCTUnwrap(dualRoundVideoMessageLayout(of: message))
        guard case .events = layout else {
            return XCTFail("\(layout)")
        }
        let cut = try XCTUnwrap(chatListDualRoundVideoThumbnailCut(message: message, size: size))
        self.assertRect(cut.wholeFrameContentsRect, CGRect(x: 0.0, y: 0.0, width: 576.0 / 848.0, height: 576.0 / 848.0))
        let outline = try XCTUnwrap(cut.outline)
        XCTAssertEqual(outline.boundingBoxOfPath, layout.startOutline(inCanvas: CGRect(origin: CGPoint(), size: size)).boundingBoxOfPath)
        XCTAssertEqual(cut.drawnStartRepresentations.count, 1, "the drawn start's own key only")
    }

    /// Display metadata that fails its check plays plain, one camera in a circle: its thumbnail is a plain round video's,
    /// the whole box cut round (no shape's outline), of the circle it plays.
    func testFailedMetadatasThumbnailIsTheCircleItPlays() throws {
        let size = CGSize(width: 40.0, height: 40.0)
        let broken = self.sentEvents + [DualRoundVideoDisplayEvent(pts: 1, isInstant: false, data: .pipMove(x: 20000, y: 0))]
        let message = self.message(derivedData: nil, media: [.file(self.video(events: broken))])
        guard case .failed? = dualRoundVideoMessageLayout(of: message) else {
            return XCTFail("\(String(describing: dualRoundVideoMessageLayout(of: message)))")
        }
        let cut = try XCTUnwrap(chatListDualRoundVideoThumbnailCut(message: message, size: size))
        XCTAssertNil(cut.outline)
        self.assertRect(cut.wholeFrameContentsRect, CGRect(x: 48.0 / 848.0, y: 48.0 / 848.0, width: 480.0 / 848.0, height: 480.0 / 848.0))
        XCTAssertTrue(cut.drawnStartRepresentations.isEmpty)
    }
}
