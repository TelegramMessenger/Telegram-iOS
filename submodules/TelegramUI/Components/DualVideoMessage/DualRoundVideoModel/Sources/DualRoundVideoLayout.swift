import Foundation
import CoreGraphics
import QuartzCore

/// Which physical camera an item belongs to. Mirrors `Camera.Position` (`AVCaptureDevice.Position`)
/// in Telegram's `Camera` module; kept as a tiny enum so this file has no AVFoundation dependency.
public enum DualCameraPosition: Int, CaseIterable {
    case back
    case front

    public var other: DualCameraPosition {
        return self == .back ? .front : .back
    }
}

/// Logical state of a dual round video. The single source of truth shared by
/// the on-screen preview and the video compositor, so the recorded file matches the UI.
public struct DualRoundVideoState: Equatable {
    /// Camera shown in the big circle.
    public var mainCamera: DualCameraPosition
    /// Whether the second (picture-in-picture) circle is visible.
    public var isDualEnabled: Bool

    public init(mainCamera: DualCameraPosition, isDualEnabled: Bool) {
        self.mainCamera = mainCamera
        self.isDualEnabled = isDualEnabled
    }
}

/// Corner the picture-in-picture circle sits in: it can be dragged to any of them and snaps there.
public enum DualRoundVideoCorner: Int, CaseIterable {
    case topRight
    case topLeft
    case bottomLeft
    case bottomRight

    /// The whole layout is described for the top-right corner and mirrored into the others: +1 keeps an axis,
    /// −1 mirrors it.
    public var mirror: (x: CGFloat, y: CGFloat) {
        switch self {
        case .topRight:
            return (1.0, 1.0)
        case .topLeft:
            return (-1.0, 1.0)
        case .bottomLeft:
            return (-1.0, -1.0)
        case .bottomRight:
            return (1.0, -1.0)
        }
    }

    /// The corner of the quadrant `point` is in (square coordinates, y down).
    public static func nearest(to point: CGPoint) -> DualRoundVideoCorner {
        switch (point.x >= 0.5, point.y < 0.5) {
        case (true, true):
            return .topRight
        case (false, true):
            return .topLeft
        case (false, false):
            return .bottomLeft
        case (true, false):
            return .bottomRight
        }
    }
}

/// Placement of one circle inside the round video, in normalized coordinates of the
/// main circle's bounding square (0...1, origin top-left, y down).
public struct DualRoundVideoItemLayout: Equatable {
    public var center: CGPoint
    /// Diameter relative to the main circle (1.0 = main circle).
    public var scale: CGFloat
    public var alpha: CGFloat
    /// Stacking order. Only changes while the circles don't touch — or while they exactly coincide.
    public var zIndex: Int
    /// Rotation around the vertical axis (coin flip), rendered with perspective.
    public var rotationY: CGFloat = 0.0
    /// Jelly deformation along the top-right diagonal (> 0 stretches along it, < 0 squashes).
    /// The axis-aligned extent stays exactly `scale`, so a wobbling circle never leaves the frame.
    public var stretch: CGFloat = 0.0

    public var radius: CGFloat {
        return self.scale / 2.0
    }

    public var frame: CGRect {
        return CGRect(x: center.x - scale / 2.0, y: center.y - scale / 2.0, width: scale, height: scale)
    }
}

/// Single-camera switch in progress: the circle turns over like a flexible sticker and lies back down in
/// place, its back showing the other camera.
public struct DualRoundVideoStickerFlip: Equatable {
    public let oldFace: DualCameraPosition
    public let newFace: DualCameraPosition
    /// 0 = old face up … 1 = turned over.
    public let progress: CGFloat
    /// Unit vector (y down) the leading edge points to: the edge that lifts first.
    public let direction: CGPoint

    /// Button flips: the right edge leads, tilted a little up.
    public static let defaultDirection = CGPoint(x: 0.9659, y: -0.2588)

    public init(oldFace: DualCameraPosition, newFace: DualCameraPosition, progress: CGFloat, direction: CGPoint) {
        self.oldFace = oldFace
        self.newFace = newFace
        self.progress = progress
        self.direction = direction
    }
}

public struct DualRoundVideoLayout: Equatable {
    public var back: DualRoundVideoItemLayout
    public var front: DualRoundVideoItemLayout
    /// UI only: the circle the recording progress ring sits on (the big one; its alpha fades the ring
    /// while a swap hands it over from one circle to the other).
    public var ring: DualRoundVideoItemLayout
    public var stickerFlip: DualRoundVideoStickerFlip? = nil
    /// Shape of the big circle (the PiP stays round; a circle growing into or shrinking out of the main slot
    /// takes the shape on gradually).
    public var shape: DualRoundVideoShapeProfile = .circle

    public subscript(_ camera: DualCameraPosition) -> DualRoundVideoItemLayout {
        return camera == .back ? self.back : self.front
    }

    /// Items in drawing order (bottom to top).
    public var orderedCameras: [DualCameraPosition] {
        return self.back.zIndex <= self.front.zIndex ? [.back, .front] : [.front, .back]
    }

    /// The upper circle casts a soft shadow onto the lower one — the main depth cue for "in front".
    /// Only a smaller circle casts onto a bigger one; it fades with the overlap and as sizes converge.
    public var castShadow: (from: DualRoundVideoItemLayout, onto: DualRoundVideoItemLayout, strength: CGFloat)? {
        let order = self.orderedCameras
        let lower = self[order[0]]
        let upper = self[order[1]]
        guard lower.alpha > 0.01, upper.alpha > 0.01, lower.rotationY == 0.0, upper.rotationY == 0.0, upper.scale > 0.01, lower.scale > 0.01 else {
            return nil
        }
        let distance = hypot(upper.center.x - lower.center.x, upper.center.y - lower.center.y)
        let overlap = upper.radius + lower.radius - distance
        let sizeFade = 1.0 - smoothstep(0.75, 0.95, upper.scale / lower.scale)
        let strength = clamp(overlap / (0.6 * upper.radius)) * sizeFade * min(lower.alpha, upper.alpha)
        guard strength > 0.005 else {
            return nil
        }
        return (upper, lower, strength)
    }

    // MARK: Geometry (Figma "Dual Video": main 370pt, PiP 134pt pinned to the top-right corner)

    public static let pipScale: CGFloat = 134.0 / 370.0

    /// Room around the circle's square (each side, as a fraction of its side) where shapes bulge past the
    /// circle: the composition — on screen and in the message — is this much bigger than the square, the
    /// circle itself keeps its size.
    public static let canvasInset: CGFloat = 0.1
    public static var canvasScale: CGFloat {
        return 1.0 + 2.0 * self.canvasInset
    }

    /// The canvas (the whole picture: a view, the message's frame) around the circle's square.
    public static func canvas(around square: CGRect) -> CGRect {
        return square.insetBy(dx: -square.width * self.canvasInset, dy: -square.height * self.canvasInset)
    }

    /// The circle's square in the middle of a canvas.
    public static func square(in canvas: CGRect) -> CGRect {
        let scale = self.canvasInset / self.canvasScale
        return canvas.insetBy(dx: canvas.width * scale, dy: canvas.height * scale)
    }
    public static var pipCenter: CGPoint {
        return cornerPinnedCenter(scale: pipScale)
    }

    /// Center of a circle of diameter `scale` touching the top and right edges of the square.
    public static func cornerPinnedCenter(scale: CGFloat) -> CGPoint {
        return CGPoint(x: 1.0 - scale / 2.0, y: scale / 2.0)
    }

    /// Size of the second circle while it is hidden or passing between layers: a droplet that fits the
    /// top-right corner pocket fully clear of the (unmoving) main circle.
    static let pocketScale: CGFloat = 0.11
    /// Hidden: just inside the main circle's edge, fully covered by it.
    static let hiddenInset: CGFloat = 0.2
    /// Circles may change layers only once they are this far apart.
    static let separationMargin: CGFloat = 0.044

    public static let mainItem = DualRoundVideoPlacement.main.item(alpha: 1.0, zIndex: 0)
    static let pipItem = DualRoundVideoPlacement.pip.item(alpha: 1.0, zIndex: 1)
    static let hiddenItem = DualRoundVideoPlacement.hidden.item(alpha: 0.0, zIndex: -1)

    public static func target(for state: DualRoundVideoState) -> DualRoundVideoLayout {
        let other = state.isDualEnabled ? pipItem : hiddenItem
        return DualRoundVideoLayout(
            back: state.mainCamera == .back ? mainItem : other,
            front: state.mainCamera == .front ? mainItem : other,
            ring: mainItem
        )
    }

    // MARK: Jelly

    /// 2×2 transform of an item (around its center, y down): uniform scale + diagonal stretch.
    public static func affine(scale: CGFloat, stretch: CGFloat) -> CGAffineTransform {
        let k = max(scale, 0.0001) / sqrt(1.0 + stretch * stretch)
        return CGAffineTransform(a: k, b: -k * stretch, c: -k * stretch, d: k, tx: 0.0, ty: 0.0)
    }

    // MARK: Progress ring

    /// The circle in front of the ring's circle that the ring has to bend around, if any.
    public var ringObstacle: DualRoundVideoItemLayout? {
        for camera in DualCameraPosition.allCases {
            let item = self[camera]
            if item.alpha > 0.01, item.scale > 0.01, item.scale < self.ring.scale * 0.9, item.zIndex > self.ring.zIndex {
                return item
            }
        }
        return nil
    }

