import Foundation
import UIKit
import QuartzCore
import GridPinchZoom

/// One placement of a media panel grid as `MediaPanelZoomController` sees it: its content container and the tint
/// twin of that container (the container itself where the grid has no tint tree).
protocol MediaPanelZoomPass: AnyObject {
    var containerLayer: CALayer { get }
    var tintContainerLayer: CALayer { get }
    /// When set, new item layers register at this playback size (points), so two passes can share decodes. A grid
    /// without a pixel-size rule ignores it.
    var itemPixelSize: CGFloat? { get set }
}

/// What `MediaPanelZoomController` needs from a media panel grid view.
///
/// Coordinates: a point "in the zoom viewport" is relative to the visible grid area's top left (`zoomViewport`); a
/// pass's content point is that point plus the pass's content offset. Every pass container (`containerLayer`, and
/// its tint twin) has its parent's content coordinates as its own at rest (identity, origin zero), as the resting
/// pass's container does inside the scroll view.
protocol MediaPanelZoomHost: AnyObject {
    associatedtype Pass: MediaPanelZoomPass

    var restingPass: Pass { get }
    /// The scroll view's offset (the resting pass's).
    var restingContentOffset: CGFloat { get }
    var zoomViewport: CGRect { get }
    var ladder: MediaPanelZoomLadder { get }
    var itemCount: Int { get }
    var isSearch: Bool { get }
    var isContentAnimating: Bool { get }
    var isVoiceOverRunning: Bool { get }
    /// How the two passes fade: a short swap window for transparent cells (emoji, stickers), the dense-under-sparse
    /// crossfade for opaque ones (GIFs).
    var zoomFade: GridZoomFade { get }

    func zoomLocation(of recognizer: UIGestureRecognizer) -> CGPoint
    /// Stops a fling or a bounce where it is on screen (the presented offset becomes the model offset).
    func haltScrollMotion()
    func columns(of pass: Pass) -> Int
    func contentHeight(of pass: Pass) -> CGFloat
    /// The size new item layers of `pass` register at: `itemPixelSize`, else its layout's playback size.
    func playbackItemSize(of pass: Pass) -> CGFloat
    /// A pass at `columns` whose item layers register at `itemPixelSize`, in containers of its own beside the
    /// resting pass's (the denser one below), not yet laid out.
    func makePass(columns: Int, itemPixelSize: CGFloat) -> Pass
    /// Places `pass`'s items for the viewport at `contentOffset`, and for `boundRect` (content coordinates) as well.
    func layoutPass(_ pass: Pass, contentOffset: CGFloat, boundRect: CGRect?)
    func anchor(at point: CGPoint, in pass: Pass) -> GridZoomAnchor?
    func frame(of key: AnyHashable, in pass: Pass) -> CGRect?
    /// `pass` becomes the resting pass at `contentOffset`, laid out for the viewport; the previous one is removed.
    func adopt(_ pass: Pass, contentOffset: CGFloat)
    /// Removes a pass that did not land, with its containers.
    func discard(_ pass: Pass)
    /// Scroll, tap, long press, context and peek gestures and the pager's pan.
    func setInteractionSuspended(_ suspended: Bool)
}

/// The controller's constants (a generic class cannot hold static stored properties).
private enum MediaPanelZoomConstants {
    static let crossingHysteresis: CGFloat = 0.05
    static let maxExtrapolation: CGFloat = 0.25
    static let bindStep: CGFloat = 0.125
    static let overshootKey = "mediaPanelZoom.overshoot"
    static let mirroredAnimationKeys = ["gridZoom.transform", "gridZoom.opacity", MediaPanelZoomConstants.overshootKey]
}

