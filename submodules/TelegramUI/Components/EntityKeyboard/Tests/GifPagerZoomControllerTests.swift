import XCTest
import UIKit
import QuartzCore
import TelegramCore
import GridPinchZoom
@testable import EntityKeyboard

/// A host over plain layers: `itemCount` square GIF cells filling a 402 pt wide row, `columns` per row, keyed by
/// index (as the panel keys its zoom anchor).
private final class FakeGifZoomHost: GifPagerZoomHost {
    let viewportSize = CGSize(width: 402.0, height: 300.0)
    private(set) var restingPass: GifPagerGridPass
    private var columnsByPass: [ObjectIdentifier: Int] = [:]
    var offset: CGFloat = 0.0
    var count: Int
    private(set) var livePasses: [GifPagerGridPass] = []
    private(set) var adoptedColumns: [Int] = []
    private(set) var isSuspended = false
    private(set) var suspendCalls: [Bool] = []
    /// Each layout of the resting pass, with whether interaction was suspended then.
    private(set) var restingLayouts: [Bool] = []
    /// `controller.isZooming` at each `layoutPass` and `adopt` (the hosts load first frames asynchronously while it is
    /// true; the controller's last layout, after it, is made asynchronous by the hosts themselves).
    weak var controller: GifPagerZoomController<FakeGifZoomHost>?
    private(set) var zoomingAtLayouts: [Bool] = []
    private(set) var zoomingAtAdopts: [Bool] = []
    let ladder = MediaPanelZoomLevels.ladder(kind: .gifs, stockColumns: 3)

    init(columns: Int, itemCount: Int = 60) {
        self.count = itemCount
        let pass = FakeGifZoomHost.makePlainPass()
        self.restingPass = pass
        self.columnsByPass[ObjectIdentifier(pass)] = columns
        self.livePasses = [pass]
    }

    private static func makePlainPass() -> GifPagerGridPass {
        let view = UIView()
        return GifPagerGridPass(containerView: view, placeholdersContainerView: UIView())
    }

    func cellFrame(index: Int, columns: Int) -> CGRect {
        let side = self.viewportSize.width / CGFloat(columns)
        return CGRect(x: CGFloat(index % columns) * side, y: CGFloat(index / columns) * side, width: side, height: side)
    }

    var itemCount: Int {
        return self.count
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
        return .standard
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
    }

    func columns(of pass: GifPagerGridPass) -> Int {
        return self.columnsByPass[ObjectIdentifier(pass)] ?? 0
    }

    func contentHeight(of pass: GifPagerGridPass) -> CGFloat {
        let columns = self.columns(of: pass)
        let rows = (self.count + columns - 1) / columns
        return CGFloat(rows) * self.viewportSize.width / CGFloat(columns)
    }

    func playbackItemSize(of pass: GifPagerGridPass) -> CGFloat {
        return 0.0
    }

    func makePass(columns: Int, itemPixelSize: CGFloat) -> GifPagerGridPass {
        let pass = FakeGifZoomHost.makePlainPass()
        self.columnsByPass[ObjectIdentifier(pass)] = columns
        self.livePasses.append(pass)
        return pass
    }

    func layoutPass(_ pass: GifPagerGridPass, contentOffset: CGFloat, boundRect: CGRect?) {
        self.zoomingAtLayouts.append(self.controller?.isZooming ?? false)
        pass.zoomBoundRect = boundRect
        if pass === self.restingPass {
            self.restingLayouts.append(self.isSuspended)
        }
    }

    func anchor(at point: CGPoint, in pass: GifPagerGridPass) -> GridZoomAnchor? {
        let columns = self.columns(of: pass)
        let contentPoint = CGPoint(x: point.x, y: point.y + self.offset)
        for index in 0 ..< self.count {
            let frame = self.cellFrame(index: index, columns: columns)
            if frame.contains(contentPoint) {
                return GridZoomAnchor(key: AnyHashable(index), pointInView: point, relativePosition: GridZoomMath.relativePosition(of: contentPoint, in: frame))
            }
        }
        return nil
    }

