import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData

/// A collectible username's plate: the backdrop's radial gradient and its pattern.
public final class WalletUsernameBackgroundView: UIView {
    private let gradientLayer = CAGradientLayer()
    private let patternLayer = CALayer()
    private var currentKey: (CGSize, WalletUsernameBackdrop, CGPoint, CGRect?, [WalletUsernamePatternPlacement])?

    override public init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.gradientLayer.type = .radial
        self.layer.addSublayer(self.gradientLayer)
        self.layer.addSublayer(self.patternLayer)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// - Parameters:
    ///   - gradientCenter: where the light centre of the gradient is, in the view.
    ///   - clearRect: the name's frame, which the pattern keeps off.
    ///   - placements: the pattern's layout (`walletUsernameHeaderPatternPlacements`, `walletUsernameTilePatternPlacements`).
    public func update(size: CGSize, backdrop: WalletUsernameBackdrop, gradientCenter: CGPoint, clearRect: CGRect?, placements: [WalletUsernamePatternPlacement]) {
        if let currentKey = self.currentKey, currentKey.0 == size, currentKey.1 == backdrop, currentKey.2 == gradientCenter, currentKey.3 == clearRect, currentKey.4 == placements {
            return
        }
        self.currentKey = (size, backdrop, gradientCenter, clearRect, placements)

        let bounds = CGRect(origin: .zero, size: size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.gradientLayer.frame = bounds
        self.patternLayer.frame = bounds
        self.gradientLayer.colors = [UIColor(rgb: backdrop.centerColor).cgColor, UIColor(rgb: backdrop.edgeColor).cgColor]
        if size.width > 0.0, size.height > 0.0 {
            let start = CGPoint(x: gradientCenter.x / size.width, y: gradientCenter.y / size.height)
            let radius = max(size.width, size.height) * 0.62
            self.gradientLayer.startPoint = start
            self.gradientLayer.endPoint = CGPoint(x: start.x + radius / size.width, y: start.y + radius / size.height)
        }
        let patternColor = UIColor(rgb: backdrop.patternColor).withAlphaComponent(0.3)
        self.patternLayer.contents = walletUsernamePatternImage(size: size, color: patternColor, placements: placements, clearRect: clearRect)?.cgImage
        CATransaction.commit()
    }
}

/// White sparkles twinkling in place around a name, each on its own beat.
public final class WalletUsernameSparklesView: UIView {
    private var sparkleLayers: [CAShapeLayer] = []
    private var currentPlacements: [(CGPoint, CGFloat)] = []
    private var scatter: Scatter?
    private var isAnimating = false

    /// Sparkles that flash all over `area` instead of at fixed places: each flash picks a new spot off `avoid`, a new
    /// side in `sideRange` and a little turn.
    public struct Scatter: Equatable {
        public var area: CGRect
        public var avoid: [CGRect]
        public var count: Int
        public var sideRange: ClosedRange<CGFloat>

        public init(area: CGRect, avoid: [CGRect], count: Int, sideRange: ClosedRange<CGFloat>) {
            self.area = area
            self.avoid = avoid
            self.count = count
            self.sideRange = sideRange
        }
    }