/// Pinch to zoom in a media panel grid (emoji and stickers: `EmojiPagerZoomController`; GIFs:
/// `GifPagerZoomController`): MediaGrid's interaction (`MediaGridView` `beginPinch` … `endPinch`) over two live grid
/// passes. The resting pass and a pass at the neighbouring level are scaled as wholes about the pinch centre and
/// crossfaded by `GridZoomTransition`; crossing a level adopts the pass that is already there.
final class MediaPanelZoomController<Host: MediaPanelZoomHost>: NSObject, UIGestureRecognizerDelegate {
    typealias Pass = Host.Pass

    let kind: MediaPanelZoomKind
    let recognizer: UIPinchGestureRecognizer
    private weak var host: Host?
    private let defaults: UserDefaults

    private struct Pinch {
        var session: MediaPanelZoomSession
        let anchor: GridZoomAnchor
        var isTracking: Bool
    }

    private final class Transition {
        let zoom: GridZoomTransition
        let source: Int
        let target: Int
        let outgoing: Pass
        let incoming: Pass
        let sourceOffset: CGFloat
        let targetOffset: CGFloat
        let anchor: GridZoomAnchor
        /// The anchor in the outgoing container's coordinates (the scroll content's).
        let anchorPoint: CGPoint
        let shift: CGFloat
        let scale: CGFloat
        let viewport: CGRect
        var boundRange: ClosedRange<CGFloat>?
        var destination: CGFloat?

        init(zoom: GridZoomTransition, source: Int, target: Int, outgoing: Pass, incoming: Pass, sourceOffset: CGFloat, targetOffset: CGFloat, anchor: GridZoomAnchor, anchorPoint: CGPoint, shift: CGFloat, scale: CGFloat, viewport: CGRect) {
            self.zoom = zoom
            self.source = source
            self.target = target
            self.outgoing = outgoing
            self.incoming = incoming
            self.sourceOffset = sourceOffset
            self.targetOffset = targetOffset
            self.anchor = anchor
            self.anchorPoint = anchorPoint
            self.shift = shift
            self.scale = scale
            self.viewport = viewport
        }

        func outgoingScale(_ progress: CGFloat) -> CGFloat {
            return 1.0 + (self.scale - 1.0) * progress
        }

        func incomingScale(_ progress: CGFloat) -> CGFloat {
            let start = 1.0 / self.scale
            return start + (1.0 - start) * progress
        }

        private static func scaled(_ rect: CGRect, about point: CGPoint, by scale: CGFloat) -> CGRect {
            guard scale.isFinite, scale > 0.0 else {
                return rect
            }
            return CGRect(x: point.x + (rect.minX - point.x) * scale, y: point.y + (rect.minY - point.y) * scale, width: rect.width * scale, height: rect.height * scale)
        }

        /// The outgoing pass's content on screen at `progress` (its coordinates).
        func outgoingRect(at progress: CGFloat) -> CGRect {
            return Transition.scaled(self.viewport, about: self.anchorPoint, by: 1.0 / max(0.05, self.outgoingScale(progress)))
        }

        /// The incoming pass's content on screen at `progress` (its coordinates).
        func incomingRect(at progress: CGFloat) -> CGRect {
            return Transition.scaled(self.viewport, about: self.anchorPoint, by: 1.0 / max(0.05, self.incomingScale(progress))).offsetBy(dx: 0.0, dy: -self.shift)
        }
    }

    private var pinch: Pinch?
    private var transition: Transition?
    /// The resting pass's column count while zooming (crossings change it before the gesture ends).
    private var restingColumns: Int = 0
    /// Every pass of one zoom registers its items at this size, so an item shown in both shares one decode.
    private var gesturePixelSize: CGFloat?
    private var isSuspended = false

