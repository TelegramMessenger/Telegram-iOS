import XCTest
import UIKit
import Display
import TelegramCore
import MosaicLayout
@testable import InstantPageUI

/// How tall a rich message's media may be (issue #270). A carousel or a single photo is as wide as the page, and its
/// height was capped only by that width: in a channel on an iPad, where the bubble spans the chat, a portrait carousel
/// filled the whole chat height and pushed its caption off screen. A chat host on an iPad now also passes the height a
/// photo message may take (`ChatMessageItemLayoutConstants.image.maxDimensions.height`), and the media keeps the page's
/// width, its picture aspect-fit inside; a collage too tall for it shrinks and is centred once the page's width is
/// known. A phone passes no limit. `layoutInstantPageV2` itself needs `PresentationStrings`, which a test process cannot
/// build, so these pin the helpers the layout sizes and places media with.
final class InstantPageV2MediaHeightCapTests: XCTestCase {
    private let portrait = CGSize(width: 1080.0, height: 1350.0)
    private let landscape = CGSize(width: 1280.0, height: 720.0)

    // MARK: The limit

    // Only an iPad limits a chat page's media; every phone layout keeps master's (the width alone caps it).
    func testOnlyAnIPadPassesALimit() {
        XCTAssertNil(instantPageV2ChatMaxMediaHeight(isPad: false, photoMaxHeight: 380.0))
        XCTAssertNil(instantPageV2ChatMaxMediaHeight(isPad: false, photoMaxHeight: 440.0))
        XCTAssertEqual(instantPageV2ChatMaxMediaHeight(isPad: true, photoMaxHeight: 440.0), 440.0)
        XCTAssertEqual(instantPageV2ChatMaxMediaHeight(isPad: true, photoMaxHeight: 380.0), 380.0)
    }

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

    // MARK: Carousels and single media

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

    // An iPad's narrow split-view window: a bubble about 340pt wide on compact constants (380), so the width stays the
    // smaller cap and nothing changes.
    func testCarouselInANarrowWindowIsUnchanged() {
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

    func testSinglePhotoInANarrowWindowIsUnchanged() {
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

    // MARK: Collage size

    // Seven portraits: past four items the mosaic engine sizes rows from the width alone, so in a narrow window the
    // collage is taller than wide. A page no wider than the limit is never touched.
    func testTallCollageInANarrowWindowIsUnchanged() {
        let sizes = Array(repeating: CGSize(width: 1080.0, height: 1350.0), count: 7)
        let (_, naturalSize) = chatMessageBubbleMosaicLayout(maxSize: CGSize(width: 349.0, height: 349.0), itemSizes: sizes)
        XCTAssertGreaterThan(naturalSize.height, 380.0)

        let collage = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: 349.0, maxMediaHeight: 380.0)
        let unlimited = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: 349.0, maxMediaHeight: nil)
        XCTAssertEqual(collage.size, unlimited.size)
        XCTAssertEqual(collage.cells.map({ $0.0 }), unlimited.cells.map({ $0.0 }))
        XCTAssertFalse(collage.shrunk)
    }

    // A portrait beside two stacked photos in a wide channel bubble: the album is laid out again a photo's height tall.
    func testWideCollageShrinksToTheLimit() {
        let sizes = [self.portrait, self.landscape, self.landscape]
        let unlimited = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: 728.0, maxMediaHeight: nil)
        XCTAssertGreaterThan(unlimited.size.height, 440.0)
        XCTAssertFalse(unlimited.shrunk)

