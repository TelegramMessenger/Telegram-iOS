import Foundation
import CoreGraphics

/// Shape of the video message (picked under the circle while recording). Every shape is "puffy": close to a
/// circle, with only round, inflated features (a balloon heart, a hexagon and a square with big, smooth
/// corners) — so each one is a radius at every angle around the centre, and any shape morphs smoothly
/// into any other.
///
/// Every outline is drawn exactly as designed: smooth (no corners anywhere, also between the samples), exactly
/// symmetric left to right, and only ever scaled as a whole — never squeezed in one place to fit.
public enum DualRoundVideoShape: Int, CaseIterable {
    case circle
    case heart
    case hexagon
    case squircle

    /// Samples of the radius around the shape. The outline is a cubic B-spline over them — the same in the glass
    /// shader and in every path — so it is smooth at any size, down to its curvature.
    public static let samples = 512

    /// Radius multiplier (the circle is 1) at the angle 2π·i/samples, measured from +x towards +y on screen
    /// (y down) — so the first quarter runs from the right edge down to the bottom.
    public var profile: DualRoundVideoShapeProfile {
        return Self.profiles[self] ?? .circle
    }

    private static let profiles: [DualRoundVideoShape: DualRoundVideoShapeProfile] = {
        var profiles: [DualRoundVideoShape: DualRoundVideoShapeProfile] = [:]
        for shape in DualRoundVideoShape.allCases {
            profiles[shape] = DualRoundVideoShapeProfile(radii: shape.makeRadii().map { Float($0) }, knowsTightest: true)
        }
        return profiles
    }()

    private func makeRadii() -> [Double] {
        let n = Self.samples
        let design: [Double]
        switch self {
        case .circle:
            return [Double](repeating: 1.0, count: n)
        case .heart:
            // The classic parametric heart seen from its centre of area, inflated towards a circle (a balloon)
            // and rounded, so the notch and the tip are soft.
            design = Self.symmetrized(Self.smoothed(Self.heartDesign().map { 0.48 + 0.52 * $0 }, sigma: 0.12))
        case .hexagon:
            // A hexagon standing on a corner, its corners rounded by big arcs and blended into the straight
            // sides (a light blur), so it is as soft as the other shapes.
            design = Self.symmetrized(Self.smoothed(Self.hexagonDesign(corner: 0.3), sigma: 0.04))
        case .squircle:
            // A square with strongly rounded corners whose curvature grows smoothly out of the sides (no seam
            // where a side turns into a corner): the superellipse |x|^3.5 + |y|^3.5 = 1.
            design = (0 ..< n).map {
                let angle = Self.angle($0)
                return pow(pow(abs(cos(angle)), 3.5) + pow(abs(sin(angle)), 3.5), -1.0 / 3.5)
            }
        }
        return Self.fitted(design)
    }

    /// One uniform scale: the circle's area (π·mean r²) — unless that would take it past the room around the
    /// circle, then as big as the room allows (so a star, whose side points always lie near the horizontal,
    /// ends up a little smaller than the circle's area instead of being squeezed out of shape).
    private static func fitted(_ radii: [Double]) -> [Double] {
        let n = radii.count
        let meanSquare = radii.reduce(0.0) { $0 + $1 * $1 } / Double(n)
        var sideways = 0.0
        var upDown = 0.0
        for i in 0 ..< n {
            sideways = max(sideways, radii[i] * abs(cos(self.angle(i))))
            upDown = max(upDown, radii[i] * abs(sin(self.angle(i))))
        }
        let scale = min(1.0 / meanSquare.squareRoot(), DualRoundVideoShapeProfile.limitX / sideways, DualRoundVideoShapeProfile.limitY / upDown)
        return radii.map { $0 * scale }
    }

    private static func angle(_ index: Int) -> Double {
        return 2.0 * Double.pi * Double(index) / Double(self.samples)
    }

    // MARK: Designs

