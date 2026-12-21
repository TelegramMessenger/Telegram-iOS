import SwiftUI
import UIKit

/// A hint on dark glass: a capsule over the point it is about, with a tail down to it (or, by a button in a column, on
/// its left with the tail out of its right end) — one outline, the tail's sides
/// running into the capsule's edge without a corner and meeting in a rounded tip (on iOS 26 real glass in that very
/// shape, its rim light going round the tail too). It grows out of the tail's tip — all of it at once, keeping its
/// shape, with a little spring — its words coming in after it, and shrinks back into the tip.
@available(iOS 17.0, *)
final class GlassTooltipView: UIView {
    enum Content {
        /// A line of words; `**…**` marks words in bold, as Telegram's hints have them.
        case text(String, badge: String?)
        /// A line of words over a bar of signs to tap, as Telegram's reactions bar: each in a square cell of its own, as
        /// big as the width allows. They pop in one after another, then a wave runs along them until a finger is on the
        /// bar. Under the finger a sign grows and lifts (sliding along picks another); let go on one, it is tapped
        /// (`onSign`).
        case picker(title: String, signs: [String])
    }

    private let content: Content
    /// The glass in the bubble's shape: SwiftUI's glass takes any shape (UIKit's only capsules and rounded
    /// rectangles); before iOS 26, a dark blur masked to it.
    private var glass: UIView?
    private let words = UIView()
    private var signViews: [DualVideoMessageTextView] = []
    /// A sign tapped: its index, and its middle (in this view).
    var onSign: ((Int, CGPoint) -> Void)?
    /// A finger came down on it (it is in use: it stays up a while longer).
    var onTouch: (() -> Void)?
    /// The sign under the finger.
    private var pressedSign: Int?
    private let hoverFeedback = UISelectionFeedbackGenerator()

    /// The tail: from the capsule's edge down to its tip, and half as wide at its base.
    static let tailHeight: CGFloat = 8.0
    static let tailHalfWidth: CGFloat = 10.0
    private static let tint = UIColor(white: 0.06, alpha: 0.62)

