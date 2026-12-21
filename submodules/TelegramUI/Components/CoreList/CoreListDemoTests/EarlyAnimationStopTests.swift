import XCTest
import UIKit
import QuartzCore
@testable import CoreListDemo

/// UIKit drops a layer's animations when its view leaves the window (a screen pushed over the list, a
/// tab switched away) or the app goes to the background, and Core Animation then sends
/// `animationDidStop(finished: false)` at once, before the model's deadline. The model says the
/// track is not over yet, so `finalize` cannot tear its owner down then. Unless something calls it
/// again at the deadline, the teardown never happens: the pass's viewport carries, crossing carries
/// and ghost blocks stay in the overlays at full opacity over the live rows, and scroll with them
/// (News: two layers of posts after a channel opened from the feed and closed again).
final class EarlyAnimationStopTests: XCTestCase {
    /// The production path: a real window, real Core Animation, the real scheduler. The list's view
    /// leaves the window while its viewport track runs and comes back.
    func testAViewportGenerationIsReleasedAfterItsViewLeftTheWindowMidTrack() throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let view = UIView(frame: root.view.bounds)
        root.view.addSubview(view)
        // The probe: what Core Animation itself reports for an animation on a view that leaves the
        // window. It makes the assertion below non-vacuous.
        let probe = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        probe.backgroundColor = .red
        view.addSubview(probe)

        let controller = ListAnimationController()
        controller.seedViewport(layer: view.layer)
        var released: UInt64?
        let mutation = controller.transitionViewport(layer: view.layer,
                                                     oldSettledOffset: 0,
                                                     newSettledOffset: 200,
                                                     transition: .easeInOut(duration: 1.0)) { generation in
            released = generation
        }
        guard case let .started(track) = mutation else {
            return XCTFail("a 200pt viewport move must start a track")
        }

        var probeStop: (time: CFTimeInterval, finished: Bool)?
        let probeAnimation = CABasicAnimation(keyPath: "opacity")
        probeAnimation.fromValue = 1.0
        probeAnimation.toValue = 0.5
        probeAnimation.duration = 1.0
        probeAnimation.fillMode = .both
        probeAnimation.isRemovedOnCompletion = false
        probeAnimation.setCoreListCompletion { finished in
            probeStop = (CACurrentMediaTime(), finished)
        }
        let probeStart = CACurrentMediaTime()
        probe.layer.add(probeAnimation, forKey: "probe")

        CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        view.removeFromSuperview()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        root.view.addSubview(view)