    /// The heart's outline from its centre of area (largest radius 1).
    private static func heartDesign() -> [Double] {
        let steps = 20000
        var points: [(x: Double, y: Double)] = []
        points.reserveCapacity(steps)
        for k in 0 ..< steps {
            let t = 2.0 * Double.pi * Double(k) / Double(steps)
            let s = sin(t)
            // y down: the lobes are at the top.
            points.append((16.0 * s * s * s, -(13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t))))
        }
        // Centre of area (shoelace).
        var area = 0.0
        var cx = 0.0
        var cy = 0.0
        for k in 0 ..< steps {
            let a = points[k]
            let b = points[(k + 1) % steps]
            let cross = a.x * b.y - b.x * a.y
            area += cross
            cx += (a.x + b.x) * cross
            cy += (a.y + b.y) * cross
        }
        area *= 0.5
        cx /= 6.0 * area
        cy /= 6.0 * area
        let radii = self.polar(points.map { ($0.x - cx, $0.y - cy) })
        let largest = radii.max() ?? 1.0
        return radii.map { $0 / largest }
    }

    /// A regular hexagon with a corner straight up (corners at radius 1), every corner rounded by an arc of
    /// radius `corner`.
    private static func hexagonDesign(corner: Double) -> [Double] {
        var vertices: [(x: Double, y: Double)] = []
        for k in 0 ..< 6 {
            let angle = -Double.pi / 2.0 + Double.pi / 3.0 * Double(k)
            vertices.append((cos(angle), sin(angle)))
        }
        return self.polar(self.roundedPolygon(vertices, radii: [Double](repeating: corner, count: 6)))
    }

    /// The outline of a polygon whose corners are replaced by tangent arcs (convex and concave alike), densely
    /// sampled.
    private static func roundedPolygon(_ vertices: [(x: Double, y: Double)], radii: [Double]) -> [(x: Double, y: Double)] {
        let m = vertices.count
        struct Corner {
            var enter: (x: Double, y: Double)
            var center: (x: Double, y: Double)
            var radius: Double
            var from: Double
            var to: Double
            var exit: (x: Double, y: Double)
        }
        var corners: [Corner] = []
        for k in 0 ..< m {
            let previous = vertices[(k - 1 + m) % m]
            let vertex = vertices[k]
            let next = vertices[(k + 1) % m]
            let l1 = hypot(previous.x - vertex.x, previous.y - vertex.y)
            let l2 = hypot(next.x - vertex.x, next.y - vertex.y)
            let u1 = ((previous.x - vertex.x) / l1, (previous.y - vertex.y) / l1)
            let u2 = ((next.x - vertex.x) / l2, (next.y - vertex.y) / l2)
            let half = acos(max(-1.0, min(1.0, u1.0 * u2.0 + u1.1 * u2.1))) / 2.0
            let reach = radii[k] / tan(half)
            let bisector = (u1.0 + u2.0, u1.1 + u2.1)
            let length = hypot(bisector.0, bisector.1)
            let center = (vertex.x + bisector.0 / length * radii[k] / sin(half), vertex.y + bisector.1 / length * radii[k] / sin(half))
            let enter = (vertex.x + u1.0 * reach, vertex.y + u1.1 * reach)
            let exit = (vertex.x + u2.0 * reach, vertex.y + u2.1 * reach)
            let from = atan2(enter.1 - center.1, enter.0 - center.0)
            var sweep = atan2(exit.1 - center.1, exit.0 - center.0) - from
            // The short way round the corner.
            while sweep > Double.pi {
                sweep -= 2.0 * Double.pi
            }
            while sweep < -Double.pi {
                sweep += 2.0 * Double.pi
            }
            corners.append(Corner(enter: enter, center: center, radius: radii[k], from: from, to: from + sweep, exit: exit))
        }
        var points: [(x: Double, y: Double)] = []
        let steps = 240
        for k in 0 ..< m {
            let corner = corners[k]
            let start = corners[(k - 1 + m) % m].exit
            for j in 0 ..< steps {
                let s = Double(j) / Double(steps)
                points.append((start.x + (corner.enter.x - start.x) * s, start.y + (corner.enter.y - start.y) * s))
            }
            for j in 0 ..< steps {
                let a = corner.from + (corner.to - corner.from) * Double(j) / Double(steps)
                points.append((corner.center.x + corner.radius * cos(a), corner.center.y + corner.radius * sin(a)))
            }
        }
        return points
    }

    /// Radius at every sample angle of a closed outline around the origin: where the ray crosses it (the
    /// farthest crossing, exactly, segment by segment).
    private static func polar(_ points: [(x: Double, y: Double)]) -> [Double] {
        let n = self.samples
        var radii = [Double](repeating: 0.0, count: n)
        let count = points.count
        for k in 0 ..< count {
            let a = points[k]
            let b = points[(k + 1) % count]
            let fromAngle = atan2(a.y, a.x)
            var span = atan2(b.y, b.x) - fromAngle
            if span > Double.pi {
                span -= 2.0 * Double.pi
            }
            if span < -Double.pi {
                span += 2.0 * Double.pi
            }
            let low = span >= 0.0 ? fromAngle : fromAngle + span
            let high = span >= 0.0 ? fromAngle + span : fromAngle
            let first = Int(ceil(low / (2.0 * Double.pi) * Double(n)))
            let last = Int(floor(high / (2.0 * Double.pi) * Double(n)))
            guard first <= last else {
                continue
            }
            for i in first ... last {
                let angle = 2.0 * Double.pi * Double(i) / Double(n)
                let ux = cos(angle)
                let uy = sin(angle)
                let ex = b.x - a.x
                let ey = b.y - a.y
                let denominator = ux * ey - uy * ex
                guard abs(denominator) > 1e-12 else {
                    continue
                }
                let s = (a.x * uy - a.y * ux) / denominator
                guard s >= -1e-9, s <= 1.0 + 1e-9 else {
                    continue
                }
                let distance = (a.x + s * ex) * ux + (a.y + s * ey) * uy
                let index = ((i % n) + n) % n
                if distance > 0.0 {
                    radii[index] = max(radii[index], distance)
                }
            }
        }
        return radii
    }

    /// Circular Gaussian blur of the radii (sigma in radians).
    static func smoothed(_ values: [Double], sigma: Double) -> [Double] {
        let n = values.count
        let step = 2.0 * Double.pi / Double(n)
        let reach = Int(ceil(sigma / step * 3.0))
        guard reach > 0 else {
            return values
        }
        var weights: [Double] = []
        for k in -reach ... reach {
            let x = Double(k) * step
            weights.append(exp(-x * x / (2.0 * sigma * sigma)))
        }
        let total = weights.reduce(0.0, +)
        return (0 ..< n).map { i in
            var sum = 0.0
            for k in -reach ... reach {
                sum += values[((i + k) % n + n) % n] * weights[k + reach]
            }
            return sum / total
        }
    }

    /// Exactly the same on both sides of the vertical axis (the mirror of angle θ is π − θ).
    private static func symmetrized(_ values: [Double]) -> [Double] {
        let n = values.count
        return (0 ..< n).map { (values[$0] + values[(n / 2 - $0 + n) % n]) / 2.0 }
    }
}

