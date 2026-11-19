import Foundation
import UIKit
import Display
import TelegramPresentationData
import GlassBackgroundComponent

/// The Enhance control on its way out: a drop of glass that swells out of the top of the island it comes from (the
/// attachment button's), shoots straight up beside the field and sweeps round the field's corner, and as it comes
/// round, carried on by its momentum, spreads out into the control's capsule, the far end running on past its place
/// and back. It is the control's glass meanwhile; the control shows its own once the drop has settled into its shape.
/// It starts out in the glass container the island's glass is in, so the two are one surface until it has pulled away.
/// The owner gives it its superview's bounds, there and after `reparent`; all its geometry is in that space.
public final class ChatInputDictationEnhanceDrop: UIView {
    /// The swelling on the island's edge, and how far into the island it starts.
    private static let swellDuration: Double = 0.08
    private static let swellDepth: CGFloat = 5.0
    private static let swellRise: CGFloat = 9.0
    private static let swellSide: (start: CGFloat, end: CGFloat) = (6.0, 24.0)
    /// The speed it shoots up with (points per second): a base and so much per point it has to rise.
    private static let launchSpeed: (base: CGFloat, perPoint: CGFloat, range: ClosedRange<CGFloat>) = (420.0, 4.2, 500.0 ... 1100.0)
    /// The pull to the start of the control, as springs (response, damping fraction). Sideways it is held back until
    /// it rises past the field's top edge (from `sideOnset.start` below it to `sideOnset.end` above it), which takes
    /// it round the field's corner.
    private static let verticalSpring: (response: CGFloat, damping: CGFloat) = (0.4, 0.74)
    private static let horizontalSpring: (response: CGFloat, damping: CGFloat) = (0.34, 0.5)
    private static let sideOnset: (start: CGFloat, end: CGFloat) = (6.0, 18.0)
    /// Spreading out into the capsule: each edge on a spring to the control's, the far one loosest.
    private static let leadingSpring: (response: CGFloat, damping: CGFloat) = (0.3, 0.82)
    private static let trailingSpring: (response: CGFloat, damping: CGFloat) = (0.36, 0.66)
    private static let edgeSpring: (response: CGFloat, damping: CGFloat) = (0.28, 0.75)
    private static let maximumDuration: Double = 1.4
    /// How much it draws out along a fast flight.
    private static let maximumStretch: CGFloat = 0.14

    private enum Phase {
        case swelling
        case flying
        case spreading
        case done
    }

    private let glassView: GlassBackgroundView
    private let isDark: Bool

    private var displayLink: SharedDisplayLinkDriver.Link?
    private var phase: Phase = .swelling
    private var startTime: Double = 0.0
    private var lastTickTime: Double = 0.0
    private var origin = CGPoint()
    /// The control's glass, where it ends up.
    private var targetFrame = CGRect()
    private var fieldTop: CGFloat = 0.0
    private var fieldLeft: CGFloat = 0.0
    private var position = CGPoint()
    private var velocity = CGPoint()
    private var launchPosition = CGPoint()
    /// Where its glass is now.
    private var glassFrame = CGRect()
    /// While spreading: its edges (left, top, right, bottom) and their speeds.
    private var edges: [CGFloat] = [0.0, 0.0, 0.0, 0.0]
    private var edgeVelocities: [CGFloat] = [0.0, 0.0, 0.0, 0.0]
    private var spreading: ((ChatInputDictationEnhanceDrop) -> Void)?
    private var completed: ((ChatInputDictationEnhanceDrop) -> Void)?

