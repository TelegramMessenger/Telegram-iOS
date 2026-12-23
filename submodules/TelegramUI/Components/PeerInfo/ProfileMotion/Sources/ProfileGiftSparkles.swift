import Foundation
import CoreGraphics

/// The gift's symbol repeated in its drop, a snow globe (slice 8a, F §6.5): the stars drift on a slow flow, turn and
/// twinkle; shaken, they swirl up and settle slowly. The prototype's `Gifts/Sparkles.swift`, ported line for line, stepped
/// with the clock's interval. Positions are in drop radii from its middle.
public final class ProfileGiftSparkles {
    public struct Star: Equatable {
        public var position: CGPoint
        var velocity: CGVector
        /// In drop radii.
        var size: Double
        var phase: Double
        var tilt: Double
        var spin: Double
        var rate: Double
        /// In front of the gift, or behind it.
        public var front: Bool
        var weight: Double
        /// Stays in a held drop: half as many stars there, each three times as large.
        public var keep: Bool
    }

    public private(set) var stars: [Star]

    private var lastCenter: CGPoint?
    private var velocity = CGVector.zero
    private var acceleration = CGVector.zero
    /// How stirred the globe is: shaking raises it, it settles by itself.
    public private(set) var stir = 0.0
    /// The stars keep this far from the wall.
    private let wall = 0.78

