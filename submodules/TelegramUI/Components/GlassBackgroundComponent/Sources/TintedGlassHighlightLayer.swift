import Foundation
import UIKit
import Display

/// The light of a tinted glass control, drawn where real glass cannot go (inside a field's glass, where glass nested in
/// glass shows nothing): a soft sheen over the upper part, a faint glow along the bottom edge where the light comes
/// through, and a thin rim that catches the light at the top and, less, at the bottom. It goes over the control's fill
/// and under its glyph; the owner frames it as it frames the fill.
public final class TintedGlassHighlightLayer: SimpleLayer {
    private let sheenClipLayer: SimpleLayer
    private let sheenLayer: SimpleGradientLayer
    private let rimLayer: SimpleGradientLayer
    private let rimMaskLayer: SimpleLayer

    override public init() {
        self.sheenClipLayer = SimpleLayer()
        self.sheenClipLayer.masksToBounds = true
        self.sheenLayer = SimpleGradientLayer()
        self.sheenLayer.colors = [
            UIColor(white: 1.0, alpha: 0.2).cgColor,
            UIColor(white: 1.0, alpha: 0.06).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor,
            UIColor(white: 1.0, alpha: 0.08).cgColor
        ]
        self.sheenLayer.locations = [0.0, 0.32, 0.58, 0.8, 1.0]
        self.sheenLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.sheenLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        self.rimLayer = SimpleGradientLayer()
        self.rimLayer.colors = [
            UIColor(white: 1.0, alpha: 0.8).cgColor,
            UIColor(white: 1.0, alpha: 0.12).cgColor,
            UIColor(white: 1.0, alpha: 0.42).cgColor
        ]
        self.rimLayer.locations = [0.0, 0.55, 1.0]
        self.rimLayer.startPoint = CGPoint(x: 0.3, y: 0.0)
        self.rimLayer.endPoint = CGPoint(x: 0.7, y: 1.0)
        self.rimMaskLayer = SimpleLayer()
        self.rimMaskLayer.borderColor = UIColor.black.cgColor
        self.rimMaskLayer.borderWidth = 2.0 / UIScreenScale
        self.rimLayer.mask = self.rimMaskLayer

        super.init()

        self.addSublayer(self.sheenClipLayer)
        self.sheenClipLayer.addSublayer(self.sheenLayer)
        self.addSublayer(self.rimLayer)
    }

    override public init(layer: Any) {
        self.sheenClipLayer = SimpleLayer()
        self.sheenLayer = SimpleGradientLayer()
        self.rimLayer = SimpleGradientLayer()
        self.rimMaskLayer = SimpleLayer()
        super.init(layer: layer)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Lays the light out over a control of `size` (its own frame is the owner's); `cornerRadius` nil: a capsule.
    public func update(size: CGSize, cornerRadius: CGFloat? = nil, transition: ContainedViewLayoutTransition) {
        let bounds = CGRect(origin: CGPoint(), size: size)
        let radius = cornerRadius ?? min(size.width, size.height) * 0.5
        transition.updateFrame(layer: self.sheenClipLayer, frame: bounds)
        transition.updateCornerRadius(layer: self.sheenClipLayer, cornerRadius: radius)
        transition.updateFrame(layer: self.sheenLayer, frame: bounds)
        transition.updateFrame(layer: self.rimLayer, frame: bounds)
        transition.updateFrame(layer: self.rimMaskLayer, frame: bounds)
        transition.updateCornerRadius(layer: self.rimMaskLayer, cornerRadius: radius)
    }
}
