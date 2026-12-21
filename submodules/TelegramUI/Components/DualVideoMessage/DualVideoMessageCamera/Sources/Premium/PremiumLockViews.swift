import UIKit
import Display

/// Telegram Premium's colours (Telegram-iOS: the premium star and badges, and the subscribe button).
enum PremiumColors {
    /// Blue through violet to pink: the star, the badges.
    static let badge: [UIColor] = [UIColor(rgb: 0x6b93ff), UIColor(rgb: 0x976fff), UIColor(rgb: 0xe46ace)]
    /// The subscribe button, left to right.
    static let button: [UIColor] = [UIColor(rgb: 0x0077ff), UIColor(rgb: 0x6b93ff), UIColor(rgb: 0x8878ff), UIColor(rgb: 0xe46ace)]
}

/// A Premium lock on a button: a small Liquid Glass island of its own in Premium's colours — the glass tinted Premium's
/// violet, its gradient over it — with a white padlock on it (drawn round and soft, `PadlockView`), sitting on the
/// button's round edge at its top right (over the edge, as a badge). It doesn't take touches — the button does, and
/// opens the paywall.
///
/// It is part of its island: it comes and goes with it — with its glass as it materializes and dematerializes
/// (`setHostShown`, from the island's glass), and riding on its icon
/// when the island pours away or back (the camera's pours carry a copy). Glass is never faded: it materializes and
/// dematerializes (half-transparent glass reads as a smudge).
/// - Coming on: the island swells into place with a little give, and the padlock
///   lands on it a beat later, its shackle clicking shut.
/// - `unlock`: the shackle springs open, a little swell — then the island goes.
/// - `tuck`: away without opening (the island it is on opens, say, or pours away), and back.
/// - `nudge`: a shake, as a locked thing's: "not yet".
@available(iOS 17.0, *)
final class PremiumLockBadgeView: UIView {
    private let glass = GlassBackgroundView(tint: UIColor(rgb: 0x976fff))
    /// Premium's gradient on the glass (round: the glass's content isn't cut to its shape), the glass's light and edge
    /// coming through it.
    private let tone = UIView()
    private let gradient = CAGradientLayer()
    private let padlock = PadlockView()
    private(set) var isLocked = true
    /// Put away for now, locked or not.
    private var isTucked = false
    /// Its island's glass is there: the lock is only ever on glass.
    private var isHostShown = true
    /// What it shows now (or is on its way to).
    private var showsNow = true
    /// Bumped by every change: an older change's animation (or wait), finishing, leaves the view alone.
    private var generation = 0

    /// How much of Premium's gradient lies over its violet glass.
    private static let toneAlpha: CGFloat = 0.6

    /// Whether it shows: locked, not tucked away, on its island's glass.
    var isShown: Bool {
        return self.isLocked && !self.isTucked && self.isHostShown
    }

    init(side: CGFloat) {
        super.init(frame: CGRect(x: 0.0, y: 0.0, width: side, height: side))
        self.isUserInteractionEnabled = false
        self.isAccessibilityElement = false
        self.addSubview(self.glass)
        self.gradient.colors = PremiumColors.badge.map(\.cgColor)
        self.gradient.startPoint = CGPoint(x: 0.0, y: 0.0)
        self.gradient.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.gradient.masksToBounds = true
        self.tone.layer.addSublayer(self.gradient)
        self.tone.alpha = Self.toneAlpha
        self.tone.isUserInteractionEnabled = false
        // (On the glass, as what lies on an island does.)
        self.glass.contentView.addSubview(self.tone)
        self.glass.contentView.addSubview(self.padlock)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.glass.frame = self.bounds
        self.tone.frame = self.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.gradient.frame = self.tone.bounds
        self.gradient.cornerRadius = min(self.bounds.width, self.bounds.height) / 2.0
        CATransaction.commit()
        // (Bounds and centre: the padlock gets transforms as it comes and goes.)
        self.padlock.bounds = CGRect(origin: .zero, size: self.bounds.size)
        self.padlock.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
    }

    /// Where it sits on a round island (or a capsule, stretched either way): on the edge of its top right end, at 45°.
    static func center(on bounds: CGRect) -> CGPoint {
        let radius = min(bounds.width, bounds.height) / 2.0
        let end = CGPoint(x: bounds.maxX - radius, y: bounds.minY + radius)
        return CGPoint(x: end.x + radius * 0.7071, y: end.y - radius * 0.7071)
    }