    init(host: Host, kind: MediaPanelZoomKind, defaults: UserDefaults = .standard) {
        self.host = host
        self.kind = kind
        self.defaults = defaults
        self.recognizer = UIPinchGestureRecognizer()
        super.init()
        self.recognizer.addTarget(self, action: #selector(self.pinched(_:)))
        self.recognizer.delegate = self
    }

    var isZooming: Bool {
        return self.pinch != nil || self.transition != nil
    }

    var pinchAnchor: GridZoomAnchor? {
        return self.pinch?.anchor
    }

    /// The running transition's progress toward its target level (tests).
    var pinchProgress: CGFloat? {
        return self.transition?.zoom.progress
    }

    // MARK: Gesture

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === self.recognizer else {
            return true
        }
        if self.transition != nil {
            return true
        }
        return self.canBeginPinch
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // The pinch may begin while the scroll view's pan is tracking (MediaGrid's rule); it then turns scrolling off.
        return gestureRecognizer === self.recognizer
    }

    private var canBeginPinch: Bool {
        guard let host = self.host, !self.isZooming else {
            return false
        }
        let viewport = host.zoomViewport
        guard viewport.width > 0.0, viewport.height > 0.0 else {
            return false
        }
        return MediaPanelZoomSession.canBegin(ladder: host.ladder, restingColumns: host.columns(of: host.restingPass), itemCount: host.itemCount, isSearch: host.isSearch, isContentAnimating: host.isContentAnimating, isVoiceOverRunning: host.isVoiceOverRunning)
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        switch recognizer.state {
        case .began:
            if let host = self.host {
                self.beginPinch(center: host.zoomLocation(of: recognizer))
            }
        case .changed:
            self.updatePinch(scale: recognizer.scale)
        case .ended:
            self.endPinch(velocity: recognizer.velocity, isCancelled: false)
        case .cancelled, .failed:
            self.endPinch(velocity: 0.0, isCancelled: true)
        default:
            break
        }
    }

    func _testPinch(_ state: UIGestureRecognizer.State, center: CGPoint, scale: CGFloat = 1.0, velocity: CGFloat = 0.0) {
        switch state {
        case .began:
            self.beginPinch(center: center)
        case .changed:
            self.updatePinch(scale: scale)
        case .ended:
            self.endPinch(velocity: velocity, isCancelled: false)
        default:
            self.endPinch(velocity: 0.0, isCancelled: true)
        }
    }

    /// Lands a settling zoom at its destination at once, as its animation's completion would.
    func _testFinishAnimations() {
        self.finishTransition()
    }

    /// Ends any zoom at once, without animation: a settling one lands where it was going, a tracking one on the
    /// nearer level. The rest of a tracking gesture is ignored. For content and size changes (MediaGrid's
    /// `endInteraction`).
    func finish() {
        let wasTracking = self.pinch?.isTracking ?? false
        if self.transition != nil {
            self.finishTransition()
        } else if self.pinch != nil {
            self.completeZoom()
        }
        self.resetOvershoot()
        if wasTracking, self.recognizer.view != nil {
            self.recognizer.isEnabled = false
            self.recognizer.isEnabled = true
        }
    }

    // MARK: Pinch

    private func beginPinch(center: CGPoint) {
        guard let host = self.host else {
            return
        }
        if let transition = self.transition {
            // A pinch caught during the settle starts from the presented progress.
            transition.zoom.interrupt()
            // The settle it was on no longer decides where a `finish()` lands: the nearer level does.
            transition.destination = nil
            self.mirror(transition.outgoing, animations: false)
            self.mirror(transition.incoming, animations: false)
            self.resetOvershoot()
            let session = MediaPanelZoomSession(interrupting: host.ladder, startColumns: transition.source, toward: transition.target, startProgress: transition.zoom.progress, anchor: transition.anchor)
            self.pinch = Pinch(session: session, anchor: transition.anchor, isTracking: true)
            self.setSuspended(true)
            return
        }
        guard self.canBeginPinch else {
            return
        }
        host.haltScrollMotion()
        let resting = host.restingPass
        let columns = host.columns(of: resting)
        guard let anchor = host.anchor(at: center, in: resting) else {
            return
        }
        guard let session = MediaPanelZoomSession(ladder: host.ladder, restingColumns: columns, itemCount: host.itemCount, anchor: anchor, isSearch: host.isSearch, isContentAnimating: host.isContentAnimating, isVoiceOverRunning: host.isVoiceOverRunning) else {
            return
        }
        self.restingColumns = columns
        self.gesturePixelSize = host.playbackItemSize(of: resting)
        self.pinch = Pinch(session: session, anchor: anchor, isTracking: true)
        self.resetOvershoot()
        self.setSuspended(true)
    }