    /// Outline of the recording progress ring in points (y down), clockwise from 12 o'clock: a circle `inset`
    /// inside the big circle that bends inwards around the smaller circle in front of it — keeping `gap` from
    /// its edge — with round fillets where it leaves and rejoins the big circle's edge.
    public func ringOutline(side: CGFloat, inset: CGFloat, gap: CGFloat, fillet f: CGFloat) -> [CGPoint] {
        let host = self.ring
        let c = CGPoint(x: host.center.x * side, y: host.center.y * side)
        let radius = max(1.0, host.radius * side - inset)
        let start = -CGFloat.pi / 2.0
        var points: [CGPoint] = []
        func arc(_ center: CGPoint, _ r: CGFloat, from a0: CGFloat, delta: CGFloat) {
            let steps = max(2, Int(ceil(abs(delta) * r / 2.0)))
            for i in 0 ... steps {
                let a = a0 + delta * CGFloat(i) / CGFloat(steps)
                points.append(CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a)))
            }
        }
        func angle(_ p: CGPoint, around o: CGPoint) -> CGFloat {
            return atan2(p.y - o.y, p.x - o.x)
        }
        func shortest(_ delta: CGFloat) -> CGFloat {
            return remainder(delta, 2.0 * .pi)
        }

        var detoured = false
        if let other = self.ringObstacle {
            let p = CGPoint(x: other.center.x * side, y: other.center.y * side)
            let rho = other.radius * side + gap
            let d = hypot(p.x - c.x, p.y - c.y)
            let r1 = radius - f
            let r2 = rho + f
            if d > 0.001, d < radius + rho, d > radius - rho, r1 > 0.0 {
                let e = CGPoint(x: (p.x - c.x) / d, y: (p.y - c.y) / d)
                let a = (r1 * r1 - r2 * r2 + d * d) / (2.0 * d)
                let h2 = r1 * r1 - a * a
                if h2 > 0.0 {
                    let h = sqrt(h2)
                    // Fillet circles touching the ring from inside and the obstacle from outside;
                    // `first` is met first going clockwise.
                    let base = CGPoint(x: c.x + e.x * a, y: c.y + e.y * a)
                    let first = CGPoint(x: base.x + e.y * h, y: base.y - e.x * h)
                    let second = CGPoint(x: base.x - e.y * h, y: base.y + e.x * h)
                    func onRing(_ q: CGPoint) -> CGPoint {
                        let l = hypot(q.x - c.x, q.y - c.y)
                        return CGPoint(x: c.x + (q.x - c.x) / l * radius, y: c.y + (q.y - c.y) / l * radius)
                    }
                    func onObstacle(_ q: CGPoint) -> CGPoint {
                        let l = hypot(q.x - p.x, q.y - p.y)
                        return CGPoint(x: p.x + (q.x - p.x) / l * rho, y: p.y + (q.y - p.y) / l * rho)
                    }
                    let leave = start + (angle(first, around: c) - start).truncatingRemainder(dividingBy: 2.0 * .pi).positiveAngle
                    let rejoin = start + (angle(second, around: c) - start).truncatingRemainder(dividingBy: 2.0 * .pi).positiveAngle
                    // If 12 o'clock is behind the obstacle, the ring starts where it rejoins its circle.
                    let wrapped = rejoin < leave
                    let arcStart = wrapped ? rejoin : start
                    arc(c, radius, from: arcStart, delta: leave - arcStart)
                    let t1 = onRing(first)
                    let o1 = onObstacle(first)
                    arc(first, f, from: angle(t1, around: first), delta: shortest(angle(o1, around: first) - angle(t1, around: first)))
                    let o2 = onObstacle(second)
                    var sweep = shortest(angle(o2, around: p) - angle(o1, around: p))
                    let inner = angle(c, around: p)
                    if cos(angle(o1, around: p) + sweep / 2.0 - inner) < 0.0 {
                        sweep -= (sweep >= 0.0 ? 1.0 : -1.0) * 2.0 * .pi
                    }
                    arc(p, rho, from: angle(o1, around: p), delta: sweep)
                    let t2 = onRing(second)
                    arc(second, f, from: angle(o2, around: second), delta: shortest(angle(t2, around: second) - angle(o2, around: second)))
                    if !wrapped {
                        arc(c, radius, from: rejoin, delta: start + 2.0 * .pi - rejoin)
                    }
                    detoured = true
                }
            }
        }
        if !detoured {
            arc(c, radius, from: start, delta: 2.0 * .pi)
        }
        if host.stretch != 0.0 {
            let m = Self.affine(scale: 1.0, stretch: host.stretch)
            points = points.map { q in
                let v = CGPoint(x: q.x - c.x, y: q.y - c.y).applying(m)
                return CGPoint(x: c.x + v.x, y: c.y + v.y)
            }
        }
        return points
    }

    // MARK: Shadow (shared by the compositor and the preview so both draw the same pixels)

    public static let shadowOpacity: CGFloat = 0.32
    public static let shadowInnerRadius: CGFloat = 0.88
    public static let shadowOuterRadius: CGFloat = 1.28
    /// Downward offset relative to the casting circle's diameter.
    public static let shadowOffset: CGFloat = 0.045

    // MARK: 3D (coin flip)

    /// Camera distance relative to the main circle side (CATransform3D.m34 = -1 / (d · side)).
    public static let perspectiveDistance: CGFloat = 4.0

    /// Transform of an item laid out at the main circle size `side`, relative to its center.
    public static func transform3D(scale: CGFloat, rotationY: CGFloat, side: CGFloat, stretch: CGFloat = 0.0) -> CATransform3D {
        if rotationY == 0.0 {
            return CATransform3DMakeAffineTransform(affine(scale: scale, stretch: stretch))
        }
        var transform = CATransform3DIdentity
        transform.m34 = -1.0 / (perspectiveDistance * max(side, 1.0))
        transform = CATransform3DRotate(transform, rotationY, 0.0, 1.0, 0.0)
        transform = CATransform3DScale(transform, max(scale, 0.0001), max(scale, 0.0001), 1.0)
        return transform
    }

    /// Projects a point (offset from the item's center, y down) through `transform`.
    public static func project(_ point: CGPoint, _ t: CATransform3D) -> CGPoint {
        let x = point.x * t.m11 + point.y * t.m21 + t.m41
        let y = point.x * t.m12 + point.y * t.m22 + t.m42
        let w = point.x * t.m14 + point.y * t.m24 + t.m44
        return CGPoint(x: x / w, y: y / w)
    }
}

/// Every circle lives on the diagonal from the top-right corner to the center: it is described by its
/// size and its inset from the top and right edges. Main = (0, 1), PiP = (0, 0.36), pocket = (0, 0.11),
/// hidden = (0.2, 0.11). Moving along this line never needs direction reversals or wall clamping.
struct DualRoundVideoPlacement: Equatable {
    var inset: CGFloat
    var scale: CGFloat

    static let main = DualRoundVideoPlacement(inset: 0.0, scale: 1.0)
    static let pip = DualRoundVideoPlacement(inset: 0.0, scale: DualRoundVideoLayout.pipScale)
    static let pocket = DualRoundVideoPlacement(inset: 0.0, scale: DualRoundVideoLayout.pocketScale)
    static let hidden = DualRoundVideoPlacement(inset: DualRoundVideoLayout.hiddenInset, scale: DualRoundVideoLayout.pocketScale)

    static func center(inset: CGFloat, scale: CGFloat) -> CGPoint {
        return CGPoint(x: 1.0 - inset - scale / 2.0, y: inset + scale / 2.0)
    }

    func item(alpha: CGFloat, zIndex: Int) -> DualRoundVideoItemLayout {
        return DualRoundVideoItemLayout(center: Self.center(inset: self.inset, scale: self.scale), scale: self.scale, alpha: alpha, zIndex: zIndex)
    }
}

// MARK: - Springs

/// Damped spring with SwiftUI semantics (`.spring(duration:bounce:)`), solved analytically
/// for any initial velocity — so motion can be retargeted mid-flight without losing momentum.
public struct DualRoundVideoSpring: Equatable {
    public var duration: Double
    public var bounce: Double

    public init(duration: Double, bounce: Double) {
        self.duration = duration
        self.bounce = bounce
    }

    /// Value and velocity at time `t` of a spring that started at `x0` with velocity `v0` towards `target`.
    public func evaluate(from x0: Double, velocity v0: Double, to target: Double, at t: Double) -> (value: Double, velocity: Double) {
        if t <= 0.0 {
            return (x0, v0)
        }
        let omega = 2.0 * Double.pi / self.duration
        let zeta = 1.0 - max(0.0, min(0.95, self.bounce))
        let a = x0 - target
        if zeta < 0.9999 {
            let omegaD = omega * sqrt(1.0 - zeta * zeta)
            let b = (v0 + zeta * omega * a) / omegaD
            let envelope = exp(-zeta * omega * t)
            let c = cos(omegaD * t)
            let s = sin(omegaD * t)
            let value = target + envelope * (a * c + b * s)
            let velocity = envelope * ((b * omegaD - zeta * omega * a) * c - (a * omegaD + zeta * omega * b) * s)
            return (value, velocity)
        } else {
            let c = v0 + omega * a
            let envelope = exp(-omega * t)
            return (target + (a + c * t) * envelope, (v0 - omega * c * t) * envelope)
        }
    }

