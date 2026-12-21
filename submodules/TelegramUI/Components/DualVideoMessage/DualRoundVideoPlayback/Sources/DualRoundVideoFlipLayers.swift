import Foundation
import UIKit
import QuartzCore
import DualRoundVideoModel

/// The sticker flip drawn with the warp (iOS 26+), after the compositor's `StickerFlip`: each face is its flat picture
/// displaced by a map, one per step of the flip (`DualRoundVideoFlipFaceCache`), so that each point of the projected
/// sheet shows the face's point drawn there (`DualRoundVideoStickerFlipGeometry.Sheet`); gradients along the flip
/// direction light the sheet as the shader does, darker where it turns away; a soft shadow falls under the lifted sheet.
enum DualRoundVideoFlipLayers {
    struct Map {
        let image: CGImage
        /// The largest offset the map holds, in points: the filter's amount.
        let amount: CGFloat
    }

    /// A face's map is at most this many texels a side, as `SpaceWarpView`'s.
    static let maxMapSide = 128
    /// Samples of the inverse along the flip direction per map.
    private static let tableCount = 384

    /// The inverse along the flip direction through the centre, sampled: for a position along it, the flat face's `s`
    /// (mirrored for the back) and how much the sheet's depth scales the across coordinate there.
    private struct Table {
        let from: CGFloat
        let step: CGFloat
        let flatS: [CGFloat]
        let acrossScale: [CGFloat]

        @inline(__always)
        func lookup(_ along: CGFloat) -> (flatS: CGFloat, acrossScale: CGFloat) {
            let position = min(max((along - self.from) / self.step, 0.0), CGFloat(self.flatS.count - 1) - 0.0001)
            let index = Int(position)
            let w = position - CGFloat(index)
            return (self.flatS[index] + (self.flatS[index + 1] - self.flatS[index]) * w, self.acrossScale[index] + (self.acrossScale[index + 1] - self.acrossScale[index]) * w)
        }
    }

    /// The span of `along` positions (points from the sheet's centre) a canvas of `size` covers.
    private static func alongSpan(size: CGSize, sheet: DualRoundVideoStickerFlipGeometry.Sheet) -> (from: CGFloat, to: CGFloat) {
        var low = CGFloat.greatestFiniteMagnitude
        var high = -CGFloat.greatestFiniteMagnitude
        for corner in [CGPoint(x: 0.0, y: 0.0), CGPoint(x: size.width, y: 0.0), CGPoint(x: 0.0, y: size.height), CGPoint(x: size.width, y: size.height)] {
            let along = (corner.x - sheet.center.x) * sheet.along.x + (corner.y - sheet.center.y) * sheet.along.y
            low = min(low, along)
            high = max(high, along)
        }
        return (low, high)
    }

    private static func table(front: Bool, from: CGFloat, to: CGFloat, sheet: DualRoundVideoStickerFlipGeometry.Sheet) -> Table? {
        let count = self.tableCount
        let step = (to - from) / CGFloat(count - 1)
        let distance = DualRoundVideoStickerFlipGeometry.distance
        var flatS: [CGFloat] = []
        var acrossScale: [CGFloat] = []
        flatS.reserveCapacity(count)
        acrossScale.reserveCapacity(count)
        for i in 0 ..< count {
            let along = from + step * CGFloat(i)
            let point = CGPoint(x: sheet.center.x + sheet.along.x * along, y: sheet.center.y + sheet.along.y * along)
            guard let source = sheet.extendedSourcePoint(of: point, front: front) else {
                return nil
            }
            let flat = ((source.x - sheet.center.x) * sheet.along.x + (source.y - sheet.center.y) * sheet.along.y) / sheet.sheetRadius
            let z = DualRoundVideoStickerFlipGeometry.sheetPoint(front ? flat : -flat, profile: sheet.profile).z
            flatS.append(flat)
            // t = b · (distance − z) / distance; the map works in points, so the sheet's scale comes in too.
            acrossScale.append((distance - z) / distance / sheet.scale)
        }
        return Table(from: from, step: step, flatS: flatS, acrossScale: acrossScale)
    }

    struct Light {
        /// The gradient's ends (the canvas's extent along the flip direction) and its stops, evenly between them.
        let from: CGPoint
        let to: CGPoint
        /// Black's alpha where the sheet catches less light than flat (turned away).
        let darkness: [CGFloat]
        /// White's where it catches more, or shines.
        let gloss: [CGFloat]
    }

