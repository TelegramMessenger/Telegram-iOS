import Foundation
import UIKit
import Display

/// Magic sparkles on the send button while the chat rewrites what is sent with AI ("Always use in this chat"): the AI
/// glyph's sparkles, gathered around the paper plane. At rest they breathe slowly, one after the other, and a small
/// one now and then winks between them; while a message is being rewritten they flare in turn with a glow, the way the
/// Enhance control's icon does. They come in out of nothing with a little turn and go the same way.
public final class ChatInputDictationSendSparklesView: UIView {
    private struct Sparkle {
        /// From the glyph's center.
        let offset: CGPoint
        let radius: CGFloat
    }

    /// Two sparkles off the plane's tail and nose, and the wink between them (in points, around the glyph's center).
    private static let sparkles: [Sparkle] = [
        Sparkle(offset: CGPoint(x: -9.4, y: -8.6), radius: 3.3),
        Sparkle(offset: CGPoint(x: 9.6, y: 8.4), radius: 2.4),
        Sparkle(offset: CGPoint(x: -10.6, y: 3.2), radius: 1.6)
    ]
    private static let restDuration: Double = 3.2
    private static let activeDuration: Double = 1.3

    /// Each sparkle sits in a holder that comes and goes; the sparkle itself breathes in it.
    private let holderLayers: [SimpleLayer]
    private let sparkleLayers: [SimpleShapeLayer]
    private var color: UIColor?
    private var isActive = false
    public private(set) var isShown = false

    override public init(frame: CGRect) {
        self.holderLayers = ChatInputDictationSendSparklesView.sparkles.map { _ in SimpleLayer() }
        self.sparkleLayers = ChatInputDictationSendSparklesView.sparkles.map { _ in SimpleShapeLayer() }

        super.init(frame: frame)

        self.isUserInteractionEnabled = false
        for (index, sparkle) in ChatInputDictationSendSparklesView.sparkles.enumerated() {
            let holder = self.holderLayers[index]
            let layer = self.sparkleLayers[index]
            // Sparkle space: its center is the origin, so it scales and turns about it.
            let bounds = CGRect(x: -sparkle.radius, y: -sparkle.radius, width: sparkle.radius * 2.0, height: sparkle.radius * 2.0)
            holder.bounds = bounds
            holder.opacity = 0.0
            layer.bounds = bounds
            layer.position = CGPoint()
            let path = chatInputDictationSparklePath(radius: sparkle.radius)
            layer.path = path
            layer.shadowPath = path
            layer.shadowOffset = CGSize()
            layer.shadowRadius = 2.0
            layer.shadowOpacity = 0.0
            // The wink shows only through its loop.
            layer.opacity = index == 2 ? 0.0 : 1.0
            holder.addSublayer(layer)
            self.layer.addSublayer(holder)
        }
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        // Infinite animations are dropped when a layer leaves the window.
        if self.window != nil, self.isShown {
            self.startLoop()
        }
    }

    /// `glyphCenter` is the send glyph's center in the view.
    public func update(size: CGSize, color: UIColor, glyphCenter: CGPoint) {
        if self.color != color {
            self.color = color
            for layer in self.sparkleLayers {
                layer.fillColor = color.cgColor
                layer.shadowColor = color.cgColor
            }
            // The glow's strength follows the color.
            if self.isShown {
                self.startLoop()
            }
        }
        for (layer, sparkle) in zip(self.holderLayers, ChatInputDictationSendSparklesView.sparkles) {
            layer.position = CGPoint(x: glyphCenter.x + sparkle.offset.x, y: glyphCenter.y + sparkle.offset.y)
        }
    }

