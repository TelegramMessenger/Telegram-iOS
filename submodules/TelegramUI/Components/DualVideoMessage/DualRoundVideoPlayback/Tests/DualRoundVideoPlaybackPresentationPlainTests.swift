import XCTest
import CoreMedia
import CoreVideo
import QuartzCore
import SwiftSignalKit
import UniversalMediaPlayer
import DualRoundVideoModel
@testable import DualRoundVideoPlayback

/// A message that plays plain (the killswitch, or a file that cannot be read as dual) shows its frame's main side in
/// the circle's layer. The display link draws at the screen's rate and the file at 30 fps, so most refreshes have no
/// new frame for it.
final class DualRoundVideoPlaybackPresentationPlainTests: XCTestCase {
    private let metadata = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [], reactions: [], flips: [])

    private func makePresentation() -> DualRoundVideoPlaybackPresentation {
        let presentation = DualRoundVideoPlaybackPresentation(layout: .recorded(self.metadata), previewImage: .single(nil), filePath: .never(), headTimescale: .single(nil), captureProtected: false, playsPlain: true)
        presentation.updateLayout(size: CGSize(width: 288.0, height: 288.0))
        return presentation
    }

    private static func surfaceSample(time: Double) throws -> CMSampleBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &buffer), kCVReturnSuccess)
        let imageBuffer = try XCTUnwrap(buffer)
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: imageBuffer, formatDescriptionOut: &format), noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 600_000), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: imageBuffer, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }

    /// A refresh without a new frame sets nothing: a picture set again is a change for the render server all the same.
    func testARefreshWithoutANewFrameSetsNoPicture() throws {
        let presentation = self.makePresentation()
        XCTAssertTrue(presentation.isPlain)
        let sample = try Self.surfaceSample(time: 0.0)
        presentation.frameOutput.enqueue(sample)
        // The output's own clock stands (a paused player's): each render draws the frame at the time it is set to.
        presentation.render(hostTime: 1.0)
        let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(try XCTUnwrap(CMSampleBufferGetImageBuffer(sample)))).takeUnretainedValue()
        XCTAssertTrue((presentation.plainLayer.contents as AnyObject?) === surface)
        XCTAssertFalse(presentation.plainLayer.isHidden)
        XCTAssertEqual(presentation.plainPictureCount, 1)

        presentation.render(hostTime: 1.016)
        presentation.render(hostTime: 1.033)
        XCTAssertEqual(presentation.plainPictureCount, 1, "a refresh without a new frame set its picture again")

        presentation.frameOutput.enqueue(try Self.surfaceSample(time: 0.033))
        CMTimebaseSetTime(presentation.frameOutput.timebase, time: CMTime(seconds: 0.034, preferredTimescale: 600_000))
        presentation.render(hostTime: 1.05)
        XCTAssertEqual(presentation.plainPictureCount, 2)
    }

    /// Driven from a display link with no transaction of its own around the draw (one would commit to the render server
    /// per message per refresh), the layer must animate neither a new picture nor its first showing by itself.
    func testThePlainLayerAnimatesNeitherItsPictureNorItsShowing() {
        let presentation = self.makePresentation()
        XCTAssertTrue(presentation.plainLayer.actions?["contents"] is NSNull)
        XCTAssertTrue(presentation.plainLayer.actions?["hidden"] is NSNull)
    }
}