    override public init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Places the sparkles around a name drawn in `textFrame` (in this view's coordinates), as the design has them:
    /// three by each end of the name.
    public func update(textFrame: CGRect) {
        let placements: [(CGFloat, CGFloat, CGFloat)] = [
            (0.09, -0.16, 8.0),
            (0.8, -0.14, 8.0),
            (-0.035, 0.3, 7.0),
            (1.04, 0.22, 6.0),
            (-0.04, 0.82, 6.0),
            (1.035, 0.66, 7.0),
        ]
        self.update(placements: placements.map { x, y, side in
            return (CGPoint(x: textFrame.minX + textFrame.width * x, y: textFrame.minY + textFrame.height * y), side)
        })
    }

    /// Places the sparkles at the given centres, each fitted into the given side.
    public func update(placements: [(CGPoint, CGFloat)]) {
        if self.scatter == nil, self.currentPlacements.count == placements.count, zip(self.currentPlacements, placements).allSatisfy({ $0.0 == $1.0 && $0.1 == $1.1 }) {
            return
        }
        self.scatter = nil
        self.currentPlacements = placements
        self.rebuildLayers()
    }

    /// Scatters the sparkles (see `Scatter`).
    public func update(scatter: Scatter) {
        if self.scatter == scatter {
            return
        }
        self.scatter = scatter
        let center = CGPoint(x: scatter.area.midX, y: scatter.area.midY)
        self.currentPlacements = Array(repeating: (center, scatter.sideRange.upperBound), count: scatter.count)
        self.rebuildLayers()
    }

    private func rebuildLayers() {
        let placements = self.currentPlacements
        for layer in self.sparkleLayers {
            layer.removeFromSuperlayer()
        }
        self.sparkleLayers.removeAll()

        let path = walletUsernameSparklePath()
        for (center, side) in placements {
            let layer = CAShapeLayer()
            layer.bounds = CGRect(x: 0.0, y: 0.0, width: 24.0, height: 24.0)
            layer.path = path
            layer.fillColor = UIColor.white.cgColor
            layer.position = center
            layer.transform = CATransform3DMakeScale(side / 24.0, side / 24.0, 1.0)
            self.layer.addSublayer(layer)
            self.sparkleLayers.append(layer)
        }
        if self.isAnimating {
            self.isAnimating = false
            self.setAnimating(true)
        }
    }

    public func setAnimating(_ animating: Bool) {
        if self.isAnimating == animating {
            return
        }
        self.isAnimating = animating
        for layer in self.sparkleLayers {
            layer.removeAnimation(forKey: "twinkle")
            guard animating, !UIAccessibility.isReduceMotionEnabled else {
                layer.opacity = animating ? 1.0 : 0.0
                continue
            }
            layer.opacity = 0.0
            // The first flash comes at a random moment, so they do not all start together.
            self.twinkle(layer: layer, delay: Double.random(in: 0.0 ... 2.0))
        }
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        // Core Animation drops the flashes when the view leaves the window, which ends their chain: start it again.
        if self.window != nil, self.isAnimating {
            self.isAnimating = false
            self.setAnimating(true)
        }
    }

    /// One flash of `layer` after `delay`, of random length; when it ends, the next one is scheduled after a random
    /// pause, so the sparkles never fall into a rhythm.
    private func twinkle(layer: CAShapeLayer, delay: Double) {
        var side = layer.transform.m11
        var peak = CGFloat.random(in: 0.8 ... 1.0)
        var animations: [CAAnimation] = []
        var duration = Double.random(in: 0.9 ... 1.7)
        var pause: ClosedRange<Double> = 0.1 ... 1.8

        if let scatter = self.scatter {
            // A new spot, off everything it must keep clear of.
            var position = CGPoint(x: scatter.area.midX, y: scatter.area.minY)
            let sparkleSide = CGFloat.random(in: scatter.sideRange)
            for _ in 0 ..< 12 {
                let candidate = CGPoint(x: CGFloat.random(in: scatter.area.minX ... scatter.area.maxX), y: CGFloat.random(in: scatter.area.minY ... scatter.area.maxY))
                let candidateRect = CGRect(x: candidate.x - sparkleSide / 2.0, y: candidate.y - sparkleSide / 2.0, width: sparkleSide, height: sparkleSide)
                position = candidate
                if !scatter.avoid.contains(where: { $0.intersects(candidateRect) }) {
                    break
                }
            }
            side = sparkleSide / 24.0
            peak = 1.0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.position = position
            layer.transform = CATransform3DMakeScale(side, side, 1.0)
            CATransaction.commit()

            let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
            let turn = CGFloat.pi / 4.0 * (Bool.random() ? 1.0 : -1.0)
            rotation.fromValue = -turn * 0.5
            rotation.toValue = turn * 0.5
            animations.append(rotation)
            duration = Double.random(in: 0.6 ... 1.2)
            pause = 0.05 ... 0.9
        }

        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [side * 0.2, side * peak, side * 0.2]
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0.0, 1.0, 0.0]
        for animation in [scale, opacity] {
            animation.keyTimes = [0.0, 0.5, 1.0]
            animation.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        }
        animations.append(contentsOf: [scale, opacity])

        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        group.fillMode = .backwards
        group.isRemovedOnCompletion = true
        group.delegate = WalletUsernameSparkleAnimationDelegate { [weak self, weak layer] finished in
            guard let self, let layer, finished, self.isAnimating else {
                return
            }
            self.twinkle(layer: layer, delay: Double.random(in: pause))
        }
        layer.add(group, forKey: "twinkle")
    }
}

private final class WalletUsernameSparkleAnimationDelegate: NSObject, CAAnimationDelegate {
    private let completion: (Bool) -> Void

    init(completion: @escaping (Bool) -> Void) {
        self.completion = completion
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        self.completion(flag)
    }
}

/// The font of a collectible username's name: rounded and bold, as Fragment draws it.
public func walletUsernameFont(size: CGFloat) -> UIFont {
    return Font.with(size: size, design: .round, weight: .bold)
}

/// The largest size, down to `minimumSize`, at which `text` fits `width`.
public func walletUsernameFittingFontSize(text: String, maximumSize: CGFloat, minimumSize: CGFloat, width: CGFloat) -> CGFloat {
    let referenceSize: CGFloat = 100.0
    let referenceWidth = (text as NSString).size(withAttributes: [.font: walletUsernameFont(size: referenceSize)]).width
    guard referenceWidth > 0.0 else {
        return maximumSize
    }
    var size = max(minimumSize, min(maximumSize, floor(referenceSize * width / referenceWidth * 2.0) / 2.0))
    // Tracking changes with the size (small sizes are looser), so the proportional guess can come out a little wide:
    // step down until the name fits at the size it is drawn at.
    while size > minimumSize, ceil((text as NSString).size(withAttributes: [.font: walletUsernameFont(size: size)]).width) > width {
        size -= 0.5
    }
    return size
}

/// A collectible username in the wallet's grid: the plate, and the name on a pill.
public final class WalletUsernameTileView: UIView {
    private let backgroundView = WalletUsernameBackgroundView()
    private let sparklesView = WalletUsernameSparklesView()
    private let pillView = UIView()
    private let label = UILabel()
    private var username: String?
    private var theme: PresentationTheme?
    private var displaysPlaceholder: Bool?
    private var backdropDisposable: Disposable?