    /// Sliding along the diagonal / shrinking into the corner pocket.
    static let slide = DualRoundVideoSpring(duration: 0.22, bounce: 0.0)
    /// The droplet blooming into the PiP — a touch of overshoot, the same inertia as everything else.
    static let inflate = DualRoundVideoSpring(duration: 0.34, bounce: 0.12)
    /// PiP sliding back behind the main circle's edge.
    static let tuckIn = DualRoundVideoSpring(duration: 0.24, bounce: 0.0)
    /// Growing back to the main circle (interrupted transitions).
    static let grow = DualRoundVideoSpring(duration: 0.24, bounce: 0.0)
    /// Jelly wobble of a circle after an impulse (launch, landing).
    static let jelly = DualRoundVideoSpring(duration: 0.3, bounce: 0.4)
    /// A shape inflating into another one, a little past it and back (it is puffy): ~8% overshoot.
    static let shapeMorph = DualRoundVideoSpring(duration: 0.46, bounce: 0.36)
    /// The PiP let go of: it is drawn into the corner like a magnet, keeping the throw, a little past and back.
    static let pipSnap = DualRoundVideoSpring(duration: 0.42, bounce: 0.24)
    /// The shape collapsing behind the head (and opening out again): with inertia and a small bounce.
}

/// A scalar animated by a chain of springs. Each retarget starts from the value *and velocity*
/// the previous spring had at that moment. Pure function of time → identical for UI and compositor.
struct SpringTrack {
    struct Segment {
        let start: Double
        let x0: Double
        let v0: Double
        let target: Double
        let spring: DualRoundVideoSpring?
        /// A fixed-duration ease instead of a spring: a cubic Hermite from the start value and velocity that
        /// lands on the target with zero velocity exactly on time — no slow tail.
        var duration: Double? = nil
        /// With `duration`: constant speed instead of the Hermite (the sticker flip eases each point itself).
        var linear = false
    }

    private(set) var segments: [Segment]

    init(_ value: CGFloat) {
        self.segments = [Segment(start: -.greatestFiniteMagnitude, x0: Double(value), v0: 0.0, target: Double(value), spring: nil)]
    }

    func sample(at t: Double) -> (value: Double, velocity: Double) {
        guard let segment = self.segments.last(where: { $0.start <= t }) ?? self.segments.first else {
            return (0.0, 0.0)
        }
        if let duration = segment.duration {
            if segment.linear {
                let u = t - segment.start
                if u >= duration {
                    return (segment.target, 0.0)
                }
                let speed = (segment.target - segment.x0) / duration
                return (segment.x0 + speed * max(0.0, u), speed)
            }
            return Self.ease(segment, duration: duration, at: t - segment.start)
        }
        guard let spring = segment.spring else {
            return (segment.target, 0.0)
        }
        let state = spring.evaluate(from: segment.x0, velocity: segment.v0, to: segment.target, at: t - segment.start)
        // Settled: snap exactly to rest, so the layout stops changing (a spring never reaches its target
        // exactly, and sub-pixel changes would keep the preview re-rendering for a minute).
        if abs(state.value - segment.target) < 5e-5 && abs(state.velocity) < 5e-4 {
            return (segment.target, 0.0)
        }
        return state
    }

    private static func ease(_ segment: Segment, duration: Double, at t: Double) -> (value: Double, velocity: Double) {
        if t <= 0.0 {
            return (segment.x0, segment.v0)
        }
        if t >= duration {
            return (segment.target, 0.0)
        }
        let u = t / duration
        let u2 = u * u
        let u3 = u2 * u
        let m = segment.v0 * duration
        let value = (2.0 * u3 - 3.0 * u2 + 1.0) * segment.x0 + (u3 - 2.0 * u2 + u) * m + (-2.0 * u3 + 3.0 * u2) * segment.target
        let slope = (6.0 * u2 - 6.0 * u) * segment.x0 + (3.0 * u2 - 4.0 * u + 1.0) * m + (-6.0 * u2 + 6.0 * u) * segment.target
        return (value, slope / duration)
    }

    func value(at t: Double) -> CGFloat {
        return CGFloat(self.sample(at: t).value)
    }

    mutating func animate(to target: CGFloat, spring: DualRoundVideoSpring, at t: Double, velocityBoost: Double = 0.0) {
        // Already heading there: let the running spring continue untouched (perfectly smooth).
        if velocityBoost == 0.0, let active = self.segments.last(where: { $0.start <= t }), active.target == Double(target), self.segments.last?.start ?? 0.0 <= t {
            return
        }
        let current = self.sample(at: t)
        self.segments.removeAll(where: { $0.start >= t })
        self.segments.append(Segment(start: t, x0: current.value, v0: current.velocity + velocityBoost, target: Double(target), spring: spring))
    }

    /// Eases to `target` in exactly `duration`, starting from the current value and velocity (or `velocity`).
    /// The carried momentum is limited so the curve never overshoots the target.
    mutating func ease(to target: CGFloat, duration: Double, at t: Double, velocity: Double? = nil) {
        // Already easing there: let it run untouched.
        if velocity == nil, let active = self.segments.last(where: { $0.start <= t }), active.duration != nil, active.target == Double(target), (self.segments.last?.start ?? 0.0) <= t {
            return
        }
        let current = self.sample(at: t)
        let delta = Double(target) - current.value
        var v0 = velocity ?? current.velocity
        if abs(delta) < 1e-9 {
            v0 = 0.0
        } else {
            // A cubic Hermite with zero end velocity stays monotonic while 0 ≤ v0·T/Δ ≤ 3; a little momentum
            // away from the target is kept (it reverses smoothly).
            let ratio = min(max(v0 * duration / delta, -1.0), 3.0)
            v0 = ratio * delta / duration
        }
        self.segments.removeAll(where: { $0.start >= t })
        self.segments.append(Segment(start: t, x0: current.value, v0: v0, target: Double(target), spring: nil, duration: duration))
    }

    /// Runs to `target` at constant speed in exactly `duration`.
    mutating func linear(to target: CGFloat, duration: Double, at t: Double) {
        let current = self.sample(at: t)
        self.segments.removeAll(where: { $0.start >= t })
        self.segments.append(Segment(start: t, x0: current.value, v0: 0.0, target: Double(target), spring: nil, duration: duration, linear: true))
    }

    /// Drops whatever was scheduled to start after `t` (the running segment carries on).
    mutating func cancelScheduled(after t: Double) {
        self.segments.removeAll(where: { $0.start > t })
    }

    /// An impulse (inertia): keeps the target, adds velocity.
    mutating func kick(_ velocity: Double, spring: DualRoundVideoSpring, at t: Double) {
        let current = self.sample(at: t)
        let target = self.segments.last(where: { $0.start <= t })?.target ?? current.value
        self.segments.removeAll(where: { $0.start >= t })
        self.segments.append(Segment(start: t, x0: current.value, v0: current.velocity + velocity, target: target, spring: spring))
    }

    mutating func set(_ value: CGFloat, at t: Double) {
        self.segments.removeAll(where: { $0.start >= t })
        self.segments.append(Segment(start: t, x0: Double(value), v0: 0.0, target: Double(value), spring: nil))
    }

    /// Time when the last spring is visually at rest.
    var settleTime: Double {
        if let last = self.segments.last, let duration = last.duration {
            return last.start + duration
        }
        guard let last = self.segments.last, let spring = last.spring else {
            return self.segments.last?.start ?? 0.0
        }
        var t = 0.0
        while t < 4.0 {
            let (value, velocity) = spring.evaluate(from: last.x0, velocity: last.v0, to: last.target, at: t)
            if abs(value - last.target) < 0.0004 && abs(velocity) < 0.004 {
                break
            }
            t += 1.0 / 240.0
        }
        return last.start + t
    }

    mutating func prune(before t: Double) {
        guard let index = self.segments.lastIndex(where: { $0.start <= t }), index > 0 else {
            return
        }
        self.segments.removeFirst(index)
    }
}

/// Piecewise-constant value (stacking order, visibility).
struct StepTrack<Value: Equatable> {
    private(set) var steps: [(time: Double, value: Value)]

    init(_ value: Value) {
        self.steps = [(-.greatestFiniteMagnitude, value)]
    }

    func value(at t: Double) -> Value {
        return (self.steps.last(where: { $0.time <= t }) ?? self.steps[0]).value
    }

    mutating func set(_ value: Value, at t: Double) {
        self.steps.removeAll(where: { $0.time >= t })
        self.steps.append((t, value))
    }

    /// A change is still to come after `t`.
    func changes(after t: Double) -> Bool {
        return self.steps.contains(where: { $0.time > t })
    }

    mutating func prune(before t: Double) {
        guard let index = self.steps.lastIndex(where: { $0.time <= t }), index > 0 else {
            return
        }
        self.steps.removeFirst(index)
    }
}

// MARK: - Animator

public enum DualRoundVideoTransitionKind: Equatable {
    /// The droplet oozes out from behind the main circle's edge, snaps off, then blooms into the PiP on top.
    case emerge
    /// PiP shrinks into the corner, then is swallowed back behind the main circle's edge.
    case tuck
    /// Both circles trade places in one synchronized motion, orbiting around each other.
    case swap
    /// Single-camera switch: the circle turns over like a flexible sticker.
    case flip
    /// Retarget that keeps the current stacking (e.g. reversing an unfinished transition).
    case direct
}