    init(content: Content) {
        self.content = content
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        self.addSubview(self.words)
        switch content {
        case let .text(text, badge):
            let label = DualVideoMessageTextView()
            let line = NSMutableAttributedString()
            for (index, part) in text.components(separatedBy: "**").enumerated() where !part.isEmpty {
                line.append(NSAttributedString(string: part, attributes: [.font: UIFont.systemFont(ofSize: 15.0, weight: index % 2 == 1 ? .bold : .medium), .kern: -0.24, .foregroundColor: UIColor.white]))
            }
            label.attributedText = line
            self.words.addSubview(label)
            if let badge {
                let tag = DualVideoMessageTextView()
                tag.attributedText = NSAttributedString(string: badge, attributes: [.font: UIFont.systemFont(ofSize: 11.0, weight: .semibold), .kern: -0.078, .foregroundColor: UIColor.white])
                tag.textAlignment = .center
                tag.backgroundColor = DualVideoMessageColors.badge
                tag.layer.cornerRadius = 10.0
                tag.layer.cornerCurve = .continuous
                tag.clipsToBounds = true
                self.words.addSubview(tag)
            }
        case let .picker(title, signs):
            let label = DualVideoMessageTextView()
            label.numberOfLines = 2
            label.textAlignment = .center
            label.attributedText = NSAttributedString(string: title, attributes: [.font: UIFont.systemFont(ofSize: 13.0, weight: .semibold), .kern: -0.08, .foregroundColor: UIColor(white: 1.0, alpha: 0.85)])
            self.words.addSubview(label)
            for sign in signs {
                let view = DualVideoMessageTextView()
                view.text = sign
                view.textAlignment = .center
                view.isAccessibilityElement = true
                view.accessibilityLabel = sign
                view.accessibilityTraits = .button
                self.words.addSubview(view)
                self.signViews.append(view)
            }
            self.isUserInteractionEnabled = true
            let press = UILongPressGestureRecognizer(target: self, action: #selector(self.pressed(_:)))
            press.minimumPressDuration = 0.0
            self.addGestureRecognizer(press)
        }
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// Where the tooltip goes, for its parent to apply: the view's bounds size, its layer's anchor point (the tail's
    /// tip, which it grows out of and shrinks into) and position (the tip, in the parent's coordinates), and the shape
    /// its glass takes.
    struct Placement: Equatable {
        enum Shape: Equatable {
            /// The capsule with the tail under it at `tailX`.
            case tailBelow(tailX: CGFloat)
            /// The capsule with the tail out of its right end.
            case tailRight
        }

        var size: CGSize
        var anchorPoint: CGPoint
        var position: CGPoint
        var shape: Shape
    }

    /// The placement with the tail's tip on `tip` (the parent's coordinates), the capsule (`content`, as `measure()`
    /// gives it) over it starting at `leftEdge`, or with `leftEdge` nil centred over it (kept 16 pt inside `width`).
    static func placement(content size: CGSize, arrowTip tip: CGPoint, leftEdge: CGFloat?, within width: CGFloat = .greatestFiniteMagnitude) -> Placement {
        let left: CGFloat
        if let leftEdge {
            // (Far enough right that the tail still sits on the straight edge, over the point.)
            left = max(leftEdge, tip.x - (size.width - size.height / 2.0 - self.tailHalfWidth))
        } else {
            left = max(16.0, min(tip.x - size.width / 2.0, width - 16.0 - size.width))
        }
        // The tail on the capsule's straight bottom edge, right over the point.
        let tailX = min(max(tip.x - left, size.height / 2.0 + self.tailHalfWidth), size.width - size.height / 2.0 - self.tailHalfWidth)
        let bounds = CGRect(x: 0.0, y: 0.0, width: size.width, height: size.height + self.tailHeight)
        // Scaling grows it out of (and back into) the tail's tip, which is on the point.
        return Placement(size: bounds.size, anchorPoint: CGPoint(x: tailX / bounds.width, y: 1.0), position: CGPoint(x: left + tailX, y: tip.y), shape: .tailBelow(tailX: tailX))
    }

    /// The placement with the tail's tip on `tip` (the parent's coordinates), the capsule on its left, level with it —
    /// for a button in a column, whose neighbours are over and under it.
    static func placement(content size: CGSize, pointingRightAt tip: CGPoint) -> Placement {
        return Placement(size: CGSize(width: size.width + self.tailHeight, height: size.height), anchorPoint: CGPoint(x: 1.0, y: 0.5), position: tip, shape: .tailRight)
    }

    /// Its words laid out in the capsule, and the capsule's size (without the tail): what `placement` takes. A bar of signs
    /// fits `availableWidth`.
    func measure(availableWidth: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        return self.layoutWords(availableWidth: availableWidth)
    }

    /// Lays out its words and glass in its bounds, which its parent has set from a placement (the shape says where the
    /// tail is).
    func update(shape: Placement.Shape) {
        let size = self.bounds.size
        switch shape {
        case let .tailBelow(tailX):
            let body = size.height - Self.tailHeight
            self.words.frame = CGRect(x: 0.0, y: 0.0, width: size.width, height: body)
            self.setGlass(Self.bubblePath(size: size, body: body, tailX: tailX))
        case .tailRight:
            let body = size.width - Self.tailHeight
            self.words.frame = CGRect(x: 0.0, y: 0.0, width: body, height: size.height)
            self.setGlass(Self.sideBubblePath(size: size, body: body))
        }
    }

    private func setGlass(_ path: UIBezierPath) {
        self.glass?.removeFromSuperview()
        let glass = Self.makeGlass(path: path, size: self.bounds.size)
        glass.frame = self.bounds
        self.insertSubview(glass, at: 0)
        self.glass = glass
    }

    /// Its words laid out in the capsule, and the capsule's size.
    private func layoutWords(availableWidth: CGFloat) -> CGSize {
        let size: CGSize
        switch self.content {
        case .text:
            let label = self.words.subviews[0] as! DualVideoMessageTextView
            label.sizeToFit()
            var contentWidth = ceil(label.bounds.width)
            if self.words.subviews.count > 1, let tag = self.words.subviews[1] as? DualVideoMessageTextView {
                tag.sizeToFit()
                let tagSize = CGSize(width: ceil(tag.bounds.width) + 12.0, height: 20.0)
                tag.frame = CGRect(x: 16.0 + contentWidth + 6.0, y: (40.0 - tagSize.height) / 2.0, width: tagSize.width, height: tagSize.height)
                contentWidth += 6.0 + tagSize.width
            }
            label.frame.origin = CGPoint(x: 16.0, y: (40.0 - label.bounds.height) / 2.0)
            size = CGSize(width: 16.0 + contentWidth + 16.0, height: 40.0)
        case .picker:
            let label = self.words.subviews[0] as! DualVideoMessageTextView
            // Square cells, as big as fits (40 pt at most), the sign in the middle of each: they line up evenly whatever
            // each glyph's own width.
            let inset: CGFloat = 12.0
            let titleInset: CGFloat = inset + 12.0
            let titleSize = label.sizeThatFits(CGSize(width: min(10000.0, availableWidth - 2.0 * titleInset), height: 10000.0))
            let count = CGFloat(self.signViews.count)
            let cell = min(40.0, floor((availableWidth - 2.0 * inset) / count))
            let rowWidth = cell * count
            size = CGSize(width: max(rowWidth + 2.0 * inset, titleSize.width + 2.0 * titleInset), height: 10.0 + titleSize.height + 2.0 + cell + 8.0)
            label.frame = CGRect(origin: CGPoint(x: (size.width - titleSize.width) / 2.0, y: 10.0), size: titleSize)
            let font = UIFont.systemFont(ofSize: floor(cell * 0.7))
            for (index, view) in self.signViews.enumerated() {
                view.font = font
                view.bounds = CGRect(x: 0.0, y: 0.0, width: cell, height: cell)
                view.center = CGPoint(x: (size.width - rowWidth) / 2.0 + cell * (CGFloat(index) + 0.5), y: 10.0 + titleSize.height + 2.0 + cell / 2.0)
            }
        }
        return size
    }

    // MARK: Picker

    @objc private func pressed(_ recognizer: UILongPressGestureRecognizer) {
        let point = recognizer.location(in: self.words)
        // (A little above and below a cell counts too: the bar is short.)
        let index = self.signViews.firstIndex { $0.frame.insetBy(dx: 0.0, dy: -10.0).contains(point) }
        switch recognizer.state {
        case .began:
            // (The wave would bob the signs about under the finger.)
            for view in self.signViews {
                view.layer.removeAnimation(forKey: "wave")
            }
            self.hoverFeedback.prepare()
            self.onTouch?()
            self.setPressedSign(index)
        case .changed:
            self.setPressedSign(index)
        case .ended:
            self.setPressedSign(nil)
            if let index {
                let view = self.signViews[index]
                // (It gives a little pop as it goes.)
                Nudge.add("transform.scale", peak: 0.3, to: view.layer)
                self.onSign?(index, self.words.convert(view.center, to: self))
            }
        default:
            self.setPressedSign(nil)
        }
    }

    /// The sign under the finger grows and lifts a little; the one before settles back.
    private func setPressedSign(_ index: Int?) {
        guard index != self.pressedSign else {
            return
        }
        self.pressedSign = index
        if index != nil {
            self.hoverFeedback.selectionChanged()
        }
        UIView.animate(springDuration: 0.3, bounce: 0.3, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            for (position, view) in self.signViews.enumerated() {
                view.transform = position == index ? CGAffineTransform(translationX: 0.0, y: -5.0).scaledBy(x: 1.32, y: 1.32) : .identity
            }
        }
    }

    /// The capsule (`body` tall) with the tail under it at `tailX`: along the bottom edge to the tail, down its side
    /// to a rounded tip and up the other — its sides leave the edge level, so there is no corner where they join.
    static func bubblePath(size: CGSize, body: CGFloat, tailX: CGFloat) -> UIBezierPath {
        let radius = body / 2.0
        let half = self.tailHalfWidth
        let tip = CGPoint(x: tailX, y: body + self.tailHeight)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: radius, y: 0.0))
        path.addLine(to: CGPoint(x: size.width - radius, y: 0.0))
        path.addArc(withCenter: CGPoint(x: size.width - radius, y: radius), radius: radius, startAngle: -.pi / 2.0, endAngle: .pi / 2.0, clockwise: true)
        path.addLine(to: CGPoint(x: tailX + half, y: body))
        path.addCurve(to: tip, controlPoint1: CGPoint(x: tailX + half * 0.45, y: body), controlPoint2: CGPoint(x: tailX + half * 0.24, y: tip.y))
        path.addCurve(to: CGPoint(x: tailX - half, y: body), controlPoint1: CGPoint(x: tailX - half * 0.24, y: tip.y), controlPoint2: CGPoint(x: tailX - half * 0.45, y: body))
        path.addLine(to: CGPoint(x: radius, y: body))
        path.addArc(withCenter: CGPoint(x: radius, y: radius), radius: radius, startAngle: .pi / 2.0, endAngle: 1.5 * .pi, clockwise: true)
        path.close()
        return path
    }