        let earlyStop = try XCTUnwrap(probeStop,
                                      "Core Animation reports a stop when the view leaves the window")
        XCTAssertFalse(earlyStop.finished)
        XCTAssertLessThan(earlyStop.time - probeStart, 0.9, "the stop arrives before the deadline")
        XCTAssertNil(released, "the track is not over: nothing is torn down yet")

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.2))
        XCTAssertEqual(released, track.generation,
                       "the generation must be released at its deadline, or its carries stay on screen")
    }

    /// The symptom, end to end: a list scrolling to a row a screen away carries the rows it leaves in
    /// its exit overlay; it leaves the window mid-scroll and comes back. Once the scroll's time is up
    /// the overlays must be empty, not hold a second layer of rows over the live ones.
    func testRowsCarriedByAScrollLeaveTheOverlaysAfterTheListLeftTheWindowMidScroll() throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 400)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let items: [CoreListItem] = (0..<200).map { _ in
            IdentifiableFixedHeightItem(id: UUID(), height: 50)
        }
        let fixture = VirtualListFixture(viewport: CGSize(width: 390, height: 400),
                                         items: items,
                                         mediaTime: { CACurrentMediaTime() },
                                         emitsCA: true)
        let list = fixture.listView
        root.view.addSubview(list)
        root.view.layoutIfNeeded()
        CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        let scrollStart = CACurrentMediaTime()
        list.applyChanges(scrollTo: .init(index: 12, pointOffset: 0),
                          transition: .easeInOut(duration: 1.0))
        let parked = list.exitOverlay.subviews.count + list.crossingOverlay.subviews.count
            + list.carouselExitOverlay.subviews.count
        XCTAssertGreaterThan(parked, 0, "the scroll must carry the rows it leaves")

        CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        list.removeFromSuperview()
        // Non-vacuity: the list left the window while the scroll still ran.
        XCTAssertLessThan(CACurrentMediaTime() - scrollStart, 0.8)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        root.view.addSubview(list)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.2))

        XCTAssertEqual(list.exitOverlay.subviews.count, 0,
                       "rows carried by the scroll are still drawn over the live rows")
        XCTAssertEqual(list.crossingOverlay.subviews.count, 0)
        XCTAssertEqual(list.carouselExitOverlay.subviews.count, 0)
    }

    /// The same contract with the clock and the callback under the test's control.
    func testACoreAnimationStopBeforeTheDeadlineTearsDownAtTheDeadline() throws {
        var time: CFTimeInterval = 10
        var scheduled: [(delay: TimeInterval, work: () -> Void)] = []
        var installed: [() -> Void] = []
        let controller = ListAnimationController(
            compiler: CoreAnimationCompiler(emitsAnimations: false),
            mediaTime: { time },
            durationFactor: { 1 },
            scheduleAfter: { scheduled.append(($0, $1)) },
            animationInstaller: { _, _, _, _, completion in
                installed.append(completion)
            }
        )
        let layer = CALayer()
        controller.seedLive(identity: "row", layer: layer)

        var teardowns = 0
        controller.makeExit(identity: "row",
                            layer: layer,
                            contentY: 0,
                            transition: .easeInOut(duration: 0.3),
                            transactionTime: time) { teardowns += 1 }
        XCTAssertTrue(scheduled.isEmpty, "a fading exit rides its Core Animation callback")

        // The view left the window: Core Animation stops the fade early.
        time = 10.1
        try XCTUnwrap(installed.last)()
        XCTAssertEqual(teardowns, 0, "the exit is not over at 10.1")

        let backstop = try XCTUnwrap(scheduled.first,
                                     "an early stop must schedule the teardown at the deadline")
        XCTAssertEqual(backstop.delay, 0.2, accuracy: 1e-9)
        time = 10.3
        backstop.work()
        XCTAssertEqual(teardowns, 1)

        // A later callback for the same serial is an exact no-op.
        try XCTUnwrap(installed.last)()
        XCTAssertEqual(teardowns, 1)
    }

    /// A track replaced before its deadline must not be torn down by the old serial's backstop.
    func testABackstopForAReplacedTrackDoesNothing() throws {
        var time: CFTimeInterval = 10
        var scheduled: [(delay: TimeInterval, work: () -> Void)] = []
        var installed: [() -> Void] = []
        let controller = ListAnimationController(
            compiler: CoreAnimationCompiler(emitsAnimations: false),
            mediaTime: { time },
            durationFactor: { 1 },
            scheduleAfter: { scheduled.append(($0, $1)) },
            animationInstaller: { _, _, _, _, completion in
                installed.append(completion)
            }
        )
        let layer = CALayer()
        controller.seedViewport(layer: layer)

        var released: [UInt64] = []
        controller.transitionViewport(layer: layer,
                                      oldSettledOffset: 0,
                                      newSettledOffset: 100,
                                      transition: .easeInOut(duration: 0.5),
                                      transactionTime: time) { released.append($0) }
        time = 10.1
        try XCTUnwrap(installed.last)()
        let backstop = try XCTUnwrap(scheduled.first)

        // A new scroll replaces the track before the old deadline.
        time = 10.2
        let replacement = controller.transitionViewport(layer: layer,
                                                        oldSettledOffset: 100,
                                                        newSettledOffset: 300,
                                                        transition: .easeInOut(duration: 0.5),
                                                        transactionTime: time) { released.append($0) }
        guard case let .started(track) = replacement else {
            return XCTFail("the replacement must start a track")
        }
        time = 10.5
        backstop.work()
        XCTAssertTrue(released.isEmpty, "the replaced generation's backstop must not release anything")

        time = 10.7
        try XCTUnwrap(installed.last)()
        XCTAssertEqual(released, [track.generation])
    }
}