    func frame(of key: AnyHashable, in pass: GifPagerGridPass) -> CGRect? {
        guard let index = key.base as? Int else {
            return nil
        }
        return self.cellFrame(index: index, columns: self.columns(of: pass))
    }

    func adopt(_ pass: GifPagerGridPass, contentOffset: CGFloat) {
        self.zoomingAtAdopts.append(self.controller?.isZooming ?? false)
        if pass !== self.restingPass {
            let previous = self.restingPass
            self.livePasses.removeAll(where: { $0 === previous })
            self.restingPass = pass
        }
        pass.zoomBoundRect = nil
        self.offset = contentOffset
        self.adoptedColumns.append(self.columns(of: pass))
    }

    func discard(_ pass: GifPagerGridPass) {
        self.livePasses.removeAll(where: { $0 === pass })
    }

    func setInteractionSuspended(_ suspended: Bool) {
        self.isSuspended = suspended
        self.suspendCalls.append(suspended)
    }
}

final class GifPagerZoomControllerTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        return UserDefaults(suiteName: "GifPagerZoomControllerTests." + UUID().uuidString)!
    }

    private func content(itemIds: [Int64], loadMoreToken: String? = "next", size: CGSize = CGSize(width: 402.0, height: 300.0)) -> GifPagerZoomContent {
        return GifPagerZoomContent(itemIds: itemIds.map { EngineMedia.Id(namespace: 0, id: $0) }, isLoading: false, loadMoreToken: loadMoreToken, isSearch: false, size: size, insets: UIEdgeInsets())
    }

    func testPinchInLandsOnFive() {
        let host = FakeGifZoomHost(columns: 3)
        host.offset = 400.0
        XCTAssertEqual(host.ladder.columns, [2, 3, 5])
        let defaults = self.makeDefaults()
        let controller = GifPagerZoomController(host: host, kind: .gifs, defaults: defaults)
        let center = CGPoint(x: 200.0, y: 150.0)

        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        XCTAssertTrue(controller.isZooming)
        XCTAssertTrue(host.isSuspended)
        // At offset 400 the fingers are over content (200, 550): item 13 (row 4, column 1 of 3), 14 pt into its cell.
        XCTAssertEqual(controller.pinchAnchor?.key, AnyHashable(13))
        // 3 -> 5 is a scale of 0.6; 0.65 is most of the way.
        controller._testPinch(.changed, center: center, scale: 0.65, velocity: 0.0)
        XCTAssertEqual(host.livePasses.count, 2)
        controller._testPinch(.ended, center: center, scale: 0.65, velocity: 0.0)
        controller._testFinishAnimations()

        XCTAssertFalse(controller.isZooming)
        XCTAssertEqual(host.columns(of: host.restingPass), 5)
        XCTAssertEqual(host.adoptedColumns, [5])
        XCTAssertEqual(host.livePasses.count, 1)
        // The anchor stays under the fingers: the same point of item 13's cell is at the fingers' height.
        let relativeY = (550.0 - 536.0) / 134.0
        let frame = host.cellFrame(index: 13, columns: 5)
        XCTAssertEqual(frame.minY + frame.height * relativeY - host.offset, center.y, accuracy: 1.0)
        XCTAssertTrue(CATransform3DIsIdentity(host.restingPass.containerLayer.transform))
        XCTAssertEqual(host.restingPass.containerLayer.opacity, 1.0)
        XCTAssertNil(host.restingPass.zoomBoundRect)
        XCTAssertFalse(host.isSuspended)
        XCTAssertEqual(host.restingLayouts.last, false)
        XCTAssertEqual(MediaPanelZoomLevels.savedStep(kind: .gifs, defaults: defaults), 1)
    }

    /// Every layout and adoption the controller asks for while binding, settling and landing happens with
    /// `isZooming` true, which is what turns synchronous first-frame and thumbnail loads off in the hosts; only the
    /// final layout after landing comes after it (the hosts pass no synchronous loads there either).
    func testLayoutsDuringZoomSeeIsZooming() {
        let host = FakeGifZoomHost(columns: 3)
        host.offset = 400.0
        let controller = GifPagerZoomController(host: host, kind: .gifs, defaults: self.makeDefaults())
        host.controller = controller
        let center = CGPoint(x: 200.0, y: 150.0)

        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        controller._testPinch(.changed, center: center, scale: 0.8, velocity: 0.0)
        controller._testPinch(.changed, center: center, scale: 0.65, velocity: 0.0)
        controller._testPinch(.ended, center: center, scale: 0.65, velocity: 0.0)
        controller._testFinishAnimations()

        XCTAssertGreaterThanOrEqual(host.zoomingAtLayouts.count, 3)
        XCTAssertEqual(Array(host.zoomingAtLayouts.dropLast()), Array(repeating: true, count: host.zoomingAtLayouts.count - 1))
        XCTAssertEqual(host.zoomingAtLayouts.last, false)
        XCTAssertEqual(host.zoomingAtAdopts, [true])
    }

    func testGifItemsChangeFinishesZoom() {
        let host = FakeGifZoomHost(columns: 3)
        let controller = GifPagerZoomController(host: host, kind: .gifs, defaults: self.makeDefaults())
        let center = CGPoint(x: 200.0, y: 200.0)
        let ids: [Int64] = Array(1 ... 60)
        let laidOut = self.content(itemIds: ids)

        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        controller._testPinch(.changed, center: center, scale: 0.7, velocity: 0.0)
        XCTAssertEqual(host.livePasses.count, 2)

        // An update with the same content keeps the zoom.
        controller.prepareForUpdate(from: laidOut, to: self.content(itemIds: ids))
        XCTAssertTrue(controller.isZooming)
        XCTAssertEqual(host.livePasses.count, 2)

        // New items: the zoom lands first (on the nearer level), before the update applies.
        controller.prepareForUpdate(from: laidOut, to: self.content(itemIds: ids + [61]))
        XCTAssertFalse(controller.isZooming)
        XCTAssertEqual(host.livePasses.count, 1)
        XCTAssertEqual(host.columns(of: host.restingPass), 5)
        XCTAssertFalse(host.isSuspended)
        XCTAssertEqual(host.suspendCalls, [true, false])
        XCTAssertNil(host.restingPass.zoomBoundRect)
        // The rest of the gesture is ignored.
        controller._testPinch(.changed, center: center, scale: 2.0, velocity: 0.0)
        controller._testPinch(.ended, center: center, scale: 2.0, velocity: 0.0)
        XCTAssertFalse(controller.isZooming)
        XCTAssertEqual(host.livePasses.count, 1)

        // A new `loadMoreToken` (a page loaded) does the same, during a settle too.
        controller._testPinch(.began, center: center, scale: 1.0, velocity: 0.0)
        // 5 -> 3 is a scale of 1.67; 1.15 is under half way, so the settle returns to 5.
        controller._testPinch(.changed, center: center, scale: 1.15, velocity: 0.0)
        controller._testPinch(.ended, center: center, scale: 1.15, velocity: 0.0)
        XCTAssertTrue(controller.isZooming)
        controller.prepareForUpdate(from: laidOut, to: self.content(itemIds: ids, loadMoreToken: "after"))
        XCTAssertFalse(controller.isZooming)
        XCTAssertEqual(host.livePasses.count, 1)
        XCTAssertEqual(host.columns(of: host.restingPass), 5)
        XCTAssertFalse(host.isSuspended)
    }

    func testCannotBeginWithTwoGifs() {
        let host = FakeGifZoomHost(columns: 3, itemCount: 2)
        let controller = GifPagerZoomController(host: host, kind: .gifs, defaults: self.makeDefaults())

        XCTAssertFalse(controller.gestureRecognizerShouldBegin(controller.recognizer))
        controller._testPinch(.began, center: CGPoint(x: 60.0, y: 60.0), scale: 1.0, velocity: 0.0)
        controller._testPinch(.changed, center: CGPoint(x: 60.0, y: 60.0), scale: 0.6, velocity: 0.0)
        XCTAssertFalse(controller.isZooming)
        XCTAssertTrue(host.suspendCalls.isEmpty)
        XCTAssertEqual(host.livePasses.count, 1)

        // A row of the next level (5) is enough.
        host.count = 5
        XCTAssertTrue(controller.gestureRecognizerShouldBegin(controller.recognizer))
    }
}
