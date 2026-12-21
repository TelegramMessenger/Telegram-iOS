import UIKit
import Display
import DualRoundVideoModel

// MARK: - The camera screen in miniature

/// Paywall 2.0's camera screen, in the phone: the recording screen as a sketch of itself, only what its page shows: the
/// live circle (it lies under this view, in the phone's screen) with its progress round it, and the controls of the
/// page's feature under it — Dual with the flip that swaps the cameras, the shapes' button that opens into their
/// island, the circle's 👍 with the signs' bar over it. The rest of the camera screen (the flash, "play once", the lock,
/// the timer, the record button) is left out. The glass is real Liquid Glass, as the camera screen's, with nothing
/// drawn round it.
///
/// The page's feature has its control bigger. The phone's demo taps it — a finger's touch on it, the glass swelling and
/// lighting up under it, as live glass does — and the camera screen's answer plays here: Dual's button turns blue, the
/// shapes' island opens, the signs' line asks for a sign.
@available(iOS 17.0, *)
final class PaywallCameraMockView: UIView {
    /// The camera screen it is drawn as, in its points (the phone's screen is this, scaled).
    static let design = CGSize(width: 402.0, height: 874.0)
    /// The row's middle: well under the circle's progress, the two together in the middle of what shows of the screen.
    static let rowY: CGFloat = 512.0
    private static let side: CGFloat = 52.0
    /// The page's feature's control, this much bigger.
    static let featuredScale: CGFloat = 1.3

    /// The circle: a little smaller than the camera screen's, in the same place on every page — lower than under the
    /// status bar: it and what is under it (the row; the effects' line) in the middle of what shows over the square's
    /// bottom edge (≈ 590 here).
    static func circleFrame(for feature: DualVideoMessageFeature) -> CGRect {
        return CGRect(x: 51.0, y: 114.0, width: 300.0, height: 300.0)
    }

    /// The circle's square in a view of this size (the phone's screen): the design's, scaled.
    static func circle(in size: CGSize, for feature: DualVideoMessageFeature) -> CGRect {
        let scale = size.width / Self.design.width
        return Self.circleFrame(for: feature).applying(CGAffineTransform(scaleX: scale, y: scale))
    }

    let feature: DualVideoMessageFeature
    let circleFrame: CGRect
    /// The design, scaled to this view's width, from its top.
    let content = UIView()

    private let progress = RecordingProgressArcView()
    /// Dual's page: the flip and Dual, side by side under the circle.
    private let flip: PaywallMockButton?
    private let flipIcon = UIImageView(image: DualVideoMessageIcons.glyph("FlipCamera")?.withRenderingMode(.alwaysTemplate))
    private let dual: PaywallMockButton?
    private let dualIcon = DualShapeIconView()
    /// The shapes' page: their button, under the circle in the middle.
    private let shapes: PaywallMockShapes?
    /// The effects' page: the circle's own button for the signs (on), and the line under the circle asking for one.
    private let reactions: PaywallMockButton?
    private let reactionsIcon = UIImageView()
    private let caption: PaywallGestureCaption?

    /// The demo's finger on the circle, dragging (the PiP across).
    private let finger = PaywallMockFinger()
    private var clock: CADisplayLink?
    /// The live circle's outline now (its landing's ring goes out in it).
    private var circleShape: (() -> DualRoundVideoShapeProfile)?
    private var clockOrigin: CFTimeInterval = 0.0
    private var clockSeconds: Double = 3.4
    private var isDualOn = false

    private static var ink: UIColor {
        return DualVideoMessageColors.primaryText
    }

