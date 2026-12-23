import XCTest
import CoreGraphics
@testable import GalleryUI

/// The gallery's title (the author and date pill, and the album title's tag under it) reports the size it takes, so its
/// host centres it: the navigation bar offers a title view the room between its back button and the bar's edge, which is
/// lopsided, and centres the size the view reports. A view claiming that whole room sat in it, 27 pt right of the
/// screen's centre on a 402 pt iPhone (the avatar gallery, the user's report of 2026-11-20).
final class GalleryTitleLayoutTests: XCTestCase {
    // The room an iPhone's bar offers beside a back button: from 70 (16 + 44 + 10) to 386 (16 from the edge).
    private let barRoom = CGSize(width: 316.0, height: 44.0)

    func testTheTitleIsAsWideAsItsPillNotTheRoomItIsOffered() {
        let layout = GalleryTitleLayout(availableSize: self.barRoom, pillSize: CGSize(width: 178.0, height: 44.0), tagSize: nil)
        XCTAssertEqual(layout.size, CGSize(width: 178.0, height: 44.0))
        XCTAssertEqual(layout.pillFrame, CGRect(x: 0.0, y: 0.0, width: 178.0, height: 44.0))
    }

    // The tag sits under the pill on the same axis; a tag wider than the pill widens the title, the pill centred over it.
    func testATagWiderThanThePillWidensTheTitleOnTheSameAxis() {
        let layout = GalleryTitleLayout(availableSize: self.barRoom, pillSize: CGSize(width: 178.0, height: 44.0), tagSize: CGSize(width: 210.0, height: 24.0))
        XCTAssertEqual(layout.size.width, 210.0)
        XCTAssertEqual(layout.pillFrame.midX, layout.size.width / 2.0, accuracy: 0.5)
        XCTAssertEqual(layout.tagFrame.midX, layout.size.width / 2.0, accuracy: 0.5)
        // Below the title's bounds, as before.
        XCTAssertEqual(layout.tagFrame.minY, self.barRoom.height + 2.0)
    }

    func testANarrowTagLeavesThePillsWidth() {
        let layout = GalleryTitleLayout(availableSize: self.barRoom, pillSize: CGSize(width: 240.0, height: 44.0), tagSize: CGSize(width: 90.0, height: 24.0))
        XCTAssertEqual(layout.size.width, 240.0)
        XCTAssertEqual(layout.tagFrame.midX, 120.0, accuracy: 0.5)
    }

    // Placed by the gallery itself (the media gallery): the reported size, centred in its band.
    func testAHostedTitleIsCentredInItsBand() {
        let band = CGRect(x: 68.0, y: 58.0, width: 266.0, height: 41.0)
        let frame = galleryHostedTitleFrame(band: band, titleSize: CGSize(width: 178.0, height: 41.0))
        XCTAssertEqual(frame.midX, band.midX, accuracy: 0.5)
        XCTAssertEqual(frame.minY, band.minY)
        XCTAssertEqual(frame.size, CGSize(width: 178.0, height: 41.0))
    }
}
