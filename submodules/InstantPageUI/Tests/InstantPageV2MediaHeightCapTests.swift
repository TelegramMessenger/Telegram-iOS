import XCTest
import UIKit
import Display
@testable import InstantPageUI

/// How tall a rich message's media may be (issue #270). A carousel or a single photo is as wide as the page, and its
/// height was capped only by that width: in a channel on an iPad, where the bubble spans the chat, a portrait carousel
/// filled the whole chat height and pushed its caption off screen. A chat host now also passes the height a photo
/// message may take (`ChatMessageItemLayoutConstants.image.maxDimensions.height`), and the media keeps the page's width,
/// its picture aspect-fit inside, or for a collage its rows squeezed. `layoutInstantPageV2` itself needs
/// `PresentationStrings`, which a test process cannot build, so these pin the helpers the layout sizes media with.
final class InstantPageV2MediaHeightCapTests: XCTestCase {
    private let portrait = CGSize(width: 1080.0, height: 1350.0)
    private let landscape = CGSize(width: 1280.0, height: 720.0)

    func testWithoutAHostLimitTheCapIsTheWidthUpTo1000() {
        XCTAssertEqual(instantPageV2MediaHeightCap(availableWidth: 340.0, maxMediaHeight: nil), 340.0)
        XCTAssertEqual(instantPageV2MediaHeightCap(availableWidth: 1200.0, maxMediaHeight: nil), 1000.0)
    }

    func testTheHostLimitCapsAWidePage() {
        XCTAssertEqual(instantPageV2MediaHeightCap(availableWidth: 728.0, maxMediaHeight: 440.0), 440.0)
    }

    func testTheHostLimitDoesNotRaiseTheCap() {
        XCTAssertEqual(instantPageV2MediaHeightCap(availableWidth: 340.0, maxMediaHeight: 380.0), 340.0)
    }

    // iPad, landscape, chat list beside the chat: a channel bubble is about 730pt wide on regular-width constants.
    func testPortraitCarouselInAWideChannelBubbleIsCappedToAPhotosHeight() {
        XCTAssertEqual(instantPageV2SlideshowHeight(mediaSizes: [self.portrait, self.landscape], boundingWidth: 728.0, maxMediaHeight: 440.0), 440.0)
        // Before: the carousel was as tall as the bubble was wide.
        XCTAssertEqual(instantPageV2SlideshowHeight(mediaSizes: [self.portrait, self.landscape], boundingWidth: 728.0, maxMediaHeight: nil), 728.0)
    }

    func testLandscapeCarouselUnderTheLimitKeepsItsHeight() {
        let height = instantPageV2SlideshowHeight(mediaSizes: [self.landscape], boundingWidth: 728.0, maxMediaHeight: 440.0)
        XCTAssertEqual(height, self.landscape.fitted(CGSize(width: 728.0, height: 728.0)).height)
        XCTAssertLessThan(height, 440.0)
    }

    // iPhone portrait: a channel bubble is about 340pt wide on compact constants (380): unchanged.
    func testPhonePortraitCarouselIsUnchanged() {
        let sizes = [self.portrait, self.landscape]
        XCTAssertEqual(
            instantPageV2SlideshowHeight(mediaSizes: sizes, boundingWidth: 340.0, maxMediaHeight: 380.0),
            instantPageV2SlideshowHeight(mediaSizes: sizes, boundingWidth: 340.0, maxMediaHeight: nil)
        )
    }

    func testEmptyCarouselHasNoHeight() {
        XCTAssertEqual(instantPageV2SlideshowHeight(mediaSizes: [], boundingWidth: 728.0, maxMediaHeight: 440.0), 0.0)
    }

    // A single photo or video block: the box keeps the page's width (the picture is aspect-fit inside it) and its
    // height stops at the limit, so the caption follows right under it.
    func testSinglePortraitPhotoInAWideBubbleKeepsTheWidthAndIsCapped() {
        let (frame, scaledSize, _) = instantPageV2MediaFrame(naturalSize: self.portrait, flush: true, cornerRadius: 0.0, boundingWidth: 728.0, horizontalInset: 10.0, capHeight: true, bleeds: false, maxMediaHeight: 440.0)
        XCTAssertEqual(frame.width, 728.0)
        XCTAssertEqual(frame.height, 440.0)
        XCTAssertEqual(scaledSize.height, 440.0)
    }