public struct DualRoundVideoTransition {
    public let kind: DualRoundVideoTransitionKind
    /// Delay from the call until the transition starts (it may wait for a running flip / swap).
    public let startDelay: Double
    /// Delay from the call until the circles change layers (the "pop" moment), if they do.
    public let layerChangeDelay: Double?
}

/// Physics of the two circles. Thread-safe; evaluated by the UI at display-link timestamps and by the
/// compositor at sample buffer timestamps (both on the host clock, same as `CACurrentMediaTime()`).
///
/// Rules: the main circle never moves when the PiP comes or goes; the PiP rests in front, a hidden camera
/// rests behind; layers change only while the circles don't touch (the corner pocket, the middle of the swap
/// orbit) or exactly coincide (the sticker flip) — so they never visibly pass through each other.
public final class DualRoundVideoLayoutAnimator {
    private struct ItemTracks {
        var inset: SpringTrack
        var scale: SpringTrack
        var stretch: SpringTrack
        var alpha: StepTrack<CGFloat>
        var z: StepTrack<Int>

        init(_ placement: DualRoundVideoPlacement, alpha: CGFloat, zIndex: Int) {
            self.inset = SpringTrack(placement.inset)
            self.scale = SpringTrack(placement.scale)
            self.stretch = SpringTrack(0.0)
            self.alpha = StepTrack(alpha)
            self.z = StepTrack(zIndex)
        }

        mutating func animate(to placement: DualRoundVideoPlacement, inset: DualRoundVideoSpring, scale: DualRoundVideoSpring, at t: Double) {
            self.inset.animate(to: placement.inset, spring: inset, at: t)
            self.scale.animate(to: placement.scale, spring: scale, at: t)
        }

        mutating func set(_ placement: DualRoundVideoPlacement, alpha: CGFloat, zIndex: Int, at t: Double) {
            self.inset.set(placement.inset, at: t)
            self.scale.set(placement.scale, at: t)
            self.alpha.set(alpha, at: t)
            self.z.set(zIndex, at: t)
        }

        func stretch(at t: Double) -> CGFloat {
            return max(-0.2, min(0.2, self.stretch.value(at: t)))
        }

        func layout(at t: Double) -> DualRoundVideoItemLayout {
            let scale = max(0.0, min(1.0, self.scale.value(at: t)))
            let inset = max(0.0, min(1.0 - scale, self.inset.value(at: t)))
            return DualRoundVideoItemLayout(
                center: DualRoundVideoPlacement.center(inset: inset, scale: scale),
                scale: scale,
                alpha: self.alpha.value(at: t),
                zIndex: self.z.value(at: t),
                stretch: self.stretch(at: t)
            )
        }

        var settleTime: Double {
            return max(self.inset.settleTime, self.scale.settleTime, self.stretch.settleTime)
        }

        mutating func prune(before t: Double) {
            self.inset.prune(before: t)
            self.scale.prune(before: t)
            self.stretch.prune(before: t)
            self.alpha.prune(before: t)
            self.z.prune(before: t)
        }
    }

    /// One rigid disc with two faces: `oldFace` at θ = 0, `newFace` at θ = π. Steerable mid-turn.
    private struct Flip {
        let start: Double
        var end: Double
        var theta: SpringTrack
        let oldFace: DualCameraPosition
        let newFace: DualCameraPosition
        /// Unit vector (y down) the leading edge points to.
        let direction: CGPoint
        /// Where it is turning to (π: the new face up, 0: back to the old one).
        var heading: Double = .pi
    }

    /// Timings of the fixed-duration eases (they end exactly on time, then the jelly adds the inertia).
    /// The flip runs its progress at a constant speed: every point of the sheet eases in and out on its own,
    /// so the sticker starts and lies down softly without any slow tail.
    public static let flipDuration: Double = 0.36
    /// A released or steered flip aims a little past its end and finishes as it gets there — still moving, so
    /// no time is spent creeping in (the sheet itself is already at rest by then).
    private static let flipOvershoot: Double = 0.16
    private static let crossDuration: Double = 0.38

    /// Synchronized swap: one shared progress p (0 → 1) drives both circles along mirrored arcs around the
    /// frame's center. The PiP swings out past the bottom right while growing into the main circle; the main
    /// circle shrinks past the top left into the corner. Halfway they are equally small and apart, and change
    /// layers there; until then the smaller one is in front. Steerable (p can head back to 0).
    private struct Cross {
        let start: Double
        var end: Double
        var progress: SpringTrack
        let grower: DualCameraPosition
        let shrinker: DualCameraPosition
        let growerFrom: DualRoundVideoItemLayout
        let shrinkerFrom: DualRoundVideoItemLayout
        var crossing: CGFloat

        static let midScale: CGFloat = 0.46
        static let swing: CGFloat = 0.26

        func grower(_ p: CGFloat) -> (center: CGPoint, scale: CGFloat) {
            return Self.orbit(from: self.growerFrom, to: CGPoint(x: 0.5, y: 0.5), toScale: 1.0, side: 1.0, p: p)
        }

        func shrinker(_ p: CGFloat) -> (center: CGPoint, scale: CGFloat) {
            return Self.orbit(from: self.shrinkerFrom, to: DualRoundVideoLayout.pipCenter, toScale: DualRoundVideoLayout.pipScale, side: -1.0, p: p)
        }

        /// Quadratic arc through the swing point (unclamped p: the spring's overshoot shows as inertia),
        /// kept inside the canvas — not the circle's square: the arc bows a hair out of that (at most 0.023 of its
        /// side, well within the canvas's margin), and held at its walls every swap would kink as it slid along them.
        static func orbit(from: DualRoundVideoItemLayout, to: CGPoint, toScale: CGFloat, side: CGFloat, p: CGFloat) -> (center: CGPoint, scale: CGFloat) {
            let mid = CGPoint(x: 0.5 + 0.7071 * side * self.swing, y: 0.5 + 0.7071 * side * self.swing)
            let control = CGPoint(x: 2.0 * mid.x - (from.center.x + to.x) / 2.0, y: 2.0 * mid.y - (from.center.y + to.y) / 2.0)
            let scaleControl = 2.0 * self.midScale - (from.scale + toScale) / 2.0
            let a = (1.0 - p) * (1.0 - p)
            let b = 2.0 * p * (1.0 - p)
            let c = p * p
            let scale = max(0.05, min(1.0, a * from.scale + b * scaleControl + c * toScale))
            let r = scale / 2.0
            let x = a * from.center.x + b * control.x + c * to.x
            let y = a * from.center.y + b * control.y + c * to.y
            let room = DualRoundVideoLayout.canvasInset
            return (CGPoint(x: min(max(x, r - room), 1.0 + room - r), y: min(max(y, r - room), 1.0 + room - r)), scale)
        }
    }

    private let lock = NSLock()
    private var state: DualRoundVideoState
    private var items: [DualCameraPosition: ItemTracks] = [:]
    private var flips: [Flip] = []
    private var crosses: [Cross] = []
    private var endTime: Double = 0.0
    /// The PiP's corner: the layout (described for the top-right one) mirrored by these factors — ±1 at rest,
    /// anything in between while the finger drags the PiP or it snaps into a corner.
    private var mirrorX = SpringTrack(1.0)
    private var mirrorY = SpringTrack(1.0)
    private var corner: DualRoundVideoCorner = .topRight
    private var isDraggingPip = false
    /// What was animating when the drag began (the drag keeps the preview drawing meanwhile).
    private var endTimeBeforeDrag: Double = 0.0
    /// The big circle's outline (see `DualRoundVideoShapeMorph`).
    private var shapeMorph = DualRoundVideoShapeMorph()
    /// The ones before it, as long as the file may still ask for them: it renders each frame a frame or two after it
    /// was taken, and a frame taken just before a new pick has the outline of its own moment — not the one the new
    /// morph sets off from, held still (a stutter in the file whenever a shape was picked while the last still moved).
    private var earlierMorphs: [DualRoundVideoShapeMorph] = []
    /// When the finger last moved the PiP: the drag goes from one touch to the next in straight lines.
    private var lastPipDrag: Double = 0.0
    private var _inputObserver: ((DualRoundVideoLayoutInput, Double) -> Void)?

    /// Told every input that took effect, with the time it was applied at, so that the layout can be replayed
    /// (`DualRoundVideoLayoutReplay`): called with the animator's lock held, so it must not call back into it.
    public var inputObserver: ((DualRoundVideoLayoutInput, Double) -> Void)? {
        get {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self._inputObserver
        }
        set {
            self.lock.lock()
            defer { self.lock.unlock() }
            self._inputObserver = newValue
        }
    }

    public init(state: DualRoundVideoState) {
        self.state = state
        for camera in DualCameraPosition.allCases {
            if camera == state.mainCamera {
                self.items[camera] = ItemTracks(.main, alpha: 1.0, zIndex: 0)
            } else if state.isDualEnabled {
                self.items[camera] = ItemTracks(.pip, alpha: 1.0, zIndex: 1)
            } else {
                self.items[camera] = ItemTracks(.hidden, alpha: 0.0, zIndex: -1)
            }
        }
    }

    // MARK: Evaluation

