import Foundation
import UIKit
import Display
import TelegramPresentationData
import GlassBackgroundComponent

/// A piece of glass whose four edges are on springs, each pulled to the matching edge of a target that is read again
/// on every frame (so a target on the move is followed). The live transcript's field comes up out of the input field
/// as one: it starts as a band on the field's top edge, in the glass container the field's glass is in, so the two are
/// one surface until it has pulled away, and it goes back down into the field the same way.
/// The owner gives it its superview's bounds, there and after `reparent`; all its geometry is in that space, and where
/// its glass is now is `glassFrame`.
public final class ChatInputDictationGlassSpring: UIView {
    public struct Spring {
        /// The spring's response (seconds) and damping fraction.
        public var response: CGFloat
        public var damping: CGFloat
        /// The edge is held still for this long first.
        public var delay: Double

        public init(response: CGFloat, damping: CGFloat, delay: Double = 0.0) {
            self.response = response
            self.damping = damping
            self.delay = delay
        }
    }

    private static let maximumDuration: Double = 1.4
    private static let stepDuration: Double = 1.0 / 240.0

    private let glassView: GlassBackgroundView
    private let isDark: Bool
    private let glassTint: GlassBackgroundView.TintColor
    private let maxCornerRadius: CGFloat

    private var displayLink: SharedDisplayLinkDriver.Link?
    private var startTime: Double = 0.0
    private var lastTickTime: Double = 0.0
    /// Left, top, right, bottom, in the superview, and their speeds.
    private var edges: [CGFloat] = [0.0, 0.0, 0.0, 0.0]
    private var velocities: [CGFloat] = [0.0, 0.0, 0.0, 0.0]
    private var springs: [Spring] = []
    private var target: ((ChatInputDictationGlassSpring) -> CGRect)?
    /// Called once the bottom edge has risen above `y` (the glass has come away from whatever is under it).
    private var separation: (y: CGFloat, action: (ChatInputDictationGlassSpring) -> Void)?
    private var completed: ((ChatInputDictationGlassSpring) -> Void)?
    /// Where its glass is now, in the superview.
    public private(set) var glassFrame = CGRect()

    public init(theme: PresentationTheme, tintColor: GlassBackgroundView.TintColor = .init(kind: .panel), maxCornerRadius: CGFloat) {
        self.glassView = GlassBackgroundView()
        self.glassView.isUserInteractionEnabled = false
        self.isDark = theme.overallDarkAppearance
        self.glassTint = tintColor
        self.maxCornerRadius = maxCornerRadius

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

    /// Runs from `frame` (in the superview) to `target`, which gets this view and answers in its superview. `springs`
    /// are the left, top, right and bottom edges'.
    public func run(from frame: CGRect, to target: @escaping (ChatInputDictationGlassSpring) -> CGRect, springs: [Spring], separation: (y: CGFloat, action: (ChatInputDictationGlassSpring) -> Void)? = nil, completed: @escaping (ChatInputDictationGlassSpring) -> Void) {
        precondition(springs.count == 4)
        self.edges = [frame.minX, frame.minY, frame.maxX, frame.maxY]
        self.velocities = [0.0, 0.0, 0.0, 0.0]
        self.springs = springs
        self.target = target
        self.separation = separation
        self.completed = completed
        self.startTime = CACurrentMediaTime()
        self.lastTickTime = self.startTime
        self.layoutGlass()
        self.displayLink?.invalidate()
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
        self.edges = [self.edges[0] + offset.x, self.edges[1] + offset.y, self.edges[2] + offset.x, self.edges[3] + offset.y]
        if let separation = self.separation {
            self.separation = (separation.y + offset.y, separation.action)
        }
        if let sibling, sibling.superview === view {
            view.insertSubview(self, belowSubview: sibling)
        } else {
            view.addSubview(self)
        }
        self.layoutGlass()
    }

    /// Stops wherever it is.
    public func stop() {
        self.displayLink?.invalidate()
        self.displayLink = nil
        self.target = nil
        self.separation = nil
        self.completed = nil
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(1.0 / 30.0, now - self.lastTickTime)
        self.lastTickTime = now
        let elapsed = now - self.startTime
        guard let target = self.target?(self) else {
            return
        }
        let goals = [target.minX, target.minY, target.maxX, target.maxY]

        var remaining = dt
        var time = elapsed - dt
        while remaining > 1e-6 {
            let step = min(remaining, ChatInputDictationGlassSpring.stepDuration)
            time += step
            for i in 0 ..< 4 {
                let spring = self.springs[i]
                if time < spring.delay {
                    continue
                }
                let omega = 2.0 * CGFloat.pi / spring.response
                let acceleration = -omega * omega * (self.edges[i] - goals[i]) - 2.0 * spring.damping * omega * self.velocities[i]
                self.velocities[i] += acceleration * CGFloat(step)
                self.edges[i] += self.velocities[i] * CGFloat(step)
            }
            remaining -= step
        }
        self.layoutGlass()

        if let separation = self.separation, self.edges[3] < separation.y {
            self.separation = nil
            separation.action(self)
        }

        var isSettled = elapsed > (self.springs.map(\.delay).max() ?? 0.0)
        for i in 0 ..< 4 where abs(self.edges[i] - goals[i]) > 0.5 || abs(self.velocities[i]) > 10.0 {
            isSettled = false
        }
        if isSettled || elapsed > ChatInputDictationGlassSpring.maximumDuration {
            self.edges = goals
            self.layoutGlass()
            if let separation = self.separation {
                self.separation = nil
                separation.action(self)
            }
            self.displayLink?.invalidate()
            self.displayLink = nil
            let completed = self.completed
            self.completed = nil
            self.target = nil
            completed?(self)
        }
    }

    private func layoutGlass() {
        let width = max(2.0, self.edges[2] - self.edges[0])
        let height = max(2.0, self.edges[3] - self.edges[1])
        let frame = CGRect(x: self.edges[0], y: self.edges[1], width: width, height: height)
        self.glassFrame = frame
        self.glassView.frame = frame
        self.glassView.update(size: frame.size, cornerRadius: min(self.maxCornerRadius, height * 0.5, width * 0.5), isDark: self.isDark, tintColor: self.glassTint, isInteractive: false, transition: .immediate)
    }
}
