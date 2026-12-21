import Foundation
import QuartzCore
import DualRoundVideoModel

/// The glass rim's refraction as a displacement map, after `GlassDisc`: identity deeper than the band (`band` of the
/// radius); towards the outline the picture is sampled further in along the outline's normal, up to `depth` of the
/// band at the outline, easing in as `s²` (`s` = 1 − distance / band). Outside the outline the map keeps the rim's
/// value, so the texels the edge blends with pull as the rim does.
///
/// The map covers an item's canvas square (2.4 radii) and depends on the outline alone: the band and the depth are
/// relative to the radius, so one map serves every size, and position, scale and jelly are transforms above it.
enum DualRoundVideoRimWarp {
    /// `GlassDisc.band`: the bending band's width, relative to the radius.
    static let band: CGFloat = 0.017
    /// `GlassDisc.depth`: how far the outline samples inwards, relative to the band.
    static let depth: CGFloat = 0.36
    /// Texels per side: the circle's radius is 120 texels, the band 2.04 texels at any size.
    static let mapSide = 288

    /// The filter's amount (the deepest pull, at the outline) for an outline of `radius` points.
    static func amount(radius: CGFloat) -> CGFloat {
        return radius * self.band * self.depth
    }

    /// The last maps made, newest last (main thread only): the outline changes only while the circles grow and shrink.
    private static var cache: [(shape: DualRoundVideoShapeProfile, image: CGImage?)] = []

    /// `mapImage(shape:)`, kept for the last few outlines.
    static func cachedMapImage(shape: DualRoundVideoShapeProfile) -> CGImage? {
        if let index = self.cache.firstIndex(where: { $0.shape == shape }) {
            let entry = self.cache.remove(at: index)
            self.cache.append(entry)
            return entry.image
        }
        let image = self.mapImage(shape: shape)
        self.cache.append((shape, image))
        if self.cache.count > 8 {
            self.cache.removeFirst()
        }
        return image
    }

    /// The map of the outline `shape`. Only the band is written: it is splatted from points along the outline (about
    /// a third of a texel apart) inwards along their normals, half a texel at a time.
    static func mapImage(shape: DualRoundVideoShapeProfile) -> CGImage? {
        #if DEBUG
        let start = CACurrentMediaTime()
        defer {
            NSLog("[DualRoundVideoRimWarp] map \(self.mapSide)² in %.2f ms", (CACurrentMediaTime() - start) * 1000.0)
        }
        #endif
        let side = self.mapSide
        let radius = CGFloat(side) / (2.0 * DualRoundVideoLayout.canvasScale)
        let center = CGPoint(x: CGFloat(side) / 2.0, y: CGFloat(side) / 2.0)
        let band = radius * self.band

        // Points about a third of a texel apart along the outline (its arc length is at most about 1.5 times the
        // circle's through its widest reach).
        let count = Int((2.0 * CGFloat.pi * radius * shape.maxRadius * 1.5 / 0.35).rounded(.up))
        var angles: [Double] = []
        angles.reserveCapacity(count)
        let angleStep = 2.0 * Double.pi / Double(count)
        for i in 0 ..< count {
            angles.append(angleStep * Double(i))
        }
        let points = shape.outlinePoints(center: center, radius: radius, offset: 0.0, angles: angles)

        // Depth steps from 1.5 texels outside to the band's inner edge, with each step's pull.
        var depths: [CGFloat] = []
        var pulls: [CGFloat] = []
        var d: CGFloat = -1.5
        while d <= band {
            let s = min(max(1.0 - d / band, 0.0), 1.0)
            depths.append(d)
            pulls.append(s * s)
            d += 0.5
        }

        // The loop below runs some 30 000 times per map in a module built -Onone in debug: raw pointers and plain
        // arithmetic, no generic calls (`DualRoundVideoDisplacementMap.texel` rounds the same way).
        var texels = [UInt32](repeating: DualRoundVideoDisplacementMap.neutral, count: side * side)
        let stepCount = depths.count
        let limit = CGFloat(side)
        texels.withUnsafeMutableBufferPointer { texelBuffer in
            depths.withUnsafeBufferPointer { depthBuffer in
                pulls.withUnsafeBufferPointer { pullBuffer in
                    points.withUnsafeBufferPointer { pointBuffer in
                        guard let output = texelBuffer.baseAddress, let depth = depthBuffer.baseAddress, let pull = pullBuffer.baseAddress, let outline = pointBuffer.baseAddress else {
                            return
                        }
                        var i = 0
                        while i < count {
                            let p = outline[i]
                            let previous = outline[i == 0 ? count - 1 : i - 1]
                            let next = outline[i == count - 1 ? 0 : i + 1]
                            i += 1
                            // The angles run clockwise on screen (y down): the outward normal is the tangent turned
                            // left.
                            let tx = next.x - previous.x
                            let ty = next.y - previous.y
                            let length = (tx * tx + ty * ty).squareRoot()
                            if length <= 1e-9 {
                                continue
                            }
                            let nx = ty / length
                            let ny = -tx / length
                            var k = 0
                            while k < stepCount {
                                let x = floor(p.x - nx * depth[k])
                                let y = floor(p.y - ny * depth[k])
                                if x >= 0.0 && y >= 0.0 && x < limit && y < limit {
                                    // Sampled further in: the offset points inwards, the full amount at the outline.
                                    let r = UInt32(floor(127.5 - 127.5 * nx * pull[k] + 0.5))
                                    let g = UInt32(floor(127.5 - 127.5 * ny * pull[k] + 0.5))
                                    output[Int(y) * side + Int(x)] = 0xFF0000FF | (r << 16) | (g << 8)
                                }
                                k += 1
                            }
                        }
                    }
                }
            }
        }
        return DualRoundVideoDisplacementMap.image(width: side, height: side, texels: texels)
    }
}
