import Foundation
import CoreGraphics
import QuartzCore

/// How the two passes of a zoom fade over the transition's progress (0 at the source level, 1 at the target).
public enum GridZoomFade: Equatable {
    /// The denser grid stays opaque under the sparser one, which fades with progress; the denser one fades out only
    /// past `start` of the sparser one's opacity. Right for opaque cells (photos), which hide the grid beneath.
    case denseUnderSparse(start: CGFloat)
    /// Only the outgoing pass is visible up to `lower` and only the incoming one from `upper`; between them they swap
    /// on one smoothstep (outgoing `1 - s`, incoming `s`, summing to 1, so no empty frame). Right for transparent cells
    /// (stickers, emoji), where two grids at partial opacity read as a double exposure. Symmetric in direction.
    case window(lower: CGFloat, upper: CGFloat)

    /// Today's curve, which every user that does not choose one keeps.
    public static let standard: GridZoomFade = .denseUnderSparse(start: GridZoomTransition.denseFadeStart)
}

public final class GridZoomTransition {
    public static let duration: CFTimeInterval = 0.35
    public static let denseFadeStart: CGFloat = 0.75

    public let sourceColumns: Int
    public let targetColumns: Int
    public let fade: GridZoomFade
    private let outgoing: CALayer
    private let incoming: CALayer
    private let anchorPoint: CGPoint
    private let scale: CGFloat
    public private(set) var progress: CGFloat = 0.0
    private var animationToken = 0
    private var springVelocity: CGFloat = 0.0

    private var incomingIsDense: Bool {
        return self.targetColumns > self.sourceColumns
    }

    public init(sourceColumns: Int, targetColumns: Int, outgoing: CALayer, outgoingLocalAnchor: CGPoint, incoming: CALayer, incomingLocalAnchor: CGPoint, anchorPoint: CGPoint, viewportSize: CGSize, scale: CGFloat, fade: GridZoomFade = .standard) {
        self.sourceColumns = sourceColumns
        self.targetColumns = targetColumns
        self.fade = fade
        self.outgoing = outgoing
        self.incoming = incoming
        self.anchorPoint = anchorPoint
        self.scale = scale
        GridZoomTransition.pivot(outgoing, localAnchor: outgoingLocalAnchor, hostAnchor: anchorPoint, viewportSize: viewportSize)
        GridZoomTransition.pivot(incoming, localAnchor: incomingLocalAnchor, hostAnchor: anchorPoint, viewportSize: viewportSize)
    }

    private static func pivot(_ layer: CALayer, localAnchor: CGPoint, hostAnchor: CGPoint, viewportSize: CGSize) {
        layer.transform = CATransform3DIdentity
        let width = max(1.0, viewportSize.width)
        let height = max(1.0, viewportSize.height)
        layer.anchorPoint = CGPoint(x: localAnchor.x / width, y: 0.5)
        layer.bounds = CGRect(x: 0.0, y: localAnchor.y - height * 0.5, width: width, height: height)
        layer.position = hostAnchor
    }

    public static func resetPivot(_ layer: CALayer, width: CGFloat, height: CGFloat, originY: CGFloat) {
        layer.transform = CATransform3DIdentity
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.bounds = CGRect(x: 0.0, y: 0.0, width: width, height: height)
        layer.position = CGPoint(x: width * 0.5, y: originY + height * 0.5)
    }

    private func outgoingScale(_ progress: CGFloat) -> CGFloat {
        return 1.0 + (self.scale - 1.0) * progress
    }

    private func incomingScale(_ progress: CGFloat) -> CGFloat {
        let start = 1.0 / self.scale
        return start + (1.0 - start) * progress
    }

    private func outgoingTransform(_ progress: CGFloat) -> CATransform3D {
        let s = self.outgoingScale(progress)
        return CATransform3DMakeScale(s, s, 1.0)
    }

    private func incomingTransform(_ progress: CGFloat) -> CATransform3D {
        let s = self.incomingScale(progress)
        return CATransform3DMakeScale(s, s, 1.0)
    }

