import XCTest
import AVFoundation
import CoreMedia
import DualRoundVideoModel
import DualRoundVideoFile
import DualVideoMessageCamera

/// The sent file: an opaque H.264 .mp4 with the two sides in one frame, one frame per frame of the clock camera, and
/// the side track saying which camera is on the left.
final class RoundVideoWriterTests: XCTestCase {
    private func temporaryURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("round-video-writer-test-\(UUID().uuidString).mp4")
        self.addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    /// Writes `count` white frames at 30 fps from a host time, frame `i` with `left(i)` on the left; the file, or nil
    /// when the writer failed.
    private func write(to url: URL, count: Int, left: (Int) -> DualCameraPosition) async throws -> (url: URL?, writer: RoundVideoWriter) {
        let writer = try RoundVideoWriter(url: url, geometry: .standard, audio: false)
        // Host times, as the camera gives them.
        let base = 5_000.25
        for i in 0 ..< count {
            let deadline = Date().addingTimeInterval(5.0)
            while !writer.isReadyForVideo, Date() < deadline {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            guard writer.isReadyForVideo else {
                XCTFail("the writer took no more frames after \(i)")
                break
            }
            let pool = try XCTUnwrap(writer.pixelBufferPool)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixelBuffer = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            memset(CVPixelBufferGetBaseAddress(pixelBuffer), 0xff, CVPixelBufferGetDataSize(pixelBuffer))
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            let time = CMTime(seconds: base + Double(i) / 30.0, preferredTimescale: 1_000_000_000)
            writer.appendVideo(pixelBuffer, time: time, left: left(i))
        }
        let written: URL? = await withCheckedContinuation { continuation in
            writer.finish { url in
                continuation.resume(returning: url)
            }
        }
        return (written, writer)
    }

    func testWritesSideBySideFileWithSideTrack() async throws {
        let url = self.temporaryURL()
        let (written, writer) = try await self.write(to: url, count: 45, left: { $0 < 15 ? .front : .back })
        XCTAssertFalse(writer.hasAlpha)
        XCTAssertEqual(writer.droppedFrames, 0)
        XCTAssertEqual(written, url)

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
        let track = try XCTUnwrap(tracks.first)
        let naturalSize = try await track.load(.naturalSize)
        XCTAssertEqual(naturalSize, CGSize(width: 848, height: 848))
        let nominalFrameRate = try await track.load(.nominalFrameRate)
        XCTAssertEqual(Double(nominalFrameRate), 30.0, accuracy: 1.0)
        let formats = try await track.load(.formatDescriptions)
        let format = try XCTUnwrap(formats.first)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_H264)

        let frameTimes = await DualRoundVideoFileReader.frameTimes(of: url)
        XCTAssertEqual(frameTimes.count, 45)
        XCTAssertEqual(frameTimes.first ?? -1.0, 0.0, accuracy: 0.001)
        let readSides = await DualRoundVideoFileReader.sides(of: url)
        let sides = try XCTUnwrap(readSides)
        XCTAssertEqual(sides.samples.map(\.left), [.front, .back])
        XCTAssertEqual(sides.samples.first?.time ?? -1.0, 0.0, accuracy: DualRoundVideoSideTimeline.timeTolerance)
        XCTAssertEqual(sides.samples.last?.time ?? -1.0, frameTimes.count > 15 ? frameTimes[15] : -1.0, accuracy: DualRoundVideoSideTimeline.timeTolerance)

        // An .mp4, not a QuickTime .mov: the file starts with an `ftyp` box whose major brand is not `qt  `.
        let header = try Data(contentsOf: url).prefix(12)
        XCTAssertEqual(String(decoding: header[4 ..< 8], as: UTF8.self), "ftyp")
        XCTAssertNotEqual(String(decoding: header[8 ..< 12], as: UTF8.self), "qt  ")
    }

    /// A take as the screen records one: the left camera changes seconds apart (a flip at 1.3 s, a swap's midpoint at
    /// 7.3 s), and the take goes on for seconds after the last change. (On Simulator A such a take failed the writer 3 s after
    /// the swap, AVFoundation -11800 / OSStatus -17771, when each side sample was appended only once the next began.)
    func testWritesLongTakeWithSparseTrades() async throws {
        let url = self.temporaryURL()
        let left = { (i: Int) -> DualCameraPosition in i < 39 ? .front : (i < 219 ? .back : .front) }
        let (written, writer) = try await self.write(to: url, count: 360, left: left)
        XCTAssertEqual(writer.droppedFrames, 0)
        XCTAssertEqual(written, url, "the writer failed")
        XCTAssertEqual(writer.frameTimes.count, 360)

        let frameTimes = await DualRoundVideoFileReader.frameTimes(of: url)
        XCTAssertEqual(frameTimes.count, 360)
        let readSides = await DualRoundVideoFileReader.sides(of: url)
        let sides = try XCTUnwrap(readSides)
        XCTAssertEqual(sides.samples.map(\.left), [.front, .back, .front])
        if frameTimes.count == 360 {
            for (index, frameTime) in frameTimes.enumerated() {
                XCTAssertEqual(sides.left(at: frameTime), left(index), "frame \(index)")
            }
        }
    }

    /// A take that never got a frame (a press let go before the first picture): no file, no URL, not a half-written one
    /// left in the folder.
    func testFinishWithoutFramesGivesNoFileAndLeavesNone() async throws {
        let url = self.temporaryURL()
        let (written, writer) = try await self.write(to: url, count: 0, left: { _ in .front })
        XCTAssertNil(written)
        XCTAssertEqual(writer.frameTimes.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "a file was left for a take with no frames")
    }
}
