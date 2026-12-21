import UIKit

/// Capsule "Liquid Glass" background used by the panels in the Figma mock.
/// iOS 26+: system `UIGlassEffect`; earlier: a stand-in, a thin material with a tint over it, light or dark as the theme
/// (Telegram counterpart: `GlassBackgroundComponent`).
@available(iOS 17.0, *)
final class GlassBackgroundView: UIView {
    private let effectView: UIVisualEffectView
    private var effect: UIVisualEffect
    private let tintView = UIView()

    /// The stand-in's material and, when the glass has no tint of its own, its tint: the panels' icons are dark by day and
    /// white at night.
    static var standInEffect: UIVisualEffect {
        return UIBlurEffect(style: .systemThinMaterial)
    }
    static let standInTint = UIColor.themed(day: UIColor(white: 1.0, alpha: 0.55), night: UIColor(white: 29.0 / 255.0, alpha: 0.9))

    init(tint: UIColor? = nil, interactive: Bool = false) {
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect(style: .regular)
            effect.isInteractive = interactive
            effect.tintColor = tint
            self.effect = effect
        } else {
            self.effect = Self.standInEffect
            self.tintView.backgroundColor = tint ?? Self.standInTint
        }
        self.effectView = UIVisualEffectView(effect: self.effect)
        super.init(frame: .zero)
        self.isUserInteractionEnabled = interactive
        self.addSubview(self.effectView)
        if #available(iOS 26.0, *) {
            // The glass is shaped by its corner configuration and draws its own edge light and soft shadow
            // around that shape — clipping the view would cut them off.
            self.effectView.cornerConfiguration = .capsule()
        } else {
            self.effectView.contentView.addSubview(self.tintView)
            self.effectView.clipsToBounds = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// What lies on the glass goes here: live glass swells and lights up under a finger, and only what is in it
    /// swells with it (laid over it, it would stay put, as if not attached).
    var contentView: UIView {
        return self.effectView.contentView
    }

    /// The glass's tint (nil: plain); inside an animation block it changes smoothly.
    func setTint(_ tint: UIColor?) {
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect(style: .regular)
            effect.isInteractive = (self.effect as? UIGlassEffect)?.isInteractive ?? false
            effect.tintColor = tint
            self.effect = effect
            if self.effectView.effect != nil {
                self.effectView.effect = effect
            }
        } else {
            self.tintView.backgroundColor = tint ?? Self.standInTint
        }
    }

    /// Call inside an animation block: glass "materializes" (iOS 26+ animates the effect itself).
    func setMaterialized(_ materialized: Bool) {
        self.effectView.effect = materialized ? self.effect : nil
        self.tintView.alpha = materialized ? 1.0 : 0.0
        self.onMaterialize?(materialized)
    }

    /// Whether the glass is there now (not dematerialized).
    var isMaterialized: Bool {
        return self.effectView.effect != nil
    }

    /// Told as the glass materializes or dematerializes, inside the same animation: what sits on its edge (a Premium
    /// lock) comes and goes with it, on the same spring.
    var onMaterialize: ((Bool) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        self.effectView.frame = self.bounds
        self.tintView.frame = self.bounds
        if #unavailable(iOS 26.0) {
            self.effectView.layer.cornerRadius = min(self.bounds.width, self.bounds.height) / 2.0
            self.effectView.layer.cornerCurve = .continuous
        }
    }
}
