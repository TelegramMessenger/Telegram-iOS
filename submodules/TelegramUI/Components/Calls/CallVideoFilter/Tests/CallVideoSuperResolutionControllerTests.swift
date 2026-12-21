import XCTest
import Metal
import CoreVideo
@testable import CallVideoFilter

/// The controller around the upscaler's sessions, on the real VTFrameProcessor, with an injected clock.
final class CallVideoSuperResolutionControllerTests: XCTestCase {
    private struct ProcessingError: Error {
    }

    private final class Log {
        var lines: [String] = []
        var waiters: [(prefix: String, expectation: XCTestExpectation)] = []

        func append(_ line: String) {
            self.lines.append(line)
            for waiter in self.waiters where line.hasPrefix(waiter.prefix) {
                waiter.expectation.fulfill()
            }
            self.waiters.removeAll(where: { line.hasPrefix($0.prefix) })
        }

        func contains(_ prefix: String) -> Bool {
            return self.lines.contains(where: { $0.hasPrefix(prefix) })
        }

        func count(_ prefix: String) -> Int {
            return self.lines.filter({ $0.hasPrefix(prefix) }).count
        }
    }

    private final class Clock {
        var time: Double = 0.0
    }

    private var harness: MetalTestHarness!
    private let log = Log()
    private let clock = Clock()
    private let startQueue = DispatchQueue(label: "CallVideoSuperResolutionControllerTests.start")

