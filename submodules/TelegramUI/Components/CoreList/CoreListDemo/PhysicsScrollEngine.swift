import UIKit

/// `ScrollEngine` driving `CoreVirtualListView` via the owned `ScrollPhysics` core (`.stepped`
/// deceleration). Drives `contentHost.bounds.origin.y` exactly like a `UIScrollView`, so the list's
/// layout math is unchanged — only the driver differs. Touch only; trackpad and `.keyframe`
/// deceleration during virtualization are future increments.
public final class PhysicsScrollEngine: NSObject, ScrollEngine {
    /// Repeats the content's motion on mirror layers (`addContentMotionMirror`).
    private let host = ContentMotionHostView()
    private let core: PhysicsScrollCore
    private let pan = PhysicsPanGestureRecognizer(target: nil, action: nil)
    private var displayLink: CADisplayLink?
    /// Whether the pan recognized a drag this gesture (so a bare-tap touch-up can spring back without
    /// double-handling a real release, which `.ended`/`.cancelled` already handle).
    private var sawDrag = false

    /// Set when the pan was FORCED to `.began` rather than reaching it through hysteresis — by
    /// `shouldBeginImmediately` (a finger landing on moving content) or by `shouldReceive(event:)`
    /// (the trackpad finger-rest catch). Both are CATCHES, where translation and velocity are ~0 and
    /// the gesture is not a flick start, so neither feeds the `.began` drag sample.
    ///
    /// The trackpad half additionally needs a translation baseline: `pan.setTranslation(.zero, in:)`
    /// is silently ignored for indirect-scroll, so the recognizer's translation at our forced
    /// `.began` carries the STALE value from the prior gesture and never decrements — spurious
    /// `.changed` events would feed that value into `core.drag` and overscroll the list far past the
    /// catch position. We track our own baseline and subtract it in `.changed` so the drag math sees
    /// the delta SINCE the catch. That half stays trackpad-only through an explicit `isIndirect`
    /// conjunction rather than hiding in this flag's name. Cleared on `.ended`/`.cancelled`.
    private var beganWasForced = false
    private var trackpadTranslationBaseline: CGFloat = 0

    /// Whether the finger landed on MOVING content. Written by `noteTouchDown` and read by
    /// `shouldBeginImmediately` one statement later, both inside the recognizer's `touchesBegan`, so it
    /// cannot go stale between the two. It exists because those two steps now disagree about the
    /// present: the catch runs first, so a live `flight != nil || core.isDecelerating` re-read in
    /// `shouldBeginImmediately` would find the motion already stopped and never force the `.began` that
    /// absorbs the tap.
    private var caughtMovingContentAtTouchDown = false
    /// Whether the latest touch landed on moving content, which it stopped (`CoreVirtualListView.lastTouchCaughtMovingContent`).
    public var lastTouchCaughtMovingContent: Bool { caughtMovingContentAtTouchDown }

    /// Whether a touch landing now would catch moving content: a flight, a deceleration, or (a chain's pan) the chain's
    /// trailer moving, which counts as this pan's moving content (its own pan is the chain's: the chain's pan force-begins
    /// and absorbs the stopping tap, as the trailer's own pan did unchained; plan 4's review C1). One predicate for the
    /// touch-down catch (`noteTouchDown`) and the content host's hit test, which keeps such a touch from the rows.
    var touchWouldCatchMovingContent: Bool {
        let chainedTrailerMoving = leaderLink.map { $0.sharesDrag && ($0.trailer?.isChainedTrailer ?? false) && ($0.trailer?.isMoving ?? false) } ?? false
        return flight != nil || core.isDecelerating || chainedTrailerMoving
    }

    /// How a flick/bounce plays out after release. `.stepped` (default) integrates the physics on the
    /// main thread once per frame (the original behaviour); `.keyframe` precomputes the whole path and
    /// plays it as a render-server `CAKeyframeAnimation` on the host's `bounds.origin.y`, driving the
    /// shared `KeyframeFlight` so the list can re-base its coordinate mid-flight (rebake-and-splice).
    public enum DecelerationMode { case stepped, keyframe }
    /// Applies from the next release, with one exception: switched to `.keyframe` while a free deceleration runs
    /// `.stepped`, that deceleration becomes a keyframe flight on the path it was on (`handOffSteppedDeceleration`), so
    /// a host that steps only while it must (chat list v2, while the stories pull is on) does not leave the rest of a
    /// fling to the main thread. From inside a stepped frame (the host's scroll callback) it waits for that frame's step
    /// to finish. A stepped programmatic motion keeps its driver.
    public var decelerationMode: DecelerationMode = .stepped {
        didSet {
            guard oldValue == .stepped, decelerationMode == .keyframe, isSteppingFreeDeceleration else {
                return
            }
            if isInSteppedFrame {
                handsOffAfterSteppedFrame = true
            } else {
                handOffSteppedDeceleration()
            }
        }
    }
    /// A free deceleration is running on the stepping link (not a programmatic motion, not a flight).
    private var isSteppingFreeDeceleration: Bool {
        return steppedStateTime != nil && displayLink != nil && programmaticMotion == nil && flight == nil && core.isDecelerating
    }
    /// The layer-local time the core's stepped state describes: the release's, then each frame's target time. Nil when no
    /// stepped deceleration runs.
    private var steppedStateTime: CFTimeInterval?
    private var isInSteppedFrame = false
    private var handsOffAfterSteppedFrame = false

    // Keyframe-flight state (nil/zero unless a `.keyframe` deceleration is in flight). `flightGeneration`
    // is the ENGINE-owned cross-flight staleness guard (launch/re-emit/catch); `KeyframeFlight.generation`
    // counts rebakes WITHIN a flight only.
    private var flight: KeyframeFlight? {
        didSet {
            if flight == nil {
                deepChainLeader = nil
            }
        }
    }
    private var flightGeneration = 0
    /// What the ENGINE last wrote to `host.bounds.origin.y`. During a flight that value is the additive
    /// animation's BASE (parked at the trajectory's `finalOffset`), not a position — so if it ever
    /// differs from this, something outside the engine rebased the animation mid-flight. Diagnostic
    /// only; read by `FlightTrace`.
    private var expectedBoundsBase: CGFloat = 0
    /// Container rebases move the sampled position without moving content; subtract them so the
    /// opening samples describe real travel.
    private var cumulativeFlightShift: CGFloat = 0
    private var flightLaunchOffset: CGFloat = 0
    private var flightRebakes = 0
    /// Wall time of the release, and how many opening samples have been logged. A start-phase
    /// difference converges by the end of the path, so TOTAL travel and whole-flight profile are both
    /// blind to it — only the first frames show it.
    private var launchWallTime: CFTimeInterval = 0
    private var openingSamples = 0

    /// Log where the content is, relative to the release position, in the opening frames.
    /// `-[UIScrollView _endPanNormal:]` sets `lastUpdateTime = now - 1/maxFPS` and steps to `now`, so
    /// its FIRST deceleration step integrates exactly one display frame. `.stepped` inherits that from
    /// its display link's first callback; whether `.keyframe`'s baked path, begun at `localNow()`,
    /// hands off the same way is exactly what this measures.
    private func noteOpening(_ label: String, position: CGFloat) {
        guard FlightTrace.isEnabled, openingSamples < 6 else { return }
        openingSamples += 1
        FlightTrace.shared.log(String(format: "OPENING %@ #%d t=%.2fms moved=%.1f",
                                      label, openingSamples,
                                      (CACurrentMediaTime() - launchWallTime) * 1000,
                                      position - flightLaunchOffset))
    }
    static let flightKey = "listDecelerationFlight"

    /// Layer-LOCAL time (CLAUDE.md gotcha). Equals `CACurrentMediaTime()` only at default layer speed;
    /// reading it via `convertTime` keeps the flight sampler on CA's rendered position under slow-mo.
    private func localNow() -> CFTimeInterval { host.layer.convertTime(CACurrentMediaTime(), from: nil) }

