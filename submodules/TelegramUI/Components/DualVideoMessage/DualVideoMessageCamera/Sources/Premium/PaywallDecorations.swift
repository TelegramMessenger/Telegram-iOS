import UIKit
import Display
import DualRoundVideoModel

// MARK: - Behind the phone

/// What the phone's demo just did — for what is behind the phone to do it too.
@available(iOS 17.0, *)
enum PaywallDemoEvent {
    case dual(Bool)
    case flip
    /// The PiP dragged across into the opposite corner.
    case pip
    case shape(DualRoundVideoShape)
    case sign(DualRoundVideoReaction.Kind)
    /// The live circle has come down on the phone's screen (1 the first time, less each bounce).
    case landed(CGFloat)
    /// The circle has gone on to another phone: back as the page starts, with the wave.
    case settle
    case reset
}

/// Behind the phone, what its page is about, as Telegram's demo pages have it (`PhoneDemoComponent`'s decorations — the
/// checklist page's checks drift out from behind the phone and tick themselves on the way). Small white things drift
/// out from behind the phone to both sides, slowly, rising a little, and do what the demo does as it does it — a wave
/// going out from the circle:
/// - Dual: round videos drawn as Dual's own icon — the second camera pops out of each as Dual turns on, goes round it
///   with every flip, and back in as Dual turns off;
/// - Shapes: the shapes, each turning into the one the circle takes;
/// - Effects: the signs — each turns into the one just shown and bursts with it, a pop and a few sparks.
/// The circle landing on the phone's screen makes them all jump, the nearest first. Shown only while its page is in the
/// middle (as Telegram's are); its clock stands while it is out of sight.
@available(iOS 17.0, *)
final class PaywallDecorationView: UIView {
    let feature: DualVideoMessageFeature
    private var particles: [Particle] = []
    /// When the next one may be born on each track (a moment after the last one went).
    private var births: [Double]
    private var generator: SeededGenerator
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var clock: Double = 0.0
    private var isOn = false
    private var builtSize: CGSize = .zero
    /// The phone at rest (its page in the middle), in this view: they come out from behind its edges.
    private var phoneFrame: CGRect = .zero
    /// The live circle's middle on the phone's screen, in this view: the waves go out from there.
    private var waveOrigin: CGPoint = .zero
    private var scale: CGFloat = 1.0
    /// What the demo has done so far: new ones are born doing it too.
    private var isDualOn = false
    private var turns = 0
    private var shape: DualRoundVideoShape = .circle
    private var sign: DualRoundVideoReaction.Kind?
    /// The shape the page starts with (the one tapped on the camera): they are born in it, and go back to it.
    var baseShape: DualRoundVideoShape = .circle {
        didSet {
            self.shape = self.baseShape
        }
    }

    private static let tracks = 16
    /// The wave of a demo's step: out from the circle on the phone's screen, this fast.
    private static let waveSpeed: CGFloat = 450.0
    /// The signs that float (not the 👎).
    private static let signs: [DualRoundVideoReaction.Kind] = DualRoundVideoReaction.Kind.offered.filter { $0 != .dislike }

    init(feature: DualVideoMessageFeature, seed: UInt64) {
        self.feature = feature
        self.generator = SeededGenerator(seed: seed)
        self.births = [Double](repeating: 0.0, count: Self.tracks)
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        self.alpha = 0.0
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.link?.invalidate()
    }

    /// Where the phone stands (its resting frame, in this view), where the live circle is on it, and how big it is drawn
    /// (Telegram's 390 pt square = 1).
    func layout(phoneFrame: CGRect, circleCenter: CGPoint, scale: CGFloat) {
        let changed = phoneFrame != self.phoneFrame || scale != self.scale || self.bounds.size != self.builtSize
        self.phoneFrame = phoneFrame
        self.waveOrigin = circleCenter
        self.scale = scale
        guard changed, self.bounds.width > 1.0, phoneFrame.width > 1.0 else {
            return
        }
        self.builtSize = self.bounds.size
        self.rebuild()
    }

