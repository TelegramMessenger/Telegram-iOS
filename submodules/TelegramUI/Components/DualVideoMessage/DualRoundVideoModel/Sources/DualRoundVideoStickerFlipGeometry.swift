import Foundation
import CoreGraphics

/// The sticker flip's sheet on the CPU: the cross-section the renderer bends the disc along, the scale that keeps
/// it inside the frame, and the sheet's vertex function. The renderer (`StickerFlip`) and the silhouette
/// (`DualRoundVideoLayout.silhouette(in:)`) share these, so the clip follows exactly what was drawn.
///
/// Coordinates of the sheet: `s` along the flip direction, `t` across it, both in the sheet's radius (the unit
/// disc at rest).
public enum DualRoundVideoStickerFlipGeometry {
    /// Profile samples across the sheet (along the flip direction).
    public static let samples = 97
    /// How much later the trailing edge starts turning than the leading one (0 = a rigid card).
    public static let lag: CGFloat = 0.42
    /// Camera distance in radii (smaller = stronger perspective).
    public static let distance: CGFloat = 3.4

    public struct Sample: Equatable {
        public var x: CGFloat
        public var z: CGFloat
        public var angle: CGFloat

        public init(x: CGFloat, z: CGFloat, angle: CGFloat) {
            self.x = x
            self.z = z
            self.angle = angle
        }
    }

    /// Every point of the sheet turns over on its own schedule (the leading edge first, so a bending wave runs
    /// across), easing in and out (C²): no point ever starts, stops or changes speed abruptly, whatever the
    /// overall progress does.
    public static func turn(_ t: CGFloat) -> CGFloat {
        let t = min(max(t, 0.0), 1.0)
        return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
    }

    /// Cross-section of the sheet at `progress` (in radii, along the flip direction). The sheet turns around
    /// its centre of mass, which stays put: the leading edge comes up towards the viewer and over while the
    /// trailing part dips away, then follows — so it never has to be lifted (or shrunk) to clear anything.
    public static func profile(progress g: CGFloat) -> [Sample] {
        let count = self.samples
        let mid = count / 2
        let ds = 2.0 / CGFloat(count - 1)
        func angle(_ i: Int) -> CGFloat {
            let s = -1.0 + ds * CGFloat(i)
            let order = (1.0 - s) / 2.0 // 0 = leading edge … 1 = trailing edge
            return .pi * self.turn((g - order * self.lag) / (1.0 - self.lag))
        }
        let angles = (0 ..< count).map(angle)
        var x = [CGFloat](repeating: 0.0, count: count)
        var z = [CGFloat](repeating: 0.0, count: count)
        for i in mid + 1 ..< count {
            let a = (angles[i] + angles[i - 1]) / 2.0
            x[i] = x[i - 1] + cos(a) * ds
            z[i] = z[i - 1] + sin(a) * ds
        }
        for i in stride(from: mid - 1, through: 0, by: -1) {
            let a = (angles[i] + angles[i + 1]) / 2.0
            x[i] = x[i + 1] - cos(a) * ds
            z[i] = z[i + 1] - sin(a) * ds
        }
        // Centre of mass of the disc (a strip at s is √(1 − s²) wide).
        var mass: CGFloat = 0.0
        var cx: CGFloat = 0.0
        var cz: CGFloat = 0.0
        for i in 0 ..< count {
            let s = -1.0 + ds * CGFloat(i)
            let w = sqrt(max(0.0, 1.0 - s * s))
            mass += w
            cx += w * x[i]
            cz += w * z[i]
        }
        cx /= mass
        cz /= mass
        return (0 ..< count).map { Sample(x: x[$0] - cx, z: z[$0] - cz, angle: angles[$0]) }
    }

