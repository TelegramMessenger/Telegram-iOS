import XCTest
import UIKit
import AsyncDisplayKit
@testable import Display

/// A bar that takes part in transitions and holds its glass.
private final class ResizeSource: NavigationBarTransitionSource {
    let containingView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 100.0))
    let contentView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 100.0))
    var transitionContentFrameUpdated: ((CGRect) -> Void)?
    var holds: [Bool] = []

    init() {
        self.containingView.addSubview(self.contentView)
    }

    func takeView() -> NavigationBarTransitionTakeViewInfo? {
        return NavigationBarTransitionTakeViewInfo(containingView: self.containingView, contentView: self.contentView)
    }

    func putBack() {
        self.containingView.addSubview(self.contentView)
    }

    func updateTransition(role: NavigationBarTransitionRole?, fraction: CGFloat, transition: ContainedViewLayoutTransition) {
    }

    func holdGlass(_ held: Bool, interrupted: (() -> Void)?) -> Bool {
        self.holds.append(held)
        return true
    }
}

private final class ResizeRenderer: NavigationBarTransitionRenderer {
    let backdropView = UIView()
    let rowView = UIView()
    var isGlassAnimating = false
    var glassSettled: (() -> Void)?

    func update(size: CGSize, fraction: CGFloat, bottomFrame: CGRect, topFrame: CGRect, transition: ContainedViewLayoutTransition) {
    }

    func animate(size: CGSize, timeline: NavigationTransitionTimeline, bottomFrame: CGRect, topFrame: CGRect) {
    }
}

private final class SourcedController: ViewController {
    let source = ResizeSource()

    override var navigationBarTransitionSource: NavigationBarTransitionSource? {
        return self.source
    }

