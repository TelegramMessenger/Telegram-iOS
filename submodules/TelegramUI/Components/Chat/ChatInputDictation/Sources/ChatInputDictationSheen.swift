import Foundation
import UIKit
import simd

/// The light that runs through the field while an AI style is applied (and once over the text when dictation ends):
/// sheens of light crossing the glass at a slant, their fronts bending as they go, crisp at the front and trailing a
/// long soft wake, with a cooler color just ahead of the front and a warmer one behind it, as light through a prism.
/// There are two, each at its own slant and pace, so they never come round the same way twice. The glass draws it
/// with the same function (`dictationSheen` in ChatInputDictationGlow.metal, which must match this one; it takes its
/// passes from here, `shaderPasses`), and the text takes its light from it letter by letter, so that the letters light up where a sheen goes through them.
public enum ChatInputDictationSheen {
    public struct Sample {
        /// How lit the point is: about 1 on a sheen's front, more where two cross.
        public var strength: CGFloat
        /// Where in a sheen the point is: 1 just ahead of the front, 0 on it, -1 deep in its wake.
        public var chroma: CGFloat
    }

    private struct Pass {
        /// Seconds from one crossing to the next, how long a crossing takes, and how long after the light comes on
        /// the first one starts.
        var period: Double
        var duration: Double
        var delay: Double
        /// How far ahead of its middle the front is at the top, per point of height.
        var lean: CGFloat
        var strength: CGFloat
        var seed: CGFloat
    }

    private static let passes: [Pass] = [
        Pass(period: 2.6, duration: 1.6, delay: 0.0, lean: 0.55, strength: 1.0, seed: 0.0),
        Pass(period: 3.5, duration: 2.3, delay: 0.9, lean: -0.3, strength: 0.6, seed: 2.0)
    ]
    /// The single crossing over the text when dictation ends is quicker.
    public static let onceDuration: Double = 1.15
    /// How far outside the field a front starts and ends, so that its wake is out of the field too.
    private static let margin: CGFloat = 110.0

    /// The passes as the glass's shader takes them (`sheenPassTiming`, `sheenPassShape`): period, duration, delay and
    /// `margin`; lean, strength and seed.
    static let shaderPasses: (timing: (SIMD4<Float>, SIMD4<Float>), shape: (SIMD4<Float>, SIMD4<Float>)) = {
        let vectors = ChatInputDictationSheen.passes.map { pass -> (SIMD4<Float>, SIMD4<Float>) in
            return (
                SIMD4<Float>(Float(pass.period), Float(pass.duration), Float(pass.delay), Float(ChatInputDictationSheen.margin)),
                SIMD4<Float>(Float(pass.lean), Float(pass.strength), Float(pass.seed), 0.0)
            )
        }
        return ((vectors[0].0, vectors[1].0), (vectors[0].1, vectors[1].1))
    }()

    /// The sheens for drawing on layers, without a per-frame `sample`: `front` gives where one's front is along the way.
    static var layerPasses: [(period: Double, duration: Double, delay: Double, lean: CGFloat, strength: CGFloat)] {
        return ChatInputDictationSheen.passes.map { ($0.period, $0.duration, $0.delay, $0.lean, $0.strength) }
    }

    /// Where a sheen's front is in a field `width` wide, `progress` (0...1) of the way through a crossing.
    static func front(progress: CGFloat, width: CGFloat) -> CGFloat {
        let eased = progress * 0.55 + progress * progress * (3.0 - 2.0 * progress) * 0.45
        return -ChatInputDictationSheen.margin + (width + 2.0 * ChatInputDictationSheen.margin) * eased
    }

    /// How lit a point is `distance` ahead of a front (negative: in its wake), without the faint glow around it.
    static func intensity(distance: CGFloat) -> CGFloat {
        if distance >= 0.0 {
            return exp(-distance * distance / (2.0 * 11.0 * 11.0))
        } else {
            return 0.6 * exp(distance / 55.0) + 0.4 * exp(-distance * distance / (2.0 * 7.0 * 7.0))
        }
    }

    /// The light at `point` (in the field, from its top left corner) in a field of `size`, `time` seconds after it came
    /// on. With `once`, only the first sheen crosses, once.
    public static func sample(at point: CGPoint, size: CGSize, time: Double, once: Bool = false) -> Sample {
        var total: CGFloat = 0.0
        var chroma: CGFloat = 0.0
        for (index, pass) in ChatInputDictationSheen.passes.enumerated() {
            if once && index != 0 {
                break
            }
            let local = time - pass.delay
            guard local >= 0.0 else {
                continue
            }
            let duration = once ? ChatInputDictationSheen.onceDuration : pass.duration
            let cycle = once ? local : local.truncatingRemainder(dividingBy: pass.period)
            guard cycle <= duration else {
                continue
            }
            // A little quicker through the middle of the field than at its ends.
            let progress = CGFloat(cycle / duration)
            let eased = progress * 0.55 + progress * progress * (3.0 - 2.0 * progress) * 0.45
            // The front bends, and the bends run along it.
            let t = CGFloat(time)
            let bend = 9.0 * sin(point.y * 0.05 + t * 2.2 + pass.seed) + 3.0 * sin(point.y * 0.11 - t * 3.4 + pass.seed * 1.7)
            let margin = ChatInputDictationSheen.margin
            let front = -margin + (size.width + 2.0 * margin) * eased + pass.lean * (size.height * 0.5 - point.y) + bend
            let distance = point.x - front
            // Crisp ahead of the front, a long soft wake behind it, and a faint glow around it all.
            var intensity: CGFloat
            if distance >= 0.0 {
                intensity = exp(-distance * distance / (2.0 * 11.0 * 11.0))
            } else {
                intensity = 0.6 * exp(distance / 55.0) + 0.4 * exp(-distance * distance / (2.0 * 7.0 * 7.0))
            }
            intensity += 0.12 * exp(-distance * distance / (2.0 * 60.0 * 60.0))
            // Brighter and dimmer stretches along the front, drifting along it.
            let along = 0.72 + 0.28 * sin(point.y * 0.075 - t * 3.2 + pass.seed * 2.3)
            let strength = intensity * along * pass.strength
            total += strength
            chroma += strength * max(-1.0, min(1.0, distance / 22.0))
        }
        return Sample(strength: total, chroma: total > 0.0001 ? chroma / total : 0.0)
    }
}
