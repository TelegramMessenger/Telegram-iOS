import XCTest
import CoreGraphics
import DualRoundVideoModel

/// The flip's sheet read backwards: which face shows where, and which point of the flat face is drawn at a point of
/// the picture plane (what the warp's map encodes).
final class DualRoundVideoFlipInverseTests: XCTestCase {
    private let center = CGPoint(x: 300.0, y: 300.0)
    private let radius: CGFloat = 240.0
    private let direction = DualRoundVideoStickerFlip.defaultDirection
    private let shapes: [(String, DualRoundVideoShapeProfile)] = [("circle", .circle), ("heart", DualRoundVideoShape.heart.profile)]

    private static func path(_ polygons: [[CGPoint]]) -> CGPath {
        let path = CGMutablePath()
        for polygon in polygons where polygon.count >= 3 {
            path.addLines(between: polygon)
            path.closeSubpath()
        }
        return path
    }

    private func unit(_ v: CGPoint) -> CGPoint {
        let length = hypot(v.x, v.y)
        return CGPoint(x: v.x / length, y: v.y / length)
    }

    /// The renderer's `across` in y-down space.
    private var along: CGPoint {
        return self.unit(self.direction)
    }

    private var across: CGPoint {
        return CGPoint(x: self.along.y, y: -self.along.x)
    }

    /// The sheet coordinate `s` (in its radius) of the flat face's point `source` shows: mirrored for the back.
    private func s(ofSource source: CGPoint, front: Bool, sheetRadius: CGFloat) -> CGFloat {
        let s = ((source.x - self.center.x) * self.along.x + (source.y - self.center.y) * self.along.y) / sheetRadius
        return front ? s : -s
    }

    func testFacesPartitionSilhouette() {
        var overlaps: [String] = []
        for (name, shape) in self.shapes {
            let sheetRadius = self.radius * shape.maxRadius
            for progress in [0.1, 0.5, 0.9] as [CGFloat] {
                let faces = DualRoundVideoStickerFlipGeometry.faces(center: self.center, radius: self.radius, shape: shape, progress: progress, direction: self.direction)
                let silhouette = Self.path(DualRoundVideoStickerFlipGeometry.silhouette(center: self.center, radius: self.radius, shape: shape, progress: progress, direction: self.direction))
                let front = Self.path(faces.front)
                let back = Self.path(faces.back)
                XCTAssertFalse(faces.front.isEmpty && faces.back.isEmpty, "\(name) at \(progress): no faces")
                let profile = DualRoundVideoStickerFlipGeometry.profile(progress: progress)

                let extent = sheetRadius * 1.3
                var mismatches = 0
                var overlap = 0
                var covered = 0
                for j in 0 ..< 128 {
                    for i in 0 ..< 128 {
                        let point = CGPoint(x: self.center.x - extent + (CGFloat(i) + 0.5) / 128.0 * extent * 2.0, y: self.center.y - extent + (CGFloat(j) + 0.5) / 128.0 * extent * 2.0)
                        let inFront = front.contains(point)
                        let inBack = back.contains(point)
                        if (inFront || inBack) != silhouette.contains(point) {
                            mismatches += 1
                        }
                        if inFront || inBack {
                            covered += 1
                        }
                        guard inFront, inBack else {
                            continue
                        }
                        // Where the curl lies over the flat part, the back (the part turned over) is nearer.
                        overlap += 1
                        guard let frontSource = DualRoundVideoStickerFlipGeometry.sourcePoint(of: point, front: true, center: self.center, radius: self.radius, shape: shape, progress: progress, direction: self.direction),
                              let backSource = DualRoundVideoStickerFlipGeometry.sourcePoint(of: point, front: false, center: self.center, radius: self.radius, shape: shape, progress: progress, direction: self.direction) else {
                            continue
                        }
                        let frontZ = DualRoundVideoStickerFlipGeometry.sheetPoint(self.s(ofSource: frontSource, front: true, sheetRadius: sheetRadius), profile: profile).z
                        let backZ = DualRoundVideoStickerFlipGeometry.sheetPoint(self.s(ofSource: backSource, front: false, sheetRadius: sheetRadius), profile: profile).z
                        XCTAssertGreaterThan(backZ, frontZ, "\(name) at \(progress), \(point): the back is not the nearer face")
                    }
                }
                XCTAssertGreaterThan(covered, 1000, "\(name) at \(progress): the faces cover too little to compare")
                XCTAssertEqual(mismatches, 0, "\(name) at \(progress): front ∪ back differs from the silhouette at \(mismatches) points")
                overlaps.append("\(name) \(progress): \(overlap)")
            }
        }
        print("flip faces overlap (grid points of 128²): \(overlaps.joined(separator: ", "))")
    }

