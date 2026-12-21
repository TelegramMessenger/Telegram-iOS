import Foundation
import UIKit
import Display
import GlassBackgroundComponent

/// A fade stepped on the display link, for what UIKit does not animate well: a glass effect's tint, which an animated
/// change shows at once at its start (the profile's bar and tabs on the look switch, measured on Simulator B, 2026-11-13). `step`
/// gets the eased fraction every frame and 1 last.
final class ProfileGlassFade {
    private var link: SharedDisplayLinkDriver.Link?
    private let startTime: Double
    private let duration: Double
    private let step: (CGFloat) -> Void
    private let completion: () -> Void

    init(duration: Double, step: @escaping (CGFloat) -> Void, completion: @escaping () -> Void) {
        let factor = UIView.animationDurationFactor()
        self.duration = max(0.001, duration * (factor > 0.0 ? factor : 1.0))
        self.startTime = CACurrentMediaTime()
        self.step = step
        self.completion = completion
        step(0.0)
        self.link = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
            self?.frame()
        })
    }

    deinit {
        self.link?.invalidate()
    }

    func cancel() {
        self.link?.invalidate()
        self.link = nil
    }

    private func frame() {
        let time = SharedDisplayLinkDriver.shared.lastTargetTimestamp ?? CACurrentMediaTime()
        let t = max(0.0, min(1.0, (time - self.startTime) / self.duration))
        // The ease-in-out the rest of the switch animates on.
        let eased = t * t * (3.0 - 2.0 * t)
        self.step(CGFloat(eased))
        if t >= 1.0 {
            self.cancel()
            self.completion()
        }
    }
}

/// Whether the glass is UIKit's (iOS 26 and on, not the custom one): only its tint is stepped by hand.
func profileGlassIsNative() -> Bool {
    if #available(iOS 26.0, *), !GlassBackgroundView.useCustomGlassImpl {
        return true
    }
    return false
}

/// The glass tint `fraction` of the way from `from` to `to` (nil: the panel glass), as `GlassBackgroundView` blends it.
func profileBlendedGlassTint(from: GlassBackgroundView.TintColor?, to: GlassBackgroundView.TintColor?, fraction: CGFloat, isDark: Bool) -> GlassBackgroundView.TintColor? {
    let panel = GlassBackgroundView.TintColor(kind: .panel)
    let result = GlassBackgroundView.TintColor.blended(from: from ?? panel, to: to ?? panel, fraction: fraction, isDark: isDark)
    if case .panel = result.kind {
        return nil
    }
    return result
}

/// The colour `fraction` of the way from `from` to `to`.
func profileBlendedColor(_ from: UIColor, _ to: UIColor, fraction: CGFloat) -> UIColor {
    var r0: CGFloat = 0.0, g0: CGFloat = 0.0, b0: CGFloat = 0.0, a0: CGFloat = 0.0
    var r1: CGFloat = 0.0, g1: CGFloat = 0.0, b1: CGFloat = 0.0, a1: CGFloat = 0.0
    from.getRed(&r0, green: &g0, blue: &b0, alpha: &a0)
    to.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
    return UIColor(red: r0 + (r1 - r0) * fraction, green: g0 + (g1 - g0) * fraction, blue: b0 + (b1 - b0) * fraction, alpha: a0 + (a1 - a0) * fraction)
}
