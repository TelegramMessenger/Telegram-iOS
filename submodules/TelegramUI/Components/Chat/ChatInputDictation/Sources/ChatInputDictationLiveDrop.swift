import Foundation
import UIKit
import Display
import TelegramPresentationData
import GlassBackgroundComponent

/// The live field on its way out of the input field: a drop of the field's glass swells out of the middle of the
/// field's top edge, pinches off and flies up a little past the live field's place, and there, carried on by its
/// momentum, opens out into the live field, its ends running on past their places and back. It is the live field's
/// glass meanwhile; the field shows its own once the drop has settled into its shape. It starts out in the glass
/// container the input field's glass is in, so the two are one surface until it has pulled away.
/// The owner gives it its superview's bounds, there and after `reparent`; all its geometry is in that space, and where
/// its glass is now is `glassFrame`.
public final class ChatInputDictationLiveDrop: UIView {
    /// The bulge on the field's edge: how long it gathers, how big it gets, and how far it rises meanwhile.
    private static let swellDuration: Double = 0.1
    private static let swellStart = CGSize(width: 12.0, height: 6.0)
    private static let swellEnd = CGSize(width: 26.0, height: 20.0)
    private static let swellRise: CGFloat = 11.0
    /// The speed it is thrown up with (points per second).
    private static let launchSpeed: CGFloat = 470.0
    /// It flies to a point this far above the middle of the live field, on a spring (response, damping fraction).
    private static let apexAbove: CGFloat = 22.0
    private static let flightSpring: (response: CGFloat, damping: CGFloat) = (0.4, 1.0)
    private static let dropSide: CGFloat = 30.0
    private static let maximumStretch: CGFloat = 0.16
    /// Opening out: each edge on a spring to the live field's, the ends loosest.
    private static let sideSpring: (response: CGFloat, damping: CGFloat) = (0.48, 1.0)
    private static let topSpring: (response: CGFloat, damping: CGFloat) = (0.36, 1.0)
    private static let bottomSpring: (response: CGFloat, damping: CGFloat) = (0.4, 1.0)
    private static let maximumDuration: Double = 1.6

    private enum Phase {
        case swelling
        case flying
        case opening
        case done
    }

    private let glassView: GlassBackgroundView
    private let isDark: Bool
    private let maxCornerRadius: CGFloat

    private var displayLink: SharedDisplayLinkDriver.Link?
    private var phase: Phase = .swelling
    private var startTime: Double = 0.0
    private var lastTickTime: Double = 0.0
    /// The middle of the input field's top edge, and the edge's height.
    private var origin = CGPoint()
    private var fieldTop: CGFloat = 0.0
    private var position = CGPoint()
    private var velocity = CGPoint()
    /// While opening: its edges (left, top, right, bottom) and their speeds.
    private var edges: [CGFloat] = [0.0, 0.0, 0.0, 0.0]
    private var edgeVelocities: [CGFloat] = [0.0, 0.0, 0.0, 0.0]
    private var target: ((ChatInputDictationLiveDrop) -> CGRect)?
    private var separated: ((ChatInputDictationLiveDrop) -> Void)?
    private var opening: ((ChatInputDictationLiveDrop) -> Void)?
    private var completed: ((ChatInputDictationLiveDrop) -> Void)?
    /// Called on every frame it moves, after it has moved: whatever stands for its shape (`glassFrame`) follows it.
    public var frameUpdated: ((ChatInputDictationLiveDrop) -> Void)?
    /// Where its glass is now, in the superview.
    public private(set) var glassFrame = CGRect()