/// A shape as radius multipliers around the centre (`DualRoundVideoShape.samples` of them; see `profile`).
public struct DualRoundVideoShapeProfile: Equatable {
    public let radii: [Float]
    /// Every radius is 1. Worked out once: a dual message asks it of each camera on every refresh
    /// (`DualRoundVideoLayout.itemShape`), and going through the radii each time took 5% of a core on an iPhone XS
    /// playing three messages.
    public let isCircle: Bool
    /// `tightestDent` and `tightestBulge`, worked out ahead for the shapes' own profiles (`DualRoundVideoShape.profile`):
    /// the recording's progress bar follows the outline at rest, and asked one of them 30 times a second (3.4 ms a second
    /// of an iPhone XS's main thread). Nil for any other outline (a morph's, a smoothed one): worked out when asked.
    private let tightest: (dent: Double, bulge: Double)?

    public init(radii: [Float]) {
        self.init(radii: radii, knowsTightest: false)
    }

    init(radii: [Float], knowsTightest: Bool) {
        self.radii = radii
        self.isCircle = radii.allSatisfy { $0 == 1.0 }
        self.tightest = knowsTightest ? (Self.tightestCurve(of: radii, convex: false), Self.tightestCurve(of: radii, convex: true)) : nil
    }

    /// The same outline (what is worked out ahead is the radii's).
    public static func == (lhs: DualRoundVideoShapeProfile, rhs: DualRoundVideoShapeProfile) -> Bool {
        return lhs.radii == rhs.radii
    }

