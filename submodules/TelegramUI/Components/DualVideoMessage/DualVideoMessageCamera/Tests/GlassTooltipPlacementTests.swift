import XCTest
import UIKit
@testable import DualVideoMessageCamera

/// Where a hint goes (its parent places it: the view lays out its words and glass in the bounds it is given). The numbers
/// are what the view's own `layout(arrowTip:leftEdge:within:)` / `layout(pointingRightAt:)` set before the placement moved
/// to its parent, captured from that code (bounds, anchor point, position), so the move is pixel-identical; compared exactly.
@available(iOS 17.0, *)
@MainActor
final class GlassTooltipPlacementTests: XCTestCase {
    private struct Golden {
        let name: String
        let content: GlassTooltipView.Content
        /// The capsule as measured (fixed by the fonts), without the tail.
        let measured: CGSize
        /// tip, leftEdge, within, then bounds size, anchor point, position.
        let below: [(label: String, tip: CGPoint, leftEdge: CGFloat?, within: CGFloat, size: CGSize, anchor: CGPoint, position: CGPoint)]
        let right: (size: CGSize, anchor: CGPoint, position: CGPoint)
    }

    private static let rightTip = CGPoint(x: 330.0, y: 410.5)

    private static let goldens: [Golden] = [
        Golden(name: "text", content: .text("Switch to **Dual** camera", badge: nil), measured: CGSize(width: 186.0, height: 40.0), below: [
            ("centred", CGPoint(x: 200.0, y: 300.0), nil, 390.0, CGSize(width: 186.0, height: 48.0), CGPoint(x: 0.5, y: 1.0), CGPoint(x: 200.0, y: 300.0)),
            ("leftTail", CGPoint(x: 10.0, y: 300.0), nil, 390.0, CGSize(width: 186.0, height: 48.0), CGPoint(x: 0.16129032258064516, y: 1.0), CGPoint(x: 46.0, y: 300.0)),
            ("rightEdge", CGPoint(x: 385.0, y: 300.0), nil, 390.0, CGSize(width: 186.0, height: 48.0), CGPoint(x: 0.8387096774193549, y: 1.0), CGPoint(x: 344.0, y: 300.0)),
            ("leftEdgeGiven", CGPoint(x: 30.0, y: 250.0), 20.0, 390.0, CGSize(width: 186.0, height: 48.0), CGPoint(x: 0.16129032258064516, y: 1.0), CGPoint(x: 50.0, y: 250.0)),
            ("leftEdgeFar", CGPoint(x: 300.0, y: 250.0), 20.0, 390.0, CGSize(width: 186.0, height: 48.0), CGPoint(x: 0.8387096774193549, y: 1.0), CGPoint(x: 300.0, y: 250.0)),
            ("narrow", CGPoint(x: 100.0, y: 300.0), nil, 120.0, CGSize(width: 186.0, height: 48.0), CGPoint(x: 0.45161290322580644, y: 1.0), CGPoint(x: 100.0, y: 300.0)),
        ], right: (CGSize(width: 194.0, height: 40.0), CGPoint(x: 1.0, y: 0.5), CGPoint(x: 330.0, y: 410.5))),
        Golden(name: "badge", content: .text("Dual camera mode", badge: "NEW"), measured: CGSize(width: 204.0, height: 40.0), below: [
            ("centred", CGPoint(x: 200.0, y: 300.0), nil, 390.0, CGSize(width: 204.0, height: 48.0), CGPoint(x: 0.5, y: 1.0), CGPoint(x: 200.0, y: 300.0)),
            ("leftTail", CGPoint(x: 10.0, y: 300.0), nil, 390.0, CGSize(width: 204.0, height: 48.0), CGPoint(x: 0.14705882352941177, y: 1.0), CGPoint(x: 46.0, y: 300.0)),
            ("rightEdge", CGPoint(x: 385.0, y: 300.0), nil, 390.0, CGSize(width: 204.0, height: 48.0), CGPoint(x: 0.8529411764705882, y: 1.0), CGPoint(x: 344.0, y: 300.0)),
            ("leftEdgeGiven", CGPoint(x: 30.0, y: 250.0), 20.0, 390.0, CGSize(width: 204.0, height: 48.0), CGPoint(x: 0.14705882352941177, y: 1.0), CGPoint(x: 50.0, y: 250.0)),
            ("leftEdgeFar", CGPoint(x: 300.0, y: 250.0), 20.0, 390.0, CGSize(width: 204.0, height: 48.0), CGPoint(x: 0.8529411764705882, y: 1.0), CGPoint(x: 300.0, y: 250.0)),
            ("narrow", CGPoint(x: 100.0, y: 300.0), nil, 120.0, CGSize(width: 204.0, height: 48.0), CGPoint(x: 0.4117647058823529, y: 1.0), CGPoint(x: 100.0, y: 300.0)),
        ], right: (CGSize(width: 212.0, height: 40.0), CGPoint(x: 1.0, y: 0.5), CGPoint(x: 330.0, y: 410.5))),
        // (The bar of signs: its numbers are its layout's, worked out by hand — five cells of 40 pt, 12 pt round them, 10 pt
        // over the 15 pt title and 2 under it, 8 pt under the cells.)
        Golden(name: "picker", content: .picker(title: "Show a sign", signs: ["A", "B", "C", "D", "E"]), measured: CGSize(width: 224.0, height: 75.0), below: [
            ("centred", CGPoint(x: 200.0, y: 300.0), nil, 390.0, CGSize(width: 224.0, height: 83.0), CGPoint(x: 0.5, y: 1.0), CGPoint(x: 200.0, y: 300.0)),
            ("leftTail", CGPoint(x: 10.0, y: 300.0), nil, 390.0, CGSize(width: 224.0, height: 83.0), CGPoint(x: 47.5 / 224.0, y: 1.0), CGPoint(x: 63.5, y: 300.0)),
            ("rightEdge", CGPoint(x: 385.0, y: 300.0), nil, 390.0, CGSize(width: 224.0, height: 83.0), CGPoint(x: 176.5 / 224.0, y: 1.0), CGPoint(x: 326.5, y: 300.0)),
        ], right: (CGSize(width: 232.0, height: 75.0), CGPoint(x: 1.0, y: 0.5), CGPoint(x: 330.0, y: 410.5))),
    ]