    /// How far the projected sheet reaches from the centre (in radii) — rotation-invariant, so the fit holds
    /// for any flip direction inside the round frame.
    public static func reach(progress g: CGFloat) -> CGFloat {
        let points = self.profile(progress: g)
        let ds = 2.0 / CGFloat(points.count - 1)
        var reach: CGFloat = 1.0
        for (i, p) in points.enumerated() {
            let s = -1.0 + ds * CGFloat(i)
            let f = self.distance / (self.distance - p.z)
            let v = sqrt(max(0.0, 1.0 - s * s))
            reach = max(reach, f * sqrt(p.x * p.x + v * v))
        }
        return reach
    }

    /// Scale that keeps the sheet inside the frame, as a smooth function of progress: 1 / (1 + k·sin²(π·g)),
    /// with k just large enough to cover the exact reach everywhere (a plain per-frame maximum would kink
    /// whenever another point becomes the farthest one; this has no kinks and is flat at both ends).
    public static let fitStrength: CGFloat = {
        var k: CGFloat = 0.0
        for i in 1 ..< 256 {
            let g = CGFloat(i) / 256.0
            let sine = sin(.pi * g)
            k = max(k, (DualRoundVideoStickerFlipGeometry.reach(progress: g) - 1.0) / max(sine * sine, 0.01))
        }
        return k
    }()

    public static func fitScale(progress g: CGFloat) -> CGFloat {
        let sine = sin(.pi * min(max(g, 0.0), 1.0))
        return 1.0 / (1.0 + self.fitStrength * sine * sine)
    }

    /// The sheet's cross-section at `s` (-1 … 1): its point (x along, z height) and surface direction, linearly
    /// between the profile's samples. Beyond the rim (an antialiasing margin) it continues along the end tangent.
    /// The shader's `sheetPoint`.
    public static func sheetPoint(_ s: CGFloat, profile: [Sample]) -> (x: CGFloat, z: CGFloat) {
        let count = profile.count
        let cs = min(max(s, -1.0), 1.0)
        let fi = (cs + 1.0) * 0.5 * CGFloat(count - 1)
        let i0 = min(Int(fi), count - 2)
        let w = fi - CGFloat(i0)
        let a = profile[i0]
        let b = profile[i0 + 1]
        var x = a.x + (b.x - a.x) * w
        var z = a.z + (b.z - a.z) * w
        let over = s - cs
        if over != 0.0 {
            let c = cos(a.angle) + (cos(b.angle) - cos(a.angle)) * w
            let n = sin(a.angle) + (sin(b.angle) - sin(a.angle)) * w
            x += over * c
            z += over * n
        }
        return (x, z)
    }

    /// The vertex function: a point of the sheet (`s` along, `t` across, in its radius) projected onto the
    /// picture plane, as an offset from the centre (along, across) in the sheet's radius, before `fitScale`.
    /// The shader's `sheetVertex`.
    public static func project(s: CGFloat, t: CGFloat, profile: [Sample]) -> (along: CGFloat, across: CGFloat) {
        let p = self.sheetPoint(s, profile: profile)
        let f = self.distance / (self.distance - p.z)
        return (p.x * f, t * f)
    }

    /// What the sheet covers on the picture plane at `progress`, as polygons (y down): the shape on the face
    /// that looks at the viewer. Where the sheet runs forwards (the projection moves along with `s`) its front
    /// shows, the old face's shape; where it runs backwards its back shows, the new face mirrored along the flip
    /// direction. Each such run is projected one to one, so every polygon is simple and all wind the same way
    /// as the shape's outline.
    /// - Parameters:
    ///   - center, radius: the circle (y down); the sheet's radius is `radius · shape.maxRadius`.
    ///   - direction: unit vector (y down) the leading edge points to.
    public static func silhouette(center: CGPoint, radius: CGFloat, shape: DualRoundVideoShapeProfile, progress: CGFloat, direction: CGPoint) -> [[CGPoint]] {
        return self.facePolygons(center: center, radius: radius, shape: shape, progress: progress, direction: direction).map { $0.polygon }
    }