    /// The capsule (`body` wide) with the tail out of its right end, level with its middle: round the end to where the
    /// tail starts, out to a rounded tip and back — its sides leave the round end along it, so there is no corner where
    /// they join, and they start as far apart as a tail at the bottom does.
    static func sideBubblePath(size: CGSize, body: CGFloat) -> UIBezierPath {
        let radius = size.height / 2.0
        let half = self.tailHalfWidth
        let center = CGPoint(x: body - radius, y: radius)
        let angle = asin(min(1.0, half / radius))
        let upper = CGPoint(x: center.x + radius * cos(angle), y: center.y - radius * sin(angle))
        let lower = CGPoint(x: upper.x, y: center.y + radius * sin(angle))
        let tip = CGPoint(x: size.width, y: radius)
        // (From the round end along its tangent, as a bottom tail leaves the straight edge.)
        let lead = half * 0.55
        let path = UIBezierPath()
        path.move(to: CGPoint(x: radius, y: 0.0))
        path.addLine(to: CGPoint(x: center.x, y: 0.0))
        path.addArc(withCenter: center, radius: radius, startAngle: -.pi / 2.0, endAngle: -angle, clockwise: true)
        path.addCurve(to: tip, controlPoint1: CGPoint(x: upper.x + lead * sin(angle), y: upper.y + lead * cos(angle)), controlPoint2: CGPoint(x: tip.x, y: tip.y - half * 0.24))
        path.addCurve(to: lower, controlPoint1: CGPoint(x: tip.x, y: tip.y + half * 0.24), controlPoint2: CGPoint(x: lower.x + lead * sin(angle), y: lower.y - lead * cos(angle)))
        path.addArc(withCenter: center, radius: radius, startAngle: angle, endAngle: .pi / 2.0, clockwise: true)
        path.addLine(to: CGPoint(x: radius, y: size.height))
        path.addArc(withCenter: CGPoint(x: radius, y: radius), radius: radius, startAngle: .pi / 2.0, endAngle: 1.5 * .pi, clockwise: true)
        path.close()
        return path
    }

