import UIKit
import DualRoundVideoModel
import DualRoundVideoRendering

/// Paywall 2.0's circle: our own circle, live from the cameras — a second picture of the camera pipeline (the same
/// compositor and frames as the camera screen) with a layout animator of its own, so the demo never touches the paused
/// recording. There is one: it flies into the phone of the page the paywall opens on, from phone to phone as the pages
/// turn (`PaywallCarry`), and home. The phone it is in plays its page's feature with it (`PaywallPhoneView`): the
/// second camera, the swaps, the shapes, the signs' effects. The view is the circle's whole canvas (the circle and the
/// margin round it where shapes bulge past it), as the camera screen's preview is.
@available(iOS 17.0, *)
final class PaywallLiveCircle: UIView {
    let preview = DualRoundVideoPreviewView()
    let animator: DualRoundVideoLayoutAnimator
    /// Without Premium: the circle, one camera — where the demo starts from, and comes back to.
    let baseState: DualRoundVideoState
    let isDualSupported: Bool
    /// Its own: what it draws is not the recording's.
    private let stats: DualRoundVideoRecordingStats

    /// `sinks`: told of the cameras' new frames (as the camera's own circle is). `matching`: starts as the camera's
    /// circle is now — its cameras, the PiP's corner, its shape — to fly out of its place without a jump.
    init(pipeline: DualRoundVideoPipeline, sinks: DualRoundVideoPreviewFanOut, matching: (animator: DualRoundVideoLayoutAnimator, shape: DualRoundVideoShape)? = nil) {
        self.baseState = DualRoundVideoState(mainCamera: pipeline.state.mainCamera, isDualEnabled: false)
        self.animator = DualRoundVideoLayoutAnimator(state: matching == nil ? self.baseState : pipeline.state)
        self.stats = DualRoundVideoRecordingStats()
        self.isDualSupported = pipeline.isDualSupported
        super.init(frame: .zero)
        if let matching {
            self.animator.reset(to: pipeline.state, shape: matching.shape, corner: matching.animator.pipCorner, at: CACurrentMediaTime())
        }
        self.isUserInteractionEnabled = false
        self.preview.tapRecognizer.isEnabled = false
        // (Live at once: what the cameras give now stands in until their next frame — never an older picture.)
        self.preview.warmUp(from: pipeline.latestImages())
        self.preview.attach(animator: self.animator, compositor: pipeline.compositor, stats: self.stats, pictures: { [weak pipeline] in
            return pipeline?.latestPictures() ?? DualRoundVideoLivePictures()
        })
        sinks.add(self.preview)
        self.addSubview(self.preview)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // (Bounds and centre: it flies on a transform.)
        self.preview.bounds = CGRect(origin: .zero, size: self.bounds.size)
        self.preview.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
    }

    /// Not drawn while it can't be seen (a page off to the side).
    var isRenderingPaused: Bool {
        get {
            return self.preview.isRenderingPaused
        }
        set {
            self.preview.isRenderingPaused = newValue
        }
    }

    private var shadowShape: (profile: DualRoundVideoShapeProfile, bounds: CGRect)?

    /// Its shadow's outline: its shape as it is now (it may be morphing), in its canvas — set when either changes.
    func updateShadowShape() {
        let profile = self.animator.shape(at: CACurrentMediaTime()).profile
        let bounds = self.bounds
        if let shadow = self.shadowShape, shadow.profile == profile, shadow.bounds == bounds {
            return
        }
        self.shadowShape = (profile, bounds)
        let side = bounds.width / DualRoundVideoLayout.canvasScale
        self.layer.shadowPath = profile.path(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: side / 2.0)
    }

    /// The circle's square in the canvas (this view's bounds).
    static func circle(inCanvas canvas: CGRect) -> CGRect {
        let inset = canvas.width * DualRoundVideoLayout.canvasInset / DualRoundVideoLayout.canvasScale
        return canvas.insetBy(dx: inset, dy: inset)
    }

    // MARK: Demo

    /// Its cameras: the second one in or out, swapped round (on its springs, as the camera's).
    func setState(_ state: DualRoundVideoState) {
        _ = self.animator.setState(state, animated: true)
        self.preview.drive(self.animator)
    }

    func setShape(_ shape: DualRoundVideoShape) {
        self.animator.setShape(shape, animated: true)
        self.preview.drive(self.animator)
    }

    /// What it shows: its cameras (one, or both and how), its shape.
    struct Look {
        var state: DualRoundVideoState
        var shape: DualRoundVideoShape
    }

    /// Into `look`, on its springs (or at once).
    func take(_ look: Look, animated: Bool) {
        _ = self.animator.setState(look.state, animated: animated)
        self.animator.setShape(look.shape, animated: animated)
        self.preview.drive(self.animator)
    }

    /// Back to one camera, in `shape` — the plain circle, or the shape a page's demo starts from.
    func reset(animated: Bool, shape: DualRoundVideoShape = .circle) {
        self.take(Look(state: self.baseState, shape: shape), animated: animated)
    }

    /// Where the PiP's middle is in `corner` (in the circle's square, 0…1, y down).
    static func pipCenter(in corner: DualRoundVideoCorner) -> CGPoint {
        let pip = DualRoundVideoLayout.pipCenter
        let mirror = corner.mirror
        return CGPoint(x: 0.5 + (pip.x - 0.5) * mirror.x, y: 0.5 + (pip.y - 0.5) * mirror.y)
    }

    private var pipDrag: PaywallPipDrag?

