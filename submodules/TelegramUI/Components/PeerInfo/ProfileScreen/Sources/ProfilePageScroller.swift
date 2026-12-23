import Foundation
import UIKit
import CoreList
import ProfileModel

/// The profile's page scrolls on CoreList's `PhysicsScrollEngine` (render-server motion design: `.keyframe` since plan
/// 3, the header baked on each flight). This view owns the engine and gives the page a small scroll-view-like surface: the
/// offset, writes that report a scroll as `contentOffset =` did, edges from the content height and the keyboard's inset,
/// the drag and release callbacks, and today's touch rules (a drag over a button scrolls, one over a switch or slider
/// does not; a touch on moving content lands on the content, never on a row sliding under it).
final class ProfilePageScroller: UIView {
    let engine = PhysicsScrollEngine()

    /// The content's host: the page's views go here, in content coordinates. Its bounds origin is the offset.
    var contentView: UIView {
        return self.engine.contentHost
    }

    var offset: CGFloat {
        return self.engine.offset
    }

    /// Where the content is on screen (the same as `offset` while stepped).
    var presentedOffset: CGFloat {
        return self.engine.presentedOffset
    }

    var isMoving: Bool {
        return self.engine.isMoving
    }

    var isScrollEnabled: Bool {
        get {
            return self.engine.isScrollEnabled
        }
        set {
            self.engine.isScrollEnabled = newValue
        }
    }

    var proposedDragOffset: CGFloat? {
        return self.engine.proposedDragOffset
    }

    var panGestureRecognizer: UIPanGestureRecognizer {
        return self.engine.panGestureRecognizer
    }

    /// Between the drag's begin and end.
    private(set) var isDragging = false

    /// The page's scroll velocity over its last frames (the hand-off to a pinned tab); reset when a drag begins.
    private(set) var velocity = ProfileScrollVelocity()

    var contentHeight: CGFloat = 0.0 {
        didSet {
            if self.contentHeight != oldValue {
                self.updateEdges()
            }
        }
    }

    /// The keyboard's overlap: the end edge moves by it, as `contentInset.bottom` did.
    var bottomInset: CGFloat = 0.0 {
        didSet {
            if self.bottomInset != oldValue {
                self.updateEdges()
            }
        }
    }

    var maxOffset: CGFloat {
        return max(0.0, self.contentHeight + self.bottomInset - self.bounds.height)
    }

    /// The end edge: a deceleration that reaches it bounces past it and back (a `UIScrollView`'s bounce), where the page
    /// itself ends (Settings, the edit page, a profile without tabs); off (the default), it stops dead there, where tabs
    /// are pinned at the end and today's profile turned its bounce off.
    var bouncesAtEnd = false {
        didSet {
            if self.bouncesAtEnd != oldValue {
                self.applyEdgeBehavior()
            }
        }
    }

    /// The top edge: bounces where no pull owns it (the edit page); off (the default), it stops dead there, where the
    /// pull's stretch and its return own the top.
    var bouncesAtTop = false {
        didSet {
            if self.bouncesAtTop != oldValue {
                self.applyEdgeBehavior()
            }
        }
    }

    private func applyEdgeBehavior() {
        self.engine.setEdgeBehavior(min: self.bouncesAtTop ? .bounce : .stop, max: self.bouncesAtEnd ? .bounce : .stop)
    }

    var onDidScroll: (() -> Void)?
    var onWillBeginDragging: (() -> Void)?
    var onDidEndDragging: (() -> Void)?
    /// A deceleration or a programmatic motion came to rest.
    var onMotionEnded: (() -> Void)?

    var releaseDecision: ((ScrollReleaseState) -> ScrollRelease)? {
        get {
            return self.engine.releaseDecision
        }
        set {
            self.engine.releaseDecision = newValue
        }
    }

    /// A flight starts, re-bakes, splices or ends (nil): the engine's, for the header's bake (`.keyframe`).
    var onFlightChanged: ((ScrollFlight?) -> Void)? {
        get {
            return self.engine.onFlightChanged
        }
        set {
            self.engine.onFlightChanged = newValue
        }
    }