    /// The warp map of a face (`front`: the old face, where the sheet runs forwards) over a canvas of `size`, the
    /// sheet in its coordinates. Nil where the face shows nowhere.
    static func map(front: Bool, size: CGSize, sheet: DualRoundVideoStickerFlipGeometry.Sheet) -> Map? {
        return self.face(front: front, size: size, sheet: sheet, lightStops: 0)?.map
    }

    /// A face's map and, with `lightStops` ≥ 2, its light: one inverse table serves both.
    static func face(front: Bool, size: CGSize, sheet: DualRoundVideoStickerFlipGeometry.Sheet, lightStops: Int) -> (map: Map, light: Light?)? {
        #if DEBUG
        let start = CACurrentMediaTime()
        defer {
            NSLog("[DualRoundVideoFlipLayers] \(front ? "front" : "back") face \(self.maxMapSide)² in %.2f ms on \(Thread.isMainThread ? "main" : "background")", (CACurrentMediaTime() - start) * 1000.0)
        }
        #endif
        let span = self.alongSpan(size: size, sheet: sheet)
        guard size.width > 0.0, size.height > 0.0, let table = self.table(front: front, from: span.from, to: span.to, sheet: sheet) else {
            return nil
        }
        guard let map = self.map(front: front, size: size, sheet: sheet, table: table) else {
            return nil
        }
        let light = lightStops >= 2 ? self.light(front: front, span: span, sheet: sheet, table: table, stops: lightStops) : nil
        return (map, light)
    }

    private static func map(front: Bool, size: CGSize, sheet: DualRoundVideoStickerFlipGeometry.Sheet, table: Table) -> Map? {
        let side = self.maxMapSide
        let faces = DualRoundVideoStickerFlipGeometry.faces(center: sheet.center, radius: sheet.radius, shape: sheet.shape, progress: sheet.progress, direction: sheet.along)
        let polygons = front ? faces.front : faces.back
        guard !polygons.isEmpty else {
            return nil
        }
        // The amount covers the face and a couple of texels around it (what the face's edge blends with); texels
        // farther out are clamped. The inverse is extrapolated there, so counting them would make the amount huge and
        // the map's steps coarse.
        let texelWidth = size.width / CGFloat(side)
        let texelHeight = size.height / CGFloat(side)
        guard let coverage = self.coverage(polygons: polygons, side: side, texelSize: CGSize(width: texelWidth, height: texelHeight)) else {
            return nil
        }

        var offsets = [CGVector](repeating: CGVector(), count: side * side)
        var amount: CGFloat = 0.0
        let radius = sheet.sheetRadius
        for y in 0 ..< side {
            let py = (CGFloat(y) + 0.5) * texelHeight
            for x in 0 ..< side {
                let px = (CGFloat(x) + 0.5) * texelWidth
                let dx = px - sheet.center.x
                let dy = py - sheet.center.y
                let along = dx * sheet.along.x + dy * sheet.along.y
                let across = dx * sheet.across.x + dy * sheet.across.y
                let entry = table.lookup(along)
                let t = across * entry.acrossScale
                let sx = sheet.center.x + radius * entry.flatS * sheet.along.x + t * sheet.across.x
                let sy = sheet.center.y + radius * entry.flatS * sheet.along.y + t * sheet.across.y
                let offset = CGVector(dx: sx - px, dy: sy - py)
                offsets[y * side + x] = offset
                if coverage[y * side + x] != 0 {
                    amount = max(amount, abs(offset.dx), abs(offset.dy))
                }
            }
        }
        amount = max(amount, 0.5)
        var texels = [UInt32](repeating: DualRoundVideoDisplacementMap.neutral, count: side * side)
        for i in 0 ..< texels.count {
            texels[i] = DualRoundVideoDisplacementMap.texel(offsets[i], amount: amount)
        }
        guard let image = DualRoundVideoDisplacementMap.image(width: side, height: side, texels: texels) else {
            return nil
        }
        return Map(image: image, amount: amount)
    }

