import XCTest
import AVFoundation
import SwiftSignalKit
import DualRoundVideoModel
@testable import DualRoundVideoPlayback

/// A received message's display metadata (layer 239) plays once the file's video track's timescale is read: the
/// design's "What needs the file".
final class DualRoundVideoPlaybackPresentationEventsTests: XCTestCase {
    private var temporaryFiles: [URL] = []

    override func tearDown() {
        for url in self.temporaryFiles {
            try? FileManager.default.removeItem(at: url)
        }
        self.temporaryFiles = []
        super.tearDown()
    }

    /// The front camera big with the back one small, the swap at 1.0 (the file trades its sides at 1.1), the heart at
    /// 1.5.
    private let metadata = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [
        DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil)),
        DualRoundVideoTimedInput(time: 1.5, input: .setShape(.heart, animated: true))
    ], reactions: [], flips: [])

    private func events() throws -> DualRoundVideoDisplayEvents {
        let sides = DualRoundVideoSideTimeline(samples: [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .front), DualRoundVideoSideTimeline.Sample(time: 1.1, left: .back)])
        let list = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: self.metadata, sides: sides, timescale: 600))
        return DualRoundVideoDisplayEvents(events: list, frameWidth: 848, frameHeight: 848, duration: 2.0)
    }

    private func presentation(_ events: DualRoundVideoDisplayEvents, path: String?, playsPlain: Bool = false) -> DualRoundVideoPlaybackPresentation {
        return DualRoundVideoPlaybackPresentation(layout: .events(events), previewImage: .single(nil), filePath: .single(path), headTimescale: .single(nil), captureProtected: false, playsPlain: playsPlain)
    }

    func testEventsDriverAfterTimescale() throws {
        let events = try self.events()
        let url = try self.writeVideo(timescale: 600)
        let presentation = self.presentation(events, path: url.path)
        XCTAssertNil(presentation.driver, "no timed layout before the file is read")
        XCTAssertNil(presentation.metadata)

        var published: [DualRoundVideoMetadata] = []
        let read = self.expectation(description: "the timed layout")
        presentation.onMetadata = { metadata in
            published.append(metadata)
            read.fulfill()
        }
        self.wait(for: [read], timeout: 10.0)
        let timed = try XCTUnwrap(events.metadata(timescale: 600))
        XCTAssertEqual(published, [timed])
        XCTAssertEqual(presentation.metadata, timed)
        XCTAssertFalse(presentation.isPlain)
        let driver = try XCTUnwrap(presentation.driver)
        // The camera big at the start is `.back` in a received message: the file traded its sides at 1.1.
        XCTAssertEqual(driver.sides?.left(at: 0.5), .back)
        XCTAssertEqual(driver.sides?.left(at: 1.1), .front)
        let afterSwap = timed.makeReplay().layout(at: 1.9)
        XCTAssertGreaterThan(afterSwap.front.scale, afterSwap.back.scale)
    }

    /// The file's head tells its timescale while the rest downloads: the timed layout and the driver come from it, so a
    /// message that plays as it downloads is drawn dual from its first frame, not from wherever the player is once the
    /// whole file is here.
    func testEventsDriverFromTheFilesHeadBeforeTheFile() throws {
        let events = try self.events()
        let presentation = DualRoundVideoPlaybackPresentation(layout: .events(events), previewImage: .single(nil), filePath: .never(), headTimescale: .single(600), captureProtected: false)
        var published: [DualRoundVideoMetadata] = []
        let read = self.expectation(description: "the timed layout")
        presentation.onMetadata = { metadata in
            published.append(metadata)
            read.fulfill()
        }
        self.wait(for: [read], timeout: 5.0)
        let timed = try XCTUnwrap(events.metadata(timescale: 600))
        XCTAssertEqual(published, [timed])
        XCTAssertFalse(presentation.isPlain)
        let driver = try XCTUnwrap(presentation.driver)
        XCTAssertEqual(driver.sides?.left(at: 0.5), .back)
        XCTAssertEqual(driver.sides?.left(at: 1.1), .front)
    }

    /// A head that does not hold the index (no timescale from it) leaves it to the whole file, which still times the
    /// layout once read; the head's nil is no failure.
    func testAHeadWithoutItsIndexLeavesItToTheFile() throws {
        let events = try self.events()
        let url = try self.writeVideo(timescale: 600)
        let presentation = DualRoundVideoPlaybackPresentation(layout: .events(events), previewImage: .single(nil), filePath: .single(url.path), headTimescale: .single(nil), captureProtected: false)
        var failures = 0
        presentation.onFailed = {
            failures += 1
        }
        let read = self.expectation(description: "the timed layout")
        presentation.onMetadata = { _ in
            read.fulfill()
        }
        self.wait(for: [read], timeout: 10.0)
        XCTAssertEqual(failures, 0)
        XCTAssertFalse(presentation.isPlain)
        XCTAssertNotNil(presentation.driver)
    }

    /// Under the killswitch nothing is timed, the head's timescale either.
    func testAPlainPresentationTimesNothingFromTheHead() throws {
        let presentation = DualRoundVideoPlaybackPresentation(layout: .events(try self.events()), previewImage: .single(nil), filePath: .never(), headTimescale: .single(600), captureProtected: false, playsPlain: true)
        var published = 0
        presentation.onMetadata = { _ in
            published += 1
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(published, 0)
        XCTAssertTrue(presentation.isPlain)
        XCTAssertNil(presentation.driver)
    }

    func testEventsWithoutTimescalePlaysPlain() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dual-events-\(UUID().uuidString).mp4")
        self.temporaryFiles.append(url)
        try Data("not a video".utf8).write(to: url)
        let presentation = self.presentation(try self.events(), path: url.path)
        var failures = 0
        var published = 0
        let failed = self.expectation(description: "plays plain")
        presentation.onFailed = {
            failures += 1
            failed.fulfill()
        }
        presentation.onMetadata = { _ in
            published += 1
        }
        self.wait(for: [failed], timeout: 10.0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(published, 0)
        XCTAssertTrue(presentation.isPlain)
        XCTAssertNil(presentation.driver)
    }

    /// The killswitch shows the camera in the big circle at the start: the first TrackMap's primary rect, its circle's
    /// square.
    func testPlainRectForEvents() throws {
        let presentation = self.presentation(try self.events(), path: nil, playsPlain: true)
        XCTAssertTrue(presentation.isPlain)
        XCTAssertNil(presentation.driver)
        let rect = presentation.plainLayer.contentsRect
        XCTAssertEqual(rect.minX, 48.0 / 848.0, accuracy: 1e-9)
        XCTAssertEqual(rect.minY, 48.0 / 848.0, accuracy: 1e-9)
        XCTAssertEqual(rect.width, 480.0 / 848.0, accuracy: 1e-9)
        XCTAssertEqual(rect.height, 480.0 / 848.0, accuracy: 1e-9)
        // Until the first frame, the preview is cut to the state the message opens in, with nothing replayed.
        XCTAssertEqual(presentation.plainPreviewLayout, DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: .back, isDualEnabled: true)))
    }

    /// A short H.264 `.mp4` whose video track has `timescale`.
    private func writeVideo(timescale: CMTimeScale) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dual-events-\(UUID().uuidString).mp4")
        self.temporaryFiles.append(url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64
        ])
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = timescale
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64,
            kCVPixelBufferHeightKey as String: 64
        ])
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0 ..< 10 {
            let deadline = Date().addingTimeInterval(5.0)
            while !input.isReadyForMoreMediaData && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
            let pool = try XCTUnwrap(adaptor.pixelBufferPool)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixelBuffer = try XCTUnwrap(buffer)
            XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: CMTimeValue(index * 20), timescale: 600)))
        }
        input.markAsFinished()
        let finished = self.expectation(description: "finished")
        writer.finishWriting {
            finished.fulfill()
        }
        self.wait(for: [finished], timeout: 10.0)
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }
}