    public func layout(at time: Double) -> DualRoundVideoLayout {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.unsafeLayout(at: time)
    }

    public func isAnimating(at time: Double) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return time < self.endTime
    }

    private func unsafeLayout(at t: Double) -> DualRoundVideoLayout {
        var back = self.items[.back]!.layout(at: t)
        var front = self.items[.front]!.layout(at: t)

        let biggest = back.scale >= front.scale ? back : front
        var ring = biggest
        ring.alpha = 1.0
        var stickerFlip: DualRoundVideoStickerFlip?

        if let cross = self.crosses.last(where: { $0.start <= t && t < $0.end }) {
            let p = cross.progress.value(at: t)
            let g = cross.grower(p)
            let s = cross.shrinker(p)
            let growerOnTop = p < cross.crossing
            let growerItem = DualRoundVideoItemLayout(
                center: g.center,
                scale: g.scale,
                alpha: 1.0,
                zIndex: growerOnTop ? 1 : 0,
                stretch: self.items[cross.grower]!.stretch(at: t)
            )
            let shrinkerItem = DualRoundVideoItemLayout(
                center: s.center,
                scale: s.scale,
                alpha: 1.0,
                zIndex: growerOnTop ? 0 : 1,
                stretch: self.items[cross.shrinker]!.stretch(at: t)
            )
            if cross.grower == .back {
                back = growerItem
                front = shrinkerItem
            } else {
                front = growerItem
                back = shrinkerItem
            }
            // The ring stays on the big circle: it fades out on the shrinking one and in on the growing one.
            ring = growerOnTop ? shrinkerItem : growerItem
            ring.alpha = growerOnTop ? 1.0 - smoothstep(cross.crossing - 0.3, cross.crossing - 0.06, p) : smoothstep(cross.crossing + 0.06, cross.crossing + 0.3, p)
        }

        if let flip = self.flips.last(where: { $0.start <= t && t < $0.end }) {
            // Both faces in the main slot; the compositor turns the sticker over. In the model the face the flip
            // is heading to is already the main one, so nothing changes layers when it ends.
            let headingToNew = flip.heading > .pi / 2.0
            var oldItem = DualRoundVideoLayout.mainItem
            var newItem = DualRoundVideoLayout.mainItem
            oldItem.zIndex = headingToNew ? -1 : 0
            newItem.zIndex = headingToNew ? 0 : -1
            if flip.oldFace == .back {
                back = oldItem
                front = newItem
            } else {
                front = oldItem
                back = newItem
            }
            stickerFlip = DualRoundVideoStickerFlip(oldFace: flip.oldFace, newFace: flip.newFace, progress: flip.theta.value(at: t) / .pi, direction: flip.direction)
            ring = DualRoundVideoLayout.mainItem
        }
        // Into the PiP's corner (past a corner — a drag beyond it, a bounce — it gives way less and less, so it
        // never leaves the frame).
        let mx = Self.rubberBand(self.mirrorX.value(at: t))
        let my = Self.rubberBand(self.mirrorY.value(at: t))
        if mx != 1.0 || my != 1.0 {
            back = Self.mirrored(back, mx, my)
            front = Self.mirrored(front, mx, my)
            ring = Self.mirrored(ring, mx, my)
        }
        var layout = DualRoundVideoLayout(back: back, front: front, ring: ring, stickerFlip: stickerFlip)
        layout.shape = self.shapeProfile(at: t)
        return layout
    }

    /// An item of the top-right layout, mirrored around the frame's centre (the jelly's diagonal turns along).
    private static func mirrored(_ item: DualRoundVideoItemLayout, _ mx: CGFloat, _ my: CGFloat) -> DualRoundVideoItemLayout {
        var item = item
        item.center = CGPoint(x: 0.5 + (item.center.x - 0.5) * mx, y: 0.5 + (item.center.y - 0.5) * my)
        item.stretch *= max(-1.0, min(1.0, mx * my))
        return item
    }

    // MARK: PiP corners (drag and snap)

    /// The corner the PiP sits in (or is snapping to).
    public var pipCorner: DualRoundVideoCorner {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.corner
    }

    /// Whether the finger holds the PiP: a drag begun and not yet let go of (or ended by a transition or a reset).
    var isHoldingPip: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.isDraggingPip
    }

    /// The finger takes the PiP: dual is on, the PiP is already in front (not still coming out from behind the
    /// big circle or going back) and no swap is running. Returns where its centre is (square coordinates,
    /// y down), or nil if it can't be dragged now.
    public func beginPipDrag(at now: Double = CACurrentMediaTime()) -> CGPoint? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.state.isDualEnabled, !self.crosses.contains(where: { now < $0.end }), !self.flips.contains(where: { now < $0.end }),
              let pipTracks = self.items[self.state.mainCamera.other], let mainTracks = self.items[self.state.mainCamera],
              pipTracks.z.value(at: now) > mainTracks.z.value(at: now), !pipTracks.z.changes(after: now), !mainTracks.z.changes(after: now) else {
            return nil
        }
        let mx = self.mirrorX.value(at: now)
        let my = self.mirrorY.value(at: now)
        self.mirrorX.set(mx, at: now)
        self.mirrorY.set(my, at: now)
        self.lastPipDrag = now
        self.isDraggingPip = true
        self.endTimeBeforeDrag = self.endTime
        self.endTime = max(self.endTime, now + 60.0)
        self._inputObserver?(.beginPipDrag, now)
        let pip = DualRoundVideoLayout.pipCenter
        return CGPoint(x: 0.5 + (pip.x - 0.5) * Self.rubberBand(mx), y: 0.5 + (pip.y - 0.5) * Self.rubberBand(my))
    }

    /// The PiP's centre follows the finger to `center` (square coordinates, y down); past a corner it gives
    /// way less and less, like a rubber band.
    public func updatePipDrag(center: CGPoint, at now: Double = CACurrentMediaTime()) {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.isDraggingPip else {
            return
        }
        let pip = DualRoundVideoLayout.pipCenter
        // (Reaching each touch as the next is due: one touch behind, on a continuous line the cameras' frames sample
        // smoothly.)
        let interval = min(max(now - self.lastPipDrag, 1.0 / 240.0), 1.0 / 20.0)
        self.lastPipDrag = now
        self.mirrorX.linear(to: (center.x - 0.5) / (pip.x - 0.5), duration: interval, at: now)
        self.mirrorY.linear(to: (center.y - 0.5) / (pip.y - 0.5), duration: interval, at: now)
        // A drag sets a value per touch; history the writer still needs is kept.
        self.mirrorX.prune(before: now - 1.5)
        self.mirrorY.prune(before: now - 1.5)
        self._inputObserver?(.updatePipDrag(center: center), now)
    }

    /// Lets go: the PiP is drawn into the corner it is thrown towards (`velocity`: square sides per second,
    /// y down), keeping its momentum. Returns that corner.
    @discardableResult
    public func endPipDrag(velocity: CGPoint, at now: Double = CACurrentMediaTime()) -> DualRoundVideoCorner {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.isDraggingPip else {
            return self.corner
        }
        self.isDraggingPip = false
        let pip = DualRoundVideoLayout.pipCenter
        let mx = Self.rubberBand(self.mirrorX.value(at: now))
        let my = Self.rubberBand(self.mirrorY.value(at: now))
        let center = CGPoint(x: 0.5 + (pip.x - 0.5) * mx, y: 0.5 + (pip.y - 0.5) * my)
        // Where the throw would carry it.
        let projected = CGPoint(x: center.x + velocity.x * 0.18, y: center.y + velocity.y * 0.18)
        let corner = DualRoundVideoCorner.nearest(to: projected)
        self.snapPip(into: corner, velocity: velocity, at: now)
        self.endTime = max(self.endTimeBeforeDrag, self.shapeMorph.end, self.mirrorX.settleTime, self.mirrorY.settleTime, now)
        self._inputObserver?(.endPipDrag(velocity: velocity), now)
        return corner
    }

    /// The PiP springs into `corner` with `velocity` (square sides per second, y down) in place of the speed it has.
    /// The lock is held.
    private func snapPip(into corner: DualRoundVideoCorner, velocity: CGPoint, at now: Double) {
        let pip = DualRoundVideoLayout.pipCenter
        self.corner = corner
        let vx = max(-16.0, min(16.0, Double(velocity.x / (pip.x - 0.5))))
        let vy = max(-16.0, min(16.0, Double(velocity.y / (pip.y - 0.5))))
        // (The throw's speed in place of the line's toward the last touch, not on top of it.)
        let boostX = vx - self.mirrorX.sample(at: now).velocity
        let boostY = vy - self.mirrorY.sample(at: now).velocity
        self.mirrorX.animate(to: corner.mirror.x, spring: .pipSnap, at: now, velocityBoost: boostX == 0.0 ? 1e-9 : boostX)
        self.mirrorY.animate(to: corner.mirror.y, spring: .pipSnap, at: now, velocityBoost: boostY == 0.0 ? 1e-9 : boostY)
    }

    /// The PiP settles into `corner` as a received message says (its PipCorner): a drag held is let go of with
    /// `velocity` (as `endPipDrag`, the corner given instead of chosen from the throw); with none held, it moves
    /// there from rest (`animated`) or is put there.
    public func settlePip(corner: DualRoundVideoCorner, velocity: CGPoint, animated: Bool, at now: Double = CACurrentMediaTime()) {
        self.lock.lock()
        defer { self.lock.unlock() }
        let wasHeld = self.isDraggingPip
        self.isDraggingPip = false
        let endTime = wasHeld ? self.endTimeBeforeDrag : self.endTime
        if animated {
            self.snapPip(into: corner, velocity: velocity, at: now)
            self.endTime = max(endTime, self.shapeMorph.end, self.mirrorX.settleTime, self.mirrorY.settleTime, now)
        } else {
            self.corner = corner
            self.mirrorX.set(corner.mirror.x, at: now)
            self.mirrorY.set(corner.mirror.y, at: now)
            self.endTime = max(endTime, self.shapeMorph.end, now)
        }
        self._inputObserver?(.settlePip(corner: corner, velocity: velocity, animated: animated), now)
    }

    /// A PiP still held by the finger is let go of where it is; one still snapping into its corner gets there
    /// quickly (at most 0.14 s) — so whatever transition starts then changes layers only where the circles are
    /// apart, exactly as from rest. Returns when that transition can start.
    private func pipCornerSettled(from now: Double, animated: Bool) -> Double {
        let pip = DualRoundVideoLayout.pipCenter
        let wasHeld = self.isDraggingPip
        if self.isDraggingPip {
            self.isDraggingPip = false
            let mx = Self.rubberBand(self.mirrorX.value(at: now))
            let my = Self.rubberBand(self.mirrorY.value(at: now))
            self.corner = .nearest(to: CGPoint(x: 0.5 + (pip.x - 0.5) * mx, y: 0.5 + (pip.y - 0.5) * my))
            self.endTime = max(self.endTimeBeforeDrag, self.shapeMorph.end, now)
        }
        let target = self.corner.mirror
        let x = self.mirrorX.sample(at: now)
        let y = self.mirrorY.sample(at: now)
        if abs(x.value - Double(target.x)) < 1e-4, abs(y.value - Double(target.y)) < 1e-4, abs(x.velocity) < 1e-3, abs(y.velocity) < 1e-3 {
            return now
        }
        guard animated else {
            self.mirrorX.set(target.x, at: now)
            self.mirrorY.set(target.y, at: now)
            return now
        }
        let duration = wasHeld ? 0.14 : min(0.14, max(0.06, max(self.mirrorX.settleTime, self.mirrorY.settleTime) - now))
        self.mirrorX.ease(to: target.x, duration: duration, at: now)
        self.mirrorY.ease(to: target.y, duration: duration, at: now)
        return now + duration
    }

    /// How much further than a corner the PiP can be pulled (in mirror units, the corner at 1).
    private static let rubberBandGive: CGFloat = 0.14

    /// Past ±1 (a corner) the PiP follows the finger less and less, at most a little further.
    private static func rubberBand(_ value: CGFloat) -> CGFloat {
        let limit: CGFloat = 1.0
        let excess = abs(value) - limit
        guard excess > 0.0 else {
            return value
        }
        // (As fast as the finger at the corner, slower and slower past it: no lurch as it crosses the corner.)
        let give = Self.rubberBandGive
        let eased = give * excess / (excess + give)
        return (limit + eased) * (value < 0.0 ? -1.0 : 1.0)
    }

    /// `rubberBand`'s inverse; a value at or past the band's reach is taken as just inside it.
    private static func unbanded(_ value: CGFloat) -> CGFloat {
        let limit: CGFloat = 1.0
        let give = Self.rubberBandGive
        let eased = min(abs(value) - limit, give * 0.999)
        guard eased > 0.0 else {
            return value
        }
        let excess = give * eased / (give - eased)
        return (limit + excess) * (value < 0.0 ? -1.0 : 1.0)
    }

    /// Where the PiP's centre is shown (square coordinates, y down) while the finger drags it to `dragTarget`: past a
    /// corner the rubber band holds it back. The display metadata's PipMoves are these.
    public static func shownPipCenter(dragTarget: CGPoint) -> CGPoint {
        let pip = DualRoundVideoLayout.pipCenter
        let mx = Self.rubberBand((dragTarget.x - 0.5) / (pip.x - 0.5))
        let my = Self.rubberBand((dragTarget.y - 0.5) / (pip.y - 0.5))
        return CGPoint(x: 0.5 + (pip.x - 0.5) * mx, y: 0.5 + (pip.y - 0.5) * my)
    }

    /// The drag target that shows the PiP's centre at `shownPipCenter`: `shownPipCenter(dragTarget:)`'s inverse, for a
    /// PipMove read back into a drag.
    public static func dragTarget(shownPipCenter: CGPoint) -> CGPoint {
        let pip = DualRoundVideoLayout.pipCenter
        let mx = Self.unbanded((shownPipCenter.x - 0.5) / (pip.x - 0.5))
        let my = Self.unbanded((shownPipCenter.y - 0.5) / (pip.y - 0.5))
        return CGPoint(x: 0.5 + (pip.x - 0.5) * mx, y: 0.5 + (pip.y - 0.5) * my)
    }

    private func shapeProfile(at t: Double) -> DualRoundVideoShapeProfile {
        return self.morph(at: t).profile(at: t)
    }

    /// The morph that was under way at `t`.
    private func morph(at t: Double) -> DualRoundVideoShapeMorph {
        guard t < self.shapeMorph.start, !self.earlierMorphs.isEmpty else {
            return self.shapeMorph
        }
        return self.earlierMorphs.last(where: { $0.start <= t }) ?? self.earlierMorphs[0]
    }

    /// The big circle's outline at `time`, and whether it is still morphing then.
    ///
    /// A time before the latest pick's morph has ended counts as moving, even one before the pick itself: a display
    /// link's target time can be a frame earlier than the pick's `CACurrentMediaTime()`, and the outline there is the
    /// last one's, at rest. Whoever stops following the shape once it rests (the recording bar under the circle) would
    /// then stop with the old shape and never see the new one.
    public func shape(at time: Double) -> (profile: DualRoundVideoShapeProfile, isMoving: Bool) {
        self.lock.lock()
        defer { self.lock.unlock() }
        let morph = self.morph(at: time)
        return (morph.profile(at: time), time < self.shapeMorph.end)
    }

    /// Morphs the big circle into `shape` from the outline it has right now, carrying on its motion (inertia),
    /// a little past the shape and back.
    /// `animated` false: the message simply starts in `shape` (the last one picked).
    public func setShape(_ shape: DualRoundVideoShape, animated: Bool = true, at now: Double = CACurrentMediaTime()) {
        self.lock.lock()
        defer { self.lock.unlock() }
        defer { self._inputObserver?(.setShape(shape, animated: animated), now) }
        guard animated else {
            self.shapeMorph.rest(on: shape)
            self.earlierMorphs = []
            return
        }
        self.earlierMorphs.append(self.shapeMorph)
        // (Only as far back as the file can still ask for: a morph is needed until the one after it is a second old.)
        while self.earlierMorphs.count > 1, self.earlierMorphs[1].start < now - 1.0 {
            self.earlierMorphs.removeFirst()
        }
        self.shapeMorph.retarget(to: shape, at: now)
        self.endTime = max(self.endTime, self.shapeMorph.end)
    }

    // MARK: Replay

    /// The state the circles are in or heading to.
    public var currentState: DualRoundVideoState {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.state
    }

    /// The shape the big circle is or is morphing into.
    public var currentShape: DualRoundVideoShape {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.shapeMorph.target
    }

    /// Everything at rest from `now` on: the circles in `state`'s placements, the PiP in `corner`, the big circle
    /// in `shape`. A recording continued after a stop starts its new part so, in the file and in its replay alike:
    /// the file joins the parts with no time between them, so a motion that ran on during the pause would jump.
    public func reset(to state: DualRoundVideoState, shape: DualRoundVideoShape, corner: DualRoundVideoCorner, at now: Double) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.state = state
        self.flips.removeAll(where: { $0.end > now })
        self.crosses.removeAll(where: { $0.end > now })
        for camera in DualCameraPosition.allCases {
            if camera == state.mainCamera {
                self.items[camera]!.set(.main, alpha: 1.0, zIndex: 0, at: now)
            } else if state.isDualEnabled {
                self.items[camera]!.set(.pip, alpha: 1.0, zIndex: 1, at: now)
            } else {
                self.items[camera]!.set(.hidden, alpha: 0.0, zIndex: -1, at: now)
            }
            self.items[camera]!.stretch.set(0.0, at: now)
        }
        self.corner = corner
        self.isDraggingPip = false
        self.mirrorX.set(corner.mirror.x, at: now)
        self.mirrorY.set(corner.mirror.y, at: now)
        self.shapeMorph.rest(on: shape)
        self.earlierMorphs = []
        self.lastPipDrag = now
        self.endTimeBeforeDrag = now
        self.endTime = now
        self._inputObserver?(.reset(state, shape: shape, corner: corner), now)
    }

    /// Applies a logged input at its time, as the call that logged it did.
    public func apply(_ input: DualRoundVideoLayoutInput, at time: Double) {
        switch input {
        case let .setState(state, animated, flipDirection):
            _ = self.setState(state, animated: animated, flipDirection: flipDirection, at: time)
        case let .setShape(shape, animated):
            self.setShape(shape, animated: animated, at: time)
        case .beginPipDrag:
            _ = self.beginPipDrag(at: time)
        case let .updatePipDrag(center):
            self.updatePipDrag(center: center, at: time)
        case let .endPipDrag(velocity):
            self.endPipDrag(velocity: velocity, at: time)
        case let .reset(state, shape, corner):
            self.reset(to: state, shape: shape, corner: corner, at: time)
        case let .settlePip(corner, velocity, animated):
            self.settlePip(corner: corner, velocity: velocity, animated: animated, at: time)
        }
    }

    // MARK: Transitions

    /// Starts the transition to `state` from wherever the circles are right now (keeping their velocity).
    @discardableResult
    /// `flipDirection`: a single camera switched by a swipe turns over that way — the unit vector (y down) its
    /// leading edge points to, the edge opposite to the swipe, so the sticker turns over towards the finger.
    public func setState(_ state: DualRoundVideoState, animated: Bool, flipDirection: CGPoint? = nil, at requestedTime: Double = CACurrentMediaTime()) -> DualRoundVideoTransition? {
        self.lock.lock()
        defer { self.lock.unlock() }

        let previous = self.state
        self.state = state
        guard previous != state else {
            return nil
        }
        defer { self._inputObserver?(.setState(state, animated: animated, flipDirection: flipDirection), requestedTime) }
        // A PiP still on its way into a corner gets there first, so the transition starts from rest there.
        let now = self.pipCornerSettled(from: requestedTime, animated: animated)
        self.prune(before: now - 1.5)

        guard animated else {
            self.flips.removeAll(where: { $0.end > now })
            self.crosses.removeAll(where: { $0.end > now })
            self.items[state.mainCamera]!.set(.main, alpha: 1.0, zIndex: 0, at: now)
            self.items[state.mainCamera.other]!.set(state.isDualEnabled ? .pip : .hidden, alpha: state.isDualEnabled ? 1.0 : 0.0, zIndex: state.isDualEnabled ? 1 : -1, at: now)
            self.endTime = now
            return nil
        }

        // A flip or a swap is running (or about to): steer it instead of stacking another one on top.
        if let index = self.flips.lastIndex(where: { now < $0.end }) {
            return self.steerFlip(at: index, to: state, now: now)
        }
        if let index = self.crosses.lastIndex(where: { now < $0.end }) {
            return self.steerCross(at: index, to: state, now: now)
        }

        if !previous.isDualEnabled && !state.isDualEnabled && previous.mainCamera != state.mainCamera {
            // Switching the single camera is always the coin flip — it starts as soon as the other
            // circle is fully tucked behind the main one (immediately when nothing is moving).
            let flipStart = self.coverTime(hidden: state.mainCamera, front: previous.mainCamera, from: now)
            return self.startFlip(from: previous.mainCamera, to: state.mainCamera, direction: flipDirection, at: flipStart, now: now)
        }
        if previous.isDualEnabled && state.isDualEnabled && previous.mainCamera != state.mainCamera {
            let grower = state.mainCamera
            let g = self.items[grower]!.layout(at: now)
            let o = self.items[grower.other]!.layout(at: now)
            // The merge-swap keeps "the smaller circle is in front" all the way, so it can only start from
            // that stacking. Otherwise (an interrupted transition) the usual corner-pocket route is taken.
            let smallerIsInFront = (g.scale <= o.scale) == (g.zIndex > o.zIndex)
            if !smallerIsInFront {
                return self.plan(to: state, from: previous, at: now, now: now)
            }
            return self.startCross(grower: grower, at: now, now: now)
        }
        return self.plan(to: state, from: previous, at: now, now: now)
    }

    /// Emerge / tuck / direct: the main circle stays, the other one moves (via the corner pocket when it changes layers).
    private func plan(to state: DualRoundVideoState, from previous: DualRoundVideoState, at start: Double, now: Double) -> DualRoundVideoTransition {
        let main = state.mainCamera
        let other = main.other
        let otherTarget: DualRoundVideoPlacement = state.isDualEnabled ? .pip : .hidden
        let otherIsAbove = self.items[other]!.z.value(at: start) > self.items[main]!.z.value(at: start)
        let otherShouldBeAbove = state.isDualEnabled
        let otherInsetSpring: DualRoundVideoSpring = state.isDualEnabled ? .slide : .tuckIn
        let otherScaleSpring: DualRoundVideoSpring = state.isDualEnabled ? .inflate : .slide

        self.items[main]!.alpha.set(1.0, at: start)
        self.items[other]!.alpha.set(1.0, at: start)
        self.items[main]!.animate(to: .main, inset: .slide, scale: .grow, at: start)
        // Kicks planned for a transition that is being replaced must not fire later.
        self.items[main]!.stretch.cancelScheduled(after: start)
        self.items[other]!.stretch.cancelScheduled(after: start)

        // If the other circle is the bigger one right now (an interrupted transition), it waits until the new
        // main circle has grown to ~85% of the slot, so the slot never looks empty.
        let otherNow = self.items[other]!.layout(at: start)
        let otherDominates = otherNow.alpha > 0.01 && otherNow.scale > self.items[main]!.layout(at: start).scale + 0.05
        var otherStart = start
        if otherDominates {
            while otherStart < start + 0.2 && self.items[main]!.layout(at: otherStart).scale < 0.85 {
                otherStart += 1.0 / 240.0
            }
        }

        let kind: DualRoundVideoTransitionKind
        var layerChangeTime: Double?
        if otherIsAbove == otherShouldBeAbove {
            // Same stacking: fly straight to the target with the current momentum.
            kind = .direct
            self.items[main]!.z.set(0, at: start)
            self.items[other]!.z.set(otherShouldBeAbove ? 1 : -1, at: start)
            self.items[other]!.animate(to: otherTarget, inset: otherInsetSpring, scale: otherDominates ? .slide : otherScaleSpring, at: otherStart)
        } else {
            kind = state.isDualEnabled ? .emerge : .tuck
            // Through the corner pocket, where the circles are apart and can change layers.
            self.items[other]!.animate(to: .pocket, inset: .slide, scale: .slide, at: otherStart)
            let separation = self.separationTime(main: main, other: other, from: start)
            layerChangeTime = separation
            self.items[main]!.z.set(0, at: separation)
            self.items[other]!.z.set(otherShouldBeAbove ? 1 : -1, at: separation)
            self.items[other]!.animate(to: otherTarget, inset: otherInsetSpring, scale: otherScaleSpring, at: separation)
            if kind == .emerge {
                // Inertia: the droplet blooms out of the corner with a soft squash.
                self.items[other]!.stretch.kick(-1.2, spring: .jelly, at: separation)
            }
        }

        let end = max(start, self.items[main]!.settleTime, self.items[other]!.settleTime)
        if !state.isDualEnabled {
            // Back behind the main circle (fully covered there): stop drawing it.
            self.items[other]!.alpha.set(0.0, at: end)
        }
        self.endTime = max(self.endTime, end)
        return DualRoundVideoTransition(kind: kind, startDelay: start - now, layerChangeDelay: layerChangeTime.map { $0 - now })
    }

    private func startCross(grower: DualCameraPosition, at start: Double, now: Double) -> DualRoundVideoTransition {
        let shrinker = grower.other
        var progress = SpringTrack(0.0)
        progress.ease(to: 1.0, duration: Self.crossDuration, at: start, velocity: 1.2 / Self.crossDuration)
        var cross = Cross(
            start: start,
            end: progress.settleTime,
            progress: progress,
            grower: grower,
            shrinker: shrinker,
            growerFrom: self.items[grower]!.layout(at: start),
            shrinkerFrom: self.items[shrinker]!.layout(at: start),
            crossing: 0.5
        )
        cross.crossing = Self.crossingPoint(cross)
        // After the swap the tracks simply hold the final placements.
        self.items[grower]!.set(.main, alpha: 1.0, zIndex: 0, at: start)
        self.items[shrinker]!.set(.pip, alpha: 1.0, zIndex: 1, at: start)
        // Inertia, the same for both circles: a little stretch as they launch, a squash as they land.
        let landing = Self.progressTime(cross, from: start, until: { $0 >= 0.94 })
        for camera in [grower, shrinker] {
            self.items[camera]!.stretch.cancelScheduled(after: start)
            self.items[camera]!.stretch.kick(0.6, spring: .jelly, at: start)
            self.items[camera]!.stretch.kick(-1.0, spring: .jelly, at: landing)
        }
        self.crosses.append(cross)
        self.endTime = max(cross.end, self.items[grower]!.stretch.settleTime, self.items[shrinker]!.stretch.settleTime)
        let crossing = cross.crossing
        let crossingTime = Self.progressTime(cross, from: start, until: { $0 >= crossing })
        return DualRoundVideoTransition(kind: .swap, startDelay: start - now, layerChangeDelay: crossingTime - now)
    }

    /// A request during a swap: run the shared progress (with its momentum) towards the requested main
    /// camera; anything else (switching dual off) continues right after the circles settle.
    private func steerCross(at index: Int, to state: DualRoundVideoState, now: Double) -> DualRoundVideoTransition {
        var cross = self.crosses[index]
        let t = max(now, cross.start)
        let target: Double = state.mainCamera == cross.grower ? 1.0 : 0.0
        if cross.progress.segments.last?.target != target {
            Self.land(&cross.progress, at: target, from: cross.progress.sample(at: t), now: t, span: 1.0, baseDuration: Self.crossDuration)
        }
        cross.end = max(t, cross.progress.settleTime)
        self.crosses[index] = cross
        // The landing squash moves with the new destination (a stale one would fire mid-flight or at rest).
        let landing = Self.progressTime(cross, from: t, until: { target > 0.5 ? $0 >= 0.94 : $0 <= 0.06 })
        for camera in [cross.grower, cross.shrinker] {
            self.items[camera]!.stretch.cancelScheduled(after: t)
            if landing > t {
                self.items[camera]!.stretch.kick(-1.0, spring: .jelly, at: landing)
            }
        }

        let main = state.mainCamera
        self.items[main]!.set(.main, alpha: 1.0, zIndex: 0, at: cross.start)
        self.items[main.other]!.set(.pip, alpha: 1.0, zIndex: 1, at: cross.start)
        self.endTime = cross.end
        if !state.isDualEnabled {
            return self.plan(to: state, from: DualRoundVideoState(mainCamera: main, isDualEnabled: true), at: cross.end, now: now)
        }
        return DualRoundVideoTransition(kind: .swap, startDelay: max(0.0, t - now), layerChangeDelay: nil)
    }

    private static func crossingPoint(_ cross: Cross) -> CGFloat {
        var p: CGFloat = 0.0
        while p < 1.0 {
            if cross.grower(p).scale >= cross.shrinker(p).scale {
                return p
            }
            p += 0.005
        }
        return 1.0
    }

    /// First moment (from `start`) the swap's progress satisfies `condition`, or its end.
    private static func progressTime(_ cross: Cross, from start: Double, until condition: (CGFloat) -> Bool) -> Double {
        var t = start
        while t < cross.end {
            if condition(cross.progress.value(at: t)) {
                return t
            }
            t += 1.0 / 240.0
        }
        return cross.end
    }

    private func startFlip(from oldMain: DualCameraPosition, to newMain: DualCameraPosition, direction: CGPoint?, at start: Double, now: Double) -> DualRoundVideoTransition {
        var theta = SpringTrack(0.0)
        theta.linear(to: .pi, duration: Self.flipDuration, at: start)
        let end = start + Self.flipDuration
        self.items[newMain]!.set(.main, alpha: 1.0, zIndex: 0, at: start)
        self.items[oldMain]!.set(.hidden, alpha: 0.0, zIndex: -1, at: start)
        var unit = DualRoundVideoStickerFlip.defaultDirection
        if let direction, hypot(direction.x, direction.y) > 0.0001 {
            let length = hypot(direction.x, direction.y)
            unit = CGPoint(x: direction.x / length, y: direction.y / length)
        }
        self.flips.append(Flip(start: start, end: end, theta: theta, oldFace: oldMain, newFace: newMain, direction: unit))
        self.endTime = max(self.endTime, end)
        return DualRoundVideoTransition(kind: .flip, startDelay: start - now, layerChangeDelay: nil)
    }

    /// A request during a flip: turn the disc (with its current momentum) towards the requested camera's
    /// face; if the PiP was requested too, it comes out right after the disc settles.
    private func steerFlip(at index: Int, to state: DualRoundVideoState, now: Double) -> DualRoundVideoTransition {
        var flip = self.flips[index]
        let t = max(now, flip.start)
        let target: Double = state.mainCamera == flip.newFace ? .pi : 0.0
        if flip.heading != target {
            // Turned back (or forth) mid-flight: without a break in its motion.
            flip.heading = target
            flip.end = Self.land(&flip.theta, at: target, from: flip.theta.sample(at: t), now: t, span: .pi, baseDuration: Self.flipDuration, overshoot: Self.flipOvershoot)
        }
        self.flips[index] = flip

        // Whatever was planned after the flip is replaced.
        let main = state.mainCamera
        self.items[main]!.set(.main, alpha: 1.0, zIndex: 0, at: flip.start)
        self.items[main.other]!.set(.hidden, alpha: 0.0, zIndex: -1, at: flip.start)
        self.endTime = flip.end
        if state.isDualEnabled {
            return self.plan(to: state, from: DualRoundVideoState(mainCamera: main, isDualEnabled: false), at: flip.end, now: now)
        }
        return DualRoundVideoTransition(kind: .flip, startDelay: max(0.0, t - now), layerChangeDelay: nil)
    }

    /// Eases `track` to `target` without a break in velocity: momentum towards the target shortens the ease
    /// (a flick lands sooner, never faster than it was thrown), momentum away from it is first braked to a
    /// stop, then the track heads back. `span` is the full travel (π for a flip, 1 for a swap) and
    /// `baseDuration` the time it takes from rest. With `overshoot` (a fraction of the span) it aims past the
    /// target and arrives there still moving. Returns the time it reaches `target`.
    @discardableResult
    private static func land(_ track: inout SpringTrack, at target: Double, from current: (value: Double, velocity: Double), now: Double, span: Double, baseDuration: Double, overshoot: Double = 0.0) -> Double {
        var start = now
        var from = current.value
        var v = current.velocity
        let delta = target - from
        if abs(delta) > 1e-6 * span, v * delta < 0.0 {
            // Moving away: decelerate evenly to rest (a Hermite with ratio 2 is a constant deceleration) —
            // within a short way, and never past either end of the travel.
            let room = v > 0.0 ? span - from : from
            let excursion = max(0.0, min(0.06 * span, room, v * v / (2.0 * 9.0 * span)))
            if excursion > 1e-6 * span {
                let stop = 2.0 * excursion / abs(v)
                let turn = from + (v > 0.0 ? excursion : -excursion)
                track.ease(to: CGFloat(turn), duration: stop, at: start, velocity: v)
                start += stop
                from = turn
            }
            v = 0.0
        }
        let remaining = abs(target - from)
        guard remaining > 1e-6 * span else {
            track.set(CGFloat(target), at: start)
            return start
        }
        let aim = target + (target > from ? 1.0 : -1.0) * overshoot * span
        let travel = abs(aim - from)
        var duration = baseDuration * (0.4 + 0.6 * travel / span)
        let speed = abs(v)
        if speed > 1e-6 * span {
            // Keep the velocity ratio v·T/Δ ≤ 2.4: still easing out, never overshooting the aim.
            duration = min(duration, 2.4 * travel / speed)
        }
        duration = max(duration, 0.1)
        track.ease(to: CGFloat(aim), duration: duration, at: start, velocity: v)
        guard overshoot > 0.0 else {
            return start + duration
        }
        // When it passes the target (the ease is monotonic from here).
        var t = start
        let step = 1.0 / 960.0
        while t < start + duration {
            let value = track.sample(at: t).value
            if (aim > target && value >= target) || (aim < target && value <= target) {
                return t
            }
            t += step
        }
        return start + duration
    }

    /// First moment `hidden` is completely covered by a full-size `front` circle (or not drawn at all).
    private func coverTime(hidden: DualCameraPosition, front: DualCameraPosition, from start: Double, limit: Double? = nil) -> Double {
        var t = start
        let limit = limit ?? max(start, self.endTime)
        while t < limit {
            let back = self.items[hidden]!.layout(at: t)
            let main = self.items[front]!.layout(at: t)
            if back.alpha < 0.01 {
                return t
            }
            let distance = hypot(back.center.x - main.center.x, back.center.y - main.center.y)
            if main.scale > 0.995 && back.zIndex < main.zIndex && distance + back.radius <= main.radius - 0.002 {
                return t
            }
            t += 1.0 / 240.0
        }
        return limit
    }

    /// First moment the two circles are clear of each other.
    private func separationTime(main: DualCameraPosition, other: DualCameraPosition, from start: Double) -> Double {
        var t = start
        var bestTime = start
        var bestGap = -CGFloat.greatestFiniteMagnitude
        while t < start + 1.0 {
            let a = self.items[main]!.layout(at: t)
            let b = self.items[other]!.layout(at: t)
            let gap = hypot(a.center.x - b.center.x, a.center.y - b.center.y) - a.radius - b.radius
            if gap >= DualRoundVideoLayout.separationMargin {
                return t
            }
            if gap > bestGap {
                bestGap = gap
                bestTime = t
            }
            t += 1.0 / 480.0
        }
        return bestTime
    }

    private func prune(before t: Double) {
        for camera in DualCameraPosition.allCases {
            self.items[camera]!.prune(before: t)
        }
        self.mirrorX.prune(before: t)
        self.mirrorY.prune(before: t)
        self.flips.removeAll(where: { $0.end < t })
        self.crosses.removeAll(where: { $0.end < t })
    }
}

// MARK: - Helpers

extension CGFloat {
    /// Wraps a remainder of 2π into [0, 2π).
    var positiveAngle: CGFloat {
        return self < 0.0 ? self + 2.0 * .pi : self
    }
}

@inline(__always) func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
    return a + (b - a) * t
}

@inline(__always) func clamp(_ value: CGFloat) -> CGFloat {
    return max(0.0, min(1.0, value))
}

@inline(__always) func unit(_ value: CGFloat) -> CGFloat {
    return max(-1.0, min(1.0, value))
}

@inline(__always) func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = clamp((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)
}

/// Polynomial smooth maximum: liquid fillets where two curves meet.
@inline(__always) func smoothMax(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat {
    let h = max(k - abs(a - b), 0.0) / k
    return max(a, b) + h * h * k * 0.25
}