    /// The texels (rows top down) the polygons cover, grown by two texels.
    private static func coverage(polygons: [[CGPoint]], side: Int, texelSize: CGSize) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: side * side)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                return false
            }
            // The bitmap's first row is the context's top: points (y down) map onto it upside down.
            context.translateBy(x: 0.0, y: CGFloat(side))
            context.scaleBy(x: 1.0 / texelSize.width, y: -1.0 / texelSize.height)
            let path = CGMutablePath()
            for polygon in polygons where polygon.count >= 3 {
                path.addLines(between: polygon)
                path.closeSubpath()
            }
            context.setFillColor(gray: 1.0, alpha: 1.0)
            context.setStrokeColor(gray: 1.0, alpha: 1.0)
            context.addPath(path)
            context.fillPath()
            context.addPath(path)
            context.setLineWidth(4.0 * max(texelSize.width, texelSize.height))
            context.strokePath()
            return true
        }
        return drawn ? bytes : nil
    }

    // MARK: Light

    /// The shader's light, from the top left in front of the screen (y up).
    private static let lightScreen: (x: CGFloat, y: CGFloat, z: CGFloat) = {
        let x: CGFloat = -0.45
        let y: CGFloat = 0.55
        let z: CGFloat = 0.75
        let length = sqrt(x * x + y * y + z * z)
        return (x / length, y / length, z / length)
    }()

    /// Shade along the flip direction for a face, as the shader lights the sheet (Lambert from the top left,
    /// normalised so a flat sheet keeps its colours, less light where it turns away, a gloss on the bend).
    private static func light(front: Bool, span: (from: CGFloat, to: CGFloat), sheet: DualRoundVideoStickerFlipGeometry.Sheet, table: Table, stops: Int) -> Light {
        // The light in the sheet's frame (along, up); the layout's direction is y down, the light's y up.
        let lightAlong = self.lightScreen.x * sheet.along.x - self.lightScreen.y * sheet.along.y
        let lightUp = self.lightScreen.z
        // The halfway vector between the light and the viewer; its across part only lengthens it.
        let halfLength = sqrt(self.lightScreen.x * self.lightScreen.x + self.lightScreen.y * self.lightScreen.y + (lightUp + 1.0) * (lightUp + 1.0))
        let halfAlong = lightAlong / halfLength
        let halfUp = (lightUp + 1.0) / halfLength
        let flat = 0.45 + 0.55 * lightUp

        var darkness: [CGFloat] = []
        var gloss: [CGFloat] = []
        for i in 0 ..< stops {
            let along = span.from + (span.to - span.from) * CGFloat(i) / CGFloat(stops - 1)
            let s = table.lookup(along).flatS * (front ? 1.0 : -1.0)
            let angle = self.angle(at: s, profile: sheet.profile)
            // The surface's normal (along, up); the back's points the other way.
            let sign: CGFloat = front ? 1.0 : -1.0
            let normalAlong = -sin(angle) * sign
            let normalUp = cos(angle) * sign
            let diffuse = max(normalAlong * lightAlong + normalUp * lightUp, 0.0)
            let facing = min(max(normalUp, 0.0), 1.0)
            let shade = (0.45 + 0.55 * diffuse) / flat * (0.72 + 0.28 * self.smoothstep(0.0, 0.55, facing))
            let tilt = self.smoothstep(0.02, 0.3, 1.0 - facing)
            let specular = pow(max(normalAlong * halfAlong + normalUp * halfUp, 0.0), 28.0) * tilt * 0.45
            darkness.append(min(max(1.0 - shade, 0.0), 1.0))
            gloss.append(min(max(shade - 1.0 + specular, 0.0), 1.0))
        }
        let from = CGPoint(x: sheet.center.x + sheet.along.x * span.from, y: sheet.center.y + sheet.along.y * span.from)
        let to = CGPoint(x: sheet.center.x + sheet.along.x * span.to, y: sheet.center.y + sheet.along.y * span.to)
        return Light(from: from, to: to, darkness: darkness, gloss: gloss)
    }

    private static func angle(at s: CGFloat, profile: [DualRoundVideoStickerFlipGeometry.Sample]) -> CGFloat {
        let count = profile.count
        let position = (min(max(s, -1.0), 1.0) + 1.0) * 0.5 * CGFloat(count - 1)
        let index = min(Int(position), count - 2)
        let w = position - CGFloat(index)
        return profile[index].angle + (profile[index + 1].angle - profile[index].angle) * w
    }

    private static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(max((x - edge0) / (edge1 - edge0), 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }
}
