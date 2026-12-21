import Foundation
import XCTest
import CoreGraphics
import CoreMedia
import AVFoundation
import CoreVideo
import UIKit
import MediaResources
import TelegramCore
import DualRoundVideoModel
import DualRoundVideoFile
import DualRoundVideoMessageData
@testable import DualVideoMessageCamera

final class DualVideoMessageEnqueueTests: XCTestCase {
    private let metadata = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 3.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [
        DualRoundVideoTimedInput(time: 0.4, input: .setShape(.heart, animated: true)),
        DualRoundVideoTimedInput(time: 1.0, input: .beginPipDrag),
        DualRoundVideoTimedInput(time: 1.1, input: .updatePipDrag(center: CGPoint(x: 0.3, y: 0.7))),
        DualRoundVideoTimedInput(time: 1.2, input: .endPipDrag(velocity: CGPoint(x: -1.0, y: 2.0)))
    ], reactions: [], flips: [])

    private let sides = DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front)])

    /// The layout goes in the file's attribute now (layer 239), not in the message's derived data.
    func testNoDerivedData() {
        let attributes = DualVideoMessageEnqueue.messageAttributes(isViewOnce: false)
        XCTAssertFalse(attributes.contains { $0 is DerivedDataMessageAttribute })
        XCTAssertFalse(attributes.contains { $0 is AutoremoveTimeoutMessageAttribute })
    }

    func testViewOnceAddsAutoremoveAttribute() {
        let attributes = DualVideoMessageEnqueue.messageAttributes(isViewOnce: true)
        let timers = attributes.compactMap { $0 as? AutoremoveTimeoutMessageAttribute }
        XCTAssertEqual(timers.count, 1)
        XCTAssertEqual(timers.first?.timeout, viewOnceTimeout)
        XCTAssertFalse(attributes.contains { $0 is DerivedDataMessageAttribute })
    }

    func testDisplayMetadataInFileAttribute() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("enqueue-metadata-\(UUID().uuidString).mp4")
        defer {
            try? FileManager.default.removeItem(at: url)
        }
        try await Self.writeBlueFile(to: url)
        let store = RecordingResourceStore()
        let message = DualVideoMessageEnqueue.makeMessage(resources: store, fileURL: url, metadata: self.metadata, sides: self.sides, timescale: 600, previewImage: nil, isViewOnce: false)
        defer {
            for moved in store.moved {
                try? FileManager.default.removeItem(atPath: moved.path)
            }
        }
        let file = try XCTUnwrap(Self.file(of: message))
        let expected = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: self.metadata, sides: self.sides, timescale: 600))
        XCTAssertEqual(Self.displayMetadata(of: file), TelegramMediaVideoDisplayMetadata(expected))
        guard case let .message(_, attributes, _, _, _, _, _, _, _, _)? = message else {
            return XCTFail("no message")
        }
        XCTAssertFalse(attributes.contains { $0 is DerivedDataMessageAttribute })
    }

    /// A file without its side track or timescale goes without the field (still a round video).
    func testNoSidesNoDisplayMetadata() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("enqueue-nosides-\(UUID().uuidString).mp4")
        defer {
            try? FileManager.default.removeItem(at: url)
        }
        try await Self.writeBlueFile(to: url)
        let store = RecordingResourceStore()
        let message = DualVideoMessageEnqueue.makeMessage(resources: store, fileURL: url, metadata: self.metadata, sides: nil, timescale: 600, previewImage: nil, isViewOnce: false)
        defer {
            for moved in store.moved {
                try? FileManager.default.removeItem(atPath: moved.path)
            }
        }
        let file = try XCTUnwrap(Self.file(of: message))
        XCTAssertNil(Self.displayMetadata(of: file))
        XCTAssertTrue(file.isInstantVideo)
    }

    /// The trades come from the finished file's own side track, at its video's timescale, on its trading frames.
    func testTradesFromTheFile() async throws {
        let recorded = FileManager.default.temporaryDirectory.appendingPathComponent("enqueue-trades-\(UUID().uuidString).mp4")
        let finished = FileManager.default.temporaryDirectory.appendingPathComponent("enqueue-trades-finished-\(UUID().uuidString).mp4")
        defer {
            try? FileManager.default.removeItem(at: recorded)
            try? FileManager.default.removeItem(at: finished)
        }
        // Front on the main side, back from frame 10, front again from frame 20 (30 fps).
        try await Self.writeBlueFile(to: recorded, frames: 30, left: { $0 >= 10 && $0 < 20 ? .back : .front })
        try await DualRoundVideoFileFinisher.finish(AVURLAsset(url: recorded), timeRange: nil, to: finished)

        let readSides = await DualRoundVideoFileReader.sides(of: finished)
        let readTimescale = await DualRoundVideoFileReader.videoTimescale(of: finished)
        let sides = try XCTUnwrap(readSides)
        let timescale = try XCTUnwrap(readTimescale)
        let frameTimes = await DualRoundVideoFileReader.frameTimes(of: finished)
        XCTAssertEqual(sides.samples.map(\.left), [.front, .back, .front])

        let metadata = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 1.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [
            DualRoundVideoTimedInput(time: 0.3, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil)),
            DualRoundVideoTimedInput(time: 0.63, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: true, flipDirection: nil))
        ], reactions: [], flips: [])
        let store = RecordingResourceStore()
        let message = DualVideoMessageEnqueue.makeMessage(resources: store, fileURL: finished, metadata: metadata, sides: sides, timescale: timescale, previewImage: nil, isViewOnce: false)
        defer {
            for moved in store.moved {
                try? FileManager.default.removeItem(atPath: moved.path)
            }
        }
        let file = try XCTUnwrap(Self.file(of: message))
        let events = try XCTUnwrap(Self.displayMetadata(of: file)?.events)
        let trades = events.filter { event in
            if case .trackMap = event.data {
                return event.pts > 0
            }
            return false
        }
        XCTAssertEqual(trades.map(\.pts), sides.samples.dropFirst().map { Int64(($0.time * Double(timescale)).rounded()) })
        // Each lands on a frame of the file.
        let framePts = Set(frameTimes.map { Int64(($0 * Double(timescale)).rounded()) })
        for trade in trades {
            XCTAssertTrue(framePts.contains(trade.pts), "trade at \(trade.pts) of \(timescale) is on no frame: \(framePts.sorted())")
        }
    }

    /// The design's worked example, through the attribute and back.
    func testMappingRoundTrip() {
        let main = DualRoundVideoDisplayRect(x: 480, y: 480, w: 4800, h: 4800)
        let secondary = DualRoundVideoDisplayRect(x: 5987, y: 227, w: 2267, h: 2267)
        let events: [DualRoundVideoDisplayEvent] = [
            DualRoundVideoDisplayEvent(pts: 0, isInstant: true, data: .trackMap(primary: main, secondary: secondary)),
            DualRoundVideoDisplayEvent(pts: 0, isInstant: true, data: .layout(swapped: false, pip: true)),
            DualRoundVideoDisplayEvent(pts: 0, isInstant: true, data: .shape(.circle)),
            DualRoundVideoDisplayEvent(pts: 0, isInstant: true, data: .pipCorner(left: false, bottom: false)),
            DualRoundVideoDisplayEvent(pts: 1200, isInstant: false, data: .layout(swapped: true, pip: true)),
            DualRoundVideoDisplayEvent(pts: 1280, isInstant: true, data: .trackMap(primary: secondary, secondary: main)),
            DualRoundVideoDisplayEvent(pts: 1800, isInstant: false, data: .shape(.heart)),
            DualRoundVideoDisplayEvent(pts: 1900, isInstant: false, data: .shape(.hexagon)),
            DualRoundVideoDisplayEvent(pts: 2000, isInstant: true, data: .shape(.squircle)),
            DualRoundVideoDisplayEvent(pts: 2400, isInstant: false, data: .pipMove(x: 4224, y: 1536)),
            DualRoundVideoDisplayEvent(pts: 2700, isInstant: false, data: .pipMove(x: 1210, y: 4290)),
            DualRoundVideoDisplayEvent(pts: 2700, isInstant: false, data: .pipCorner(left: true, bottom: true))
        ]
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.Video(duration: 5.0, size: PixelDimensions(width: 848, height: 848), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        let back = DualRoundVideoDisplayEvents(TelegramMediaVideoDisplayMetadata(events), file: file)
        XCTAssertEqual(back, DualRoundVideoDisplayEvents(events: events, frameWidth: 848, frameHeight: 848, duration: 5.0))
    }

    private static func file(of message: EnqueueMessage?) -> TelegramMediaFile? {
        guard case let .message(_, _, _, mediaReference, _, _, _, _, _, _)? = message else {
            return nil
        }
        return mediaReference?.media as? TelegramMediaFile
    }

    private static func displayMetadata(of file: TelegramMediaFile) -> TelegramMediaVideoDisplayMetadata? {
        for attribute in file.attributes {
            if case let .Video(_, _, _, _, _, _, displayMetadata) = attribute {
                return displayMetadata
            }
        }
        return nil
    }

    /// The message shows the drawn preview (the compositor's first frame), not the file's first frame (its two sides);
    /// its size is the file's.
    func testMessageUsesDrawnPreviewAndFileSize() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("enqueue-test-\(UUID().uuidString).mp4")
        defer {
            try? FileManager.default.removeItem(at: url)
        }
        try await Self.writeBlueFile(to: url)
        let fileSize = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber).int64Value

        let preview = UIGraphicsImageRenderer(size: CGSize(width: 576.0, height: 576.0), format: Self.pointFormat()).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0.0, y: 0.0, width: 576.0, height: 576.0))
        }
        let store = RecordingResourceStore()
        let message = DualVideoMessageEnqueue.makeMessage(resources: store, fileURL: url, metadata: self.metadata, sides: self.sides, timescale: 600, previewImage: preview, isViewOnce: false)
        guard case let .message(_, _, _, mediaReference, _, _, _, _, _, _)? = message, let file = mediaReference?.media as? TelegramMediaFile else {
            XCTFail("no file message")
            return
        }
        let sizes: [PixelDimensions] = file.attributes.compactMap { attribute in
            if case let .Video(_, size, _, _, _, _, _) = attribute {
                return size
            }
            return nil
        }
        XCTAssertEqual(sizes, [PixelDimensions(width: 848, height: 848)])
        XCTAssertEqual(file.size, fileSize)
        XCTAssertEqual(store.moved.map(\.id), [EngineMediaResource.Id(file.resource.id)])
        for moved in store.moved {
            try? FileManager.default.removeItem(atPath: moved.path)
        }

        let thumbnail = try XCTUnwrap(file.previewRepresentations.first)
        let thumbnailData = try XCTUnwrap(store.stored[EngineMediaResource.Id(thumbnail.resource.id)])
        XCTAssertTrue(Self.isRed(thumbnailData), "the thumbnail is the drawn preview")

        // The drawn start under its own key only, which only the sender has. Never under the first frame's: that is the
        // file's whole frame, which the previews cut, and the one picture TelegramCore carries to the sent file's cloud id
        // (`applyMediaResourceChanges`), where a drawn start was cut as a whole frame.
        XCTAssertEqual(store.cached.count, 1)
        for cached in store.cached {
            XCTAssertEqual(cached.resource, EngineMediaResource.Id(file.resource.id))
            XCTAssertTrue(Self.isRed(cached.data), "the drawn preview")
        }
        XCTAssertTrue(store.cached.contains(where: { $0.representation is CachedDualRoundVideoStartRepresentation }))
        XCTAssertFalse(store.cached.contains(where: { $0.representation is CachedVideoFirstFrameRepresentation }))
    }

    /// A file without a video track makes no message: the builder returns nil and moves nothing into the media box. (The
    /// screen's report of it is not checked here.)
    func testAudioOnlyFileMakesNoMessage() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("enqueue-audio-\(UUID().uuidString).m4a")
        defer {
            try? FileManager.default.removeItem(at: url)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1
        ]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4410))
            buffer.frameLength = 4410
            try file.write(from: buffer)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let store = RecordingResourceStore()
        let message = DualVideoMessageEnqueue.makeMessage(resources: store, fileURL: url, metadata: self.metadata, sides: self.sides, timescale: 600, previewImage: nil, isViewOnce: false)
        XCTAssertNil(message)
        XCTAssertTrue(store.moved.isEmpty, "nothing goes into the media box")
    }

    private static func pointFormat() -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        return format
    }

    /// The middle of a JPEG is red.
    private static func isRed(_ data: Data) -> Bool {
        guard let image = UIImage(data: data)?.cgImage else {
            return false
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return false
        }
        // The image's middle pixel, alone in the 1×1 bitmap.
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: -width / 2.0, y: -height / 2.0, width: width, height: height))
        return pixel[0] > 200 && pixel[1] < 60 && pixel[2] < 60
    }

    /// An 848×848 file whose frames are blue, as the writer makes it: `frames` at 30 fps, `left(i)` on the main side.
    private static func writeBlueFile(to url: URL, frames: Int = 3, left: (Int) -> DualCameraPosition = { _ in .front }) async throws {
        let writer = try RoundVideoWriter(url: url, geometry: .standard, audio: false)
        for i in 0 ..< frames {
            let deadline = Date().addingTimeInterval(5.0)
            while !writer.isReadyForVideo, Date() < deadline {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            let pool = try XCTUnwrap(writer.pixelBufferPool)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixelBuffer = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer)).assumingMemoryBound(to: UInt8.self)
            let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
            for y in 0 ..< CVPixelBufferGetHeight(pixelBuffer) {
                for x in 0 ..< CVPixelBufferGetWidth(pixelBuffer) {
                    // BGRA
                    let pixel = base + y * rowBytes + x * 4
                    pixel[0] = 255
                    pixel[1] = 0
                    pixel[2] = 0
                    pixel[3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            writer.appendVideo(pixelBuffer, time: CMTime(value: CMTimeValue(i), timescale: 30), left: left(i))
        }
        let written: URL? = await withCheckedContinuation { continuation in
            writer.finish { url in
                continuation.resume(returning: url)
            }
        }
        XCTAssertEqual(written, url)
    }
}

/// Records what `makeMessage` puts into the media box.
private final class RecordingResourceStore: DualVideoMessageResourceStore {
    var moved: [(id: EngineMediaResource.Id, path: String)] = []
    var stored: [EngineMediaResource.Id: Data] = [:]
    var cached: [(resource: EngineMediaResource.Id, representation: EngineMediaResourceRepresentation, data: Data)] = []

    func moveResourceData(id: EngineMediaResource.Id, fromTempPath: String) {
        self.moved.append((id, fromTempPath))
    }

    func storeResourceData(id: EngineMediaResource.Id, data: Data) {
        self.stored[id] = data
    }

    func storeCachedRepresentation(resource: EngineMediaResource, representation: EngineMediaResourceRepresentation, data: Data) {
        self.cached.append((resource.id, representation, data))
    }
}
