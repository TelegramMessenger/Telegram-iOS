import XCTest
import AVFoundation
import CoreMedia
import IOSurface
import DualRoundVideoModel
import DualRoundVideoFile
@testable import DualRoundVideoPlayback
@testable import DualVideoMessageCamera

/// The recording screen's player draws the recorded side-by-side file through the layer renderer: each camera's picture
/// is its side of the frame (as the side track says for that frame), cut to the layout's shapes, never the raw frame.
@available(iOS 17.0, *)
final class RoundVideoPlayerViewTests: XCTestCase {
    /// The fixture's main side, its secondary side and the rest of the frame, as BGRA.
    private static let mainColor: (b: UInt8, g: UInt8, r: UInt8) = (0, 0, 255)
    private static let secondaryColor: (b: UInt8, g: UInt8, r: UInt8) = (255, 0, 0)
    private static let frameCount = 60
    /// Frames before this one have the front camera on the main side; from it on, the back one.
    private static let tradeFrame = 30

    private let geometry = DualRoundVideoFrameGeometry.standard
    private var temporaryFiles: [URL] = []

    override func tearDown() {
        for url in self.temporaryFiles {
            try? FileManager.default.removeItem(at: url)
        }
        self.temporaryFiles = []
        super.tearDown()
    }

    /// A single front camera in the circle, at rest for the whole message.
    private var metadata: DualRoundVideoMetadata {
        return DualRoundVideoMetadata(hadDual: false, frame: self.geometry, duration: Double(Self.frameCount) / 30.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), inputs: [], reactions: [], flips: [])
    }

    /// A file as the recorder writes it (`RoundVideoWriter`, 30 fps): the main side red, the secondary side blue, the
    /// rest white; the front camera on the main side until `tradeFrame`, the back one after.
    private func writeFixture() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("round-video-player-test-\(UUID().uuidString).mp4")
        self.temporaryFiles.append(url)
        let writer = try RoundVideoWriter(url: url, geometry: self.geometry, audio: false)
        var template: [UInt8] = []
        let base = 7_000.5
        for i in 0 ..< Self.frameCount {
            let deadline = Date().addingTimeInterval(5.0)
            while !writer.isReadyForVideo, Date() < deadline {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            XCTAssertTrue(writer.isReadyForVideo, "the writer took no more frames after \(i)")
            let pool = try XCTUnwrap(writer.pixelBufferPool)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixelBuffer = try XCTUnwrap(buffer)
            XCTAssertEqual(CVPixelBufferGetPixelFormatType(pixelBuffer), kCVPixelFormatType_32BGRA)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            if template.isEmpty {
                template = self.paintedFrame(width: CVPixelBufferGetWidth(pixelBuffer), height: height, bytesPerRow: bytesPerRow)
            }
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                template.withUnsafeBytes { bytes in
                    base.copyMemory(from: bytes.baseAddress!, byteCount: min(bytes.count, bytesPerRow * height))
                }
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            let time = CMTime(seconds: base + Double(i) / 30.0, preferredTimescale: 1_000_000_000)
            writer.appendVideo(pixelBuffer, time: time, left: i < Self.tradeFrame ? .front : .back)
        }
        let written: URL? = await withCheckedContinuation { continuation in
            writer.finish { url in
                continuation.resume(returning: url)
            }
        }
        XCTAssertEqual(written, url, "the writer failed")
        return url
    }

    private func paintedFrame(width: Int, height: Int, bytesPerRow: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0xff, count: bytesPerRow * height)
        let main = self.geometry.main
        let secondary = self.geometry.secondary
        for y in 0 ..< height {
            for x in 0 ..< width {
                let point = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                let color: (b: UInt8, g: UInt8, r: UInt8)
                if main.contains(point) {
                    color = Self.mainColor
                } else if secondary.contains(point) {
                    color = Self.secondaryColor
                } else {
                    continue
                }
                let offset = y * bytesPerRow + x * 4
                bytes[offset] = color.b
                bytes[offset + 1] = color.g
                bytes[offset + 2] = color.r
                bytes[offset + 3] = 0xff
            }
        }
        return bytes
    }

    private func makePlayer(url: URL, holdLastFrame: Bool) -> RoundVideoPlayerView {
        let view = RoundVideoPlayerView(url: url, metadata: self.metadata, holdLastFrame: holdLastFrame)
        view.frame = CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0)
        view.layoutIfNeeded()
        return view
    }

    /// Ticks the player (as its display link does) until `condition` holds or `timeout` passes. Between ticks the main
    /// actor is free (a sleep, not a nested run loop: inside a main-queue job that would run none of the player's own
    /// main-queue work, its seeks' completions and `onReady`).
    @MainActor
    private func tick(_ view: RoundVideoPlayerView, timeout: Double, until condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            view.tick(displayTime: CACurrentMediaTime())
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    private static func isSurface(_ contents: Any?) -> Bool {
        guard let contents else {
            return false
        }
        return CFGetTypeID(contents as CFTypeRef) == IOSurfaceGetTypeID()
    }

    /// Paused at `seconds`, ticked until the frame drawn is that one's.
    @MainActor
    private func show(_ view: RoundVideoPlayerView, at seconds: Double) async -> Bool {
        var landed = false
        view.seek(to: seconds) {
            landed = true
        }
        return await self.tick(view, timeout: 5.0, until: {
            guard landed, let shown = view.shownFrameTime, abs(shown - seconds) < 1.0 / 30.0 else {
                return false
            }
            return Self.isSurface(view.playbackView.pictureLayer(of: .front).contents)
        })
    }

    @MainActor
    func testDrawsSidesOfFinishedFile() async throws {
        let url = try await self.writeFixture()
        let view = self.makePlayer(url: url, holdLastFrame: false)
        view.play()
        // At 0.5 s the track says front: the front camera's picture is the frame's main side.
        let shownAtHalf = await self.show(view, at: 0.5)
        XCTAssertTrue(shownAtHalf, "no frame drawn at 0.5 s (shown \(String(describing: view.shownFrameTime)))")
        let front = view.playbackView.pictureLayer(of: .front)
        XCTAssertTrue(Self.isSurface(front.contents), "front: not a frame's surface")
        XCTAssertEqual(front.contentsRect, self.geometry.contentsRect(of: .main))
        XCTAssertFalse(view.playbackView.itemLayer(of: .front).isHidden)
        // At 1.5 s the back camera is on the main side, the front one on the secondary side.
        let shownLater = await self.show(view, at: 1.5)
        XCTAssertTrue(shownLater, "no frame drawn at 1.5 s (shown \(String(describing: view.shownFrameTime)))")
        XCTAssertEqual(view.playbackView.pictureLayer(of: .front).contentsRect, self.geometry.contentsRect(of: .secondary))
    }

    /// The layout drawn goes with the frame: the clock's while the frame is its (within a frame or two), the frame's own
    /// once the clock has moved on without it (a seek's target, a stall).
    func testLayoutTimeFollowsAFrameLeftBehind() {
        XCTAssertEqual(RoundVideoPlayerView.layoutTime(clock: 0.51, frameTime: 0.5), 0.51)
        XCTAssertEqual(RoundVideoPlayerView.layoutTime(clock: 0.5 + 2.0 / 30.0, frameTime: 0.5), 0.5 + 2.0 / 30.0)
        XCTAssertEqual(RoundVideoPlayerView.layoutTime(clock: 1.5, frameTime: 0.5), 0.5)
        XCTAssertEqual(RoundVideoPlayerView.layoutTime(clock: 0.2, frameTime: 1.9), 1.9)
        XCTAssertEqual(RoundVideoPlayerView.layoutTime(clock: 1.5, frameTime: nil), 1.5)
    }

    /// The display link ticks for the time its frame will be shown, a few ms ahead of now; a size change and a snapshot
    /// tick at once, with now. Drawn for an earlier time, the driver's clock would step back (a seek, to it), and a flip's
    /// outgoing face would lose its held frame.
    @MainActor
    func testTicksOutsideTheDisplayLinkNeverStepBack() async throws {
        let url = try await self.writeFixture()
        let view = self.makePlayer(url: url, holdLastFrame: false)
        // (Far ahead: a failure's record can take a second or more, and the snapshot's "now" must not pass it.)
        let ahead = CACurrentMediaTime() + 1000.0
        view.tick(displayTime: ahead)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(view.lastDisplayTime, ahead, "a size change ticked behind the display link")
        let snapshotted = self.expectation(description: "snapshot")
        view.snapshot(completion: { _ in
            snapshotted.fulfill()
        })
        XCTAssertGreaterThanOrEqual(view.lastDisplayTime, ahead, "a snapshot ticked behind the display link")
        await self.fulfillment(of: [snapshotted], timeout: 5.0)
    }

    /// The other way round: a tick outside the link at now, while the main thread is held past a refresh, can be later
    /// than the target time of the link's own tick that comes after it; that one must not step back either.
    @MainActor
    func testTheDisplayLinksTickNeverStepsBackEither() async throws {
        let url = try await self.writeFixture()
        let view = self.makePlayer(url: url, holdLastFrame: false)
        let ahead = CACurrentMediaTime() + 1000.0
        view.tick(displayTime: ahead)
        view.tick(displayTime: ahead - 0.5)
        XCTAssertGreaterThanOrEqual(view.lastDisplayTime, ahead, "the link's tick drew for a time before the one drawn")
    }

    /// What the clamp is for, seen where it matters: the clock the driver is given never steps back (it would take that
    /// for a seek), whether or not the tick drew anything.
    @MainActor
    func testTheClockTheDriverGetsNeverStepsBack() async throws {
        let url = try await self.writeFixture()
        let view = self.makePlayer(url: url, holdLastFrame: false)
        view.play()
        // (Playing for real: until then the clock stands still, and nothing could step back.)
        let playing = await self.tick(view, timeout: 5.0, until: { view.shownFrameTime != nil && view.time(atDisplay: CACurrentMediaTime() + 0.2) > view.time(atDisplay: CACurrentMediaTime() + 0.1) })
        XCTAssertTrue(playing, "the player never played")
        let now = CACurrentMediaTime()
        view.tick(displayTime: now + 0.2)
        let first = try XCTUnwrap(view.lastDriverClock)
        view.tick(displayTime: now + 0.1)
        let second = try XCTUnwrap(view.lastDriverClock)
        XCTAssertGreaterThanOrEqual(second, first, "the driver's clock stepped back")
    }

    /// A seek from playback, end to end: the PiP drawn is the frame's on screen at every tick. (The race the rule
    /// above is for — the output's clock at a seek's target before its frame — happens in the test process only now
    /// and then, so this checks the whole path; the rule itself is pinned above.)
    @MainActor
    func testSeekKeepsTheLayoutOfTheFrameShown() async throws {
        let url = try await self.writeFixture()
        // Dual comes on at 1.0 s: the back camera's PiP is there from then on.
        let metadata = DualRoundVideoMetadata(hadDual: true, frame: self.geometry, duration: Double(Self.frameCount) / 30.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), inputs: [DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: false, flipDirection: nil))], reactions: [], flips: [])
        let view = RoundVideoPlayerView(url: url, metadata: metadata, holdLastFrame: false)
        view.frame = CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0)
        view.layoutIfNeeded()
        view.play()
        let shownBefore = await self.show(view, at: 0.5)
        XCTAssertTrue(shownBefore, "no frame drawn at 0.5 s")
        XCTAssertTrue(view.playbackView.itemLayer(of: .back).isHidden, "a PiP before dual came on")
        // Playing on, as when a finger takes a handle of the looping preview.
        view.resume()
        _ = await self.tick(view, timeout: 0.15, until: { false })
        var landed = false
        view.seek(to: 1.5) {
            landed = true
        }
        var checked = 0
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            view.tick(displayTime: CACurrentMediaTime())
            guard let shown = view.shownFrameTime else {
                break
            }
            // The PiP drawn is the frame's: none with the old frame, there with the new one.
            let pipShown = !view.playbackView.itemLayer(of: .back).isHidden
            XCTAssertEqual(pipShown, shown >= 1.0, "frame \(shown) drawn with\(pipShown ? "" : "out") the PiP")
            checked += 1
            if landed, abs(shown - 1.5) < 1.0 / 30.0 {
                break
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(landed, "the seek never landed")
        XCTAssertEqual(view.shownFrameTime ?? -1.0, 1.5, accuracy: 1.0 / 30.0)
        XCTAssertGreaterThan(checked, 1)
    }

    /// A handle dragged past the end of the part looped so far shows the frames there — and their layout: the time is
    /// wrapped into the looped part only while it plays (looking ahead past its end), never at a scrub's frame.
    @MainActor
    func testScrubPastTheLoopedPartIsNotWrapped() async throws {
        let url = try await self.writeFixture()
        let metadata = DualRoundVideoMetadata(hadDual: true, frame: self.geometry, duration: Double(Self.frameCount) / 30.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), inputs: [DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: false, flipDirection: nil)), DualRoundVideoTimedInput(time: 1.0, input: .setShape(.heart, animated: false))], reactions: [], flips: [])
        let view = RoundVideoPlayerView(url: url, metadata: metadata, holdLastFrame: false)
        view.frame = CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0)
        view.layoutIfNeeded()
        view.play()
        let shownFirst = await self.show(view, at: 0.3)
        XCTAssertTrue(shownFirst, "no frame drawn at 0.3 s")
        // The part kept so far ends at 0.8 s; a finger drags its end out again, to 1.5 s.
        view.setLoopRange(0.0 ... 0.8, fromEnd: true)
        _ = await self.tick(view, timeout: 0.3, until: { false })
        let shownPast = await self.show(view, at: 1.5)
        XCTAssertTrue(shownPast, "no frame drawn at 1.5 s (shown \(String(describing: view.shownFrameTime)))")
        let now = CACurrentMediaTime()
        XCTAssertEqual(view.loopedTime(atDisplay: now), 1.5, accuracy: 1.0 / 30.0)
        // Dual and the heart are on at 1.5 s: the PiP is drawn, and the outline followed is the heart (the screen's
        // ring and shadow follow it), not the circle of the looped part's time.
        XCTAssertFalse(view.playbackView.itemLayer(of: .back).isHidden, "no PiP at 1.5 s")
        let heart = metadata.makeReplay().layout(at: 1.5).shape
        XCTAssertNotEqual(heart, metadata.makeReplay().layout(at: 0.5).shape)
        XCTAssertEqual(view.displayedProfile(atDisplay: now), heart)
    }

    /// The screen's own path: the player opens on the recording's last frame, paused, and reports once it shows it.
    @MainActor
    func testHoldsLastFrameThenReportsReady() async throws {
        let url = try await self.writeFixture()
        let view = self.makePlayer(url: url, holdLastFrame: true)
        var readyCount = 0
        view.onReady = {
            readyCount += 1
        }
        let ready = await self.tick(view, timeout: 5.0, until: { readyCount > 0 })
        XCTAssertTrue(ready, "onReady never came")
        XCTAssertFalse(view.hasFailed)
        XCTAssertTrue(view.isPaused)
        let last = Double(Self.frameCount - 1) / 30.0
        XCTAssertEqual(view.shownFrameTime ?? -1.0, last, accuracy: 0.5 / 30.0)
        let front = view.playbackView.pictureLayer(of: .front)
        XCTAssertTrue(Self.isSurface(front.contents), "front: not a frame's surface")
        // The last frame has the back camera on the main side.
        XCTAssertEqual(front.contentsRect, self.geometry.contentsRect(of: .secondary))
        // Once, and no more as it goes on ticking.
        _ = await self.tick(view, timeout: 0.3, until: { false })
        XCTAssertEqual(readyCount, 1)
    }

    /// The hold's seek reports that it landed only after its frame was drawn (the output hands the frame over first:
    /// seen on Simulator A), and nothing is drawn after: the hold is reported all the same, not left to time out as failed.
    @MainActor
    func testHoldReportsAFrameDrawnBeforeItsSeekLanded() async throws {
        let url = try await self.writeFixture()
        let view = self.makePlayer(url: url, holdLastFrame: false)
        let last = Double(Self.frameCount - 1) / 30.0
        let shown = await self.show(view, at: last)
        XCTAssertTrue(shown, "no frame drawn at \(last) s")
        // Nothing left to draw: a few more display frames change nothing.
        _ = await self.tick(view, timeout: 0.1, until: { false })
        var readyCount = 0
        view.onReady = {
            readyCount += 1
        }
        view.heldSeekTime = last
        let ready = await self.tick(view, timeout: 1.0, until: { readyCount > 0 })
        XCTAssertTrue(ready, "the hold was never reported")
        XCTAssertFalse(view.hasFailed)
        _ = await self.tick(view, timeout: 0.2, until: { false })
        XCTAssertEqual(readyCount, 1)
    }

    /// A file whose side track cannot be read: the player reports ready, failed, so the frozen preview stays.
    @MainActor
    func testFileWithoutSideTrackFails() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("round-video-player-test-plain-\(UUID().uuidString).mp4")
        self.temporaryFiles.append(url)
        try Data("not a movie".utf8).write(to: url)
        let view = self.makePlayer(url: url, holdLastFrame: true)
        var readyCount = 0
        view.onReady = {
            readyCount += 1
        }
        let ready = await self.tick(view, timeout: 5.0, until: { readyCount > 0 })
        XCTAssertTrue(ready, "onReady never came")
        XCTAssertTrue(view.hasFailed)
        _ = await self.tick(view, timeout: 0.3, until: { false })
        XCTAssertEqual(readyCount, 1)
    }

    @MainActor
    func testSnapshotIsNotSideBySide() async throws {
        let url = try await self.writeFixture()
        let view = self.makePlayer(url: url, holdLastFrame: false)
        view.play()
        let shown = await self.show(view, at: 0.5)
        XCTAssertTrue(shown, "no frame drawn at 0.5 s")
        let snapshot: CGImage? = await withCheckedContinuation { continuation in
            view.snapshot { image in
                continuation.resume(returning: image)
            }
        }
        let image = try XCTUnwrap(snapshot)
        // The canvas, square: not the 848×848 frame scaled, not its main side alone.
        XCTAssertEqual(image.width, image.height)
        XCTAssertGreaterThan(image.width, 0)
        let pixels = try XCTUnwrap(Self.rgba(of: image))
        let side = image.width
        // Transparent outside the circle (the canvas's corner), where the raw frame is white.
        let corner = pixels.at(x: side / 20, y: side / 20)
        XCTAssertEqual(corner.a, 0, "corner: \(corner)")
        // Where the raw frame's secondary side would be (its top right), outside the circle: transparent too.
        let topRight = pixels.at(x: side - side / 20, y: side / 20)
        XCTAssertEqual(topRight.a, 0, "top right: \(topRight)")
        // The circle's middle: the front camera's picture, the main side's red, opaque.
        let middle = pixels.at(x: side / 2, y: side / 2)
        XCTAssertEqual(middle.a, 255, "middle: \(middle)")
        XCTAssertGreaterThan(Int(middle.r), 200, "middle: \(middle)")
        XCTAssertLessThan(Int(middle.b), 60, "middle: \(middle)")
    }

    private struct Pixels {
        let bytes: [UInt8]
        let width: Int

        func at(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
            let offset = (y * self.width + x) * 4
            return (self.bytes[offset], self.bytes[offset + 1], self.bytes[offset + 2], self.bytes[offset + 3])
        }
    }

    /// The image's pixels as premultiplied RGBA, 8 bits each.
    private static func rgba(of image: CGImage) -> Pixels? {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? Pixels(bytes: bytes, width: width) : nil
    }
}