    func setVisible(_ visible: Bool) {
        guard visible != self.isOn else {
            return
        }
        self.isOn = visible
        if visible {
            self.startClock()
        }
        UIView.animate(withDuration: 0.3, delay: 0.0, options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = visible ? 1.0 : 0.0
        } completion: { [weak self] _ in
            guard let self, !self.isOn else {
                return
            }
            self.link?.invalidate()
            self.link = nil
        }
    }

    // MARK: The demo

    /// The phone's demo did this: each of them does it too as the wave reaches it (put back: all at once).
    func demo(_ event: PaywallDemoEvent) {
        switch event {
        case let .dual(on):
            self.isDualOn = on
        case .flip, .pip:
            if self.isDualOn {
                self.turns += 1
            }
        case let .shape(shape):
            self.shape = shape
        case let .sign(kind):
            self.sign = kind
        case .landed:
            break
        case .settle:
            if self.isDualOn {
                self.demo(.dual(false))
            }
            if self.shape != self.baseShape {
                self.demo(.shape(self.baseShape))
            }
            return
        case .reset:
            self.isDualOn = false
            self.turns = 0
            self.shape = self.baseShape
            self.sign = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for particle in self.particles {
                particle.pending = []
                _ = particle.glyph.take(.reset, animated: false)
                if self.baseShape != .circle {
                    _ = particle.glyph.take(.shape(self.baseShape), animated: false)
                }
            }
            CATransaction.commit()
            return
        }
        let origin = self.waveOrigin
        let start = 90.0 * self.scale
        for particle in self.particles {
            let position = self.position(of: particle)
            let distance = hypot(position.x - origin.x, position.y - origin.y)
            particle.pending.append((self.clock + Double(max(0.0, distance - start) / Self.waveSpeed), event))
        }
    }

    // MARK: Particles

    private final class Particle {
        let track: Int
        let origin: CGPoint
        let direction: CGPoint
        let speed: CGFloat
        let life: Double
        let birth: Double
        let alpha: Float
        let tilt: CGFloat
        let spin: CGFloat
        let sway: (amplitude: CGFloat, period: Double, phase: Double)
        let glyph: PaywallDecorGlyph
        var pending: [(at: Double, event: PaywallDemoEvent)] = []

        init(track: Int, origin: CGPoint, direction: CGPoint, speed: CGFloat, life: Double, birth: Double, alpha: Float, tilt: CGFloat, spin: CGFloat, sway: (amplitude: CGFloat, period: Double, phase: Double), glyph: PaywallDecorGlyph) {
            self.track = track
            self.origin = origin
            self.direction = direction
            self.speed = speed
            self.life = life
            self.birth = birth
            self.alpha = alpha
            self.tilt = tilt
            self.spin = spin
            self.sway = sway
            self.glyph = glyph
        }
    }