    init() {
        super.init(navigationBarPresentationData: nil)
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// The container's size or corners changing while the screens move: a rotation, a fold, iPhone Duo's cover screen
/// turned over (the same size with its corners swapped). Driven through `NavigationContainer.update(layout:)`, which
/// tells the transition before it lays the screens out at the new size.
final class NavigationContainerResizeTests: XCTestCase {
    private let time = ManualAnimationTime()
    private var renderer: ResizeRenderer?

    override func setUp() {
        super.setUp()
        self.time.attach()
        defaultNavigationBarTransitionRenderer = { [weak self] _, _ in
            let renderer = ResizeRenderer()
            renderer.isGlassAnimating = self?.glassAnimates ?? false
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

    private var glassAnimates = false

    private func layout(_ size: CGSize, deviceMetrics: DeviceMetrics = .iPhone13) -> ContainerViewLayout {
        return ContainerViewLayout(size: size, metrics: LayoutMetrics(widthClass: .compact, heightClass: .regular, orientation: nil), deviceMetrics: deviceMetrics, intrinsicInsets: UIEdgeInsets(), safeInsets: UIEdgeInsets(), reservedCorners: .none, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: nil, inputHeight: nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
    }

    private let portrait = CGSize(width: 390.0, height: 844.0)
    private let landscape = CGSize(width: 844.0, height: 390.0)

    private func tick(_ container: NavigationContainer, seconds: CGFloat) {
        let steps = Int((seconds * 240.0).rounded())
        for _ in 0 ..< steps {
            container.transitionCoordinatorForTesting?.progressDriverForTesting?.tick(dt: 1.0 / 240.0)
            self.time.advance(by: 1.0 / 240.0)
        }
    }

    /// A swipe back held at about a third of the way, the bars lifted.
    private func swipeHalfway() -> (NavigationContainer, SourcedController, SourcedController) {
        let a = SourcedController()
        let b = SourcedController()
        let container = NavigationContainer(isFlat: false, controllerRemoved: { _ in })
        container.frame = CGRect(origin: CGPoint(), size: self.portrait)
        container.update(layout: self.layout(self.portrait), canBeClosed: false, controllers: [a, b], transition: .immediate)
        container.interactivePopBegan(translation: 0.0, velocity: 300.0, time: 0.0)
        container.interactivePopChanged(translation: 117.0, velocity: 300.0, time: 0.1)
        self.tick(container, seconds: 0.5)
        return (container, a, b)
    }

    /// Whether the bottom bar shows at a point of the container: inside its clip and its clip's mask.
    private func bottomBarShows(_ bottom: ResizeSource, in container: NavigationContainer, at point: CGPoint) -> Bool {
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

    // A rotation mid-swipe: the screens are laid out for the new width where the finger holds them, and the bars on the
    // screens as they are then, the top card's cut-out included, before the finger moves again. Laid out against the
    // screens' old frames, the bars stood a frame where the old card was, and the screen kept its old offset.
    func test_rotationMidSwipe_laysTheScreensAndTheBarsOutForTheNewSize() {
        let (container, a, b) = self.swipeHalfway()
        guard let coordinator = container.transitionCoordinatorForTesting else {
            XCTFail("no swipe")
            return
        }
        let share = b.displayNode.frame.minX / self.portrait.width
        XCTAssertGreaterThan(share, 0.2)
        XCTAssertLessThan(share, 0.5)

        container.frame = CGRect(origin: CGPoint(), size: self.landscape)
        container.update(layout: self.layout(self.landscape), canBeClosed: false, controllers: [a, b], transition: .immediate)
        XCTAssertTrue(container.transitionCoordinatorForTesting === coordinator)

        XCTAssertEqual(b.displayNode.frame.minX, share * self.landscape.width, accuracy: 1.0)
        XCTAssertEqual(b.displayNode.frame.size, self.landscape)
        guard let topClip = b.source.contentView.superview, let bottomClip = a.source.contentView.superview else {
            XCTFail("not lifted")
            return
        }
        let card = topClip.convert(topClip.bounds, to: container.view)
        XCTAssertEqual(card.minX, b.displayNode.frame.minX, accuracy: 1.0)
        XCTAssertEqual(card.height, self.landscape.height, accuracy: 0.001)
        XCTAssertEqual(bottomClip.layer.mask?.frame.size, bottomClip.bounds.size)
        XCTAssertTrue(self.bottomBarShows(a.source, in: container, at: CGPoint(x: card.minX - 5.0, y: 10.0)), "left of the card")
        XCTAssertFalse(self.bottomBarShows(a.source, in: container, at: CGPoint(x: card.minX + 28.0, y: 28.0)), "on the card")
    }

    // The glass a push left lingering above its bar hands over at once when the container turns: laid out for the old
    // size, it stood where the bar was before the rotation until it settled.
    func test_rotation_endsALingeringGlass() {
        self.glassAnimates = true
        let a = SourcedController()
        let b = SourcedController()
        let container = NavigationContainer(isFlat: false, controllerRemoved: { _ in })
        container.frame = CGRect(origin: CGPoint(), size: self.portrait)
        container.update(layout: self.layout(self.portrait), canBeClosed: false, controllers: [a], transition: .immediate)
        container.update(layout: self.layout(self.portrait), canBeClosed: false, controllers: [a, b], transition: .animated(duration: 0.5, curve: .spring))
        // Past the push's spring (it rests at about 0.51 s), well before the glass's 1.5 s cap after it.
        self.tick(container, seconds: 1.0)
        XCTAssertNil(container.transitionCoordinatorForTesting)
        guard let lingering = container.lingeringNavigationBarTransitionLayerForTesting else {
            XCTFail("no lingering glass")
            return
        }
        XCTAssertEqual(b.source.holds, [true])

        container.frame = CGRect(origin: CGPoint(), size: self.landscape)
        container.update(layout: self.layout(self.landscape), canBeClosed: false, controllers: [a, b], transition: .immediate)
        XCTAssertNil(container.lingeringNavigationBarTransitionLayerForTesting)
        XCTAssertNil(lingering.supernode)
        XCTAssertEqual(b.source.holds, [true, false])
    }

    // The screen's corners change mid-swipe at the same size (iPhone Duo's cover screen turned over swaps its 8 and 59 pt
    // corners): the cards and the bars take the new corners. Here a device with other corners stands in for it.
    func test_cornersChangingMidSwipe_reroundTheCardsAndTheBars() {
        let (container, a, b) = self.swipeHalfway()
        let before = DeviceMetrics.iPhone13.screenCornerRadius
        XCTAssertEqual(b.displayNode.cornerRadius, before, accuracy: 0.001)

        container.update(layout: self.layout(self.portrait, deviceMetrics: .iPhone14Pro), canBeClosed: false, controllers: [a, b], transition: .immediate)
        let after = DeviceMetrics.iPhone14Pro.screenCornerRadius
        XCTAssertNotEqual(before, after)
        XCTAssertEqual(b.displayNode.cornerRadius, after, accuracy: 0.001)
        XCTAssertEqual(a.displayNode.cornerRadius, after, accuracy: 0.001)
        XCTAssertEqual(b.source.contentView.superview?.layer.cornerRadius ?? 0.0, after, accuracy: 0.001)
    }
}