    init(feature: DualVideoMessageFeature, strings: DualVideoMessageStrings) {
        self.feature = feature
        self.circleFrame = Self.circleFrame(for: feature)
        self.flip = feature == .dual ? PaywallMockButton(style: .light) : nil
        self.dual = feature == .dual ? PaywallMockButton(style: .light) : nil
        self.shapes = feature == .shapes ? PaywallMockShapes() : nil
        self.reactions = feature == .effects ? PaywallMockButton(style: .dark) : nil
        self.caption = feature == .effects ? PaywallGestureCaption(strings: strings) : nil
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        self.content.bounds = CGRect(origin: .zero, size: Self.design)
        self.content.isUserInteractionEnabled = false
        self.addSubview(self.content)

        // The progress round the circle's bottom, as recorded so far.
        self.progress.frame = self.content.bounds
        self.content.addSubview(self.progress)
        self.progress.layout(around: self.circleFrame)

        let ink = Self.ink
        if let flip = self.flip, let dual = self.dual {
            self.flipIcon.tintColor = ink
            flip.icon = self.flipIcon
            self.dualIcon.setColor(ink, animated: false)
            dual.icon = self.dualIcon
            dual.iconSize = CGSize(width: DualShapeIconView.side, height: DualShapeIconView.side)
            self.content.addSubview(flip)
            self.content.addSubview(dual)
        }
        if let shapes = self.shapes {
            self.content.addSubview(shapes)
        }
        if let reactions = self.reactions {
            // (On — the cameras watched for signs —: no ring round it, as round nothing that is on.)
            self.reactionsIcon.contentMode = .center
            reactions.icon = self.reactionsIcon
            reactions.baseSide = 38.0
            self.content.addSubview(reactions)
            self.setReactionsGlyph(on: true)
        }
        if let caption = self.caption {
            self.content.addSubview(caption)
        }
        self.content.addSubview(self.finger)
        self.layoutElements()
        self.updateClock()
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.clock?.invalidate()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = self.bounds.width / Self.design.width
        self.content.transform = .identity
        self.content.bounds = CGRect(origin: .zero, size: Self.design)
        self.content.center = CGPoint(x: self.bounds.midX, y: Self.design.height * scale / 2.0)
        self.content.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    // MARK: Layout

    /// Bounds and centre (never frames): they get transforms as they are pressed.
    private func place(_ view: UIView, _ center: CGPoint, _ size: CGSize) {
        view.bounds = CGRect(origin: .zero, size: size)
        view.center = center
    }

    private func layoutElements() {
        let side = Self.side
        let big = (side * Self.featuredScale).rounded()
        if let flip = self.flip, let dual = self.dual {
            // (The two together under the circle's middle, a little apart.)
            let gap: CGFloat = 22.0
            let left = self.circleFrame.midX - (side + gap + big) / 2.0
            self.place(flip, CGPoint(x: left + side / 2.0, y: Self.rowY), CGSize(width: side, height: side))
            self.place(dual, CGPoint(x: left + side + gap + big / 2.0, y: Self.rowY), CGSize(width: big, height: big))
        }
        if let shapes = self.shapes {
            shapes.scale = Self.featuredScale
            let closed = self.shapesClosedFrame
            self.place(shapes, CGPoint(x: closed.midX, y: closed.midY), closed.size)
        }
        if let reactions = self.reactions {
            let reactionsSide = (38.0 * Self.featuredScale).rounded()
            self.place(reactions, CGPoint(x: self.circleFrame.midX, y: self.circleFrame.minY + 31.0), CGSize(width: reactionsSide, height: reactionsSide))
        }
        if let caption = self.caption {
            // (Where the other pages have their controls.)
            self.place(caption, CGPoint(x: self.circleFrame.midX, y: Self.rowY), caption.size)
        }
    }

    private var shapesClosedFrame: CGRect {
        let side = (Self.side * Self.featuredScale).rounded()
        return CGRect(x: self.circleFrame.midX - side / 2.0, y: Self.rowY - side / 2.0, width: side, height: side)
    }

    /// Open, the island stretches out both ways from its button, with room for the four.
    private var shapesOpenFrame: CGRect {
        let closed = self.shapesClosedFrame
        let width: CGFloat = 276.0
        return CGRect(x: closed.midX - width / 2.0, y: closed.minY, width: width, height: closed.height)
    }

    // MARK: Clock

    /// The progress runs while the demo does (on from where it was: a recording goes on).
    func setClockRunning(_ running: Bool) {
        self.caption?.setCycling(running)
        if running {
            guard self.clock == nil else {
                return
            }
            self.clockOrigin = CACurrentMediaTime() - self.clockSeconds
            let link = CADisplayLink(target: PaywallMockClockTarget(self), selector: #selector(PaywallMockClockTarget.tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 10.0, maximum: 30.0, preferred: 30.0)
            link.add(to: .main, forMode: .common)
            self.clock = link
        } else {
            self.clock?.invalidate()
            self.clock = nil
        }
    }

    fileprivate func updateClock() {
        if self.clock != nil {
            self.clockSeconds = min(CACurrentMediaTime() - self.clockOrigin, 59.0)
        }
        // (A minute at most, as the camera's.)
        self.progress.setProgress(CGFloat(self.clockSeconds / 60.0))
    }

    // MARK: The circle

    /// No circle on the screen (it is on its way, in or on to another phone): nothing of its own round it — its progress,
    /// its 👍 (`animated`: they go as it leaves; `quickly`: at once, out of its way).
    func awaitCircle(animated: Bool = false, quickly: Bool = false) {
        let hide = {
            self.progress.alpha = 0.0
            if let reactions = self.reactions {
                reactions.alpha = 0.0
                reactions.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
            }
        }
        guard animated else {
            hide()
            return
        }
        UIView.animate(withDuration: quickly ? 0.09 : 0.2, delay: 0.0, options: [.curveEaseOut, .beginFromCurrentState], animations: hide)
    }

    /// The circle has come down in its place: its progress is drawn out under it, its 👍 pops out on it.
    func circleArrived() {
        if self.progress.alpha < 0.01 {
            self.progress.alpha = 1.0
            self.progress.reveal()
        }
        if let reactions = self.reactions, reactions.alpha < 0.01 {
            UIView.animate(withDuration: 0.14, delay: 0.1, options: [.beginFromCurrentState]) {
                reactions.alpha = 1.0
            }
            UIView.animate(springDuration: 0.42, bounce: 0.4, initialSpringVelocity: 0.0, delay: 0.1, options: [.beginFromCurrentState]) {
                reactions.transform = .identity
            }
        }
    }

    // MARK: Demo

    /// The live circle's animator: its shape for the progress round it and its landing's ring, its PiP's corner for Dual's
    /// icon.
    func follow(_ animator: DualRoundVideoLayoutAnimator) {
        self.progress.followShape { time in
            return animator.shape(at: time)
        }
        self.circleShape = { [weak animator] in
            return animator?.shape(at: CACurrentMediaTime()).profile ?? .circle
        }
        self.dualIcon.setCorner(animator.pipCorner, animated: false)
    }

    /// Dual tapped: on, its glass blue and its icon white with a twist (the camera's); off, back.
    func tapDual(on: Bool) {
        guard let dual = self.dual else {
            return
        }
        self.touch(dual)
        self.isDualOn = on
        dual.glass.setTint(on ? DualVideoMessageColors.accent.withAlphaComponent(0.9) : nil, animated: true)
        self.dualIcon.setColor(on ? .white : Self.ink, animated: true)
        Nudge.add("transform.rotation.z", peak: on ? 0.4 : -0.4, to: self.dualIcon.layer)
    }

    /// A finger's tap on one of its controls (`at`: where on it, in the design's points; its middle by default): the
    /// touch shows, the glass swells and lights up under it.
    private func touch(_ view: UIView, at point: CGPoint? = nil) {
        PaywallMockTouch.tap(view)
        self.finger.tap(at: point ?? view.center)
    }

    /// The PiP has gone into `corner`: Dual's icon shows it there.
    func setPipCorner(_ corner: DualRoundVideoCorner) {
        self.dualIcon.setCorner(corner, animated: true)
    }

    /// The demo's finger comes down on the circle at `point` (in its square, 0…1).
    func pressFinger(at point: CGPoint) {
        self.finger.press(at: self.designPoint(point))
    }

    /// The finger, down, moves to `point` (in the circle's square).
    func moveFinger(to point: CGPoint) {
        self.finger.move(to: self.designPoint(point))
    }

    /// The finger lifts off.
    func liftFinger(animated: Bool = true) {
        self.finger.lift(animated: animated)
    }

    private func designPoint(_ point: CGPoint) -> CGPoint {
        return CGPoint(x: self.circleFrame.minX + point.x * self.circleFrame.width, y: self.circleFrame.minY + point.y * self.circleFrame.height)
    }

    /// The flip tapped: its arrows turn half round.
    func tapFlip() {
        guard let flip = self.flip else {
            return
        }
        self.touch(flip)
        let animation = CABasicAnimation(keyPath: "transform.rotation.z")
        animation.fromValue = -CGFloat.pi
        animation.toValue = 0.0
        animation.isAdditive = true
        animation.duration = 0.36
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.0, 0.2, 1.0)
        self.flipIcon.layer.add(animation, forKey: nil)
    }

    /// The island open, `open`, with `selected` chosen — as a page starts (open on the shape tapped on the camera, as the
    /// camera's island was), at once.
    func showShapes(open: Bool, selected: DualRoundVideoShape) {
        guard let shapes = self.shapes else {
            return
        }
        shapes.select(selected)
        shapes.setOpen(open, animated: false)
        let frame = open ? self.shapesOpenFrame : self.shapesClosedFrame
        self.place(shapes, CGPoint(x: frame.midX, y: frame.midY), frame.size)
        shapes.layoutIfNeeded()
    }

    var isShapesOpen: Bool {
        return self.shapes?.isOpen ?? false
    }

    /// The circle has gone out of it: its controls settle back as the page starts, on their springs — Dual off, the island
    /// as it starts (`shape` chosen, open or closed).
    func settle(shape: DualRoundVideoShape, open: Bool) {
        self.setClockRunning(false)
        self.finger.lift(animated: true)
        if self.isDualOn, let dual = self.dual {
            self.isDualOn = false
            dual.glass.setTint(nil, animated: true)
            self.dualIcon.setColor(Self.ink, animated: true)
        }
        if let shapes = self.shapes, shapes.selected != shape || shapes.isOpen != open {
            shapes.select(shape, animated: true)
            shapes.setOpen(open)
            let frame = open ? self.shapesOpenFrame : self.shapesClosedFrame
            UIView.animate(springDuration: 0.46, bounce: 0.16, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState]) {
                self.place(shapes, CGPoint(x: frame.midX, y: frame.midY), frame.size)
                shapes.layoutIfNeeded()
            }
        }
    }