    /// The sheet's visible parts: where its front shows (the old face) and where its back shows (the new face,
    /// mirrored); their union is `silhouette(...)`. They overlap where the curl lies over the flat part, and there the
    /// back is the nearer (the part turned over is higher), so a renderer draws the back over the front.
    public static func faces(center: CGPoint, radius: CGFloat, shape: DualRoundVideoShapeProfile, progress: CGFloat, direction: CGPoint) -> (front: [[CGPoint]], back: [[CGPoint]]) {
        let polygons = self.facePolygons(center: center, radius: radius, shape: shape, progress: progress, direction: direction)
        return (polygons.filter { $0.forwards }.map { $0.polygon }, polygons.filter { !$0.forwards }.map { $0.polygon })
    }

    /// For a point of the projected sheet, the point of the flat face drawn there (nil off the sheet); `front` picks
    /// the run: the old face where the sheet runs forwards, the new face (mirrored along the flip direction, as the
    /// renderer draws it) where it runs backwards.
    public static func sourcePoint(of point: CGPoint, front: Bool, center: CGPoint, radius: CGFloat, shape: DualRoundVideoShapeProfile, progress: CGFloat, direction: CGPoint) -> CGPoint? {
        return Sheet(center: center, radius: radius, shape: shape, progress: progress, direction: direction).sourcePoint(of: point, front: front)
    }

    private static func facePolygons(center: CGPoint, radius: CGFloat, shape: DualRoundVideoShapeProfile, progress: CGFloat, direction: CGPoint) -> [(polygon: [CGPoint], forwards: Bool)] {
        let g = min(max(progress, 0.0), 1.0)
        let profile = self.profile(progress: g)
        let scale = self.fitScale(progress: g)
        let length = max(0.0001, hypot(direction.x, direction.y))
        let along = CGPoint(x: direction.x / length, y: direction.y / length)
        // The renderer's `across` is a quarter turn counterclockwise of `direction` in y-up space: in y-down
        // space that is (dir.y, −dir.x).
        let across = CGPoint(x: along.y, y: -along.x)
        let sheetRadius = radius * shape.maxRadius

        // The outline in sheet coordinates.
        let angles = (0 ..< 360).map { 2.0 * Double.pi * Double($0) / 360.0 }
        let outline = shape.outlinePoints(center: .zero, radius: radius, offset: 0.0, angles: angles).map { point in
            CGPoint(x: (point.x * along.x + point.y * along.y) / sheetRadius, y: (point.x * across.x + point.y * across.y) / sheetRadius)
        }
        let mirrored = outline.map { CGPoint(x: -$0.x, y: $0.y) }

        // Runs of the profile over which the projection moves one way along the flip direction.
        let projected = profile.map { $0.x * self.distance / (self.distance - $0.z) }
        let ds = 2.0 / CGFloat(profile.count - 1)
        var runs: [(from: CGFloat, to: CGFloat, forwards: Bool)] = []
        var start = 0
        var forwards = projected[1] >= projected[0]
        for i in 1 ..< profile.count - 1 {
            let next = projected[i + 1] >= projected[i]
            if next != forwards {
                runs.append((-1.0 + ds * CGFloat(start), -1.0 + ds * CGFloat(i), forwards))
                start = i
                forwards = next
            }
        }
        runs.append((-1.0 + ds * CGFloat(start), 1.0, forwards))

        var polygons: [(polygon: [CGPoint], forwards: Bool)] = []
        for run in runs {
            let clipped = self.clip(run.forwards ? outline : mirrored, from: run.from, to: run.to)
            guard clipped.count >= 3 else {
                continue
            }
            polygons.append((clipped.map { point in
                let p = self.project(s: point.x, t: point.y, profile: profile)
                let a = p.along * scale * sheetRadius
                let b = p.across * scale * sheetRadius
                return CGPoint(x: center.x + along.x * a + across.x * b, y: center.y + along.y * a + across.y * b)
            }, run.forwards))
        }
        return polygons
    }