    func testSinglePhotoOnAPhoneIsUnchanged() {
        let capped = instantPageV2MediaFrame(naturalSize: self.portrait, flush: true, cornerRadius: 0.0, boundingWidth: 340.0, horizontalInset: 10.0, capHeight: true, bleeds: true, maxMediaHeight: 380.0)
        let uncapped = instantPageV2MediaFrame(naturalSize: self.portrait, flush: true, cornerRadius: 0.0, boundingWidth: 340.0, horizontalInset: 10.0, capHeight: true, bleeds: true, maxMediaHeight: nil)
        XCTAssertEqual(capped.frame, uncapped.frame)
        XCTAssertEqual(capped.scaledSize, uncapped.scaledSize)
    }

    // Cover images and embed placeholders opt out of the height cap, the host's limit included.
    func testMediaThatDoesNotCapItsHeightIgnoresTheHostLimit() {
        let (frame, _, _) = instantPageV2MediaFrame(naturalSize: self.portrait, flush: true, cornerRadius: 0.0, boundingWidth: 728.0, horizontalInset: 10.0, capHeight: false, bleeds: false, maxMediaHeight: 440.0)
        XCTAssertEqual(frame.height, floor(self.portrait.height * 728.0 / self.portrait.width))
    }

    // A collage of a tall portrait on the left and two photos stacked on the right, as the mosaic lays it out in a wide
    // channel bubble: squeezed to the limit, it keeps its width, its columns and its 1pt gaps.
    func testCollageIsSqueezedToTheLimitKeepingWidthAndGaps() {
        let frames = [
            CGRect(x: 0.0, y: 0.0, width: 400.0, height: 700.0),
            CGRect(x: 401.0, y: 0.0, width: 327.0, height: 349.0),
            CGRect(x: 401.0, y: 350.0, width: 327.0, height: 350.0)
        ]
        let (capped, size) = instantPageV2HeightCappedMosaic(frames: frames, size: CGSize(width: 728.0, height: 700.0), heightCap: 440.0, spacing: 1.0)
        XCTAssertEqual(size, CGSize(width: 728.0, height: 440.0))
        XCTAssertEqual(capped.map(\.minX), frames.map(\.minX))
        XCTAssertEqual(capped.map(\.width), frames.map(\.width))
        XCTAssertEqual(capped[0].minY, 0.0)
        XCTAssertEqual(capped[0].maxY, 440.0)
        XCTAssertEqual(capped[1].minY, 0.0)
        XCTAssertEqual(capped[2].minY - capped[1].maxY, 1.0)
        XCTAssertEqual(capped[2].maxY, 440.0)
        // The rows keep their proportions.
        XCTAssertEqual(capped[1].height / capped[2].height, frames[1].height / frames[2].height, accuracy: 0.02)
    }

    func testStackedCollageKeepsItsGap() {
        let frames = [
            CGRect(x: 0.0, y: 0.0, width: 728.0, height: 409.0),
            CGRect(x: 0.0, y: 410.0, width: 728.0, height: 409.0)
        ]
        let (capped, size) = instantPageV2HeightCappedMosaic(frames: frames, size: CGSize(width: 728.0, height: 819.0), heightCap: 440.0, spacing: 1.0)
        XCTAssertEqual(size.height, 440.0)
        XCTAssertEqual(capped[0].minY, 0.0)
        XCTAssertEqual(capped[1].minY - capped[0].maxY, 1.0)
        XCTAssertEqual(capped[1].maxY, 440.0)
    }

    // On a phone the mosaic is never taller than its width, which is below the limit there.
    func testCollageUnderTheLimitIsUnchanged() {
        let frames = [
            CGRect(x: 0.0, y: 0.0, width: 170.0, height: 340.0),
            CGRect(x: 171.0, y: 0.0, width: 169.0, height: 340.0)
        ]
        let size = CGSize(width: 340.0, height: 340.0)
        let (capped, cappedSize) = instantPageV2HeightCappedMosaic(frames: frames, size: size, heightCap: instantPageV2MediaHeightCap(availableWidth: 340.0, maxMediaHeight: 380.0), spacing: 1.0)
        XCTAssertEqual(capped, frames)
        XCTAssertEqual(cappedSize, size)
    }
}