    private func rebuild() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for particle in self.particles {
            particle.glyph.layer.removeFromSuperlayer()
        }
        self.particles = []
        // Already going: each track has one some way through its life.
        for track in 0 ..< Self.tracks {
            self.spawn(on: track, aged: true)
        }
        self.place()
        CATransaction.commit()
    }

    /// A new one on `track`, behind the phone's side, heading out (`aged`: as if born a while ago).
    private func spawn(on track: Int, aged: Bool) {
        let s = self.scale
        let perSide = Self.tracks / 2
        let index = track % perSide
        let isLeft = track >= perSide
        // Each track at its own height along what shows of the phone (a little off it each time), heading out and a
        // little up at the top, a little down at the bottom: fanning out from the phone's middle.
        let top = self.phoneFrame.minY + 10.0 * s
        let bottom = min(self.phoneFrame.maxY, self.bounds.maxY) - 18.0 * s
        let slot = (CGFloat(index) + 0.5 + CGFloat.random(in: -0.35 ... 0.35, using: &self.generator)) / CGFloat(perSide)
        let angle = (-30.0 + 50.0 * slot) * .pi / 180.0 + CGFloat.random(in: -0.08 ... 0.08, using: &self.generator)
        let direction = CGPoint(x: isLeft ? -cos(angle) : cos(angle), y: sin(angle))
        let depth = CGFloat.random(in: 0.0 ... 1.0, using: &self.generator)
        let side = (self.feature == .effects ? 28.0 : 26.0) * s * (0.78 + 0.34 * depth)
        // Behind the phone's edge: it comes out from under it.
        let origin = CGPoint(x: isLeft ? self.phoneFrame.minX + side * 0.6 : self.phoneFrame.maxX - side * 0.6, y: top + (bottom - top) * slot)
        let life = Double.random(in: 3.8 ... 5.2, using: &self.generator)
        let birth = aged ? self.clock - Double.random(in: 0.0 ... life * 0.85, using: &self.generator) : self.clock
        let glyph = self.makeGlyph(side: side)
        let alpha: Float = self.feature == .effects ? Float(0.68 + 0.3 * depth) : Float(0.42 + 0.3 * depth)
        let particle = Particle(
            track: track,
            origin: origin,
            direction: direction,
            speed: CGFloat.random(in: 12.0 ... 18.0, using: &self.generator) * s * (0.8 + 0.3 * depth),
            life: life,
            birth: birth,
            alpha: alpha,
            tilt: CGFloat.random(in: -0.32 ... 0.32, using: &self.generator),
            spin: CGFloat.random(in: -0.1 ... 0.1, using: &self.generator),
            sway: (CGFloat.random(in: 2.0 ... 4.5, using: &self.generator) * s, Double.random(in: 2.4 ... 3.6, using: &self.generator), Double.random(in: 0.0 ... 6.28, using: &self.generator)),
            glyph: glyph
        )
        if let signs = glyph as? PaywallSignGlyph {
            signs.onTurned = { [weak self, weak particle] in
                guard let self, let particle else {
                    return
                }
                self.sparkle(from: particle, count: 5)
            }
        }
        // (Under the sparks.)
        self.layer.insertSublayer(glyph.layer, at: 0)
        self.particles.append(particle)
    }

    private func makeGlyph(side: CGFloat) -> PaywallDecorGlyph {
        switch self.feature {
        case .dual:
            return PaywallDualGlyph(side: side, dual: self.isDualOn, turns: self.turns)
        case .shapes:
            return PaywallShapeGlyph(side: side, shape: self.shape)
        case .effects:
            let kind = self.sign ?? Self.signs[Int.random(in: 0 ..< Self.signs.count, using: &self.generator)]
            return PaywallSignGlyph(side: side, kind: kind)
        }
    }

    private func position(of particle: Particle) -> CGPoint {
        let age = self.clock - particle.birth
        let travel = particle.speed * CGFloat(age)
        // (Drifting up a little as they go, and swaying across their way.)
        let rise = 4.0 * self.scale * CGFloat(age)
        let sway = particle.sway.amplitude * CGFloat(sin(2.0 * .pi * age / particle.sway.period + particle.sway.phase))
        return CGPoint(
            x: particle.origin.x + particle.direction.x * travel - particle.direction.y * sway,
            y: particle.origin.y + particle.direction.y * travel + particle.direction.x * sway - rise
        )
    }

    // MARK: Clock

    private func startClock() {
        guard self.link == nil else {
            return
        }
        self.lastTimestamp = nil
        let link = CADisplayLink(target: PaywallDecorationTarget(self), selector: #selector(PaywallDecorationTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let timestamp = link.targetTimestamp
        let dt = min(max(timestamp - (self.lastTimestamp ?? timestamp), 0.0), 1.0 / 20.0)
        self.lastTimestamp = timestamp
        guard self.builtSize.width > 1.0 else {
            return
        }
        self.clock += dt
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Gone at the end of their lives; born again on free tracks a moment later.
        self.particles.removeAll { particle in
            guard self.clock - particle.birth >= particle.life else {
                return false
            }
            particle.glyph.layer.removeFromSuperlayer()
            self.births[particle.track] = self.clock + Double.random(in: 0.15 ... 1.1, using: &self.generator)
            return true
        }
        for track in 0 ..< Self.tracks where self.clock >= self.births[track] && !self.particles.contains(where: { $0.track == track }) {
            self.spawn(on: track, aged: false)
        }
        for particle in self.particles {
            while let first = particle.pending.first, first.at <= self.clock {
                particle.pending.removeFirst()
                if case let .landed(strength) = first.event {
                    // (Each jumps as the landing reaches it.)
                    particle.glyph.pop.velocity += 3.2 * strength
                    particle.glyph.wobble.velocity += (particle.direction.x > 0.0 ? 5.0 : -5.0) * strength
                    if strength > 0.6 {
                        self.sparkle(from: particle, count: 2)
                    }
                    continue
                }
                let sparks = particle.glyph.take(first.event, animated: true)
                if sparks > 0 {
                    self.sparkle(from: particle, count: sparks)
                }
            }
            particle.glyph.step(CGFloat(dt))
        }
        self.place()
        CATransaction.commit()
    }

    /// Each where it is now: coming in (growing with a little give, fading in), going out (fading, shrinking a little).
    private func place() {
        for particle in self.particles {
            let age = self.clock - particle.birth
            let layer = particle.glyph.layer
            layer.position = self.position(of: particle)
            let grow = Self.backOut(min(1.0, max(0.0, age / 0.55)))
            let fadeIn = min(1.0, max(0.0, age / 0.4))
            let left = particle.life - age
            let fadeOut = min(1.0, max(0.0, left / 0.8))
            let scale = (0.45 + 0.55 * grow) * (0.8 + 0.2 * fadeOut) * particle.glyph.pop.value
            layer.opacity = particle.alpha * Float(fadeIn * fadeOut)
            let angle = particle.tilt + particle.spin * CGFloat(age) + particle.glyph.wobble.value
            var transform = CATransform3DMakeRotation(angle, 0.0, 0.0, 1.0)
            transform = CATransform3DScale(transform, scale, scale, 1.0)
            layer.transform = transform
        }
    }

    /// 0…1, past 1 a little and back (a spring's way in).
    private static func backOut(_ t: Double) -> CGFloat {
        let c = 1.9
        let u = t - 1.0
        return CGFloat(1.0 + (c + 1.0) * u * u * u + c * u * u)
    }

    // MARK: Sparks

    /// A few sparks out of one of them (its step of the demo): out every way, slowing, shrinking, gone in half a second.
    private func sparkle(from particle: Particle, count: Int) {
        guard let image = Self.sparkImage else {
            return
        }
        let center = self.position(of: particle)
        let side = particle.glyph.side
        let opacity = particle.glyph.layer.opacity
        guard opacity > 0.05 else {
            return
        }
        let turn = CGFloat.random(in: 0.0 ... (2.0 * .pi), using: &self.generator)
        for index in 0 ..< count {
            let angle = turn + 2.0 * .pi * CGFloat(index) / CGFloat(count) + CGFloat.random(in: -0.3 ... 0.3, using: &self.generator)
            let reach = side * CGFloat.random(in: 0.75 ... 1.15, using: &self.generator)
            let size = side * CGFloat.random(in: 0.2 ... 0.32, using: &self.generator)
            let spark = CALayer()
            spark.contents = image
            spark.bounds = CGRect(x: 0.0, y: 0.0, width: size, height: size)
            spark.position = CGPoint(x: center.x + cos(angle) * reach, y: center.y + sin(angle) * reach)
            spark.opacity = 0.0
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = NSValue(cgPoint: CGPoint(x: center.x + cos(angle) * side * 0.3, y: center.y + sin(angle) * side * 0.3))
            move.toValue = NSValue(cgPoint: spark.position)
            move.timingFunction = CAMediaTimingFunction(controlPoints: 0.15, 0.7, 0.3, 1.0)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, min(1.0, opacity * 1.5), 0.0]
            fade.keyTimes = [0.0, 0.15, 1.0]
            let shrink = CAKeyframeAnimation(keyPath: "transform")
            shrink.values = [
                CATransform3DMakeScale(0.6, 0.6, 1.0),
                CATransform3DRotate(CATransform3DMakeScale(1.2, 1.2, 1.0), 0.6, 0.0, 0.0, 1.0),
                CATransform3DRotate(CATransform3DMakeScale(0.2, 0.2, 1.0), 1.4, 0.0, 0.0, 1.0)
            ].map { NSValue(caTransform3D: $0) }
            shrink.keyTimes = [0.0, 0.25, 1.0]
            let group = CAAnimationGroup()
            group.animations = [move, fade, shrink]
            group.duration = Double.random(in: 0.5 ... 0.7, using: &self.generator)
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                spark.removeFromSuperlayer()
            }
            spark.add(group, forKey: "spark")
            CATransaction.commit()
            self.layer.addSublayer(spark)
        }
    }

    /// A four-pointed sparkle, white.
    private static let sparkImage: CGImage? = {
        let side: CGFloat = 32.0
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let c = side / 2.0
            let path = UIBezierPath()
            path.move(to: CGPoint(x: c, y: 0.0))
            path.addQuadCurve(to: CGPoint(x: side, y: c), controlPoint: CGPoint(x: c + 2.5, y: c - 2.5))
            path.addQuadCurve(to: CGPoint(x: c, y: side), controlPoint: CGPoint(x: c + 2.5, y: c + 2.5))
            path.addQuadCurve(to: CGPoint(x: 0.0, y: c), controlPoint: CGPoint(x: c - 2.5, y: c + 2.5))
            path.addQuadCurve(to: CGPoint(x: c, y: 0.0), controlPoint: CGPoint(x: c - 2.5, y: c - 2.5))
            path.close()
            UIColor.white.setFill()
            path.fill()
        }.cgImage
    }()
}

