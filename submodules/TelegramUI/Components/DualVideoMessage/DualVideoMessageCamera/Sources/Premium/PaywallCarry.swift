import UIKit
import DualRoundVideoModel

/// The live circle from phone to phone as the paywall's pages turn, smoothly. The circle sits in the same place on
/// every phone, so its place over the pages — between the two, by how far the turn has gone — hardly moves: as the
/// pages start to move it rises off its phone where it is and stays there, floating, while the phones slide on under
/// it, its shadow going across them. It doesn't wait for them to stop: as soon as it is known where they stop (the
/// finger off them, or a tap's turn), it comes down with the phone coming in under it — the nearer that phone is to its
/// place, the lower it is — and touches down as the phone gets there, softly, no bounce. Taken again before it is down,
/// it rises again from where it is, as it moves.
///
/// As `PaywallHop`, its height is its scale (bigger nearer you), and it is drawn in whichever view it is in at its place
/// in the reference view (`PaywallHop.draw`): the controller moves it onto the reference view as it rises, and onto the
/// phone's screen as it touches down.
@available(iOS 17.0, *)
final class PaywallCarry {
    /// How high it hangs over the pages: this much bigger than on the phone under it.
    static let lift: CGFloat = 0.12
    /// How far (of a page) the phone coming in still has to go when the circle starts down to it: it is down as the phone
    /// gets there.
    private static let approach: CGFloat = 0.42
    /// Following its place over the pages: soft, all but without a swing — it glides.
    private static let glideOmega: CGFloat = 2.0 * .pi / 0.5
    private static let glideDamping: CGFloat = 0.92
    /// Into its place on the phone as it comes down: firmer.
    private static let placeOmega: CGFloat = 2.0 * .pi / 0.4
    private static let placeDamping: CGFloat = 0.9
    /// Up off the phone: smooth, nothing past and back.
    private static let riseOmega: CGFloat = 2.0 * .pi / 0.42
    private static let riseDamping: CGFloat = 0.9
    /// Down with the phone coming in: close behind it, nothing past and back.
    private static let settleOmega: CGFloat = 2.0 * .pi / 0.3
    private static let settleDamping: CGFloat = 0.92
    /// Floating while it hangs: a slow breath nearer and back (of its size) and up and down (points), coming in softly.
    private static let floatPeriod: Double = 1.7
    private static let floatDepth: CGFloat = 0.008
    private static let floatRise: CGFloat = 1.2
    private static let floatOnset: Double = 0.5
    /// The phone this near its place (of a page: about a point and a half), it is there.
    private static let arrived: CGFloat = 0.004

    /// How hard it touches down (1: the fly-in's): softly.
    static let touchdown: CGFloat = 0.35

    private enum Phase {
        /// Up over the pages: a finger has them, or it isn't known yet where they stop.
        case hover
        /// Coming down into the phone the pages are stopping on.
        case land
    }

    private weak var view: UIView?
    private weak var reference: UIView?
    /// Its place on the phones under it now, and its size there (in the reference view).
    private let target: () -> PaywallHop.Plane
    /// How far the phone it is to come down into still has to go to its place (of a page; 0: there) — nil while it must
    /// hang on.
    private let landing: () -> CGFloat?
    /// Touched down (once each time it comes down).
    var onImpact: ((CGFloat) -> Void)?
    /// It is known where the pages stop: it starts down (on the page they stop on).
    var onDrop: (() -> Void)?
    /// Up again before it was down (the pages taken again).
    var onRelift: (() -> Void)?
    /// Still, in its place on the phone.
    var onRest: (() -> Void)?

    private var phase: Phase = .hover
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval?
    private var hoverTime: Double = 0.0
    private var landTime: Double = 0.0
    private var hasTouched = false
    /// What is left of the phone's way (of a page), this frame.
    private var remaining: CGFloat = 1.0
    private var center: CGPoint
    private var velocity: CGPoint = .zero
    private var height: CGFloat
    private var heightVelocity: CGFloat = 0.0

    /// - Parameters:
    ///   - view: the circle, on the reference view (its bounds its canvas at its size on the camera screen: its scale is
    ///     its size).
    ///   - reference: the view its places are in.
    ///   - from: where it is (on its phone, as it rises).
    init(view: UIView, reference: UIView, from: PaywallHop.Plane, target: @escaping () -> PaywallHop.Plane, landing: @escaping () -> CGFloat?) {
        self.view = view
        self.reference = reference
        self.target = target
        self.landing = landing
        self.center = from.center
        self.height = from.scale
    }

    deinit {
        self.link?.invalidate()
    }

    /// Where it is now and how it moves (for the hop home, if the paywall goes meanwhile).
    var state: PaywallHop.State {
        return PaywallHop.State(center: self.center, velocity: self.velocity, height: self.height, heightVelocity: self.heightVelocity, lift: self.currentLift(floor: self.target().scale))
    }

