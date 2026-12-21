import Foundation
import UIKit
import QuartzCore
import DualRoundVideoModel

/// The glass rim's lines in layers, after `GlassDisc` (whose Metal pass the recording screen and the preview image
/// draw): a crisp bright contour along the outline, strongest at the top left with a little light at the bottom right,
/// a faint second line just inside it, and the outermost band a touch darker. The refraction comes from the warp
/// (Task 6); these are approximations, not the shader's pixels.
///
/// Lives in an item layer: its bounds are the item's canvas square at the main circle's size, the outline's radius
/// `radius` around their centre. Rebuilt only when the outline or the size changes.
final class DualRoundVideoGlassOverlay {
    let layer = CALayer()
    private let darkBand = CAShapeLayer()
    private let contour = CAGradientLayer()
    private let contourMask = CAShapeLayer()
    private let innerLine = CAGradientLayer()
    private let innerLineMask = CAShapeLayer()

    private var key: (shape: DualRoundVideoShapeProfile, bounds: CGRect, radius: CGFloat)?

    /// `GlassDisc.band`, `GlassDisc`'s contour (`radius · 0.0085`): relative to the circle's radius.
    private static let band: CGFloat = 0.017
    private static let contourWidth: CGFloat = 0.0085
    /// Colour stops around the outline for the light's direction.
    private static let lightSteps = 72

    init() {
        self.darkBand.fillColor = nil
        self.darkBand.strokeColor = UIColor(white: 0.0, alpha: 0.066).cgColor
        self.layer.addSublayer(self.darkBand)

        for (gradient, mask) in [(self.contour, self.contourMask), (self.innerLine, self.innerLineMask)] {
            gradient.type = .conic
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1.0, y: 0.5)
            mask.fillColor = nil
            mask.strokeColor = UIColor.white.cgColor
            gradient.mask = mask
            self.layer.addSublayer(gradient)
        }
        self.contour.colors = Self.lightColors(alpha: { key, back in 0.88 * (0.2 + 0.8 * key + 0.28 * back) })
        self.innerLine.colors = Self.lightColors(alpha: { key, _ in 0.2 * (0.35 + 0.65 * key) })
    }

    /// The overlay for an outline of `shape` and `radius` centred in `bounds`; nil hides it (a flip's sheet has no rim
    /// yet).
    func update(shape: DualRoundVideoShapeProfile?, bounds: CGRect, radius: CGFloat) {
        guard let shape, radius > 0.0 else {
            self.layer.isHidden = true
            return
        }
        self.layer.isHidden = false
        if let key = self.key, key.shape == shape, key.bounds == bounds, key.radius == radius {
            return
        }
        self.key = (shape, bounds, radius)

        self.layer.frame = bounds
        let center = CGPoint(x: bounds.midX - bounds.minX, y: bounds.midY - bounds.minY)
        let local = CGRect(origin: .zero, size: bounds.size)
        let contour = max(0.5, radius * Self.contourWidth)
        let band = radius * Self.band

        // The outer half of the band carries nearly all of the shader's darkening (`0.14 · s³`).
        self.darkBand.frame = local
        self.darkBand.lineWidth = band / 2.0
        self.darkBand.path = Self.ring(shape: shape, center: center, radius: radius, inset: band / 4.0)

        self.contour.frame = local
        self.contourMask.frame = local
        self.contourMask.lineWidth = contour
        self.contourMask.path = Self.ring(shape: shape, center: center, radius: radius, inset: contour / 2.0)

        self.innerLine.frame = local
        self.innerLineMask.frame = local
        self.innerLineMask.lineWidth = contour
        self.innerLineMask.path = Self.ring(shape: shape, center: center, radius: radius, inset: contour * 2.4)
    }

    /// A closed curve `inset` inside the outline.
    private static func ring(shape: DualRoundVideoShapeProfile, center: CGPoint, radius: CGFloat, inset: CGFloat) -> CGPath {
        return shape.outlinePath(center: center, radius: radius, offset: -inset, start: 0.0, sweep: 2.0 * .pi, closed: true)
    }

    /// White at the shader's highlight alpha around the outline, from the conic gradient's start (+x) clockwise on
    /// screen. `key` is the light from the top left, `back` the faint one from the bottom right.
    private static func lightColors(alpha: (CGFloat, CGFloat) -> CGFloat) -> [CGColor] {
        return (0 ... self.lightSteps).map { step in
            let angle = 2.0 * CGFloat.pi * CGFloat(step) / CGFloat(self.lightSteps)
            // The outward direction on screen (y down).
            let direction = CGPoint(x: cos(angle), y: sin(angle))
            let key = pow(max(0.0, -0.7071 * direction.x - 0.7071 * direction.y), 1.4)
            let back = pow(max(0.0, 0.7071 * direction.x + 0.7071 * direction.y), 2.0)
            return UIColor(white: 1.0, alpha: min(1.0, alpha(key, back))).cgColor
        }
    }
}
