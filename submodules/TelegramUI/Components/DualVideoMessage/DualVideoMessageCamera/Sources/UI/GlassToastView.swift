import UIKit

/// A notice on dark Liquid Glass: a capsule as wide as its words, which are broken where their lines come out even —
/// words joined by no-break spaces stay on one line; an icon in its round left end; white 14 pt words (`**…**`
/// semibold), as Telegram's toasts have them (`UndoOverlayController`). It stands by an edge, and comes as glass does —
/// materializing as it grows out of that edge with a little give, its icon and words a beat later — and goes back into
/// it.
@available(iOS 17.0, *)
final class GlassToastView: UIView {
    enum Edge {
        case top
        case bottom
    }

    enum Icon {
        /// An SF Symbol, white.
        case symbol(String)
        /// A recording on hold, alive (`GlassToastRecordingPausedView`).
        case recordingPaused
    }

    /// The edge it stands by, and grows out of.
    let edge: Edge
    private let glass = GlassBackgroundView(tint: UIColor(white: 0.06, alpha: 0.6))
    private let iconView: UIView
    private let label = DualVideoMessageTextView()
    private var hiding: DispatchWorkItem?
    private(set) var isGoing = false

    /// The icon's room on the left (Telegram's), the words' inset on the right (clear of the capsule's round end), the
    /// least height.
    private static let leftInset: CGFloat = 50.0
    private static let rightInset: CGFloat = 18.0
    private static let minimalHeight: CGFloat = 50.0
    private static let iconSide: CGFloat = 30.0

