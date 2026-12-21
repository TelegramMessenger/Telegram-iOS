import UIKit

/// Music another app was playing as the camera opened, at the top of the screen: a small pill of glass with bars and
/// play / pause. Playing, the music goes on into the message and the bars dance; paused, it waits while recording and
/// the bars lie low. (iOS doesn't tell an app what another one plays, so it says nothing about the song.)
@available(iOS 17.0, *)
final class MusicControlView: UIView {
    var onToggle: (() -> Void)?
    private(set) var isOn = false

    /// Live glass, everything on it in it: it swells under a finger as one.
    private let glass = GlassBackgroundView(interactive: true)
    private var bars: [UIView] = []
    private let playIcon = UIImageView()

    static let size = CGSize(width: 84.0, height: 40.0)
    private static let barWidth: CGFloat = 2.5
    private static let barGap: CGFloat = 2.5
    private static let barHeight: CGFloat = 14.0
    /// Lying low: this much of their height.
    private static let restingScale: CGFloat = 0.22
    /// Each bar's own rhythm (seconds for a round), so together they never repeat in step.
    private static let rhythms: [Double] = [1.05, 0.82, 1.24, 0.94]

    private let strings: DualVideoMessageStrings

    init(strings: DualVideoMessageStrings) {
        self.strings = strings
        super.init(frame: .zero)
        self.addSubview(self.glass)
        let content = self.glass.contentView
        for _ in Self.rhythms {
            let bar = UIView()
            bar.backgroundColor = DualVideoMessageColors.primaryText
            bar.layer.cornerRadius = Self.barWidth / 2.0
            // (They grow up from the bottom.)
            bar.layer.anchorPoint = CGPoint(x: 0.5, y: 1.0)
            content.addSubview(bar)
            self.bars.append(bar)
        }
        self.playIcon.tintColor = DualVideoMessageColors.primaryText
        self.playIcon.contentMode = .center
        content.addSubview(self.playIcon)
        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
        self.isAccessibilityElement = true
        self.accessibilityLabel = strings.music
        self.accessibilityTraits = .button
        self.setOn(false, animated: false)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// Goes as the glass does — its glass thinning to nothing, its bars and icon fading with it — inside the caller's
    /// animation, with the other islands.
    func dematerialize() {
        self.glass.setMaterialized(false)
        self.glass.contentView.alpha = 0.0
    }

    @objc private func tapped() {
        self.onToggle?()
    }

    /// On: the music plays on into the message (the button shows pause, the bars dance); off: paused while recording.
    func setOn(_ on: Bool, animated: Bool) {
        self.isOn = on
        self.accessibilityValue = on ? self.strings.musicPlaying : self.strings.musicPaused
        let glyph = UIImage(systemName: on ? "pause.fill" : "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17.0, weight: .regular))
        if animated {
            UIView.transition(with: self.playIcon, duration: 0.16, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.playIcon.image = glyph
            }
            Nudge.add("transform.scale", peak: -0.2, to: self.playIcon.layer)
        } else {
            self.playIcon.image = glyph
        }
        for (index, bar) in self.bars.enumerated() {
            if on {
                self.dance(bar, rhythm: Self.rhythms[index], delay: Double(index) * 0.09)
            } else {
                self.settle(bar, animated: animated)
            }
        }
    }

    /// Up and down, round and round, at its own pace: it rises out of lying low (each a beat after the one before,
    /// so they are never in step) and comes back down to it at the end of every round.
    private func dance(_ bar: UIView, rhythm: Double, delay: Double) {
        // On top of lying low (additive): it takes over from a settle still under way without a jump.
        bar.transform = CGAffineTransform(scaleX: 1.0, y: Self.restingScale)
        let dance = CAKeyframeAnimation(keyPath: "transform.scale.y")
        dance.values = [Self.restingScale, 1.0, 0.55, 0.85, 0.3, 0.7, Self.restingScale].map { $0 - Self.restingScale }
        dance.calculationMode = .cubic
        dance.duration = rhythm
        dance.repeatCount = .infinity
        dance.beginTime = CACurrentMediaTime() + delay
        dance.isAdditive = true
        bar.layer.add(dance, forKey: "dance")
    }

    /// Down to lying low, from wherever it is in its dance.
    private func settle(_ bar: UIView, animated: Bool) {
        let current = (bar.layer.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat) ?? Self.restingScale
        bar.layer.removeAnimation(forKey: "dance")
        let resting = CGAffineTransform(scaleX: 1.0, y: Self.restingScale)
        guard animated else {
            bar.transform = resting
            return
        }
        bar.transform = CGAffineTransform(scaleX: 1.0, y: current)
        UIView.animate(springDuration: 0.36, bounce: 0.15, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            bar.transform = resting
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.glass.frame = self.bounds
        let midY = self.bounds.midY
        for (index, bar) in self.bars.enumerated() {
            // (Bounds and position: they have transforms.)
            bar.bounds = CGRect(x: 0.0, y: 0.0, width: Self.barWidth, height: Self.barHeight)
            bar.layer.position = CGPoint(x: 17.0 + CGFloat(index) * (Self.barWidth + Self.barGap) + Self.barWidth / 2.0, y: midY + Self.barHeight / 2.0)
        }
        self.playIcon.bounds = CGRect(x: 0.0, y: 0.0, width: 24.0, height: 24.0)
        self.playIcon.center = CGPoint(x: self.bounds.width - 16.0 - 12.0, y: midY)
    }
}