    /// The shapes' button tapped: the island opens out of it both ways, its shapes coming out from behind the chosen one.
    func openShapes() {
        guard let shapes = self.shapes, !shapes.isOpen else {
            return
        }
        self.touch(shapes)
        shapes.setOpen(true)
        let open = self.shapesOpenFrame
        UIView.animate(springDuration: 0.5, bounce: 0.2, initialSpringVelocity: 0.0, delay: 0.06, options: [.beginFromCurrentState]) {
            self.place(shapes, CGPoint(x: open.midX, y: open.midY), open.size)
            shapes.layoutIfNeeded()
        }
    }

    /// A shape picked on the open island: its cell swells under the finger and it fills blue; the circle above takes it
    /// (its owner morphs the live one), and so does the progress.
    func pick(_ shape: DualRoundVideoShape) {
        guard let shapes = self.shapes else {
            return
        }
        shapes.pick(shape)
        if let cell = shapes.cellCenter(of: shape) {
            self.finger.tap(at: shapes.convert(cell, to: self.content))
        }
    }

    /// The island closes back into its button (the chosen shape on it).
    func closeShapes() {
        guard let shapes = self.shapes, shapes.isOpen else {
            return
        }
        shapes.setOpen(false)
        let closed = self.shapesClosedFrame
        UIView.animate(springDuration: 0.46, bounce: 0.16, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState]) {
            self.place(shapes, CGPoint(x: closed.midX, y: closed.midY), closed.size)
            shapes.layoutIfNeeded()
        }
    }

    /// The circle's 👍: on (filled, yellow) — the cameras are watched for signs.
    private func setReactionsGlyph(on: Bool) {
        let glyph = UIImage(systemName: on ? "hand.thumbsup.fill" : "hand.thumbsup", withConfiguration: DualVideoMessageIcons.symbolConfiguration)?.withRenderingMode(.alwaysTemplate)
        self.reactionsIcon.image = glyph
        self.reactionsIcon.tintColor = on ? DualVideoMessageColors.dialCurrent : DualVideoMessageColors.dialWhite
    }

    /// A sign was shown to the camera (seen in the live circle): the line under it takes that sign with a pop and lights
    /// up, the 👍 nods.
    func signSeen(_ kind: DualRoundVideoReaction.Kind) {
        self.caption?.seen(kind)
        Nudge.add("transform.rotation.z", peak: 0.3, to: self.reactionsIcon.layer)
        Nudge.add("transform.scale", peak: 0.16, to: self.reactionsIcon.layer)
    }

    /// Back as it was before its demo (its page went off the screen, out of sight).
    func reset() {
        self.setClockRunning(false)
        self.finger.lift(animated: false)
        if self.isDualOn, let dual = self.dual {
            self.isDualOn = false
            dual.glass.setTint(nil, animated: false)
            self.dualIcon.setColor(Self.ink, animated: false)
        }
        if let shapes = self.shapes {
            if shapes.isOpen {
                shapes.setOpen(false)
                let closed = self.shapesClosedFrame
                self.place(shapes, CGPoint(x: closed.midX, y: closed.midY), closed.size)
            }
            shapes.reset()
        }
        self.caption?.reset()
    }

    // MARK: Leap and landing

    /// Four-pointed sparks in the square's colours (pink, violet, blue).
    private static let leapSparks: [CGImage] = {
        let side: CGFloat = 32.0
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        return [0xe46ace, 0x8878ff, 0x6b93ff].compactMap { rgb in
            UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
                let c = side / 2.0
                let path = UIBezierPath()
                path.move(to: CGPoint(x: c, y: 0.0))
                path.addQuadCurve(to: CGPoint(x: side, y: c), controlPoint: CGPoint(x: c + 2.5, y: c - 2.5))
                path.addQuadCurve(to: CGPoint(x: c, y: side), controlPoint: CGPoint(x: c + 2.5, y: c + 2.5))
                path.addQuadCurve(to: CGPoint(x: 0.0, y: c), controlPoint: CGPoint(x: c - 2.5, y: c + 2.5))
                path.addQuadCurve(to: CGPoint(x: c, y: 0.0), controlPoint: CGPoint(x: c - 2.5, y: c - 2.5))
                path.close()
                UIColor(rgb: UInt32(rgb)).setFill()
                path.fill()
            }.cgImage
        }
    }()

    /// The circle leaps up off the screen: a few sparks in Premium's colours puff out over the glass from under its edge
    /// (in its shape) and go.
    func feelLeap() {
        let images = Self.leapSparks
        guard !images.isEmpty else {
            return
        }
        let center = CGPoint(x: self.circleFrame.midX, y: self.circleFrame.midY)
        let radius = self.circleFrame.width / 2.0
        let profile = self.circleShape?() ?? .circle
        let count = 9
        let turn = CGFloat.random(in: 0.0 ... (2.0 * .pi))
        for index in 0 ..< count {
            let angle = turn + 2.0 * .pi * CGFloat(index) / CGFloat(count) + CGFloat.random(in: -0.25 ... 0.25)
            guard let edge = profile.outlinePoints(center: center, radius: radius, offset: -2.0, angles: [Double(angle)]).first else {
                continue
            }
            // (In the screen's design points: about half that on the phone.)
            let reach = CGFloat.random(in: 26.0 ... 46.0)
            let side = CGFloat.random(in: 18.0 ... 26.0)
            let end = CGPoint(x: edge.x + cos(angle) * reach, y: edge.y + sin(angle) * reach)
            let spark = CALayer()
            spark.contents = images[index % images.count]
            spark.bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
            spark.position = end
            spark.opacity = 0.0
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = NSValue(cgPoint: edge)
            move.toValue = NSValue(cgPoint: end)
            move.timingFunction = CAMediaTimingFunction(controlPoints: 0.1, 0.7, 0.3, 1.0)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 0.95, 0.0]
            fade.keyTimes = [0.0, 0.18, 1.0]
            let shrink = CAKeyframeAnimation(keyPath: "transform")
            shrink.values = [
                CATransform3DMakeScale(0.5, 0.5, 1.0),
                CATransform3DRotate(CATransform3DMakeScale(1.15, 1.15, 1.0), 0.5, 0.0, 0.0, 1.0),
                CATransform3DRotate(CATransform3DMakeScale(0.2, 0.2, 1.0), 1.3, 0.0, 0.0, 1.0)
            ].map { NSValue(caTransform3D: $0) }
            shrink.keyTimes = [0.0, 0.3, 1.0]
            let group = CAAnimationGroup()
            group.animations = [move, fade, shrink]
            group.duration = Double.random(in: 0.48 ... 0.62)
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                spark.removeFromSuperlayer()
            }
            self.content.layer.insertSublayer(spark, at: 0)
            spark.add(group, forKey: "puff")
            CATransaction.commit()
        }
    }

    /// The circle has landed on the screen (`strength`: 1 flown in, less coming down from another phone): a breath of
    /// light goes out from under its edge, in its shape — soft, glowing, gone in a moment — and the controls give a
    /// little as it reaches them, the nearest first.
    func feelLanding(_ strength: CGFloat) {
        let profile = self.circleShape?() ?? .circle
        let reach: CGFloat = 30.0
        let frame = self.circleFrame.insetBy(dx: -reach, dy: -reach)
        let ring = CAShapeLayer()
        ring.bounds = CGRect(origin: .zero, size: frame.size)
        ring.position = CGPoint(x: frame.midX, y: frame.midY)
        ring.path = profile.outlinePath(center: CGPoint(x: frame.width / 2.0, y: frame.height / 2.0), radius: self.circleFrame.width / 2.0, offset: 1.0, start: 0.0, sweep: 2.0 * .pi, closed: true)
        ring.fillColor = nil
        ring.strokeColor = UIColor(white: 1.0, alpha: 0.85).cgColor
        ring.lineWidth = 1.6
        // (Its glow: the light round the line, not a line.)
        ring.shadowColor = UIColor.white.cgColor
        ring.shadowOpacity = 1.0
        ring.shadowRadius = 8.0
        ring.shadowOffset = .zero
        ring.opacity = 0.0
        self.content.layer.insertSublayer(ring, at: 0)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1.0
        grow.toValue = 1.0 + reach / (self.circleFrame.width / 2.0) * 0.8
        grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.12, 0.62, 0.3, 1.0)
        // (Dimming as it goes out — never a ring left standing round it.)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, Float(0.42 * strength), 0.0]
        fade.keyTimes = [0.0, 0.14, 1.0]
        fade.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(controlPoints: 0.25, 0.6, 0.4, 1.0)]
        let thin = CABasicAnimation(keyPath: "lineWidth")
        thin.fromValue = 2.0
        thin.toValue = 0.4
        thin.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let group = CAAnimationGroup()
        group.animations = [grow, fade, thin]
        group.duration = 0.7
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            ring.removeFromSuperlayer()
        }
        ring.add(group, forKey: "ring")
        CATransaction.commit()

        Nudge.add("transform.scale", peak: -0.015 * strength, to: self.progress.layer, stiffness: 300.0, damping: 18.0)
        // (The glass on UIKit's springs: Core Animation's nudge on live glass turns it grey while it runs. The 👍 on the
        // circle is popping in meanwhile.)
        let center = CGPoint(x: self.circleFrame.midX, y: self.circleFrame.midY)
        let views: [UIView] = [self.flip, self.dual, self.shapes, self.caption].compactMap { $0 }
        for view in views {
            let distance = max(0.0, hypot(view.center.x - center.x, view.center.y - center.y) - self.circleFrame.width / 2.0)
            PaywallMockTouch.give(view, by: 0.05 * strength, after: Double(distance) / 700.0)
        }
    }
}

