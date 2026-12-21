import XCTest
import QuartzCore
import TelegramCore
import DualRoundVideoModel
@testable import DualVideoMessageCamera

/// A pause: the part so far is finished into its file, as a stop does, while the cameras go on showing.
final class DualRoundVideoPipelinePauseTests: XCTestCase {
    /// A lost file is logged; a test process has no shared logger otherwise (`Logger.shared` asserts).
    private static let loggerInstalled: Bool = {
        let path = NSTemporaryDirectory() + "DualRoundVideoPipelinePauseTests-logs"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        return true
    }()

    private final class CountingSink: DualRoundVideoPreviewSink {
        private let lock = NSLock()
        private var value = 0

        var count: Int {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.value
        }

        func cameraFrameDidArrive() {
            self.lock.lock()
            self.value += 1
            self.lock.unlock()
        }
    }

    private struct Part {
        var recording: DualRoundVideoPipeline.Recording?
        /// How often the strip's pictures were handed over, before the recording itself. (There are none in them: a test
        /// process has no Metal, and Core Image renders nothing without it.)
        var thumbnailHandovers: Int

        var outcome: DualVideoMessageStopOutcome {
            return DualVideoMessageStopOutcome.of(fileWritten: self.recording?.url != nil, duration: self.recording?.duration ?? 0.0, earlierPartKept: false)
        }
    }

    override func setUp() {
        super.setUp()
        XCTAssertTrue(Self.loggerInstalled)
    }

    private func setDebugDefault(_ key: String, _ value: Any) {
        UserDefaults.standard.set(value, forKey: key)
        self.addTeardownBlock {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func makePipeline() -> DualRoundVideoPipeline {
        let pipeline = DualRoundVideoPipeline(source: SyntheticDualCameraSource(), state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), audio: false)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pause-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.addTeardownBlock {
            pipeline.cancelRecording()
            pipeline.stopCapture()
            try? FileManager.default.removeItem(at: directory)
        }
        pipeline.fileDirectory = directory
        return pipeline
    }

    private func files(of pipeline: DualRoundVideoPipeline) -> [String] {
        return (try? FileManager.default.contentsOfDirectory(atPath: pipeline.fileDirectory.path)) ?? []
    }

    private func wait(_ seconds: Double) {
        let settle = self.expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            settle.fulfill()
        }
        self.wait(for: [settle], timeout: seconds + 5.0)
    }

    private func record(_ pipeline: DualRoundVideoPipeline, _ seconds: Double) {
        pipeline.startCapture()
        pipeline.startRecording()
        self.wait(seconds)
    }

    private func end(_ part: (@escaping ([(time: Double, image: CGImage)]) -> Void, @escaping (DualRoundVideoPipeline.Recording?) -> Void) -> Void) -> Part {
        let ended = self.expectation(description: "ended")
        var result = Part(recording: nil, thumbnailHandovers: 0)
        part({ _ in
            XCTAssertTrue(Thread.isMainThread)
            result.thumbnailHandovers += 1
        }, { recording in
            XCTAssertTrue(Thread.isMainThread)
            result.recording = recording
            ended.fulfill()
        })
        self.wait(for: [ended], timeout: 10.0)
        return result
    }

    private func pause(_ pipeline: DualRoundVideoPipeline) -> Part {
        return self.end { pipeline.pauseRecording(thumbnails: $0, completion: $1) }
    }

    private func stop(_ pipeline: DualRoundVideoPipeline) -> Part {
        return self.end { pipeline.stopRecording(thumbnails: $0, completion: $1) }
    }

    private static func isDual(_ input: DualRoundVideoLayoutInput, _ on: Bool) -> Bool {
        if case let .setState(state, _, _) = input {
            return state.isDualEnabled == on
        }
        return false
    }

    private static func isShape(_ input: DualRoundVideoLayoutInput, _ shape: DualRoundVideoShape) -> Bool {
        if case let .setShape(value, _) = input {
            return value == shape
        }
        return false
    }

    func testPauseGivesWhatAStopGives() throws {
        let pipeline = self.makePipeline()
        self.record(pipeline, 0.5)
        pipeline.setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: true)
        self.wait(1.2)
        let part = self.pause(pipeline)
        XCTAssertEqual(part.outcome, .kept)
        let recording = try XCTUnwrap(part.recording)
        let url = try XCTUnwrap(recording.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertGreaterThan(recording.duration, 0.3)
        XCTAssertTrue(recording.metadata.hadDual)
        XCTAssertTrue(recording.metadata.inputs.contains(where: { Self.isDual($0.input, true) }))
        XCTAssertEqual(part.thumbnailHandovers, 1)
    }

    func testFramesKeepComingWhilePaused() {
        let pipeline = self.makePipeline()
        let sink = CountingSink()
        pipeline.previewSink = sink
        self.record(pipeline, 1.0)
        _ = self.pause(pipeline)
        let paused = sink.count
        self.wait(0.5)
        XCTAssertGreaterThan(sink.count, paused, "the screen gets no new pictures while the recording is paused")
        _ = self.stop(pipeline)
        let stopped = sink.count
        self.wait(0.5)
        XCTAssertEqual(sink.count, stopped, "a stop freezes the picture")
    }

