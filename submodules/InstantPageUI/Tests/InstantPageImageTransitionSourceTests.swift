import XCTest
import UIKit
@testable import InstantPageUI

/// The gallery source of a fitted (letterboxed) media: a carousel page, or a single tall media.
///
/// Every gallery item animates from the bounds of the node it is handed (`node.0.view.bounds`) and flies a snapshot of
/// it. Handing it the whole image node of a fitted media makes the zoom start at the cell's aspect ratio with the
/// `.blurBackground` side strips in the snapshot, which fade out partway through, leaving the media at its own aspect
/// ratio: a jump. The source is the rect the media itself occupies, and the snapshot is clipped to it.
final class InstantPageImageTransitionSourceTests: XCTestCase {
    func testPillarboxedMediaIsTheCentredFittedRect() {
        // A 4:5 portrait page in a 300 x 450 carousel cell: fitted 300 x 375, letterboxed top and bottom.
        let boundingSize = CGSize(width: 300.0, height: 450.0)
        XCTAssertEqual(
            InstantPageImageNode.fittedMediaRect(fit: true, imageSize: CGSize(width: 300.0, height: 375.0), boundingSize: boundingSize),
            CGRect(x: 0.0, y: 37.5, width: 300.0, height: 375.0)
        )

        // A tall portrait in a wide cell: strips on the left and right.
        let wideSize = CGSize(width: 300.0, height: 300.0)
        XCTAssertEqual(
            InstantPageImageNode.fittedMediaRect(fit: true, imageSize: CGSize(width: 150.0, height: 300.0), boundingSize: wideSize),
            CGRect(x: 75.0, y: 0.0, width: 150.0, height: 300.0)
        )
    }

    func testMediaThatFillsItsCellKeepsTheWholeNode() {
        let boundingSize = CGSize(width: 300.0, height: 200.0)
        // Aspect-fill (`fit` off): the drawn image overflows the cell, which crops it; the cell is the source.
        XCTAssertNil(InstantPageImageNode.fittedMediaRect(fit: false, imageSize: CGSize(width: 400.0, height: 200.0), boundingSize: boundingSize))
        // An exact fit, and one off by less than a point, which `.blurBackground` draws edge to edge.
        XCTAssertNil(InstantPageImageNode.fittedMediaRect(fit: true, imageSize: boundingSize, boundingSize: boundingSize))
        XCTAssertNil(InstantPageImageNode.fittedMediaRect(fit: true, imageSize: CGSize(width: 300.0, height: 199.4), boundingSize: boundingSize))
        // A full-width single media: its frame bleeds 4pt past the bubble's trailing edge, so the media fitted into it
        // (floored) leaves up to 5pt of fill. It keeps the whole-node transition, as before.
        XCTAssertNil(InstantPageImageNode.fittedMediaRect(fit: true, imageSize: CGSize(width: 389.0, height: 260.0), boundingSize: CGSize(width: 394.0, height: 260.0)))
        // Wider strips than that are a letterbox: the media's own rect.
        XCTAssertEqual(
            InstantPageImageNode.fittedMediaRect(fit: true, imageSize: CGSize(width: 384.0, height: 260.0), boundingSize: CGSize(width: 394.0, height: 260.0)),
            CGRect(x: 5.0, y: 0.0, width: 384.0, height: 260.0)
        )
    }

    func testSnapshotIsClippedToTheMedia() {
        let snapshot = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 300.0))
        let rect = CGRect(x: 75.0, y: 0.0, width: 150.0, height: 300.0)

        let clipped = InstantPageImageNode.clipTransitionSnapshot(snapshot, to: rect)

        XCTAssertTrue(clipped.clipsToBounds, "the blurred strips outside the media must not show")
        XCTAssertEqual(clipped.bounds.size, rect.size)
        XCTAssertTrue(snapshot.superview === clipped)
        // The snapshot keeps its size and is shifted so that the media's rect lands on the clip.
        XCTAssertEqual(snapshot.frame, CGRect(x: -75.0, y: 0.0, width: 300.0, height: 300.0))
    }

    /// The fill fades out as the gallery takes the media and back in as it returns it; the mask that fades it covers
    /// the strips and leaves the media's own rect alone.
    func testFillMaskCoversTheStripsOnly() {
        let bounds = CGRect(x: 0.0, y: 0.0, width: 300.0, height: 300.0)
        let mediaRect = CGRect(x: 75.0, y: 0.0, width: 150.0, height: 300.0)

        let mask = InstantPageImageNode.fittedMediaFillMask(bounds: bounds, mediaRect: mediaRect)

        XCTAssertEqual(mask.frame, bounds)
        guard let path = mask.path else {
            return XCTFail("no path")
        }
        XCTAssertTrue(path.contains(CGPoint(x: 20.0, y: 150.0), using: .evenOdd))
        XCTAssertTrue(path.contains(CGPoint(x: 280.0, y: 150.0), using: .evenOdd))
        XCTAssertFalse(path.contains(CGPoint(x: 150.0, y: 150.0), using: .evenOdd))
        XCTAssertEqual(mask.fillRule, .evenOdd)
    }
}