        let collage = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: 728.0, maxMediaHeight: 440.0)
        XCTAssertTrue(collage.shrunk)
        XCTAssertLessThanOrEqual(collage.size.height, 440.0)
        XCTAssertLessThan(collage.size.width, 728.0)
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
        XCTAssertFalse(collage.shrunk)
    }

    // Never below an album as wide as a photo may be: seven portraits on an iPad shrink to 440pt wide, not 440pt tall.
    func testManyItemCollageStopsAtAPhotoWideAlbum() {
        XCTAssertEqual(instantPageV2CollageScale(mosaicSize: CGSize(width: 728.0, height: 1212.0), maxMediaHeight: 440.0), 440.0 / 728.0)
        XCTAssertEqual(instantPageV2CollageScale(mosaicSize: CGSize(width: 349.0, height: 583.0), maxMediaHeight: 380.0), 1.0)
        XCTAssertEqual(instantPageV2CollageScale(mosaicSize: CGSize(width: 728.0, height: 300.0), maxMediaHeight: 440.0), 1.0)
    }

    // MARK: Collage placement

    // A chat page on an iPad: about 718pt wide, its text 9pt in from each side.
    private let pageWidth: CGFloat = 718.0
    private let pageInset: CGFloat = 9.0

    private func image(index: Int, frame: CGRect, centering: InstantPageV2CollageCentering?) -> InstantPageV2LaidOutItem {
        let image = TelegramMediaImage(
            imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: Int64(index + 1)),
            representations: [],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
        let media = InstantPageMedia(index: index, media: .image(image), url: nil, caption: nil, credit: nil)
        let webpage = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: 1), content: .Pending(0, nil))
        return .mediaImage(InstantPageV2MediaImageItem(frame: frame, cornerRadius: 0.0, media: media, webPage: webpage, attributes: [], collageCentering: centering))
    }

    /// A collage's cells as `layoutCollage` emits them, `y` down the page, on a page `pageWidth` wide.
    private func collage(_ sizes: [CGSize], y: CGFloat, maxMediaHeight: CGFloat?) -> (items: [InstantPageV2LaidOutItem], size: CGSize, shrunk: Bool) {
        let mosaic = instantPageV2CollageMosaic(itemSizes: sizes, boundingWidth: self.pageWidth, maxMediaHeight: maxMediaHeight)
        let (frames, centering) = instantPageV2CollageCellFrames(cells: mosaic.cells, size: mosaic.size, shrunk: mosaic.shrunk, boundingWidth: self.pageWidth, bleeds: true)
        var items: [InstantPageV2LaidOutItem] = []
        for (index, frame) in frames.enumerated() {
            items.append(self.image(index: index, frame: frame, centering: centering).offsetBy(CGPoint(x: 0.0, y: y)))
        }
        return (items, mosaic.size, mosaic.shrunk)
    }

    /// One line of text, `width` wide at the page's text inset (a divider stands in: it reaches as far as its frame).
    private func line(width: CGFloat) -> InstantPageV2LaidOutItem {
        return .divider(InstantPageV2DividerItem(frame: CGRect(x: self.pageInset, y: 0.0, width: width, height: 20.0), color: .gray))
    }

    /// What `layoutBlockSequence` does after its blocks: the `fitToWidth` shrink, then the collage centring. A details
    /// body (`isPage` false, `drawnInFullWidth`) centres in its block's full width, a table cell (`isPage` false) in the
    /// width it shrank to.
    private func finish(_ items: [InstantPageV2LaidOutItem], isPage: Bool = true, drawnInFullWidth: Bool = false) -> (width: CGFloat, items: [InstantPageV2LaidOutItem]) {
        var items = items
        let width = instantPageV2FitContentWidth(items, boundingWidth: self.pageWidth, horizontalInset: self.pageInset)
        instantPageV2CenterShrunkCollages(in: &items, contentWidth: drawnInFullWidth ? self.pageWidth : width, isPage: isPage)
        return (width, items)
    }

    private func mediaFrames(_ items: [InstantPageV2LaidOutItem]) -> [CGRect] {
        return items.compactMap { item -> CGRect? in
            if case let .mediaImage(image) = item {
                return image.frame
            }
            return nil
        }
    }

    private var tallCollageSizes: [CGSize] {
        return [self.portrait, self.landscape, self.landscape]
    }

    // The reported layout: a one-line post above a collage shrunk to the limit. Centred before the page shrank to it, the
    // collage sat about 139pt from the bubble's left edge and 14pt from its right. Now the page is exactly as wide as the
    // collage, which stays at the leading edge with its right-edge bleed, as a chat album fills its bubble.
    func testAShrunkCollageThatIsThePagesWidestItemFillsThePage() {
        let collage = self.collage(self.tallCollageSizes, y: 30.0, maxMediaHeight: 440.0)
        XCTAssertTrue(collage.shrunk)
        let laidOut = self.finish([self.line(width: 200.0)] + collage.items)

        XCTAssertEqual(laidOut.width, ceil(collage.size.width))
        // Nothing moved, and the right-edge cells still bleed past the page's edge for the bubble's rounded clip.
        XCTAssertEqual(self.mediaFrames(laidOut.items), self.mediaFrames(collage.items))
        // (The mosaic engine rounds its size, so its cells' edge may sit up to half a point from it.)
        let frames = self.mediaFrames(laidOut.items)
        XCTAssertEqual(frames.map(\.minX).min(), 0.0)
        XCTAssertEqual(frames.map(\.maxX).max() ?? 0.0, collage.size.width + instantPageV2MediaEdgeBleed, accuracy: 0.5)
    }

    // Text wider than the collage: the collage is centred in the page that text leaves, with equal margins, all its cells
    // moved by one distance, and it gives back the bleed it no longer needs.
    func testAShrunkCollageInAWiderPageIsCentredInIt() {
        let collage = self.collage(self.tallCollageSizes, y: 30.0, maxMediaHeight: 440.0)
        XCTAssertTrue(collage.shrunk)
        let pageWidth = min(self.pageWidth, ceil(collage.size.width) + 60.0)
        let laidOut = self.finish([self.line(width: pageWidth - self.pageInset * 2.0)] + collage.items)
        XCTAssertEqual(laidOut.width, pageWidth)

        let before = self.mediaFrames(collage.items)
        let after = self.mediaFrames(laidOut.items)
        let shifts = zip(before, after).map { $1.minX - $0.minX }
        XCTAssertEqual((shifts.max() ?? 0.0) - (shifts.min() ?? 0.0), 0.0, accuracy: 0.001)
        let left = after.map(\.minX).min() ?? 0.0
        let right = laidOut.width - (after.map(\.maxX).max() ?? 0.0)
        XCTAssertGreaterThan(left, 0.0)
        XCTAssertEqual(left, right, accuracy: 1.0)
        XCTAssertEqual((after.map(\.maxX).max() ?? 0.0) - left, collage.size.width, accuracy: 0.01)
    }

    // A details body is drawn in its block's full width whatever its content shrank to: the collage is centred in that,
    // and gives the bleed back.
    func testAShrunkCollageInsideADetailsBodyIsCentredInTheBlock() {
        let collage = self.collage(self.tallCollageSizes, y: 30.0, maxMediaHeight: 440.0)
        let laidOut = self.finish([self.line(width: 200.0)] + collage.items, isPage: false, drawnInFullWidth: true)

        let after = self.mediaFrames(laidOut.items)
        let left = after.map(\.minX).min() ?? 0.0
        XCTAssertEqual(left, floor((self.pageWidth - collage.size.width) / 2.0))
        XCTAssertEqual((after.map(\.maxX).max() ?? 0.0) - left, collage.size.width, accuracy: 0.01)
    }

    // A table cell's edge is not the bubble's either: a collage that fills the cell stays at its leading edge (the table
    // places the cell's content) without the bleed.
    func testAShrunkCollageFillingATableCellGivesTheBleedBack() {
        let collage = self.collage(self.tallCollageSizes, y: 30.0, maxMediaHeight: 440.0)
        let laidOut = self.finish([self.line(width: 200.0)] + collage.items, isPage: false)

        let after = self.mediaFrames(laidOut.items)
        XCTAssertEqual(after.map(\.minX).min(), 0.0)
        XCTAssertEqual(after.map(\.maxX).max() ?? 0.0, collage.size.width, accuracy: 0.01)
    }

    // A line as wide as the page: the collage is centred in the whole page.
    func testAShrunkCollageInAFullWidthPageIsCentredInIt() {
        let collage = self.collage(self.tallCollageSizes, y: 30.0, maxMediaHeight: 440.0)
        let laidOut = self.finish([self.line(width: self.pageWidth - self.pageInset * 2.0)] + collage.items)
        XCTAssertEqual(laidOut.width, self.pageWidth)

        let after = self.mediaFrames(laidOut.items)
        XCTAssertEqual(after.map(\.minX).min(), floor((self.pageWidth - collage.size.width) / 2.0))
    }

    // Without a limit (every phone, Instant View) a collage is master's: full width, no marker, nothing moved.
    func testACollageWithoutALimitIsUntouched() {
        let collage = self.collage(self.tallCollageSizes, y: 30.0, maxMediaHeight: nil)
        XCTAssertFalse(collage.shrunk)
        let laidOut = self.finish([self.line(width: 200.0)] + collage.items)

        XCTAssertEqual(laidOut.width, self.pageWidth)
        XCTAssertEqual(self.mediaFrames(laidOut.items), self.mediaFrames(collage.items))
        let frames = self.mediaFrames(laidOut.items)
        XCTAssertEqual(frames.map(\.minX).min(), 0.0)
        XCTAssertEqual(frames.map(\.maxX).max() ?? 0.0, collage.size.width + instantPageV2MediaEdgeBleed, accuracy: 0.5)
    }
}