@available(iOS 17.0, *)
private final class PaywallDecorationTarget {
    private weak var view: PaywallDecorationView?

    init(_ view: PaywallDecorationView) {
        self.view = view
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let view = self.view else {
            link.invalidate()
            return
        }
        view.tick(link)
    }
}

// MARK: - Springs

/// A damped spring toward a target: the things behind the phone move on these — with inertia, a little past and back.
@available(iOS 17.0, *)
struct PaywallDecorSpring {
    var value: CGFloat
    var velocity: CGFloat = 0.0
    var target: CGFloat
    let stiffness: CGFloat
    let damping: CGFloat

    init(_ value: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        self.value = value
        self.target = value
        self.stiffness = stiffness
        self.damping = damping
    }

    var isResting: Bool {
        return abs(self.velocity) < 0.0005 && abs(self.value - self.target) < 0.0005
    }

    mutating func step(_ dt: CGFloat) {
        guard !self.isResting else {
            self.value = self.target
            self.velocity = 0.0
            return
        }
        var remaining = dt
        while remaining > 0.0 {
            let h = min(remaining, 1.0 / 240.0)
            let force = -self.stiffness * (self.value - self.target) - self.damping * self.velocity
            self.velocity += force * h
            self.value += self.velocity * h
            remaining -= h
        }
    }
}