    public static let circle = DualRoundVideoShapeProfile(radii: [Float](repeating: 1.0, count: DualRoundVideoShape.samples))

    /// Room around the circle (in its radius) for a shape at rest: sideways it stops short of the screen's
    /// margins (a 370pt circle on a 402pt screen leaves 16pt), up and down short of the edge of the message's
    /// canvas (`DualRoundVideoLayout.canvasInset`).
    public static let limitX: Double = 1.06
    public static var limitY: Double {
        return 1.0 + 2.0 * Double(DualRoundVideoLayout.canvasInset) - 0.05
    }
    /// The most a bounce may ever reach.
    static let hardLimitX: Double = 1.075
    static var hardLimitY: Double {
        return 1.0 + 2.0 * Double(DualRoundVideoLayout.canvasInset) - 0.02
    }

    private static let cosines: [Double] = (0 ..< DualRoundVideoShape.samples).map { cos(2.0 * Double.pi * Double($0) / Double(DualRoundVideoShape.samples)) }
    private static let sines: [Double] = (0 ..< DualRoundVideoShape.samples).map { sin(2.0 * Double.pi * Double($0) / Double(DualRoundVideoShape.samples)) }

    /// Half the side of the biggest square centred in the outline (in the circle's radius): what surely lies
    /// inside it, corners and all.
    public var inscribedSquare: CGFloat {
        let n = self.radii.count
        var half = Double.greatestFiniteMagnitude
        for i in 0 ..< n {
            let angle = 2.0 * Double.pi * Double(i) / Double(n)
            half = min(half, Double(self.radii[i]) * max(abs(cos(angle)), abs(sin(angle))))
        }
        return CGFloat(n > 0 ? half : 1.0 / 2.0.squareRoot())
    }

    /// Farthest reach from the centre, and sideways / up-down (in the circle's radius, at least the circle's).
    public var maxRadius: CGFloat {
        return CGFloat(max(1.0, self.radii.max() ?? 1.0))
    }

    public var extent: CGSize {
        var x = 1.0
        var y = 1.0
        let n = self.radii.count
        if n == DualRoundVideoShape.samples {
            for i in 0 ..< n {
                x = max(x, Double(self.radii[i]) * abs(Self.cosines[i]))
                y = max(y, Double(self.radii[i]) * abs(Self.sines[i]))
            }
        } else {
            for i in 0 ..< n {
                let angle = 2.0 * Double.pi * Double(i) / Double(n)
                x = max(x, Double(self.radii[i]) * abs(cos(angle)))
                y = max(y, Double(self.radii[i]) * abs(sin(angle)))
            }
        }
        return CGSize(width: x, height: y)
    }

    /// How far the outline reaches above and below its centre (in the circle's radius, at least the circle's), as it
    /// is drawn: y down, so a heart's tip is below.
    public var verticalReach: (up: CGFloat, down: CGFloat) {
        var up = 1.0
        var down = 1.0
        let n = self.radii.count
        for i in 0 ..< n {
            let y = Double(self.radii[i]) * (n == DualRoundVideoShape.samples ? Self.sines[i] : sin(2.0 * Double.pi * Double(i) / Double(n)))
            up = max(up, -y)
            down = max(down, y)
        }
        return (CGFloat(up), CGFloat(down))
    }

    /// `amount` of the way from `self` to `other`.
    public func mixed(with other: DualRoundVideoShapeProfile, _ amount: Float) -> DualRoundVideoShapeProfile {
        if amount == 0.0 {
            return self
        }
        if amount == 1.0 {
            return other
        }
        var radii = self.radii
        for i in 0 ..< radii.count {
            radii[i] += (other.radii[i] - radii[i]) * amount
        }
        return DualRoundVideoShapeProfile(radii: radii)
    }

