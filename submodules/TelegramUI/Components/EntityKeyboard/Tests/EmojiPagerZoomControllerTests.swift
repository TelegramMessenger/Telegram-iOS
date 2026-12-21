import XCTest
import UIKit
import QuartzCore
import GridPinchZoom
@testable import EntityKeyboard

/// A host over plain layers: a grid of 40 square cells filling a 400 pt wide row, `columns` per row, keyed by index.
private final class FakeZoomHost: EmojiPagerZoomHost {
    static let keyCount = 40

    let viewportSize = CGSize(width: 400.0, height: 120.0)
    private(set) var restingPass: EmojiPagerGridPass
    private var columnsByPass: [ObjectIdentifier: Int] = [:]
    /// The scroll view's model offset; `presentedOffset` stands for an offset in flight (a fling or a bounce).
    var offset: CGFloat = 0.0
    var presentedOffset: CGFloat?
    private(set) var livePasses: [EmojiPagerGridPass] = []
    private(set) var madePixelSizes: [CGFloat] = []
    private(set) var adoptedColumns: [Int] = []
    private(set) var isSuspended = false
    private(set) var suspendCalls: [Bool] = []
    /// Each layout of the resting pass: whether interaction was suspended then, and the pixel size it was laid out
    /// at. The host's item-layer swap (a level's own pixel size) runs only in a layout with interaction resumed.
    private(set) var restingLayouts: [(isSuspended: Bool, itemPixelSize: CGFloat?)] = []
    let ladder = MediaPanelZoomLadder(columns: [5, 8, 12], stockIndex: 1)

    init(columns: Int) {
        let pass = FakeZoomHost.makePlainPass()
        self.restingPass = pass
        self.columnsByPass[ObjectIdentifier(pass)] = columns
        self.livePasses = [pass]
    }

    private static func makePlainPass() -> EmojiPagerGridPass {
        let view = UIView()
        return EmojiPagerGridPass(containerLayer: view.layer, containerView: view, tintContainerLayer: CALayer(), placeholdersContainerView: UIView())
    }

    func cellFrame(index: Int, columns: Int) -> CGRect {
        let side = self.viewportSize.width / CGFloat(columns)
        return CGRect(x: CGFloat(index % columns) * side, y: CGFloat(index / columns) * side, width: side, height: side)
    }

    var itemCount: Int {
        return FakeZoomHost.keyCount
    }
    var isSearch: Bool {
        return false
    }
    var isContentAnimating: Bool {
        return false
    }
    var isVoiceOverRunning: Bool {
        return false
    }
    var zoomFade: GridZoomFade {
        return .window(lower: 0.45, upper: 0.55)
    }
    var zoomViewport: CGRect {
        return CGRect(origin: CGPoint(), size: self.viewportSize)
    }
    var restingContentOffset: CGFloat {
        return self.offset
    }

    func zoomLocation(of recognizer: UIGestureRecognizer) -> CGPoint {
        return CGPoint()
    }

    func haltScrollMotion() {
        if let presentedOffset = self.presentedOffset {
            self.offset = presentedOffset
            self.presentedOffset = nil
        }
    }

    func columns(of pass: EmojiPagerGridPass) -> Int {
        return self.columnsByPass[ObjectIdentifier(pass)] ?? 0
    }

    func contentHeight(of pass: EmojiPagerGridPass) -> CGFloat {
        let columns = self.columns(of: pass)
        let rows = (FakeZoomHost.keyCount + columns - 1) / columns
        return CGFloat(rows) * self.viewportSize.width / CGFloat(columns)
    }

    /// Like the panel: the sparsest level plays at a bigger size than the others.
    func playbackItemSize(of pass: EmojiPagerGridPass) -> CGFloat {
        if let itemPixelSize = pass.itemPixelSize {
            return itemPixelSize
        }
        return self.columns(of: pass) <= 5 ? 80.0 : 48.0
    }

    func makePass(columns: Int, itemPixelSize: CGFloat) -> EmojiPagerGridPass {
        let pass = FakeZoomHost.makePlainPass()
        pass.itemPixelSize = itemPixelSize
        self.columnsByPass[ObjectIdentifier(pass)] = columns
        self.madePixelSizes.append(itemPixelSize)
        self.livePasses.append(pass)
        return pass
    }

    func layoutPass(_ pass: EmojiPagerGridPass, contentOffset: CGFloat, boundRect: CGRect?) {
        pass.zoomBoundRect = boundRect
        if pass === self.restingPass {
            self.restingLayouts.append((self.isSuspended, pass.itemPixelSize))
        }
    }

    func anchor(at point: CGPoint, in pass: EmojiPagerGridPass) -> GridZoomAnchor? {
        let columns = self.columns(of: pass)
        let contentPoint = CGPoint(x: point.x, y: point.y + self.offset)
        for index in 0 ..< FakeZoomHost.keyCount {
            let frame = self.cellFrame(index: index, columns: columns)
            if frame.contains(contentPoint) {
                return GridZoomAnchor(key: AnyHashable(index), pointInView: point, relativePosition: GridZoomMath.relativePosition(of: contentPoint, in: frame))
            }
        }
        return nil
    }