    private func updatePinch(scale: CGFloat) {
        guard var pinch = self.pinch, pinch.isTracking else {
            return
        }
        _ = pinch.session.update(scale: scale)
        self.pinch = pinch
        let current = pinch.session.current
        self.drivePinch(from: current.from, to: current.to, progress: current.progress)
        self.applyOvershoot(pinch.session.overshoot)
    }

    /// `MediaGridView.drivePinch`: keeps the transition on the pinch's level pair, rebuilding it at a crossing with
    /// hysteresis (the old pair extrapolates a little first) and reusing the pass already at the right level.
    private func drivePinch(from: Int, to: Int, progress: CGFloat) {
        for _ in 0 ..< 8 {
            if let transition = self.transition {
                let source = transition.source
                let target = transition.target
                if source == from && target == to {
                    self.apply(transition, progress: progress)
                    self.bind(transition, covering: progress ... progress)
                    return
                }
                if source == to && target == from {
                    self.apply(transition, progress: 1.0 - progress)
                    self.bind(transition, covering: (1.0 - progress) ... (1.0 - progress))
                    return
                }
                if let shared = [from, to].first(where: { $0 == source || $0 == target }) {
                    let distance = shared == from ? progress : 1.0 - progress
                    if distance < MediaPanelZoomConstants.crossingHysteresis {
                        let span = abs(GridPinchState.position(of: from) - GridPinchState.position(of: to))
                        let ownSpan = max(1e-6, abs(GridPinchState.position(of: source) - GridPinchState.position(of: target)))
                        let beyond = min(MediaPanelZoomConstants.maxExtrapolation, distance * span / ownSpan)
                        let extrapolated = shared == target ? 1.0 + beyond : -beyond
                        self.apply(transition, progress: extrapolated)
                        let edge: CGFloat = shared == target ? 1.0 : 0.0
                        self.bind(transition, covering: min(extrapolated, edge) ... max(extrapolated, edge))
                        return
                    }
                }
                let commit: Bool
                if source == from || source == to {
                    commit = false
                } else if target == from || target == to {
                    commit = true
                } else {
                    commit = (target > source && from >= target) || (target < source && from <= target)
                }
                self.finishTransition(commit: commit, quiet: true)
                continue
            }
            guard let pinch = self.pinch, let host = self.host else {
                return
            }
            let level = self.restingColumns
            if level == from || level == to {
                guard from != to else {
                    return
                }
                let next = level == from ? to : from
                let start = level == from ? progress : 1.0 - progress
                if self.beginTransition(to: next, anchor: pinch.anchor, binding: start ... start) == nil {
                    return
                }
            } else if let next = self.neighbour(of: level, toward: from, ladder: host.ladder) {
                self.jumpLayout(to: next, anchor: pinch.anchor)
            } else {
                return
            }
        }
    }

    private func neighbour(of level: Int, toward columns: Int, ladder: MediaPanelZoomLadder) -> Int? {
        let levels = Array(Set(ladder.columns.filter { $0 >= 1 })).sorted()
        guard let index = levels.firstIndex(of: level) else {
            return nil
        }
        if columns > level {
            return index + 1 < levels.count ? levels[index + 1] : nil
        } else {
            return index > 0 ? levels[index - 1] : nil
        }
    }

