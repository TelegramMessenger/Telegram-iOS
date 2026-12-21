import UIKit

/// The "play once" glyph (`ViewOnceGlyph`), live: it turns on and off by itself, with a bounce, as the island's glass
/// gives one under a tap (on the camera screen, as the island's fire passes its middle: `ViewOnceFire`).
///
/// Turning on, the dashes close up into the ring one after another, up from its whole end, and the ring fills in towards
/// the middle. The "1" never goes ("1 не должна пропадать и появляться"): wherever the fill passes over it, it is cut
/// out of the fill instead of drawn — it turns inside out under the fill's edge, ink to hole, its ends first. Turning
/// off, the other way round: the fill empties out from the middle, the "1" turning back into ink as it goes, and the ring
/// breaks up again from the top down.
@available(iOS 17.0, *)
final class ViewOnceIconView: UIView {
    /// The drawing's box (any other size scales it).
    static let size = ViewOnceGlyph.size

    private(set) var isOn = false

    private let segments: [CAShapeLayer]
    /// The ring's fill and the "1", one even-odd shape (`ViewOnceGlyph.figure`): the "1" is ink where the fill isn't and
    /// a hole where it is.
    private let figure = CAShapeLayer()

    override init(frame: CGRect) {
        self.segments = ViewOnceGlyph.segments.map { segment in
            let layer = CAShapeLayer()
            layer.path = ViewOnceGlyph.arc(segment.range)
            layer.fillColor = nil
            layer.lineWidth = ViewOnceGlyph.lineWidth
            layer.lineCap = .round
            layer.strokeStart = segment.shownStart
            layer.strokeEnd = segment.shownEnd
            layer.opacity = segment.opacity
            return layer
        }
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        for layer in self.segments {
            self.layer.addSublayer(layer)
        }
        self.figure.fillRule = .evenOdd
        self.figure.path = ViewOnceGlyph.figure(rim: ViewOnceGlyph.radius, hole: ViewOnceGlyph.radius)
        self.layer.addSublayer(self.figure)
        self.updateColors()
        self.registerForTraitChanges(UIView.themeTraits) { (self: ViewOnceIconView, _) in
            self.updateColors()
        }
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        self.updateColors()
    }

    /// A new ink, crossfaded from what is on screen (the white glyph going dark as the island's fire goes out under it).
    func setInk(_ color: UIColor, duration: Double, timing: CAMediaTimingFunctionName = .easeInEaseOut) {
        let shown = (self.segments + [self.figure]).map { layer in
            (layer, layer.presentation()?.strokeColor, layer.presentation()?.fillColor)
        }
        self.tintColor = color
        for (layer, stroke, fill) in shown {
            for (keyPath, from, to) in [("strokeColor", stroke, layer.strokeColor), ("fillColor", fill, layer.fillColor)] {
                guard let from, let to else {
                    continue
                }
                let animation = CABasicAnimation(keyPath: keyPath)
                animation.fromValue = from
                animation.toValue = to
                animation.duration = duration
                animation.timingFunction = CAMediaTimingFunction(name: timing)
                layer.add(animation, forKey: keyPath)
            }
        }
    }

    private func updateColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let ink = self.themed(self.tintColor)
        for layer in self.segments {
            layer.strokeColor = ink
        }
        self.figure.fillColor = ink
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The drawing in its box in the middle, scaled to the view.
        let box = Self.size
        let scale = min(self.bounds.width / box.width, self.bounds.height / box.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in self.segments + [self.figure] {
            layer.bounds = CGRect(origin: .zero, size: box)
            layer.position = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
            layer.transform = CATransform3DMakeScale(scale, scale, 1.0)
        }
        CATransaction.commit()
    }

    /// On: the dashes close up into the ring and it fills in, the "1" turning inside out under the fill. Off: the fill
    /// empties out to the rim, the "1" turning back, and the ring breaks up again. From wherever it is (a quick tap back
    /// turns it round midway).
    func setOn(_ on: Bool, animated: Bool) {
        guard on != self.isOn else {
            return
        }
        self.isOn = on
        let closing = CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.3, 1.0)
        let filling = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.25, 1.0)
        let time = { (delay: Double) in animated ? delay : 0.0 }
        let count = self.segments.count
        for (index, layer) in self.segments.enumerated() {
            let segment = ViewOnceGlyph.segments[index]
            let delay = time((on ? 0.0 : 0.16) + 0.03 * Double(on ? index : count - 1 - index))
            let duration = time(0.22)
            Self.set(layer, "strokeStart", to: on ? 0.0 : segment.shownStart, duration: duration, delay: delay, timing: closing)
            Self.set(layer, "strokeEnd", to: on ? 1.0 : segment.shownEnd, duration: duration, delay: delay, timing: closing)
            Self.set(layer, "opacity", to: on ? 1.0 : segment.opacity, duration: duration, delay: delay, timing: closing)
        }
        // (The fill's edge sweeps over the "1" in the last half of its way in, and the first half of its way out.)
        let full = ViewOnceGlyph.figure(rim: ViewOnceGlyph.fullRim, hole: 0.0)
        let empty = ViewOnceGlyph.figure(rim: ViewOnceGlyph.radius, hole: ViewOnceGlyph.radius)
        Self.set(self.figure, "path", to: on ? full : empty, duration: time(on ? 0.34 : 0.3), delay: time(on ? 0.05 : 0.0), timing: filling)
        if animated {
            // A bounce as it turns, as the island's glass gives one under a tap: out, a touch back past where it was, and
            // settled — either way.
            Nudge.add("transform.scale", peak: on ? 0.2 : 0.15, to: self.layer, stiffness: 400.0, damping: 18.0)
        }
    }

    /// Sets the layer's value and, with a duration, animates there from what is on screen now — eased, or with a spring
    /// (`bounce`, its duration perceptual) that may carry it a little past.
    private static func set(_ layer: CALayer, _ keyPath: String, to value: Any, duration: Double, delay: Double, timing: CAMediaTimingFunction? = nil, bounce: CGFloat? = nil) {
        let shown = layer.presentation()?.value(forKeyPath: keyPath)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: keyPath)
        CATransaction.commit()
        guard duration > 0.0, let shown else {
            layer.removeAnimation(forKey: keyPath)
            return
        }
        let animation: CABasicAnimation
        if let bounce {
            let spring = CASpringAnimation(perceptualDuration: duration, bounce: bounce)
            spring.duration = spring.settlingDuration
            animation = spring
        } else {
            animation = CABasicAnimation(keyPath: keyPath)
            animation.duration = duration
            animation.timingFunction = timing
        }
        animation.keyPath = keyPath
        animation.fromValue = shown
        animation.toValue = value
        animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        animation.fillMode = .backwards
        layer.add(animation, forKey: keyPath)
    }
}