    func testInputsWhilePausedAreNotRecorded() throws {
        let pipeline = self.makePipeline()
        self.record(pipeline, 0.5)
        pipeline.setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: true)
        self.wait(0.7)
        let part = self.pause(pipeline)
        pipeline.setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: false), animated: true)
        pipeline.setShape(.heart)
        self.wait(0.3)
        XCTAssertNil(self.stop(pipeline).recording)
        let inputs = try XCTUnwrap(part.recording).metadata.inputs
        XCTAssertTrue(inputs.contains(where: { Self.isDual($0.input, true) }))
        XCTAssertFalse(inputs.contains(where: { Self.isDual($0.input, false) || Self.isShape($0.input, .heart) }))
    }

    func testStopAfterAPauseAddsNothing() {
        let pipeline = self.makePipeline()
        self.record(pipeline, 1.6)
        XCTAssertEqual(self.pause(pipeline).outcome, .kept)
        let stop = self.stop(pipeline)
        XCTAssertNil(stop.recording)
        XCTAssertEqual(self.files(of: pipeline).count, 1)
    }

    /// "Continue recording" after a paywall: pause, stop, then a part of its own.
    func testGoingOnAfterAPause() throws {
        let pipeline = self.makePipeline()
        self.record(pipeline, 1.0)
        pipeline.setShape(.heart)
        self.wait(0.4)
        let first = try XCTUnwrap(self.pause(pipeline).recording)
        _ = self.stop(pipeline)
        pipeline.resumeRecording()
        self.wait(1.6)
        let second = self.stop(pipeline)
        XCTAssertEqual(second.outcome, .kept)
        let recording = try XCTUnwrap(second.recording)
        XCTAssertNotEqual(recording.url, first.url)
        XCTAssertGreaterThan(recording.duration, 0.3)
        // (It starts from the state it goes on in, not with what the first part had.)
        let start = try XCTUnwrap(recording.metadata.inputs.first)
        XCTAssertEqual(start.time, 0.0, accuracy: 0.05)
        guard case let .reset(_, shape, _) = start.input else {
            return XCTFail("the second part starts with \(start.input)")
        }
        XCTAssertEqual(shape, .heart)
        XCTAssertEqual(self.files(of: pipeline).count, 2)
    }

    /// The screen appearing again while the recording is paused starts no second one.
    func testStartWhilePausedDoesNothing() {
        let pipeline = self.makePipeline()
        self.record(pipeline, 1.0)
        _ = self.pause(pipeline)
        pipeline.startRecording()
        self.wait(0.5)
        XCTAssertEqual(self.files(of: pipeline).count, 1)
        XCTAssertNil(self.stop(pipeline).recording)
    }

    func testPausedPartLostAtFinish() {
        self.setDebugDefault("DVMDebugWriterFailsAtFinish", true)
        let pipeline = self.makePipeline()
        self.record(pipeline, 1.6)
        let part = self.pause(pipeline)
        XCTAssertNil(part.recording?.url)
        XCTAssertEqual(part.outcome, .lost)
    }

    func testCancelAfterAPauseLeavesTheFileToItsOwner() throws {
        let pipeline = self.makePipeline()
        self.record(pipeline, 1.2)
        let url = try XCTUnwrap(self.pause(pipeline).recording?.url)
        pipeline.cancelRecording()
        self.wait(0.3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    /// Signs shown while a demo of them looks on go to it, not into the recording (`DVMDebugSign`: a 👍 every so often).
    func testDemoSignGoesToTheDemoOnly() throws {
        self.setDebugDefault("DVMDebugSign", 0.1)
        let pipeline = self.makePipeline()
        var demoed: [ReactionGestureDetector.Detection] = []
        var recorded = 0
        pipeline.onReaction = { _ in
            recorded += 1
        }
        pipeline.demoSigns { detection in
            XCTAssertTrue(Thread.isMainThread)
            demoed.append(detection)
        }
        self.record(pipeline, 1.0)
        XCTAssertGreaterThan(demoed.count, 2)
        XCTAssertEqual(demoed.first?.kind, .like)
        pipeline.demoSigns(nil)
        let count = demoed.count
        self.wait(0.4)
        XCTAssertEqual(demoed.count, count, "the demo is over")
        XCTAssertEqual(recorded, 0)
        XCTAssertEqual(try XCTUnwrap(self.stop(pipeline).recording).reactions.count, 0)
    }

    func testFanOutTellsEverySinkAndDropsGoneOnes() {
        let fanOut = DualRoundVideoPreviewFanOut()
        let first = CountingSink()
        fanOut.add(first)
        weak var gone: CountingSink?
        autoreleasepool {
            let second = CountingSink()
            fanOut.add(second)
            // (Added twice: told once.)
            fanOut.add(second)
            gone = second
            fanOut.cameraFrameDidArrive()
            XCTAssertEqual(first.count, 1)
            XCTAssertEqual(second.count, 1)
        }
        XCTAssertNil(gone, "the fan-out keeps its sinks")
        fanOut.cameraFrameDidArrive()
        XCTAssertEqual(first.count, 2)
    }
}