    /// Scaled towards the circle just enough to stay in the room around it — needed only for a moment, at the
    /// far end of a bounce — and uniformly, so the outline keeps its shape.
    func keptInRoom() -> DualRoundVideoShapeProfile {
        let extent = self.extent
        var k = 1.0
        if Double(extent.width) > Self.hardLimitX {
            k = min(k, (Self.hardLimitX - 1.0) / (Double(extent.width) - 1.0))
        }
        if Double(extent.height) > Self.hardLimitY {
            k = min(k, (Self.hardLimitY - 1.0) / (Double(extent.height) - 1.0))
        }
        guard k < 1.0 else {
            return self
        }
        return DualRoundVideoShapeProfile(radii: self.radii.map { 1.0 + ($0 - 1.0) * Float(k) })
    }

    /// Radius multiplier and its slope (per radian) at a screen angle (radians from +x towards +y, y down):
    /// a uniform cubic B-spline over the samples (continuous up to its curvature), exactly as the glass shader
    /// draws the outline.
    public func sample(at angle: Double) -> (radius: Double, slope: Double) {
        let n = self.radii.count
        var position = angle / (2.0 * Double.pi) * Double(n)
        position = position.truncatingRemainder(dividingBy: Double(n))
        if position < 0.0 {
            position += Double(n)
        }
        let base = floor(position)
        let t = position - base
        let i = Int(base)
        func value(_ k: Int) -> Double {
            return Double(self.radii[((i + k) % n + n) % n])
        }
        let p0 = value(-1)
        let p1 = value(0)
        let p2 = value(1)
        let p3 = value(2)
        let u = 1.0 - t
        let radius = (u * u * u * p0 + (3.0 * t * t * t - 6.0 * t * t + 4.0) * p1 + (-3.0 * t * t * t + 3.0 * t * t + 3.0 * t + 1.0) * p2 + t * t * t * p3) / 6.0
        let slope = (-u * u * p0 + (3.0 * t * t - 4.0 * t) * p1 + (-3.0 * t * t + 2.0 * t + 1.0) * p2 + t * t * p3) / 2.0 * Double(n) / (2.0 * Double.pi)
        return (radius, slope)
    }

    public func radius(at angle: CGFloat) -> CGFloat {
        return CGFloat(self.sample(at: Double(angle)).radius)
    }

    /// Circular Gaussian blur of the outline (sigma in radians).
    public func smoothed(sigma: Double) -> DualRoundVideoShapeProfile {
        guard sigma > 0.0, !self.isCircle else {
            return self
        }
        return DualRoundVideoShapeProfile(radii: DualRoundVideoShape.smoothed(self.radii.map { Double($0) }, sigma: sigma).map { Float($0) })
    }

    /// The outline as a path around `center` (screen coordinates, y down), through `pointsPerTurn` points.
    public func path(center: CGPoint, radius: CGFloat, pointsPerTurn: Int = 720) -> CGPath {
        return self.outlinePath(center: center, radius: radius, offset: 0.0, start: 0.0, sweep: 2.0 * .pi, closed: true, pointsPerTurn: pointsPerTurn)
    }

    /// Points round a glyph's outline (a shape's 20 pt button): it looks as it does through 720
    /// (`DualRoundVideoGlyphOutlineTests`), and the compositor, which strokes it on every frame it shows, pays per point.
    /// Through 720 a glyph took 37 ms a second of an iPhone XS's render thread during a take.
    public static let glyphPointsPerTurn = 240

    /// The tightest dent of the outline: the smallest radius of its concave curvature (in the circle's radius;
    /// infinite when it has none). A curve outside the outline farther than this would fold over itself there.
    public var tightestDent: Double {
        return self.tightest?.dent ?? Self.tightestCurve(of: self.radii, convex: false)
    }

    /// The tightest bulge (the heart's tip, a hexagon's corner): the smallest radius of its convex curvature. A
    /// curve inside the outline deeper than this would fold over itself there.
    public var tightestBulge: Double {
        return self.tightest?.bulge ?? Self.tightestCurve(of: self.radii, convex: true)
    }

