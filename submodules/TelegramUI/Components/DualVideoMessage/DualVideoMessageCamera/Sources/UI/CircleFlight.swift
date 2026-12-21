import UIKit

/// The sent circle's way into the chat in one motion, as a throw: it rises and swoops along an arc down into the
/// bubble, shrinking all the way — leaning into the turn, stretching with its speed, lifted off the screen on a
/// soft shadow — and settles with the momentum it carries: a touch past its place and size, and back, carefully
/// (it only shrinks on the way, so nothing seems to land and then open up).
@available(iOS 17.0, *)
final class CircleFlight {
    private weak var view: UIView?
    private let start: CGPoint
    private let end: CGPoint
    private let control: CGPoint
    private let scale: CGFloat
    /// The circle's side in the view (its canvas has a margin around it): the shadow's.
    private let circleSide: CGFloat
    private let referenceSpeed: CGFloat
    private let completion: () -> Void
    /// Every frame, where the circle is and how large (1 at the start): what goes with it follows it exactly.
    var onFrame: ((_ center: CGPoint, _ size: CGFloat) -> Void)?
    /// The shadow under what flies, at a coming display time (in the view's bounds): its outline when it has
    /// changed (nil: as before), and how much of it shows (0 while the picture casts its own). Without it, the
    /// circle's.
    var liftShadow: ((_ displayTime: CFTimeInterval) -> (path: CGPath?, strength: CGFloat))?
    private var link: CADisplayLink?
    private var startTime: CFTimeInterval?
    private var previous: (time: CFTimeInterval, point: CGPoint)?

    /// The spring along the arc: a careful bounce (~3 % past and back), settled in ~0.6 s.
    private static let response = 0.5
    private static let damping = 0.74

    init(view: UIView, to end: CGPoint, scale: CGFloat, circleSide: CGFloat, completion: @escaping () -> Void) {
        self.view = view
        self.start = view.center
        self.end = end
        self.scale = scale
        self.circleSide = circleSide
        self.completion = completion
        let distance = max(hypot(end.x - self.start.x, end.y - self.start.y), 1.0)
        // Up first and on towards it, then down into it: the control point a third of the way across, above the start.
        self.control = CGPoint(x: self.start.x + (end.x - self.start.x) * 0.35, y: min(self.start.y, end.y) - distance * 0.14)
        self.referenceSpeed = distance / 0.3
    }

    deinit {
        self.link?.invalidate()
    }

    func run() {
        guard let view = self.view else {
            self.completion()
            return
        }
        let side = self.circleSide
        view.layer.shadowPath = CGPath(ellipseIn: CGRect(x: (view.bounds.width - side) / 2.0, y: (view.bounds.height - side) / 2.0, width: side, height: side), transform: nil)
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = 0.0
        // (One blur for the whole flight: only its strength and offset change, never its radius — a new radius is a
        // new blur of a big shadow on every frame.)
        view.layer.shadowRadius = 16.0
        let link = CADisplayLink(target: CircleFlightTarget(self), selector: #selector(CircleFlightTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func point(_ u: CGFloat) -> CGPoint {
        let v = 1.0 - u
        return CGPoint(x: v * v * self.start.x + 2.0 * u * v * self.control.x + u * u * self.end.x, y: v * v * self.start.y + 2.0 * u * v * self.control.y + u * u * self.end.y)
    }

    private static func spring(_ t: Double) -> Double {
        guard t > 0.0 else {
            return 0.0
        }
        let omega = 2.0 * Double.pi / self.response
        let damped = omega * (1.0 - self.damping * self.damping).squareRoot()
        return 1.0 - exp(-self.damping * omega * t) * (cos(damped * t) + self.damping * omega / damped * sin(damped * t))
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard let view = self.view else {
            self.finish()
            return
        }
        let time = link.targetTimestamp
        #if DEBUG
        if let previous = self.previous, time - previous.time > 0.025 {
            DebugLog.print(String(format: "flight: %.0f ms between frames at %.3f", (time - previous.time) * 1000.0, time - (self.startTime ?? time)))
        }
        #endif
        let startTime = self.startTime ?? time
        self.startTime = startTime
        let t = time - startTime
        let u = CGFloat(Self.spring(t))
        let point = self.point(u)
        // Its speed (points per second), for the stretch and the lean.
        var velocity = CGPoint.zero
        if let previous = self.previous, time > previous.time {
            velocity = CGPoint(x: (point.x - previous.point.x) / CGFloat(time - previous.time), y: (point.y - previous.point.y) / CGFloat(time - previous.time))
        }
        self.previous = (time, point)
        let speed = hypot(velocity.x, velocity.y)
        let pace = min(speed / self.referenceSpeed, 1.0)
        // The size on the way (down to the bubble's, not past it); stretched along the way it goes, the faster the
        // more; leaning into the turn.
        // (Past the bubble's size with the momentum, a hair, and back with the rest of it.)
        let size = 1.0 + (self.scale - 1.0) * u
        let stretch = 1.0 + 0.1 * pace
        let angle = atan2(velocity.y, velocity.x)
        let lean = max(-1.0, min(1.0, velocity.x / self.referenceSpeed)) * 0.12
        let squash = CGAffineTransform(rotationAngle: angle).scaledBy(x: stretch, y: 1.0 / stretch).rotated(by: -angle)
        view.center = point
        view.transform = CGAffineTransform(scaleX: size, y: size).concatenating(squash).concatenating(CGAffineTransform(rotationAngle: lean))
        // Lifted off the screen on the way, set down as it lands.
        var lift = Float(sin(Double.pi * Double(min(max(u, 0.0), 1.0))))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let shadow = self.liftShadow?(time) {
            if let path = shadow.path {
                view.layer.shadowPath = path
            }
            lift *= Float(shadow.strength)
        }
        view.layer.shadowOpacity = 0.28 * lift
        view.layer.shadowOffset = CGSize(width: 0.0, height: 14.0 * CGFloat(lift))
        CATransaction.commit()
        self.onFrame?(point, size)
        // Landed once it is within a hair of its place and all but still (not on the spring's last, invisible wobbles).
        if t > 0.3, abs(1.0 - u) < 0.004, speed < 12.0 {
            self.finish()
        }
    }

    private func finish() {
        guard let link = self.link else {
            return
        }
        link.invalidate()
        self.link = nil
        if let view = self.view {
            view.center = self.end
            view.transform = CGAffineTransform(scaleX: self.scale, y: self.scale)
            view.layer.shadowOpacity = 0.0
        }
        self.onFrame?(self.end, self.scale)
        self.completion()
    }
}

@available(iOS 17.0, *)
private final class CircleFlightTarget {
    weak var flight: CircleFlight?

    init(_ flight: CircleFlight) {
        self.flight = flight
    }

    @objc func tick(_ link: CADisplayLink) {
        if let flight = self.flight {
            flight.tick(link)
        } else {
            link.invalidate()
        }
    }
}