    public static func opacities(progress: CGFloat, incomingIsDense: Bool, fade: GridZoomFade = .standard) -> (outgoing: Float, incoming: Float) {
        let clamped = min(1.0, max(0.0, progress))
        switch fade {
        case let .denseUnderSparse(start):
            let sparse = incomingIsDense ? 1.0 - clamped : clamped
            let excess = max(0.0, sparse - start) / (1.0 - start)
            let dense = 1.0 - excess * excess
            return incomingIsDense ? (Float(sparse), Float(dense)) : (Float(dense), Float(sparse))
        case let .window(lower, upper):
            let incoming = GridZoomTransition.windowFraction(clamped, lower: lower, upper: upper)
            return (Float(1.0 - incoming), Float(incoming))
        }
    }

    /// The smoothstep of `progress` over `lower ... upper`: 0 below, 1 above.
    static func windowFraction(_ progress: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        guard upper > lower else {
            return progress < lower ? 0.0 : 1.0
        }
        let t = min(1.0, max(0.0, (progress - lower) / (upper - lower)))
        return t * t * (3.0 - 2.0 * t)
    }

    private func opacities(_ progress: CGFloat) -> (outgoing: Float, incoming: Float) {
        return GridZoomTransition.opacities(progress: progress, incomingIsDense: self.incomingIsDense, fade: self.fade)
    }

    public func apply(progress: CGFloat) {
        self.progress = progress
        self.outgoing.transform = self.outgoingTransform(progress)
        let opacities = self.opacities(progress)
        self.outgoing.opacity = opacities.outgoing
        self.incoming.transform = self.incomingTransform(progress)
        self.incoming.opacity = opacities.incoming
    }

    private var isAnimating: Bool {
        return self.incoming.animation(forKey: "gridZoom.opacity") != nil
    }

    public var presentedProgress: CGFloat {
        guard self.isAnimating, let presentation = self.incoming.presentation() else {
            return self.clampedExtrapolation(self.progress)
        }
        let start = 1.0 / self.scale
        guard abs(1.0 - start) > 1e-6 else {
            if case .window = self.fade {
                // Opacity does not give the progress back outside the window; with no scale either, the model's.
                return self.clampedExtrapolation(self.progress)
            }
            if self.incomingIsDense {
                return min(1.0, max(0.0, 1.0 - CGFloat(self.outgoing.presentation()?.opacity ?? 0.0)))
            }
            return min(1.0, max(0.0, CGFloat(presentation.opacity)))
        }
        return self.clampedExtrapolation((presentation.transform.m11 - start) / (1.0 - start))
    }

    private func clampedExtrapolation(_ progress: CGFloat) -> CGFloat {
        guard progress.isFinite else {
            return 0.0
        }
        return min(1.25, max(-0.25, progress))
    }

    public func interrupt() {
        let presented = self.presentedProgress
        self.removeAnimations()
        self.apply(progress: presented)
    }

    public func animate(to progress: CGFloat, velocity: CGFloat = 0.0, completion: @escaping () -> Void) {
        let from = self.progress
        self.animationToken += 1
        let token = self.animationToken
        let distance = progress - from
        let relativeVelocity = abs(distance) > 1e-6 ? min(30.0, max(-30.0, velocity / distance)) : 0.0
        self.springVelocity = relativeVelocity
        CATransaction.begin()
        CATransaction.setCompletionBlock({ [weak self] in
            guard let self, self.animationToken == token else {
                return
            }
            completion()
        })
        self.apply(progress: progress)
        self.add(keyPath: "transform", layer: self.outgoing, from: NSValue(caTransform3D: self.outgoingTransform(from)), to: NSValue(caTransform3D: self.outgoing.transform))
        self.addOpacity(layer: self.outgoing, isOutgoing: true, from: from, to: progress)
        self.add(keyPath: "transform", layer: self.incoming, from: NSValue(caTransform3D: self.incomingTransform(from)), to: NSValue(caTransform3D: self.incoming.transform))
        self.addOpacity(layer: self.incoming, isOutgoing: false, from: from, to: progress)
        CATransaction.commit()
        self.springVelocity = 0.0
    }