    func frame(of key: AnyHashable, in pass: EmojiPagerGridPass) -> CGRect? {
        guard let index = key.base as? Int else {
            return nil
        }
        return self.cellFrame(index: index, columns: self.columns(of: pass))
    }

    func adopt(_ pass: EmojiPagerGridPass, contentOffset: CGFloat) {
        if pass !== self.restingPass {
            let previous = self.restingPass
            self.livePasses.removeAll(where: { $0 === previous })
            self.restingPass = pass
        }
        pass.zoomBoundRect = nil
        self.offset = contentOffset
        self.adoptedColumns.append(self.columns(of: pass))
    }

    func discard(_ pass: EmojiPagerGridPass) {
        self.livePasses.removeAll(where: { $0 === pass })
    }

    func setInteractionSuspended(_ suspended: Bool) {
        self.isSuspended = suspended
        self.suspendCalls.append(suspended)
    }
}

final class EmojiPagerZoomControllerTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        return UserDefaults(suiteName: "EmojiPagerZoomControllerTests." + UUID().uuidString)!
    }

    private func assertIdentity(_ layer: CALayer, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform), "transform", file: file, line: line)
        XCTAssertTrue(CATransform3DIsIdentity(layer.sublayerTransform), "sublayerTransform", file: file, line: line)
        XCTAssertEqual(layer.opacity, 1.0, "opacity", file: file, line: line)
    }

    func testPinchOutBuildsSparserPassAndLands() {
        let host = FakeZoomHost(columns: 8)
        let defaults = self.makeDefaults()
        let controller = EmojiPagerZoomController(host: host, kind: .emoji, defaults: defaults)
        let center = CGPoint(x: 125.0, y: 75.0)

        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        XCTAssertTrue(controller.isZooming)
        XCTAssertTrue(host.isSuspended)
        controller._testPinch(.changed, center: center, scale: 1.6, velocity: 0.0)
        XCTAssertEqual(host.livePasses.count, 2)
        controller._testPinch(.ended, center: center, scale: 1.6, velocity: 0.0)
        controller._testFinishAnimations()

        XCTAssertFalse(controller.isZooming)
        XCTAssertEqual(host.columns(of: host.restingPass), 5)
        XCTAssertEqual(host.adoptedColumns.last, 5)
        XCTAssertEqual(host.livePasses.count, 1)
        // Item 10 is under the fingers at the start (row 1, column 2 of 8); after the zoom its centre is at the
        // fingers' height (its column changes with the row length).
        let frame = host.cellFrame(index: 10, columns: 5)
        XCTAssertEqual(frame.midY - host.offset, center.y, accuracy: 1.0)
        self.assertIdentity(host.restingPass.containerLayer)
        self.assertIdentity(host.restingPass.tintContainerLayer)
        XCTAssertFalse(host.isSuspended)
        XCTAssertEqual(MediaPanelZoomLevels.savedStep(kind: .emoji, defaults: defaults), -1)
    }

    func testCancelRestoresStartOffset() {
        let host = FakeZoomHost(columns: 8)
        host.offset = 30.0
        let defaults = self.makeDefaults()
        let controller = EmojiPagerZoomController(host: host, kind: .emoji, defaults: defaults)
        let resting = host.restingPass
        let center = CGPoint(x: 100.0, y: 60.0)

        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        // 8 -> 5 is a scale of 1.6; 1.45 is past half way (progress about 0.8).
        controller._testPinch(.changed, center: center, scale: 1.45, velocity: 0.0)
        XCTAssertEqual(host.livePasses.count, 2)
        XCTAssertGreaterThan(controller.pinchProgress ?? 0.0, 0.5)
        // A cancel returns to the start level whatever the progress (spec 3); only `.ended` settles by progress.
        controller._testPinch(.cancelled, center: center, scale: 1.45, velocity: 0.0)
        controller._testFinishAnimations()

        XCTAssertFalse(controller.isZooming)
        XCTAssertTrue(host.restingPass === resting)
        XCTAssertTrue(host.adoptedColumns.isEmpty)
        XCTAssertEqual(host.columns(of: host.restingPass), 8)
        XCTAssertEqual(host.offset, 30.0, accuracy: 1e-9)
        XCTAssertEqual(host.livePasses.count, 1)
        self.assertIdentity(resting.containerLayer)
        XCTAssertNil(resting.zoomBoundRect)
        XCTAssertFalse(host.isSuspended)
        XCTAssertEqual(MediaPanelZoomLevels.savedStep(kind: .emoji, defaults: defaults), 0)
    }

    func testBeginWhileDeceleratingAnchorsAtPresentedOffset() {
        let host = FakeZoomHost(columns: 8)
        host.offset = 100.0
        host.presentedOffset = 40.0
        let controller = EmojiPagerZoomController(host: host, kind: .emoji, defaults: self.makeDefaults())
        let center = CGPoint(x: 125.0, y: 60.0)

        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        XCTAssertEqual(host.offset, 40.0, accuracy: 1e-9)
        // At offset 40 the fingers are over content y 100: row 2, column 2 of 8, item 18 (at the stale 100 it would be
        // row 3, item 26).
        XCTAssertEqual(controller.pinchAnchor?.key, AnyHashable(18))
        controller._testPinch(.changed, center: center, scale: 1.2, velocity: 0.0)
        controller._testPinch(.cancelled, center: center, scale: 1.2, velocity: 0.0)
        controller._testFinishAnimations()

        XCTAssertFalse(controller.isZooming)
        XCTAssertEqual(host.offset, 40.0, accuracy: 1e-9)
        XCTAssertEqual(host.columns(of: host.restingPass), 8)
    }

    func testContentChangeFinishesZoom() {
        let host = FakeZoomHost(columns: 8)
        let controller = EmojiPagerZoomController(host: host, kind: .emoji, defaults: self.makeDefaults())
        let center = CGPoint(x: 125.0, y: 60.0)

        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        controller._testPinch(.changed, center: center, scale: 1.3, velocity: 0.0)
        // Past the last level: the rubber band is on.
        controller._testPinch(.changed, center: center, scale: 3.0, velocity: 0.0)
        XCTAssertEqual(host.livePasses.count, 2)
        XCTAssertFalse(CATransform3DIsIdentity(host.restingPass.containerLayer.sublayerTransform))

        controller.finish()

        XCTAssertFalse(controller.isZooming)
        XCTAssertEqual(host.livePasses.count, 1)
        XCTAssertTrue(host.livePasses.first === host.restingPass)
        self.assertIdentity(host.restingPass.containerLayer)
        self.assertIdentity(host.restingPass.tintContainerLayer)
        XCTAssertFalse(host.isSuspended)
        XCTAssertEqual(host.suspendCalls, [true, false])
        XCTAssertNil(host.restingPass.itemPixelSize)
        XCTAssertNil(host.restingPass.zoomBoundRect)

        // The rest of the gesture is ignored.
        controller._testPinch(.changed, center: center, scale: 0.5, velocity: 0.0)
        controller._testPinch(.ended, center: center, scale: 0.5, velocity: 0.0)
        XCTAssertFalse(controller.isZooming)
        XCTAssertEqual(host.livePasses.count, 1)
    }

    func testLandingRelaysOutRestingPassWithInteractionResumed() {
        let host = FakeZoomHost(columns: 8)
        let controller = EmojiPagerZoomController(host: host, kind: .emoji, defaults: self.makeDefaults())
        let center = CGPoint(x: 125.0, y: 75.0)

        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        controller._testPinch(.changed, center: center, scale: 1.6, velocity: 0.0)
        controller._testPinch(.ended, center: center, scale: 1.6, velocity: 0.0)
        controller._testFinishAnimations()

        // The landed pass is laid out once more at its own pixel size with interaction resumed: the layout that
        // starts the item-layer swaps, with no scroll needed.
        XCTAssertFalse(host.isSuspended)
        guard let last = host.restingLayouts.last else {
            return XCTFail("no layout of the resting pass")
        }
        XCTAssertFalse(last.isSuspended)
        XCTAssertNil(last.itemPixelSize)
    }

    func testFinishAfterInterruptLandsOnNearerLevel() {
        let host = FakeZoomHost(columns: 8)
        let controller = EmojiPagerZoomController(host: host, kind: .emoji, defaults: self.makeDefaults())
        let center = CGPoint(x: 125.0, y: 75.0)

        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        controller._testPinch(.changed, center: center, scale: 1.5, velocity: 0.0)
        // Settling toward 5.
        controller._testPinch(.ended, center: center, scale: 1.5, velocity: 0.0)
        // A new pinch catches the settle and moves back past half way toward 8.
        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        controller._testPinch(.changed, center: center, scale: 0.75, velocity: 0.0)
        XCTAssertLessThan(controller.pinchProgress ?? 1.0, 0.5)

        controller.finish()

        XCTAssertFalse(controller.isZooming)
        XCTAssertEqual(host.columns(of: host.restingPass), 8)
        XCTAssertTrue(host.adoptedColumns.isEmpty)
        XCTAssertEqual(host.livePasses.count, 1)
    }

    func testBothPassesShareItemPixelSize() {
        let host = FakeZoomHost(columns: 5)
        let controller = EmojiPagerZoomController(host: host, kind: .emoji, defaults: self.makeDefaults())
        let center = CGPoint(x: 120.0, y: 60.0)

        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        controller._testPinch(.changed, center: center, scale: 0.8, velocity: 0.0)
        // Two levels in one gesture: 5 -> 8 lands on the way, 8 -> 12 follows.
        controller._testPinch(.changed, center: center, scale: 0.4, velocity: 0.0)
        XCTAssertEqual(host.adoptedColumns, [8])
        controller._testPinch(.ended, center: center, scale: 0.4, velocity: 0.0)
        controller._testFinishAnimations()

        XCTAssertEqual(host.columns(of: host.restingPass), 12)
        XCTAssertEqual(host.madePixelSizes.count, 2)
        XCTAssertEqual(host.madePixelSizes, [80.0, 80.0])
        XCTAssertNil(host.restingPass.itemPixelSize)
        XCTAssertEqual(host.livePasses.count, 1)
    }
}