// MARK: - Glyphs

/// One of the things behind the phone: its picture, and how it answers the demo.
@available(iOS 17.0, *)
class PaywallDecorGlyph {
    let layer = CALayer()
    let side: CGFloat
    /// A pop, springing back to 1: how much bigger than its size it is now.
    var pop = PaywallDecorSpring(1.0, stiffness: 360.0, damping: 15.0)
    /// A wobble, springing back to 0: how much more it is turned now.
    var wobble = PaywallDecorSpring(0.0, stiffness: 240.0, damping: 10.0)

    init(side: CGFloat) {
        self.side = side
        self.layer.bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
    }

    /// Does what the demo did (its wave has reached it); `animated` false: is as it, at once (born after it, or put
    /// back). Returns how many sparks go out of it.
    func take(_ event: PaywallDemoEvent, animated: Bool) -> Int {
        return 0
    }

    /// A frame on.
    func step(_ dt: CGFloat) {
        self.pop.step(dt)
        self.wobble.step(dt)
    }
}

/// Dual's own icon, big: a round video with a gap where the second camera's small circle sits on its edge. The small one
/// pops out as Dual turns on (the gap opening round it), goes half round with each flip — the two swapping places, on
/// the same way round each time — and shrinks back in as Dual turns off (the gap closing after it).
@available(iOS 17.0, *)
final class PaywallDualGlyph: PaywallDecorGlyph {
    private let ring = CAShapeLayer()
    private let pip = CAShapeLayer()
    private var shown = PaywallDecorSpring(0.0, stiffness: 230.0, damping: 15.0)
    private var angle = PaywallDecorSpring(-0.25 * .pi, stiffness: 110.0, damping: 12.5)
    private let radius: CGFloat
    private let pipRadius: CGFloat
    /// How far round from the small circle the ring stops, on each side, with it all out.
    private let gap: CGFloat
    private var drawn: (shown: CGFloat, angle: CGFloat)?

