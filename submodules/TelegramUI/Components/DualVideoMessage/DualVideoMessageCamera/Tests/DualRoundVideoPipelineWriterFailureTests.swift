import XCTest
import TelegramCore
import DualRoundVideoModel
import DualVideoMessageCamera

/// A part the file can't be written for is told to the screen (which ends the take and says so), not lost in silence.
final class DualRoundVideoPipelineWriterFailureTests: XCTestCase {
    /// The failure is logged; a test process has no shared logger otherwise (`Logger.shared` asserts).
    private static let loggerInstalled: Bool = {
        let path = NSTemporaryDirectory() + "DualRoundVideoPipelineWriterFailureTests-logs"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        return true
    }()

    override func setUp() {
        super.setUp()
        XCTAssertTrue(Self.loggerInstalled)
    }

    func testWriterThatWontStartIsReported() {
        let pipeline = DualRoundVideoPipeline(source: SyntheticDualCameraSource(), state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), audio: false)
        // A folder that isn't there: the writer can't create its file.
        pipeline.fileDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true).appendingPathComponent("deeper", isDirectory: true)
        let reported = self.expectation(description: "onWriterFailed")
        var count = 0
        pipeline.onWriterFailed = {
            XCTAssertTrue(Thread.isMainThread)
            count += 1
            reported.fulfill()
        }
        // Frames come too (a writer that starts and then fails is caught at the next frame).
        pipeline.startCapture()
        pipeline.startRecording()
        self.wait(for: [reported], timeout: 5.0)
        // Once a part, however many frames come after.
        let settle = self.expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            settle.fulfill()
        }
        self.wait(for: [settle], timeout: 2.0)
        pipeline.stopCapture()
        XCTAssertEqual(count, 1)
    }

    func testWriterThatStartsIsNotReported() {
        let pipeline = DualRoundVideoPipeline(source: SyntheticDualCameraSource(), state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), audio: false)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        pipeline.fileDirectory = directory
        var reported = false
        pipeline.onWriterFailed = {
            reported = true
        }
        pipeline.startCapture()
        pipeline.startRecording()
        let settle = self.expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            settle.fulfill()
        }
        self.wait(for: [settle], timeout: 2.0)
        XCTAssertFalse(reported)
        pipeline.cancelRecording()
        pipeline.stopCapture()
    }

    /// A take stopped before any picture came (the capture not started, as a press let go at once): no file, no
    /// duration, nothing to keep, and not a lost take either.
    func testStartThenStopWithoutFramesIsDiscardedAndNotReported() {
        let pipeline = DualRoundVideoPipeline(source: SyntheticDualCameraSource(), state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), audio: false)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        pipeline.fileDirectory = directory
        var reported = false
        pipeline.onWriterFailed = {
            reported = true
        }
        pipeline.startRecording()
        let stopped = self.expectation(description: "stopped")
        var recording: DualRoundVideoPipeline.Recording?
        pipeline.stopRecording(completion: { result in
            recording = result
            stopped.fulfill()
        })
        self.wait(for: [stopped], timeout: 5.0)
        // (The writer's failure is told on the main queue: let it run if it was going to.)
        let settle = self.expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            settle.fulfill()
        }
        self.wait(for: [settle], timeout: 2.0)
        XCTAssertNil(recording?.url)
        XCTAssertEqual(recording?.duration, 0.0)
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: recording?.url != nil, duration: recording?.duration ?? 0.0, earlierPartKept: false), .discarded)
        XCTAssertFalse(reported)
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.count, 0, "a file was left for a take with no frames")
    }

    /// A DEBUG switch of the writer's (`RoundVideoWriter.debugHasFailed`), cleared after the test.
    private func setDebugDefault(_ key: String, _ value: Any) {
        UserDefaults.standard.set(value, forKey: key)
        self.addTeardownBlock {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func makeWritingPipeline() -> DualRoundVideoPipeline {
        let pipeline = DualRoundVideoPipeline(source: SyntheticDualCameraSource(), state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), audio: false)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        pipeline.fileDirectory = directory
        return pipeline
    }

    private func pause(_ seconds: Double) {
        let settle = self.expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            settle.fulfill()
        }
        self.wait(for: [settle], timeout: seconds + 2.0)
    }

    private func stop(_ pipeline: DualRoundVideoPipeline) -> DualRoundVideoPipeline.Recording? {
        let stopped = self.expectation(description: "stopped")
        var result: DualRoundVideoPipeline.Recording?
        pipeline.stopRecording { recording in
            result = recording
            stopped.fulfill()
        }
        self.wait(for: [stopped], timeout: 10.0)
        return result
    }

    private static func outcome(of recording: DualRoundVideoPipeline.Recording?) -> DualVideoMessageStopOutcome {
        return DualVideoMessageStopOutcome.of(fileWritten: recording?.url != nil, duration: recording?.duration ?? 0.0, earlierPartKept: false)
    }

    func testWriterThatFailsMidTakeIsReportedAndTheTakeIsLost() {
        // The writer starts, writes, and then fails (an encoder error, a full disk): caught at the next frame, told once,
        // and the take's file is lost at the stop.
        self.setDebugDefault("DVMDebugWriterFailsAfter", 1.2)
        let pipeline = self.makeWritingPipeline()
        let reported = self.expectation(description: "onWriterFailed")
        var count = 0
        pipeline.onWriterFailed = {
            count += 1
            reported.fulfill()
        }
        pipeline.startCapture()
        pipeline.startRecording()
        self.wait(for: [reported], timeout: 10.0)
        self.pause(0.4)
        let recording = self.stop(pipeline)
        pipeline.stopCapture()
        XCTAssertEqual(count, 1)
        XCTAssertNil(recording?.url)
        XCTAssertEqual(Self.outcome(of: recording), .lost)
    }

    func testFileThatFailsAtFinishIsLost() {
        // The take runs to its stop and only finishing its file fails: nothing was told while it ran, so the stop's
        // outcome is what says the take was lost.
        self.setDebugDefault("DVMDebugWriterFailsAtFinish", true)
        let pipeline = self.makeWritingPipeline()
        var reported = false
        pipeline.onWriterFailed = {
            reported = true
        }
        pipeline.startCapture()
        pipeline.startRecording()
        self.pause(1.6)
        let recording = self.stop(pipeline)
        pipeline.stopCapture()
        XCTAssertFalse(reported)
        XCTAssertNil(recording?.url)
        XCTAssertGreaterThan(recording?.duration ?? 0.0, DualVideoMessageStopOutcome.minimumDuration)
        XCTAssertEqual(Self.outcome(of: recording), .lost, "a take lost at finish passes as a press let go at once")
    }

    func testStopOutcome() {
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: true, duration: 2.0, earlierPartKept: false), .kept)
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: true, duration: 0.2, earlierPartKept: false), .discarded, "let go at once")
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: false, duration: 0.0, earlierPartKept: false), .discarded, "nothing was written")
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: false, duration: 0.2, earlierPartKept: false), .discarded, "let go at once")
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: false, duration: 2.0, earlierPartKept: false), .lost)
    }
}