    private static func tightestCurve(of radii: [Float], convex: Bool) -> Double {
        let n = radii.count
        let scale = Double(n) / (2.0 * Double.pi)
        var tightest = Double.greatestFiniteMagnitude
        for i in 0 ..< n {
            let p0 = Double(radii[(i - 1 + n) % n])
            let p1 = Double(radii[i])
            let p2 = Double(radii[(i + 1) % n])
            // The B-spline at the sample: value, slope, second derivative.
            let r = (p0 + 4.0 * p1 + p2) / 6.0
            let d1 = (p2 - p0) / 2.0 * scale
            let d2 = (p0 - 2.0 * p1 + p2) * scale * scale
            let curvature = (r * r + 2.0 * d1 * d1 - r * d2) / pow(r * r + d1 * d1, 1.5)
            if convex ? curvature > 0.0 : curvature < 0.0 {
                tightest = min(tightest, 1.0 / abs(curvature))
            }
        }
        return tightest
    }

    /// A curve at a constant distance `offset` from the outline (outside; inside when negative), measured
    /// along the outline's normal, from the screen angle `start` counterclockwise on screen by `sweep` (a
    /// closed ring at 2π): progress bars that follow the shape. Outside, a dent tighter than the distance would
    /// fold the curve over itself, and inside, a bulge would: only then is the outline rounded off first, just
    /// enough — otherwise the curve keeps exactly the same distance all the way.
    public func outlinePath(center: CGPoint, radius: CGFloat, offset: CGFloat, start: CGFloat, sweep: CGFloat, closed: Bool = false, pointsPerTurn: Int = 720) -> CGPath {
        let steps = max(2, Int(ceil(abs(Double(sweep)) / (2.0 * Double.pi) * Double(pointsPerTurn))))
        let count = closed ? steps - 1 : steps
        let angles = (0 ... count).map { Double(start) - Double(sweep) * Double($0) / Double(steps) }
        let path = CGMutablePath()
        path.addLines(between: self.outlinePoints(center: center, radius: radius, offset: offset, angles: angles))
        if closed {
            path.closeSubpath()
        }
        return path
    }

    /// The points of that curve (`outlinePath`) at these screen angles.
    public func outlinePoints(center: CGPoint, radius: CGFloat, offset: CGFloat, angles: [Double]) -> [CGPoint] {
        var source = self
        if offset != 0.0, radius > 0.0, !self.isCircle {
            let need = 1.25 * Double(abs(offset) / radius) / (offset > 0.0 ? self.tightestDent : self.tightestBulge)
            if need > 1.0 {
                source = self.smoothed(sigma: 0.2 * min(need - 1.0, 0.5))
            }
        }
        return angles.map { angle in
            let sample = source.sample(at: angle)
            let r = Double(radius) * sample.radius
            let slope = Double(radius) * sample.slope
            let c = cos(angle)
            let s = sin(angle)
            // Outward normal of a polar curve: r·ê_r − r'·ê_θ.
            var nx = r * c + slope * s
            var ny = r * s - slope * c
            let length = max(hypot(nx, ny), 1e-9)
            nx /= length
            ny /= length
            return CGPoint(x: center.x + CGFloat(r * c + Double(offset) * nx), y: center.y + CGFloat(r * s + Double(offset) * ny))
        }
    }
}

/// The outline in motion. Every sample of the outline is the same spring, started from where the outline is
/// and how fast it is moving there — so a shape picked mid-morph carries the motion on (inertia), and every
/// shape lands a little past itself and settles back (a small bounce). The morph ends exactly on the shape.
public struct DualRoundVideoShapeMorph {
    public private(set) var start: Double = -Double.greatestFiniteMagnitude
    /// At rest from here on (every sample within a hair of `target`).
    public private(set) var end: Double = -Double.greatestFiniteMagnitude
    public private(set) var target: DualRoundVideoShape = .circle
    private var targets: [Double] = [Double](repeating: 1.0, count: DualRoundVideoShape.samples)
    private var from: [Double] = [Double](repeating: 1.0, count: DualRoundVideoShape.samples)
    private var velocity: [Double] = [Double](repeating: 0.0, count: DualRoundVideoShape.samples)

    public init() {
    }