@available(iOS 17.0, *)
private final class PaywallMockClockTarget {
    private weak var mock: PaywallCameraMockView?

    init(_ mock: PaywallCameraMockView) {
        self.mock = mock
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let mock = self.mock else {
            link.invalidate()
            return
        }
        mock.updateClock()
    }
}

// MARK: - Touch

/// A finger's tap on the miniature's glass, as live glass answers one on the camera screen: it swells and lights up under
/// it, and settles back with a little give.
@available(iOS 17.0, *)
enum PaywallMockTouch {
    static func tap(_ view: UIView) {
        UIView.animate(springDuration: 0.16, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState]) {
            view.transform = CGAffineTransform(scaleX: 1.14, y: 1.14)
        } completion: { _ in
            UIView.animate(springDuration: 0.42, bounce: 0.4, initialSpringVelocity: 0.0, delay: 0.04, options: [.beginFromCurrentState]) {
                view.transform = .identity
            }
        }
        (view as? PaywallMockButton)?.glass.light()
        (view as? PaywallMockShapes)?.glass.light()
    }

    /// Gives `by` (of its size) a moment `after`, and springs back with a little give — on UIKit's springs, as its glass
    /// needs.
    static func give(_ view: UIView, by amount: CGFloat, after delay: Double) {
        UIView.animate(withDuration: 0.09, delay: delay, options: [.curveEaseOut, .beginFromCurrentState]) {
            view.transform = CGAffineTransform(scaleX: 1.0 - amount, y: 1.0 - amount)
        } completion: { _ in
            UIView.animate(springDuration: 0.5, bounce: 0.4, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState]) {
                view.transform = .identity
            }
        }
    }

    /// Swells `by` (of its size) and settles back with a little give.
    static func swell(_ view: UIView, by amount: CGFloat) {
        UIView.animate(springDuration: 0.14, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState]) {
            view.transform = CGAffineTransform(scaleX: 1.0 + amount, y: 1.0 + amount)
        } completion: { _ in
            UIView.animate(springDuration: 0.42, bounce: 0.4, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState]) {
                view.transform = .identity
            }
        }
    }
}

