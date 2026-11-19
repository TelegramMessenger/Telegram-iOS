import Foundation
import CoreGraphics
import CoreMedia
import XCTest
@testable import TelegramCallsUI

// The stream sheet's video aspect. With the stream player, the player's first frame sets `hadVideo` before the backdrop
// view (fed by small copies released on the player's clock) has a frame of its own, so its aspect is still its default
// 1.0: the first frame was drawn square for a moment, then resized (found on the simulator, @bbcpersian's stream).
final class MediaStreamVideoAspectTests: XCTestCase {
    private let wide: CGFloat = 16.0 / 9.0

    func testAStreamPlayerNeverTakesTheBackdropViewsDefaultAspect() {
        XCTAssertEqual(MediaStreamVideoAspect.resolve(hasStreamPlayer: true, streamAspect: nil, viewAspect: 1.0, hadVideo: true, isFullscreen: false), self.wide, accuracy: 1e-9)
        XCTAssertEqual(MediaStreamVideoAspect.resolve(hasStreamPlayer: true, streamAspect: nil, viewAspect: 1.0, hadVideo: true, isFullscreen: true), self.wide, accuracy: 1e-9)
    }

    // A vertical stream: its own aspect once known, before and after its first frame.
    func testAStreamPlayerTakesTheStreamsAspect() {
        XCTAssertEqual(MediaStreamVideoAspect.resolve(hasStreamPlayer: true, streamAspect: 9.0 / 16.0, viewAspect: 1.0, hadVideo: false, isFullscreen: false), 9.0 / 16.0, accuracy: 1e-9)
        XCTAssertEqual(MediaStreamVideoAspect.resolve(hasStreamPlayer: true, streamAspect: 9.0 / 16.0, viewAspect: 1.0, hadVideo: true, isFullscreen: true), 9.0 / 16.0, accuracy: 1e-9)
    }

    // Without a stream player the video view is the only video, and its aspect arrives with its first frame.
    func testWithoutAStreamPlayerTheVideoViewDecides() {
        XCTAssertEqual(MediaStreamVideoAspect.resolve(hasStreamPlayer: false, streamAspect: nil, viewAspect: 1.0, hadVideo: false, isFullscreen: false), self.wide, accuracy: 1e-9)
        XCTAssertEqual(MediaStreamVideoAspect.resolve(hasStreamPlayer: false, streamAspect: nil, viewAspect: 1.5, hadVideo: true, isFullscreen: false), 1.5, accuracy: 1e-9)
        XCTAssertEqual(MediaStreamVideoAspect.resolve(hasStreamPlayer: false, streamAspect: nil, viewAspect: 0.0, hadVideo: true, isFullscreen: true), self.wide, accuracy: 1e-9)
    }

    // The stream player reads a frame's aspect from its format description, decoded or not.
    func testTheStreamPlayerReadsTheFramesAspect() {
        var description: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_H264, width: 1280, height: 720, extensions: nil, formatDescriptionOut: &description), noErr)
        XCTAssertEqual(GroupCallStreamPlayer.videoAspect(description) ?? 0.0, self.wide, accuracy: 1e-9)
        XCTAssertNil(GroupCallStreamPlayer.videoAspect(nil))
    }

    // The player's view stays hidden until the stream's aspect has been applied, so its first frame is never drawn at
    // the sheet's default size and then resized.
    func testTheStreamPlayerViewWaitsForTheStreamsAspect() {
        XCTAssertFalse(MediaStreamVideoAspect.showsStreamPlayer(streamAspect: nil))
        XCTAssertTrue(MediaStreamVideoAspect.showsStreamPlayer(streamAspect: 9.0 / 16.0))
    }

    // So every frame the player displays gives an aspect: its own, or the sheet's default when it has none to read.
    func testEveryDisplayedFrameGivesAnAspect() {
        var vertical: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_H264, width: 720, height: 1280, extensions: nil, formatDescriptionOut: &vertical), noErr)
        XCTAssertEqual(GroupCallStreamPlayer.displayedAspect(vertical), 9.0 / 16.0, accuracy: 1e-9)
        XCTAssertEqual(GroupCallStreamPlayer.displayedAspect(nil), self.wide, accuracy: 1e-9)
    }
}