    private func endPinch(velocity: CGFloat, isCancelled: Bool) {
        guard var pinch = self.pinch, pinch.isTracking else {
            return
        }
        pinch.isTracking = false
        self.pinch = pinch
        self.springBackOvershoot()
        guard let transition = self.transition else {
            self.completeZoom()
            return
        }
        if isCancelled {
            // Spec 3: a cancelled or failed pinch returns to where it started (the transition's source level, at
            // its offset), whatever the progress; only `.ended` settles by progress and velocity.
            // Accepted deviation: after a whole-level crossing in the same gesture, this is the intermediate level.
            self.bind(transition, covering: min(transition.zoom.progress, 0.0) ... max(transition.zoom.progress, 0.0))
            self.settle(transition, to: 0.0, velocity: 0.0)
            return
        }
        let end = pinch.session.end(velocity: velocity)
        let target = end.landingColumns
        let pair = pinch.session.current
        if target != transition.source, target != transition.target, let shared = [pair.from, pair.to].first(where: { $0 == transition.source || $0 == transition.target }) {
            self.finishTransition(commit: shared == transition.target, quiet: true)
            let start = min(1.0, max(0.0, shared == pair.from ? pair.progress : 1.0 - pair.progress))
            guard let next = self.beginTransition(to: target, anchor: pinch.anchor, binding: start ... 1.0) else {
                self.completeZoom()
                return
            }
            self.apply(next, progress: start)
            self.settle(next, to: 1.0, velocity: self.transitionVelocity(end.progressVelocity, pair: pair, transition: next))
            return
        }
        let destination: CGFloat = target == transition.target ? 1.0 : 0.0
        self.bind(transition, covering: min(transition.zoom.progress, destination) ... max(transition.zoom.progress, destination))
        self.settle(transition, to: destination, velocity: self.transitionVelocity(end.progressVelocity, pair: pair, transition: transition))
    }

    private func transitionVelocity(_ velocity: CGFloat, pair: (from: Int, to: Int, progress: CGFloat), transition: Transition) -> CGFloat {
        let span = GridPinchState.position(of: pair.to) - GridPinchState.position(of: pair.from)
        let ownSpan = GridPinchState.position(of: transition.target) - GridPinchState.position(of: transition.source)
        guard abs(ownSpan) > 1e-6 else {
            return 0.0
        }
        return velocity * span / ownSpan
    }

    private func settle(_ transition: Transition, to destination: CGFloat, velocity: CGFloat) {
        transition.destination = destination
        CATransaction.begin()
        transition.zoom.animate(to: destination, velocity: velocity, completion: { [weak self, weak transition] in
            guard let self, let transition, self.transition === transition else {
                return
            }
            self.finishTransition()
        })
        self.mirror(transition.outgoing, animations: true)
        self.mirror(transition.incoming, animations: true)
        CATransaction.commit()
    }

    // MARK: Transitions

    @discardableResult
    private func beginTransition(to level: Int, anchor: GridZoomAnchor, binding: ClosedRange<CGFloat>) -> Transition? {
        guard let host = self.host else {
            return nil
        }
        let source = host.restingPass
        let sourceColumns = self.restingColumns
        let viewport = host.zoomViewport
        let sourceOffset = host.restingContentOffset
        let incoming = host.makePass(columns: level, itemPixelSize: self.gesturePixelSize ?? host.playbackItemSize(of: source))
        guard let sourceFrame = host.frame(of: anchor.key, in: source), let targetFrame = host.frame(of: anchor.key, in: incoming) else {
            host.discard(incoming)
            return nil
        }
        let targetContentHeight = host.contentHeight(of: incoming)
        let targetOffset = GridZoomMath.targetOffset(anchorFrame: targetFrame, pointInView: anchor.pointInView, relativePosition: anchor.relativePosition, contentHeight: targetContentHeight, viewportHeight: viewport.height)
        var scale: CGFloat = 1.0
        if sourceFrame.width > 0.0, targetFrame.width > 0.0 {
            scale = targetFrame.width / sourceFrame.width
        }
        let anchorPoint = CGPoint(x: anchor.pointInView.x, y: anchor.pointInView.y + sourceOffset)
        let shift = sourceOffset - targetOffset

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        GridZoomTransition.resetPivot(incoming.containerLayer, width: viewport.width, height: targetContentHeight, originY: shift)
        incoming.containerLayer.opacity = 1.0
        let zoom = GridZoomTransition(sourceColumns: sourceColumns, targetColumns: level, outgoing: source.containerLayer, outgoingLocalAnchor: anchorPoint, incoming: incoming.containerLayer, incomingLocalAnchor: CGPoint(x: anchorPoint.x, y: anchorPoint.y - shift), anchorPoint: anchorPoint, viewportSize: viewport.size, scale: scale, fade: host.zoomFade)
        let transition = Transition(zoom: zoom, source: sourceColumns, target: level, outgoing: source, incoming: incoming, sourceOffset: sourceOffset, targetOffset: targetOffset, anchor: anchor, anchorPoint: anchorPoint, shift: shift, scale: scale, viewport: CGRect(x: 0.0, y: sourceOffset, width: viewport.width, height: viewport.height))
        self.transition = transition
        self.bind(transition, covering: binding)
        self.apply(transition, progress: 0.0)
        CATransaction.commit()
        return transition
    }