// MARK: - Glass

/// The camera screen's glass, real (`GlassBackgroundView`: Liquid Glass, a capsule): plain, or dark-tinted for the
/// circle's own controls and lines (as the camera's 👍 on the circle); blue for a feature on. Resized inside an
/// animation block, it goes on the spring. Under a finger it lights up from the middle, as live glass does.
@available(iOS 17.0, *)
final class PaywallMockGlass: UIView {
    enum Style {
        case light
        case dark
    }

    private let style: Style
    private let glass: GlassBackgroundView
    /// The light under a finger: from the middle out, in the glass.
    private let lightView = PaywallMockGradientView()

    init(style: Style) {
        self.style = style
        self.glass = GlassBackgroundView(tint: style == .dark ? DualVideoMessageColors.dialGlass : nil)
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        self.glass.isUserInteractionEnabled = false
        self.addSubview(self.glass)
        let light = self.lightView.gradient
        light.type = .radial
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.lightView.isUserInteractionEnabled = false
        self.lightView.alpha = 0.0
        self.lightView.layer.cornerCurve = .continuous
        self.lightView.clipsToBounds = true
        self.glass.contentView.addSubview(self.lightView)
        self.updateLight()
        self.registerForTraitChanges(UIView.themeTraits) { (self: PaywallMockGlass, _) in
            self.updateLight()
        }
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// The light under a finger: softer on night glass, where by day's would glare.
    private func updateLight() {
        let alpha: CGFloat = self.style == .light ? (self.traitCollection.isNight ? 0.32 : 0.55) : 0.28
        self.lightView.gradient.colors = [UIColor(white: 1.0, alpha: alpha).cgColor, UIColor(white: 1.0, alpha: 0.0).cgColor]
    }

    /// Blue glass (a feature on), or back.
    func setTint(_ tint: UIColor?, animated: Bool) {
        let tint = tint ?? (self.style == .dark ? DualVideoMessageColors.dialGlass : nil)
        guard animated else {
            self.glass.setTint(tint)
            return
        }
        UIView.animate(withDuration: 0.25, delay: 0.0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.glass.setTint(tint)
        }
    }

    /// Lights up under a finger, and dims back.
    func light() {
        UIView.animate(withDuration: 0.1, delay: 0.0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.lightView.alpha = 1.0
        } completion: { _ in
            UIView.animate(withDuration: 0.4, delay: 0.06, options: [.curveEaseInOut, .beginFromCurrentState]) {
                self.lightView.alpha = 0.0
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        self.glass.frame = bounds
        self.lightView.frame = bounds
        self.lightView.layer.cornerRadius = min(bounds.width, bounds.height) / 2.0
    }
}

@available(iOS 17.0, *)
final class PaywallMockGradientView: UIView {
    override class var layerClass: AnyClass {
        return CAGradientLayer.self
    }

    var gradient: CAGradientLayer {
        return self.layer as! CAGradientLayer
    }
}

/// The demo's finger on the miniature: a soft light dot (a touch, as screen recordings show one), pressed in where it
/// comes down, following, and lifting off — growing a little as it goes.
@available(iOS 17.0, *)
final class PaywallMockFinger: UIView {
    private static let side: CGFloat = 44.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.bounds = CGRect(x: 0.0, y: 0.0, width: Self.side, height: Self.side)
        self.layer.cornerRadius = Self.side / 2.0
        self.backgroundColor = UIColor(white: 1.0, alpha: 0.38)
        self.layer.borderWidth = 1.5
        self.layer.borderColor = UIColor(white: 1.0, alpha: 0.75).cgColor
        self.layer.shadowColor = UIColor.black.cgColor
        self.layer.shadowOpacity = 0.18
        self.layer.shadowRadius = 6.0
        self.layer.shadowOffset = CGSize(width: 0.0, height: 2.0)
        self.layer.shadowPath = UIBezierPath(ovalIn: self.bounds).cgPath
        self.alpha = 0.0
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    func press(at point: CGPoint) {
        self.layer.removeAllAnimations()
        self.center = point
        self.alpha = 0.0
        self.transform = CGAffineTransform(scaleX: 1.35, y: 1.35)
        UIView.animate(withDuration: 0.1, delay: 0.0, options: [.curveEaseOut]) {
            self.alpha = 1.0
        }
        UIView.animate(springDuration: 0.26, bounce: 0.2, initialSpringVelocity: 0.0, delay: 0.0, options: []) {
            self.transform = .identity
        }
    }

    func move(to point: CGPoint) {
        self.center = point
    }

    /// A tap at `point`: down, and up again a moment later.
    func tap(at point: CGPoint) {
        self.press(at: point)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            self?.lift(animated: true)
        }
    }

    func lift(animated: Bool) {
        guard self.alpha > 0.0 else {
            return
        }
        guard animated else {
            self.layer.removeAllAnimations()
            self.alpha = 0.0
            self.transform = .identity
            return
        }
        UIView.animate(withDuration: 0.24, delay: 0.0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.alpha = 0.0
            self.transform = CGAffineTransform(scaleX: 1.3, y: 1.3)
        }
    }
}

// MARK: - Button

/// One of the miniature's buttons: its glass, its icon in the middle (drawn for `baseSide`: a bigger button, a bigger
/// icon).
@available(iOS 17.0, *)
final class PaywallMockButton: UIView {
    let glass: PaywallMockGlass
    var icon: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let icon = self.icon {
                icon.isUserInteractionEnabled = false
                (icon as? UIImageView)?.contentMode = .center
                self.addSubview(icon)
            }
            self.setNeedsLayout()
        }
    }
    var iconSize = CGSize(width: 30.0, height: 30.0)
    var baseSide: CGFloat = 52.0