    func run() {
        self.apply()
        let link = CADisplayLink(target: PaywallCarryTarget(self), selector: #selector(PaywallCarryTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Stops where it is.
    func cancel() {
        self.link?.invalidate()
        self.link = nil
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard self.view != nil else {
            self.cancel()
            return
        }
        let time = link.targetTimestamp
        let dt = min(max(time - (self.lastTime ?? time - 1.0 / 120.0), 0.0), 1.0 / 30.0)
        self.lastTime = time
        let remaining = self.landing()
        switch self.phase {
        case .hover:
            if remaining != nil {
                self.phase = .land
                self.landTime = 0.0
                self.hasTouched = false
                self.onDrop?()
            }
        case .land:
            // Taken again — or sent on to another page as it lands (a tap: what is left of the way jumps back up) —: up
            // again from where it is, as it moves, to come down on the page they go on to.
            let isSentOn = remaining.map { $0 > self.remaining + 0.25 } ?? false
            if remaining == nil || isSentOn {
                self.phase = .hover
                self.onRelift?()
            }
        }
        self.remaining = remaining ?? 1.0
        let steps = 4
        for _ in 0 ..< steps {
            self.step(dt / Double(steps))
        }
        self.apply()
        self.restIfStill()
    }

    private static func smoothstep(_ x: CGFloat) -> CGFloat {
        let t = min(max(x, 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    private func step(_ dt: Double) {
        let h = CGFloat(dt)
        var goal = self.target()
        let floor = goal.scale
        // Floating: nearer and a little up, and back, slowly — coming in as it settles up there.
        self.hoverTime += dt
        let onset = CGFloat(1.0 - exp(-self.hoverTime / Self.floatOnset))
        let breath = CGFloat(sin(2.0 * Double.pi * self.hoverTime / Self.floatPeriod)) * onset
        let across: (omega: CGFloat, damping: CGFloat)
        let up: (omega: CGFloat, damping: CGFloat)
        // How high it is to be: all the way up while it hangs; coming down, lower the nearer the phone under it is to
        // its place — down as it gets there.
        let height: CGFloat
        switch self.phase {
        case .hover:
            height = 1.0
            across = (Self.glideOmega, Self.glideDamping)
            up = (Self.riseOmega, Self.riseDamping)
        case .land:
            self.landTime += dt
            height = Self.smoothstep(self.remaining / Self.approach)
            across = (Self.placeOmega, Self.placeDamping)
            up = (Self.settleOmega, Self.settleDamping)
        }
        let top = floor * (1.0 + (Self.lift + Self.floatDepth * breath) * height)
        goal.center.y -= Self.floatRise * breath * height
        let k = across.omega * across.omega
        let c = 2.0 * across.damping * across.omega
        self.velocity.x += (-k * (self.center.x - goal.center.x) - c * self.velocity.x) * h
        self.velocity.y += (-k * (self.center.y - goal.center.y) - c * self.velocity.y) * h
        self.center.x += self.velocity.x * h
        self.center.y += self.velocity.y * h
        let rise = up.omega * up.omega
        let riseDamping = 2.0 * up.damping * up.omega
        self.heightVelocity += (-rise * (self.height - top) - riseDamping * self.heightVelocity) * h
        self.height += self.heightVelocity * h
        if self.phase == .land, !self.hasTouched, self.remaining < Self.arrived, self.height <= floor * 1.004 {
            self.hasTouched = true
            self.onImpact?(Self.touchdown)
        }
    }

    /// How high it is over the phones under it (0 on them, 1 up where it hangs), for its shadow.
    private func currentLift(floor: CGFloat) -> CGFloat {
        return min(max((self.height / max(floor, 0.01) - 1.0) / Self.lift, 0.0), 1.2)
    }

    private func restIfStill() {
        guard self.link != nil, self.phase == .land else {
            return
        }
        let goal = self.target()
        let distance = hypot(self.center.x - goal.center.x, self.center.y - goal.center.y)
        let speed = hypot(self.velocity.x, self.velocity.y)
        let isStill = self.hasTouched && self.remaining < 0.0015 && distance < 0.4 && speed < 8.0 && abs(self.height - goal.scale) < 0.0008 * goal.scale && abs(self.heightVelocity) < 0.01 * goal.scale
        guard isStill || self.landTime > 2.0 else {
            return
        }
        self.cancel()
        if !self.hasTouched {
            self.hasTouched = true
            self.onImpact?(Self.touchdown)
        }
        self.center = goal.center
        self.velocity = .zero
        self.height = goal.scale
        self.heightVelocity = 0.0
        self.apply()
        self.onRest?()
    }

    private func apply() {
        guard let view = self.view, let reference = self.reference, view.superview != nil else {
            return
        }
        let goal = self.target()
        PaywallHop.draw(view, reference: reference, center: self.center, scale: self.height, lift: self.currentLift(floor: goal.scale))
    }
}

@available(iOS 17.0, *)
private final class PaywallCarryTarget {
    private weak var carry: PaywallCarry?

    init(_ carry: PaywallCarry) {
        self.carry = carry
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let carry = self.carry else {
            link.invalidate()
            return
        }
        carry.tick(link)
    }
}
