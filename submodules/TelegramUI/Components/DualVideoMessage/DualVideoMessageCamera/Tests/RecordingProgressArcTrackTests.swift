import UIKit
import XCTest
import DualRoundVideoModel
@testable import DualVideoMessageCamera

/// The progress arc fills 30 times a second while its track (where the bar lies) stays as it is: the track's path is
/// built again only when the arc moves, turns, grows or follows another outline.
@available(iOS 17.0, *)
final class RecordingProgressArcTrackTests: XCTestCase {
    private let arc = RecordingProgressArcView.Arc(center: CGPoint(x: 187.5, y: 300.0), radius: 170.0, start: 1.9, trackSweep: 0.7, fillSweep: 0.2, lineWidth: 4.0, shape: DualRoundVideoShape.heart.profile, circleRadius: 150.0)

    func testFillingKeepsTheTrack() {
        var filled = self.arc
        filled.fillSweep = 0.45
        XCTAssertTrue(filled.hasTrack(of: self.arc))
    }

    func testAnythingElseIsAnotherTrack() {
        let changes: [(inout RecordingProgressArcView.Arc) -> Void] = [
            { $0.center.x += 0.5 },
            { $0.center.y -= 0.5 },
            { $0.radius += 0.5 },
            { $0.start += 0.01 },
            { $0.trackSweep += 0.01 },
            { $0.lineWidth = 3.0 },
            { $0.shape = DualRoundVideoShape.hexagon.profile },
            { $0.circleRadius += 0.5 }
        ]
        for (index, change) in changes.enumerated() {
            var other = self.arc
            change(&other)
            XCTAssertFalse(other.hasTrack(of: self.arc), "change \(index)")
        }
    }

    /// A tick or a move puts the arc where it is at once, inside an animation or not (the lock's spring lays the arc
    /// out): its layers have no implicit animation for what a tick changes, so it opens no transaction of its own (one
    /// opened first in a pass commits apart from the run loop's: a message of its own to the render server 30 times a
    /// second).
    @MainActor
    func testATickIsNotAnimated() {
        let view = RecordingProgressArcView(frame: CGRect(x: 0.0, y: 0.0, width: 375.0, height: 600.0))
        view.setArc(self.arc)
        view.reveal()
        let shapes = (view.layer.sublayers ?? []).compactMap { $0 as? CAShapeLayer } + [view.layer.mask].compactMap { $0 as? CAShapeLayer }
        XCTAssertEqual(shapes.count, 3)
        for layer in shapes {
            for key in ["path", "hidden", "lineWidth"] {
                XCTAssertTrue(layerChangesAtOnce(layer, forKey: key), "\(key) of \(layer)")
                UIView.animate(withDuration: 0.3) {
                    XCTAssertTrue(layerChangesAtOnce(layer, forKey: key), "\(key) of \(layer), in an animation")
                }
            }
        }
    }
}