    public func setShown(_ isShown: Bool, animated: Bool) {
        if self.isShown == isShown {
            return
        }
        self.isShown = isShown
        for (index, layer) in self.holderLayers.enumerated() {
            let presentationOpacity = layer.presentation()?.opacity ?? layer.opacity
            layer.removeAllAnimations()
            if isShown {
                layer.opacity = 1.0
                if animated {
                    let delay = Double(index) * 0.08
                    let scale = CASpringAnimation(keyPath: "transform.scale")
                    scale.fromValue = 0.01 as NSNumber
                    scale.toValue = 1.0 as NSNumber
                    scale.stiffness = 380.0
                    scale.damping = 15.0
                    scale.duration = scale.settlingDuration
                    scale.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
                    scale.fillMode = .backwards
                    layer.add(scale, forKey: "appear-scale")
                    let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
                    rotation.fromValue = (-CGFloat.pi * 0.5) as NSNumber
                    rotation.toValue = 0.0 as NSNumber
                    rotation.duration = 0.45
                    rotation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    rotation.beginTime = scale.beginTime
                    rotation.fillMode = .backwards
                    layer.add(rotation, forKey: "appear-rotation")
                    let alpha = CABasicAnimation(keyPath: "opacity")
                    alpha.fromValue = 0.0 as NSNumber
                    alpha.toValue = 1.0 as NSNumber
                    alpha.duration = 0.18
                    alpha.beginTime = scale.beginTime
                    alpha.fillMode = .backwards
                    layer.add(alpha, forKey: "appear-opacity")
                }
            } else {
                layer.opacity = 0.0
                if animated {
                    layer.animateAlpha(from: CGFloat(presentationOpacity), to: 0.0, duration: 0.2)
                    layer.animateScale(from: 1.0, to: 0.01, duration: 0.24, removeOnCompletion: false, completion: { [weak self, weak layer] _ in
                        if let self, !self.isShown {
                            layer?.removeAnimation(forKey: "transform.scale")
                            self.stopLoop()
                        }
                    })
                }
            }
        }
        if isShown {
            self.startLoop()
        } else if !animated {
            self.stopLoop()
        }
    }

    /// Faster, brighter flares while a message is being rewritten.
    public func setActive(_ isActive: Bool) {
        if self.isActive == isActive {
            return
        }
        self.isActive = isActive
        if self.isShown {
            self.startLoop()
        }
    }

    private func stopLoop() {
        for layer in self.sparkleLayers {
            for keyPath in ["transform.scale", "opacity", "shadowOpacity"] {
                layer.removeAnimation(forKey: "loop-\(keyPath)")
            }
        }
    }

    private func startLoop() {
        self.stopLoop()
        if UIAccessibility.isReduceMotionEnabled && !self.isActive {
            return
        }
        var white: CGFloat = 1.0
        self.color?.getWhite(&white, alpha: nil)
        // A light sparkle shines as it flares; a dark one only softens at its edges.
        let glow = (0.25 + 0.6 * white) * (self.isActive ? 1.0 : 0.6)

        typealias Track = (keyTimes: [Double], scale: [CGFloat], opacity: [CGFloat], glow: [CGFloat])
        let duration: Double
        let main: Track
        let wink: Track
        if self.isActive {
            duration = ChatInputDictationSendSparklesView.activeDuration
            main = ([0.0, 0.4, 0.62, 1.0], [1.0, 0.55, 1.22, 1.0], [1.0, 0.4, 1.0, 1.0], [0.0, 0.0, glow, 0.0])
            wink = ([0.0, 0.25, 0.42, 0.62, 1.0], [0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0, glow, 0.0, 0.0])
        } else {
            // Breathing: a slow dip and a soft swell past the size, the wink only in the second half of every
            // other breath of the large one.
            duration = ChatInputDictationSendSparklesView.restDuration
            main = ([0.0, 0.35, 0.55, 0.75, 1.0], [1.0, 0.72, 1.1, 1.0, 1.0], [1.0, 0.55, 1.0, 1.0, 1.0], [0.0, 0.0, glow, 0.0, 0.0])
            wink = ([0.0, 0.5, 0.6, 0.72, 1.0], [0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 0.9, 0.0, 0.0], [0.0, 0.0, glow, 0.0, 0.0])
        }
        let tracks: [(Track, Double)] = [(main, 0.0), (main, duration * 0.5), (wink, duration * 0.23)]
        for (layer, (track, offset)) in zip(self.sparkleLayers, tracks) {
            for (keyPath, values) in [("transform.scale", track.scale), ("opacity", track.opacity), ("shadowOpacity", track.glow)] {
                let animation = CAKeyframeAnimation(keyPath: keyPath)
                animation.values = values.map { $0 as NSNumber }
                animation.keyTimes = track.keyTimes.map { $0 as NSNumber }
                animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: values.count - 1)
                animation.duration = duration
                animation.timeOffset = offset
                animation.repeatCount = .infinity
                layer.add(animation, forKey: "loop-\(keyPath)")
            }
        }
    }
}