    /// A finger takes the PiP and drags it across the circle into `corner` (as on the camera: it follows the finger, and
    /// let go a little short of the corner, still moving, it snaps in on its own spring): `onMove` where the finger is
    /// (in the square), `completion` the corner it went to — nil if it couldn't be taken (Dual off, or the cameras on
    /// their way round).
    func dragPip(to corner: DualRoundVideoCorner, duration: Double, onMove: @escaping (CGPoint) -> Void, completion: @escaping (DualRoundVideoCorner?) -> Void) {
        self.pipDrag?.cancel()
        guard let start = self.animator.beginPipDrag() else {
            completion(nil)
            return
        }
        let drag = PaywallPipDrag(circle: self, from: start, to: Self.pipCenter(in: corner), duration: duration, onMove: onMove) { [weak self] corner in
            self?.pipDrag = nil
            completion(corner)
        }
        self.pipDrag = drag
        drag.run()
    }

    /// A drag under way stops, the PiP let go where it is (into the nearest corner).
    func cancelPipDrag() {
        guard let drag = self.pipDrag else {
            return
        }
        self.pipDrag = nil
        drag.cancel()
        self.animator.endPipDrag(velocity: .zero)
        self.preview.drive(self.animator)
    }

    /// A sign's effect bursting out of the picture at `position` (in the circle's square, 0…1), in `container`, `scale`
    /// circle diameters big, spreading across the circle.
    func burst(_ kind: DualRoundVideoReaction.Kind, from position: CGPoint, in container: UIView, scale: CGFloat) {
        let circle = self.convert(Self.circle(inCanvas: self.bounds), to: container)
        ReactionEffects.play(kind, in: container, circle: circle, from: position, spreadTowardsX: circle.midX, scale: scale)
    }
}

/// The demo's finger dragging the PiP: along a soft curve (a hand's, not a ruler's), gathering speed and easing, let go
/// nine tenths of the way, still moving — the PiP goes on into the corner on its snap spring.
@available(iOS 17.0, *)
private final class PaywallPipDrag {
    private weak var circle: PaywallLiveCircle?
    private let start: CGPoint
    private let end: CGPoint
    private let duration: Double
    private let onMove: (CGPoint) -> Void
    private let completion: (DualRoundVideoCorner?) -> Void
    private var link: CADisplayLink?
    private var startTime: CFTimeInterval?
    /// Where along the way the finger lets go (the rest the PiP's own spring does).
    private static let release: CGFloat = 0.82
    private static let hold: Double = 0.14

    init(circle: PaywallLiveCircle, from start: CGPoint, to end: CGPoint, duration: Double, onMove: @escaping (CGPoint) -> Void, completion: @escaping (DualRoundVideoCorner?) -> Void) {
        self.circle = circle
        self.start = start
        self.end = end
        self.duration = duration
        self.onMove = onMove
        self.completion = completion
    }

    deinit {
        self.link?.invalidate()
    }

    func run() {
        self.onMove(self.start)
        let link = CADisplayLink(target: PaywallPipDragTarget(self), selector: #selector(PaywallPipDragTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func cancel() {
        self.link?.invalidate()
        self.link = nil
    }

    /// Where the finger is `s` of the way through its time (0…1): eased in and out over the whole way, let go at `release`.
    private func point(_ s: CGFloat) -> (point: CGPoint, velocity: CGPoint) {
        let x = s * Self.release
        let u = x * x * (3.0 - 2.0 * x)
        let du = 6.0 * x * (1.0 - x) * Self.release / CGFloat(self.duration)
        let d = CGPoint(x: self.end.x - self.start.x, y: self.end.y - self.start.y)
        // (Bowed a little to one side, as a thumb's way is.)
        let bow: CGFloat = 0.08
        let normal = CGPoint(x: -d.y, y: d.x)
        let arc = bow * sin(.pi * u)
        let darc = bow * .pi * cos(.pi * u) * du
        let point = CGPoint(x: self.start.x + d.x * u + normal.x * arc, y: self.start.y + d.y * u + normal.y * arc)
        let velocity = CGPoint(x: d.x * du + normal.x * darc, y: d.y * du + normal.y * darc)
        return (point, velocity)
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard let circle = self.circle else {
            self.cancel()
            return
        }
        let time = link.targetTimestamp
        let startTime = self.startTime ?? time
        self.startTime = startTime
        // (Pressed on it a moment first.)
        let s = CGFloat(min(max(time - startTime - Self.hold, 0.0) / self.duration, 1.0))
        let now = self.point(s)
        circle.animator.updatePipDrag(center: now.point)
        self.onMove(now.point)
        circle.preview.drive(circle.animator)
        guard s >= 1.0 else {
            return
        }
        self.cancel()
        let corner = circle.animator.endPipDrag(velocity: now.velocity)
        circle.preview.drive(circle.animator)
        self.completion(corner)
    }
}

@available(iOS 17.0, *)
private final class PaywallPipDragTarget {
    private weak var drag: PaywallPipDrag?

    init(_ drag: PaywallPipDrag) {
        self.drag = drag
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let drag = self.drag else {
            link.invalidate()
            return
        }
        drag.tick(link)
    }
}

@available(iOS 17.0, *)
extension DualRoundVideoCorner {
    /// Across the circle from it.
    var opposite: DualRoundVideoCorner {
        switch self {
        case .topRight:
            return .bottomLeft
        case .topLeft:
            return .bottomRight
        case .bottomLeft:
            return .topRight
        case .bottomRight:
            return .topLeft
        }
    }
}
