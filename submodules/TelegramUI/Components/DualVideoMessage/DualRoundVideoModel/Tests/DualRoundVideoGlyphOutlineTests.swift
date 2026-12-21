import CoreGraphics
import XCTest
import DualRoundVideoModel

/// A shape's glyph (a 20 pt outline, stroked 1.66 pt, the recording screen's shape button) is drawn through
/// `DualRoundVideoShapeProfile.glyphPointsPerTurn` points, not the 720 of a big outline: the compositor strokes it on
/// every frame it shows and pays per point (on an iPhone XS during a take, 37 ms a second of its render thread through
/// 720). It has to look the same.
final class DualRoundVideoGlyphOutlineTests: XCTestCase {
    private static let glyphSize: CGFloat = 20.0
    private static let lineWidth: CGFloat = 1.66

    private func draw(_ path: CGPath, scale: CGFloat) -> [UInt8] {
        let side = Int((Self.glyphSize + 4.0) * scale)
        var pixels = [UInt8](repeating: 0, count: side * side)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                return
            }
            context.scaleBy(x: scale, y: scale)
            context.setStrokeColor(gray: 1.0, alpha: 1.0)
            context.setLineWidth(Self.lineWidth)
            context.setLineJoin(.round)
            context.addPath(path)
            context.strokePath()
        }
        return pixels
    }

    /// Pixels more than 2 levels apart.
    private func differing(_ a: [UInt8], _ b: [UInt8]) -> Int {
        return zip(a, b).filter { abs(Int($0) - Int($1)) > 2 }.count
    }

    /// The same outline through `points` points round, starting `phase` of a step on.
    private func outline(_ profile: DualRoundVideoShapeProfile, center: CGPoint, radius: CGFloat, points: Int, phase: Double) -> CGPath {
        let angles = (0 ..< points).map { -2.0 * Double.pi * (Double($0) + phase) / Double(points) }
        let path = CGMutablePath()
        path.addLines(between: profile.outlinePoints(center: center, radius: radius, offset: 0.0, angles: angles))
        path.closeSubpath()
        return path
    }

    func testAGlyphGoesThroughItsPoints() {
        let path = DualRoundVideoShape.heart.profile.path(center: CGPoint(x: 10.0, y: 10.0), radius: 9.0, pointsPerTurn: DualRoundVideoShapeProfile.glyphPointsPerTurn)
        var elements = 0
        path.applyWithBlock { _ in elements += 1 }
        // (Its points, and the line that closes it.)
        XCTAssertEqual(elements, DualRoundVideoShapeProfile.glyphPointsPerTurn + 1)
        XCTAssertLessThanOrEqual(DualRoundVideoShapeProfile.glyphPointsPerTurn, 240)
    }

    /// Two drawings of one outline differ in a few pixels by up to a quarter of the range wherever the renderer strokes a
    /// polyline of tiny segments (started half a step apart, or through twice the points). Through the glyph's points
    /// it differs from the 720-point outline in no more pixels than that.
    func testAGlyphDrawsAsThe720PointOutlineDoes() {
        let center = CGPoint(x: Self.glyphSize / 2.0 + 2.0, y: Self.glyphSize / 2.0 + 2.0)
        let radius = Self.glyphSize / 2.0 / 1.1
        for scale in [2.0, 3.0] as [CGFloat] {
            for shape in DualRoundVideoShape.allCases {
                let profile = shape.profile
                let reference = self.draw(profile.path(center: center, radius: radius), scale: scale)
                let halfStep = self.differing(reference, self.draw(self.outline(profile, center: center, radius: radius, points: 720, phase: 0.5), scale: scale))
                let twice = self.differing(reference, self.draw(self.outline(profile, center: center, radius: radius, points: 1440, phase: 0.0), scale: scale))
                let glyph = self.differing(reference, self.draw(profile.path(center: center, radius: radius, pointsPerTurn: DualRoundVideoShapeProfile.glyphPointsPerTurn), scale: scale))
                XCTAssertLessThanOrEqual(glyph, max(halfStep, twice), "\(shape) at \(scale)x")
            }
        }
    }
}