    override public init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        self.addSubview(self.backgroundView)
        self.addSubview(self.sparklesView)
        self.addSubview(self.pillView)
        self.addSubview(self.label)
        self.label.textColor = .white
        self.label.textAlignment = .center
        self.label.lineBreakMode = .byClipping
        self.label.adjustsFontSizeToFitWidth = true
        self.label.minimumScaleFactor = 0.5
        self.backdropDisposable = (WalletUsernameBackdrops.shared.updated
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.setNeedsLayout()
            self?.layoutIfNeeded()
        })
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.backdropDisposable?.dispose()
    }

    public func update(username: String, theme: PresentationTheme, cornerRadius: CGFloat) {
        if self.theme !== theme {
            self.theme = theme
            self.setNeedsLayout()
        }
        self.layer.cornerRadius = cornerRadius
        if #available(iOS 13.0, *) {
            self.layer.cornerCurve = .continuous
        }
        if self.username != username {
            self.username = username
            self.setNeedsLayout()
        }
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        guard let username = self.username, let theme = self.theme, self.bounds.width > 0.0 else {
            return
        }
        let size = self.bounds.size
        let text = "@" + username
        let backdrop = WalletUsernameBackdrops.shared.backdrop(username: username, theme: theme)
        if self.displaysPlaceholder == true && !backdrop.isPlaceholder {
            walletUsernameCrossfade([self])
        }
        self.displaysPlaceholder = backdrop.isPlaceholder
        // The placeholder keeps the name white on its pill, as the loaded plate does.
        self.label.textColor = .white
        self.sparklesView.isHidden = backdrop.isPlaceholder

        let pillInset: CGFloat = 8.0
        let sideInset: CGFloat = 6.0
        let fontSize = walletUsernameFittingFontSize(text: text, maximumSize: floor(size.width * 0.2), minimumSize: 8.0, width: size.width - (pillInset + sideInset) * 2.0)
        let font = walletUsernameFont(size: fontSize)
        self.label.font = font
        self.label.text = text
        let textWidth = min(ceil((text as NSString).size(withAttributes: [.font: font]).width), size.width - (pillInset + sideInset) * 2.0)
        let pillHeight = ceil(font.lineHeight + fontSize * 0.45)
        let pillFrame = CGRect(
            x: floor((size.width - textWidth) / 2.0) - pillInset,
            y: floor((size.height - pillHeight) / 2.0),
            width: textWidth + pillInset * 2.0,
            height: pillHeight
        )
        self.pillView.frame = pillFrame
        self.pillView.layer.cornerRadius = min(pillHeight / 2.0, 14.0)
        self.pillView.backgroundColor = backdrop.isPlaceholder ? UIColor(rgb: backdrop.centerColor).mixedWith(.black, alpha: 0.3) : backdrop.overlayColor
        self.label.frame = CGRect(x: pillFrame.minX + pillInset, y: pillFrame.minY, width: textWidth, height: pillHeight)

        self.backgroundView.frame = self.bounds
        self.backgroundView.update(size: size, backdrop: backdrop, gradientCenter: CGPoint(x: size.width / 2.0, y: size.height / 2.0), clearRect: pillFrame.insetBy(dx: -2.0, dy: -4.0), placements: walletUsernameTilePatternPlacements(size: size))
        self.sparklesView.frame = self.bounds
        let patternRects = walletUsernameTilePatternPlacements(size: size).map { placement in
            return CGRect(x: placement.center.x - placement.side / 2.0, y: placement.center.y - placement.side / 2.0, width: placement.side, height: placement.side)
        }
        let side = min(size.width, size.height)
        self.sparklesView.update(scatter: WalletUsernameSparklesView.Scatter(
            area: self.bounds.insetBy(dx: side * 0.06, dy: side * 0.06),
            avoid: [pillFrame.insetBy(dx: -2.0, dy: -2.0)] + patternRects,
            count: 9,
            sideRange: (side * 0.035) ... (side * 0.075)
        ))
        self.sparklesView.setAnimating(true)
    }
}

/// Fades each view's current look out over its new one: a snapshot laid over it that fades away. For a plate whose
/// colours arrived, going from the placeholder to them.
public func walletUsernameCrossfade(_ views: [UIView?], duration: Double = 0.25) {
    for case let view? in views {
        guard !view.isHidden, view.window != nil, let superview = view.superview, let snapshot = view.snapshotView(afterScreenUpdates: false) else {
            continue
        }
        snapshot.frame = view.frame
        superview.insertSubview(snapshot, aboveSubview: view)
        UIView.animate(withDuration: duration, animations: {
            snapshot.alpha = 0.0
        }, completion: { _ in
            snapshot.removeFromSuperview()
        })
    }
}
