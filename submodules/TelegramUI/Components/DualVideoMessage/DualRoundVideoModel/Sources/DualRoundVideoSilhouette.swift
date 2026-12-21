import Foundation
import CoreGraphics

extension DualRoundVideoLayout {
    /// The outline an item of diameter `scale` wears: the big circle the message's shape, the PiP round, in
    /// between (a swap) the shape taken on gradually. The compositor draws it, the silhouette cuts to it.
    public static func itemShape(scale: CGFloat, shape: DualRoundVideoShapeProfile) -> DualRoundVideoShapeProfile {
        let amount = Float(smoothstep(0.5, 0.95, scale))
        return shape.isCircle || amount <= 0.0 ? DualRoundVideoShapeProfile.circle : DualRoundVideoShapeProfile.circle.mixed(with: shape, amount)
    }

    /// The outline the compositor's alpha covers, as a path in `square`'s coordinates (y down; the circle's
    /// square, the canvas reaches past it): what the chat cuts the opaque file to.
    ///
    /// - While a sticker flip runs, only its sheet (the compositor draws nothing else then).
    /// - Otherwise every visible item: the big one in the shape (taken on gradually while a swap grows it), the
    ///   PiP round, both under their jelly.
    ///
    /// Every subpath winds the same way, so the non-zero rule fills their union.
    public func silhouette(in square: CGRect) -> CGPath {
        var polygons: [[CGPoint]] = []
        if let flip = self.stickerFlip {
            let main = DualRoundVideoLayout.mainItem
            let center = CGPoint(x: square.minX + main.center.x * square.width, y: square.minY + main.center.y * square.height)
            polygons = DualRoundVideoStickerFlipGeometry.silhouette(center: center, radius: main.radius * square.width, shape: self.shape, progress: flip.progress, direction: flip.direction)
        } else {
            for camera in self.orderedCameras {
                let item = self[camera]
                guard DualRoundVideoLayout.isDrawn(item) else {
                    continue
                }
                polygons.append(self.outline(of: item, in: square))
            }
        }
        let path = CGMutablePath()
        for polygon in polygons {
            DualRoundVideoLayout.add(polygon, to: path)
        }
        return path
    }

    /// The picture-in-picture as the compositor draws it over the big picture, in `square`'s coordinates (y down) as
    /// `silhouette(in:)`'s, and how opaque it is: the smaller circle while it lies over the bigger one. Nil with one
    /// camera, during a flip, and while the smaller lies under the bigger (a swap hands the layers over).
    public func pictureInPicture(in square: CGRect) -> (path: CGPath, alpha: CGFloat)? {
        guard self.stickerFlip == nil else {
            return nil
        }
        let order = self.orderedCameras
        let lower = self[order[0]]
        let upper = self[order[1]]
        guard DualRoundVideoLayout.isDrawn(lower), DualRoundVideoLayout.isDrawn(upper), upper.scale < lower.scale else {
            return nil
        }
        let path = CGMutablePath()
        DualRoundVideoLayout.add(self.outline(of: upper, in: square), to: path)
        return (path, min(1.0, upper.alpha))
    }

    /// Whether the compositor draws `item` (the view's thresholds too).
    private static func isDrawn(_ item: DualRoundVideoItemLayout) -> Bool {
        return item.alpha > 0.005 && item.scale > 0.005
    }

    /// `item`'s outline: the big one in the shape (taken on gradually while a swap grows it), the PiP round, under
    /// its jelly.
    private func outline(of item: DualRoundVideoItemLayout, in square: CGRect) -> [CGPoint] {
        let angles = (0 ..< 360).map { 2.0 * Double.pi * Double($0) / 360.0 }
        let shape = DualRoundVideoLayout.itemShape(scale: item.scale, shape: self.shape)
        let transform = DualRoundVideoLayout.affine(scale: item.scale, stretch: item.stretch)
        return shape.outlinePoints(center: .zero, radius: 0.5, offset: 0.0, angles: angles).map { point in
            let p = point.applying(transform)
            return CGPoint(x: square.minX + (item.center.x + p.x) * square.width, y: square.minY + (item.center.y + p.y) * square.height)
        }
    }

    /// Adds `polygon` with a positive signed area: every subpath winds the same way, so the non-zero rule fills their
    /// union.
    private static func add(_ polygon: [CGPoint], to path: CGMutablePath) {
        guard polygon.count >= 3 else {
            return
        }
        var area: CGFloat = 0.0
        for i in 0 ..< polygon.count {
            let a = polygon[i]
            let b = polygon[(i + 1) % polygon.count]
            area += a.x * b.y - b.x * a.y
        }
        path.addLines(between: area < 0.0 ? polygon.reversed() : polygon)
        path.closeSubpath()
    }
}

extension DualRoundVideoMetadata {
    /// The outline the message starts in (its layout at 0's silhouette), in `canvas`, the whole picture around the
    /// circle's square (y down): what a picture of the message at its start drawn over its canvas is cut to, as its
    /// thumbnail, which is flattened onto white.
    public func startOutline(inCanvas canvas: CGRect) -> CGPath {
        return self.makeReplay().layout(at: 0.0).silhouette(in: DualRoundVideoLayout.square(in: canvas))
    }
}