    override func setUpWithError() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("VTLowLatencySuperResolutionScaler needs macOS 26")
        }
        guard CallVideoSuperResolutionSession.isSupported else {
            throw XCTSkip("VTLowLatencySuperResolutionScaler is not supported on this Mac")
        }
        self.harness = try makeSuperResolutionHarness()
    }

    @available(macOS 26.0, *)
    private func makeController() throws -> CallVideoSuperResolutionController {
        let log = self.log
        let clock = self.clock
        return CallVideoSuperResolutionController(
            device: self.harness.device,
            conversion: try self.harness.pipeline("callVideoNV12ToVideoRange"),
            log: { line in
                log.append(line)
            },
            now: {
                return clock.time
            },
            startQueue: self.startQueue
        )
    }

    private func frame(_ width: Int, _ height: Int) throws -> CVPixelBuffer {
        return try self.harness.makeFrame(width: width, height: height, format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) { x, y in
            return UInt8(40 + (x + y) % 160)
        }
    }

    private func waitForLine(_ prefix: String) {
        let expectation = self.expectation(description: prefix)
        self.log.waiters.append((prefix, expectation))
        self.wait(for: [expectation], timeout: 10.0)
    }

    /// Feeds 320×180 frames at 0, 0.4 and 0.5 s and waits for the session; the clock stays at 0.5.
    @available(macOS 26.0, *)
    private func readySession(_ controller: CallVideoSuperResolutionController, width: Int = 320, height: Int = 180, from start: Double = 0.0) throws {
        let frame = try self.frame(width, height)
        for time in [start, start + 0.4, start + CallVideoStableSize.interval] {
            self.clock.time = time
            XCTAssertNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)), "at \(time)")
        }
        XCTAssertTrue(self.log.contains("session start \(width)x\(height) ×2"))
        self.waitForLine("session ready")
    }

    func testControllerWaitsForAStableSize() throws {
        guard #available(macOS 26.0, *) else {
            return
        }
        let controller = try self.makeController()
        let frame = try self.frame(320, 180)
        self.clock.time = 0.0
        XCTAssertNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)))
        self.clock.time = 0.4
        XCTAssertNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)))
        XCTAssertFalse(self.log.contains("session start"))
        XCTAssertEqual(controller.debugText, "SR waiting")

        self.clock.time = 0.5
        XCTAssertNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)))
        XCTAssertTrue(self.log.contains("session start 320x180 ×2"))
        XCTAssertEqual(controller.debugText, "SR starting")
        self.waitForLine("session ready")
        XCTAssertEqual(controller.debugText, "SR 2× 320×180")

        self.clock.time = 0.6
        let prepared = try XCTUnwrap(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)))
        XCTAssertEqual(CVPixelBufferGetWidth(prepared.output), 640)
        XCTAssertEqual(CVPixelBufferGetHeight(prepared.output), 360)
        controller.stop(reason: "test")
    }

    func testSizeChangeDrawsWithoutUpscalerUntilTheNewSessionIsReady() throws {
        guard #available(macOS 26.0, *) else {
            return
        }
        let controller = try self.makeController()
        try self.readySession(controller)

        let larger = try self.frame(640, 360)
        self.clock.time = 1.0
        XCTAssertNil(controller.prepare(frame: larger, decision: .upscale(factor: 2.0)))
        XCTAssertTrue(self.log.contains("ended: size"))
        self.clock.time = 1.4
        XCTAssertNil(controller.prepare(frame: larger, decision: .upscale(factor: 2.0)))
        XCTAssertFalse(self.log.contains("session start 640x360"))

        self.clock.time = 1.5
        XCTAssertNil(controller.prepare(frame: larger, decision: .upscale(factor: 2.0)))
        XCTAssertTrue(self.log.contains("session start 640x360 ×2"))
        self.waitForLine("session ready")
        XCTAssertEqual(self.log.count("session ready"), 2)

        self.clock.time = 1.6
        let prepared = try XCTUnwrap(controller.prepare(frame: larger, decision: .upscale(factor: 2.0)))
        XCTAssertEqual(CVPixelBufferGetWidth(prepared.output), 1280)
        XCTAssertEqual(CVPixelBufferGetHeight(prepared.output), 720)
        controller.stop(reason: "test")
    }

    func testOffDecisionEndsTheSession() throws {
        guard #available(macOS 26.0, *) else {
            return
        }
        let controller = try self.makeController()
        try self.readySession(controller)

        self.clock.time = 1.0
        XCTAssertNil(controller.prepare(frame: try self.frame(320, 180), decision: .off(.inactive)))
        XCTAssertTrue(self.log.contains("ended: inactive"))
        XCTAssertEqual(controller.debugText, "SR off (inactive)")
    }

    func testProcessingErrorBacksOff10Seconds() throws {
        guard #available(macOS 26.0, *) else {
            return
        }
        let controller = try self.makeController()
        try self.readySession(controller)
        let frame = try self.frame(320, 180)

        self.clock.time = 1.0
        controller.reportProcessingError(ProcessingError())
        XCTAssertTrue(self.log.contains("ended: error"))
        for time in [1.0, 5.0, 10.9] {
            self.clock.time = time
            XCTAssertNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)), "at \(time)")
            XCTAssertEqual(controller.debugText, "SR off (error)", "at \(time)")
        }
        XCTAssertEqual(self.log.count("session start"), 1)

        self.clock.time = 1.0 + CallVideoSuperResolutionController.errorBackoff
        XCTAssertNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)))
        XCTAssertEqual(self.log.count("session start"), 2)
        self.waitForLine("session ready")
        self.clock.time = 11.1
        XCTAssertNotNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)))
        controller.stop(reason: "test")
    }

    /// The call screens' debug switch: frames skip the upscaler while its session stays alive, so switching back takes
    /// one frame.
    func testBypassKeepsTheSessionAndResumesOnTheNextFrame() throws {
        guard #available(macOS 26.0, *) else {
            return
        }
        let controller = try self.makeController()
        try self.readySession(controller)
        let frame = try self.frame(320, 180)

        self.clock.time = 1.0
        XCTAssertNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0), isBypassed: true))
        XCTAssertNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0), isBypassed: true))
        XCTAssertEqual(self.log.count("bypassed"), 1)
        XCTAssertFalse(self.log.contains("ended:"))
        XCTAssertEqual(controller.debugText, "SR bypassed (2× 320×180 kept)")

        self.clock.time = 1.1
        let prepared = try XCTUnwrap(controller.prepare(frame: frame, decision: .upscale(factor: 2.0), isBypassed: false))
        XCTAssertEqual(CVPixelBufferGetWidth(prepared.output), 640)
        XCTAssertEqual(self.log.count("resumed"), 1)
        XCTAssertEqual(self.log.count("session start"), 1)
        XCTAssertEqual(controller.debugText, "SR 2× 320×180")
        controller.stop(reason: "test")
    }

    func testOffDecisionEndsTheSessionWhileBypassed() throws {
        guard #available(macOS 26.0, *) else {
            return
        }
        let controller = try self.makeController()
        try self.readySession(controller)

        self.clock.time = 1.0
        XCTAssertNil(controller.prepare(frame: try self.frame(320, 180), decision: .off(.thermal), isBypassed: true))
        XCTAssertTrue(self.log.contains("ended: thermal"))
        XCTAssertEqual(controller.debugText, "SR off (thermal)")
    }

    func testBypassedFramesAreNotCounted() throws {
        guard #available(macOS 26.0, *) else {
            return
        }
        let controller = try self.makeController()
        try self.readySession(controller)
        let frame = try self.frame(320, 180)
        self.clock.time = 1.0
        XCTAssertNotNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)))
        self.clock.time = 2.0
        for _ in 0 ..< 3 {
            XCTAssertNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0), isBypassed: true))
        }
        self.clock.time = 5.1
        XCTAssertNotNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)))
        // 0, 0.4 and 0.5 were drawn without (no session yet); 1.0 and 5.1 upscaled; the bypassed frames are neither.
        XCTAssertTrue(self.log.contains("upscaled 2, drawn without 3"), "\(self.log.lines)")
        controller.stop(reason: "test")
    }

    func testStatsAreLoggedEvery5Seconds() throws {
        guard #available(macOS 26.0, *) else {
            return
        }
        let controller = try self.makeController()
        try self.readySession(controller)
        let frame = try self.frame(320, 180)
        self.clock.time = 1.0
        XCTAssertNotNil(controller.prepare(frame: frame, decision: .upscale(factor: 2.0)))
        self.clock.time = 5.1
        _ = controller.prepare(frame: frame, decision: .upscale(factor: 2.0))
        // 0, 0.4 and 0.5 were drawn without (no session yet); 1.0 and 5.1 upscaled.
        XCTAssertTrue(self.log.contains("upscaled 2, drawn without 3"), "\(self.log.lines)")
        controller.stop(reason: "test")
    }
}