    init(icon: Icon, text: String, edge: Edge) {
        self.edge = edge
        switch icon {
        case let .symbol(name):
            let view = UIImageView(image: UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 23.0, weight: .regular)))
            view.tintColor = .white
            view.contentMode = .center
            self.iconView = view
        case .recordingPaused:
            self.iconView = GlassToastRecordingPausedView()
        }
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        self.glass.isUserInteractionEnabled = false
        self.addSubview(self.glass)
        self.addSubview(self.iconView)
        let line = NSMutableAttributedString()
        for (index, part) in text.components(separatedBy: "**").enumerated() where !part.isEmpty {
            line.append(NSAttributedString(string: part, attributes: [
                .font: UIFont.systemFont(ofSize: 14.0, weight: index % 2 == 1 ? .semibold : .regular),
                .foregroundColor: UIColor.white
            ]))
        }
        self.label.attributedText = line
        self.label.numberOfLines = 0
        self.addSubview(self.label)
        self.isAccessibilityElement = true
        self.accessibilityLabel = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// Its size within `limits` (its owner places it there: `frame(size:centerX:edgeY:edge:within:)`): as narrow as its
    /// words go in as few lines as at its widest — so they come out even.
    func size(within limits: ClosedRange<CGFloat>) -> CGSize {
        let widest = max(min(limits.upperBound - limits.lowerBound, Self.maximalWidth) - Self.leftInset - Self.rightInset, 40.0)
        let textWidth = self.balancedWidth(within: widest)
        // (10 pt over and under the words.)
        let height = max(Self.minimalHeight, self.textHeight(width: textWidth) + 20.0)
        return CGSize(width: Self.leftInset + textWidth + Self.rightInset, height: height)
    }

    /// Where a toast of `size` lies with its `edge` on `edgeY`: centred on `centerX`, or as near to it as keeps it within
    /// `limits`.
    static func frame(size: CGSize, centerX: CGFloat, edgeY: CGFloat, edge: Edge, within limits: ClosedRange<CGFloat>) -> CGRect {
        let midX = self.centerX(centerX, width: size.width, within: limits)
        return CGRect(x: midX - size.width / 2.0, y: edge == .top ? edgeY : edgeY - size.height, width: size.width, height: size.height)
    }

    /// Scaled by `scale` about the middle of its `edge`, which it keeps touching: it grows out of it, and goes back into it.
    static func grown(_ scale: CGFloat, height: CGFloat, edge: Edge) -> CGAffineTransform {
        let shift = height * (1.0 - scale) / 2.0
        return CGAffineTransform(translationX: 0.0, y: edge == .top ? -shift : shift).scaledBy(x: scale, y: scale)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        let textWidth = max(0.0, bounds.width - Self.leftInset - Self.rightInset)
        let textHeight = self.textHeight(width: textWidth)
        self.glass.frame = bounds
        self.label.frame = CGRect(x: Self.leftInset, y: floor((bounds.height - textHeight) / 2.0), width: textWidth, height: textHeight)
        // (The icon in the capsule's round end, on its centre.)
        self.iconView.bounds = CGRect(x: 0.0, y: 0.0, width: Self.iconSide, height: Self.iconSide)
        self.iconView.center = CGPoint(x: min(bounds.height / 2.0, 27.0), y: bounds.height / 2.0)
    }

    private func textHeight(width: CGFloat) -> CGFloat {
        return ceil(self.label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    /// The narrowest width its words take no more lines in than at `widest` (to the point).
    private func balancedWidth(within widest: CGFloat) -> CGFloat {
        let measure = { (width: CGFloat) -> CGFloat in
            return ceil(self.label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        }
        let single = ceil(self.label.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)).width)
        guard single > widest else {
            return single
        }
        let height = measure(widest)
        var low: CGFloat = 20.0
        var high = widest
        while high - low > 0.5 {
            let middle = (low + high) / 2.0
            if measure(middle) <= height {
                high = middle
            } else {
                low = middle
            }
        }
        return ceil(high)
    }

    /// The widest a toast gets (on a wide screen).
    private static let maximalWidth: CGFloat = 420.0

    /// The middle of a toast `width` wide that is to lie on `wanted`: moved aside no further than `limits` ask for.
    static func centerX(_ wanted: CGFloat, width: CGFloat, within limits: ClosedRange<CGFloat>) -> CGFloat {
        let lowest = limits.lowerBound + width / 2.0
        let highest = limits.upperBound - width / 2.0
        guard lowest <= highest else {
            return (limits.lowerBound + limits.upperBound) / 2.0
        }
        return min(max(wanted, lowest), highest)
    }

    /// Comes in; goes by itself after `duration` (nil: when told to).
    func show(for duration: Double?) {
        // The glass materializes as it grows out of its edge with a little give; the icon and the words come in on it a
        // beat later. (No fade on the glass: live glass can't be half there.)
        UIView.performWithoutAnimation {
            self.glass.setMaterialized(false)
        }
        self.transform = Self.grown(0.9, height: self.bounds.height, edge: self.edge)
        self.label.alpha = 0.0
        self.iconView.alpha = 0.0
        self.iconView.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
        UIView.animate(springDuration: 0.5, bounce: 0.22, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction]) {
            self.glass.setMaterialized(true)
            self.transform = .identity
        }
        UIView.animate(withDuration: 0.24, delay: 0.08, options: [.curveEaseOut, .allowUserInteraction]) {
            self.label.alpha = 1.0
            self.iconView.alpha = 1.0
        }
        UIView.animate(springDuration: 0.45, bounce: 0.4, initialSpringVelocity: 0.0, delay: 0.08, options: [.allowUserInteraction]) {
            self.iconView.transform = .identity
        }
        (self.iconView as? GlassToastRecordingPausedView)?.play(after: 0.32)
        // (Read out as it comes: it takes no focus.)
        UIAccessibility.post(notification: .announcement, argument: self.accessibilityLabel)
        if let duration {
            self.hide(after: duration)
        }
    }

    func hide(after delay: Double) {
        self.hiding?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.hide()
        }
        self.hiding = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Goes: the words and the icon first, the glass dematerializing as it settles back into its edge; then out of its
    /// superview.
    func hide() {
        self.hiding?.cancel()
        self.hiding = nil
        guard !self.isGoing else {
            return
        }
        self.isGoing = true
        UIView.animate(withDuration: 0.14, delay: 0.0, options: [.curveEaseIn, .beginFromCurrentState]) {
            self.label.alpha = 0.0
            self.iconView.alpha = 0.0
        }
        UIView.animate(springDuration: 0.34, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.04, options: [.beginFromCurrentState], animations: {
            self.glass.setMaterialized(false)
            self.transform = Self.grown(0.9, height: self.bounds.height, edge: self.edge)
        }, completion: { _ in
            self.removeFromSuperview()
        })
    }
}

/// "Recording paused", alive: a record button's ring, its dot inside; as the toast comes, the dot parts into the two
/// bars of a pause — recording, put on hold — and then they breathe slowly, as a camera's light does on standby, for as
/// long as it waits.
@available(iOS 17.0, *)
final class GlassToastRecordingPausedView: UIView {
    private let ring = CAShapeLayer()
    private let bars = [CALayer(), CALayer()]
    private let barsHolder = CALayer()