    public init(theme: PresentationTheme, maxCornerRadius: CGFloat) {
        self.glassView = GlassBackgroundView()
        self.glassView.isUserInteractionEnabled = false
        self.isDark = theme.overallDarkAppearance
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

    /// Swells out of the top edge of `fieldFrame` (the input field, in the superview) and opens out into `target`,
    /// which gets this view and answers in its superview (read on every frame: the live field may grow meanwhile).
    /// `separated` is called once it has pulled away from the field, `opening` as it starts opening out, `completed`
    /// once it has settled into the live field's shape.
    /// `originX`: where along the field's top edge it swells out (its middle by default).
    public func rise(fromTopOf fieldFrame: CGRect, originX: CGFloat? = nil, into target: @escaping (ChatInputDictationLiveDrop) -> CGRect, separated: @escaping (ChatInputDictationLiveDrop) -> Void, opening: @escaping (ChatInputDictationLiveDrop) -> Void, completed: @escaping (ChatInputDictationLiveDrop) -> Void) {
        self.origin = CGPoint(x: originX.flatMap { min(fieldFrame.maxX - 24.0, max(fieldFrame.minX + 24.0, $0)) } ?? fieldFrame.midX, y: fieldFrame.minY)
        self.fieldTop = fieldFrame.minY
        self.target = target
        self.separated = separated
        self.opening = opening
        self.completed = completed
        self.startTime = CACurrentMediaTime()
        self.lastTickTime = self.startTime
        self.position = CGPoint(x: self.origin.x, y: self.origin.y + 3.0)
        let size = ChatInputDictationLiveDrop.swellStart
        self.layout(frame: CGRect(x: self.position.x - size.width * 0.5, y: self.position.y - size.height * 0.5, width: size.width, height: size.height))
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
        self.position = CGPoint(x: self.position.x + offset.x, y: self.position.y + offset.y)
        self.origin = CGPoint(x: self.origin.x + offset.x, y: self.origin.y + offset.y)
        self.fieldTop += offset.y
        self.edges = [self.edges[0] + offset.x, self.edges[1] + offset.y, self.edges[2] + offset.x, self.edges[3] + offset.y]
        let glassFrame = self.glassFrame.offsetBy(dx: offset.x, dy: offset.y)
        if let sibling, sibling.superview === view {
            view.insertSubview(self, belowSubview: sibling)
        } else {
            view.addSubview(self)
        }
        // The same shape where it was: nothing that follows it moves.
        self.glassFrame = glassFrame
        self.glassView.frame = glassFrame
    }

    /// Stops wherever it is.
    public func stop() {
        self.displayLink?.invalidate()
        self.displayLink = nil
        self.target = nil
        self.separated = nil
        self.opening = nil
        self.completed = nil
    }

    private func tick() {
        guard let targetProvider = self.target else {
            return
        }
        let now = CACurrentMediaTime()
        let elapsed = now - self.startTime
        let swell = ChatInputDictationLiveDrop.swellDuration

        if self.phase == .swelling {
            if elapsed < swell {
                // The field's surface bulges: slowly at first, faster as the drop gathers.
                let u = CGFloat(elapsed / swell)
                let eased = liveDropSmoothstep(u)
                let start = ChatInputDictationLiveDrop.swellStart
                let end = ChatInputDictationLiveDrop.swellEnd
                let size = CGSize(width: start.width + (end.width - start.width) * eased, height: start.height + (end.height - start.height) * eased)
                self.position = CGPoint(x: self.origin.x, y: self.origin.y + 3.0 - ChatInputDictationLiveDrop.swellRise * u * u)
                self.layout(frame: CGRect(x: self.position.x - size.width * 0.5, y: self.position.y - size.height * 0.5, width: size.width, height: size.height))
                self.lastTickTime = now
                return
            }
            // It pinches off and is thrown up.
            self.phase = .flying
            self.position = CGPoint(x: self.origin.x, y: self.origin.y + 3.0 - ChatInputDictationLiveDrop.swellRise)
            self.velocity = CGPoint(x: 0.0, y: -ChatInputDictationLiveDrop.launchSpeed)
            self.lastTickTime = self.startTime + swell
        }
        if self.phase == .done {
            return
        }

        let target = targetProvider(self)
        // Small steps keep the springs steady whatever the frame rate.
        var remaining = min(1.0 / 20.0, now - self.lastTickTime)
        self.lastTickTime = now
        while remaining > 1e-6 {
            let dt = CGFloat(min(1.0 / 240.0, remaining))
            remaining -= Double(dt)
            switch self.phase {
            case .flying:
                let apex = CGPoint(x: target.midX, y: target.midY - ChatInputDictationLiveDrop.apexAbove)
                self.velocity.y += liveDropSpring(self.position.y, self.velocity.y, apex.y, ChatInputDictationLiveDrop.flightSpring) * dt
                self.velocity.x += liveDropSpring(self.position.x, self.velocity.x, apex.x, ChatInputDictationLiveDrop.flightSpring) * dt
                self.position.x += self.velocity.x * dt
                self.position.y += self.velocity.y * dt
                // At the top of its flight it opens out, carried on by what is left of its momentum.
                if self.velocity.y > -60.0 || elapsed > swell + 0.4 {
                    self.beginOpening()
                }
            case .opening:
                let goals = [target.minX, target.minY, target.maxX, target.maxY]
                let springs = [ChatInputDictationLiveDrop.sideSpring, ChatInputDictationLiveDrop.topSpring, ChatInputDictationLiveDrop.sideSpring, ChatInputDictationLiveDrop.bottomSpring]
                for i in 0 ..< 4 {
                    self.edgeVelocities[i] += liveDropSpring(self.edges[i], self.edgeVelocities[i], goals[i], springs[i]) * dt
                    self.edges[i] += self.edgeVelocities[i] * dt
                }
            default:
                break
            }
        }

        switch self.phase {
        case .flying:
            // Round, drawn out along its way.
            let speed = abs(self.velocity.y)
            let stretch = ChatInputDictationLiveDrop.maximumStretch * min(1.0, speed / 600.0)
            let side = ChatInputDictationLiveDrop.dropSide
            let size = CGSize(width: side * (1.0 - stretch * 0.5), height: side * (1.0 + stretch))
            self.layout(frame: CGRect(x: self.position.x - size.width * 0.5, y: self.position.y - size.height * 0.5, width: size.width, height: size.height))
        case .opening:
            self.layout(frame: CGRect(x: self.edges[0], y: self.edges[1], width: max(2.0, self.edges[2] - self.edges[0]), height: max(2.0, self.edges[3] - self.edges[1])))
            let goals = [target.minX, target.minY, target.maxX, target.maxY]
            var isSettled = true
            for i in 0 ..< 4 where abs(self.edges[i] - goals[i]) > 0.3 || abs(self.edgeVelocities[i]) > 10.0 {
                isSettled = false
            }
            if isSettled || elapsed > ChatInputDictationLiveDrop.maximumDuration {
                self.phase = .done
                self.layout(frame: target)
                self.displayLink?.invalidate()
                self.displayLink = nil
                let completed = self.completed
                self.stop()
                completed?(self)
                return
            }
        default:
            break
        }

        // Once its bottom is a gap away from the field's edge it is a glass of its own.
        if let separated = self.separated, self.glassFrame.maxY < self.fieldTop - 7.5 {
            self.separated = nil
            separated(self)
        }
    }

    private func beginOpening() {
        if let separated = self.separated {
            self.separated = nil
            separated(self)
        }
        self.phase = .opening
        let frame = self.glassFrame
        self.edges = [frame.minX, frame.minY, frame.maxX, frame.maxY]
        // The ends fly apart; the top and bottom keep the flight's way.
        let spread: CGFloat = 200.0
        self.edgeVelocities = [self.velocity.x - spread, self.velocity.y, self.velocity.x + spread, self.velocity.y]
        if let opening = self.opening {
            self.opening = nil
            opening(self)
        }
    }

    /// The corner radius it has now.
    public var cornerRadius: CGFloat {
        let size = self.glassFrame.size
        return min(self.maxCornerRadius, min(size.width, size.height) * 0.5)
    }

    private func layout(frame: CGRect) {
        self.glassFrame = frame
        let size = frame.size
        self.glassView.frame = frame
        self.glassView.update(size: size, cornerRadius: min(self.maxCornerRadius, min(size.width, size.height) * 0.5), isDark: self.isDark, tintColor: .init(kind: .panel), isInteractive: false, isVisible: true, transition: .immediate)
        self.frameUpdated?(self)
    }
}

/// A damped spring's pull (response in seconds, damping fraction) on `position` towards `target`.
private func liveDropSpring(_ position: CGFloat, _ velocity: CGFloat, _ target: CGFloat, _ spring: (response: CGFloat, damping: CGFloat)) -> CGFloat {
    let omega = 2.0 * CGFloat.pi / spring.response
    return -omega * omega * (position - target) - 2.0 * spring.damping * omega * velocity
}

private func liveDropSmoothstep(_ t: CGFloat) -> CGFloat {
    let x = max(0.0, min(1.0, t))
    return x * x * (3.0 - 2.0 * x)
}
