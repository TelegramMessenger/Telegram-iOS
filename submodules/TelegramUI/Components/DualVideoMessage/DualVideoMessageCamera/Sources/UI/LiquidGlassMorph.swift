import UIKit

/// Drops of glass that flow and melt into one another (iOS 26: glass in one container joins where it comes close),
/// for controls turning into another one: drops are put where the controls are, moved to where the new one is, and
/// the new one takes over when they get there.
@available(iOS 17.0, *)
final class LiquidGlassMorph: UIView {
    private let container: UIVisualEffectView

    override init(frame: CGRect) {
        if #available(iOS 26.0, *) {
            let effect = UIGlassContainerEffect()
            // (Not yet where they stand side by side, 14pt apart: only as they come together.)
            effect.spacing = 10.0
            self.container = UIVisualEffectView(effect: effect)
        } else {
            self.container = UIVisualEffectView(effect: nil)
        }
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.container.frame = self.bounds
        self.container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.addSubview(self.container)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// A round drop of glass at `frame` (this view's coordinates), tinted as the control it stands for, that will go to
    /// `size`: it is laid out at that size and scaled down or up to where it starts — glass changing its size keeps
    /// round only under a transform (its corners don't follow a size animation) — so where it ends it is just like
    /// the control that takes over there. (The ones added later lie over the earlier ones where they meet.)
    func addDrop(_ frame: CGRect, endingAt size: CGSize, tint: UIColor? = nil) -> UIVisualEffectView {
        let drop: UIVisualEffectView
        if #available(iOS 26.0, *) {
            drop = UIVisualEffectView(effect: Self.glass(tint))
            drop.cornerConfiguration = .capsule()
        } else {
            drop = UIVisualEffectView(effect: GlassBackgroundView.standInEffect)
            drop.clipsToBounds = true
            drop.contentView.backgroundColor = tint ?? GlassBackgroundView.standInTint
        }
        drop.bounds = CGRect(origin: .zero, size: size)
        drop.center = CGPoint(x: frame.midX, y: frame.midY)
        drop.transform = CGAffineTransform(scaleX: frame.width / size.width, y: frame.height / size.height)
        if #unavailable(iOS 26.0) {
            drop.layer.cornerRadius = min(size.width, size.height) / 2.0
        }
        self.container.contentView.addSubview(drop)
        return drop
    }

    /// A picture over the glass of the drops (all of them), e.g. a control's icon: it goes along with its drop.
    func addIcon(_ image: UIImage, center: CGPoint) -> UIImageView {
        let icon = UIImageView(image: image)
        icon.bounds = CGRect(origin: .zero, size: image.size)
        icon.center = center
        self.addSubview(icon)
        return icon
    }

    /// A drop's tint, changing smoothly over `duration` from `delay` on. (A glass effect set inside a delayed animation
    /// block changes at once, so the delay is waited out first.)
    static func setTint(_ tint: UIColor?, of drop: UIVisualEffectView, duration: Double, delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak drop] in
            UIView.animate(withDuration: duration, delay: 0.0, options: [.curveEaseInOut]) {
                if #available(iOS 26.0, *) {
                    drop?.effect = self.glass(tint)
                } else {
                    drop?.contentView.backgroundColor = tint ?? GlassBackgroundView.standInTint
                }
            }
        }
    }

    @available(iOS 26.0, *)
    private static func glass(_ tint: UIColor?) -> UIGlassEffect {
        let effect = UIGlassEffect(style: .regular)
        effect.tintColor = tint
        return effect
    }

    /// What a control shows on its glass (its icon), as a picture — also while the control is hidden. Without the Premium
    /// locks on it: those ride on the picture as glass islands of their own (see the camera's pours), and drawn into it
    /// too they would stay behind as their copies go.
    static func picture(of view: UIView) -> UIImage {
        var locks: [UIView] = []
        func collect(_ view: UIView) {
            for subview in view.subviews {
                if subview is PremiumLockBadgeView {
                    if !subview.isHidden {
                        locks.append(subview)
                    }
                } else {
                    collect(subview)
                }
            }
        }
        collect(view)
        locks.forEach { $0.isHidden = true }
        defer {
            locks.forEach { $0.isHidden = false }
        }
        return UIGraphicsImageRenderer(bounds: view.bounds).image { context in
            view.layer.render(in: context.cgContext)
        }
    }
}