    private static func makeGlass(path: UIBezierPath, size: CGSize) -> UIView {
        if #available(iOS 26.0, *) {
            let host = UIHostingController(rootView: TooltipGlass(path: Path(path.cgPath), tint: Color(uiColor: self.tint)))
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            host.view.isUserInteractionEnabled = false
            return host.view
        }
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        let shape = CAShapeLayer()
        shape.path = path.cgPath
        let mask = UIView(frame: CGRect(origin: .zero, size: size))
        mask.layer.addSublayer(shape)
        blur.mask = mask
        return blur
    }

    func animateIn() {
        self.alpha = 0.0
        self.transform = CGAffineTransform(scaleX: 0.4, y: 0.4)
        self.words.alpha = 0.0
        UIView.animate(withDuration: 0.12, delay: 0.0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.alpha = 1.0
        }
        UIView.animate(springDuration: 0.42, bounce: 0.24, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction]) {
            self.transform = .identity
        }
        UIView.animate(withDuration: 0.22, delay: 0.1, options: [.curveEaseOut, .allowUserInteraction]) {
            self.words.alpha = 1.0
        }
        self.animateSigns(delay: 0.2)
    }

    /// The signs pop in one after another, then a wave runs along them, again and again while it is up.
    private func animateSigns(delay: Double) {
        let now = CACurrentMediaTime()
        let count = Double(self.signViews.count)
        for (index, view) in self.signViews.enumerated() {
            view.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
            view.alpha = 0.0
            UIView.animate(springDuration: 0.42, bounce: 0.45, initialSpringVelocity: 0.0, delay: delay + Double(index) * 0.05, options: [.allowUserInteraction]) {
                view.transform = .identity
                view.alpha = 1.0
            }
            // The wave: each sign hops and grows a little in turn, a beat after its neighbour.
            let hop = CAKeyframeAnimation(keyPath: "transform")
            var up = CATransform3DMakeTranslation(0.0, -5.0, 0.0)
            up = CATransform3DScale(up, 1.18, 1.18, 1.0)
            hop.values = [CATransform3DIdentity, up, CATransform3DIdentity, CATransform3DIdentity]
            hop.keyTimes = [0.0, 0.08, 0.18, 1.0]
            hop.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(name: .linear)]
            hop.duration = 0.075 * count + 0.9
            hop.repeatCount = .infinity
            hop.beginTime = now + delay + 0.05 * count + 0.35 + Double(index) * 0.075
            hop.fillMode = .backwards
            // (On top of the sign's own transform: waiting to start, it must not hold the pop-in at its end.)
            hop.isAdditive = true
            view.layer.add(hop, forKey: "wave")
        }
    }

    func animateOut(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.1, delay: 0.0, options: [.beginFromCurrentState]) {
            self.words.alpha = 0.0
        }
        UIView.animate(springDuration: 0.26, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.03, options: [.beginFromCurrentState], animations: {
            self.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
            self.alpha = 0.0
        }, completion: { _ in
            completion()
        })
    }
}

/// The tooltip's glass: Liquid Glass, dark, in the bubble's outline (tail and all).
@available(iOS 26.0, *)
private struct TooltipGlass: View {
    let path: Path
    let tint: Color

    var body: some View {
        Color.clear
            .glassEffect(.regular.tint(self.tint), in: TooltipBubbleShape(path: self.path))
    }
}

@available(iOS 17.0, *)
private struct TooltipBubbleShape: Shape {
    let path: Path

    func path(in rect: CGRect) -> Path {
        return self.path
    }
}