    /// A touch braked the flight: the braked flight, on the same begin time, before the flight's end is reported.
    var onFlightBraked: ((ScrollFlight) -> Void)? {
        get {
            return self.engine.onFlightBraked
        }
        set {
            self.engine.onFlightBraked = newValue
        }
    }

    var dragMapping: ScrollDragMapping? {
        get {
            return self.engine.dragMapping
        }
        set {
            self.engine.dragMapping = newValue
        }
    }

    /// The host's say on whether the page's pan begins (after the switch/slider rule).
    var panShouldBegin: ((UIPanGestureRecognizer) -> Bool)?

    /// While the content moves (and no drag holds it), the view a touch at `point` (in this view's space) lands on
    /// instead of the content itself: the tabs' container, whose sideways pan then stays in the touch's chain.
    var movingTouchTarget: ((CGPoint) -> UIView?)?

    private var declaredMaxOffset: CGFloat?

    /// The parts of the page that VoiceOver's focus treats as covered: the navigation bar's height on top, the home
    /// indicator's (and the keyboard's) at the bottom.
    var accessibilityVisibleInsets: UIEdgeInsets = .zero
    /// The tabs' panes: VoiceOver's focus inside them goes to `onAccessibilityFocusInPanes` (the element's frame in this
    /// view's coordinates), not to the band rule.
    weak var accessibilityPaneView: UIView?
    var onAccessibilityFocusInPanes: ((CGRect) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)

        // Render-server flights (plan 3): the page's motion and the header baked on it play whatever the main thread
        // does. DEBUG: `TG_PROFILE_STEPPED=1` runs the page on main-thread steps instead (the stall proof's control).
        #if DEBUG
        self.engine.decelerationMode = ProcessInfo.processInfo.environment["TG_PROFILE_STEPPED"] == "1" ? .stepped : .keyframe
        #else
        self.engine.decelerationMode = .keyframe
        #endif
        self.engine.setEdgeBehavior(min: .stop, max: .stop)
        self.engine.panBeginsOverControls = true
        self.addSubview(self.engine.contentHost)
        self.engine.contentHost.frame = self.bounds

        self.engine.panShouldBegin = { [weak self] pan in
            return self?.shouldBeginPan(pan) ?? true
        }
        self.engine.onScroll = { [weak self] _ in
            self?.didScroll()
        }
        self.engine.onWillBeginDragging = { [weak self] in
            guard let self else {
                return
            }
            self.isDragging = true
            self.velocity.reset()
            self.onWillBeginDragging?()
        }
        self.engine.onDidEndDragging = { [weak self] in
            guard let self else {
                return
            }
            self.isDragging = false
            self.onDidEndDragging?()
        }
        self.engine.onDidEndDecelerating = { [weak self] in
            self?.onMotionEnded?()
        }
        self.updateEdges()

        NotificationCenter.default.addObserver(self, selector: #selector(self.accessibilityElementFocused(_:)), name: UIAccessibility.elementFocusedNotification, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.engine.tearDown()
    }

    override var frame: CGRect {
        didSet {
            if self.frame.size != oldValue.size {
                self.layoutContentHost()
            }
        }
    }

    override var bounds: CGRect {
        didSet {
            if self.bounds.size != oldValue.size {
                self.layoutContentHost()
            }
        }
    }

    private func layoutContentHost() {
        // The host's size follows; its bounds origin (the offset) is the engine's.
        let host = self.engine.contentHost
        host.bounds.size = self.bounds.size
        host.center = CGPoint(x: self.bounds.width / 2.0, y: self.bounds.height / 2.0)
        self.updateEdges()
    }

    private func updateEdges() {
        let maxOffset = self.maxOffset
        if self.declaredMaxOffset != maxOffset {
            self.declaredMaxOffset = maxOffset
            self.engine.setEdges(min: 0.0, max: maxOffset)
            // A `UIScrollView` clamps its offset into a smaller content at once; content at rest here does too (a drag
            // or a motion keeps its own course: the engine re-plans a motion against the new edge).
            if !self.isDragging, !self.engine.isMoving, self.engine.offset > maxOffset + 0.5 {
                self.engine.setOffset(maxOffset)
            }
        }
    }

