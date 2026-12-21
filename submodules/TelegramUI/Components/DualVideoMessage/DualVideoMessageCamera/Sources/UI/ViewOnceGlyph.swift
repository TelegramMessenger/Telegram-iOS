import CoreGraphics

/// Telegram's "play once" glyph (`Media Gallery/ViewOnce` ⇄ `ViewOnceEnabled`): its geometry in a 30 pt box (y down).
/// Off, a "1" in a ring that is whole on its left and breaks up into dashes on its right, fainter and fainter upwards
/// (time running out); on, a disc with the "1" cut out of it. Drawn live by `ViewOnceIconView`, which turns one into the
/// other. The lines are the camera icons' (1.66 pt); the "1" is Telegram's own (the filled icon's), so the disc is
/// exactly theirs.
@available(iOS 17.0, *)
enum ViewOnceGlyph {
    static let size = CGSize(width: 30.0, height: 30.0)
    static let radius: CGFloat = 10.0
    static let lineWidth: CGFloat = 1.66

    /// A piece of the ring: where it lies once the ring has closed (degrees, clockwise from three o'clock) and the part of
    /// it shown while open.
    struct Segment {
        let range: ClosedRange<CGFloat>
        let shown: ClosedRange<CGFloat>
        let opacity: Float

        var shownStart: CGFloat {
            return (self.shown.lowerBound - self.range.lowerBound) / (self.range.upperBound - self.range.lowerBound)
        }

        var shownEnd: CGFloat {
            return (self.shown.upperBound - self.range.lowerBound) / (self.range.upperBound - self.range.lowerBound)
        }
    }

    /// The whole part (the left half and a little past it at the top and the bottom), then the dashes every 30° on the
    /// right, from its lower end upwards: 8° long and their round caps, each one fainter. Closed, each reaches halfway
    /// to its neighbours, so together they are one ring.
    static let segments: [Segment] = {
        var segments = [Segment(range: 75.28 ... 284.72, shown: 86.56 ... 273.44, opacity: 1.0)]
        for (index, angle) in [60.0, 30.0, 0.0, -30.0, -60.0].map({ CGFloat($0) }).enumerated() {
            segments.append(Segment(range: angle - 15.0 ... angle + 15.0, shown: angle - 4.0 ... angle + 4.0, opacity: 1.0 - 0.2 * Float(index)))
        }
        return segments
    }()

    static var center: CGPoint {
        return CGPoint(x: self.size.width / 2.0, y: self.size.height / 2.0)
    }

    /// A segment's arc over the whole of its place (degrees `range`).
    static func arc(_ range: ClosedRange<CGFloat>) -> CGPath {
        let path = CGMutablePath()
        // (y down: clockwise on screen is CG's counterclockwise.)
        path.addArc(center: self.center, radius: self.radius, startAngle: range.lowerBound * .pi / 180.0, endAngle: range.upperBound * .pi / 180.0, clockwise: false)
        return path
    }

    /// The disc the ring fills into: its rim at `rim`, its hole at `hole` (even-odd; the same: nothing).
    static func discPath(rim: CGFloat, hole: CGFloat) -> CGPath {
        let center = self.center
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: center.x - rim, y: center.y - rim, width: 2.0 * rim, height: 2.0 * rim))
        // (Never quite closed: an ellipse in an empty rect may be left out, and the paths must match to animate.)
        let hole = max(hole, 0.01)
        path.addEllipse(in: CGRect(x: center.x - hole, y: center.y - hole, width: 2.0 * hole, height: 2.0 * hole))
        return path
    }

    /// The full disc's rim.
    static var fullRim: CGFloat {
        return self.radius + self.lineWidth / 2.0
    }

    /// The ring's fill and the "1" as one even-odd shape: the fill between `rim` and `hole`, and the "1" — ink where the
    /// fill isn't (off: none), a hole where it is (on: all of it). In between, the fill's edge turns the "1" inside out
    /// where it passes, and the "1" is never gone.
    static func figure(rim: CGFloat, hole: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addPath(self.discPath(rim: rim, hole: hole))
        path.addPath(self.onePath)
        return path
    }

    /// Telegram's "1".
    static let onePath: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 14.945313, y: 19.248047))
        path.addCurve(to: CGPoint(x: 15.813477, y: 20.136719), control1: CGPoint(x: 14.945313, y: 19.78125), control2: CGPoint(x: 15.300781, y: 20.136719))
        path.addCurve(to: CGPoint(x: 16.681641, y: 19.248047), control1: CGPoint(x: 16.326172, y: 20.136719), control2: CGPoint(x: 16.681641, y: 19.78125))
        path.addLine(to: CGPoint(x: 16.681641, y: 10.983398))
        path.addCurve(to: CGPoint(x: 15.683594, y: 9.999023), control1: CGPoint(x: 16.681641, y: 10.375), control2: CGPoint(x: 16.305664, y: 9.999023))
        path.addCurve(to: CGPoint(x: 14.603516, y: 10.368164), control1: CGPoint(x: 15.314453, y: 9.999023), control2: CGPoint(x: 15.041016, y: 10.060547))
        path.addLine(to: CGPoint(x: 12.586914, y: 11.783203))
        path.addCurve(to: CGPoint(x: 12.183594, y: 12.466797), control1: CGPoint(x: 12.292969, y: 11.988281), control2: CGPoint(x: 12.183594, y: 12.193359))
        path.addCurve(to: CGPoint(x: 12.819336, y: 13.123047), control1: CGPoint(x: 12.183594, y: 12.856445), control2: CGPoint(x: 12.450195, y: 13.123047))
        path.addCurve(to: CGPoint(x: 13.318359, y: 12.952148), control1: CGPoint(x: 13.010742, y: 13.123047), control2: CGPoint(x: 13.147461, y: 13.075195))
        path.addLine(to: CGPoint(x: 14.911133, y: 11.844727))
        path.addLine(to: CGPoint(x: 14.945313, y: 11.844727))
        path.closeSubpath()
        return path
    }()
}