    public func isMoving(at t: Double) -> Bool {
        return t < self.end
    }

    public func profile(at t: Double) -> DualRoundVideoShapeProfile {
        if t >= self.end {
            return self.target.profile
        }
        return DualRoundVideoShapeProfile(radii: self.state(at: t).radii.map { Float($0) }).keptInRoom()
    }

    /// Radii at `t` and how fast each one moves (per second).
    private func state(at t: Double) -> (radii: [Double], velocity: [Double]) {
        if t >= self.end {
            return (self.targets, [Double](repeating: 0.0, count: self.targets.count))
        }
        let dt = t - self.start
        guard dt > 0.0 else {
            return (self.from, self.velocity)
        }
        // r(t) = target + offset(t)·(r0 − target) + push(t)·v0: the spring's response to where each sample
        // starts and to how fast it moves (the same for every sample, so it is evaluated once).
        let offset = DualRoundVideoSpring.shapeMorph.evaluate(from: 1.0, velocity: 0.0, to: 0.0, at: dt)
        let push = DualRoundVideoSpring.shapeMorph.evaluate(from: 0.0, velocity: 1.0, to: 0.0, at: dt)
        let n = self.from.count
        var radii = [Double](repeating: 0.0, count: n)
        var velocity = [Double](repeating: 0.0, count: n)
        for i in 0 ..< n {
            let x0 = self.from[i] - self.targets[i]
            let v0 = self.velocity[i]
            radii[i] = self.targets[i] + offset.value * x0 + push.value * v0
            velocity[i] = offset.velocity * x0 + push.velocity * v0
        }
        return (radii, velocity)
    }

    /// At rest on `target` from the start, as if it had always been there.
    public mutating func rest(on target: DualRoundVideoShape) {
        let targets = target.profile.radii.map { Double($0) }
        self.start = -Double.greatestFiniteMagnitude
        self.end = -Double.greatestFiniteMagnitude
        self.target = target
        self.targets = targets
        self.from = targets
        self.velocity = [Double](repeating: 0.0, count: targets.count)
    }

    /// Heads for `target` from the outline as it is at `now`, keeping its motion.
    public mutating func retarget(to target: DualRoundVideoShape, at now: Double) {
        let current = self.state(at: now)
        let targets = target.profile.radii.map { Double($0) }
        var largest: Double = 0.0
        var fastest: Double = 0.0
        for i in 0 ..< targets.count {
            largest = max(largest, abs(current.radii[i] - targets[i]))
            fastest = max(fastest, abs(current.velocity[i]))
        }
        var settle = 0.0
        while settle < 3.0 {
            let offset = DualRoundVideoSpring.shapeMorph.evaluate(from: 1.0, velocity: 0.0, to: 0.0, at: settle)
            let push = DualRoundVideoSpring.shapeMorph.evaluate(from: 0.0, velocity: 1.0, to: 0.0, at: settle)
            if abs(offset.value) * largest + abs(push.value) * fastest < 0.0004 && abs(offset.velocity) * largest + abs(push.velocity) * fastest < 0.004 {
                break
            }
            settle += 1.0 / 240.0
        }
        self.start = now
        self.end = now + settle
        self.target = target
        self.targets = targets
        self.from = current.radii
        self.velocity = current.velocity
    }
}

/// The message's outline over its own time: the shapes picked while it was recorded (seconds into the file),
/// each morphing in as it did on screen.
public struct DualRoundVideoShapeTimeline {
    public struct Pick {
        public var time: Double
        public var shape: DualRoundVideoShape
        /// In that shape at once, without a morph (where a part recorded after a stop begins).
        public var isInstant: Bool

        public init(time: Double, shape: DualRoundVideoShape, isInstant: Bool = false) {
            self.time = time
            self.shape = shape
            self.isInstant = isInstant
        }
    }

    public let picks: [Pick]
    /// When each of the message's frames was taken (seconds into it, ascending).
    public let frameTimes: [Double]
    /// The outline's morph as each pick leaves it — worked out once, not replayed pick by pick on every frame (the
    /// player's mask and the progress bar ask for the outline at every screen refresh).
    private let morphs: [DualRoundVideoShapeMorph]