    private func apply(_ transition: Transition, progress: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        transition.zoom.apply(progress: progress)
        self.mirror(transition.outgoing, animations: false)
        self.mirror(transition.incoming, animations: false)
        CATransaction.commit()
    }

    /// `MediaGridView.bindTransition`: lays both passes out for what they show over a progress range, grown in steps.
    private func bind(_ transition: Transition, covering range: ClosedRange<CGFloat>) {
        guard let host = self.host else {
            return
        }
        let maxExtrapolation = MediaPanelZoomConstants.maxExtrapolation
        let lower = max(-maxExtrapolation, range.lowerBound)
        let upper = min(1.0 + maxExtrapolation, range.upperBound)
        if let bound = transition.boundRange, bound.lowerBound <= lower, bound.upperBound >= upper {
            return
        }
        let step = MediaPanelZoomConstants.bindStep
        var newLower = lower < 0.0 ? lower : max(0.0, floor(lower / step) * step)
        var newUpper = upper > 1.0 ? upper : min(1.0, ceil(upper / step) * step)
        if let bound = transition.boundRange {
            newLower = min(newLower, bound.lowerBound)
            newUpper = max(newUpper, bound.upperBound)
        }
        transition.boundRange = newLower ... newUpper
        let pad = transition.viewport.height * 0.05
        let incomingRect = transition.incomingRect(at: newLower).union(transition.incomingRect(at: newUpper)).insetBy(dx: 0.0, dy: -pad)
        let outgoingRect = transition.outgoingRect(at: newLower).union(transition.outgoingRect(at: newUpper)).insetBy(dx: 0.0, dy: -pad)
        host.layoutPass(transition.incoming, contentOffset: transition.targetOffset, boundRect: incomingRect)
        host.layoutPass(transition.outgoing, contentOffset: transition.sourceOffset, boundRect: outgoingRect)
    }