    public init(count: Int = 16, seed: UInt64 = 7) {
        var rng = seed
        func random() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double(rng >> 11) / Double(UInt64(1) << 53)
        }
        self.stars = (0 ..< count).map { i in
            let angle = random() * 2.0 * .pi
            let r = 0.15 + 0.62 * sqrt(random())
            let big = random() < 0.3
            return Star(
                position: CGPoint(x: cos(angle) * r, y: sin(angle) * r),
                velocity: .zero,
                size: big ? 0.085 + 0.03 * random() : 0.055 + 0.025 * random(),
                phase: random() * 2.0 * .pi,
                tilt: (random() - 0.5) * 0.9,
                spin: (random() - 0.5) * 0.5,
                rate: 0.5 + 0.5 * random(),
                front: i % 3 != 0,
                weight: big ? 1.3 : 0.9,
                keep: i % 2 == 0
            )
        }
    }

    /// `grow`: how large the drop is (which stars are out and how much room each needs); `kick`: a beat stirs the globe.
    public func step(dt rawDt: Double, center: CGPoint, radius: CGFloat, grow: Double = 0.0, kick: Double = 0.0) {
        let dt = min(max(rawDt, 0.0), 1.0 / 30.0)
        defer {
            self.lastCenter = center
        }
        guard dt > 0.0, let lastCenter = self.lastCenter, radius > 1.0 else {
            return
        }

        // The drop's velocity and acceleration, smoothed over frames.
        let raw = CGVector(dx: (center.x - lastCenter.x) / CGFloat(dt), dy: (center.y - lastCenter.y) / CGFloat(dt))
        let previous = self.velocity
        let kv = CGFloat(1.0 - exp(-dt / 0.03))
        self.velocity.dx += (raw.dx - self.velocity.dx) * kv
        self.velocity.dy += (raw.dy - self.velocity.dy) * kv
        let ka = CGFloat(1.0 - exp(-dt / 0.05))
        self.acceleration.dx += ((self.velocity.dx - previous.dx) / CGFloat(dt) - self.acceleration.dx) * ka
        self.acceleration.dy += ((self.velocity.dy - previous.dy) / CGFloat(dt) - self.acceleration.dy) * ka

        // Inertia against the drop's acceleration, in radii.
        let inertia = 0.9 / Double(radius)
        let push = CGVector(dx: -Double(self.acceleration.dx) * inertia, dy: -Double(self.acceleration.dy) * inertia)
        // Shaking stirs the globe; it calms down in about three seconds.
        let shake = Double(hypot(self.acceleration.dx, self.acceleration.dy)) / Double(radius)
        self.stir = min(self.stir + shake * dt * 0.08, 1.0)
        self.stir = max(self.stir, 0.22 * kick)
        self.stir *= exp(-dt / 1.6)

        // The stars keep apart and off the gift in the middle; a held drop has fewer, with more room each.
        let big = min(max(grow, 0.0), 1.0)
        let active = self.stars.indices.filter { self.stars[$0].keep || big < 0.5 }
        let reach = 0.34 + 0.18 * big
        var spread = [CGVector](repeating: .zero, count: self.stars.count)
        for (n, i) in active.enumerated() {
            for j in active[(n + 1)...] {
                let dx = Double(self.stars[i].position.x - self.stars[j].position.x)
                let dy = Double(self.stars[i].position.y - self.stars[j].position.y)
                let d = max(hypot(dx, dy), 0.001)
                guard d < reach else {
                    continue
                }
                let f = (reach - d) / reach * 2.4
                spread[i].dx += CGFloat(dx / d * f)
                spread[i].dy += CGFloat(dy / d * f)
                spread[j].dx -= CGFloat(dx / d * f)
                spread[j].dy -= CGFloat(dy / d * f)
            }
        }

        for i in self.stars.indices {
            var star = self.stars[i]
            let px = Double(star.position.x)
            let py = Double(star.position.y)
            let r = hypot(px, py)
            // At rest a faint flow around, a touch faster at the wall; stirred, a whirl with eddies of each star's own.
            let swirl = 0.08 + 0.9 * self.stir
            var flowX = -py * swirl
            var flowY = px * swirl
            if self.stir > 0.02 {
                let eddy = sin(px * 5.0 + star.phase * 3.0) * cos(py * 4.0 - star.phase)
                flowX += eddy * 1.2 * self.stir
                flowY += cos(px * 4.0 + star.phase) * 1.2 * self.stir
            }
            // Viscosity: at rest a star settles on the flow at once; in the whirl it is freer.
            let drag = 3.0 - 1.8 * self.stir
            var ax = Double(push.dx) * star.weight + (flowX - Double(star.velocity.dx)) * drag
            var ay = Double(push.dy) * star.weight + (flowY - Double(star.velocity.dy)) * drag
            // Snow is heavier than the liquid: it sinks a little while the globe is calm; away from each other and the gift.
            ay += 0.03 * star.weight * (1.0 - self.stir)
            ax += Double(spread[i].dx)
            ay += Double(spread[i].dy)
            let gift = 0.36 + 0.06 * big
            if r < gift, r > 0.001 {
                ax += px / r * (gift - r) * 6.0
                ay += py / r * (gift - r) * 6.0
            }
            // The wall is a soft spring.
            if r > self.wall {
                let over = r - self.wall
                ax -= px / r * over * 90.0
                ay -= py / r * over * 90.0
            }
            star.velocity.dx += CGFloat(ax * dt)
            star.velocity.dy += CGFloat(ay * dt)
            let speed = hypot(star.velocity.dx, star.velocity.dy)
            if speed > 5.0 {
                star.velocity.dx *= 5.0 / speed
                star.velocity.dy *= 5.0 / speed
            }
            star.position.x += star.velocity.dx * CGFloat(dt)
            star.position.y += star.velocity.dy * CGFloat(dt)
            // Never through the glass.
            let out = hypot(star.position.x, star.position.y)
            if out > 0.88 {
                star.position.x *= 0.88 / out
                star.position.y *= 0.88 / out
            }
            self.stars[i] = star
        }
    }

    /// The stars this frame for the drop's shaders: eight numbers a star (x, y in points from the drop's middle, size,
    /// the turn's cos and sin, the icon's and the halo's opacity, 1 in front of the gift). Nothing left: one star far away.
    public func packed(radius: CGFloat, time: Double, grow: Double, beat: Double) -> [Float] {
        let big = min(max(grow, 0.0), 1.0)
        var out: [Float] = []
        out.reserveCapacity(self.stars.count * 8)
        for star in self.stars {
            let presence = star.keep ? 1.0 : 1.0 - big
            if presence < 0.02 {
                continue
            }
            let twinkle = min((0.5 + 0.5 * sin(time * star.rate + star.phase)) * presence * (1.0 + 0.8 * beat), 1.0)
            let size = star.size * Double(radius) * (0.8 + 0.2 * twinkle) * (star.keep ? 1.0 + 2.0 * big : 1.0) * (1.0 + 0.45 * beat)
            let spread = Double(radius) * (1.0 + 0.1 * beat)
            let angle = -(star.tilt + star.spin * time)
            out += [
                Float(Double(star.position.x) * spread), Float(Double(star.position.y) * spread), Float(size),
                Float(cos(angle)), Float(sin(angle)),
                Float((0.35 + 0.55 * twinkle) * presence), Float(0.4 * twinkle),
                star.front ? 1.0 : 0.0
            ]
        }
        if out.isEmpty {
            out = [1e4, 1e4, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0]
        }
        return out
    }
}