    init(style: PaywallMockGlass.Style) {
        self.glass = PaywallMockGlass(style: style)
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        self.addSubview(self.glass)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.glass.frame = self.bounds
        if let icon = self.icon {
            let scale = min(self.bounds.width, self.bounds.height) / self.baseSide
            icon.transform = .identity
            icon.bounds = CGRect(origin: .zero, size: self.iconSize)
            icon.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
            icon.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }
}

// MARK: - Shapes

/// The shapes' island, as the camera's: closed, a button with the chosen shape's outline; open, over the row, every
/// shape in a line, the chosen one filled blue.
@available(iOS 17.0, *)
final class PaywallMockShapes: UIView {
    let glass = PaywallMockGlass(style: .light)
    private(set) var selected: DualRoundVideoShape = .circle
    private(set) var isOpen = false
    /// Its cells and glyphs' size (the page's feature: bigger).
    var scale: CGFloat = 1.0 {
        didSet {
            self.layoutGlyphs()
            self.setNeedsLayout()
        }
    }
    private var cells: [UIView] = []
    private var glyphs: [CAShapeLayer] = []
    private static let cellSide: CGFloat = 40.0
    private static let glyphSide: CGFloat = 20.0
    private static let inset: CGFloat = 6.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.addSubview(self.glass)
        for shape in DualRoundVideoShape.allCases {
            let cell = UIView()
            cell.isUserInteractionEnabled = false
            let glyph = CAShapeLayer()
            glyph.path = shape.profile.path(center: CGPoint(x: Self.glyphSide / 2.0, y: Self.glyphSide / 2.0), radius: Self.glyphSide / 2.0 / 1.1, pointsPerTurn: DualRoundVideoShapeProfile.glyphPointsPerTurn)
            glyph.bounds = CGRect(x: 0.0, y: 0.0, width: Self.glyphSide, height: Self.glyphSide)
            glyph.lineJoin = .round
            cell.layer.addSublayer(glyph)
            self.addSubview(cell)
            self.cells.append(cell)
            self.glyphs.append(glyph)
        }
        self.layoutGlyphs()
        self.updateGlyphs(animated: false)
        // (The glyphs' ink is on their layers: again when the screen turns light or dark.)
        self.registerForTraitChanges(UIView.themeTraits) { (self: PaywallMockShapes, _) in
            self.updateGlyphs(animated: false)
        }
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// Where a shape's cell is (in its own points), open.
    func cellCenter(of shape: DualRoundVideoShape) -> CGPoint? {
        guard let index = DualRoundVideoShape.allCases.firstIndex(of: shape) else {
            return nil
        }
        return self.cells[index].center
    }