    public override init() {
        core = PhysicsScrollCore(contentHost: host)
        super.init()
        pan.addTarget(self, action: #selector(handlePan(_:)))
        host.absorbsTouches = { [weak self] in self?.touchWouldCatchMovingContent ?? false }
        pan.onTouchDown = { [weak self] timestamp in
            self?.isTouchDown = true
            self?.noteTouchDown(at: timestamp)
        }
        pan.onTouchUp = { [weak self] in
            guard let self else { return }
            self.isTouchDown = false
            self.handleTouchUp()
            self.onTouchUp?()
        }
        // Grab the scroll the instant a finger lands on MOVING content (UIScrollView's no-deadzone feel).
        // The STOP already happened in `noteTouchDown`; what the forced `.began` adds is absorption —
        // because the engine grants no simultaneity, UIKit's plain exclusion FAILS the content
        // recognizer as the pan begins, so the stopping tap does not also fall through to the row. At
        // rest the closure is false → normal hysteresis, and the content recognizer wins on its own.
        //
        // It answers from the flag `noteTouchDown` captured, NOT from live motion state: by the time
        // UIKit consults this, one statement later, the catch has already nulled the motion.
        pan.shouldBeginImmediately = { [weak self] in
            guard let self else { return false }
            if self.caughtMovingContentAtTouchDown {
                self.beganWasForced = true             // a catch, not a flick start — see beganWasForced
            }
            return self.caughtMovingContentAtTouchDown
        }
        // `UIScrollView` sets this false on its own pan (measured, iOS 26.2); a freshly constructed
        // recognizer defaults to TRUE, which withholds every `UITouchPhaseEnded` from the views under
        // the list until this pan resolves. Row recognizers are unaffected — they receive touches
        // regardless of where hit-testing settles — but a `UIControl` inside a row reads its touch-up
        // from the view, and chat's inline bot keyboards put real `UIButton`s in the list
        // (`ChatMessageActionButtonsNode`); `ListViewImpl` delays none of them. Absorption does not
        // need it either: that works by failing the content RECOGNIZER through exclusion, and
        // `cancelsTouchesInView` still cancels the view's touch when this pan recognizes mid-drag.
        pan.delaysTouchesEnded = false
        pan.delegate = self
        host.addGestureRecognizer(pan)
        NotificationCenter.default.addObserver(self, selector: #selector(sceneActivationChanged(_:)),
                                               name: UIScene.willDeactivateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(sceneActivationChanged(_:)),
                                               name: UIScene.didActivateNotification, object: nil)
    }

    /// Touch-downs so far, and how many there had been when the host's scene last deactivated: the activation then
    /// lets go only of the touch sequence the pan held when the app left, never one a finger began on the way back.
    private var touchDownCount = 0
    private var touchDownCountAtDeactivation: Int?
    /// The pan is being let go of on a scene change. UIKit delivers its `.cancelled` inside `isEnabled = false`, so the
    /// flag is set only around that toggle, and the release it marks is at rest.
    private var releasesSceneCancelAtRest = false

    /// Defensive, for #127 (iOS 27.2 devices: after Home and back the chat did not scroll until it was reopened). The
    /// suspected cause, not observed on a device (the simulator resets the pan itself as the app resigns): a swipe Home
    /// starts on the list and the system takes the touch, and a pan left holding it, recognizing or failed, is not
    /// reset until that touch ends and takes no other finger meanwhile. So the pan lets go of its touch sequence as the
    /// host's scene deactivates, and again as it activates if no finger has come down since: a drag ends as
    /// `.cancelled` at rest (the system took it; flinging the content as the app leaves would move what the user comes
    /// back to), a failed pan's `reset()` reports the lift. A pan the host turned off (`isScrollEnabled`) stays off.
    /// Must stay synchronous: the app's main window lets go of every recognizer still holding a touch on the next turn
    /// (Display's `WindowTouchRelease`), which would otherwise cancel a drag with its velocity, before this at rest.
    @objc private func sceneActivationChanged(_ notification: Notification) {
        guard let scene = notification.object as? UIScene, scene === host.window?.windowScene else {
            return
        }
        // Debug Settings ▸ "Chat: CoreList scroll trace": the pan at every scene change, not only when it is let go of
        // below, so that one device trace of #127 shows whether the pan was holding a sequence (this fix's suspect) or
        // idle (then the cause is elsewhere, such as the navigation swipe-back every pan waits on).
        FlightTrace.shared.log("SCENE \(notification.name.rawValue) state=\(Self.traceName(pan.state)) "
            + "touches=\(pan.numberOfTouches) enabled=\(pan.isEnabled) touchDowns=\(touchDownCount) "
            + "atDeactivation=\(touchDownCountAtDeactivation.map(String.init) ?? "-")")
        // Written now: if the list then does not scroll, no gesture ends to write it.
        FlightTrace.shared.flush()
        if notification.name == UIScene.willDeactivateNotification {
            touchDownCountAtDeactivation = touchDownCount
        } else {
            let heldSinceDeactivation = touchDownCountAtDeactivation == touchDownCount
            touchDownCountAtDeactivation = nil
            guard heldSinceDeactivation else { return }
        }
        guard pan.isEnabled, pan.state != .possible || pan.numberOfTouches != 0 else {
            return
        }
        // Debug Settings ▸ "Chat: CoreList scroll trace": whether a device ever finds the pan holding a sequence here.
        FlightTrace.shared.log("SCENE-CANCEL \(notification.name.rawValue) state=\(Self.traceName(pan.state)) "
            + "touches=\(pan.numberOfTouches) offset=\(core.offset)")
        FlightTrace.shared.flush()
        releasesSceneCancelAtRest = true
        pan.isEnabled = false
        releasesSceneCancelAtRest = false
        // Back to the host's wish, which the cancel may have changed. (A chained trailer's pan is off: it never gets here.)
        pan.isEnabled = hostScrollEnabled
    }

    // MARK: - ScrollEngine

    public var onScroll: ((CGFloat) -> Void)? {
        get { core.onScroll }
        set { core.onScroll = newValue }
    }

    /// Published only in `.keyframe` mode, where the render server plays the trajectory.
    public var onFlightChanged: ((ScrollFlight?) -> Void)?
    public var onDidEndDecelerating: (() -> Void)?
    public var onWillBeginDragging: (() -> Void)?
    public var onDidEndDragging: (() -> Void)?
    /// A finger is on the content: from the pan's touch delivery (`onTouchDown`) to its lift, a failed pan's reset
    /// included. Not a drag: a touch that catches a flight ends it here, before any drag begins, and a drag's begin can
    /// be held by other recognizers' arbitration while the finger stays down.
    public private(set) var isTouchDown = false
    /// The finger lifted (after the engine's own lift handling: a caught overscroll's bounce has started by then).
    public var onTouchUp: (() -> Void)?
    public var shouldStopScrollingOnRelease: ((CGFloat) -> Bool)?
    public var panShouldBegin: ((UIPanGestureRecognizer) -> Bool)?
    /// The physics scroll position, advanced once per frame by whichever driver is running — NEVER a sample of
    /// the flight. Consumers may read this as many times as they like within a frame and get one coherent
    /// value; a consumer that reads it twice around its own work (the list does, three times per mutation
    /// pass) must not observe the scroll position moving underneath it. Sampling the flight here instead made
    /// every mid-flight `applyChanges` re-place the content where it was when the pass started — a backward
    /// lurch of `velocity × pass duration`, up to 185pt measured. See
    /// docs/superpowers/specs/2026-07-26-clock-free-mutation-pass-design.md.
    ///
    /// The instantaneous position is deliberately NOT exposed: `catchFlight` samples
    /// `flight.liveOffset(now: localNow())` directly, which is the one operation that genuinely needs it.
    public var offset: CGFloat { core.offset }
    public var contentHost: UIView { host }

    /// Makes `view` move exactly as the content does: every model write of the content host's `bounds.origin.y` and
    /// every animation of it (a `.keyframe` flight and its brake on the render server, a pass's viewport track) is
    /// repeated on its layer, where a follower placed from per-frame callbacks trails a render-server flight by the
    /// commit's frame or two. Give `view` the content host's frame in a shared superview and place its followers at
    /// their content positions (where they are with the content at offset 0).
    @discardableResult
    public func addContentMotionMirror(_ view: UIView) -> Bool {
        guard let layer = host.mirroringLayer else {
            return false
        }
        layer.addMirror(view.layer)
        return true
    }

    public func removeContentMotionMirror(_ view: UIView) {
        host.mirroringLayer?.removeMirror(view.layer)
    }

    /// Whether any driver is running. Exposed for the seam tests and for MediaGrid, which reads it to
    /// tell a fling from rest when it clamps, shifts or re-anchors the offset; the list reads motion
    /// state through `onFlightChanged` / the drag pair.
    public var isDecelerating: Bool { flight != nil || core.isDecelerating }

    /// Content in motion that no finger holds: a flight, a stepped deceleration or a stepped programmatic motion.
    public var isMoving: Bool { flight != nil || programmaticMotion != nil || core.isDecelerating }

    /// Where the content IS: during a flight its live offset now (the model is parked at the destination, so hit
    /// tests against model frames land there), else `offset`.
    public var presentedOffset: CGFloat {
        guard let f = flight else { return core.offset }
        return f.liveOffset(now: localNow())
    }

    /// Content springing back onto its min edge on its own (a bounce after a fling, a release past the edge), no finger
    /// holding it: moving, and presented above the edge. Today's profile screen hands a touch on such a pane to its own
    /// scroll view, as it did with a `UIScrollView` pane decelerating above its top (`PeerInfoScreen.hitTest`).
    public var isSpringingBackOntoMinEdge: Bool {
        guard isMoving, let min = core.edges.min else { return false }
        return presentedOffset < min
    }

    /// A drag that begins downward (the content would move down, toward and past its min edge), mostly vertical, with the
    /// content at or above its min edge does not begin, so an ancestor scroll view's pan takes it (default false). For a
    /// host inside such a scroll view: today's profile screen, whose pinned tab at its top hands a drag down to the page
    /// and unpins in one gesture (UIKit's nested scroll views never hand a drag over).
    public var yieldsDownwardDragsAtMinEdge = false

    /// The rule `yieldsDownwardDragsAtMinEdge` applies, at the pan's begin: `translation` in any fixed space (positive y:
    /// down), the content's `presentedOffset`.
    static func yieldsDragPastMinEdge(translation: CGPoint, presentedOffset: CGFloat, minEdge: CGFloat?) -> Bool {
        guard let minEdge, translation.y > 0.0, translation.y >= abs(translation.x) else {
            return false
        }
        return presentedOffset <= minEdge + 0.5
    }

    /// Lets the pan begin over a `UIControl` that is tracking the touch (default false: the control keeps it). Set
    /// by a host whose controls scroll with a drag, as a `UIScrollView` with `canCancelContentTouches` lets them: the
    /// pan's `cancelsTouchesInView` then cancels the control's touch when the drag begins.
    public var panBeginsOverControls = false
    /// Where the current release projects to. Exists for the seam tests and for nothing in
    /// production, which plays the baked trajectory rather than the analytic landing.
    var projectedRestOffset: CGFloat { core.projectedTarget() }
    /// `_fastScrollMultiplier` as the replica currently has it. Diagnostic.
    var decelerationVelocityScale: CGFloat { core.decelerationVelocityScale }
    var decelerationStreakCount: Int { core.decelerationStreakCount }
    var decelerationStreakReset: String { core.decelerationStreakReset }

    /// The finger landing — `-[UIScrollView _beginTrackingWithEvent:]`. A different moment from the pan
    /// beginning: it is where the repeated-flick streak is carried or expired, and where moving content
    /// is CAUGHT. Production reaches it through our own `pan.onTouchDown`; the A/B comparison view
    /// drives the engine from `UIScrollView.panGestureRecognizer`, whose touches never route through
    /// that pan, and calls this directly. Without that hookup the streak neither expires on a pause nor
    /// compounds (`_fastScrollStartMultiplier` stays 1), so the harness would understate our own
    /// multiplier and read as a physics difference that does not exist in the app.
    ///
    /// **The catch belongs here, in touch DELIVERY, and not in `handlePan(.began)`.** UIScrollView stops
    /// its deceleration in `_beginTrackingWithEvent:` for the same reason: a recognizer's `.began` is
    /// subject to gesture ARBITRATION, and this one cannot control who else is arbitrating. Any ancestor
    /// that declares `shouldBeRequiredToFailBy` for pans HOLDS our forced `.began` until that recognizer
    /// fails, and `NavigationContainer` declares exactly that for every `UIPanGestureRecognizer`
    /// (`Display/Source/Navigation/NavigationContainer.swift:202`, and `NavigationModalContainer:147`)
    /// — our pan IS one. Its `InteractiveTransitionGestureRecognizer` does not fail until the finger has
    /// travelled ~2pt off-axis, and for a dead-still finger not until it LIFTS, so with the catch on the
    /// `.began` path a tap on a flinging chat kept flying for the whole finger-down interval and stopped
    /// at the touch-UP. `onTouchDown`/`onTouchUp` are touch delivery, which arbitration cannot hold.
    ///
    /// Order within this method is load-bearing: `beginTouchTracking` decides the streak from the motion
    /// state, so it must run BEFORE the catch nulls that motion.
    func noteTouchDown(at timestamp: TimeInterval) {
        sawDrag = false
        touchDownCount &+= 1
        // Cleared at finger-down, which runs BEFORE `shouldBeginImmediately` is consulted. Clearing it
        // only on `.ended`/`.cancelled` would leak a stale `true` into the next gesture whenever a
        // forced begin was then denied by `gestureRecognizerShouldBegin` (a tracking UIControl), and
        // that gesture's natural `.began` would skip its drag sample.
        beganWasForced = false
        // UIKit passes `event.timestamp`, which shares CACurrentMediaTime's timebase.
        core.beginTouchTracking(at: timestamp)
        caughtMovingContentAtTouchDown = touchWouldCatchMovingContent
        // The chained trailer's rows read the trailer's catch (a list's selection), and its own pan, off while chained,
        // never sees this touch: the chain's catch is theirs too, written at every touch so none outlives the next
        // (a tap stopping a flinging Groups list opened the group under the finger; final review C1, 2026-11-17).
        if let link = leaderLink, link.sharesDrag, let trailer = link.trailer, trailer.isChainedTrailer {
            trailer.caughtMovingContentAtTouchDown = caughtMovingContentAtTouchDown
        }
        FlightTrace.shared.log("TOUCH-DOWN offset=\(core.offset) flight=\(flight != nil) decelerating=\(core.isDecelerating) "
            + "streak=\(core.decelerationStreakCount) multiplier=\(core.decelerationStreakMultiplier)")
        // A linked flight's other half may still be moving (the leader's ended at the hand-off): a touch here brakes it.
        if caughtMovingContentAtTouchDown || linkedPair != nil { catchMotionForFingerRest() }
        // A chain's trailer gliding on its own (its pan is the chain's): the touch stops it too.
        if let link = leaderLink, link.sharesDrag, let trailer = link.trailer, trailer.linkedPair == nil,
           trailer.flight != nil || trailer.core.isDecelerating {
            trailer.catchMotionForFingerRest()
        }
    }

    public func setOffset(_ y: CGFloat) {
        FlightTrace.shared.log("SET-OFFSET \(core.offset) -> \(y) flight=\(flight != nil) by \(FlightTrace.callers(6))")
        dissolveLinkedPairForHalt()
        // The list's one-viewport delta-clamp routes here; during a flight, catch first (plain catch —
        // the clamp is unreachable at realistic flick speeds, so a relaunch is unnecessary). After
        // halting the drivers (catchFlight removes the CA animation; stopDisplayLink invalidates the
        // sampling/stepping link), also idle the core's phase via `cancelDeceleration` so the post-
        // setOffset state is fully halted (not just driverless-with-stale-phase). Matches the
        // analogous `finalizeFlight` and TestScrollEngine.setOffset; required by the
        // 4c §4(b) halt idiom `engine.setOffset(engine.offset)`, where Tasks 4-6 (and the §4(b)
        // halt sites in CoreVirtualListView) rely on this call to halt motion fully.
        // The core idles first, so the flight's end the catch reports (`onFlightChanged(nil)`) finds it at rest.
        core.cancelDeceleration()
        if flight != nil { catchFlight() }
        stopDisplayLink()
        core.setOffset(y)
    }
    public func reanchorDragToCurrentPosition() {
        FlightTrace.shared.log("REANCHOR-DRAG offset=\(core.offset) by \(FlightTrace.callers(4))")
        core.reanchorDragToCurrentPosition()
    }

    /// Setting `false` first calls `haltMotionInPlace()`, then disables the pan (UIKit cancels a drag in progress). On a
    /// chained trailer it is a wish the chain reads (its pan is the chain's); on a chain's leader it also decides
    /// whether the link chains at all.
    public var isScrollEnabled: Bool {
        get { hostScrollEnabled }
        set {
            if isChainedTrailer {
                // The pan is the chain's: the host's wish is recorded for the chain to read. Turned off during a chained
                // drag (the host's own gesture: a pinch, a zoom, a selection), it ends that drag at rest.
                hostScrollEnabled = newValue
                if !newValue, let leader = trailerLink?.leader, leader.chainDrag != nil {
                    leader.endChainDrag()
                }
                return
            }
            if !newValue, chainDrag != nil {
                // A leader that stops scrolling ends its chained drag at rest, both hosts told.
                endChainDrag()
            }
            hostScrollEnabled = newValue
            if !newValue {
                haltMotionInPlace()
                // No touch reaches a disabled pan (`noteTouchDown` is its touch delivery), so none can catch: a catch kept
                // from an earlier touch would answer for every tap until the pan saw one again (a profile grid locked
                // below the pin dropped its taps). Hosts disable it for a lock, a pinch, a zoom or a selection, never
                // during a tap.
                caughtMovingContentAtTouchDown = false
            }
            pan.isEnabled = newValue
            // A link chains only while its leader can scroll: its trailer takes its own pan back, or gives it up.
            leaderLink?.trailer?.updateChainedPan()
        }
    }
    /// The host's `isScrollEnabled`, which the pan follows (the scene's touch reset returns to it).
    private var hostScrollEnabled = true

    public func haltMotionInPlace() {
        FlightTrace.shared.log("HALT offset=\(core.offset) flight=\(flight != nil) by \(FlightTrace.callers(4))")
        // Same teardown as `setOffset` minus the offset write: `catchFlight` already snaps the physics and
        // the layer model to the live position and removes the animation, so the content does not move.
        dissolveLinkedPairForHalt()
        core.cancelDeceleration()
        if flight != nil { catchFlight() }
        stopDisplayLink()
    }
    func syncToPresentedPosition() {
        // Exactly what a sampling tick does first: reseed the physics at the flight's live sample. The CA
        // animation is untouched, so the flight keeps playing — only the value the list reads becomes current.
        flight?.beginTick(now: localNow())
    }
    public func applyShift(_ dy: CGFloat) {
        if let chain = chainDrag, abs(core.offset - chain.boundary) <= 0.5 {
            // A chain's leader held at its boundary: a shift is the boundary moving (the host keeps its page pinned at
            // the new pin). The ceiling moves with it, and the drag's excess beyond it (the trailer's part) is kept.
            chainDrag = (chain.boundary + dy, chain.trailerMin)
            core.dragCeiling = chain.boundary + dy
        }
        if isChainedTrailer, let leader = trailerLink?.leader, let chain = leader.chainDrag,
           abs(leader.core.offset - chain.boundary) <= 0.5, (leader.core.proposedDragOffset ?? chain.boundary) > chain.boundary {
            // A chain's trailer shifted while the chain's drag holds its part (its library changed): that part, the
            // leader's proposal past the boundary, moves with it (plan 4's review I3). Only while there is such a part:
            // a host zeroing the trailer as the drag comes back below the boundary (MediaGrid's lock) is not the
            // chain's, and taking it would put the leader ahead of the finger (the fix wave's re-review N1).
            leader.core.shiftDragProposal(by: dy)
        }
        if flight != nil {
            // With two open edges this is a rigid coordinate translation and needs no re-emit. A finite
            // edge stays fixed while the offset moves, however, so its relative geometry changes and the
            // translated old bounce is no longer authoritative — unless the translated path still cannot
            // reach that edge, which `noteEdgesChanged` filters out.
            let changesShape = core.hasFiniteEdge
            cumulativeFlightShift += dy
            FlightTrace.shared.log("shift dy=\(dy) changesShape=\(changesShape)")
            host.bounds.origin.y += dy
            expectedBoundsBase += dy
            core.applyShiftPhysicsOnly(dy)
            flight?.noteShift(dy)
            // Republish: a consumer composing against the trajectory must learn the new base, or it
            // keeps positioning against where the flight WOULD have landed before the re-base.
            if let f = flight {
                onFlightChanged?(ScrollFlight(trajectory: f.trajectory,
                                              beginTime: f.startTime,
                                              coordinateShift: f.coordinateShift))
            }
            if changesShape {
                noteFlightEdgesChanged()
            }
        } else {
            cumulativeFlightShift += dy
            FlightTrace.shared.log("shift dy=\(dy) changesShape=n/a")
            core.applyShift(dy)
            programmaticMotion?.shift += dy
        }
    }
    public func setEdges(min: CGFloat?, max: CGFloat?) {
        let previousMin = core.edges.min
        if core.setEdges(min: min, max: max) {
            noteFlightEdgesChanged()
            replanProgrammaticMotion()
            if core.edges.min != previousMin {
                // A virtualized trailer declares its top only while its first row is loaded (and re-declares it after a
                // re-base): the chain's drag follows it, and a flight from deep on its way there carries on.
                if isChainedTrailer, let leader = trailerLink?.leader {
                    leader.chainTrailerTopChanged(to: chainTop)
                }
                promoteDeepChainFlightIfNeeded()
            }
        }
    }

    /// What a deceleration does at each finite edge: `.bounce` (the default, every list's) or `.stop`, dead on the
    /// edge (a `UIScrollView` with `bounces = false`; the flight reports `ScrollFlight.stopArrival`). A change during
    /// a flight re-bakes it if the edge can still reach its path.
    public func setEdgeBehavior(min: ScrollEdgeBehavior, max: ScrollEdgeBehavior) {
        if core.setEdgeBehavior(min: min, max: max) {
            noteFlightEdgesChanged()
            replanProgrammaticMotion()
        }
    }

    /// A host-owned drag: how a drag's proposed offset maps to the shown one, in place of UIKit's rubber band.
    /// Nil (every list's): the rubber band.
    public var dragMapping: ScrollDragMapping? {
        get { core.dragMapping }
        set { core.dragMapping = newValue }
    }

    /// A host-owned release, consulted exactly once per drag release, after `shouldStopScrollingOnRelease`, with
    /// the release as decided (`ScrollReleaseState`). Nil (every list's): `.automatic`.
    public var releaseDecision: ((ScrollReleaseState) -> ScrollRelease)?

    /// The engine's own pan. Exposed so a host can make IT wait (`require(toFail:)` declared by it, or another
    /// recognizer's `shouldBeRequiredToFailBy` answering true for it) and recognize it; never grant it simultaneity
    /// and never make another recognizer wait for it (the limbo gotcha, "Gestures and touches").
    public var panGestureRecognizer: UIPanGestureRecognizer { pan }

    /// The unbanded proposed offset (`dragStart − translation`, what `dragMapping.map` receives) while a drag is in
    /// progress; nil otherwise.
    public var proposedDragOffset: CGFloat? { isDragInProgress ? core.proposedDragOffset : nil }

    /// Between the pan's `.began` and its `.ended`/`.cancelled` (the core's phase can stay `.dragging` after a release
    /// that does not decelerate, so it cannot answer this).
    private var isDragInProgress = false

    /// An interactive catch (a touch on moving content) braked a flight: the braked flight, on the same begin time
    /// (its path cut at the stop), fired BEFORE `onFlightChanged(nil)`. A host that baked followers from the flight
    /// re-installs them from this one, so they stop where the content stops. Programmatic halts (`setOffset`,
    /// `haltMotionInPlace`, `tearDown`) do not brake and do not fire it.
    public var onFlightBraked: ((ScrollFlight) -> Void)?

    // MARK: - One flight over two engines (`ScrollFlightLink`)

    /// The link this engine leads / trails (weak: the host keeps it).
    weak var leaderLink: ScrollFlightLink?
    weak var trailerLink: ScrollFlightLink?
    /// A linked flight in progress, shared with the other engine.
    var linkedPair: LinkedFlightPair?

    struct LinkedLaunchPlan {
        let combined: Trajectory
        let parts: (leader: Trajectory, trailer: Trajectory, crossing: TimeInterval)
        let trailer: PhysicsScrollEngine
        let boundary: CGFloat
        let trailerMin: CGFloat
    }

    // MARK: The scroll chain's drag (plan 4: one pan over a leader and its trailer)

    /// This engine trails a link that shares the drag, with a leader that can scroll: its pan is off (the chain's leader
    /// drives it). A leader whose host turned scrolling off (the profile's media-only page, its holds) chains nothing.
    public var isChainedTrailer: Bool {
        guard trailerLink?.sharesDrag == true, let leader = trailerLink?.leader else {
            return false
        }
        return leader.hostScrollEnabled
    }

    /// Called when this engine joins or leaves a chain as its trailer (a link made or invalidated, its `sharesDrag`
    /// turned), `isChainedTrailer` already updated: a host whose `isScrollEnabled` depends on it (MediaGrid's lock, set
    /// before the link exists) sets it again.
    public var onChainMembershipChanged: (() -> Void)?
    /// `isChainedTrailer` as the host last heard it.
    private var reportedChainedTrailer = false

    /// The trailer's pan follows the chain: off while chained, its host's wish otherwise.
    func updateChainedPan() {
        pan.isEnabled = isChainedTrailer ? false : hostScrollEnabled
        if isChainedTrailer != reportedChainedTrailer {
            reportedChainedTrailer = isChainedTrailer
            onChainMembershipChanged?()
        }
    }

    /// The pan that drives this engine: its own, or its chain's leader's while chained (a host whose own gestures
    /// recognize alongside the engine's pan, such as MediaGrid's pinch, recognizes alongside this one).
    public var drivingPanGestureRecognizer: UIPanGestureRecognizer {
        if isChainedTrailer, let leader = trailerLink?.leader {
            return leader.pan
        }
        return pan
    }

    /// Whether this engine's declared min edge is its content's top, for a scroll chain it trails (default true). A
    /// virtualized trailer whose first loaded row is not its content's first (a chat's loaded history with newer
    /// messages still to load) declares its min so that it bounces there, but the chain must not cross it into the page:
    /// false makes the chain take the top as unknown, as deep in a list, until it is final (the chain crossed a chat's
    /// loaded top and unpinned the page before the newest messages loaded; final review I2, 2026-11-17).
    public var chainTopIsFinal = true {
        didSet {
            guard chainTopIsFinal != oldValue, core.edges.min != nil else {
                return
            }
            if isChainedTrailer, let leader = trailerLink?.leader {
                leader.chainTrailerTopChanged(to: chainTop)
            }
            promoteDeepChainFlightIfNeeded()
        }
    }
    /// The top a chain reads for this trailer: its declared min edge while that is final.
    private var chainTop: CGFloat? {
        return chainTopIsFinal ? core.edges.min : nil
    }

    /// A chained drag in progress (this engine leads): the boundary and the trailer's top.
    private var chainDrag: (boundary: CGFloat, trailerMin: CGFloat)?
    /// The chained drag's trailer top is the trailer's declared min edge; false: a virtual top (`armChainIfLinked`).
    private var chainTopIsKnown = true
    /// A trailer's flight released from deep in it with its top unknown (`releaseChain`): when its top is declared on the
    /// flight's path, the flight carries on into this leader (`promoteDeepChainFlightIfNeeded`). Cleared with the flight.
    private weak var deepChainLeader: PhysicsScrollEngine?
    private var deepChainBoundary: CGFloat = 0
    /// The tick's instant while `sampleTick` reports its sample (`onScroll`): what the list does in response (a re-base,
    /// a declared edge) happens at the tick's time, as the tick's own edge re-bakes do, not at the wall clock's.
    private var samplingNow: CFTimeInterval?
    /// This engine (a trailer) told its host a chained drag began.
    private var chainedDragReported = false
    /// The rest of a gesture whose chained drag ended early (a host's wish, an unlink) is ignored until it begins again.
    private var ignoresPanUntilBegan = false

    /// At a leader's `.began`: the chain's drag, when the link shares it. Returns the combined start when the leader
    /// holds at the boundary and the trailer is scrolled (the drag carries on from there).
    private func armChainIfLinked() -> CGFloat? {
        chainDrag = nil
        core.dragCeiling = nil
        guard let link = leaderLink, link.sharesDrag, let boundary = link.boundary, let trailer = link.trailer,
              core.offset <= boundary + 0.5 else {
            return nil
        }
        let atBoundary = abs(core.offset - boundary) <= 0.5
        let trailerMin: CGFloat
        if let declared = trailer.chainTop {
            trailerMin = declared
            chainTopIsKnown = true
        } else {
            // The trailer does not know its top (a virtualized list deep in its content, the first row not loaded): a
            // virtual top far above it, so the trailer takes the whole drag until its top is declared
            // (`chainTrailerTopChanged`). A re-base moves the trailer and the proposal together (`applyShift`), which keeps
            // the virtual top anchored to the content. Below the boundary the trailer counts as resting at its top.
            trailerMin = atBoundary ? trailer.core.offset - PhysicsScrollCore.sentinelDistance : trailer.core.offset
            chainTopIsKnown = false
        }
        chainDrag = (boundary, trailerMin)
        core.dragCeiling = boundary
        trailer.prepareForChainedDrag()
        let excess = trailer.core.offset - trailerMin
        return atBoundary && excess > 0.5 ? boundary + excess : nil
    }

    /// The trailer's top was declared, moved or withdrawn during a chained drag: the combined offset keeps
    /// `X − boundary = trailer − top`, so the drag carries on from where the finger is. A top withdrawn (its first row
    /// unloaded as the drag scrolled deeper) comes with a re-base of the trailer's coordinates, so the last top no longer
    /// marks where its content starts: it becomes an unknown top, a virtual one far above as at the arm, and the trailer
    /// takes the drag until its top is declared again (the last top kept handed the drag to the leader with the list
    /// hundreds of points from its top, Groups on Simulator B 2026-11-16).
    func chainTrailerTopChanged(to top: CGFloat?) {
        guard let chain = chainDrag, isDragInProgress else {
            return
        }
        guard let top else {
            guard chainTopIsKnown, let trailer = leaderLink?.trailer, abs(core.offset - chain.boundary) <= 0.5,
                  let proposed = core.proposedDragOffset else {
                return
            }
            let virtualTop = trailer.core.offset - PhysicsScrollCore.sentinelDistance
            chainDrag = (chain.boundary, virtualTop)
            chainTopIsKnown = false
            core.shiftDragProposal(by: chain.boundary + (trailer.core.offset - virtualTop) - proposed)
            return
        }
        chainTopIsKnown = true
        let delta = top - chain.trailerMin
        guard abs(delta) > 1e-9 else {
            return
        }
        chainDrag = (chain.boundary, top)
        if abs(core.offset - chain.boundary) <= 0.5, core.proposedDragOffset != nil {
            core.shiftDragProposal(by: -delta)
        }
    }

    /// The link's boundary moved (a layout moved the pin): a chained drag in progress takes it as its ceiling.
    func chainBoundaryChanged(to boundary: CGFloat?) {
        guard let chain = chainDrag, let boundary, abs(boundary - chain.boundary) > 1e-9 else {
            return
        }
        chainDrag = (boundary, chain.trailerMin)
        core.dragCeiling = boundary
    }

    /// After a leader's drag frame (the leader written first, its host's scroll callback run): the trailer shows the
    /// part of the combined offset past the boundary, or rests at its top.
    private func updateChainDrag() {
        guard let chain = chainDrag, let trailer = leaderLink?.trailer, let proposed = core.proposedDragOffset else {
            return
        }
        let excess = proposed - chain.boundary
        if excess > 0 {
            if trailer.hostScrollEnabled, abs(core.offset - chain.boundary) <= 0.5 {
                trailer.moveChained(to: chain.trailerMin + excess)
            }
        } else {
            trailer.moveChained(to: chain.trailerMin)
        }
    }

    /// A chained drag starts over this engine (a trailer): at rest, its physics takes the current viewport, as its own
    /// drag's start would (`PhysicsScrollCore.beginDrag`), for the rubber band past its edges (`moveChained`). An engine
    /// made before its size (a profile tab's list) kept a 1-point range otherwise, and barely moved past its end.
    func prepareForChainedDrag() {
        guard flight == nil, programmaticMotion == nil, !core.isDecelerating, !isDragInProgress else {
            return
        }
        refreshScale()
        core.refreshViewport()
    }

    /// The chain moves this engine (a trailer) to `offset` (its own rubber band past its edges), as a drag for its host.
    func moveChained(to offset: CGFloat) {
        let shown = core.rubberBanded(offset)
        guard chainedDragReported || abs(shown - core.offset) > 1e-9 else {
            return
        }
        if !chainedDragReported {
            chainedDragReported = true
            onWillBeginDragging?()
        }
        core.setOffset(shown)
        onScroll?(shown)
    }

    /// The chain's drag ended for this engine (a trailer): its host is told, and with `velocity` (points per second,
    /// offset-signed) it glides on its own (a bounce past an edge otherwise).
    func endChainedDrag(velocity: CGFloat, glides: Bool = true) {
        guard chainedDragReported else {
            return
        }
        chainedDragReported = false
        if glides {
            if abs(velocity) > 0.0 {
                play(.deceleration(velocity: velocity))
            } else {
                resumeBounceIfOverscrolled()
            }
        }
        onDidEndDragging?()
    }

    /// A chained drag's release (both engines `.keyframe`): decided once on the combined offset by this engine's (the
    /// leader's) release decision, and played as one motion over both (`ScrollFlightLink.mapped`).
    private func releaseChain(_ chain: (boundary: CGFloat, trailerMin: CGFloat), topIsKnown: Bool, trailer: PhysicsScrollEngine, recognizerVelocity: CGFloat) {
        let releasesAtRest = (shouldStopScrollingOnRelease?(recognizerVelocity) ?? false) || releasesSceneCancelAtRest
        let releaseVelocity: CGFloat = releasesAtRest ? 0.0 : recognizerVelocity
        let decelerates = core.endDrag(recognizerVelocity: releaseVelocity, at: CACurrentMediaTime())
        let excess = trailer.core.offset - chain.trailerMin
        let inTrailer = excess > 0.5
        let x = inTrailer ? chain.boundary + excess : core.offset
        let slope = inTrailer ? 1.0 : core.dragMappingSlope
        let axisVelocity = decelerates ? core.decelerationVelocity * slope : 0.0
        let contentVelocity = axisVelocity * core.decelerationVelocityScale * 1000.0
        // A trailer whose declared top is not final (`chainTopIsFinal` false; the chain's top is a virtual one far above)
        // bounces on that top as its own edge: the combined path's lower edge is it, so the motion stays in the trailer.
        // Its top is already declared, so no later declaration would re-bake the flight against it.
        let provisionalTop: CGFloat? = topIsKnown ? nil : trailer.core.edges.min.map { chain.boundary + ($0 - chain.trailerMin) }
        let lo = provisionalTop ?? core.edges.min ?? (x - PhysicsScrollCore.sentinelDistance)
        let hi = chain.boundary + ((trailer.core.rangeEdges.max ?? (trailer.core.offset + PhysicsScrollCore.sentinelDistance)) - chain.trailerMin)
        let behavior = (min: provisionalTop != nil ? trailer.core.edgeBehavior.min : core.edgeBehavior.min, max: trailer.core.edgeBehavior.max)
        func deceleration(_ velocity: CGFloat) -> Trajectory {
            return core.bakeDeceleration(from: x, velocity: velocity, min: lo, max: hi, behavior: behavior)
        }
        let overscrolled = x < lo - 0.5 || x > hi + 0.5
        let free = (decelerates || overscrolled) ? deceleration(axisVelocity) : nil
        let state = ScrollReleaseState(offset: x, velocity: contentVelocity, projectedRest: free?.finalOffset ?? x, dragVelocity: -releaseVelocity)
        let decision = releaseDecision?(state) ?? .automatic
        core.cancelDeceleration()
        func clamped(_ target: CGFloat) -> CGFloat {
            return Swift.min(Swift.max(target, lo), hi)
        }
        func stopping(_ path: Trajectory) -> Trajectory {
            return path.stoppingAt(min: behavior.min == .stop ? lo : nil, max: behavior.max == .stop ? hi : nil)
        }
        let path = chainReleasePath(decision: decision, from: x, free: free, overscrolled: overscrolled, deceleration: deceleration,
                                    clamped: clamped, stopping: stopping)
        trailer.endChainedDrag(velocity: 0.0, glides: false)
        if let path, path.samples.count >= 2, path.duration > 0 {
            let now = localNow()
            let trailerNow = trailer.host.layer.convertTime(now, from: host.layer)
            // Both halves carry this release's repeated-flick multiplier, so a re-bake of either keeps its speed.
            let vScale = core.decelerationVelocityScale
            let isFree: Bool
            switch decision {
            case .automatic, .motion(.deceleration):
                isFree = true
            default:
                isFree = false
            }
            func link(crossing: TimeInterval?, trailerLeads: Bool) {
                let pair = LinkedFlightPair(leader: self, trailer: trailer, boundary: chain.boundary, trailerMin: chain.trailerMin,
                                            crossingTime: crossing.map { now + $0 } ?? .infinity)
                pair.isChained = crossing == nil
                pair.trailerLeads = trailerLeads
                pair.isFreeDeceleration = isFree
                linkedPair = pair
                trailer.linkedPair = pair
            }
            // One crossing is a split (plan 4's review I4): the engine that moves first ends its half at the crossing,
            // so halts after it are each engine's own; before it, an edge change re-bakes both as one path.
            if isFree, path.samples[0].offset <= chain.boundary + 1e-9,
               let parts = ScrollFlightLink.split(path, boundary: chain.boundary, trailerMin: chain.trailerMin, vScale: vScale) {
                // From the leader's range on into the trailer: plan 1's split pair.
                let leaderMoves = installChainPart(parts.leader, now: now, vScale: vScale)
                let trailerMoves = trailer.installChainPart(parts.trailer, now: trailerNow, vScale: vScale)
                if leaderMoves && trailerMoves {
                    link(crossing: parts.crossing, trailerLeads: false)
                }
            } else if let parts = ScrollFlightLink.splitBack(path, boundary: chain.boundary, trailerMin: chain.trailerMin) {
                // From the trailer's content back into the leader's range.
                let leaderMoves = installChainPart(parts.leader, now: now, vScale: vScale)
                let trailerMoves = trailer.installChainPart(parts.trailer, now: trailerNow, vScale: vScale)
                if leaderMoves && trailerMoves {
                    link(crossing: parts.crossing, trailerLeads: true)
                }
            } else {
                // No crossing (one engine moves), or several (a spring around the boundary): one motion over both.
                let parts = ScrollFlightLink.mapped(path, boundary: chain.boundary, trailerMin: chain.trailerMin)
                let leaderMoves = installChainPart(parts.leader, now: now, vScale: vScale)
                let trailerMoves = trailer.installChainPart(parts.trailer, now: trailerNow, vScale: vScale)
                if leaderMoves && trailerMoves {
                    link(crossing: nil, trailerLeads: false)
                } else if !topIsKnown, trailerMoves, !leaderMoves {
                    // From deep in a trailer that does not know its top: it flies alone, and carries on into this leader
                    // if its top is declared on the way (`promoteDeepChainFlightIfNeeded`).
                    trailer.deepChainLeader = self
                    trailer.deepChainBoundary = chain.boundary
                }
            }
        }
        beganWasForced = false
        trackpadTranslationBaseline = 0
        onDidEndDragging?()
    }

    /// The chain's release motion in the combined coordinate for the leader's `decision` (`releaseChain`, and a deep
    /// trailer's flight carrying on into the leader).
    private func chainReleasePath(decision: ScrollRelease, from x: CGFloat, free: Trajectory?, overscrolled: Bool,
                                  deceleration: (CGFloat) -> Trajectory, clamped: (CGFloat) -> CGFloat,
                                  stopping: (Trajectory) -> Trajectory) -> Trajectory? {
        let timeScale = UIView.animationDurationFactor
        switch decision {
        case .automatic:
            return free
        case .stop:
            return overscrolled ? deceleration(0.0) : nil
        case .hostOwned:
            return nil
        case let .motion(motion):
            switch motion {
            case let .deceleration(velocity):
                return deceleration(velocity / 1000.0)
            case let .decelerationTo(target, velocity, fallback):
                return stopping(Trajectory.retargetedDeceleration(from: x, velocity: velocity / 1000.0, to: clamped(target), fallback: fallback, timeScale: timeScale))
            case let .spring(target, spring, velocity):
                return stopping(Trajectory.spring(from: x, velocity: velocity / 1000.0, to: clamped(target), spring: spring, timeScale: timeScale))
            case let .scroll(target):
                return stopping(Trajectory.scroll(from: x, to: clamped(target), timeScale: timeScale))
            }
        }
    }

    /// A trailer flying alone from deep in its content (`deepChainLeader`) has just declared its top: if the flight's
    /// path reaches it, the motion carries on into the leader, as a chained release from the trailer's content does
    /// (`splitBack`), re-baked from the trailer's live state with the leader's release decision; otherwise the trailer's
    /// own re-bake handles the edge.
    private func promoteDeepChainFlightIfNeeded() {
        guard let leader = deepChainLeader, let f = flight, let top = chainTop, isChainedTrailer,
              leader.leaderLink?.trailer === self, leader.flight == nil, !leader.isDragInProgress, !leader.core.isDecelerating,
              abs(leader.core.offset - deepChainBoundary) <= 0.5 else {
            return
        }
        let boundary = deepChainBoundary
        let now = samplingNow ?? localNow()
        f.beginTick(now: now)
        let velocity = core.decelerationVelocity
        guard core.isDecelerating, velocity < 0 else {
            return
        }
        let x = boundary + (core.offset - top)
        let lo = leader.core.edges.min ?? (x - PhysicsScrollCore.sentinelDistance)
        let hi = boundary + ((core.rangeEdges.max ?? (core.offset + PhysicsScrollCore.sentinelDistance)) - top)
        let behavior = (min: leader.core.edgeBehavior.min, max: core.edgeBehavior.max)
        func deceleration(_ velocity: CGFloat) -> Trajectory {
            return core.bakeDeceleration(from: x, velocity: velocity, min: lo, max: hi, behavior: behavior)
        }
        func clamped(_ target: CGFloat) -> CGFloat {
            return Swift.min(Swift.max(target, lo), hi)
        }
        func stopping(_ path: Trajectory) -> Trajectory {
            return path.stoppingAt(min: behavior.min == .stop ? lo : nil, max: behavior.max == .stop ? hi : nil)
        }
        let free = deceleration(velocity)
        let state = ScrollReleaseState(offset: x, velocity: velocity * core.decelerationVelocityScale * 1000.0,
                                       projectedRest: free.finalOffset, dragVelocity: 0.0)
        let decision = leader.releaseDecision?(state) ?? .automatic
        guard let path = leader.chainReleasePath(decision: decision, from: x, free: free, overscrolled: false,
                                                 deceleration: deceleration, clamped: clamped, stopping: stopping),
              let parts = ScrollFlightLink.splitBack(path, boundary: boundary, trailerMin: top) else {
            return
        }
        let leaderNow = leader.host.layer.convertTime(now, from: host.layer)
        let vScale = core.decelerationVelocityScale
        deepChainLeader = nil
        f.adoptFuture(parts.trailer, now: now)
        reemitFlightAnimation()
        guard leader.installChainPart(parts.leader, now: leaderNow, vScale: vScale) else {
            return
        }
        let pair = LinkedFlightPair(leader: leader, trailer: self, boundary: boundary, trailerMin: top,
                                    crossingTime: leaderNow + parts.crossing)
        pair.trailerLeads = true
        switch decision {
        case .automatic, .motion(.deceleration):
            pair.isFreeDeceleration = true
        default:
            pair.isFreeDeceleration = false
        }
        leader.linkedPair = pair
        linkedPair = pair
    }

    /// This engine's half of a chained motion, from `now` (this layer's time): a flight if it moves, else nothing.
    private func installChainPart(_ part: Trajectory, now: CFTimeInterval, vScale: CGFloat) -> Bool {
        haltMotionInPlace()
        guard let first = part.samples.first, part.samples.count >= 2, part.duration > 0,
              part.samples.contains(where: { abs($0.offset - first.offset) > 1e-6 }) else {
            return false
        }
        core.reseedDeceleration(offset: first.offset, velocity: first.velocity, vScale: vScale)
        installFlight(KeyframeFlight(core: core, trajectory: part, startTime: now, replan: nil), now: now)
        return true
    }

    /// Ends a chained drag at once, at rest (a trailer host's own gesture, an unlink): the release runs as a cancel would,
    /// and the rest of the gesture is ignored until the pan begins again.
    func endChainDrag() {
        guard chainDrag != nil, isDragInProgress else {
            return
        }
        releasesSceneCancelAtRest = true
        applyPanUpdate(state: .cancelled, translation: .zero, velocity: .zero, forced: false, isIndirect: false)
        releasesSceneCancelAtRest = false
        ignoresPanUntilBegan = true
        // UIKit's gesture ends too; its own cancel arrives inside the toggle and is ignored.
        pan.isEnabled = false
        pan.isEnabled = hostScrollEnabled
    }

    /// The trailer's side of the link's conditions: at rest on its min edge, scrollable, finite edges, `.keyframe`.
    private func linkedTrailerEdges() -> (min: CGFloat, max: CGFloat, maxBehavior: ScrollEdgeBehavior)? {
        guard decelerationMode == .keyframe, isScrollEnabled, flight == nil, !core.isDecelerating, !isDragInProgress,
              let lo = core.rangeEdges.min, let hi = core.rangeEdges.max, abs(core.offset - lo) <= 0.5 else {
            return nil
        }
        return (lo, hi, core.edgeBehavior.max)
    }

    /// The pair to bake for the core's released deceleration, if the link applies: moving toward the boundary from
    /// at or before it, with a trailer at rest on its top, and a combined path that passes the boundary.
    private func linkedLaunchPlan() -> LinkedLaunchPlan? {
        guard let link = leaderLink, let boundary = link.boundary, let trailer = link.trailer,
              decelerationMode == .keyframe, core.isDecelerating, core.decelerationVelocity > 0,
              core.offset <= boundary + 0.5, let trailerEdges = trailer.linkedTrailerEdges() else {
            return nil
        }
        let lo = core.edges.min ?? (core.offset - PhysicsScrollCore.sentinelDistance)
        let combined = core.bakeTrajectory(min: lo, max: boundary + (trailerEdges.max - trailerEdges.min),
                                           behavior: (core.edgeBehavior.min, trailerEdges.maxBehavior))
        guard let parts = ScrollFlightLink.split(combined, boundary: boundary, trailerMin: trailerEdges.min,
                                                 vScale: core.decelerationVelocityScale) else {
            return nil
        }
        return LinkedLaunchPlan(combined: combined, parts: parts, trailer: trailer, boundary: boundary,
                                trailerMin: trailerEdges.min)
    }

    private func launchLinked(_ plan: LinkedLaunchPlan) {
        let now = localNow()
        let pair = LinkedFlightPair(leader: self, trailer: plan.trailer, boundary: plan.boundary,
                                    trailerMin: plan.trailerMin, crossingTime: now + plan.parts.crossing)
        let leaderPart = plan.parts.leader
        if leaderPart.samples.count >= 2, leaderPart.duration > 0 {
            core.reseedDeceleration(offset: leaderPart.samples[0].offset, velocity: leaderPart.samples[0].velocity)
            installFlight(KeyframeFlight(core: core, trajectory: leaderPart, startTime: now, replan: nil), now: now)
        } else {
            settleWithoutFlight(at: leaderPart.finalOffset)
        }
        plan.trailer.installLinkedFlight(plan.parts.trailer, startTime: plan.trailer.host.layer.convertTime(now, from: host.layer),
                                         vScale: core.decelerationVelocityScale)
        linkedPair = pair
        plan.trailer.linkedPair = pair
    }

    /// A programmatic halt ends a linked flight. Before the hand-off the trailer has not moved yet, so a halt of the
    /// leader stops it too (it would otherwise start gliding on its own at the crossing); after it, each half is
    /// its own motion and only this one stops.
    private func dissolveLinkedPairForHalt() {
        guard let pair = linkedPair else { return }
        pair.dissolve()
        if pair.isChained {
            // One motion over both: a halt of either stops both.
            pair.other(than: self)?.haltMotionInPlace()
        } else if pair.trailerLeads {
            // Before the crossing a halt of the trailer also stops the leader waiting at the boundary (it would leave it
            // later with the trailer away from its top); a halt of the waiting leader leaves the trailer gliding on.
            if pair.trailer === self, let leader = pair.leader, leader.localNow() < pair.crossingTime {
                leader.haltMotionInPlace()
            }
        } else if pair.leader === self, localNow() < pair.crossingTime {
            pair.trailer?.haltMotionInPlace()
        }
    }

    /// The trailer's half of a linked flight, from `startTime` (its own layer time), with the leader's
    /// repeated-flick multiplier (`vScale`), so a re-bake of its own continues at the same on-screen speed.
    func installLinkedFlight(_ trajectory: Trajectory, startTime: CFTimeInterval, vScale: CGFloat = 1) {
        haltMotionInPlace()
        guard let first = trajectory.samples.first, trajectory.samples.count >= 2, trajectory.duration > 0 else { return }
        core.reseedDeceleration(offset: first.offset, velocity: first.velocity, vScale: vScale)
        installFlight(KeyframeFlight(core: core, trajectory: trajectory, startTime: startTime, replan: nil), now: startTime)
    }

    /// The other engine of a linked flight was touched: brake this one at the same stop (this layer's time).
    func catchLinkedFlight(stopTime: CFTimeInterval) {
        guard flight != nil else { return }
        core.cancelDeceleration()
        catchFlight(braking: true, stopTime: stopTime)
    }

    /// Before the hand-off, an edge change on either engine: re-bake the pair from the leader's live state (this is
    /// the leader; `now` its layer time) and re-emit both halves on their clocks. A path that no longer passes the
    /// boundary leaves the trailer at rest.
    func rebakeLinkedPair(now: CFTimeInterval) {
        guard let pair = linkedPair, let trailer = pair.trailer, let f = flight else {
            linkedPair?.dissolve()
            return
        }
        f.beginTick(now: now)
        let trailerNow = trailer.host.layer.convertTime(now, from: host.layer)
        if let trailerEdges = trailer.core.rangeEdges.min.flatMap({ lo in trailer.core.rangeEdges.max.map { (lo, $0) } }) {
            let lo = core.edges.min ?? (core.offset - PhysicsScrollCore.sentinelDistance)
            let combined = core.bakeTrajectory(min: lo, max: pair.boundary + (trailerEdges.1 - trailerEdges.0),
                                               behavior: (core.edgeBehavior.min, trailer.core.edgeBehavior.max))
            if let parts = ScrollFlightLink.split(combined, boundary: pair.boundary, trailerMin: trailerEdges.0,
                                                  vScale: core.decelerationVelocityScale) {
                f.adoptFuture(parts.leader, now: now)
                reemitFlightAnimation()
                if let tf = trailer.flight {
                    tf.adoptFuture(parts.trailer, now: trailerNow)
                    trailer.reemitFlightAnimation()
                }
                pair.crossingTime = now + parts.crossing
                return
            }
        }
        pair.dissolve()
        trailer.haltMotionInPlace()
        f.adoptFuture(core.bakeTrajectory(), now: now)
        reemitFlightAnimation()
    }

    /// Before the crossing of a pair whose trailer moves first (`splitBack`), an edge change on either: a free
    /// deceleration is re-baked as one path from the trailer's live state (this is the leader; `now` its layer time) and
    /// re-split; any other motion, or a path that no longer comes back, leaves the leader at the boundary and the trailer
    /// finishing on its own.
    func rebakeReverseLinkedPair(now: CFTimeInterval) {
        guard let pair = linkedPair, let trailer = pair.trailer, let tf = trailer.flight else {
            linkedPair?.dissolve()
            return
        }
        let trailerNow = trailer.host.layer.convertTime(now, from: host.layer)
        if pair.isFreeDeceleration, let lo = core.edges.min, let trailerMax = trailer.core.rangeEdges.max {
            tf.beginTick(now: trailerNow)
            let x = pair.boundary + (trailer.core.offset - pair.trailerMin)
            let combined = core.bakeDeceleration(from: x, velocity: trailer.core.decelerationVelocity, min: lo,
                                                 max: pair.boundary + (trailerMax - pair.trailerMin),
                                                 behavior: (core.edgeBehavior.min, trailer.core.edgeBehavior.max))
            if let parts = ScrollFlightLink.splitBack(combined, boundary: pair.boundary, trailerMin: pair.trailerMin),
               let f = flight {
                tf.adoptFuture(parts.trailer, now: trailerNow)
                trailer.reemitFlightAnimation()
                f.adoptFuture(parts.leader, now: now)
                reemitFlightAnimation()
                pair.crossingTime = now + parts.crossing
                return
            }
        }
        pair.dissolve()
        haltMotionInPlace()
    }

    /// A programmatic motion stepped on the main thread in `.stepped` mode: the baked path and its layer-local
    /// start. Nil otherwise (stopping the display link clears it).
    private(set) var programmaticMotion: ProgrammaticMotion?

    struct ProgrammaticMotion {
        var trajectory: Trajectory
        var start: CFTimeInterval
        /// Coordinate shifts (`applyShift`) since the path was baked, added to every sampled offset.
        var shift: CGFloat = 0
        let replan: ((CGFloat, CGFloat, TimeInterval) -> Trajectory)?
    }

    /// Plays `motion` from where the content is, without a drag: any motion is halted in place first, then the
    /// path is baked and played as a flight in `.keyframe` mode (published by `onFlightChanged`, caught and braked
    /// by a touch, re-planned on an edge change, finalized like a fling) or sampled once per display frame in
    /// `.stepped` mode (`onScroll` per frame, `onDidEndDecelerating` at the end). Targets are clamped into the
    /// edges. Springs and scrolls follow Slow Animations; decelerations do not, as released flights do not.
    /// A no-op while a drag is in progress.
    public func play(_ motion: ScrollMotion) {
        // The engine's own drag bracket, not the core's phase (a release too slow to decelerate leaves it `.dragging`).
        guard !isDragInProgress else { return }
        haltMotionInPlace()
        refreshScale()
        let start = core.offset
        let timeScale = UIView.animationDurationFactor
        let core = self.core
        func clamped(_ target: CGFloat) -> CGFloat {
            var value = target
            if let lo = core.edges.min { value = Swift.max(value, lo) }
            if let hi = core.rangeEdges.max { value = Swift.min(value, hi) }
            return value
        }
        switch motion {
        case let .deceleration(velocity):
            core.beginProgrammaticDeceleration(offset: start, velocity: velocity / 1000.0)
            if decelerationMode == .stepped {
                startSteppingLink()
                return
            }
            if let plan = linkedLaunchPlan() {
                launchLinked(plan)
                return
            }
            launchProgrammatic(core.bakeTrajectory(), replan: nil)
        case let .decelerationTo(target, velocity, fallback):
            launchProgrammatic(Trajectory.retargetedDeceleration(from: start, velocity: velocity / 1000.0, to: clamped(target),
                                                                 fallback: fallback, timeScale: timeScale),
                               replan: { offset, velocity, _ in
                Trajectory.retargetedDeceleration(from: offset, velocity: velocity, to: clamped(target),
                                                  fallback: fallback, timeScale: timeScale)
            })
        case let .spring(target, spring, velocity):
            launchProgrammatic(Trajectory.spring(from: start, velocity: velocity / 1000.0, to: clamped(target),
                                                 spring: spring, timeScale: timeScale),
                               replan: { offset, velocity, _ in
                Trajectory.spring(from: offset, velocity: velocity, to: clamped(target), spring: spring, timeScale: timeScale)
            })
        case let .scroll(target):
            launchProgrammatic(Trajectory.scroll(from: start, to: clamped(target), timeScale: timeScale),
                               replan: { [launch = self.localNow()] offset, _, now in
                Trajectory.scroll(from: offset, to: clamped(target), elapsed: Swift.max(0, now - launch), timeScale: timeScale)
            })
        }
    }

    private func launchProgrammatic(_ path: Trajectory, replan pathReplan: ((CGFloat, CGFloat, TimeInterval) -> Trajectory)?) {
        // A programmatic motion stops dead at a stopping edge it would cross (as a deceleration does).
        let core = self.core
        func stopping(_ path: Trajectory) -> Trajectory {
            return path.stoppingAt(min: core.edgeBehavior.min == .stop ? core.edges.min : nil,
                                   max: core.edgeBehavior.max == .stop ? core.rangeEdges.max : nil)
        }
        let trajectory = stopping(path)
        let replan = pathReplan.map { replan in
            return { (offset: CGFloat, velocity: CGFloat, now: TimeInterval) -> Trajectory in
                return stopping(replan(offset, velocity, now))
            }
        }
        guard let first = trajectory.samples.first, trajectory.samples.count >= 2, trajectory.duration > 0 else {
            settleWithoutFlight(at: trajectory.finalOffset)
            return
        }
        // Every reader sees a programmatic flight as a deceleration (`isDecelerating`, the catch, the rebake).
        core.reseedDeceleration(offset: first.offset, velocity: first.velocity)
        let now = localNow()
        switch decelerationMode {
        case .keyframe:
            installFlight(KeyframeFlight(core: core, trajectory: trajectory, startTime: now, replan: replan), now: now)
        case .stepped:
            stopDisplayLink()
            programmaticMotion = ProgrammaticMotion(trajectory: trajectory, start: now, replan: replan)
            let link = CADisplayLink(target: self, selector: #selector(programmaticStep(_:)))
            if #available(iOS 15.0, *), let r = maxRefreshRange() {
                link.preferredFrameRateRange = r
            }
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    @objc private func programmaticStep(_ link: CADisplayLink) {
        stepProgrammaticMotion(at: host.layer.convertTime(link.targetTimestamp, from: nil))
    }

    /// One `.stepped` frame of a programmatic motion at layer-local `time` (the display link's; tests call it).
    func stepProgrammaticMotion(at time: CFTimeInterval) {
        guard let motion = programmaticMotion else { return }
        let elapsed = time - motion.start
        if elapsed >= motion.trajectory.duration {
            stopDisplayLink()
            core.setOffset(motion.trajectory.finalOffset + motion.shift)
            core.cancelDeceleration()
            core.noteDecelerationEnded()
            onScroll?(core.offset)
            onDidEndDecelerating?()
            return
        }
        core.setOffset(motion.trajectory.offset(at: elapsed) + motion.shift)
        onScroll?(core.offset)
    }

    /// An edge change during a `.stepped` programmatic motion re-plans its remaining path from where the content is
    /// (the same rule a keyframe flight's re-bake uses), so it never runs on past a new edge.
    private func replanProgrammaticMotion() {
        guard var motion = programmaticMotion, let replan = motion.replan else { return }
        let now = localNow()
        let elapsed = now - motion.start
        let velocity = motion.trajectory.velocity(at: elapsed)
        motion.trajectory = replan(core.offset, velocity, now)
        motion.start = now
        motion.shift = 0
        programmaticMotion = motion
    }
    func containerOrigin(windowHeight: CGFloat, topLoaded: Bool, bottomLoaded: Bool) -> CGFloat {
        core.containerOrigin(windowHeight: windowHeight, topLoaded: topLoaded, bottomLoaded: bottomLoaded)
    }

    // MARK: - Driver

    /// Route a declared-edge change (or a coordinate re-base against a fixed edge) into the live flight.
    /// `noteEdgesChanged` ignores a change that cannot reach its baked path — that flight keeps playing the
    /// animation it already has, so the generation bump is gated on an invalidation ACTUALLY being pending:
    /// bumping it unconditionally would kill the completion block of an animation we then never replace.
    private func noteFlightEdgesChanged() {
        guard let flight else { return }
        flight.noteEdgesChanged()
        if flight.hasPendingEdgeRebake { flightGeneration &+= 1 }
    }

    @objc private func handlePan(_ gr: UIPanGestureRecognizer) {
        applyPanUpdate(state: gr.state,
                       translation: gr.translation(in: host),
                       velocity: gr.velocity(in: host),
                       forced: beganWasForced,
                       isIndirect: pan.isIndirectScroll)
    }

    /// The gesture→physics seam, split out of `handlePan` so it can be driven from a synthetic event
    /// list — no recognizer, no window, no display link. This is the layer the short-flick defect
    /// lived in, and it had no coverage precisely because it was welded to `UIPanGestureRecognizer`.
    ///
    /// `translation` is points, `velocity` points/SECOND (both recognizer-space, finger-signed).
    /// `forced` marks a pan that was force-begun on moving content rather than reaching `.began`
    /// through hysteresis. `isIndirect` is passed IN rather than read off the recognizer: a
    /// `PhysicsPanGestureRecognizer` that has received no touches reports `isIndirectScroll == true`,
    /// so reading it here would hand a synthetic gesture the trackpad rubber-band coefficient.
    func applyPanUpdate(state: UIGestureRecognizer.State, translation: CGPoint,
                        velocity: CGPoint, forced: Bool, isIndirect: Bool) {
        FlightTrace.shared.log("PAN \(Self.traceName(state)) tr=\(translation.y) v=\(velocity.y) forced=\(forced) "
            + "indirect=\(isIndirect) offset=\(core.offset)")
        if ignoresPanUntilBegan {
            guard state == .began else {
                return
            }
            ignoresPanUntilBegan = false
        }
        switch state {
        case .began:
            if let link = leaderLink, link.sharesDrag, let trailer = link.trailer, trailer.isChainedTrailer, !trailer.hostScrollEnabled {
                // The trailer's own gesture has it (its pinch began first, a zoom, its selection pan): not the chain's,
                // and not this engine's either (plan 4's review I1).
                ignoresPanUntilBegan = true
                return
            }
            sawDrag = true
            isDragInProgress = true
            onWillBeginDragging?()
            // Trackpad-style indirect scroll delivers no touch-down, so `onTouchDown` never catches an
            // in-flight keyframe flight — catch it here. Idempotent for touch (onTouchDown nulled it).
            // Braking: this is a finger landing on moving content, the one catch a user watches happen.
            if flight != nil { catchFlight(braking: true) }
            stopDisplayLink()
            refreshScale()                 // round the upcoming decel to DEVICE PIXELS, not whole points
            // Trackpad (indirect) overscroll uses a looser rubber-band than touch (0.715 vs 0.55).
            core.updateRubberBandCoefficient(isIndirect ? RubberBand.trackpadCoefficient
                                                        : RubberBand.touchCoefficient)
            if let chainStart = armChainIfLinked() {
                core.beginDrag(from: chainStart)
            } else {
                core.beginDrag()
            }
            if forced {
                // A forced `.began` is a CATCH, not a flick start — see `beganWasForced`. Only the
                // trackpad half needs the stale-translation baseline.
                if isIndirect { trackpadTranslationBaseline = translation.y }
            } else {
                // `handlePan:` case 1 runs `_updatePanGesture` IMMEDIATELY after zeroing the velocity
                // ivars, so `.began` contributes a full velocity sample AND applies its translation.
                // Dropping it ran the whole gesture one sample behind UIKit and released a short
                // flick at a quarter of its velocity — the reported "modest scroll".
                core.drag(translation: translation.y, velocity: velocity.y)
                updateChainDrag()
            }
        case .changed:
            // A `.changed` with no preceding `.began` cannot come from UIKit, but a synthetic caller
            // can produce one; treat it as the gesture start rather than dragging from stale state.
            if !core.isDragging {
                core.beginDrag()
            }
            let tr = (forced && isIndirect) ? translation.y - trackpadTranslationBaseline
                                            : translation.y
            // Skip no-movement `.changed` events on the forced trackpad path: UIKit fires `.changed`
            // with the stale-but-unchanging translation after our forced `.began` (delta=0, vel=0),
            // and `core.drag(0, 0)` would re-apply the rubber band on top of the already-rubber-banded
            // live offset, compressing further.
            if forced, isIndirect, tr == 0, velocity.y == 0 { break }
            core.drag(translation: tr, velocity: velocity.y)
            updateChainDrag()
        case .ended, .cancelled:
            isDragInProgress = false
            if let chain = chainDrag {
                chainDrag = nil
                core.dragCeiling = nil
                if let trailer = leaderLink?.trailer, decelerationMode == .keyframe, trailer.decelerationMode == .keyframe {
                    releaseChain(chain, topIsKnown: chainTopIsKnown, trailer: trailer, recognizerVelocity: velocity.y)
                    return
                }
                // `.stepped` on either: no motion crosses the boundary; each engine releases in its own range.
                if let trailer = leaderLink?.trailer {
                    let excess = trailer.core.offset - chain.trailerMin
                    if excess > 0.5 {
                        // The drag ended in the trailer's range (the leader holds at the boundary): released on the
                        // combined offset, as the trailer's motion.
                        let releasesAtRest = (shouldStopScrollingOnRelease?(velocity.y) ?? false) || releasesSceneCancelAtRest
                        let releaseVelocity: CGFloat = releasesAtRest ? 0.0 : velocity.y
                        let decelerates = core.endDrag(recognizerVelocity: releaseVelocity, at: CACurrentMediaTime())
                        let contentVelocity = decelerates ? core.decelerationVelocity * core.decelerationVelocityScale * 1000.0 : 0.0
                        core.cancelDeceleration()
                        let x = chain.boundary + excess
                        let state = ScrollReleaseState(offset: x, velocity: contentVelocity, projectedRest: x, dragVelocity: -releaseVelocity)
                        switch releaseDecision?(state) ?? .automatic {
                        case .automatic:
                            trailer.endChainedDrag(velocity: contentVelocity)
                        case .stop, .hostOwned, .motion:
                            trailer.endChainedDrag(velocity: 0.0)
                        }
                        beganWasForced = false
                        trackpadTranslationBaseline = 0
                        onDidEndDragging?()
                        return
                    }
                    // Back at its top: the trailer's host is told its drag ended; the leader releases as its own.
                    trailer.endChainedDrag(velocity: 0.0)
                }
            }
            // A host may have already spent this release on something else (the chat's interactive
            // keyboard dismissal, decided in touch delivery — which precedes this action dispatch).
            // Release at zero rather than skipping `endDrag`: `ReleaseDecision` zeroes the sample,
            // falls below its decelerate threshold and expires the repeated-flick streak, which is
            // exactly the state a genuinely slow release leaves behind — and `.stop` still springs
            // back when the content was released overscrolled, so the one motion that MUST happen
            // still does. Skipping the call instead would strand an overscrolled list off its edge.
            let hostStops = shouldStopScrollingOnRelease?(velocity.y) ?? false
            let releaseVelocity = (hostStops || releasesSceneCancelAtRest) ? 0.0 : velocity.y
            let decelerates = core.endDrag(recognizerVelocity: releaseVelocity, at: CACurrentMediaTime())
            FlightTrace.shared.log("RELEASE recognizer=\(velocity.y) used=\(releaseVelocity) decelerates=\(decelerates) "
                + "velocity(pt/ms)=\(core.decelerationVelocity) vScale=\(core.decelerationVelocityScale) "
                + "streak=\(core.decelerationStreakCount) reset=\(core.decelerationStreakReset) offset=\(core.offset)")
            if let releaseDecision {
                // What `.automatic` would do, as the host sees it: the shown velocity and the exact rest (the bake
                // of the released state: edges, bounces and stops included).
                let state = ScrollReleaseState(
                    offset: core.offset,
                    velocity: decelerates ? core.decelerationVelocity * core.decelerationVelocityScale * 1000.0 * core.dragMappingSlope : 0.0,
                    projectedRest: decelerates ? (linkedLaunchPlan()?.combined.finalOffset ?? core.bakeTrajectory().finalOffset)
                        : core.offset,
                    // At rest too when the release is (a pull reads it for its toggles).
                    dragVelocity: -releaseVelocity)
                switch releaseDecision(state) {
                case .automatic:
                    if decelerates {
                        startDeceleration()
                    }
                case .stop:
                    core.cancelDeceleration()
                    resumeBounceIfOverscrolled()
                case .hostOwned:
                    core.cancelDeceleration()
                case let .motion(motion):
                    core.cancelDeceleration()
                    play(motion)
                }
            } else if decelerates {
                startDeceleration()
            }
            beganWasForced = false
            trackpadTranslationBaseline = 0
            // Paired with the `.began` notification above: the pan can only reach `.ended`/`.cancelled`
            // after `.began`, so the two callbacks always bracket the finger-down interval. Fired AFTER
            // deceleration is launched so an observer reading motion state sees the post-release truth.
            onDidEndDragging?()
            FlightTrace.shared.flush()
        default:
            break
        }
    }

    private static func traceName(_ state: UIGestureRecognizer.State) -> String {
        switch state {
        case .began: return "began"
        case .changed: return "changed"
        case .ended: return "ended"
        case .cancelled: return "cancelled"
        case .failed: return "failed"
        case .possible: return "possible"
        @unknown default: return "\(state.rawValue)"
        }
    }

    #if DEBUG
    /// DEBUG (a host's scroll trace): a flick released at `velocity` (points per second, finger-signed: negative moves
    /// the content toward a larger offset), through the touch-down, the pan's own entry points and the lift, as a
    /// finger's would arrive, but without a touch reaching any row. Repeated, it builds the fast-scroll streak as
    /// repeated flicks do.
    public func debugFlick(velocity: CGFloat, distance: CGFloat = 24.0) {
        noteTouchDown(at: CACurrentMediaTime())
        let direction: CGFloat = velocity < 0.0 ? -1.0 : 1.0
        applyPanUpdate(state: .began, translation: CGPoint(x: 0.0, y: direction * 12.0), velocity: CGPoint(x: 0.0, y: velocity), forced: false, isIndirect: false)
        // In steps, as a finger's moves arrive, so a host reading each drag frame (a pull's thresholds) sees them.
        var travelled: CGFloat = 12.0
        while travelled < distance {
            travelled = Swift.min(distance, travelled + 24.0)
            applyPanUpdate(state: .changed, translation: CGPoint(x: 0.0, y: direction * travelled), velocity: CGPoint(x: 0.0, y: velocity), forced: false, isIndirect: false)
        }
        applyPanUpdate(state: .ended, translation: CGPoint(x: 0.0, y: direction * travelled), velocity: CGPoint(x: 0.0, y: velocity), forced: false, isIndirect: false)
        handleTouchUp()
    }
    #endif

    /// Route a release that should decelerate/spring to the active mode's driver.
    private func startDeceleration() {
        switch decelerationMode {
        case .stepped:  startSteppingLink()
        case .keyframe: launchFlight()
        }
    }

    /// A bare tap (no drag) lifted: if it left the content overscrolled, resume the spring-back via the
    /// active mode's driver (so a tap during a `.keyframe` bounce springs back as a keyframe flight too).
    private func handleTouchUp() {
        FlightTrace.shared.log("TOUCH-UP sawDrag=\(sawDrag) offset=\(core.offset)")
        guard !sawDrag else { return }
        resumeBounceIfOverscrolled()
    }

    /// Resume the edge bounce if the content was left overscrolled by a catch-and-hold (touch tap or
    /// trackpad finger-rest). Shared by `handleTouchUp` (touch) and the `.ended`/`.cancelled` UIScrollEvent
    /// branch in `shouldReceive(event:)` (trackpad). No-op when at rest within the edges.
    private func resumeBounceIfOverscrolled() {
        refreshScale()
        if core.resumeBounceIfOverscrolled() { startDeceleration() }
    }

    /// Match the deceleration's pixel-rounding to the device's real display scale, like
    /// `PhysicsScrollView.makePhysics`. Read at gesture start (the host is in a window then, so the
    /// trait collection is valid). Window-guarded: a detached host — e.g. in unit tests — keeps the
    /// deterministic default scale 1, so the physics-core test fixtures stay byte-identical.
    private func refreshScale() {
        guard host.window != nil else { return }
        core.updateScale(Swift.max(host.traitCollection.displayScale, 1))
    }

    // MARK: - Stepped driver (default)

    @objc private func step(_ link: CADisplayLink) {
        stepFrame(dtMs: CGFloat((link.targetTimestamp - link.timestamp) * 1000), targetTime: host.layer.convertTime(link.targetTimestamp, from: nil))
    }

    /// The core's velocity, pts/ms (tests).
    var debugDecelerationVelocity: CGFloat { core.decelerationVelocity }

    /// One `.stepped` frame of a free deceleration, presented at layer-local `targetTime` (the display link's; tests
    /// call it directly).
    func stepFrame(dtMs: CGFloat, targetTime: CFTimeInterval) {
        isInSteppedFrame = true
        let done = core.step(dtMs: dtMs)
        isInSteppedFrame = false
        steppedStateTime = targetTime
        noteOpening("stepped(written)", position: core.offset - cumulativeFlightShift)
        if handsOffAfterSteppedFrame {
            handsOffAfterSteppedFrame = false
            if !done, isSteppingFreeDeceleration {
                handOffSteppedDeceleration()
                return
            }
        }
        if done {
            FlightTrace.shared.log("SETTLED offset=\(core.offset) "
                + "totalTravel=\(core.offset - flightLaunchOffset)")
            FlightTrace.shared.flush()
            stopDisplayLink()
            // A stepped deceleration publishes no flight, so its end is reported here.
            onDidEndDecelerating?()
        }
    }

    private func startSteppingLink() {
        FlightTrace.shared.begin("STEPPED flight")
        flightLaunchOffset = core.offset
        launchWallTime = CACurrentMediaTime()
        openingSamples = 0
        cumulativeFlightShift = 0
        FlightTrace.shared.log("launch v=\(core.decelerationVelocity) offset=\(core.offset) projectedTarget=\(core.projectedTarget()) "
            + "projectedTravel=\(core.projectedTarget() - core.offset) "
            + "edges=\(String(describing: core.edges)) vScale=\(core.decelerationVelocityScale)")
        stopDisplayLink()
        steppedStateTime = localNow()
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        // This link is what moves the content, so it holds the rate the keyframe flight pins. With no range
        // it ran at ~61Hz on a 120Hz device, so a fling dropped to half the drag's rate at the release.
        if #available(iOS 15.0, *), let r = maxRefreshRange() {
            link.preferredFrameRateRange = r
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    // MARK: - Keyframe driver (increment 4a)

    /// Bake the released decel state into a `KeyframeFlight`, park the host model at the settled offset,
    /// and hand the visual path to the render server. The sampling link reports the live offset (and
    /// drives the list's mid-flight rebalance → rebake); the CA completion finalises.
    private func launchFlight() {
        // A release toward a linked trailer bakes the pair, before the hand-off probe (which would stop on the
        // boundary, the leader's stopping edge).
        if let plan = linkedLaunchPlan() {
            launchLinked(plan)
            return
        }
        // The release hand-off runs as a SETTLE PROBE, and its displacement is rewound before the bake.
        // It compensates a MODEL-WRITE driver, which a baked flight is not: the render server plays the
        // path from an explicit `beginTime` at each frame's own PRESENTATION time, so the first frame
        // the launch transaction lands on is already one commit-to-display delay in — and that delay IS
        // the hand-off. Keeping it double-counts the frame and the release steps FORWARD by
        // `releaseHandOffFrames × frameTravel` (12pt at 120Hz, 23pt at 60Hz off a 3000 pt/s flick, twice
        // that under the repeated-flick multiplier). Keyframe-only — `.stepped` writes the model once
        // per frame just as the drag does. CLAUDE.md has the full account; `FlightLaunchContinuityTests`
        // locks it, and `FlightCatchContinuityTests` is the same seam sign-flipped at the catch.
        //
        // The probe still has to RUN, because it is a real integration frame and can END the
        // deceleration it was handed — and a release CAN reach here with nothing left to spend.
        // `endDrag` reports `.decelerate` for two of them: a blend that cancels (the decelerate
        // threshold reads the RAW latest sample and the 0.75/0.25 low-pass runs after it, so a finger
        // reversing on its last sample releases above the threshold at ~0 pts/ms), and an overscrolled
        // release already inside `Deceleration.settleTolerance` — the everyday drag-to-the-edge-and-
        // pause. `.stepped` absorbs both in its first link callback; here the settle happens BEFORE the
        // bake, so building the flight would violate the `.decelerating` precondition `KeyframeFlight`
        // asserts (`FlightLaunchPreconditionTests`). The rewind runs only AFTER that verdict is read,
        // so it cannot reach those cases — and it is exact, since `offset`/`decelerationVelocity` are
        // the axis' full-precision state (pixel rounding is on the WRITE) and `reseedDeceleration` is a
        // pure (offset, velocity, phase) restore. It rewinds the CORE, not just the bake, because
        // `engine.offset` feeds the list's own geometry and must describe the screen, not lead it.
        let releaseState = (offset: core.offset, velocity: core.decelerationVelocity, vScale: core.decelerationVelocityScale)
        if Self.appliesReleaseHandOff {
            core.applyDecelerationHandOff(frameMs: Self.displayFrameMs * Self.releaseHandOffFrames)
        }
        // A probe that reached a stopping edge ended the deceleration there, but the release still travels to it:
        // that is a flight (with its stop arrival), not a settle.
        guard core.isDecelerating || core.lastStepStoppedOnEdge else { settleWithoutFlight(at: core.offset); return }
        core.reseedDeceleration(offset: releaseState.offset, velocity: releaseState.velocity, vScale: releaseState.vScale)
        let now = localNow()
        let f = KeyframeFlight(core: core, startTime: now)
        guard f.trajectory.samples.count >= 2, f.trajectory.duration > 0 else {
            // Degenerate (unreachable in practice — Trajectory.build always appends ≥1 post-t0 sample).
            settleWithoutFlight(at: f.trajectory.finalOffset)
            return
        }
        installFlight(f, now: now)
    }

    /// Plays `f` from `now`: the model parked at its rest, the keyframe animation on the explicit begin time, the
    /// generation-guarded completion, the publication and the sampling link. Shared by releases and `play`.
    private func installFlight(_ f: KeyframeFlight, now: CFTimeInterval) {
        flight = f
        host.bounds.origin.y = f.trajectory.finalOffset            // model at settled (sync)
        expectedBoundsBase = f.trajectory.finalOffset
        flightLaunchOffset = core.offset
        flightRebakes = 0
        launchWallTime = CACurrentMediaTime()
        openingSamples = 0
        cumulativeFlightShift = 0
        FlightTrace.shared.begin("KEYFRAME flight")
        FlightTrace.shared.log("launch v=\(core.decelerationVelocity) offset=\(core.offset) finalOffset=\(f.trajectory.finalOffset) "
            + "travel=\(f.trajectory.finalOffset - core.offset) duration=\(f.trajectory.duration) "
            + "samples=\(f.trajectory.samples.count) edges=\(String(describing: core.edges)) "
            + "vScale=\(core.decelerationVelocityScale) "
            + "pinnedRate=\(Self.pinsMaximumRefreshRate) linkPinned=\(Self.pinsSamplingLinkRate)")
        flightGeneration &+= 1
        let g = flightGeneration
        // disablingImplicitActions: false — this site never disabled them, and doing so now would
        // change what the flight install does.
        let flightAnim = f.trajectory.boundsOriginKeyframeAnimation(beginTime: now)
        flightAnim.preferHighRefreshRate()
        if #available(iOS 15.0, *), let r = maxRefreshRange() { flightAnim.preferredFrameRateRange = r }   // pin the floor: hold the rate
        flightAnim.setCoreListCompletion { [weak self] _ in
            guard let self, self.flightGeneration == g else { return }   // ignore stale completions
            self.finalizeFlight()
        }
        host.layer.add(flightAnim, forKey: Self.flightKey)
        onFlightChanged?(ScrollFlight(trajectory: f.trajectory, beginTime: now))
        startSamplingLink()
    }

    /// Come to rest at `offset` with no flight at all: a release that had nothing left to play. Writes
    /// the position through the core (the hand-off deliberately does not touch the host bounds, so the
    /// "physics offset == host bounds origin while nothing is in flight" identity needs this), idles the
    /// core so `isDecelerating` cannot read stale, and reports the rest position once — the same settle
    /// `.stepped` reaches through its first link callback returning `settled`.
    private func settleWithoutFlight(at offset: CGFloat) {
        core.setOffset(offset)
        core.cancelDeceleration()
        onFlightChanged?(nil)
        onScroll?(offset)
    }

    /// Per-tick protocol (order is load-bearing — `KeyframeFlight` asserts the core is `.decelerating`):
    /// FIRST the `isComplete` finalize check; else `beginTick` (reseed core to the live sample), THEN
    /// `onScroll(liveOffset)` (the list rebalances → applyShift/setEdges → noteShift/noteEdgesChanged),
    /// THEN `rebakeIfNeeded`; on a rebake, re-emit the CA animation from the spliced trajectory.
    @objc private func sampleTick(_ link: CADisplayLink) {
        sampleTick(now: localNow())
    }

    /// One sampling tick of a running flight at layer-local `now` (the display link's; tests call it directly).
    func sampleTick(now: CFTimeInterval) {
        guard let f = flight else { stopDisplayLink(); return }
        if f.isComplete(now: now), !f.hasPendingEdgeRebake {
            finalizeFlight()
            return
        }
        if FlightTrace.isEnabled {
            // Where the RENDER SERVER actually has the content, against where the baked path says it
            // should be at this instant. Distance measurements cannot see a profile error: the
            // animation is installed with `beginTime` already in the past by the commit delay, so CA
            // starts it at phase δ rather than 0 — the opening, fastest milliseconds are never
            // rendered while the endpoint, and therefore the travel, stays exactly right.
            if let presented = host.layer.presentation()?.bounds.origin.y {
                noteOpening("keyframe(rendered)", position: presented - cumulativeFlightShift)
                let planned = f.liveOffset(now: now)
                let lag = planned - presented
                if abs(lag) > 2.0 {
                    FlightTrace.shared.log(String(format: "PROFILE t=%.1fms planned=%.1f presented=%.1f lag=%.1f",
                                                  (now - f.startTime) * 1000, planned, presented, lag))
                }
            }
            let base = host.bounds.origin.y
            if abs(base - expectedBoundsBase) > 0.5 {
                FlightTrace.shared.log("BASE-DRIFT expected=\(expectedBoundsBase) actual=\(base) "
                    + "delta=\(base - expectedBoundsBase)  <-- something rebased the animation")
                expectedBoundsBase = base
            }
        }
        f.beginTick(now: now)
        // A baked path has no per-frame hook, so the flight's own reset instant is where the
        // integrator would have cleared the fast-scroll streak (`0x17a87bc` / `0x17a8844`). Without
        // this the `.keyframe` driver — which is what the chat ships — never clears it at all, since
        // `PhysicsScrollCore.step` only runs under `.stepped`.
        if let reset = f.trajectory.multiplierResetTime, now - f.startTime >= reset {
            core.noteDecelerationEnded()
        }
        samplingNow = now
        onScroll?(f.liveOffset(now: now))                          // list rebalances → applyShift (model-bump) / setEdges
        samplingNow = nil
        if let pair = linkedPair, let leader = pair.leader, let trailer = pair.trailer {
            // Before the hand-off an edge change on either re-bakes the pair as one path.
            let leaderNow = leader.host.layer.convertTime(now, from: host.layer)
            let pending = (leader.flight?.hasPendingEdgeRebake ?? false) || (trailer.flight?.hasPendingEdgeRebake ?? false)
            if pending, pair.isChained {
                // A motion crossing several times is not re-baked as one: each half finishes on its own.
                pair.dissolve()
            } else if pending, leaderNow < pair.crossingTime {
                if pair.trailerLeads {
                    leader.rebakeReverseLinkedPair(now: leaderNow)
                } else {
                    leader.rebakeLinkedPair(now: leaderNow)
                }
                return
            }
        }
        if f.rebakeIfNeeded(now: now) {
            if f.isComplete(now: now) {
                finalizeFlight()
            } else {
                reemitFlightAnimation()
            }
        }
    }

    /// Re-emit the CA animation after a mid-flight rebake/splice — now ONLY an edge/shape change (a pure
    /// coordinate shift rides the model translation in `applyShift` instead). Snap the model to the new
    /// settled offset and play the spliced trajectory from its startTime.
    private func reemitFlightAnimation() {
        guard let f = flight else { return }   // re-entrant catch (setOffset during onScroll) nulled flight → no-op, no stray anim
        host.layer.removeAnimation(forKey: Self.flightKey)
        host.bounds.origin.y = f.trajectory.finalOffset
        expectedBoundsBase = f.trajectory.finalOffset
        flightRebakes += 1
        FlightTrace.shared.log("REBAKE #\(flightRebakes) finalOffset=\(f.trajectory.finalOffset) "
            + "duration=\(f.trajectory.duration) samples=\(f.trajectory.samples.count)")
        flightGeneration &+= 1
        let g = flightGeneration
        let flightAnim = f.trajectory.boundsOriginKeyframeAnimation(beginTime: f.startTime)
        flightAnim.preferHighRefreshRate()
        if #available(iOS 15.0, *), let r = maxRefreshRange() { flightAnim.preferredFrameRateRange = r }   // pin the floor: hold the rate
        flightAnim.setCoreListCompletion { [weak self] _ in
            guard let self, self.flightGeneration == g else { return }
            self.finalizeFlight()
        }
        host.layer.add(flightAnim, forKey: Self.flightKey)
        onFlightChanged?(ScrollFlight(trajectory: f.trajectory, beginTime: f.startTime))
    }

    /// Catch an in-flight `.keyframe` deceleration: snap the model (physics + host bounds) to the offset
    /// the flight stops at BEFORE touching the animation (so the swap/removal reveals that position, no
    /// flash), and invalidate `flight`/`flightGeneration` first so the CA completion's stale-
    /// generation guard fires for both async AND synchronous completion paths. Pre-fix the bump+nil
    /// happened AFTER `removeAnimation`: async completion was guarded fine (the original tap-stop path),
    /// but trackpad Option A (catch from `shouldReceive(event:)`) hit a synchronous completion window
    /// where `finalizeFlight` ran during `removeAnimation` — `core.setOffset(f.settledOffset)` then
    /// jumped the list to the post-animation rest position at the moment of catch. With the bump first,
    /// the completion's `flightGeneration == g` guard catches the stale fire; `flight = nil` is the
    /// secondary belt-and-suspenders (finalizeFlight's own `guard let f = flight` also short-circuits).
    ///
    /// `braking` picks WHICH instant the flight stops at, and it is the difference between a clean stop
    /// and a visible backward jerk. A catch takes effect only when its transaction is presented — after
    /// the rest of this main-thread turn and the commit-to-display delay — and the render server plays the
    /// flight until then, so `liveOffset(now:)` is a value the screen has already passed by the time it
    /// lands (40pt one frame late, 79pt two frames late, off a 3000 pt/s release; see
    /// `FlightCatchContinuityTests`). A braking catch instead stops the flight at `brakeStopTime()` and
    /// swaps in the same path truncated there (`KeyframeFlight.braked`), which presents identically until
    /// that instant — so the content coasts the last couple of frames along the path it was already on and
    /// stops, instead of snapping back. INTERACTIVE catches brake; the programmatic ones
    /// (`setOffset`, `haltMotionInPlace`, `tearDown`) do not, because each of them immediately imposes its
    /// own position or tears the engine down, and a residual brake would ride on top of that write.
    private func catchFlight(braking: Bool = false, stopTime: CFTimeInterval? = nil) {
        guard let f = flight else { return }
        let brake = braking ? f.braked(stoppingAt: stopTime ?? brakeStopTime()) : nil
        let live = brake?.offset ?? f.liveOffset(now: localNow())
        FlightTrace.shared.log("CATCH braking=\(braking) at=\(live) "
            + "(flight would have settled at \(f.settledOffset))")
        core.setOffset(live)                          // also writes host.bounds.origin.y = live (via core.writeOffset)
        host.bounds.origin.y = live                   // redundant but explicit: model == live BEFORE the swap (no flash)
        flight = nil
        flightGeneration &+= 1
        if let brake {
            // Same key ⇒ this REPLACES the flight animation rather than leaving the layer bare, and it
            // rides the flight's own `startTime` (a past explicit origin, exactly as `reemitFlightAnimation`
            // does) so its already-played history lines up frame for frame with what is on screen. No
            // completion: there is no flight left to finalize, and the generation bump above has already
            // disarmed the animation this one displaces.
            let brakeAnim = brake.trajectory.boundsOriginKeyframeAnimation(beginTime: f.startTime)
            brakeAnim.preferHighRefreshRate()
            if #available(iOS 15.0, *), let r = maxRefreshRange() { brakeAnim.preferredFrameRateRange = r }
            host.layer.add(brakeAnim, forKey: Self.flightKey)
            onFlightBraked?(ScrollFlight(trajectory: brake.trajectory, beginTime: f.startTime,
                                         coordinateShift: f.coordinateShift))
        } else {
            host.layer.removeAnimation(forKey: Self.flightKey)
        }
        onFlightChanged?(nil)
    }

    /// Layer-local instant a braking catch should come to rest: the first frame this turn's commit can
    /// realistically be PRESENTED at, plus one frame of headroom. `targetTimestamp` is the vsync the
    /// transaction we are about to commit is aiming at, so it is the estimate; the extra frame is because
    /// the two errors are not symmetric — landing early just means the flight coasts a few more
    /// milliseconds along the path the eye is already tracking, while landing late is the backward step
    /// this whole mechanism exists to remove. `max` with `localNow()` covers a turn that has already
    /// overrun its frame (the link's timestamps only refresh in its callback, so they can be in the past).
    /// Both link timestamps are converted through the layer, so the headroom stays a real frame under a
    /// non-unit layer speed.
    private func brakeStopTime() -> CFTimeInterval {
        let now = localNow()
        // `timestamp == 0` means the sampling link has not fired yet (a catch in the same turn as the
        // launch), so its window is meaningless — fall back to the display's nominal frame.
        guard let link = displayLink, link.timestamp > 0 else {
            let frame = 1.0 / Double(Swift.max(UIScreen.main.maximumFramesPerSecond, 60))
            return now + 2 * frame
        }
        let lastFrame = host.layer.convertTime(link.timestamp, from: nil)
        let nextFrame = host.layer.convertTime(link.targetTimestamp, from: nil)
        let frame = Swift.max(nextFrame - lastFrame, 1.0 / 120.0)
        return Swift.max(now, nextFrame) + frame
    }

    /// Catch an in-flight deceleration when a finger LANDS on (or rests on) the list, without moving it.
    /// Two callers, one meaning: `noteTouchDown` (touch — see the arbitration note there) and the
    /// trackpad finger-rest in `shouldReceive(event:)`, which gets no touch-down at all and so would
    /// otherwise stop only on the first MOVEMENT. Handles both modes: a keyframe flight catches to its
    /// live offset; a stepped decel stops its link and idles the core, holding the content where it
    /// caught (no `onScroll` — nothing moved). Both callers reach it only while the gesture is still
    /// `.possible`, so it never fires mid-drag.
    private func catchMotionForFingerRest() {
        let pair = linkedPair
        let stop = brakeStopTime()
        pair?.dissolve()
        if let pair, let other = pair.other(than: self) {
            other.catchLinkedFlight(stopTime: other.host.layer.convertTime(stop, from: host.layer))
        }
        if flight != nil {
            // The physics stops with the flight, as the stepped branch's does. A drag that begins rebuilds it anyway
            // (`beginDrag`), but one may never begin: an ancestor's pop recognizer wins, or a tracking `UIControl`
            // refuses it. Left `.decelerating` with nothing driving it, the engine reported a deceleration until the next
            // drag (`isScrollDecelerating`) and took the next tap on still content for another catch. The streak was
            // decided at touch-down (`beginTouchTracking`). Idled BEFORE the catch, which sets the offset it caught at and
            // reports the flight's end (`onFlightChanged(nil)`), so a host told of it is told the content rests.
            core.cancelDeceleration()
            catchFlight(braking: true, stopTime: stop)      // interactive, same as the touch catch — see `catchFlight`
        } else if core.isDecelerating {
            stopDisplayLink()
            core.cancelDeceleration()
        }
    }

    /// Authoritative end-of-flight (CA completion OR the sampler reaching `duration`). The model is
    /// already at the settled offset; tear down and report the settled position.
    private func finalizeFlight() {
        guard let f = flight else { return }          // idempotent
        if let pair = linkedPair, pair.trailer === self { pair.dissolve() }
        stopDisplayLink()
        core.setOffset(f.settledOffset)            // settle at the LIST-coord rest (finalOffset + accrued shift)
        core.cancelDeceleration()                  // idle the core (phase → .idle) — matches TestScrollEngine
        core.noteDecelerationEnded()               // a finished flight has settled, which clears the streak
        FlightTrace.shared.log("FINALIZE settledOffset=\(f.settledOffset) coreOffset=\(core.offset) "
            + "totalTravel=\(core.offset - flightLaunchOffset) rebakes=\(flightRebakes)")
        FlightTrace.shared.flush()
        flight = nil
        onFlightChanged?(nil)                      // BEFORE onScroll: a consumer re-entering must see no flight
        onScroll?(core.offset)
    }

    private func startSamplingLink() {
        stopDisplayLink()
        let link = CADisplayLink(target: self, selector: #selector(sampleTick(_:)))
        if #available(iOS 15.0, *), Self.pinsSamplingLinkRate, let r = maxRefreshRange() {
            link.preferredFrameRateRange = r        // hold the ProMotion rate (residual-hitch fix)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Whether a keyframe flight PINS the display to its maximum rate (`min == max == preferred`)
    /// rather than requesting an adaptive range.
    ///
    /// Pinning is the shipped behaviour and was itself a fix: the residual scroll hitch was the
    /// DISPLAY rate dropping — sampling display-link callbacks skipped while the main thread sat idle
    /// at ~0.5ms, with no re-emit — because `preferHighRefreshRate()` asks for `(min: 30, max, max)`
    /// and that low floor let the system throttle to ~80Hz and intermittently halve it.
    ///
    /// It is togglable because it is a **ProMotion-only** behaviour, and therefore a candidate for a
    /// "constrained velocity" reported on device and unreproducible in the 60Hz Simulator, where
    /// `maxRefreshRange()` is inert. `.stepped`'s display link takes the same range; until 2026-10-14 it
    /// set none, and a 120Hz panel ran it at ~61Hz. A rigid range is
    /// also the one the system is least able to satisfy under thermal pressure or Low Power Mode
    /// (which caps ProMotion at 60Hz), and an unsatisfiable request is served by falling back rather
    /// than by negotiating. Defaults to the shipped behaviour; only the demo flips it.
    static var pinsMaximumRefreshRate = true

    /// Whether the SAMPLING display link is also pinned to the maximum rate.
    ///
    /// It does not move the content — the render server plays the baked animation — it only drives
    /// `onScroll` → rebalance → row loading. Pinning it therefore buys no smoothness and costs DOUBLE
    /// the main-thread row work per second: measured on a 120Hz device, the keyframe sampler runs at
    /// ~116Hz while `.stepped`'s link ran at ~61Hz, when only the keyframe path applied
    /// `maxRefreshRange()`. A saturated main thread means rows arrive late behind a container whose
    /// motion is provably correct (measured within 1% of the analytic path from the first frame),
    /// which is a candidate for a flick that measures right and feels constrained.
    ///
    /// Separate from `pinsMaximumRefreshRate` because the two were conflated: unpinning BOTH gave up
    /// the animation's rate guarantee — the hitch the pinning was introduced to fix — while only
    /// incidentally reducing sampler load, so the combination read as worse.
    static var pinsSamplingLinkRate = true

    /// Whether `launchFlight` runs UIScrollView's release hand-off at all (see
    /// `PhysicsScrollCore.applyDecelerationHandOff`).
    ///
    /// On the baked path the step is a SETTLE PROBE and nothing else — its displacement is rewound
    /// before the bake, because a render-server-played path gets that frame from the commit-to-display
    /// delay for free (`launchFlight`). Turning it off therefore does not change the opening; it
    /// removes the probe, so a release with nothing left to spend bakes a degenerate ~1-vertex flight
    /// instead of settling through `settleWithoutFlight`.
    static var appliesReleaseHandOff = true
    /// How much of a display frame the settle probe integrates.
    ///
    /// It no longer sizes any displacement — see `appliesReleaseHandOff` — so this only decides how
    /// marginal a release has to be for the probe to settle it. UIScrollView's own step is a full
    /// frame; half of one is kept because it is what shipped and every `FlightLaunchPreconditionTests`
    /// fixture is stated at that size.
    static var releaseHandOffFrames: CGFloat = 0.5

    /// A FIXED max-refresh range for ProMotion, or nil on ≤60Hz (incl. Simulator) or when pinning is
    /// disabled — in which case the animation keeps `preferHighRefreshRate()`'s adaptive range and the
    /// display link keeps CoreAnimation's default.
    @available(iOS 15.0, *)
    private func maxRefreshRange() -> CAFrameRateRange? {
        guard Self.pinsMaximumRefreshRate else { return nil }
        let maxFps = Float(UIScreen.main.maximumFramesPerSecond)
        guard maxFps > 61 else { return nil }   // no-op on ≤60Hz (incl. Simulator)
        return CAFrameRateRange(minimum: maxFps, maximum: maxFps, preferred: maxFps)
    }

    /// One display frame in ms, for the release hand-off. Falls back to 60Hz.
    private static var displayFrameMs: CGFloat {
        1000.0 / CGFloat(Swift.max(UIScreen.main.maximumFramesPerSecond, 60))
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        programmaticMotion = nil
        steppedStateTime = nil
        handsOffAfterSteppedFrame = false
    }

    /// A stepped free deceleration becomes a keyframe flight on the path it was on: baked from the core's state, which
    /// describes `steppedStateTime` (the last frame's target time), on that time, so the render server takes over the
    /// frame after the main thread's last one with no step in position or speed.
    private func handOffSteppedDeceleration() {
        guard let time = steppedStateTime else {
            return
        }
        stopDisplayLink()
        FlightTrace.shared.log("HAND-OFF stepped -> keyframe offset=\(core.offset) v=\(core.decelerationVelocity)")
        let f = KeyframeFlight(core: core, startTime: time)
        guard f.trajectory.samples.count >= 2, f.trajectory.duration > 0 else {
            settleWithoutFlight(at: f.trajectory.finalOffset)
            return
        }
        installFlight(f, now: time)
    }

    /// Stop the display link so an engine that is being discarded (e.g. the demo swapping engines)
    /// doesn't keep stepping/sampling a detached host until its in-flight deceleration settles. A live
    /// `.keyframe` flight is caught first so its CA animation is removed (the link retains its target,
    /// so without this the engine lingers — and keeps firing — until the decel ends on its own).
    public func tearDown() {
        dissolveLinkedPairForHalt()
        if flight != nil { catchFlight() }
        stopDisplayLink()
    }

    deinit { displayLink?.invalidate() }
}

extension PhysicsScrollEngine: UIGestureRecognizerDelegate {
    /// **Never grant simultaneity to a content recognizer.** UIKit resolves simultaneity as *either
    /// delegate says yes*, so a grant here overrides a refusal written in a file this one never
    /// mentions — a nested scroll view's UIKit default, or `ContextGesture`'s explicit
    /// `other is UIPanGestureRecognizer -> false` (`Display/Source/ContextGesture.swift:66`). Our pan
    /// IS a pan, so anything refusing pans is refusing us, and neither refusal can be seen from here.
    /// That is what makes a grant unfindable from the content side, and it shipped twice: first as an
    /// in-bubble carousel and the chat history both scrolling on one diagonal drag, then as a bubble's
    /// long-press running its press animation and never activating.
    ///
    /// Denying leaves plain UIKit exclusion, which is the whole of `ListViewImpl`'s mechanism
    /// (`ListViewScroller` denies everything but `ListViewTapGestureRecognizer`,
    /// `Display/Source/ListViewScroller.swift:15`). Exclusion is also what absorbs the stopping tap:
    /// a pan force-begun on moving content FAILS the content recognizer at touch-down. There is
    /// deliberately no `shouldBeRequiredToFailBy` counterpart — a failure dependency HOLDS a
    /// recognizer instead of failing it, and a pan that force-began never fails until lift, so the
    /// held recognizer sits in `.possible` while its own timer-driven animation runs to completion.
    ///
    /// `false` is UIKit's default, so this method is redundant in the strict sense. It stays as the
    /// marker in the exact spot both bugs were introduced, and because the policy tests need
    /// something to call.
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                  shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        return false
    }

    /// Ported from `ListViewScroller.gestureRecognizerShouldBegin`
    /// (`Display/Source/ListViewScroller.swift:22`), the delegate that governs `ListViewImpl`'s scroll
    /// pan. Two deferrals:
    ///
    /// - a two-touch pan on the same view wins while two fingers are down. Currently inert — nothing
    ///   else attaches to `host` — but it is the rule, and it costs nothing to keep true;
    /// - a `UIControl` already tracking keeps the touch. This one is live: chat's inline bot keyboards
    ///   put real `UIButton`s inside the list (`ChatMessageActionButtonsNode`).
    ///
    /// Note this also gates the forced-immediate `.began`: writing `state = .began` runs the same
    /// transition machinery as a natural begin, so a tracking control can deny a grab on moving
    /// content. `ListViewImpl` behaves identically — `UIScrollView`'s decelerating-grab passes
    /// through this same override.
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan, let view = pan.view else { return true }
        // First: the two-touch deferral below returns early, and the chat always has its selection pan here.
        if let panShouldBegin, !panShouldBegin(pan) {
            return false
        }
        if yieldsDownwardDragsAtMinEdge, PhysicsScrollEngine.yieldsDragPastMinEdge(translation: pan.translation(in: nil), presentedOffset: presentedOffset, minEdge: core.edges.min) {
            return false
        }
        if let recognizers = view.gestureRecognizers {
            for other in recognizers where other !== pan {
                if let otherPan = other as? UIPanGestureRecognizer, otherPan.minimumNumberOfTouches == 2 {
                    return pan.numberOfTouches < 2
                }
            }
        }
        if !panBeginsOverControls, let hit = view.hitTest(pan.location(in: view), with: nil) as? UIControl {
            return !hit.isTracking
        }
        return true
    }

    /// Trackpad two-finger scroll delivers no `UITouch`, so `touchesBegan`/`onTouchDown`/
    /// `shouldBeginImmediately` never fire for it and there is no `onTouchUp` either. UIKit consults
    /// this delegate (the `UIEvent` overload) only once per gesture, at finger-down, while the
    /// recognizer is still `.possible` — the trackpad equivalent of `touchesBegan`. We catch any
    /// in-flight motion AND force `state = .began` (the public-API analogue of touch's
    /// `shouldBeginImmediately` path): the existing `handlePan(.began)` then runs (sawDrag, second
    /// catch as a no-op, `core.beginDrag` at the caught offset), and on natural finger-lift UIKit
    /// transitions the recognizer through `.ended` → `handlePan(.ended)` → `core.endDrag()`. Per
    /// `ScrollAxis.endDrag`, an overscrolled offset returns `.decelerate` regardless of a prior
    /// `beginDrag`, so a trackpad rest-then-lift over a bounce resumes the bounce — exactly as touch
    /// does. Gated on motion (mirrors `shouldBeginImmediately`'s condition) so a finger-rest on idle
    /// content lets the recognizer transition naturally on the user's first movement. The catch runs
    /// even if UIKit silently no-ops the state write (safety net). Always returns `true`. UIKit asks
    /// here about touch events too, before the touch reaches the pan; those are left to `noteTouchDown`
    /// (`CatchSwallowsTouchTests.testATouchEventAskedBeforeTheTouchDown_isStillACatch`).
    ///
    /// A mouse wheel (`.discrete`) takes this path too, its first notch standing in for the finger-down.
    /// The forced `.began` and the translation baseline were measured on the trackpad only; how a wheel
    /// notch landing on moving content behaves here is unverified on a device.
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        // UIKit asks here about touches too, BEFORE the touch reaches the pan (`-[UIGestureRecognizer
        // _shouldReceiveTouch:forEvent:recognizerView:]` calls `_delegateShouldReceiveEvent:` first, UIKitCore 27). A
        // touch's catch is `noteTouchDown`'s, which records it (`lastTouchCaughtMovingContent`): caught here, the
        // touch-down found the content still, recorded no catch, and the lift opened the row under the finger.
        if event.type == .touches {
            return true
        }
        if gestureRecognizer.state == .possible {
            // An indirect scroll's finger-down (`sceneActivationChanged`). Were UIKit to ask here for touches too, the
            // count would only rise faster, which can only spare a drag from the activation's cancel.
            touchDownCount &+= 1
        }
        guard gestureRecognizer.state == .possible, flight != nil || core.isDecelerating else { return true }
        catchMotionForFingerRest()
        // Mark the forced-began path so handlePan(.began) captures the recognizer's stale translation as
        // a baseline (the indirect-scroll recognizer ignores setTranslation, so we subtract our own
        // baseline in .changed to make drag math see the delta since the catch, not the cumulative
        // translation that leaked from the prior gesture). See `beganWasForced` for the full why.
        beganWasForced = true
        gestureRecognizer.state = .began
        return true
    }
}