    init(side: CGFloat, dual: Bool, turns: Int) {
        self.radius = side * 0.36
        self.pipRadius = side * 0.165
        let line = max(1.5, side * 0.075)
        self.gap = 2.0 * asin(min(1.0, (side * 0.165 + line * 1.5) / (2.0 * side * 0.36)))
        super.init(side: side)
        self.ring.frame = self.layer.bounds
        self.ring.fillColor = nil
        self.ring.strokeColor = UIColor.white.cgColor
        self.ring.lineWidth = line
        self.ring.lineCap = .round
        self.layer.addSublayer(self.ring)
        let r = self.pipRadius
        self.pip.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2.0 * r, height: 2.0 * r), transform: nil)
        self.pip.fillColor = UIColor.white.cgColor
        self.layer.addSublayer(self.pip)
        self.shown = PaywallDecorSpring(dual ? 1.0 : 0.0, stiffness: 230.0, damping: 15.0)
        self.angle = PaywallDecorSpring(-0.25 * .pi + .pi * CGFloat(turns), stiffness: 110.0, damping: 12.5)
        self.redraw()
    }

    override func take(_ event: PaywallDemoEvent, animated: Bool) -> Int {
        var sparks = 0
        switch event {
        case let .dual(on):
            self.shown.target = on ? 1.0 : 0.0
            if animated {
                self.shown.velocity += on ? 3.0 : 0.0
                self.pop.velocity += on ? 1.8 : -0.9
                sparks = on ? 3 : 0
            } else {
                self.shown.value = self.shown.target
                self.shown.velocity = 0.0
            }
        case .flip, .pip:
            if self.shown.target > 0.5 {
                // Half round, the same way each time: the two swap places round each other (or the small one goes
                // across to the other side).
                self.angle.target += .pi
                if animated {
                    self.angle.velocity += 2.5
                } else {
                    self.angle.value = self.angle.target
                }
            } else if animated {
                // (One camera: it turns over, a twist.)
                self.wobble.velocity += 8.0
            }
            if animated {
                self.pop.velocity += 1.3
                sparks = 2
            }
        case .reset:
            self.shown = PaywallDecorSpring(0.0, stiffness: 230.0, damping: 15.0)
            self.angle = PaywallDecorSpring(-0.25 * .pi, stiffness: 110.0, damping: 12.5)
        case .shape, .sign, .landed, .settle:
            break
        }
        self.redraw()
        return sparks
    }

    override func step(_ dt: CGFloat) {
        super.step(dt)
        self.shown.step(dt)
        self.angle.step(dt)
        self.redraw()
    }

    private func redraw() {
        let shown = self.shown.value
        let angle = self.angle.value
        if let drawn = self.drawn, abs(drawn.shown - shown) < 0.0005, abs(drawn.angle - angle) < 0.0005 {
            return
        }
        self.drawn = (shown, angle)
        let center = CGPoint(x: self.side / 2.0, y: self.side / 2.0)
        let open = max(0.0, min(1.0, shown)) * self.gap
        let path = CGMutablePath()
        if open < 0.002 {
            path.addEllipse(in: CGRect(x: center.x - self.radius, y: center.y - self.radius, width: 2.0 * self.radius, height: 2.0 * self.radius))
        } else {
            path.addArc(center: center, radius: self.radius, startAngle: angle + open, endAngle: angle + 2.0 * .pi - open, clockwise: false)
        }
        self.ring.path = path
        self.pip.position = CGPoint(x: center.x + cos(angle) * self.radius, y: center.y + sin(angle) * self.radius)
        let scale = max(0.0, shown)
        self.pip.transform = CATransform3DMakeScale(scale, scale, 1.0)
        self.pip.isHidden = scale < 0.01
    }
}