    private func layoutGlyphs() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = Self.cellSide * self.scale
        for glyph in self.glyphs {
            glyph.position = CGPoint(x: side / 2.0, y: side / 2.0)
            glyph.transform = CATransform3DMakeScale(self.scale, self.scale, 1.0)
        }
        CATransaction.commit()
    }

    private func updateGlyphs(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.2)
        let selectedIndex = DualRoundVideoShape.allCases.firstIndex(of: self.selected) ?? 0
        for (index, glyph) in self.glyphs.enumerated() {
            let isFilled = self.isOpen && index == selectedIndex
            glyph.fillColor = isFilled ? self.themed(DualVideoMessageColors.accent) : UIColor.clear.cgColor
            glyph.strokeColor = isFilled ? UIColor.clear.cgColor : self.themed(DualVideoMessageColors.primaryText)
            glyph.lineWidth = isFilled ? 0.0 : DualVideoMessageIcons.lineWidth
        }
        CATransaction.commit()
    }

    /// Open or closed (its owner sizes it, on a spring, laying it out inside the block).
    func setOpen(_ open: Bool, animated: Bool = true) {
        self.isOpen = open
        self.updateGlyphs(animated: animated)
        self.setNeedsLayout()
    }

    /// Chosen without a finger (as a page starts): filled, or on the closed button (its owner lays it out).
    func select(_ shape: DualRoundVideoShape, animated: Bool = false) {
        self.selected = shape
        self.updateGlyphs(animated: animated)
        self.setNeedsLayout()
    }

    func pick(_ shape: DualRoundVideoShape) {
        guard let index = DualRoundVideoShape.allCases.firstIndex(of: shape) else {
            return
        }
        self.selected = shape
        self.updateGlyphs(animated: true)
        // (Swells under the finger and settles with a little give.)
        Nudge.add("transform.scale", peak: 0.3, to: self.glyphs[index], stiffness: 300.0, damping: 15.0)
    }

    func reset() {
        self.selected = .circle
        self.isOpen = false
        self.updateGlyphs(animated: false)
        self.setNeedsLayout()
        self.layoutIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.glass.frame = self.bounds
        let side = Self.cellSide * self.scale
        let inset = Self.inset * self.scale
        let selectedIndex = DualRoundVideoShape.allCases.firstIndex(of: self.selected) ?? 0
        let share = (self.bounds.width - 2.0 * inset) / CGFloat(self.cells.count)
        for (index, cell) in self.cells.enumerated() {
            cell.bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
            if self.isOpen {
                cell.center = CGPoint(x: inset + share * (CGFloat(index) + 0.5), y: self.bounds.midY)
            } else {
                cell.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
            }
            // Closed, the others wait unseen behind the chosen one, to come out from there.
            let isShown = self.isOpen || index == selectedIndex
            cell.alpha = isShown ? 1.0 : 0.0
            cell.transform = isShown ? .identity : CGAffineTransform(scaleX: 0.4, y: 0.4)
        }
    }
}

// MARK: - Asking for a sign

/// The effects' page's line under the circle, where the other pages have their controls: a dark glass capsule asking
/// for a sign — "Show 👍 to the camera" — the sign in it rolling over to the next every so often (👍 ✌️ 🤘 👌 🫶 👋), waving
/// as it comes, a light going along the glass now and then. A sign shown to the camera (seen in the live circle, its
/// effect bursting out of it): the line takes that sign at once with a pop and lights up in Premium's colours a moment,
/// then goes on asking.
@available(iOS 17.0, *)
final class PaywallGestureCaption: UIView {
    private static let kinds: [DualRoundVideoReaction.Kind] = [.like, .peace, .rock, .ok, .heartHands, .wave]
    private static let height: CGFloat = 54.0
    private static let slot: CGFloat = 32.0
    private static let font = UIFont.systemFont(ofSize: 20.0, weight: .semibold)

    private let glass = PaywallMockGlass(style: .dark)
    /// Premium's colours, lit as a sign is seen.
    private let glow = PaywallMockGradientView()
    private let sheenClip = UIView()
    private let sheen = CAGradientLayer()
    private let before = DualVideoMessageTextView()
    private let after = DualVideoMessageTextView()
    private let signSlot = UIView()
    private var signLabel: DualVideoMessageTextView
    private var index = 0
    private var timer: Timer?
    private var isCycling = false
    /// A sign was just seen: the rolling waits.
    private var pausedUntil: CFTimeInterval = 0.0
    let size: CGSize

