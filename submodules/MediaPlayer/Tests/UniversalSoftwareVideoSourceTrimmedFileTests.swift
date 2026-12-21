import XCTest
import AVFoundation
import UIKit
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import UniversalMediaPlayer

/// The picture of a video's first frame (`CachedVideoFirstFrameRepresentation` is made with it), of a file cut out of a
/// longer one without encoding it anew, as a trimmed video message is. Such a file starts at the last keyframe before
/// the cut: the frames from there to the cut are decoded for the ones after them, and never shown.
final class UniversalSoftwareVideoSourceTrimmedFileTests: XCTestCase {
    private static let framesPerSecond = 30

    /// Red before `secondHalf` seconds, blue from then on; its only keyframe is the first frame.
    private func video(in directory: URL, frames: Int, blueFrom secondHalf: Double) throws -> URL {
        let url = directory.appendingPathComponent("whole.mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: frames * 2, AVVideoMaxKeyFrameIntervalDurationKey: 0]
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64,
            kCVPixelBufferHeightKey as String: 64
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0 ..< frames {
            while !input.isReadyForMoreMediaData {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.002))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixelBuffer = try XCTUnwrap(buffer)
            let isBlue = Double(index) / Double(Self.framesPerSecond) >= secondHalf - 0.001
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer)).assumingMemoryBound(to: UInt8.self)
            for offset in stride(from: 0, to: CVPixelBufferGetBytesPerRow(pixelBuffer) * 64, by: 4) {
                base[offset] = isBlue ? 255 : 0
                base[offset + 1] = 0
                base[offset + 2] = isBlue ? 0 : 255
                base[offset + 3] = 255
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(index), timescale: CMTimeScale(Self.framesPerSecond))))
        }
        input.markAsFinished()
        let written = self.expectation(description: "written")
        writer.finishWriting {
            written.fulfill()
        }
        self.wait(for: [written], timeout: 20.0)
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    /// `url` from `start` seconds on, its frames copied as they are.
    private func cut(_ url: URL, from start: Double, in directory: URL) throws -> URL {
        let result = directory.appendingPathComponent("cut.mp4")
        let asset = AVURLAsset(url: url)
        let session = try XCTUnwrap(AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough))
        session.outputURL = result
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: asset.duration)
        let exported = self.expectation(description: "exported")
        session.exportAsynchronously {
            exported.fulfill()
        }
        self.wait(for: [exported], timeout: 20.0)
        XCTAssertEqual(session.status, .completed)
        return result
    }

    private func temporaryDirectory() throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("UniversalSoftwareVideoSourceTrimmedFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    /// The first frame's picture of the file at `url`, as its middle's red and blue.
    private func firstFrame(of url: URL, in directory: URL) throws -> (red: UInt8, blue: UInt8)? {
        let data = try Data(contentsOf: url)
        let mediaBox = MediaBox(basePath: directory.path, isMainProcess: true)
        let resource = LocalFileMediaResource(fileId: 1, size: Int64(data.count))
        mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
        // Its storage boxes open their databases asynchronously; the directory goes after them.
        self.addTeardownBlock {
            mediaBox.dataQueue.sync {}
            for storageBox in [mediaBox.storageBox, mediaBox.cacheStorageBox] {
                let semaphore = DispatchSemaphore(value: 0)
                let disposable = storageBox.get(ids: []).start(completed: {
                    semaphore.signal()
                })
                let _ = semaphore.wait(timeout: .now() + 10.0)
                disposable.dispose()
            }
        }
        let source = UniversalSoftwareVideoSource(mediaBox: mediaBox, source: .direct(resource: resource, size: Int64(data.count)))
        let taken = self.expectation(description: "the source answers")
        let image = Atomic<UIImage?>(value: nil)
        let disposable = source.takeFrame(at: 0.0).start(next: { result in
            if case let .image(value) = result {
                let _ = image.swap(value)
                taken.fulfill()
            }
        })
        self.wait(for: [taken], timeout: 10.0)
        disposable.dispose()
        guard let cgImage = image.with({ $0 })?.cgImage else {
            return nil
        }
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cgImage, in: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0))
        return (pixel[0], pixel[2])
    }

    func testAWholeFilesFirstFrame() throws {
        let directory = try self.temporaryDirectory()
        let url = try self.video(in: directory, frames: 60, blueFrom: 1.2)
        let color = try XCTUnwrap(try self.firstFrame(of: url, in: directory))
        XCTAssertGreaterThan(color.red, 200)
        XCTAssertLessThan(color.blue, 60)
    }

    /// Cut 36 frames after its only keyframe: the picture is the first frame shown, not none for the frames before it.
    func testATrimmedFilesFirstFrameIsTheFirstShown() throws {
        let directory = try self.temporaryDirectory()
        let whole = try self.video(in: directory, frames: 60, blueFrom: 1.2)
        let url = try self.cut(whole, from: 1.2, in: directory)
        let color = try XCTUnwrap(try self.firstFrame(of: url, in: directory), "a picture")
        XCTAssertGreaterThan(color.blue, 200)
        XCTAssertLessThan(color.red, 60)
    }
}