    /// The sheet at one moment of a flip, set up once for many lookups (every texel of a frame's warp map): the
    /// projection read backwards. A point's position along the flip direction depends on `s` alone (`x(s)·f(z(s))`),
    /// so each run of the profile inverts through its monotonic samples; across, `t = b / f`.
    public struct Sheet {
        public let center: CGPoint
        public let radius: CGFloat
        public let shape: DualRoundVideoShapeProfile
        /// The flip's progress (clamped to 0 … 1).
        public let progress: CGFloat
        /// Unit vectors (y down): the flip direction, and the renderer's `across` (a quarter turn counterclockwise of
        /// it in y-up space).
        public let along: CGPoint
        public let across: CGPoint
        /// The sheet's radius (`radius · shape.maxRadius`): `s` and `t` are in it.
        public let sheetRadius: CGFloat
        /// `fitScale` at the progress.
        public let scale: CGFloat
        public let profile: [Sample]
        /// Each sample's projected position along the flip direction, in the sheet's radius, before `scale`.
        private let projected: [CGFloat]
        /// Sample index ranges over which the projection moves one way (as `silhouette` cuts them).
        private let runs: [(range: ClosedRange<Int>, forwards: Bool)]

        public init(center: CGPoint, radius: CGFloat, shape: DualRoundVideoShapeProfile, progress: CGFloat, direction: CGPoint) {
            let g = min(max(progress, 0.0), 1.0)
            let length = max(0.0001, hypot(direction.x, direction.y))
            self.center = center
            self.radius = radius
            self.shape = shape
            self.progress = g
            self.along = CGPoint(x: direction.x / length, y: direction.y / length)
            self.across = CGPoint(x: self.along.y, y: -self.along.x)
            self.sheetRadius = radius * shape.maxRadius
            self.scale = DualRoundVideoStickerFlipGeometry.fitScale(progress: g)
            self.profile = DualRoundVideoStickerFlipGeometry.profile(progress: g)
            let distance = DualRoundVideoStickerFlipGeometry.distance
            let projected = self.profile.map { $0.x * distance / (distance - $0.z) }
            self.projected = projected
            var runs: [(range: ClosedRange<Int>, forwards: Bool)] = []
            var start = 0
            var forwards = projected[1] >= projected[0]
            for i in 1 ..< projected.count - 1 {
                let next = projected[i + 1] >= projected[i]
                if next != forwards {
                    runs.append((start ... i, forwards))
                    start = i
                    forwards = next
                }
            }
            runs.append((start ... projected.count - 1, forwards))
            self.runs = runs
        }

        /// Where the sheet folds over: the projected positions (points from `center` along `along`) where its runs
        /// meet. The inverse turns sharply there.
        public var folds: [CGFloat] {
            return self.runs.dropFirst().map { self.projected[$0.range.lowerBound] * self.scale * self.sheetRadius }
        }

        /// For a point of the projected sheet, the point of the flat face drawn there (nil off the sheet).
        public func sourcePoint(of point: CGPoint, front: Bool) -> CGPoint? {
            let (a, b) = self.planeCoordinates(of: point)
            for run in self.runs where run.forwards == front {
                guard let s = self.s(atProjected: a, run: run, extend: false) else {
                    continue
                }
                let source = self.flatPoint(s: s, b: b, front: front)
                let dx = source.x - self.center.x
                let dy = source.y - self.center.y
                if hypot(dx, dy) <= self.radius * self.shape.radius(at: atan2(dy, dx)) {
                    return source
                }
            }
            return nil
        }

        /// The same mapping defined everywhere, for a warp map's texels around a face (their values blend into the
        /// face's edge): the face's first run, held at its ends beyond them (as a sampler clamps to the edge), the
        /// outline ignored. Nil if the face shows nowhere.
        public func extendedSourcePoint(of point: CGPoint, front: Bool) -> CGPoint? {
            guard let run = self.runs.first(where: { $0.forwards == front }) else {
                return nil
            }
            let (a, b) = self.planeCoordinates(of: point)
            guard let s = self.s(atProjected: a, run: run, extend: true) else {
                return nil
            }
            return self.flatPoint(s: s, b: b, front: front)
        }