    public init(theme: PresentationTheme) {
        self.glassView = GlassBackgroundView()
        self.glassView.isUserInteractionEnabled = false
        self.isDark = theme.overallDarkAppearance

        super.init(frame: CGRect())

        self.isUserInteractionEnabled = false
        self.addSubview(self.glassView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
    }

    /// Swells out of the top edge of an island at `origin` (the middle of that edge, in the superview), flies round
    /// the corner of the field (its top edge at `fieldTop`, its left at `fieldLeft`) and spreads out into
    /// `targetFrame`, the control's glass. `spreading` is called as it starts spreading out (clear of the field by
    /// then), `completed` once it has settled into the control's shape.
    public func rise(from origin: CGPoint, into targetFrame: CGRect, fieldTop: CGFloat, fieldLeft: CGFloat, spreading: @escaping (ChatInputDictationEnhanceDrop) -> Void, completed: @escaping (ChatInputDictationEnhanceDrop) -> Void) {
        self.origin = origin
        self.targetFrame = targetFrame
        self.fieldTop = fieldTop
        self.fieldLeft = fieldLeft
        self.spreading = spreading
        self.completed = completed
        self.position = CGPoint(x: origin.x, y: origin.y + ChatInputDictationEnhanceDrop.swellDepth)
        self.startTime = CACurrentMediaTime()
        self.lastTickTime = self.startTime
        let startSide = ChatInputDictationEnhanceDrop.swellSide.start
        self.layout(frame: CGRect(x: self.position.x - startSide * 0.5, y: self.position.y - startSide * 0.5, width: startSide, height: startSide))
        self.displayLink = SharedDisplayLinkDriver.shared.add { [weak self] _ in
            self?.tick()
        }
    }

    /// Moves it to `view`, where it goes on; the owner then gives it `view`'s bounds.
    public func reparent(to view: UIView, below sibling: UIView?) {
        guard let superview = self.superview, superview !== view else {
            return
        }
        let offset = superview.convert(CGPoint(), to: view)
        func move(_ point: CGPoint) -> CGPoint {
            return CGPoint(x: point.x + offset.x, y: point.y + offset.y)
        }
        self.position = move(self.position)
        self.origin = move(self.origin)
        self.launchPosition = move(self.launchPosition)
        self.targetFrame = self.targetFrame.offsetBy(dx: offset.x, dy: offset.y)
        self.fieldTop += offset.y
        self.fieldLeft += offset.x
        self.edges = [self.edges[0] + offset.x, self.edges[1] + offset.y, self.edges[2] + offset.x, self.edges[3] + offset.y]
        let glassFrame = self.glassFrame.offsetBy(dx: offset.x, dy: offset.y)
        if let sibling, sibling.superview === view {
            view.insertSubview(self, belowSubview: sibling)
        } else {
            view.addSubview(self)
        }
        self.layout(frame: glassFrame)
    }

    /// Stops wherever it is.
    public func stop() {
        self.displayLink?.invalidate()
        self.displayLink = nil
        self.spreading = nil
        self.completed = nil
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let elapsed = now - self.startTime
        let swell = ChatInputDictationEnhanceDrop.swellDuration
        let swellSide = ChatInputDictationEnhanceDrop.swellSide

        switch self.phase {
        case .swelling:
            if elapsed < swell {
                // The island's surface bulges: slowly at first, faster as the drop gathers.
                let u = CGFloat(elapsed / swell)
                self.position = CGPoint(x: self.origin.x, y: self.origin.y + ChatInputDictationEnhanceDrop.swellDepth - ChatInputDictationEnhanceDrop.swellRise * u * u)
                let side = swellSide.start + (swellSide.end - swellSide.start) * enhanceDropSmoothstep(u)
                self.layout(frame: CGRect(x: self.position.x - side * 0.5, y: self.position.y - side * 0.5, width: side, height: side))
                self.lastTickTime = now
                return
            }
            // It pinches off and shoots straight up, the faster the higher it has to go.
            self.phase = .flying
            self.position = CGPoint(x: self.origin.x, y: self.origin.y + ChatInputDictationEnhanceDrop.swellDepth - ChatInputDictationEnhanceDrop.swellRise)
            self.launchPosition = self.position
            let launch = ChatInputDictationEnhanceDrop.launchSpeed
            let flightTarget = self.flightTarget
            let speed = min(launch.range.upperBound, max(launch.range.lowerBound, launch.base + launch.perPoint * (self.position.y - flightTarget.y)))
            self.velocity = CGPoint(x: 0.0, y: -speed)
            self.lastTickTime = self.startTime + swell
        case .flying, .spreading:
            break
        case .done:
            return
        }

        // Small steps keep the springs steady whatever the frame rate.
        var remaining = min(1.0 / 20.0, now - self.lastTickTime)
        self.lastTickTime = now
        while remaining > 1e-6 {
            let dt = min(1.0 / 240.0, remaining)
            remaining -= dt
            switch self.phase {
            case .flying:
                self.fly(dt: CGFloat(dt))
                // Round the corner: from here on it spreads out into the control, carried on by its momentum.
                if (self.position.x >= self.fieldLeft - 4.0 && self.position.y < self.fieldTop) || elapsed > 0.6 {
                    self.beginSpreading()
                }
            case .spreading:
                self.spread(dt: CGFloat(dt))
            default:
                break
            }
        }

        switch self.phase {
        case .flying:
            let total = hypot(self.flightTarget.x - self.launchPosition.x, self.flightTarget.y - self.launchPosition.y)
            let covered = hypot(self.position.x - self.launchPosition.x, self.position.y - self.launchPosition.y)
            let progress = total > 1.0 ? min(1.0, covered / total) : 1.0
            let side = swellSide.end + (self.targetFrame.height - swellSide.end) * enhanceDropSmoothstep(progress)
            // Drawn out along its way.
            let speed = hypot(self.velocity.x, self.velocity.y)
            let stretch = ChatInputDictationEnhanceDrop.maximumStretch * min(1.0, speed / 700.0)
            let along = speed > 1.0 ? CGPoint(x: abs(self.velocity.x) / speed, y: abs(self.velocity.y) / speed) : CGPoint()
            let size = CGSize(width: side * (1.0 + stretch * along.x - stretch * 0.5 * along.y), height: side * (1.0 + stretch * along.y - stretch * 0.5 * along.x))
            self.layout(frame: CGRect(x: self.position.x - size.width * 0.5, y: self.position.y - size.height * 0.5, width: size.width, height: size.height))
        case .spreading:
            let target = [self.targetFrame.minX, self.targetFrame.minY, self.targetFrame.maxX, self.targetFrame.maxY]
            var isSettled = true
            for i in 0 ..< 4 where abs(self.edges[i] - target[i]) > 0.3 || abs(self.edgeVelocities[i]) > 10.0 {
                isSettled = false
            }
            if isSettled || elapsed > ChatInputDictationEnhanceDrop.maximumDuration {
                self.phase = .done
                self.layout(frame: self.targetFrame)
                self.displayLink?.invalidate()
                self.displayLink = nil
                if let completed = self.completed {
                    self.completed = nil
                    completed(self)
                }
            } else {
                self.layout(frame: CGRect(x: self.edges[0], y: self.edges[1], width: max(1.0, self.edges[2] - self.edges[0]), height: max(1.0, self.edges[3] - self.edges[1])))
            }
        default:
            break
        }
    }

    /// Where it flies to: the control's leading end.
    private var flightTarget: CGPoint {
        return CGPoint(x: self.targetFrame.minX + self.targetFrame.height * 0.5, y: self.targetFrame.midY)
    }

    /// One step of the flight: up, and sideways once it has risen past the field's top edge.
    private func fly(dt: CGFloat) {
        let onset = ChatInputDictationEnhanceDrop.sideOnset
        let gate = enhanceDropSmoothstep((self.fieldTop + onset.start - self.position.y) / (onset.start + onset.end))
        let target = self.flightTarget
        self.velocity.y += enhanceDropSpring(self.position.y, self.velocity.y, target.y, ChatInputDictationEnhanceDrop.verticalSpring) * dt
        self.velocity.x += gate * enhanceDropSpring(self.position.x, self.velocity.x, target.x, ChatInputDictationEnhanceDrop.horizontalSpring) * dt
        self.position.x += self.velocity.x * dt
        self.position.y += self.velocity.y * dt
    }

    private func beginSpreading() {
        self.phase = .spreading
        let frame = self.glassFrame
        self.edges = [frame.minX, frame.minY, frame.maxX, frame.maxY]
        self.edgeVelocities = [self.velocity.x, self.velocity.y, self.velocity.x, self.velocity.y]
        if let spreading = self.spreading {
            self.spreading = nil
            spreading(self)
        }
    }

    /// One step of spreading out: every edge on its own spring to the control's.
    private func spread(dt: CGFloat) {
        let target = [self.targetFrame.minX, self.targetFrame.minY, self.targetFrame.maxX, self.targetFrame.maxY]
        let springs = [ChatInputDictationEnhanceDrop.leadingSpring, ChatInputDictationEnhanceDrop.edgeSpring, ChatInputDictationEnhanceDrop.trailingSpring, ChatInputDictationEnhanceDrop.edgeSpring]
        for i in 0 ..< 4 {
            self.edgeVelocities[i] += enhanceDropSpring(self.edges[i], self.edgeVelocities[i], target[i], springs[i]) * dt
            self.edges[i] += self.edgeVelocities[i] * dt
        }
    }

    private func layout(frame: CGRect) {
        self.glassFrame = frame
        let size = frame.size
        self.glassView.frame = frame
        self.glassView.update(size: size, cornerRadius: min(size.width, size.height) * 0.5, isDark: self.isDark, tintColor: .init(kind: .panel), isInteractive: false, isVisible: true, transition: .immediate)
    }
}

/// A damped spring's pull (response in seconds, damping fraction) on `position` towards `target`.
private func enhanceDropSpring(_ position: CGFloat, _ velocity: CGFloat, _ target: CGFloat, _ spring: (response: CGFloat, damping: CGFloat)) -> CGFloat {
    let omega = 2.0 * CGFloat.pi / spring.response
    return -omega * omega * (position - target) - 2.0 * spring.damping * omega * velocity
}

private func enhanceDropSmoothstep(_ t: CGFloat) -> CGFloat {
    let x = max(0.0, min(1.0, t))
    return x * x * (3.0 - 2.0 * x)
}
