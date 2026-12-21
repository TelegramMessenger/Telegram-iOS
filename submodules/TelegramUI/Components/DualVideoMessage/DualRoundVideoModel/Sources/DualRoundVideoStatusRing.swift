import Foundation
import CoreGraphics

extension DualRoundVideoLayout {
    /// The chat's playback overlay ring for this layout (Telegram's round video ring: the progress, the seek track and
    /// its handle), in `square` (the circle's square, y down): a curve `inset` inside the big shape's outline around the
    /// main slot, from `from` to `through` (fractions of a turn, clockwise from 12 o'clock), as points evenly spaced by
    /// angle. On a circle it is the circle ring's arc. On a shape it keeps that distance all the way
    /// (`DualRoundVideoShapeProfile.outlinePoints`), and it keeps to the main outline over the picture-in-picture, as the
    /// prototype's rings do.
    public func statusRing(in square: CGRect, inset: CGFloat, from: CGFloat, through: CGFloat) -> [CGPoint] {
        let start = -Double.pi / 2.0 + 2.0 * Double.pi * Double(from)
        let sweep = 2.0 * Double.pi * Double(max(0.0, through - from))
        let steps = max(1, Int(ceil(sweep / (2.0 * Double.pi) * 720.0)))
        let angles = (0 ... steps).map { start + sweep * Double($0) / Double(steps) }
        let radius = square.width / 2.0
        return self.shape.outlinePoints(center: CGPoint(x: square.midX, y: square.midY), radius: radius, offset: -min(inset, radius - 0.5), angles: angles)
    }
}
