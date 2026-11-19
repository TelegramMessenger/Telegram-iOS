import XCTest
import UIKit
@testable import CoreListDemo

/// `CoreVirtualListView.viewportAnimationOffset`: what a pass's viewport animation still adds to the content's
/// `bounds.origin.y`, apart from a flight's. A view riding the content motion mirror (the inline results panel's glass)
/// reads the mirror's whole presented motion and needs this part of it to tell the two apart: a later pass folds the
/// viewport part into its own track, while a flight carries on.
final class ViewportAnimationOffsetTests: XCTestCase {
    private func list() -> CoreVirtualListView {
        let list = CoreVirtualListView(forEmbedding: CGRect(x: 0, y: 0, width: 390, height: 400))
        let items = (0 ..< 30).map { _ in IdentifiableFixedHeightItem(id: UUID(), height: 50) }
        list.applyChanges(items: items, newSize: CGSize(width: 390, height: 400), newInsets: .zero, transition: .immediate)
        return list
    }

    func testNothingRunsAtRest() {
        XCTAssertEqual(self.list().viewportAnimationOffset, 0)
    }

    /// An animated jump moves the content's model at once; its viewport track keeps the content where it was, so at
    /// the start the offset is the whole travel back, as the presented frames say.
    func testAnAnimatedJumpAddsItsTravelBack() throws {
        let list = self.list()
        list.applyChanges(scrollTo: CoreListScrollTarget(index: 6, pointOffset: 0), transition: .linear(duration: 100))
        let row = try XCTUnwrap(list.loadedItemView(at: 6))
        XCTAssertEqual(list.settledFrame(of: row).minY, 0, accuracy: 1e-6, "precondition: the jump's destination")
        XCTAssertEqual(list.viewportAnimationOffset, -300, accuracy: 0.5)
        XCTAssertEqual(list.viewportAnimationOffset, list.settledFrame(of: row).minY - list.presentedFrame(of: row).minY, accuracy: 0.5,
                       "not what the viewport animation adds to the content")
    }

    /// On screen it is what the content's presented origin adds to its model one while no flight runs: the part of a
    /// content motion mirror's presented motion the inline results panel's glass attributes to a viewport animation. The
    /// model clock leads the screen by the commit delay, a frame or two of the track's travel.
    func testOnScreenItIsTheContentsPresentedMotion() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "no UIWindowScene in the test host; this test needs a rendering window")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 400)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let list = CoreVirtualListView(forEmbedding: window.bounds)
        window.addSubview(list)
        let items = (0 ..< 30).map { _ in IdentifiableFixedHeightItem(id: UUID(), height: 50) }
        list.applyChanges(items: items, newSize: window.bounds.size, newInsets: .zero, transition: .immediate)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        list.applyChanges(scrollTo: CoreListScrollTarget(index: 6, pointOffset: 0), transition: .linear(duration: 2))
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let host = list.scrollGestureHostView.layer
        let presentedMotion = try XCTUnwrap(host.presentation(), "the content host was never committed").bounds.origin.y
            - host.bounds.origin.y
        XCTAssertLessThan(presentedMotion, -100, "non-vacuity: the viewport track runs on screen")
        XCTAssertEqual(list.viewportAnimationOffset, presentedMotion, accuracy: 10)
    }

    func testAnImmediateJumpAddsNothing() {
        let list = self.list()
        list.applyChanges(scrollTo: CoreListScrollTarget(index: 6, pointOffset: 0), transition: .linear(duration: 100))
        list.applyChanges(scrollTo: CoreListScrollTarget(index: 2, pointOffset: 0), transition: .immediate)
        XCTAssertEqual(list.viewportAnimationOffset, 0)
    }
}