    /// Its island's glass materialized or dematerialized — called inside the island's own animation (the panels coming
    /// in, the islands going as the camera closes): the lock comes and goes with it. Going, it goes on the island's
    /// animation; coming, its glass comes on the island's, and it swells into place and gets its padlock on its own
    /// springs, just after.
    func setHostShown(_ shown: Bool) {
        guard shown != self.isHostShown else {
            return
        }
        self.isHostShown = shown
        let target = self.isShown
        guard target != self.showsNow else {
            return
        }
        self.showsNow = target
        self.generation += 1
        guard target else {
            self.apply(false, turned: false)
            return
        }
        self.glass.setMaterialized(true)
        self.tone.alpha = Self.toneAlpha
        UIView.performWithoutAnimation {
            self.padlock.alpha = 0.0
        }
        let generation = self.generation
        // (Out of the island's animation block: its own springs.)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == generation else {
                return
            }
            self.popIn()
        }
    }

    func setLocked(_ locked: Bool, animated: Bool) {
        guard locked != self.isLocked else {
            return
        }
        self.isLocked = locked
        self.update(opening: !locked, animated: animated, delay: 0.0)
    }

    /// Away without opening (the island it is on opens, say, or pours away), or back after `delay`.
    func setTucked(_ tucked: Bool, animated: Bool, delay: Double = 0.0) {
        guard tucked != self.isTucked else {
            return
        }
        self.isTucked = tucked
        self.update(opening: false, animated: animated, delay: delay)
    }

    /// Shown: its glass there, full size, the padlock on it. Away: glass dematerialized, shrunk into its place, the
    /// padlock gone (turned, as it opened). Inside an animation block, they animate.
    private func apply(_ shown: Bool, turned: Bool) {
        self.glass.setMaterialized(shown)
        self.transform = shown ? .identity : CGAffineTransform(scaleX: 0.3, y: 0.3)
        self.tone.alpha = shown ? Self.toneAlpha : 0.0
        self.padlock.alpha = shown ? 1.0 : 0.0
        self.padlock.transform = shown ? .identity : CGAffineTransform(scaleX: 0.5, y: 0.5).rotated(by: turned ? 0.6 : 0.0)
    }

    /// Coming on: the island swells into place with a little give (its glass materializing, if it isn't there yet), and
    /// the padlock lands on it a beat later, turning upright, its shackle clicking shut.
    private func popIn() {
        guard self.window != nil else {
            UIView.performWithoutAnimation {
                self.apply(true, turned: false)
            }
            self.padlock.setOpen(false, animated: false)
            return
        }
        let options: UIView.AnimationOptions = [.allowUserInteraction, .beginFromCurrentState]
        let fromAway = (self.padlock.layer.presentation()?.opacity ?? 0.0) < 0.05
        if fromAway {
            self.padlock.transform = CGAffineTransform(scaleX: 0.5, y: 0.5).rotated(by: -0.3)
        }
        UIView.animate(springDuration: 0.44, bounce: 0.36, initialSpringVelocity: 0.0, delay: 0.0, options: options) {
            self.glass.setMaterialized(true)
            self.tone.alpha = Self.toneAlpha
            self.transform = .identity
        }
        UIView.animate(springDuration: 0.42, bounce: 0.42, initialSpringVelocity: 0.0, delay: 0.06, options: options) {
            self.padlock.alpha = 1.0
            self.padlock.transform = .identity
        }
        if fromAway {
            self.padlock.click(after: 0.16)
        }
    }

    private func update(opening: Bool, animated: Bool, delay: Double) {
        let shown = self.isShown
        guard shown != self.showsNow else {
            return
        }
        self.showsNow = shown
        self.generation += 1
        let generation = self.generation
        guard animated, self.window != nil else {
            self.layer.removeAllAnimations()
            self.tone.layer.removeAllAnimations()
            self.padlock.layer.removeAllAnimations()
            UIView.performWithoutAnimation {
                self.apply(shown, turned: false)
            }
            self.padlock.setOpen(false, animated: false)
            return
        }
        // Unlocked: the shackle springs open, a swell — then the island goes.
        if opening {
            self.padlock.setOpen(true, animated: true)
            // (On UIKit's springs: Core Animation's nudge on it turned its live glass grey while it ran.)
            UIView.animate(springDuration: 0.16, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
            } completion: { [weak self] _ in
                guard let self, self.generation == generation else {
                    return
                }
                UIView.animate(springDuration: 0.4, bounce: 0.4, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                    self.transform = .identity
                }
            }
        }
        let run = { [weak self] in
            guard let self, self.generation == generation else {
                return
            }
            guard shown else {
                UIView.animate(springDuration: opening ? 0.36 : 0.22, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
                    self.apply(false, turned: opening)
                }, completion: { _ in
                    if self.generation == generation {
                        self.padlock.setOpen(false, animated: false)
                    }
                })
                return
            }
            self.popIn()
        }
        // (Waited out, not given to the animation: glass set in a delayed animation is there at once.)
        let wait = delay + (opening ? 0.42 : 0.0)
        guard wait > 0.0 else {
            run()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: run)
    }

    /// "Not yet": a quick shake of its padlock round its middle (the padlock alone: the round glass shows no turn, and
    /// Core Animation's additive shake on it turned its live glass grey while it ran).
    func nudge() {
        let wiggle = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        wiggle.values = [0.0, -0.32, 0.26, -0.16, 0.08, 0.0]
        wiggle.duration = 0.42
        wiggle.isAdditive = true
        self.padlock.layer.add(wiggle, forKey: "nudge")
    }
}