    func testSourcePointInvertsProjection() {
        for (name, shape) in self.shapes {
            let sheetRadius = self.radius * shape.maxRadius
            let outline = shape.path(center: self.center, radius: self.radius)
            for progress in [0.2, 0.5, 0.8] as [CGFloat] {
                let profile = DualRoundVideoStickerFlipGeometry.profile(progress: progress)
                let scale = DualRoundVideoStickerFlipGeometry.fitScale(progress: progress)
                var checked = 0
                for si in -19 ... 19 {
                    let s = CGFloat(si) * 0.05
                    // Which face shows this strip, and not at a fold (where the projection turns and the inverse
                    // is ill-conditioned).
                    let ahead = DualRoundVideoStickerFlipGeometry.project(s: s + 0.001, t: 0.0, profile: profile).along
                    let behind = DualRoundVideoStickerFlipGeometry.project(s: s - 0.001, t: 0.0, profile: profile).along
                    let slope = (ahead - behind) / 0.002
                    guard abs(slope) > 0.2 else {
                        continue
                    }
                    let front = slope > 0.0
                    for ti in -9 ... 9 {
                        let t = CGFloat(ti) * 0.1
                        let flatS = front ? s : -s
                        let source = CGPoint(x: self.center.x + sheetRadius * (flatS * self.along.x + t * self.across.x), y: self.center.y + sheetRadius * (flatS * self.along.y + t * self.across.y))
                        guard outline.contains(source) else {
                            continue
                        }
                        let p = DualRoundVideoStickerFlipGeometry.project(s: s, t: t, profile: profile)
                        let a = p.along * scale * sheetRadius
                        let b = p.across * scale * sheetRadius
                        let point = CGPoint(x: self.center.x + self.along.x * a + self.across.x * b, y: self.center.y + self.along.y * a + self.across.y * b)
                        guard let found = DualRoundVideoStickerFlipGeometry.sourcePoint(of: point, front: front, center: self.center, radius: self.radius, shape: shape, progress: progress, direction: self.direction) else {
                            XCTFail("\(name) at \(progress), s \(s) t \(t): no source on the \(front ? "front" : "back")")
                            continue
                        }
                        XCTAssertEqual(found.x, source.x, accuracy: 0.5, "\(name) at \(progress), s \(s) t \(t)")
                        XCTAssertEqual(found.y, source.y, accuracy: 0.5, "\(name) at \(progress), s \(s) t \(t)")
                        checked += 1
                    }
                }
                XCTAssertGreaterThan(checked, 100, "\(name) at \(progress): too few sheet points checked")
            }
        }
    }

    func testSourcePointIsIdentityAtRest() {
        for (name, shape) in self.shapes {
            let outline = shape.path(center: self.center, radius: self.radius)
            var checked = 0
            for j in 0 ..< 32 {
                for i in 0 ..< 32 {
                    let point = CGPoint(x: self.center.x - 300.0 + (CGFloat(i) + 0.5) / 32.0 * 600.0, y: self.center.y - 300.0 + (CGFloat(j) + 0.5) / 32.0 * 600.0)
                    guard outline.contains(point) else {
                        continue
                    }
                    guard let found = DualRoundVideoStickerFlipGeometry.sourcePoint(of: point, front: true, center: self.center, radius: self.radius, shape: shape, progress: 0.0, direction: self.direction) else {
                        XCTFail("\(name): no source at \(point)")
                        continue
                    }
                    XCTAssertEqual(found.x, point.x, accuracy: 0.01, "\(name) at \(point)")
                    XCTAssertEqual(found.y, point.y, accuracy: 0.01, "\(name) at \(point)")
                    checked += 1
                }
            }
            XCTAssertGreaterThan(checked, 400, "\(name): too few points inside")
        }
    }
}