    /// Writes the offset at once (any motion stops). `notifies`: report it as a scroll (`onDidScroll`), as an unguarded
    /// `contentOffset =` did. During a drag the drag goes on from the new offset, as a `UIScrollView`'s pan did (the
    /// engine's `setOffset` would end it: the next move would jump by the whole drag and the pull would lose it).
    func setOffset(_ offset: CGFloat, notifies: Bool = true) {
        if self.isDragging {
            self.engine.applyShift(offset - self.engine.offset)
            self.engine.reanchorDragToCurrentPosition()
        } else {
            self.engine.setOffset(offset)
        }
        if notifies {
            self.didScroll()
        }
    }

    /// UIKit's animated scroll (`setContentOffset(_:animated: true)`) to `offset`.
    func scroll(to offset: CGFloat) {
        self.engine.play(.scroll(target: offset))
    }

    func play(_ motion: ScrollMotion) {
        self.engine.play(motion)
    }

    /// Ends the drag at once, the finger still down, as today's profile did for its gallery (its pan off and on, as
    /// MediaGrid's rotation does): the release runs as a cancel's, through `releaseDecision`, and the rest of the touch
    /// moves nothing. Never from inside a drag frame (`onDidScroll` under the engine's drag): the release would run
    /// within it.
    func endDrag() {
        guard self.isDragging else {
            return
        }
        // The recognizer itself, not the engine's `isScrollEnabled`, whose setter halts first and, on a chain, ends the
        // drag its own way; the pan goes back to what it was.
        let pan = self.engine.panGestureRecognizer
        let isEnabled = pan.isEnabled
        pan.isEnabled = false
        pan.isEnabled = isEnabled
    }

    /// Stops any motion where the content is. Nothing moves under a finger, and a halt must not end its drag.
    func haltMotion() {
        if self.isDragging {
            return
        }
        self.engine.haltMotionInPlace()
    }

    private func didScroll() {
        self.velocity.note(offset: self.engine.offset, time: CACurrentMediaTime())
        self.onDidScroll?()
    }

    private func shouldBeginPan(_ pan: UIPanGestureRecognizer) -> Bool {
        // Where the touch began: the pan begins after its hysteresis, by which time the finger may have left a switch.
        let host = self.engine.contentHost
        let location = pan.location(in: host)
        let translation = pan.translation(in: host)
        if self.refusesPan(startingAt: CGPoint(x: location.x - translation.x, y: location.y - translation.y)) {
            return false
        }
        return self.panShouldBegin?(pan) ?? true
    }

    /// A drag that starts on a switch or a slider is theirs (a `UIScrollView`'s `touchesShouldCancel` exception); on any
    /// other control it scrolls the page. `point`: in the content host's coordinates. Not `isTracking`: iOS 27's
    /// `UISwitch` tracks through its own gesture recognizers (`UISwitchModernVisualElement`), not as a `UIControl`. A
    /// touch that caught the moving page never reached the control (the hit test gave it to the content): it scrolls.
    func refusesPan(startingAt point: CGPoint) -> Bool {
        if self.engine.lastTouchCaughtMovingContent {
            return false
        }
        let host = self.engine.contentHost
        var view = host.hitTest(point, with: nil)
        while let current = view, current !== host {
            if current is UISwitch || current is UISlider {
                return true
            }
            view = current.superview
        }
        return false
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if event?.type == .touches, !self.isHidden, self.isUserInteractionEnabled, self.point(inside: point, with: event), self.engine.isMoving, !self.isDragging {
            // The content's own host, not this view: the engine's pan sits on it and must see the touch to catch.
            return self.movingTouchTarget?(point) ?? self.engine.contentHost
        }
        return super.hitTest(point, with: event)
    }