    // (The widths pin the system font's metrics on this runtime: a runtime or font change moves them and every golden row; re-capture then from the old placement formula.)
    func testMeasuredCapsules() {
        for golden in Self.goldens {
            XCTAssertEqual(GlassTooltipView(content: golden.content).measure(), golden.measured, golden.name)
        }
    }

    /// The bar of signs fits the width it is given: nine cells as big as that allows, 40 pt at most.
    func testPickerFitsItsWidth() {
        let signs = ["1", "2", "3", "4", "5", "6", "7", "8", "9"]
        for (available, cell) in [(CGFloat(500.0), CGFloat(40.0)), (370.0, 38.0), (343.0, 35.0)] {
            let view = GlassTooltipView(content: .picker(title: "Show a sign", signs: signs))
            let size = view.measure(availableWidth: available)
            XCTAssertEqual(size.width, 9.0 * cell + 24.0, "\(available)")
            XCTAssertLessThanOrEqual(size.width, available)
        }
    }

    /// A long title (a translation) goes onto a second line, not past the screen.
    func testLongPickerTitleTakesASecondLine() {
        let signs = ["1", "2", "3", "4", "5", "6", "7", "8", "9"]
        let short = GlassTooltipView(content: .picker(title: "Show a sign", signs: signs)).measure(availableWidth: 343.0)
        let long = GlassTooltipView(content: .picker(title: "Show a sign to the front or the back camera of your phone — or tap one of them here", signs: signs)).measure(availableWidth: 343.0)
        XCTAssertLessThanOrEqual(long.width, 343.0)
        XCTAssertGreaterThan(long.height, short.height + 10.0)
    }

    /// The tail clamp (a tip near either end), the left edge given, and the 16 pt inset of a narrow `within`: the static
    /// placement, as the parent applies it, is what the view set itself.
    func testPlacementBelowIsWhatTheViewSetItself() {
        for golden in Self.goldens {
            for row in golden.below {
                let view = GlassTooltipView(content: golden.content)
                let placement = GlassTooltipView.placement(content: view.measure(), arrowTip: row.tip, leftEdge: row.leftEdge, within: row.within)
                DualVideoMessageCameraController.apply(placement, to: view)
                let label = "\(golden.name) \(row.label)"
                XCTAssertEqual(view.bounds, CGRect(origin: .zero, size: row.size), label)
                XCTAssertEqual(view.layer.anchorPoint, row.anchor, label)
                XCTAssertEqual(view.layer.position, row.position, label)
            }
        }
    }

    func testPlacementPointingRightIsWhatTheViewSetItself() {
        for golden in Self.goldens {
            let view = GlassTooltipView(content: golden.content)
            let placement = GlassTooltipView.placement(content: view.measure(), pointingRightAt: Self.rightTip)
            DualVideoMessageCameraController.apply(placement, to: view)
            XCTAssertEqual(view.bounds, CGRect(origin: .zero, size: golden.right.size), golden.name)
            XCTAssertEqual(view.layer.anchorPoint, golden.right.anchor, golden.name)
            XCTAssertEqual(view.layer.position, golden.right.position, golden.name)
        }
    }

    /// The view does not move itself: measuring and laying out its words and glass leave its bounds and position alone.
    func testTheViewSetsNoFrameOfItsOwn() {
        let view = GlassTooltipView(content: .text("Switch to **Dual** camera", badge: nil))
        // What the parent set, before the view measures or lays out anything.
        let bounds = CGRect(x: 0.0, y: 0.0, width: 186.0, height: 48.0)
        let anchor = CGPoint(x: 0.25, y: 1.0)
        let position = CGPoint(x: 120.0, y: 200.0)
        view.bounds = bounds
        view.layer.anchorPoint = anchor
        view.layer.position = position
        let center = view.center
        _ = view.measure()
        XCTAssertEqual(view.bounds, bounds, "measure() set the bounds")
        XCTAssertEqual(view.center, center, "measure() moved the view")
        XCTAssertEqual(view.layer.position, position, "measure() moved the view")
        XCTAssertEqual(view.layer.anchorPoint, anchor, "measure() set the anchor point")
        view.update(shape: .tailBelow(tailX: 46.5))
        XCTAssertEqual(view.bounds, bounds, "update(shape:) set the bounds")
        XCTAssertEqual(view.center, center, "update(shape:) moved the view")
        XCTAssertEqual(view.layer.position, position, "update(shape:) moved the view")
        XCTAssertEqual(view.layer.anchorPoint, anchor, "update(shape:) set the anchor point")
    }
}
