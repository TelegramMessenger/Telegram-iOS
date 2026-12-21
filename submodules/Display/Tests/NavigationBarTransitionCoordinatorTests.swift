import XCTest
import UIKit
import AsyncDisplayKit
@testable import Display

private final class FakeSource: NavigationBarTransitionSource {
    let containingView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 100.0))
    let contentView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 100.0))
    /// A search field inside the content, which is the content's like the rest of it.
    var searchView: UIView?
    var updates: [(NavigationBarTransitionRole?, CGFloat)] = []
    var putBackCount = 0
    var transitionContentFrameUpdated: ((CGRect) -> Void)?
    var holds: [Bool] = []
    var interrupted: (() -> Void)?
    /// Lays itself out while put back and finds its content changed (the chat-list header applies the scroll it held):
    /// it interrupts the hold it was just given.
    var interruptsHoldOnPutBack = false

    init(hasSearchField: Bool = false) {
        self.containingView.addSubview(self.contentView)
        if hasSearchField {
            let searchView = UIView(frame: CGRect(x: 0.0, y: 60.0, width: 390.0, height: 36.0))
            self.contentView.addSubview(searchView)
            self.searchView = searchView
        }
    }

    func takeView() -> NavigationBarTransitionTakeViewInfo? {
        return NavigationBarTransitionTakeViewInfo(containingView: self.containingView, contentView: self.contentView)
    }

    func putBack() {
        self.putBackCount += 1
        self.containingView.addSubview(self.contentView)
        if self.interruptsHoldOnPutBack, let interrupted = self.interrupted {
            self.interrupted = nil
            interrupted()
        }
    }

    func updateTransition(role: NavigationBarTransitionRole?, fraction: CGFloat, transition: ContainedViewLayoutTransition) {
        self.updates.append((role, fraction))
    }

    func holdGlass(_ held: Bool, interrupted: (() -> Void)?) -> Bool {
        return self.holdGlass(held, interrupted: interrupted, titlePillMoved: nil)
    }

    var titlePillMoved: (() -> Void)?

    func holdGlass(_ held: Bool, interrupted: (() -> Void)?, titlePillMoved: (() -> Void)?) -> Bool {
        self.holds.append(held)
        self.interrupted = interrupted
        self.titlePillMoved = titlePillMoved
        return true
    }
}

private final class FakeRenderer: NavigationBarTransitionRenderer {
    let backdropView = UIView()
    let rowView = UIView()
    var fractions: [CGFloat] = []
    var begins: [(isInteractive: Bool, toTop: Bool)] = []
    var interactionEnds: [Bool] = []
    var interactionBegins = 0
    var isGlassAnimating = false
    var glassSettled: (() -> Void)?
    var timelines: [NavigationTransitionTimeline] = []
    var endCount = 0

    func update(size: CGSize, fraction: CGFloat, bottomFrame: CGRect, topFrame: CGRect, transition: ContainedViewLayoutTransition) {
        self.fractions.append(fraction)
    }

    func end() {
        self.endCount += 1
    }

    func animate(size: CGSize, timeline: NavigationTransitionTimeline, bottomFrame: CGRect, topFrame: CGRect) {
        self.timelines.append(timeline)
    }

    func beginTransition(isInteractive: Bool, toTop: Bool) {
        self.begins.append((isInteractive, toTop))
    }

    func endInteraction(towardTop: Bool) {
        self.interactionEnds.append(towardTop)
    }

    func beginInteraction() {
        self.interactionBegins += 1
    }
}

final class NavigationBarTransitionCoordinatorTests: XCTestCase {
    private var renderer: FakeRenderer?
    private let time = ManualAnimationTime()

    override func setUp() {
        super.setUp()
        self.time.attach()
        defaultNavigationBarTransitionRenderer = { [weak self] _, _ in
            let renderer = FakeRenderer()
            self?.renderer = renderer
            return renderer
        }
    }

    override func tearDown() {
        defaultNavigationBarTransitionRenderer = nil
        self.renderer = nil
        self.time.detach()
        super.tearDown()
    }

    /// One frame: a dragging finger's spring steps, and the transition's clock moves on (running any deadline due).
    private func step(_ coordinator: NavigationTransitionCoordinator, _ dt: CGFloat) {
        coordinator.progressDriverForTesting?.tick(dt: dt)
        self.time.advance(by: Double(dt))
    }