    /// VoiceOver moved its focus: an element of the page outside its uncovered band scrolls into it, at once (a
    /// `UIScrollView` did this for its descendants; VoiceOver otherwise leaves its focus off the screen).
    @objc private func accessibilityElementFocused(_ notification: Notification) {
        guard !self.isDragging, self.isScrollEnabled, let element = notification.userInfo?[UIAccessibility.focusedElementUserInfoKey] as? NSObject, let (view, rect) = self.accessibilityFrame(of: element) else {
            return
        }
        if let panes = self.accessibilityPaneView, view.isDescendant(of: panes) {
            self.onAccessibilityFocusInPanes?(view.convert(rect, to: self))
            return
        }
        let rectInContent = view.convert(rect, to: self.engine.contentHost)
        guard let target = profileAccessibilityRevealOffset(elementMinY: rectInContent.minY, elementMaxY: rectInContent.maxY, offset: self.offset, viewportHeight: self.bounds.height, topInset: self.accessibilityVisibleInsets.top, bottomInset: self.accessibilityVisibleInsets.bottom, maxOffset: self.maxOffset) else {
            return
        }
        self.haltMotion()
        self.setOffset(target)
    }

    /// The element's view and frame in that view's coordinates, if it belongs to the page.
    private func accessibilityFrame(of element: NSObject) -> (UIView, CGRect)? {
        let content = self.engine.contentHost
        let view: UIView
        var rect: CGRect
        if let elementView = element as? UIView {
            view = elementView
            rect = elementView.bounds
        } else if let accessibilityElement = element as? UIAccessibilityElement, let container = accessibilityElement.accessibilityContainer as? UIView {
            view = container
            rect = accessibilityElement.accessibilityFrameInContainerSpace
            if rect.isEmpty, let window = container.window {
                rect = container.convert(accessibilityElement.accessibilityFrame, from: window.screen.coordinateSpace)
            }
        } else {
            return nil
        }
        guard view.isDescendant(of: content) else {
            return nil
        }
        return (view, rect)
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        let scrollsDown: Bool
        switch direction {
        case .down:
            scrollsDown = true
        case .up:
            scrollsDown = false
        default:
            return false
        }
        guard let target = profileAccessibilityPageTarget(offset: self.offset, scrollsDown: scrollsDown, viewportHeight: self.bounds.height, maxOffset: self.maxOffset) else {
            return false
        }
        self.scroll(to: target)
        UIAccessibility.post(notification: .pageScrolled, argument: nil)
        return true
    }
}

/// Sees each touch on the page as it lands, ahead of the scroll view's delay for its content, and never recognizes, so it
/// neither blocks nor delays another gesture: `onTouchDown` when a touch lands, `onTouchUp` when its last touch lifts or
/// is cancelled, whatever other gesture took the touches meanwhile (a drag's pull has taken over the settle by then).
final class ProfilePageTouchRecognizer: UIGestureRecognizer {
    var onTouchDown: (() -> Void)?
    var onTouchUp: (() -> Void)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        self.cancelsTouchesInView = false
        self.delaysTouchesBegan = false
        self.delaysTouchesEnded = false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }

    /// Never failed by another gesture beginning (the page's pan, the navigation's swipe back): a touch that stopped the
    /// settle always reports its lift, so the page never stays held where the touch stopped it.
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        self.onTouchDown?()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        self.touchesLifted(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        self.touchesLifted(event)
    }

    private func touchesLifted(_ event: UIEvent) {
        if let touches = event.touches(for: self), touches.contains(where: { $0.phase != .ended && $0.phase != .cancelled }) {
            return
        }
        self.onTouchUp?()
        self.state = .failed
    }
}

/// The page's content host (slice 2b). Its bounds origin carries the expanded photo's shift, which moves its subviews
/// off its own bounds: its hit test returns its subviews' hits without checking its bounds, and never itself, so a
/// shifted card stays tappable to its bottom and empty space falls through to the scroll view.
final class ProfilePageContentView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.isHidden || !self.isUserInteractionEnabled || self.alpha < 0.01 {
            return nil
        }
        for subview in self.subviews.reversed() {
            if let result = subview.hitTest(self.convert(point, to: subview), with: event) {
                return result
            }
        }
        return nil
    }
}

/// The page as its bake reads it (`ProfilePageMotion`).
extension ProfilePageScroller: ProfilePageMotionSurface {
    func layerNow() -> CFTimeInterval {
        return self.contentView.layer.convertTime(CACurrentMediaTime(), from: nil)
    }

    var clockLayer: CALayer? {
        return self.contentView.layer
    }
}