/// A padlock in white, in the middle of its view (narrower than tall, sized to the view): soft, but not round (a
/// rounder one read as a blob): a body with corners a fifth
/// of its height, a shackle narrower than it whose straight legs show above it before they arch. It sits in its circle
/// by its outline, a hair up (the heavy body pulls it down to the eye), with room round it. Its shackle opens (lifted,
/// swung up off its left leg round its right one) and clicks shut.
@available(iOS 17.0, *)
final class PadlockView: UIView {
    private final class ShapeView: UIView {
        override class var layerClass: AnyClass {
            return CAShapeLayer.self
        }

        var shape: CAShapeLayer {
            return self.layer as! CAShapeLayer
        }
    }

    private let body = ShapeView()
    private let shackle = ShapeView()
    private(set) var isOpen = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.shackle.shape.fillColor = nil
        self.shackle.shape.strokeColor = UIColor.white.cgColor
        self.shackle.shape.lineCap = .round
        self.shackle.shape.lineJoin = .round
        self.body.shape.fillColor = UIColor.white.cgColor
        // (The body over the shackle's legs.)
        self.addSubview(self.shackle)
        self.addSubview(self.body)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    private struct Geometry {
        let body: CGRect
        /// The shackle's middle line: its radius, and the middle of its arc.
        let radius: CGFloat
        let arcCenterY: CGFloat
        let lineWidth: CGFloat
        let height: CGFloat
    }

    private var geometry: Geometry {
        let side = min(self.bounds.width, self.bounds.height)
        let width = side * 0.36
        let height = side * 0.44
        let top = self.bounds.midY - height / 2.0 - side * 0.012
        let lineWidth = max(1.2, side * 0.068)
        let bodyTop = top + height * 0.45
        let body = CGRect(x: self.bounds.midX - width / 2.0, y: bodyTop, width: width, height: top + height - bodyTop)
        let radius = width * 0.25
        return Geometry(body: body, radius: radius, arcCenterY: top + lineWidth / 2.0 + radius, lineWidth: lineWidth, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let geometry = self.geometry
        // (Bounds and centre: the shackle gets transforms as it opens and clicks shut.)
        for view in [self.body, self.shackle] {
            view.bounds = CGRect(origin: .zero, size: self.bounds.size)
            view.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        }
        self.body.shape.path = UIBezierPath(roundedRect: geometry.body, cornerRadius: geometry.body.height * 0.2).cgPath
        let midX = geometry.body.midX
        // (Its legs well into the body, under it.)
        let legEnd = geometry.body.minY + geometry.lineWidth
        let path = UIBezierPath()
        path.move(to: CGPoint(x: midX - geometry.radius, y: legEnd))
        path.addLine(to: CGPoint(x: midX - geometry.radius, y: geometry.arcCenterY))
        path.addArc(withCenter: CGPoint(x: midX, y: geometry.arcCenterY), radius: geometry.radius, startAngle: .pi, endAngle: 0.0, clockwise: true)
        path.addLine(to: CGPoint(x: midX + geometry.radius, y: legEnd))
        self.shackle.shape.path = path.cgPath
        self.shackle.shape.lineWidth = geometry.lineWidth
    }

    /// Open: the shackle lifted and swung up off its left leg, round the foot of its right one.
    private var openTransform: CGAffineTransform {
        let geometry = self.geometry
        let pivot = CGPoint(x: geometry.body.midX + geometry.radius, y: geometry.body.minY)
        let offset = CGPoint(x: pivot.x - self.bounds.midX, y: pivot.y - self.bounds.midY)
        let swing = CGAffineTransform(translationX: offset.x, y: offset.y).rotated(by: 0.32).translatedBy(x: -offset.x, y: -offset.y)
        return swing.concatenating(CGAffineTransform(translationX: 0.0, y: -geometry.height * 0.18))
    }

    func setOpen(_ open: Bool, animated: Bool) {
        self.isOpen = open
        let change = {
            self.shackle.transform = open ? self.openTransform : .identity
        }
        guard animated else {
            self.shackle.layer.removeAllAnimations()
            UIView.performWithoutAnimation(change)
            return
        }
        UIView.animate(springDuration: 0.3, bounce: open ? 0.32 : 0.5, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState], animations: change)
    }

    /// Coming on: the shackle a little up, then — after `delay` — down shut, with a little bounce: a click.
    func click(after delay: Double) {
        self.isOpen = false
        self.shackle.layer.removeAllAnimations()
        UIView.performWithoutAnimation {
            self.shackle.transform = CGAffineTransform(translationX: 0.0, y: -self.geometry.height * 0.16)
        }
        UIView.animate(springDuration: 0.34, bounce: 0.5, initialSpringVelocity: 0.0, delay: delay, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.shackle.transform = .identity
        }
    }
}
