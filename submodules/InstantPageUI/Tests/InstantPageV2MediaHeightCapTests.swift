import XCTest
import UIKit
import Display
import MosaicLayout
@testable import InstantPageUI

/// How tall a rich message's media may be (issue #270). A carousel or a single photo is as wide as the page, and its
/// height was capped only by that width: in a channel on an iPad, where the bubble spans the chat, a portrait carousel
/// filled the whole chat height and pushed its caption off screen. A chat host now also passes the height a photo
/// message may take (`ChatMessageItemLayoutConstants.image.maxDimensions.height`), and the media keeps the page's width,
/// its picture aspect-fit inside; a collage too tall for it shrinks and is centred. `layoutInstantPageV2` itself needs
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

    // Seven portraits: past four items the mosaic engine sizes rows from the width alone, so on a phone the collage is
    // taller than wide. A page no wider than the limit is never touched.
    func testTallPhoneCollageIsUnchanged() {
        let sizes = Array(repeating: CGSize(width: 1080.0, height: 1350.0), count: 7)
        let (_, naturalSize) = chatMessageBubbleMosaicLayout(maxSize: CGSize(width: 349.0, height: 349.0), itemSizes: sizes)
        XCTAssertGreaterThan(naturalSize.height, 380.0)

        let collage = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: 349.0, maxMediaHeight: 380.0)
        let unlimited = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: 349.0, maxMediaHeight: nil)
        XCTAssertEqual(collage.size, unlimited.size)
        XCTAssertEqual(collage.cells.map({ $0.0 }), unlimited.cells.map({ $0.0 }))
        XCTAssertEqual(collage.offsetX, 0.0)
    }

    // A portrait beside two stacked photos in a wide channel bubble: the album is laid out again a photo's height tall
    // and centred.
    func testWideCollageShrinksToTheLimitAndIsCentred() {
        let sizes = [self.portrait, self.landscape, self.landscape]
        let unlimited = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: 728.0, maxMediaHeight: nil)
        XCTAssertGreaterThan(unlimited.size.height, 440.0)

        let collage = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: 728.0, maxMediaHeight: 440.0)
        XCTAssertLessThanOrEqual(collage.size.height, 440.0)
        XCTAssertLessThan(collage.size.width, 728.0)
        XCTAssertEqual(collage.offsetX, floor((728.0 - collage.size.width) / 2.0))
        // Same arrangement, only smaller.
        XCTAssertEqual(collage.cells.map({ $0.1 }), unlimited.cells.map({ $0.1 }))
    }

    // A mosaic that already fits, however wide the page, keeps the page's width: two squares side by side.
    func testShortWideCollageIsUnchanged() {
        let sizes = [CGSize(width: 1080.0, height: 1080.0), CGSize(width: 1080.0, height: 1080.0)]
        let collage = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: 728.0, maxMediaHeight: 440.0)
        let unlimited = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: 728.0, maxMediaHeight: nil)
        XCTAssertLessThanOrEqual(unlimited.size.height, 440.0)
        XCTAssertEqual(collage.size, unlimited.size)
        XCTAssertEqual(collage.offsetX, 0.0)
    }

    // Never below an album as wide as a photo may be: seven portraits on an iPad shrink to 440pt wide, not 440pt tall.
    func testManyItemCollageStopsAtAPhotoWideAlbum() {
        XCTAssertEqual(instantPageV2CollageScale(mosaicSize: CGSize(width: 728.0, height: 1212.0), maxMediaHeight: 440.0), 440.0 / 728.0)
        XCTAssertEqual(instantPageV2CollageScale(mosaicSize: CGSize(width: 349.0, height: 583.0), maxMediaHeight: 380.0), 1.0)
        XCTAssertEqual(instantPageV2CollageScale(mosaicSize: CGSize(width: 728.0, height: 300.0), maxMediaHeight: 440.0), 1.0)
    }
}