    // A tap push puts each lifted bar's clip on keyframes that follow its screen, and hands the renderer the timeline;
    // nothing samples per frame.
    func test_tapPush_liftedContentsRideTheirScreens_onKeyframes() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: bottom, top: top, isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.animateCompletion(0.0, completion: {})
            guard let topClip = top.contentView.superview, let animation = topClip.layer.animation(forKey: navigationBarTransitionKeyframeKeyPrefix + "position") as? CAKeyframeAnimation else {
                XCTFail("no clip keyframes")
                return
            }
            let first = (animation.values?.first as? NSValue)?.cgPointValue.x ?? 0.0
            XCTAssertEqual(first, 390.0 + 195.0, accuracy: 1.0, "starts with its screen off to the right")
            XCTAssertEqual(self.renderer?.timelines.count, 1)
        }
    }

    // A screen re-laying out its bar mid-push moves its lifted content at once and keeps the rest on the phase.
    func test_relayoutDuringPush_reinstallsOnThePhase() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: bottom, top: top, isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.animateCompletion(0.0, completion: {})
            self.time.advance(by: 0.1)
            top.transitionContentFrameUpdated?(CGRect(x: 0.0, y: 10.0, width: 390.0, height: 100.0))
            // The content moves at once (it rides its clip, which carries the motion).
            XCTAssertEqual(top.contentView.frame.minY, 10.0, accuracy: 0.5)
            guard let clip = top.contentView.superview, let animation = clip.layer.animation(forKey: navigationBarTransitionKeyframeKeyPrefix + "position") as? CAKeyframeAnimation else {
                XCTFail("no clip keyframes")
                return
            }
            XCTAssertEqual(animation.beginTime, clip.layer.convertTime(self.time.now - 0.1, from: nil), accuracy: 1e-6)
        }
    }


    // A released swipe springs on from where the drag has it, at the finger's velocity, on the render server and
    // explicitly from now (CoreList: a baked release adds no one-frame hand-off).
    func test_release_bakesFromTheDragsState_atNow() {
        let (coordinator, _) = self.makeCoordinator(.Pop, bottom: FakeSource(), top: FakeSource())
        withExtendedLifetime(coordinator) {
            coordinator.trackInteractiveProgress(0.4)
            for _ in 0 ..< 60 {
                coordinator.progressDriverForTesting?.tick(dt: 1.0 / 120.0)
            }
            let progress = coordinator.progress
            var completed = false
            coordinator.animateCompletion(800.0, completion: {
                completed = true
            })
            XCTAssertNil(coordinator.progressDriverForTesting)
            guard let position = coordinator.topNode.layer.animation(forKey: NavigationTransitionCoordinator.keyframeKeyPrefix + "position") as? CAKeyframeAnimation else {
                XCTFail("no keyframes")
                return
            }
            XCTAssertEqual(position.beginTime, coordinator.topNode.layer.convertTime(self.time.now, from: nil), accuracy: 1e-9)
            XCTAssertEqual(coordinator.progress, progress, accuracy: 1e-6)
            let curve = NavigationSpringCurve(from: progress, velocity: 800.0 / 390.0, target: 1.0, spring: .interactive, overshoots: false, rest: .progress)
            self.time.advance(by: 0.05)
            XCTAssertEqual(coordinator.progress, curve.value(at: 0.05), accuracy: 1e-6)
            self.time.advance(by: 1.0)
            XCTAssertTrue(completed)
        }
    }

    // Review focus: a swipe let go exactly at its end has nothing to animate; it completes on the next turn.
    func test_releaseAtTheTarget_completesWithoutAnimating() {
        let (coordinator, _) = self.makeCoordinator(.Pop, bottom: FakeSource(), top: FakeSource())
        withExtendedLifetime(coordinator) {
            coordinator.trackInteractiveProgress(1.0)
            for _ in 0 ..< 240 {
                coordinator.progressDriverForTesting?.tick(dt: 1.0 / 120.0)
            }
            var completions = 0
            coordinator.animateCompletion(0.0001, completion: {
                completions += 1
            })
            XCTAssertNil(coordinator.topNode.layer.animation(forKey: NavigationTransitionCoordinator.keyframeKeyPrefix + "position"))
            self.time.advance(by: 0.001)
            XCTAssertEqual(completions, 1)
            XCTAssertFalse(coordinator.clockForTesting.isRunning)
        }
    }

    // A catch is a swap (CoreList, "Stopping a render-server-played flight is a SWAP"): the keyframes run on to the next
    // frame plus one of headroom and hold there; the finger's spring starts at that instant from that state.
    func test_catch_isASwap_atTheNextFramePlusHeadroom() {
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.frameTiming = { (lastTargetTimestamp: nil, frameDuration: 1.0 / 120.0) }
            coordinator.animateCompletion(0.0, completion: {})
            self.time.advance(by: 0.05)
            let curve = NavigationSpringCurve(from: 0.0, target: 1.0, spring: .noninteractive, rest: .progress)
            let cut = 0.05 + 2.0 / 120.0
            coordinator.catchBySwipe(popTarget: 0.0)
            guard let position = coordinator.topNode.layer.animation(forKey: NavigationTransitionCoordinator.keyframeKeyPrefix + "position") as? CAKeyframeAnimation else {
                XCTFail("no truncated keyframes")
                return
            }
            XCTAssertEqual(position.duration, cut, accuracy: 1e-6)
            XCTAssertEqual(coordinator.progress, curve.value(at: cut), accuracy: 1e-6)
            XCTAssertEqual(coordinator.progressDriverForTesting?.velocity ?? 0.0, curve.velocity(at: cut), accuracy: 1e-6)
        }
    }

    func test_catchTime_isTheNextFramePlusOne() {
        XCTAssertEqual(navigationTransitionCatchTime(now: 10.0, lastTargetTimestamp: nil, frameDuration: 0.01), 10.02, accuracy: 1e-12)
        XCTAssertEqual(navigationTransitionCatchTime(now: 10.0, lastTargetTimestamp: 9.996, frameDuration: 0.01), 10.016, accuracy: 1e-12)
        XCTAssertEqual(navigationTransitionCatchTime(now: 10.0, lastTargetTimestamp: 10.004, frameDuration: 0.01), 10.014, accuracy: 1e-12)
    }


    private func keyframes(_ layer: CALayer, _ keyPath: String) -> CAKeyframeAnimation? {
        return layer.animation(forKey: NavigationTransitionCoordinator.keyframeKeyPrefix + keyPath) as? CAKeyframeAnimation
    }

    // A tap push runs on UIKit's critically damped spring (response 0.3 s) on the render server: the top screen's
    // position is one keyframe animation sampled from the curve, beginning at the commit; its model frame is the end.
    func test_tapPush_runsOnUIKitsSpring_onTheRenderServer() {
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(coordinator) {
            var completed = false
            coordinator.animateCompletion(0.0, completion: {
                completed = true
            })
            XCTAssertNil(coordinator.progressDriverForTesting, "no display link")
            guard let position = self.keyframes(coordinator.topNode.layer, "position") else {
                XCTFail("no keyframes")
                return
            }
            XCTAssertEqual(position.beginTime, 0.0)
            let omegaT: CGFloat = 2.0 * .pi / 0.3 * 0.1
            let expected = 1.0 - (1.0 + omegaT) * exp(-omegaT)
            let sampled = (position.values?[12] as? NSValue)?.cgPointValue.x ?? 0.0
            XCTAssertEqual(sampled, floor(390.0 * (1.0 - expected)) + 195.0, accuracy: 1.0)
            XCTAssertEqual(coordinator.topNode.frame.minX, 0.0)
            self.time.advance(by: 0.1)
            XCTAssertEqual(coordinator.progress, expected, accuracy: 1e-6)
            XCTAssertFalse(completed)
            self.time.advance(by: 1.0)
            XCTAssertTrue(completed)
            XCTAssertEqual(coordinator.progress, 1.0)
        }
    }

    // The dim and the shadow follow the same curve.
    func test_tapPush_dimAndShadow_followTheCurve() {
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.animateCompletion(0.0, completion: {})
            XCTAssertNotNil(self.keyframes(coordinator.dimNodeForTesting.layer, "opacity"))
            XCTAssertNotNil(self.keyframes(coordinator.dimNodeForTesting.layer, "bounds"))
            XCTAssertNotNil(self.keyframes(coordinator.shadowNodeForTesting.layer, "position"))
            XCTAssertNotNil(self.keyframes(coordinator.bottomNode.layer, "position"))
        }
    }

    // A container dropped mid-transition (split <-> flat re-hosts the screens) ends a completing transition through its
    // clock: Core Animation completes the clock's animation at once when its layer leaves the screen. However the group
    // ends, the screens' keyframes go with it, or they would play the transition on over the next container's layout.
    // (Tests end the group at its deadline, where nothing removes the keyframes but the coordinator.)
    func test_groupEnd_removesTheScreensKeyframes() {
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.animateCompletion(0.0, completion: {})
            XCTAssertNotNil(self.keyframes(coordinator.topNode.layer, "position"))
            self.time.advance(by: 1.0)
            XCTAssertNil(self.keyframes(coordinator.topNode.layer, "position"))
            XCTAssertNil(self.keyframes(coordinator.bottomNode.layer, "position"))
            XCTAssertNil(self.keyframes(coordinator.dimNodeForTesting.layer, "opacity"))
        }
    }

    // A cancelling swipe holds its coordinator weakly, so a container dropped while it springs back releases the
    // coordinator mid-curve; the screens it leaves behind carry none of its keyframes.
    func test_coordinatorReleasedMidCancel_removesItsKeyframes() {
        var topNode: ASDisplayNode?
        var bottomNode: ASDisplayNode?
        weak var weakCoordinator: NavigationTransitionCoordinator?
        autoreleasepool {
            let (coordinator, _) = self.makeCoordinator(.Pop, bottom: FakeSource(), top: FakeSource(), isInteractive: true)
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            coordinator.animateCancel(velocity: 0.0, spring: .interactive, {})
            XCTAssertNotNil(self.keyframes(coordinator.topNode.layer, "position"))
            topNode = coordinator.topNode
            bottomNode = coordinator.bottomNode
            weakCoordinator = coordinator
        }
        XCTAssertNil(weakCoordinator)
        XCTAssertNil(topNode.flatMap { self.keyframes($0.layer, "position") })
        XCTAssertNil(bottomNode.flatMap { self.keyframes($0.layer, "position") })
    }

    // A screen passed on to the next transition keeps that transition's keyframes when the old coordinator goes.
    func test_releasedCoordinator_leavesTheNextTransitionsKeyframes() {
        let topNode = ASDisplayNode()
        let layer = topNode.layer
        let timing = NavigationKeyframeTiming(origin: .atCommit, duration: 0.3, factor: 1.0)
        addNavigationKeyframes(to: layer, key: NavigationTransitionCoordinator.keyframeKeyPrefix + "position", keyPath: "position", values: [NSValue(cgPoint: CGPoint()), NSValue(cgPoint: CGPoint(x: 1.0, y: 0.0))], timing: timing, owner: 1)
        removeNavigationKeyframes(from: layer, key: NavigationTransitionCoordinator.keyframeKeyPrefix + "position", owner: 2)
        XCTAssertNotNil(self.keyframes(layer, "position"))
        removeNavigationKeyframes(from: layer, key: NavigationTransitionCoordinator.keyframeKeyPrefix + "position", owner: 1)
        XCTAssertNil(self.keyframes(layer, "position"))
    }

    // An immediate keyboard edge (a forced ending lays the screens out at their end) replaces the transition's keyboard
    // keyframes instead of leaving them running on the old curve.
    func test_immediateKeyboardEdge_removesTheTransitionsKeyframes() {
        let layer = CALayer()
        let timing = NavigationKeyframeTiming(origin: .atCommit, duration: 0.3, factor: 1.0)
        applyNavigationKeyboardLeftEdges(layer: layer, leftEdges: timing.sampleTimes.map { CGFloat($0) * 100.0 }, timing: timing)
        XCTAssertNotNil(layer.animation(forKey: navigationKeyboardTransitionKey))
        applyNavigationKeyboardLeftEdge(layer: layer, leftEdge: 0.0, transition: .immediate)
        XCTAssertNil(layer.animation(forKey: navigationKeyboardTransitionKey))
        XCTAssertEqual(layer.sublayerTransform.m41, 0.0)
    }

    // The commit resolves the push's origin after the new screen's layout: the model adopts it.
    func test_tapPush_adoptsTheCommitsOrigin() {
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(coordinator) {
            let start = self.time.now
            coordinator.animateCompletion(0.0, completion: {})
            self.time.resolveOrigin(of: coordinator.clockForTesting, at: start + 0.05)
            self.time.advance(by: 0.15)
            let omegaT: CGFloat = 2.0 * .pi / 0.3 * 0.1
            XCTAssertEqual(coordinator.progress, 1.0 - (1.0 + omegaT) * exp(-omegaT), accuracy: 1e-6)
        }
    }

    // A rotation or a fold mid-push re-installs the screens' keyframes on the same phase for the new width.
    func test_containerResize_midPush_rebakesOnThePhase() {
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.animateCompletion(0.0, completion: {})
            self.time.advance(by: 0.1)
            container.frame = CGRect(x: 0.0, y: 0.0, width: 500.0, height: 844.0)
            coordinator.containerSizeUpdated()
            guard let position = self.keyframes(coordinator.topNode.layer, "position") else {
                XCTFail("no keyframes")
                return
            }
            XCTAssertEqual(position.beginTime, coordinator.topNode.layer.convertTime(self.time.now - 0.1, from: nil), accuracy: 1e-6)
            let first = (position.values?.first as? NSValue)?.cgPointValue.x ?? 0.0
            XCTAssertEqual(first, 500.0 + 250.0, accuracy: 1.0)
        }
    }

    // A stack change mid-push ends it at once: the keyframes go and no deadline runs the completion again.
    func test_performCompletion_removesTheKeyframes() {
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(coordinator) {
            var completions = 0
            coordinator.animateCompletion(0.0, completion: {
                completions += 1
            })
            self.time.advance(by: 0.05)
            coordinator.performCompletion(completion: {})
            XCTAssertNil(self.keyframes(coordinator.topNode.layer, "position"))
            XCTAssertEqual(completions, 1)
            self.time.advance(by: 1.0)
            XCTAssertEqual(completions, 1)
        }
    }


    private func makeCoordinator(_ transition: NavigationTransition, bottom: FakeSource?, top: FakeSource?, screenCornerRadius: CGFloat = 0.0, screenCornerRadii: CornerRadii? = nil, isInteractive: Bool = true) -> (NavigationTransitionCoordinator, NavigationContainer) {
        let container = NavigationContainer(isFlat: false, controllerRemoved: { _ in })
        container.frame = CGRect(x: 0.0, y: 0.0, width: 390.0, height: 844.0)
        let bottomNode = ASDisplayNode()
        bottomNode.frame = container.bounds
        let topNode = ASDisplayNode()
        topNode.frame = container.bounds
        if let bottom {
            bottomNode.view.addSubview(bottom.containingView)
        }
        if let top {
            topNode.view.addSubview(top.containingView)
        }
        container.addSubnode(bottomNode)
        let coordinator = NavigationTransitionCoordinator(transition: transition, isInteractive: isInteractive, isFlat: false, container: container, topNode: topNode, topNavigationBar: nil, topTransitionSource: top, bottomNode: bottomNode, bottomNavigationBar: nil, bottomTransitionSource: bottom, screenCornerRadii: screenCornerRadii ?? CornerRadii(uniform: screenCornerRadius))
        return (coordinator, container)
    }

    /// Whether the bottom bar shows at a point of the container: inside its clip and its clip's mask.
    private func bottomBarShows(_ bottom: FakeSource, in container: NavigationContainer, at point: CGPoint) -> Bool {
        guard let bottomClip = bottom.contentView.superview else {
            return false
        }
        let local = bottomClip.convert(point, from: container.view)
        guard bottomClip.bounds.contains(local) else {
            return false
        }
        guard let mask = bottomClip.layer.mask else {
            return true
        }
        guard let shape = mask as? CAShapeLayer, let path = shape.path else {
            return false
        }
        let maskPoint = CGPoint(x: local.x - mask.frame.minX, y: local.y - mask.frame.minY)
        return path.contains(maskPoint, using: shape.fillRule == .evenOdd ? .evenOdd : .winding)
    }

    /// The top card's frame in the container, as its bar's clip holds it.
    private func topCardFrame(_ top: FakeSource, in container: NavigationContainer) -> CGRect? {
        guard let topClip = top.contentView.superview else {
            return nil
        }
        return topClip.convert(topClip.bounds, to: container.view)
    }

    func test_push_liftsBothContentsAboveTheScreens() {
        let bottom = FakeSource()
        let top = FakeSource()
        // The container holds its coordinator for the transition; releasing it ends the morph.
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top)
        withExtendedLifetime(coordinator) {
            XCTAssertTrue(bottom.contentView.superview !== bottom.containingView)
            XCTAssertTrue(top.contentView.superview !== top.containingView)
            XCTAssertTrue(top.contentView.isDescendant(of: container.view))
            XCTAssertEqual(bottom.updates.last?.0, .bottom)
            XCTAssertEqual(top.updates.last?.0, .top)
            XCTAssertEqual(self.renderer?.fractions.last, 0.0)
        }
    }

    func test_progress_reachesSourcesAndRenderer() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: bottom, top: top)
        coordinator.updateProgress(0.5, transition: .immediate, completion: {})
        XCTAssertEqual(top.updates.last?.1 ?? -1.0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(self.renderer?.fractions.last ?? -1.0, 0.5, accuracy: 0.0001)
    }

    // A pop is a push played backwards: at a quarter of the pop the top bar is still three quarters shown.
    func test_pop_fractionRunsDown() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Pop, bottom: bottom, top: top)
        coordinator.updateProgress(0.25, transition: .immediate, completion: {})
        XCTAssertEqual(top.updates.last?.1 ?? -1.0, 0.75, accuracy: 0.0001)
    }

    func test_complete_putsBothBack() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top)
        coordinator.complete()
        XCTAssertEqual(bottom.putBackCount, 1)
        XCTAssertEqual(top.putBackCount, 1)
        XCTAssertTrue(top.contentView.superview === top.containingView)
        XCTAssertNil(bottom.updates.last?.0)
        XCTAssertFalse(container.subnodes?.contains(where: { $0 is NavigationBarTransitionLayer }) ?? false)
    }

    // An interactive pop cancelled halfway ends through the same path (`animateCancel`'s completion calls
    // `endNavigationBarTransition`); a windowless test process cannot wait for that animation, so this ends it
    // directly after partial progress.
    func test_cancel_putsBothBack() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Pop, bottom: bottom, top: top)
        coordinator.updateProgress(0.5, transition: .immediate, completion: {})
        coordinator.endNavigationBarTransition()
        XCTAssertEqual(top.putBackCount, 1)
        XCTAssertTrue(bottom.contentView.superview === bottom.containingView)
        XCTAssertNil(top.updates.last?.0)
    }

    func test_missingSource_slides() {
        let bottom = FakeSource()
        let (_, _) = self.makeCoordinator(.Push, bottom: bottom, top: nil)
        XCTAssertTrue(bottom.contentView.superview === bottom.containingView)
        XCTAssertNil(self.renderer)
    }

    func test_rendererDeclining_putsBothBack() {
        defaultNavigationBarTransitionRenderer = { _, _ in
            return nil
        }
        let bottom = FakeSource()
        let top = FakeSource()
        let (_, _) = self.makeCoordinator(.Push, bottom: bottom, top: top)
        XCTAssertTrue(bottom.contentView.superview === bottom.containingView)
        XCTAssertTrue(top.contentView.superview === top.containingView)
    }

    // A container dropped mid-transition (split ↔ flat on an iPad resize or an iPhone Duo fold, a dismissed modal)
    // releases its coordinator without running the completion that ends the morph; the bars still get their contents
    // back.
    func test_coordinatorReleasedMidTransition_putsBothBack() {
        let bottom = FakeSource()
        let top = FakeSource()
        weak var weakCoordinator: NavigationTransitionCoordinator?
        var container: NavigationContainer?
        autoreleasepool {
            let (coordinator, coordinatorContainer) = self.makeCoordinator(.Push, bottom: bottom, top: top)
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            weakCoordinator = coordinator
            container = coordinatorContainer
        }
        XCTAssertNil(weakCoordinator)
        XCTAssertNotNil(container)
        XCTAssertEqual(bottom.putBackCount, 1)
        XCTAssertEqual(top.putBackCount, 1)
        XCTAssertTrue(top.contentView.superview === top.containingView)
        XCTAssertFalse(container?.subnodes?.contains(where: { $0 is NavigationBarTransitionLayer }) ?? false)
    }

    // Each lifted bar rides its own screen, clipped the way UIKit clips its matching views: the bottom bar between its
    // screen's leading edge and the top screen's, the top bar to its own screen. A push at 0.5 has the top screen at
    // 0.5 W and the bottom one at -0.3 W * 0.5.
    func test_liftedContents_rideTheirScreens_clippedAtTheTopScreensEdge() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            guard let topClip = top.contentView.superview, let bottomClip = bottom.contentView.superview else {
                XCTFail("not lifted")
                return
            }
            XCTAssertTrue(topClip.clipsToBounds)
            XCTAssertTrue(bottomClip.clipsToBounds)
            XCTAssertEqual(top.contentView.convert(top.contentView.bounds, to: container.view).minX, 195.0, accuracy: 0.5)
            XCTAssertEqual(bottom.contentView.convert(bottom.contentView.bounds, to: container.view).minX, -58.5, accuracy: 0.5)
            let topClipFrame = topClip.convert(topClip.bounds, to: container.view)
            XCTAssertEqual(topClipFrame.minX, 195.0, accuracy: 0.5)
            XCTAssertEqual(topClipFrame.width, 390.0, accuracy: 0.5)
            let bottomClipFrame = bottomClip.convert(bottomClip.bounds, to: container.view)
            XCTAssertEqual(bottomClipFrame.minX, -58.5, accuracy: 0.5)
            XCTAssertEqual(bottomClipFrame.maxX, 195.0, accuracy: 0.5)
        }
    }

    // With rounded cards the bottom bar is cut by the top card's shape, not by its straight edge: under the card's
    // rounded corner the bottom screen shows, so its bar must too. Cut straight, the corner showed that screen dimmed and
    // without its bar's backdrop, a darker patch at the incoming chat's top-left corner (Simulator C, 2026-12-17). The top bar is
    // held to the card's corners as well.
    func test_roundedCards_liftedContentsTakeTheTopCardsShape() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadius: 55.0)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            guard let topClip = top.contentView.superview else {
                XCTFail("not lifted")
                return
            }
            func bottomBarShows(_ point: CGPoint) -> Bool {
                return self.bottomBarShows(bottom, in: container, at: point)
            }
            XCTAssertTrue(bottomBarShows(CGPoint(x: 190.0, y: 10.0)), "left of the card")
            XCTAssertTrue(bottomBarShows(CGPoint(x: 197.0, y: 2.0)), "in the card's top-left corner")
            XCTAssertFalse(bottomBarShows(CGPoint(x: 197.0, y: 300.0)), "inside the card's straight edge")
            XCTAssertFalse(bottomBarShows(CGPoint(x: 260.0, y: 30.0)), "inside the card")
            XCTAssertTrue(topClip.clipsToBounds)
            XCTAssertEqual(topClip.layer.cornerRadius, 55.0, accuracy: 0.001)
            XCTAssertEqual(topClip.layer.cornerCurve, .continuous)
        }
    }

    // Square cards keep the straight cut, with nothing on the clips.
    func test_squareCards_keepTheStraightCut() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: bottom, top: top)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            XCTAssertNil(bottom.contentView.superview?.layer.mask)
            XCTAssertEqual(top.contentView.superview?.layer.cornerRadius ?? -1.0, 0.0)
        }
    }

    // On keyframes as well: the bottom bar's clip keeps its size and its place against the top card at every sample, so
    // its fixed cut-out stays on the card through the whole push.
    func test_roundedCards_tapPush_bottomClipRidesTheTopCard() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadius: 55.0, isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.animateCompletion(0.0, completion: {})
            let prefix = navigationBarTransitionKeyframeKeyPrefix
            guard let topClip = top.contentView.superview, let bottomClip = bottom.contentView.superview,
                  let topPositions = (topClip.layer.animation(forKey: prefix + "position") as? CAKeyframeAnimation)?.values as? [NSValue],
                  let bottomPositions = (bottomClip.layer.animation(forKey: prefix + "position") as? CAKeyframeAnimation)?.values as? [NSValue] else {
                XCTFail("no clip keyframes")
                return
            }
            XCTAssertGreaterThan(topPositions.count, 2)
            XCTAssertEqual(topPositions.count, bottomPositions.count)
            // A fixed size has nothing to animate (equal keyframes are not added): the model's holds throughout.
            XCTAssertNil(bottomClip.layer.animation(forKey: prefix + "bounds"), "a fixed size")
            let bottomWidth = bottomClip.layer.bounds.width
            let offsets = zip(topPositions, bottomPositions).map { topPosition, bottomPosition in
                let topMinX = topPosition.cgPointValue.x - 195.0
                let bottomMinX = bottomPosition.cgPointValue.x - bottomWidth / 2.0
                return topMinX - bottomMinX
            }
            for offset in offsets {
                XCTAssertEqual(offset, offsets[0], accuracy: 0.01)
            }
        }
    }

    // The cut-out is the card's own corner: radius 55 and continuous, as the card's layer draws it (`.continuous`). On its
    // diagonal a corner of radius 55 bends 16 pt in from each edge (circular or continuous alike), so the bar shows 12 pt
    // in and not 28 pt in: a radius under about 41 or over about 96 fails. One point below the top edge a continuous
    // corner starts 49.1 pt in (Apple's curve, PaintCode's reverse-engineered constants) and a circular one 44.6 pt in,
    // so 47 pt in shows the bar only with the continuous curve.
    func test_roundedCards_theCutOutIsTheCardsContinuousCorner() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadius: 55.0)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            guard let card = self.topCardFrame(top, in: container) else {
                XCTFail("not lifted")
                return
            }
            XCTAssertEqual(card.minX, 195.0, accuracy: 0.001)
            XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 12.0, y: 12.0)), "outside the arc")
            XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 28.0, y: 28.0)), "inside the arc")
            XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 47.0, y: 1.0)), "outside a continuous corner")
            XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 60.0, y: 1.0)), "past where the corner starts")
        }
    }

    // Per-corner radii (iPhone Duo's cover screen in portrait: 8 on the hinge side, 59 on the outer one): the top bar's clip
    // takes the card's radii, and the cut-out the top-left one, under the bars.
    func test_unevenCorners_theBarsTakeTheCardsLeadingRadius() throws {
        try XCTSkipUnless(CALayer.cornerRadiiSupported, "per-corner radii need the layer's private key")
        let radii = CornerRadii(topLeft: 8.0, topRight: 59.0, bottomLeft: 8.0, bottomRight: 59.0)
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadii: radii)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            guard let card = self.topCardFrame(top, in: container) else {
                XCTFail("not lifted")
                return
            }
            XCTAssertEqual(top.contentView.superview?.layer.cornerRadii, radii)
            XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 1.0, y: 1.0)), "outside an 8 pt arc")
            XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 6.0, y: 6.0)), "inside an 8 pt arc")
        }
    }

    // A pop shows the same cut-out: the leaving card's corner shows the bar of the screen it uncovers.
    func test_roundedCards_pop_theCutOutRidesTheLeavingCard() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Pop, bottom: bottom, top: top, screenCornerRadius: 55.0)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.4, transition: .immediate, completion: {})
            guard let card = self.topCardFrame(top, in: container) else {
                XCTFail("not lifted")
                return
            }
            XCTAssertGreaterThan(card.minX, 0.0)
            XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX - 5.0, y: 10.0)), "left of the card")
            XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 12.0, y: 12.0)), "in its corner")
            XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 28.0, y: 28.0)), "on the card")
        }
    }

    // A swipe moves the card every frame; the cut-out moves with it (the clip rides the card at a fixed size).
    func test_roundedCards_swipe_theCutOutStaysOnTheCard() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Pop, bottom: bottom, top: top, screenCornerRadius: 55.0)
        withExtendedLifetime(coordinator) {
            coordinator.trackInteractiveProgress(0.6)
            guard let driver = coordinator.progressDriverForTesting else {
                XCTFail("no driver")
                return
            }
            var cardEdges: [CGFloat] = []
            for _ in 0 ..< 6 {
                driver.tick(dt: 0.016)
                guard let card = self.topCardFrame(top, in: container) else {
                    XCTFail("not lifted")
                    return
                }
                cardEdges.append(card.minX)
                XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 12.0, y: 12.0)), "in its corner at \(card.minX)")
                XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 28.0, y: 28.0)), "on the card at \(card.minX)")
            }
            XCTAssertGreaterThan(Set(cardEdges).count, 3, "the card moved")
        }
    }

    // A rotation or a fold mid-swipe: the bars' layer takes the container's new size, and its clips the new height (they
    // read the layer's bounds), before the finger moves again.
    func test_containerResize_midSwipe_resizesTheBarsLayer() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            container.frame = CGRect(x: 0.0, y: 0.0, width: 844.0, height: 390.0)
            coordinator.containerSizeUpdated()
            guard let bottomClip = bottom.contentView.superview, let layerView = bottomClip.superview else {
                XCTFail("not lifted")
                return
            }
            XCTAssertEqual(layerView.frame, container.bounds)
            XCTAssertEqual(bottomClip.bounds.height, 390.0, accuracy: 0.001)
        }
    }

    // On keyframes too: the push baked again for the new size runs in a layer of that size.
    func test_containerResize_midPush_resizesTheBarsLayer() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.animateCompletion(0.0, completion: {})
            self.time.advance(by: 0.1)
            container.frame = CGRect(x: 0.0, y: 0.0, width: 844.0, height: 390.0)
            coordinator.containerSizeUpdated()
            guard let bottomClip = bottom.contentView.superview, let layerView = bottomClip.superview else {
                XCTFail("not lifted")
                return
            }
            XCTAssertEqual(layerView.frame, container.bounds)
            XCTAssertEqual(bottomClip.layer.bounds.height, 390.0, accuracy: 0.001)
        }
    }

    // A rotation mid-swipe lays the screens and the bars out for the new size where the finger holds them, at once:
    // the top screen at the same share of the new width, the top bar's clip on it. Before, the bars were laid out
    // against the screens' old frames until the finger's next frame.
    func test_containerResize_midSwipe_laysTheScreensOutAtTheNewSize() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadius: 55.0)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            XCTAssertEqual(coordinator.topNode.frame.minX, 195.0, accuracy: 0.5)
            container.frame = CGRect(x: 0.0, y: 0.0, width: 844.0, height: 390.0)
            coordinator.containerSizeUpdated()
            XCTAssertEqual(coordinator.topNode.frame, CGRect(x: 422.0, y: 0.0, width: 844.0, height: 390.0))
            guard let card = self.topCardFrame(top, in: container) else {
                XCTFail("not lifted")
                return
            }
            XCTAssertEqual(card.minX, 422.0, accuracy: 0.5)
            XCTAssertEqual(card.height, 390.0, accuracy: 0.001)
            XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX - 5.0, y: 10.0)), "left of the card")
            XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 28.0, y: 28.0)), "on the card")
            XCTAssertEqual(coordinator.shadowNodeForTesting.frame, coordinator.topNode.frame)
        }
    }

    // A rotation in the frames a caught push's keyframes still play (`catchBySwipe`'s swap) changes nothing: those
    // keyframes hold the screens until the cut, and the finger's spring lays them out at the new size on its first frame
    // after it (a ruling, 2026-12-18: one or two frames at the old size, against cutting the swap short).
    func test_containerResize_inACatchsSwap_waitsForTheFingersSpring() {
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.frameTiming = { (lastTargetTimestamp: nil, frameDuration: 1.0 / 120.0) }
            coordinator.animateCompletion(0.0, completion: {})
            self.time.advance(by: 0.05)
            coordinator.catchBySwipe(popTarget: 0.0)
            let caught = coordinator.topNode.frame
            container.frame = CGRect(x: 0.0, y: 0.0, width: 844.0, height: 390.0)
            coordinator.containerSizeUpdated()
            XCTAssertEqual(coordinator.topNode.frame, caught, "held until the cut")
            guard let driver = coordinator.progressDriverForTesting else {
                XCTFail("no driver")
                return
            }
            self.time.advance(by: 2.0 / 120.0)
            driver.displayLinkFrame(at: self.time.now)
            driver.displayLinkFrame(at: self.time.now + 1.0 / 120.0)
            XCTAssertEqual(coordinator.topNode.frame.size, container.bounds.size)
        }
    }

    // A rotation mid-push with rounded cards: the cut-out is the card's shape at the new size, both corners (here its
    // bottom-left one, at the new height).
    func test_roundedCards_containerResize_midPush_cutsTheNewCard() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadius: 55.0, isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.animateCompletion(0.0, completion: {})
            self.time.advance(by: 0.1)
            container.frame = CGRect(x: 0.0, y: 0.0, width: 844.0, height: 390.0)
            coordinator.containerSizeUpdated()
            guard let bottomClip = bottom.contentView.superview, let card = self.topCardFrame(top, in: container) else {
                XCTFail("not lifted")
                return
            }
            XCTAssertEqual(card.size, CGSize(width: 844.0, height: 390.0))
            XCTAssertEqual(bottomClip.layer.mask?.frame.size, bottomClip.bounds.size)
            XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 12.0, y: 12.0)), "outside the top-left arc")
            XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 28.0, y: 28.0)), "inside the top-left arc")
            XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 12.0, y: 378.0)), "outside the bottom-left arc")
            XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 28.0, y: 362.0)), "inside the bottom-left arc")
        }
    }

    // iPhone Duo's cover screen in landscape has 8 and 59 pt on its leading corners, one each way: the cut-out takes the
    // top-left one, under the bars, whichever it is.
    func test_landscapeCorners_theCutOutTakesTheTopLeftRadius() throws {
        try XCTSkipUnless(CALayer.cornerRadiiSupported, "per-corner radii need the layer's private key")
        for (radii, shows) in [
            (CornerRadii(topLeft: 8.0, topRight: 8.0, bottomLeft: 59.0, bottomRight: 59.0), false),
            (CornerRadii(topLeft: 59.0, topRight: 59.0, bottomLeft: 8.0, bottomRight: 8.0), true)
        ] {
            let bottom = FakeSource()
            let top = FakeSource()
            let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadii: radii)
            withExtendedLifetime(coordinator) {
                coordinator.updateProgress(0.5, transition: .immediate, completion: {})
                guard let card = self.topCardFrame(top, in: container) else {
                    XCTFail("not lifted")
                    return
                }
                XCTAssertEqual(top.contentView.superview?.layer.cornerRadii, radii)
                XCTAssertEqual(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 5.0, y: 3.0)), shows, "top-left \(radii.topLeft)")
            }
        }
    }

    // The screen's corners change mid-swipe (iPhone Duo's cover screen turned over, a fold): both cards, the shadow and
    // the bars take the new corners at once, and the cards' own corners come back at the end.
    func test_cornersUpdated_midSwipe_reroundTheCardsAndTheBars() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadius: 55.0)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            coordinator.screenCornerRadiiUpdated(CornerRadii(uniform: 30.0))
            XCTAssertEqual(coordinator.topNode.cornerRadius, 30.0, accuracy: 0.001)
            XCTAssertEqual(coordinator.bottomNode.cornerRadius, 30.0, accuracy: 0.001)
            XCTAssertEqual(top.contentView.superview?.layer.cornerRadius ?? 0.0, 30.0, accuracy: 0.001)
            XCTAssertEqual(coordinator.shadowNodeForTesting.layer.shadowPath?.contains(CGPoint(x: 12.0, y: 12.0)), true, "a 30 pt corner")
            guard let card = self.topCardFrame(top, in: container) else {
                XCTFail("not lifted")
                return
            }
            XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 5.0, y: 5.0)), "outside a 30 pt arc")
            XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 12.0, y: 12.0)), "inside a 30 pt arc")

            coordinator.complete()
            XCTAssertEqual(coordinator.topNode.cornerRadius, 0.0)
            XCTAssertFalse(coordinator.topNode.clipsToBounds)
        }
    }

    // On keyframes too: the bars' clips reach as far as the new corners need, baked again on the phase.
    func test_cornersUpdated_midPush_rebakesTheBars() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadius: 55.0, isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.animateCompletion(0.0, completion: {})
            self.time.advance(by: 0.1)
            coordinator.screenCornerRadiiUpdated(CornerRadii(uniform: 8.0))
            guard let bottomClip = bottom.contentView.superview, let card = self.topCardFrame(top, in: container),
                  let positions = (bottomClip.layer.animation(forKey: navigationBarTransitionKeyframeKeyPrefix + "position") as? CAKeyframeAnimation)?.values as? [NSValue] else {
                XCTFail("no clip keyframes")
                return
            }
            // Two screens' widths and the 8 pt corner's reach (16).
            XCTAssertEqual(bottomClip.bounds.width, 390.0 + 390.0 + 16.0, accuracy: 0.001)
            XCTAssertEqual(positions.last?.cgPointValue.x ?? 0.0, bottomClip.layer.position.x, accuracy: 0.001)
            XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: card.minX + 12.0, y: 12.0)), "inside an 8 pt card")
            XCTAssertEqual(coordinator.topNode.cornerRadius, 8.0, accuracy: 0.001)
        }
    }

    // Per corner, both ways: the cards take the cover screen's corners mid-swipe and give them back at the end.
    func test_cornersUpdated_toPerCornerRadii_areRestoredAtTheEnd() throws {
        try XCTSkipUnless(CALayer.cornerRadiiSupported, "per-corner radii need the layer's private key")
        let radii = CornerRadii(topLeft: 8.0, topRight: 59.0, bottomLeft: 8.0, bottomRight: 59.0)
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), screenCornerRadius: 55.0)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            coordinator.screenCornerRadiiUpdated(radii)
            XCTAssertEqual(coordinator.topNode.layer.cornerRadii, radii)
            XCTAssertEqual(coordinator.bottomNode.layer.cornerRadii, radii)
            coordinator.complete()
            XCTAssertEqual(coordinator.topNode.layer.cornerRadii?.isUniform, true)
            XCTAssertEqual(coordinator.topNode.cornerRadius, 0.0)
        }
    }

    // The cover screen turned over mid-swipe: its 8 and 59 pt corners swap sides, and the bars' cut-out takes the new
    // top-left corner (59 pt: a point 5 pt in from the card's corner shows the bar below; at 8 pt the card covers it).
    func test_cornersUpdated_perCornerToPerCorner_cutsTheNewCorners() throws {
        try XCTSkipUnless(CALayer.cornerRadiiSupported, "per-corner radii need the layer's private key")
        let hingeLeft = CornerRadii(topLeft: 8.0, topRight: 59.0, bottomLeft: 8.0, bottomRight: 59.0)
        let hingeRight = CornerRadii(topLeft: 59.0, topRight: 8.0, bottomLeft: 59.0, bottomRight: 8.0)
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadii: hingeLeft)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            guard let before = self.topCardFrame(top, in: container) else {
                XCTFail("not lifted")
                return
            }
            XCTAssertFalse(self.bottomBarShows(bottom, in: container, at: CGPoint(x: before.minX + 5.0, y: 3.0)), "an 8 pt corner")

            coordinator.screenCornerRadiiUpdated(hingeRight)
            XCTAssertEqual(coordinator.topNode.layer.cornerRadii, hingeRight)
            XCTAssertEqual(coordinator.bottomNode.layer.cornerRadii, hingeRight)
            guard let after = self.topCardFrame(top, in: container) else {
                XCTFail("not lifted")
                return
            }
            XCTAssertTrue(self.bottomBarShows(bottom, in: container, at: CGPoint(x: after.minX + 5.0, y: 3.0)), "a 59 pt corner")

            coordinator.complete()
            XCTAssertEqual(coordinator.topNode.layer.cornerRadii?.isUniform, true)
            XCTAssertEqual(coordinator.topNode.layer.cornerRadius, 0.0)
        }
    }

    // Per corner to one radius mid-swipe (a fold from the cover screen): the layers, not only the nodes' cached radius,
    // end with that radius on all four corners, and the end gives the screens their own back.
    // (Core Animation draws a layer's per-corner radii once they are set, and setting `cornerRadius` does not clear them.)
    func test_cornersUpdated_perCornerToUniform_leavesOneRadiusOnTheLayers() throws {
        try XCTSkipUnless(CALayer.cornerRadiiSupported, "per-corner radii need the layer's private key")
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: top, screenCornerRadii: CornerRadii(topLeft: 8.0, topRight: 59.0, bottomLeft: 8.0, bottomRight: 59.0))
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            coordinator.screenCornerRadiiUpdated(CornerRadii(uniform: 55.0))
            for node in [coordinator.topNode, coordinator.bottomNode] {
                XCTAssertEqual(node.layer.cornerRadii, CornerRadii(uniform: 55.0))
                XCTAssertEqual(node.layer.cornerRadius, 55.0, accuracy: 0.001)
            }
            XCTAssertEqual(top.contentView.superview?.layer.cornerRadii, CornerRadii(uniform: 55.0), "the top bar's clip")
            coordinator.complete()
            XCTAssertEqual(coordinator.topNode.layer.cornerRadii, CornerRadii(uniform: 0.0))
            XCTAssertEqual(coordinator.topNode.layer.cornerRadius, 0.0)
        }
    }

    // Per corner to square mid-swipe (the container minimized under it): the cards and the top bar's clip lose their
    // corners, the per-corner ones included.
    func test_cornersUpdated_perCornerToSquare_leavesNoCorners() throws {
        try XCTSkipUnless(CALayer.cornerRadiiSupported, "per-corner radii need the layer's private key")
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: top, screenCornerRadius: 55.0)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            coordinator.screenCornerRadiiUpdated(CornerRadii(topLeft: 8.0, topRight: 59.0, bottomLeft: 8.0, bottomRight: 59.0))
            coordinator.screenCornerRadiiUpdated(CornerRadii(uniform: 0.0))
            for node in [coordinator.topNode, coordinator.bottomNode] {
                XCTAssertEqual(node.layer.cornerRadii, CornerRadii(uniform: 0.0))
            }
            XCTAssertEqual(top.contentView.superview?.layer.cornerRadii, CornerRadii(uniform: 0.0), "the top bar's clip")
        }
    }

    // One radius, per corner, and the same radius again (the cover screen turned over and back): the nodes' cached radius
    // does not change on the way back, and the layers must still lose their per-corner radii.
    func test_cornersUpdated_backToTheSameRadius_leavesNoPerCornerRadii() throws {
        try XCTSkipUnless(CALayer.cornerRadiiSupported, "per-corner radii need the layer's private key")
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), screenCornerRadius: 55.0)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            coordinator.screenCornerRadiiUpdated(CornerRadii(topLeft: 8.0, topRight: 59.0, bottomLeft: 8.0, bottomRight: 59.0))
            coordinator.screenCornerRadiiUpdated(CornerRadii(uniform: 55.0))
            for node in [coordinator.topNode, coordinator.bottomNode] {
                XCTAssertEqual(node.layer.cornerRadii, CornerRadii(uniform: 55.0))
                XCTAssertEqual(node.layer.cornerRadius, 55.0, accuracy: 0.001)
            }
        }
    }

    // A transition whose screens are square (a sheet's, a minimized container's: no corners from the screen) stays square
    // when the screen's corners change under it.
    func test_cornersUpdated_squareScreens_staySquare() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadius: 0.0)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            coordinator.screenCornerRadiiUpdated(CornerRadii(uniform: 55.0))
            XCTAssertEqual(coordinator.topNode.layer.cornerRadius, 0.0)
            XCTAssertEqual(coordinator.bottomNode.layer.cornerRadius, 0.0)
            XCTAssertNil(top.contentView.superview?.layer.mask, "no card to cut")
            XCTAssertEqual(top.contentView.superview?.layer.cornerRadius ?? 0.0, 0.0)
        }
    }

    // A swipe: the progress chases the finger on UIKit's tracking spring, then a release springs on the interactive spring
    // starting at the finger's velocity (points per second over the width).
    func test_swipe_tracksOnTheTrackingSpring_andReleasesWithTheFingersVelocity() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Pop, bottom: bottom, top: top)
        withExtendedLifetime(coordinator) {
            coordinator.trackInteractiveProgress(0.3)
            guard let driver = coordinator.progressDriverForTesting else {
                XCTFail("no driver")
                return
            }
            XCTAssertEqual(driver.spring, .tracking)
            driver.tick(dt: 0.016)
            XCTAssertGreaterThan(coordinator.progress, 0.0)
            XCTAssertLessThan(coordinator.progress, 0.3)
            driver.tick(dt: 0.5)
            XCTAssertEqual(coordinator.progress, 0.3, accuracy: 0.001)

            let start = coordinator.progress
            var completed = false
            coordinator.animateCompletion(780.0, completion: {
                completed = true
            })
            XCTAssertNil(coordinator.progressDriverForTesting, "the release runs on the render server")
            let curve = NavigationSpringCurve(from: start, velocity: 2.0, target: 1.0, spring: .interactive, overshoots: false, rest: .progress)
            self.time.advance(by: 0.05)
            XCTAssertEqual(coordinator.progress, curve.value(at: 0.05), accuracy: 1e-6)
            self.time.advance(by: 2.0)
            XCTAssertTrue(completed)
            XCTAssertEqual(coordinator.progress, 1.0)
        }
    }

    func test_swipeCancel_springsBack() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Pop, bottom: bottom, top: top)
        withExtendedLifetime(coordinator) {
            coordinator.trackInteractiveProgress(0.2)
            guard let driver = coordinator.progressDriverForTesting else {
                XCTFail("no driver")
                return
            }
            driver.tick(dt: 0.5)
            let start = coordinator.progress
            var completed = false
            coordinator.animateCancel(velocity: -1.0, spring: .interactive, {
                completed = true
            })
            XCTAssertNil(coordinator.progressDriverForTesting, "the release runs on the render server")
            let curve = NavigationSpringCurve(from: start, velocity: -1.0, target: 0.0, spring: .interactive, overshoots: false, rest: .progress)
            self.time.advance(by: 0.05)
            XCTAssertEqual(coordinator.progress, curve.value(at: 0.05), accuracy: 1e-6)
            self.time.advance(by: 2.0)
            XCTAssertTrue(completed)
            XCTAssertEqual(coordinator.progress, 0.0)
        }
    }

    // The swipe never carries the screens past either end (a decision, 2026-10-14): tracking a finger at the end, a fast
    // release that finishes and a fast one that cancels all stop at the end instead of overshooting it, as UIKit's
    // underdamped interactive springs (damping 0.85) would.
    func test_swipe_neverOvershootsEitherEnd() {
        do {
            let (coordinator, _) = self.makeCoordinator(.Pop, bottom: FakeSource(), top: FakeSource())
            withExtendedLifetime(coordinator) {
                coordinator.trackInteractiveProgress(1.0)
                guard let driver = coordinator.progressDriverForTesting else {
                    XCTFail("no driver")
                    return
                }
                var maxProgress: CGFloat = 0.0
                for _ in 0 ..< 240 {
                    driver.tick(dt: 1.0 / 240.0)
                    maxProgress = max(maxProgress, coordinator.progress)
                }
                XCTAssertLessThanOrEqual(maxProgress, 1.0)
            }
        }
        do {
            let (coordinator, _) = self.makeCoordinator(.Pop, bottom: FakeSource(), top: FakeSource())
            withExtendedLifetime(coordinator) {
                coordinator.trackInteractiveProgress(0.6)
                guard let driver = coordinator.progressDriverForTesting else {
                    XCTFail("no driver")
                    return
                }
                driver.tick(dt: 0.5)
                var completed = false
                coordinator.animateCompletion(3000.0, completion: {
                    completed = true
                })
                var maxProgress: CGFloat = 0.0
                for _ in 0 ..< 480 {
                    self.time.advance(by: 1.0 / 240.0)
                    maxProgress = max(maxProgress, coordinator.progress)
                }
                XCTAssertTrue(completed)
                XCTAssertLessThanOrEqual(maxProgress, 1.0)
                XCTAssertEqual(coordinator.progress, 1.0)
            }
        }
        do {
            let (coordinator, _) = self.makeCoordinator(.Pop, bottom: FakeSource(), top: FakeSource())
            withExtendedLifetime(coordinator) {
                coordinator.trackInteractiveProgress(0.4)
                guard let driver = coordinator.progressDriverForTesting else {
                    XCTFail("no driver")
                    return
                }
                driver.tick(dt: 0.5)
                var completed = false
                coordinator.animateCancel(velocity: -6.0, spring: .interactive, {
                    completed = true
                })
                var minProgress: CGFloat = 1.0
                for _ in 0 ..< 480 {
                    self.time.advance(by: 1.0 / 240.0)
                    minProgress = min(minProgress, coordinator.progress)
                }
                XCTAssertTrue(completed)
                XCTAssertGreaterThanOrEqual(minProgress, 0.0)
                XCTAssertEqual(coordinator.progress, 0.0)
            }
        }
    }

    // A swipe back takes a running tap push over where it is and at the speed it has (measured against the native
    // reference app): the progress keeps its value and velocity and chases the swipe's target on the tracking spring,
    // the glass is told, and the push's own ending never runs. The swipe's target is a pop's progress.
    func test_catchBySwipe_takesARunningPushOverWhereItIs() {
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(coordinator) {
            coordinator.frameTiming = { (lastTargetTimestamp: nil, frameDuration: 1.0 / 120.0) }
            var pushCompleted = false
            coordinator.animateCompletion(0.0, completion: {
                pushCompleted = true
            })
            self.time.advance(by: 0.05)
            let curve = NavigationSpringCurve(from: 0.0, target: 1.0, spring: .noninteractive, rest: .progress)
            // Taken over where it will be when the swap lands: the next frame plus one of headroom.
            let cut = 0.05 + 2.0 / 120.0
            XCTAssertGreaterThan(curve.velocity(at: cut), 0.0)
            XCTAssertTrue(coordinator.canBeCaughtBySwipe)

            coordinator.catchBySwipe(popTarget: 0.0)
            guard let driver = coordinator.progressDriverForTesting else {
                XCTFail("no driver")
                return
            }
            XCTAssertTrue(coordinator.isInteractive)
            XCTAssertFalse(coordinator.animatingCompletion)
            XCTAssertFalse(coordinator.canBeCaughtBySwipe, "a swipe steers it now")
            XCTAssertEqual(self.renderer?.interactionBegins, 1)
            XCTAssertEqual(coordinator.progress, curve.value(at: cut), accuracy: 1e-6)
            XCTAssertEqual(driver.velocity, curve.velocity(at: cut), accuracy: 1e-6)
            XCTAssertEqual(driver.spring, .tracking)
            XCTAssertEqual(driver.target, 1.0)

            coordinator.trackInteractivePop(0.25)
            for _ in 0 ..< 240 {
                driver.tick(dt: 1.0 / 240.0)
            }
            self.time.advance(by: 1.0)
            XCTAssertEqual(coordinator.popProgress, 0.25, accuracy: 0.001)
            XCTAssertEqual(coordinator.progress, 0.75, accuracy: 0.001)
            XCTAssertFalse(pushCompleted)
        }
    }

    // Only a transition running on its own toward the top screen can be taken over: a tap push, or a pop springing back
    // after a cancelled swipe. A tap pop, a released swipe that finishes, and a swipe still steering cannot.
    func test_canBeCaughtBySwipe_onlyWhileRunningTowardTheTopScreen() {
        let (tapPop, _) = self.makeCoordinator(.Pop, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(tapPop) {
            tapPop.animateCompletion(0.0, completion: {})
            XCTAssertFalse(tapPop.canBeCaughtBySwipe)
        }
        let (swipe, _) = self.makeCoordinator(.Pop, bottom: FakeSource(), top: FakeSource())
        withExtendedLifetime(swipe) {
            swipe.trackInteractiveProgress(0.3)
            XCTAssertFalse(swipe.canBeCaughtBySwipe)
            swipe.animateCancel(velocity: 0.0, spring: .interactive, {})
            XCTAssertTrue(swipe.canBeCaughtBySwipe)
            swipe.catchBySwipe(popTarget: swipe.popProgress)
            XCTAssertFalse(swipe.canBeCaughtBySwipe)
            swipe.animateCompletion(500.0, completion: {})
            XCTAssertFalse(swipe.canBeCaughtBySwipe)
        }
        let (push, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(push) {
            push.animateCompletion(0.0, completion: {})
            self.step(push, 0.05)
            push.catchBySwipe(popTarget: 0.0)
            // Let go as a pop: the push runs back to its start, toward the bottom screen.
            push.animateCancel(velocity: 0.0, spring: .interactive, {})
            XCTAssertFalse(push.canBeCaughtBySwipe)
            XCTAssertEqual(self.renderer?.interactionEnds.last, false)
        }
    }

    // The renderer hosts the bars' own screen nodes in its capsules; it is told when its glass is gone, so that they go
    // back: at the transition's end when nothing lingers...
    func test_renderer_isEndedWhenTheTransitionEnds() {
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        guard let renderer = self.renderer else {
            XCTFail("no renderer")
            return
        }
        var completed = false
        coordinator.animateCompletion(0.0, completion: {
            completed = true
        })
        XCTAssertEqual(renderer.endCount, 0)
        for _ in 0 ..< 240 {
            self.step(coordinator, 1.0 / 120.0)
        }
        XCTAssertTrue(completed)
        XCTAssertEqual(renderer.endCount, 1)
    }

    // ...and at the end of its linger, not before.
    func test_renderer_isEndedWhenItsLingerEnds() {
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        guard let renderer = self.renderer else {
            XCTFail("no renderer")
            return
        }
        renderer.isGlassAnimating = true
        coordinator.animateCompletion(0.0, completion: {})
        for _ in 0 ..< 240 {
            self.step(coordinator, 1.0 / 120.0)
        }
        XCTAssertNotNil(container.lingeringNavigationBarTransitionLayerForTesting)
        XCTAssertEqual(renderer.endCount, 0)
        renderer.glassSettled?()
        XCTAssertNil(container.lingeringNavigationBarTransitionLayerForTesting)
        XCTAssertEqual(renderer.endCount, 1)
    }

    // The user's correction (2026-10-15): a bar's search field goes with its screen whether its bar leaves or arrives,
    // rather than holding its place and fading as UIKit's leaving field does. It stays in its bar's content (which rides
    // its screen, clipped by the other screen's edge) at its own opacity, with nothing animating it.
    func test_aSearchField_ridesItsScreenAtItsOwnOpacity() {
        let bottom = FakeSource(hasSearchField: true)
        let (push, _) = self.makeCoordinator(.Push, bottom: bottom, top: FakeSource(), isInteractive: false)
        withExtendedLifetime(push) {
            push.animateCompletion(0.0, completion: {})
            XCTAssertTrue(bottom.searchView?.superview === bottom.contentView)
            XCTAssertNil(bottom.searchView?.layer.animationKeys())
            XCTAssertEqual(bottom.searchView?.layer.opacity ?? -1.0, 1.0)
        }
        for leaving in [true, false] {
            let bottom = FakeSource(hasSearchField: !leaving)
            let top = FakeSource(hasSearchField: leaving)
            let field = leaving ? top : bottom
            let (pop, _) = self.makeCoordinator(.Pop, bottom: bottom, top: top, isInteractive: true)
            withExtendedLifetime(pop) {
                pop.updateProgress(0.4, transition: .immediate, completion: {})
                XCTAssertTrue(field.searchView?.superview === field.contentView, "leaving \(leaving)")
                XCTAssertEqual(field.searchView?.layer.opacity ?? -1.0, 1.0, "leaving \(leaving)")
            }
        }
    }

    // A bar that lays itself out while put back and interrupts the hold it was just given ends the linger before it
    // began: nothing is left registered as lingering.
    func test_aHoldInterruptedDuringPutBack_leavesNoLinger() {
        let top = FakeSource()
        top.interruptsHoldOnPutBack = true
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: FakeSource(), top: top, isInteractive: false)
        guard let renderer = self.renderer else {
            XCTFail("no renderer")
            return
        }
        renderer.isGlassAnimating = true
        coordinator.animateCompletion(0.0, completion: {})
        for _ in 0 ..< 240 {
            self.step(coordinator, 1.0 / 120.0)
        }
        XCTAssertEqual(top.holds, [true, false])
        XCTAssertNil(container.lingeringNavigationBarTransitionLayerForTesting)
        XCTAssertFalse(container.subnodes?.contains(where: { $0 is NavigationBarTransitionLayer }) ?? false)
    }

    // UIKit's capsules run on their own clock and outlive the screens' transition (measured: a swipe let go near the edge
    // morphs them for ~0.5 s after the screens settle). Glass still animating at the end stays above the bar the
    // transition ended on, which keeps its own glass hidden, until it settles; the other bar is put back as before.
    func test_glassStillAnimatingAtTheEnd_lingersAboveTheDestinationBar() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, isInteractive: false)
        guard let renderer = self.renderer else {
            XCTFail("no renderer")
            return
        }
        renderer.isGlassAnimating = true
        var completed = false
        coordinator.animateCompletion(0.0, completion: {
            completed = true
        })
        for _ in 0 ..< 240 {
            self.step(coordinator, 1.0 / 120.0)
        }
        XCTAssertTrue(completed)
        XCTAssertNil(coordinator.navigationBarTransitionLayer)
        guard let lingering = container.lingeringNavigationBarTransitionLayerForTesting else {
            XCTFail("no lingering glass")
            return
        }
        XCTAssertTrue(lingering.supernode === container)
        XCTAssertNotNil(renderer.rowView.superview)
        XCTAssertNil(renderer.backdropView.superview)
        XCTAssertEqual(top.holds, [true])
        XCTAssertEqual(top.putBackCount, 1)
        XCTAssertEqual(bottom.holds, [])
        XCTAssertEqual(bottom.putBackCount, 1)

        renderer.glassSettled?()
        XCTAssertNil(container.lingeringNavigationBarTransitionLayerForTesting)
        XCTAssertNil(lingering.supernode)
        XCTAssertNil(renderer.rowView.superview)
        XCTAssertEqual(top.holds, [true, false])
    }

    // A linger nobody ends (the glass never reports settling) ends by itself after 1.5 s of animation time: on the
    // transition's own clock, so Slow Animations stretch it as they stretch the glass.
    func test_lingeringGlass_endsByItselfAfterItsCap_inAnimationTime() {
        for factor in [1.0, 2.0] {
            self.time.factor = factor
            let bottom = FakeSource()
            let top = FakeSource()
            let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, isInteractive: false)
            self.renderer?.isGlassAnimating = true
            var ended = false
            coordinator.animateCompletion(0.0, completion: {
                ended = true
            })
            // To the push's end, where the linger starts.
            while !ended {
                self.time.advance(by: 1.0 / 120.0)
            }
            XCTAssertNotNil(container.lingeringNavigationBarTransitionLayerForTesting)
            self.time.advance(by: 1.45 * factor)
            XCTAssertNotNil(container.lingeringNavigationBarTransitionLayerForTesting, "factor \(factor)")
            self.time.advance(by: 0.1 * factor)
            XCTAssertNil(container.lingeringNavigationBarTransitionLayerForTesting, "factor \(factor)")
            XCTAssertEqual(top.holds, [true, false])
        }
    }

    // A touch on the bar (or a change of its content) hands the glass over at once; so does a new transition.
    func test_lingeringGlass_handsOverWhenInterruptedOrAnotherTransitionStarts() {
        do {
            let bottom = FakeSource()
            let top = FakeSource()
            let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, isInteractive: false)
            self.renderer?.isGlassAnimating = true
            coordinator.animateCompletion(0.0, completion: {})
            for _ in 0 ..< 240 {
                self.step(coordinator, 1.0 / 120.0)
            }
            XCTAssertNotNil(container.lingeringNavigationBarTransitionLayerForTesting)
            top.interrupted?()
            XCTAssertNil(container.lingeringNavigationBarTransitionLayerForTesting)
            XCTAssertEqual(top.holds, [true, false])
        }
        do {
            let bottom = FakeSource()
            let top = FakeSource()
            let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, isInteractive: false)
            self.renderer?.isGlassAnimating = true
            coordinator.animateCompletion(0.0, completion: {})
            for _ in 0 ..< 240 {
                self.step(coordinator, 1.0 / 120.0)
            }
            XCTAssertNotNil(container.lingeringNavigationBarTransitionLayerForTesting)
            let next = NavigationTransitionCoordinator(transition: .Push, isInteractive: false, isFlat: false, container: container, topNode: ASDisplayNode(), topNavigationBar: nil, topTransitionSource: nil, bottomNode: ASDisplayNode(), bottomNavigationBar: nil, bottomTransitionSource: nil, screenCornerRadii: CornerRadii(uniform: 0.0))
            withExtendedLifetime(next) {
                XCTAssertNil(container.lingeringNavigationBarTransitionLayerForTesting)
                XCTAssertEqual(top.holds, [true, false])
            }
        }
    }

    // The bar's title pill moving under the lingering glass (the chat header re-centred after the push) has the glass
    // re-read both bars at the transition's end, so that its capsules head for the pill's new place; the linger goes on.
    // Once it has ended, a late move asks nothing (issue #88).
    func test_lingeringGlass_followsAMovedTitlePill() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, isInteractive: false)
        guard let renderer = self.renderer else {
            XCTFail("no renderer")
            return
        }
        renderer.isGlassAnimating = true
        coordinator.animateCompletion(0.0, completion: {})
        for _ in 0 ..< 240 {
            self.step(coordinator, 1.0 / 120.0)
        }
        XCTAssertNotNil(container.lingeringNavigationBarTransitionLayerForTesting)
        let updates = renderer.fractions.count
        let titlePillMoved = top.titlePillMoved
        XCTAssertNotNil(titlePillMoved)
        titlePillMoved?()
        XCTAssertEqual(renderer.fractions.count, updates + 1)
        XCTAssertEqual(renderer.fractions.last, 1.0)
        XCTAssertNotNil(container.lingeringNavigationBarTransitionLayerForTesting)
        XCTAssertEqual(top.holds, [true])

        renderer.glassSettled?()
        XCTAssertNil(container.lingeringNavigationBarTransitionLayerForTesting)
        titlePillMoved?()
        XCTAssertEqual(renderer.fractions.count, updates + 1)
    }

    // A bar gone during the linger (the popped screen released) leaves nothing to re-read: a move hands over instead.
    func test_lingeringGlass_aMovedTitlePillWithABarGone_handsOver() {
        weak var released: FakeSource?
        let top = FakeSource()
        var lingeringContainer: NavigationContainer?
        autoreleasepool {
            let bottom = FakeSource()
            released = bottom
            let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, isInteractive: false)
            lingeringContainer = container
            self.renderer?.isGlassAnimating = true
            coordinator.animateCompletion(0.0, completion: {})
            for _ in 0 ..< 240 {
                self.step(coordinator, 1.0 / 120.0)
            }
            bottom.containingView.removeFromSuperview()
        }
        guard let renderer = self.renderer, let container = lingeringContainer else {
            XCTFail("no renderer")
            return
        }
        XCTAssertNotNil(container.lingeringNavigationBarTransitionLayerForTesting)
        XCTAssertNil(released)
        let updates = renderer.fractions.count
        top.titlePillMoved?()
        XCTAssertEqual(renderer.fractions.count, updates)
        XCTAssertNil(container.lingeringNavigationBarTransitionLayerForTesting)
        XCTAssertEqual(top.holds, [true, false])
    }

    // Settled glass, and a cancelled swipe: the bar it ends on is the top one.
    func test_lingeringGlass_onlyWhileAnimating_andOverTheBarTheTransitionEndsOn() {
        do {
            let bottom = FakeSource()
            let top = FakeSource()
            let (coordinator, container) = self.makeCoordinator(.Push, bottom: bottom, top: top, isInteractive: false)
            coordinator.animateCompletion(0.0, completion: {})
            for _ in 0 ..< 240 {
                self.step(coordinator, 1.0 / 120.0)
            }
            XCTAssertNil(container.lingeringNavigationBarTransitionLayerForTesting)
            XCTAssertEqual(top.holds, [])
        }
        do {
            let bottom = FakeSource()
            let top = FakeSource()
            let (coordinator, container) = self.makeCoordinator(.Pop, bottom: bottom, top: top)
            self.renderer?.isGlassAnimating = true
            coordinator.trackInteractiveProgress(0.3)
            self.step(coordinator, 0.5)
            coordinator.animateCancel(velocity: 0.0, spring: .interactive, {})
            // To the cancel's end, inside the linger's 1.5 s cap.
            for _ in 0 ..< 120 {
                self.step(coordinator, 1.0 / 120.0)
            }
            XCTAssertNotNil(container.lingeringNavigationBarTransitionLayerForTesting)
            XCTAssertEqual(top.holds, [true])
            XCTAssertEqual(bottom.holds, [])
        }
    }

    // UIKit's screen visuals: a black dim at 0.1 x progress over the lower screen, both screens as cards with the display's
    // corners, and the top card's shadow (radius 12, opacity 0.04, offset (0, -3)) constant through the transition.
    func test_screens_areUIKitsCards_overItsDim() {
        let bottom = FakeSource()
        let top = FakeSource()
        let (coordinator, _) = self.makeCoordinator(.Push, bottom: bottom, top: top, screenCornerRadius: 55.0)
        withExtendedLifetime(coordinator) {
            coordinator.updateProgress(0.5, transition: .immediate, completion: {})
            XCTAssertEqual(coordinator.dimNodeForTesting.alpha, 0.05, accuracy: 0.0001)
            XCTAssertEqual(coordinator.topNode.cornerRadius, 55.0)
            XCTAssertEqual(coordinator.bottomNode.cornerRadius, 55.0)
            XCTAssertTrue(coordinator.bottomNode.clipsToBounds)
            let shadow = coordinator.shadowNodeForTesting.layer
            XCTAssertEqual(shadow.shadowRadius, 12.0)
            XCTAssertEqual(shadow.shadowOpacity, 0.04, accuracy: 0.0001)
            XCTAssertEqual(shadow.shadowOffset, CGSize(width: 0.0, height: -3.0))
            XCTAssertEqual(coordinator.shadowNodeForTesting.alpha, 1.0)
            XCTAssertEqual(coordinator.shadowNodeForTesting.frame, coordinator.topNode.frame)
            XCTAssertEqual(shadow.shadowPath?.boundingBox.size, coordinator.topNode.frame.size)
            coordinator.complete()
            XCTAssertEqual(coordinator.bottomNode.cornerRadius, 0.0)
            XCTAssertFalse(coordinator.bottomNode.clipsToBounds)
        }
    }

    // The renderer's capsules run on their own springs from the start of a tap push (iOS 27 hands the destination
    // capsules over at once), and a swipe tells it where it ends: a finished pop on the bottom bar, a cancelled one on
    // the top bar.
    func test_renderer_hearsTheStart_andTheSwipesEnd() {
        let (push, _) = self.makeCoordinator(.Push, bottom: FakeSource(), top: FakeSource(), isInteractive: false)
        withExtendedLifetime(push) {
            XCTAssertEqual(self.renderer?.begins.count, 1)
            XCTAssertEqual(self.renderer?.begins.first?.isInteractive, false)
            XCTAssertEqual(self.renderer?.begins.first?.toTop, true)
        }

        let (cancelled, _) = self.makeCoordinator(.Pop, bottom: FakeSource(), top: FakeSource())
        withExtendedLifetime(cancelled) {
            XCTAssertEqual(self.renderer?.begins.first?.isInteractive, true)
            XCTAssertEqual(self.renderer?.begins.first?.toTop, false)
            cancelled.animateCancel(velocity: 0.0, spring: .interactive, {})
            XCTAssertEqual(self.renderer?.interactionEnds, [true])
        }

        let (finished, _) = self.makeCoordinator(.Pop, bottom: FakeSource(), top: FakeSource())
        withExtendedLifetime(finished) {
            finished.animateCompletion(500.0, completion: {})
            XCTAssertEqual(self.renderer?.interactionEnds, [false])
        }
    }
}