    private static func makeSpring(keyPath: String) -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.mass = 1.0
        animation.stiffness = 300.0
        animation.damping = 2.0 * sqrt(animation.stiffness * animation.mass)
        animation.initialVelocity = 0.0
        return animation
    }

    private func addOpacity(layer: CALayer, isOutgoing: Bool, from: CGFloat, to: CGFloat) {
        let spring = GridZoomTransition.makeSpring(keyPath: "opacity")
        let settling = spring.settlingDuration
        let speed = settling / GridZoomTransition.duration
        let omega = sqrt(spring.stiffness / spring.mass)
        let velocity = self.springVelocity / speed
        let count = 24
        var values: [NSNumber] = []
        var keyTimes: [NSNumber] = []
        switch self.fade {
        case .denseUnderSparse:
            for step in 0 ... count {
                let fraction = CGFloat(step) / CGFloat(count)
                let time = fraction * settling
                let position = step == count ? 1.0 : 1.0 - exp(-omega * time) * (1.0 + (omega - velocity) * time)
                let opacities = self.opacities(from + (to - from) * position)
                values.append(NSNumber(value: isOutgoing ? opacities.outgoing : opacities.incoming))
                keyTimes.append(NSNumber(value: Double(fraction)))
            }
        case .window:
            // The swap happens over a tenth of the progress, which a spring can cross in a few hundredths of its
            // time: the 24 even keyframes are bisected where they cross the window, so the smoothstep is followed
            // there and not cut by a straight line between two even samples.
            for sample in GridZoomTransition.windowKeyframeSamples(from: from, to: to, settling: settling, omega: omega, velocity: velocity, fade: self.fade, evenCount: count) {
                let opacities = self.opacities(sample.progress)
                values.append(NSNumber(value: isOutgoing ? opacities.outgoing : opacities.incoming))
                keyTimes.append(NSNumber(value: Double(sample.fraction)))
            }
        }
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = values
        animation.keyTimes = keyTimes
        animation.duration = settling
        animation.speed = Float(speed)
        animation.isRemovedOnCompletion = true
        layer.add(animation, forKey: "gridZoom.opacity")
    }

    /// The (time fraction, progress) samples of a settle's opacity keyframes for a `.window` fade: `evenCount + 1` even
    /// samples, and wherever a span between two of them touches the window (grown by half its width) it is bisected
    /// until each piece moves the progress by at most a tenth of the window, however fast the spring crosses it.
    static func windowKeyframeSamples(from: CGFloat, to: CGFloat, settling: CGFloat, omega: CGFloat, velocity: CGFloat, fade: GridZoomFade, evenCount: Int) -> [(fraction: CGFloat, progress: CGFloat)] {
        var lower: CGFloat = 0.0
        var upper: CGFloat = 1.0
        if case let .window(windowLower, windowUpper) = fade {
            let margin = (windowUpper - windowLower) * 0.5
            lower = windowLower - margin
            upper = windowUpper + margin
        }
        let maxStep = max(1e-3, (upper - lower) * 0.05)
        func progress(at fraction: CGFloat) -> CGFloat {
            if fraction >= 1.0 {
                return to
            }
            let time = fraction * settling
            let position = 1.0 - exp(-omega * time) * (1.0 + (omega - velocity) * time)
            return from + (to - from) * position
        }
        var samples: [(fraction: CGFloat, progress: CGFloat)] = [(0.0, progress(at: 0.0))]
        func refine(_ f0: CGFloat, _ p0: CGFloat, _ f1: CGFloat, _ p1: CGFloat, depth: Int) {
            let touches = max(p0, p1) >= lower && min(p0, p1) <= upper
            if touches && abs(p1 - p0) > maxStep && depth < 16 {
                let fm = (f0 + f1) * 0.5
                let pm = progress(at: fm)
                refine(f0, p0, fm, pm, depth: depth + 1)
                refine(fm, pm, f1, p1, depth: depth + 1)
            } else {
                samples.append((f1, p1))
            }
        }
        for step in 1 ... max(1, evenCount) {
            let f0 = CGFloat(step - 1) / CGFloat(max(1, evenCount))
            let f1 = CGFloat(step) / CGFloat(max(1, evenCount))
            refine(f0, progress(at: f0), f1, progress(at: f1), depth: 0)
        }
        return samples
    }

    private func add(keyPath: String, layer: CALayer, from: Any, to: Any) {
        let animation = GridZoomTransition.makeSpring(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        let speed = animation.settlingDuration / GridZoomTransition.duration
        animation.initialVelocity = self.springVelocity / speed
        animation.duration = animation.settlingDuration
        animation.speed = Float(speed)
        animation.isRemovedOnCompletion = true
        layer.add(animation, forKey: "gridZoom.\(keyPath)")
    }

    public func removeAnimations() {
        self.animationToken += 1
        for layer in [self.outgoing, self.incoming] {
            layer.removeAnimation(forKey: "gridZoom.transform")
            layer.removeAnimation(forKey: "gridZoom.opacity")
        }
    }
}