    public init(picks: [Pick] = [], frameTimes: [Double] = []) {
        let picks = picks.sorted(by: { $0.time < $1.time })
        self.picks = picks
        self.frameTimes = frameTimes
        var morph = DualRoundVideoShapeMorph()
        self.morphs = picks.map { pick in
            if pick.isInstant {
                morph.rest(on: pick.shape)
            } else {
                morph.retarget(to: pick.shape, at: pick.time)
            }
            return morph
        }
    }

    /// Never anything but the circle.
    public var isCircle: Bool {
        return self.picks.allSatisfy { $0.shape == .circle }
    }

    /// The outline at a moment of the recording: the morph the last pick at or before it left.
    public func profile(at time: Double) -> DualRoundVideoShapeProfile {
        var low = 0
        var high = self.picks.count
        while low < high {
            let middle = (low + high) / 2
            if self.picks[middle].time <= time {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 ? self.morphs[low - 1].profile(at: time) : DualRoundVideoShapeMorph().profile(at: time)
    }

    /// The part from `range` on its own, its times from the range's start. Picks after it go; of those before it,
    /// the ones recent enough to still be morphing at the cut stay (in its past, so the morph goes on as it was),
    /// and the shape it had settled into before them stands for all the older ones.
    public func trimmed(to range: ClosedRange<Double>) -> DualRoundVideoShapeTimeline {
        // (A morph's spring is still at 0.46 s, bounce 0.36: well settled after 2 s.)
        let settled = range.lowerBound - 2.0
        var picks = self.picks.filter { $0.time > settled && $0.time <= range.upperBound }.map { Pick(time: $0.time - range.lowerBound, shape: $0.shape, isInstant: $0.isInstant) }
        if let base = self.picks.last(where: { $0.time <= settled }) {
            picks.insert(Pick(time: -60.0, shape: base.shape), at: 0)
        }
        let frameTimes = self.frameTimes.filter { $0 >= range.lowerBound && $0 < range.upperBound }.map { $0 - range.lowerBound }
        return DualRoundVideoShapeTimeline(picks: picks, frameTimes: frameTimes)
    }

    /// Parts recorded one after another (the recording went on after a stop) as one message, each from `offsets`
    /// (seconds into it) on. The first keeps its past; each later one begins in the shape it was recorded with
    /// then, at once (a morph before the stop settled while the recording was stopped), and goes on as it was.
    public static func joined(_ parts: [DualRoundVideoShapeTimeline], offsets: [Double]) -> DualRoundVideoShapeTimeline {
        var picks: [Pick] = []
        var frameTimes: [Double] = []
        for index in parts.indices {
            let part = parts[index]
            let offset = offsets[index]
            // (Nothing of a part past where the next one begins.)
            let end = index + 1 < parts.count ? offsets[index + 1] - offset : .greatestFiniteMagnitude
            var own = part.picks.filter { $0.time < end }
            if index > 0 {
                own = own.filter { $0.time > 0.0 }
                own.insert(Pick(time: 0.0, shape: part.picks.last(where: { $0.time <= 0.0 })?.shape ?? .circle, isInstant: true), at: 0)
            }
            picks += own.map { Pick(time: $0.time + offset, shape: $0.shape, isInstant: $0.isInstant) }
            frameTimes += part.frameTimes.filter { $0 < end }.map { $0 + offset }
        }
        return DualRoundVideoShapeTimeline(picks: picks, frameTimes: frameTimes)
    }

    /// The last frame at or before `time` (seconds into the message).
    public func frameTime(atOrBefore time: Double) -> Double {
        return self.frameTimes.last(where: { $0 <= time }) ?? time
    }

    /// The outline in the frame on screen when playback is at `time`: the latest frame not after it.
    public func profileOnScreen(at time: Double) -> DualRoundVideoShapeProfile {
        guard let first = self.frameTimes.first, time >= first else {
            return self.profile(at: max(time, 0.0))
        }
        var low = 0
        var high = self.frameTimes.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if self.frameTimes[middle] <= time {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return self.profile(at: self.frameTimes[low])
    }
}