    init(strings: DualVideoMessageStrings) {
        self.signLabel = Self.makeSign(Self.kinds[0])
        self.before.text = strings.premiumShowSign.before
        self.after.text = strings.premiumShowSign.after
        for label in [self.before, self.after] {
            label.font = Self.font
            label.textColor = .white
            label.sizeToFit()
        }
        let padding: CGFloat = 22.0
        // (A language may have the sign first or last.)
        let beforeWidth = strings.premiumShowSign.before.isEmpty ? 0.0 : self.before.bounds.width + 6.0
        let afterWidth = strings.premiumShowSign.after.isEmpty ? 0.0 : 6.0 + self.after.bounds.width
        let width = ceil(padding * 2.0 + beforeWidth + Self.slot + afterWidth)
        self.size = CGSize(width: width, height: Self.height)
        super.init(frame: CGRect(origin: .zero, size: self.size))
        self.isUserInteractionEnabled = false
        self.addSubview(self.glass)
        let gradient = self.glow.gradient
        gradient.colors = PremiumColors.button.map(\.cgColor)
        gradient.startPoint = CGPoint(x: 0.0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.glow.alpha = 0.0
        self.glow.clipsToBounds = true
        self.glow.layer.cornerCurve = .continuous
        self.addSubview(self.glow)
        self.sheenClip.clipsToBounds = true
        self.sheenClip.layer.cornerCurve = .continuous
        self.sheen.colors = [UIColor(white: 1.0, alpha: 0.0).cgColor, UIColor(white: 1.0, alpha: 0.2).cgColor, UIColor(white: 1.0, alpha: 0.0).cgColor]
        self.sheen.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.sheen.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.sheenClip.layer.addSublayer(self.sheen)
        self.addSubview(self.sheenClip)
        let midY = Self.height / 2.0
        self.before.center = CGPoint(x: padding + self.before.bounds.width / 2.0, y: midY)
        self.signSlot.bounds = CGRect(x: 0.0, y: 0.0, width: Self.slot, height: Self.slot)
        self.signSlot.center = CGPoint(x: padding + beforeWidth + Self.slot / 2.0, y: midY)
        self.after.center = CGPoint(x: self.signSlot.center.x + Self.slot / 2.0 + 6.0 + self.after.bounds.width / 2.0, y: midY)
        self.addSubview(self.before)
        self.addSubview(self.signSlot)
        self.addSubview(self.after)
        self.signSlot.addSubview(self.signLabel)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.timer?.invalidate()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        let radius = bounds.height / 2.0
        self.glass.frame = bounds
        self.glow.frame = bounds
        self.glow.layer.cornerRadius = radius
        self.sheenClip.frame = bounds
        self.sheenClip.layer.cornerRadius = radius
        self.sheen.bounds = CGRect(x: 0.0, y: 0.0, width: bounds.width * 0.45, height: bounds.height)
        if self.sheen.animation(forKey: "sweep") == nil {
            self.sheen.position = CGPoint(x: -bounds.width, y: bounds.midY)
        }
    }

    private static func makeSign(_ kind: DualRoundVideoReaction.Kind) -> DualVideoMessageTextView {
        let label = DualVideoMessageTextView()
        label.text = kind.emoji
        label.font = UIFont.systemFont(ofSize: 24.0)
        label.sizeToFit()
        label.center = CGPoint(x: Self.slot / 2.0, y: Self.slot / 2.0)
        return label
    }

    /// Rolls on from sign to sign while the demo plays (and the light goes along it now and then).
    func setCycling(_ cycling: Bool) {
        guard cycling != self.isCycling else {
            return
        }
        self.isCycling = cycling
        self.timer?.invalidate()
        self.timer = nil
        guard cycling else {
            return
        }
        let timer = Timer(timeInterval: 1.9, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        self.sweep()
    }

    private var ticks = 0

    private func tick() {
        guard CACurrentMediaTime() >= self.pausedUntil else {
            return
        }
        self.ticks += 1
        self.index = (self.index + 1) % Self.kinds.count
        self.roll(to: Self.kinds[self.index])
        if self.ticks % 2 == 0 {
            self.sweep()
        }
    }

    /// The light along the glass, once.
    private func sweep() {
        let width = self.bounds.width
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -width * 0.25
        sweep.toValue = width * 1.25
        sweep.duration = 1.1
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        self.sheen.add(sweep, forKey: "sweep")
    }

    /// The sign in the line rolls over to `kind`: the old one up and away, the new one up from under it with a bounce,
    /// waving as it comes.
    private func roll(to kind: DualRoundVideoReaction.Kind, pop: Bool = false) {
        let old = self.signLabel
        let new = Self.makeSign(kind)
        self.signLabel = new
        new.alpha = 0.0
        new.transform = CGAffineTransform(translationX: 0.0, y: 16.0).scaledBy(x: 0.5, y: 0.5)
        self.signSlot.addSubview(new)
        UIView.animate(withDuration: 0.22, delay: 0.0, options: [.curveEaseIn, .beginFromCurrentState]) {
            old.alpha = 0.0
            old.transform = CGAffineTransform(translationX: 0.0, y: -16.0).scaledBy(x: 0.5, y: 0.5)
        } completion: { _ in
            old.removeFromSuperview()
        }
        UIView.animate(withDuration: 0.16, delay: 0.06, options: [.curveEaseOut]) {
            new.alpha = 1.0
        }
        UIView.animate(springDuration: pop ? 0.5 : 0.44, bounce: pop ? 0.45 : 0.3, initialSpringVelocity: 0.0, delay: 0.05, options: []) {
            new.transform = pop ? CGAffineTransform(scaleX: 1.25, y: 1.25) : .identity
        } completion: { _ in
            guard pop else {
                return
            }
            UIView.animate(springDuration: 0.4, bounce: 0.3, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState]) {
                new.transform = .identity
            }
        }
        // (A wave as it comes.)
        Nudge.add("transform.rotation.z", peak: 0.28, to: new.layer, stiffness: 260.0, damping: 9.0)
    }

    /// A sign seen in the cameras: the line takes it at once, pops and lights up; the rolling waits a while.
    func seen(_ kind: DualRoundVideoReaction.Kind) {
        self.pausedUntil = CACurrentMediaTime() + 2.6
        if let index = Self.kinds.firstIndex(of: kind) {
            self.index = index
        }
        self.roll(to: kind, pop: true)
        PaywallMockTouch.swell(self, by: 0.07)
        UIView.animate(withDuration: 0.14, delay: 0.0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.glow.alpha = 0.95
        } completion: { _ in
            UIView.animate(withDuration: 0.9, delay: 0.5, options: [.curveEaseInOut, .beginFromCurrentState]) {
                self.glow.alpha = 0.0
            }
        }
        self.sweep()
    }

    /// Back to asking for 👍, still (out of sight).
    func reset() {
        self.setCycling(false)
        self.pausedUntil = 0.0
        self.index = 0
        self.ticks = 0
        self.glow.layer.removeAllAnimations()
        self.glow.alpha = 0.0
        self.signLabel.removeFromSuperview()
        self.signSlot.subviews.forEach { $0.removeFromSuperview() }
        self.signLabel = Self.makeSign(Self.kinds[0])
        self.signSlot.addSubview(self.signLabel)
    }
}
