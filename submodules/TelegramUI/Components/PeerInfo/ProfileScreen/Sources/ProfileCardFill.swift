import Foundation
import UIKit
import Display
import ComponentFlow

/// A card's fill: a gradient of the card's colour, sampled from the page under it, whose colours animate on the look
/// switch as a property (no cross-fade). Each scroll re-samples the colours while the card moves over the screen-fixed
/// page. A re-sample during the switch's animation re-aims the same animation (its start colours, start time, length
/// and curve) at the new colours, so the fill follows the page and keeps pace with the rest of the switch.
final class ProfileCardFill {
    let layer = CAGradientLayer()
    /// The colours the switch's animation started from.
    private var runningFrom: [Any]?
    /// The switch's colour animation while it runs: when it started and ends (media time, the factor applied) and its curve.
    private var running: (start: Double, end: Double, duration: Double, curve: ComponentTransition.Animation.Curve)?

    init() {
        self.layer.actions = ["colors": NSNull(), "locations": NSNull(), "startPoint": NSNull(), "endPoint": NSNull(), "bounds": NSNull(), "position": NSNull()]
    }

    /// The fill's colours at `locations`. An animated `transition` animates a change of colours. An immediate one re-aims
    /// a colour animation still running (a scroll's re-sample) and otherwise sets them.
    func update(colors: [UIColor], locations: [NSNumber], transition: ComponentTransition, writer: ProfileMotionWriter? = nil) {
        let target = colors.map(\.cgColor)
        if let writer, !writer.isApplying {
            // A bake records the colours at its vertex (the locations are the layout's); a tick of a baked motion writes
            // nothing.
            writer.colors(self.layer, target)
            return
        }
        self.layer.locations = locations
        if let current = self.layer.colors as? [CGColor], current.count == target.count, zip(current, target).allSatisfy({ $0 == $1 }) {
            return
        }
        let now = CACurrentMediaTime()
        let previous = self.layer.colors
        let isRunning = self.layer.animation(forKey: "colors") != nil
        let canAnimate = (previous?.count ?? 0) == target.count
        if case let .curve(duration, curve) = transition.animation, canAnimate, previous != nil {
            // From the colours shown (a reversal mid-way goes on from them).
            let shown: [Any] = isRunning ? (self.layer.presentation()?.colors ?? previous ?? []) : (previous ?? [])
            self.layer.colors = target
            self.layer.animate(from: shown, to: target, keyPath: "colors", duration: duration, delay: 0.0, curve: curve, removeOnCompletion: true, additive: false)
            self.running = (now, now + duration * UIView.animationDurationFactor(), duration, curve)
            self.runningFrom = shown
        } else if let running = self.running, running.end > now, canAnimate, isRunning, let from = self.runningFrom {
            // A re-sample while the switch runs: the same animation (its start, length and curve) aimed at the new
            // colours, so the fill keeps pace with the rest of the switch.
            self.layer.colors = target
            self.layer.animate(from: from, to: target, keyPath: "colors", duration: running.duration, delay: 0.0, curve: running.curve, removeOnCompletion: true, additive: false)
            if let animation = self.layer.animation(forKey: "colors")?.copy() as? CAAnimation {
                // Started when the switch's did.
                animation.beginTime = self.layer.convertTime(running.start, from: nil)
                animation.fillMode = .backwards
                self.layer.add(animation, forKey: "colors")
            }
        } else {
            self.running = nil
            self.layer.removeAnimation(forKey: "colors")
            self.layer.colors = target
        }
    }
}