        /// The point in the sheet's frame: along and across, in the sheet's radius, before `scale`.
        private func planeCoordinates(of point: CGPoint) -> (a: CGFloat, b: CGFloat) {
            let dx = point.x - self.center.x
            let dy = point.y - self.center.y
            let unit = self.scale * self.sheetRadius
            return ((dx * self.along.x + dy * self.along.y) / unit, (dx * self.across.x + dy * self.across.y) / unit)
        }

        /// The flat face's point for the sheet point at `s` whose projection is `b` across.
        private func flatPoint(s: CGFloat, b: CGFloat, front: Bool) -> CGPoint {
            let distance = DualRoundVideoStickerFlipGeometry.distance
            let z = DualRoundVideoStickerFlipGeometry.sheetPoint(s, profile: self.profile).z
            let t = b * (distance - z) / distance
            // The back is the new face mirrored along the flip direction (it reads the right way round once over).
            let flatS = front ? s : -s
            return CGPoint(
                x: self.center.x + self.sheetRadius * (flatS * self.along.x + t * self.across.x),
                y: self.center.y + self.sheetRadius * (flatS * self.along.y + t * self.across.y)
            )
        }

        /// `s` of the run's point projected to `a` (before `scale`): the samples' segment around it, refined once on
        /// the exact projection. Outside the run's span: nil, or with `extend` the nearer end's `s`.
        private func s(atProjected a: CGFloat, run: (range: ClosedRange<Int>, forwards: Bool), extend: Bool) -> CGFloat? {
            let lo = run.range.lowerBound
            let hi = run.range.upperBound
            guard hi > lo else {
                return nil
            }
            let ds = 2.0 / CGFloat(self.projected.count - 1)
            let low = min(self.projected[lo], self.projected[hi])
            let high = max(self.projected[lo], self.projected[hi])
            let j: Int
            let inside = a >= low && a <= high
            if inside {
                // The projection rises along the run when it runs forwards, falls otherwise.
                var l = lo
                var h = hi
                while h - l > 1 {
                    let m = (l + h) / 2
                    if (self.projected[m] <= a) == run.forwards {
                        l = m
                    } else {
                        h = m
                    }
                }
                j = l
            } else {
                guard extend else {
                    return nil
                }
                // Held at the run's end: continuing its end segment would run off where the run ends at a fold, the
                // projection's turning point (no slope there).
                let end = (a < low) == run.forwards ? lo : hi
                return -1.0 + ds * CGFloat(end)
            }
            let p0 = self.projected[j]
            let slope = (self.projected[j + 1] - p0) / ds
            let s0 = -1.0 + ds * CGFloat(j)
            guard abs(slope) > 1e-9 else {
                return s0
            }
            var s = s0 + (a - p0) / slope
            if inside {
                let distance = DualRoundVideoStickerFlipGeometry.distance
                let point = DualRoundVideoStickerFlipGeometry.sheetPoint(s, profile: self.profile)
                s += (a - point.x * distance / (distance - point.z)) / slope
                s = min(max(s, s0), s0 + ds)
            }
            return s
        }
    }

    /// The part of a polygon (sheet coordinates) with `from ≤ s ≤ to` (Sutherland–Hodgman against both lines).
    private static func clip(_ polygon: [CGPoint], from: CGFloat, to: CGFloat) -> [CGPoint] {
        func clip(_ points: [CGPoint], keep: (CGPoint) -> Bool, line: CGFloat) -> [CGPoint] {
            guard let last = points.last else {
                return []
            }
            var result: [CGPoint] = []
            var previous = last
            for point in points {
                let inside = keep(point)
                if inside != keep(previous) {
                    let w = (line - previous.x) / (point.x - previous.x)
                    result.append(CGPoint(x: line, y: previous.y + (point.y - previous.y) * w))
                }
                if inside {
                    result.append(point)
                }
                previous = point
            }
            return result
        }
        let lower = clip(polygon, keep: { $0.x >= from }, line: from)
        return clip(lower, keep: { $0.x <= to }, line: to)
    }
}