    private static let side: CGFloat = 30.0
    private static let ringRadius: CGFloat = 12.5
    private static let ringWidth: CGFloat = 2.2
    /// The record dot: a gap inside the ring, as a record button's.
    private static let dotSide: CGFloat = 13.0
    private static let barSize = CGSize(width: 3.6, height: 11.0)
    private static let barGap: CGFloat = 3.0

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0.0, y: 0.0, width: Self.side, height: Self.side))
        self.isUserInteractionEnabled = false
        let center = CGPoint(x: Self.side / 2.0, y: Self.side / 2.0)
        self.ring.path = UIBezierPath(arcCenter: center, radius: Self.ringRadius, startAngle: 0.0, endAngle: 2.0 * .pi, clockwise: true).cgPath
        self.ring.fillColor = nil
        self.ring.strokeColor = UIColor.white.cgColor
        self.ring.lineWidth = Self.ringWidth
        self.layer.addSublayer(self.ring)
        self.barsHolder.frame = CGRect(x: 0.0, y: 0.0, width: Self.side, height: Self.side)
        self.layer.addSublayer(self.barsHolder)
        for bar in self.bars {
            bar.backgroundColor = UIColor.white.cgColor
            bar.cornerCurve = .continuous
            self.barsHolder.addSublayer(bar)
        }
        self.showDot()
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // (Drawn for its own 30 pt; laid out at that, centred.)
        let offset = CGPoint(x: (self.bounds.width - Self.side) / 2.0, y: (self.bounds.height - Self.side) / 2.0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.ring.frame = CGRect(x: offset.x, y: offset.y, width: Self.side, height: Self.side)
        self.barsHolder.frame = CGRect(x: offset.x, y: offset.y, width: Self.side, height: Self.side)
        CATransaction.commit()
    }

    /// Both bars as the one dot, as it records.
    private func showDot() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in self.bars {
            bar.bounds = CGRect(x: 0.0, y: 0.0, width: Self.dotSide, height: Self.dotSide)
            bar.position = CGPoint(x: Self.side / 2.0, y: Self.side / 2.0)
            bar.cornerRadius = Self.dotSide / 2.0
        }
        CATransaction.commit()
    }

    /// `delay` after now: the dot parts into the pause's two bars on a spring, and they start breathing.
    func play(after delay: Double) {
        let begin = CACurrentMediaTime() + delay
        let bar = Self.barSize
        // (Its layers' own: no implicit animation — under the same keys it would take the springs' place, at once.)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        for (index, layer) in self.bars.enumerated() {
            let side: CGFloat = index == 0 ? -1.0 : 1.0
            let position = CGPoint(x: Self.side / 2.0 + side * (Self.barGap + bar.width) / 2.0, y: Self.side / 2.0)
            let bounds = CGRect(origin: .zero, size: bar)
            let radius = bar.width / 2.0
            for (keyPath, from, to) in [
                ("bounds", NSValue(cgRect: layer.bounds), NSValue(cgRect: bounds)),
                ("position", NSValue(cgPoint: layer.position), NSValue(cgPoint: position)),
                ("cornerRadius", NSNumber(value: Double(layer.cornerRadius)), NSNumber(value: Double(radius)))
            ] as [(String, Any, Any)] {
                let spring = CASpringAnimation(keyPath: keyPath)
                spring.fromValue = from
                spring.toValue = to
                spring.mass = 1.0
                spring.stiffness = 260.0
                spring.damping = 20.0
                spring.duration = spring.settlingDuration
                spring.beginTime = begin
                spring.fillMode = .backwards
                layer.add(spring, forKey: keyPath)
            }
            layer.bounds = bounds
            layer.position = position
            layer.cornerRadius = radius
        }
        // Then breathing: dimmer and a hair smaller, and back, slowly, on and on.
        let breathe = CAKeyframeAnimation(keyPath: "opacity")
        breathe.values = [1.0, 0.38, 1.0]
        breathe.keyTimes = [0.0, 0.5, 1.0]
        breathe.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        breathe.duration = 1.8
        breathe.repeatCount = .infinity
        // (Kept through a trip to the background, which takes finished-when-done animations off.)
        breathe.isRemovedOnCompletion = false
        breathe.beginTime = begin + 0.7
        self.barsHolder.add(breathe, forKey: "breathe")
        let size = CAKeyframeAnimation(keyPath: "transform.scale")
        size.values = [1.0, 0.9, 1.0]
        size.keyTimes = [0.0, 0.5, 1.0]
        size.timingFunctions = breathe.timingFunctions
        size.duration = breathe.duration
        size.repeatCount = .infinity
        size.isRemovedOnCompletion = false
        size.beginTime = breathe.beginTime
        self.barsHolder.add(size, forKey: "size")
    }
}