    /// `MediaGridView.jumpLayout`: the fingers passed a whole level in one step; the resting pass changes at once.
    private func jumpLayout(to level: Int, anchor: GridZoomAnchor) {
        guard let host = self.host else {
            return
        }
        let viewport = host.zoomViewport
        let pass = host.makePass(columns: level, itemPixelSize: self.gesturePixelSize ?? host.playbackItemSize(of: host.restingPass))
        let contentHeight = host.contentHeight(of: pass)
        var offset: CGFloat = 0.0
        if let frame = host.frame(of: anchor.key, in: pass) {
            offset = GridZoomMath.targetOffset(anchorFrame: frame, pointInView: anchor.pointInView, relativePosition: anchor.relativePosition, contentHeight: contentHeight, viewportHeight: viewport.height)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        GridZoomTransition.resetPivot(pass.containerLayer, width: viewport.width, height: contentHeight, originY: 0.0)
        pass.containerLayer.opacity = 1.0
        self.mirror(pass, animations: false)
        host.adopt(pass, contentOffset: offset)
        CATransaction.commit()
        self.restingColumns = level
    }

    /// `MediaGridView.finishTransition`: the incoming pass becomes the resting one (commit) or is removed.
    private func finishTransition(commit: Bool? = nil, quiet: Bool = false) {
        guard let transition = self.transition, let host = self.host else {
            return
        }
        let commits = commit ?? transition.destination.map { $0 >= 0.5 } ?? (transition.zoom.progress >= 0.5)
        self.transition = nil
        transition.zoom.removeAnimations()
        let width = transition.viewport.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if commits {
            GridZoomTransition.resetPivot(transition.incoming.containerLayer, width: width, height: host.contentHeight(of: transition.incoming), originY: 0.0)
            transition.incoming.containerLayer.opacity = 1.0
            self.mirror(transition.incoming, animations: false)
            GridZoomTransition.resetPivot(transition.outgoing.containerLayer, width: width, height: 0.0, originY: 0.0)
            transition.outgoing.containerLayer.opacity = 1.0
            self.mirror(transition.outgoing, animations: false)
            host.adopt(transition.incoming, contentOffset: transition.targetOffset)
            self.restingColumns = transition.target
        } else {
            host.discard(transition.incoming)
            GridZoomTransition.resetPivot(transition.outgoing.containerLayer, width: width, height: host.contentHeight(of: transition.outgoing), originY: 0.0)
            transition.outgoing.containerLayer.opacity = 1.0
            self.mirror(transition.outgoing, animations: false)
        }
        CATransaction.commit()
        if !quiet {
            self.completeZoom()
        }
    }

    private func completeZoom() {
        if let pinch = self.pinch {
            self.pinch = nil
            if pinch.isTracking {
                self.resetOvershoot()
            }
        }
        guard let host = self.host else {
            return
        }
        let resting = host.restingPass
        resting.itemPixelSize = nil
        self.gesturePixelSize = nil
        let ladder = host.ladder
        let columns = host.columns(of: resting)
        if ladder.columns.contains(columns) {
            MediaPanelZoomLevels.saveStep(ladder.step(forColumns: columns), kind: self.kind, defaults: self.defaults)
        }
        // Interaction resumes before the last layout: the host replaces item layers made at the gesture's shared
        // pixel size only with interaction resumed, so this layout is the one that starts those swaps.
        self.setSuspended(false)
        host.layoutPass(resting, contentOffset: host.restingContentOffset, boundRect: nil)
    }

    private func setSuspended(_ suspended: Bool) {
        if self.isSuspended == suspended {
            return
        }
        self.isSuspended = suspended
        self.host?.setInteractionSuspended(suspended)
    }

    // MARK: Overshoot

    /// The passes on screen with their content offsets.
    private var zoomedPasses: [(pass: Pass, offset: CGFloat)] {
        guard let host = self.host else {
            return []
        }
        if let transition = self.transition {
            return [(transition.outgoing, transition.sourceOffset), (transition.incoming, transition.targetOffset)]
        }
        return [(host.restingPass, host.restingContentOffset)]
    }

    /// `MediaGridView.applyOvershoot`: past the first or last level each pass scales by `exp(-overshoot)` about the
    /// pinch centre (`sublayerTransform`, so the transition's own transform stays its own).
    private func applyOvershoot(_ overshoot: CGFloat) {
        guard let pinch = self.pinch else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (pass, offset) in self.zoomedPasses {
            let layer = pass.containerLayer
            if overshoot == 0.0 {
                layer.sublayerTransform = CATransform3DIdentity
            } else {
                let bounds = layer.bounds
                let reference = CGPoint(x: bounds.minX + layer.anchorPoint.x * bounds.width, y: bounds.minY + layer.anchorPoint.y * bounds.height)
                let point = CGPoint(x: pinch.anchor.pointInView.x, y: pinch.anchor.pointInView.y + offset)
                let scale = exp(-overshoot)
                layer.sublayerTransform = GridZoomMath.transform(scaleX: scale, scaleY: scale, about: point, layerPosition: reference)
            }
            self.mirror(pass, animations: false)
        }
        CATransaction.commit()
    }

    private func springBackOvershoot() {
        CATransaction.begin()
        for (pass, _) in self.zoomedPasses {
            let layer = pass.containerLayer
            if CATransform3DIsIdentity(layer.sublayerTransform) {
                continue
            }
            let animation = CASpringAnimation(keyPath: "sublayerTransform")
            animation.stiffness = 300.0
            animation.damping = 2.0 * sqrt(animation.stiffness * animation.mass)
            animation.fromValue = NSValue(caTransform3D: layer.sublayerTransform)
            animation.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            let settling = animation.settlingDuration
            animation.duration = settling
            animation.speed = Float(settling / GridZoomTransition.duration)
            CATransaction.setDisableActions(true)
            layer.sublayerTransform = CATransform3DIdentity
            layer.add(animation, forKey: MediaPanelZoomConstants.overshootKey)
            self.mirror(pass, animations: true)
        }
        CATransaction.commit()
    }

    private func resetOvershoot() {
        guard let host = self.host else {
            return
        }
        var passes = [host.restingPass]
        if let transition = self.transition {
            passes.append(transition.incoming)
            passes.append(transition.outgoing)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for pass in passes {
            pass.containerLayer.removeAnimation(forKey: MediaPanelZoomConstants.overshootKey)
            pass.containerLayer.sublayerTransform = CATransform3DIdentity
            self.mirror(pass, animations: false)
        }
        CATransaction.commit()
    }

    // MARK: Tint

    /// The tint twin follows its content container: the same geometry, transform, sublayer transform and opacity,
    /// and (with `animations`) the same zoom animations, added in the same transaction so they start together.
    private func mirror(_ pass: Pass, animations: Bool) {
        let source = pass.containerLayer
        let tint = pass.tintContainerLayer
        if tint === source {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tint.anchorPoint = source.anchorPoint
        tint.bounds = source.bounds
        tint.position = source.position
        tint.transform = source.transform
        tint.sublayerTransform = source.sublayerTransform
        tint.opacity = source.opacity
        CATransaction.commit()
        for key in MediaPanelZoomConstants.mirroredAnimationKeys {
            if let animation = source.animation(forKey: key) {
                if animations {
                    tint.add(animation, forKey: key)
                }
            } else {
                tint.removeAnimation(forKey: key)
            }
        }
    }
}

/// Where a grid's offset goes when a zoom ends without a drag to snap it: an offset that rests inside the search
/// header's band (from 0 to the header's bottom, in content coordinates) would leave the header half visible, so it
/// moves to the nearer end of the band (the header shown or scrolled away). Nil when nothing needs to move.
enum MediaPanelZoomHeaderSnap {
    static func restingOffset(offset: CGFloat, headerBandEnd: CGFloat, maxOffset: CGFloat) -> CGFloat? {
        guard headerBandEnd > 0.0, offset > 0.5, offset < headerBandEnd - 0.5 else {
            return nil
        }
        let target = offset < headerBandEnd * 0.5 ? 0.0 : min(headerBandEnd, max(0.0, maxOffset))
        if abs(target - offset) <= 0.5 {
            return nil
        }
        return target
    }
}

#if DEBUG
/// DEBUG builds: how long each pass layout of a pinch zoom took on the main thread and how many item layers it made,
/// printed as `[MediaPanelZoom] …` (readable with `devicectl device process launch --console`).
enum MediaPanelZoomDebugTiming {
    static func log(grid: String, what: String, startTime: CFTimeInterval, createdLayers: Int, totalLayers: Int) {
        let ms = (CACurrentMediaTime() - startTime) * 1000.0
        print("[MediaPanelZoom] \(grid) \(what): \(String(format: "%.2f", ms)) ms, \(createdLayers) layers created, \(totalLayers) in pass")
    }
}
#endif