/// One of the shapes, outlined (lightly filled): it turns into the shape the circle takes, on a spring — past it a
/// little, and back.
@available(iOS 17.0, *)
final class PaywallShapeGlyph: PaywallDecorGlyph {
    private static let samples = 72
    private static var outlines: [DualRoundVideoShape: [CGFloat]] = [:]

    private static func radii(_ shape: DualRoundVideoShape) -> [CGFloat] {
        if let outline = self.outlines[shape] {
            return outline
        }
        let profile = shape.profile
        let outline = (0 ..< self.samples).map { profile.radius(at: 2.0 * .pi * CGFloat($0) / CGFloat(self.samples)) }
        self.outlines[shape] = outline
        return outline
    }

    private let outline = CAShapeLayer()
    private var from: [CGFloat]
    private var to: [CGFloat]
    private var morph = PaywallDecorSpring(1.0, stiffness: 190.0, damping: 12.0)
    private let radius: CGFloat
    private var drawnMorph: CGFloat = -1.0
    /// Turned one way or the other with each change (in turns).
    private var swing: CGFloat = 1.0

    init(side: CGFloat, shape: DualRoundVideoShape) {
        self.radius = side * 0.37
        self.from = Self.radii(shape)
        self.to = self.from
        super.init(side: side)
        self.outline.frame = self.layer.bounds
        self.outline.fillColor = UIColor(white: 1.0, alpha: 0.2).cgColor
        self.outline.strokeColor = UIColor.white.cgColor
        self.outline.lineWidth = max(1.5, side * 0.075)
        self.outline.lineJoin = .round
        self.layer.addSublayer(self.outline)
        self.redraw(force: true)
    }

    private var current: [CGFloat] {
        let t = self.morph.value
        return zip(self.from, self.to).map { $0 + ($1 - $0) * t }
    }

    override func take(_ event: PaywallDemoEvent, animated: Bool) -> Int {
        var sparks = 0
        switch event {
        case let .shape(shape):
            let target = Self.radii(shape)
            if animated {
                self.from = self.current
                self.to = target
                self.morph.value = 0.0
                self.morph.target = 1.0
                self.morph.velocity = 0.0
                self.pop.velocity += 1.4
                self.swing = -self.swing
                self.wobble.velocity += 3.5 * self.swing
                sparks = 3
            } else {
                self.from = target
                self.to = target
                self.morph = PaywallDecorSpring(1.0, stiffness: 190.0, damping: 12.0)
            }
        case .reset:
            self.from = Self.radii(.circle)
            self.to = self.from
            self.morph = PaywallDecorSpring(1.0, stiffness: 190.0, damping: 12.0)
        case .dual, .flip, .pip, .sign, .landed, .settle:
            break
        }
        self.redraw(force: true)
        return sparks
    }

    override func step(_ dt: CGFloat) {
        super.step(dt)
        self.morph.step(dt)
        self.redraw(force: false)
    }

    private func redraw(force: Bool) {
        guard force || abs(self.morph.value - self.drawnMorph) > 0.0005 else {
            return
        }
        self.drawnMorph = self.morph.value
        let center = CGPoint(x: self.side / 2.0, y: self.side / 2.0)
        let radii = self.current
        let count = radii.count
        let path = CGMutablePath()
        for index in 0 ..< count {
            let angle = 2.0 * .pi * CGFloat(index) / CGFloat(count)
            let r = self.radius * radii[index]
            let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        self.outline.path = path
    }
}

/// One of the signs (👍, ✌️, 🫶…): as one is shown, each turns into it — shrinking away and coming back as it with a pop
/// and a few sparks — or, already it, bursts with a pop.
@available(iOS 17.0, *)
final class PaywallSignGlyph: PaywallDecorGlyph {
    private static var pictures: [DualRoundVideoReaction.Kind: CGImage] = [:]

    private static func picture(_ kind: DualRoundVideoReaction.Kind) -> CGImage? {
        if let picture = self.pictures[kind] {
            return picture
        }
        let side: CGFloat = 96.0
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let text = kind.emoji as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: side * 0.8)]
        let size = text.size(withAttributes: attributes)
        let picture = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            text.draw(at: CGPoint(x: (side - size.width) / 2.0, y: (side - size.height) / 2.0), withAttributes: attributes)
        }.cgImage
        self.pictures[kind] = picture
        return picture
    }

    private let face = CALayer()
    private(set) var kind: DualRoundVideoReaction.Kind
    /// Shrinking away to turn into `next`, then back.
    private var squeeze = PaywallDecorSpring(1.0, stiffness: 520.0, damping: 24.0)
    private var next: DualRoundVideoReaction.Kind?
    /// It has turned into the sign shown (its sparks go out then).
    var onTurned: (() -> Void)?

    init(side: CGFloat, kind: DualRoundVideoReaction.Kind) {
        self.kind = kind
        super.init(side: side)
        self.face.frame = self.layer.bounds
        self.face.contentsGravity = .resizeAspect
        self.face.contents = Self.picture(kind)
        self.layer.addSublayer(self.face)
    }

    override func take(_ event: PaywallDemoEvent, animated: Bool) -> Int {
        guard case let .sign(kind) = event else {
            return 0
        }
        guard animated else {
            self.kind = kind
            self.face.contents = Self.picture(kind)
            return 0
        }
        if kind == self.kind, self.next == nil {
            self.pop.velocity += 2.8
            self.wobble.velocity += 7.0
            return 5
        }
        self.next = kind
        self.squeeze.target = 0.1
        self.squeeze.velocity -= 2.0
        return 0
    }

    override func step(_ dt: CGFloat) {
        super.step(dt)
        self.squeeze.step(dt)
        if let next = self.next, self.squeeze.value < 0.35 {
            self.next = nil
            self.kind = next
            self.face.contents = Self.picture(next)
            self.squeeze.target = 1.0
            self.squeeze.velocity += 3.0
            self.pop.velocity += 2.2
            self.wobble.velocity += 6.0
            self.onTurned?()
        }
        let scale = max(0.0, self.squeeze.value)
        self.face.transform = CATransform3DMakeScale(scale, scale, 1.0)
    }
}
