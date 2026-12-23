import Foundation
import UIKit
import Display
import TelegramPresentationData
import GlassBackgroundComponent
import ComponentFlow

/// The dictation target's circle on its way into the field once the drag has reached it: carrying the stop square it
/// turned into, it flies on with the finger's momentum and a toss upwards, is pulled round into the field, dives in
/// and dips past the stop button before it settles on it, leaving the square to the button. It lives in the glass
/// container the field's glass is in, so as it reaches the field's edge the two merge the way drops do. The owner gives
/// it that container's bounds; all its geometry is in that space.
public final class ChatTextInputDictationDropIsland: UIView {
    /// The stop square as the field's stop button draws it (`ChatInputDictationStopButton`), which the target's glyph
    /// turns into and this one lands on.
    public static let stopSide: CGFloat = 14.0
    public static let stopCornerRadius: CGFloat = 3.5

    /// The toss it is given on top of the finger's momentum (points per second).
    private static let launchVelocity = CGPoint(x: 120.0, y: -520.0)
    /// How much of the finger's speed it flies on with, and the most it takes from it.
    private static let fingerVelocityShare: CGFloat = 0.25
    private static let maximumFingerSpeed: CGFloat = 900.0
    /// The pull to the stop button, as springs (response, damping fraction): sideways it comes straight in, downwards
    /// it dips into the field and settles.
    private static let horizontalSpring: (response: CGFloat, damping: CGFloat) = (0.5, 0.95)
    private static let verticalSpring: (response: CGFloat, damping: CGFloat) = (0.58, 0.72)
    /// The pull builds up over this time (seconds), so the circle first flies on freely, against air friction.
    private static let pullOnset: (start: Double, end: Double) = (0.02, 0.22)
    private static let friction: CGFloat = 1.5
    private static let maximumFlightDuration: Double = 1.2
    /// The circle's size as it reaches the field's edge, and once the field has drawn it in: small enough to be hidden
    /// under the square.
    private static let entrySide: CGFloat = 30.0
    private static let absorbedSide: CGFloat = 8.0
    /// How much the circle draws out along a fast fall or rise, like a drop.
    private static let maximumStretch: CGFloat = 0.1

    private let glassView: GlassBackgroundView
    private let glyphLayer: SimpleShapeLayer
    private let isDark: Bool
    /// The square starts in the target's color and arrives in the stop button's.
    private let startColor: UIColor
    private let endColor: UIColor

    private var displayLink: SharedDisplayLinkDriver.Link?
    private var startTime: Double = 0.0
    private var lastTickTime: Double = 0.0
    private var fromFrame = CGRect()
    private var position = CGPoint()
    private var velocity = CGPoint()
    /// How far the field has drawn the circle in; it never lets go.
    private var absorption: CGFloat = 0.0
    private var fieldFrame: () -> CGRect? = { nil }
    private var glyphCenter: () -> CGPoint? = { nil }
    private var landed: (() -> Void)?
    private var landingTime: Double?

    public init(theme: PresentationTheme) {
        self.glassView = GlassBackgroundView()
        self.glassView.isUserInteractionEnabled = false
        self.glyphLayer = SimpleShapeLayer()
        self.isDark = theme.overallDarkAppearance
        self.startColor = theme.chat.inputPanel.panelControlColor
        self.endColor = theme.chat.inputPanel.inputControlColor

        super.init(frame: CGRect())

        self.isUserInteractionEnabled = false
        self.addSubview(self.glassView)

        let stopSize = CGSize(width: ChatTextInputDictationDropIsland.stopSide, height: ChatTextInputDictationDropIsland.stopSide)
        self.glyphLayer.bounds = CGRect(origin: CGPoint(), size: stopSize)
        self.glyphLayer.path = UIBezierPath(roundedRect: self.glyphLayer.bounds, cornerRadius: ChatTextInputDictationDropIsland.stopCornerRadius).cgPath
        self.glyphLayer.fillColor = self.startColor.cgColor
        self.layer.addSublayer(self.glyphLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
    }

    /// Drops from `fromFrame` (a circle, in the superview), which the finger left moving at `velocity` (points per
    /// second), into the field whose glass is at `fieldFrame`, onto `glyphCenter`, where the stop button's square is.
    /// Both are asked for on every frame, as they are on screen; nil (the field or the button has gone) ends the flight
    /// where it is. `landed` is called as it comes to rest, or ends: the stop button shows its square from then on.
    public func drop(from fromFrame: CGRect, velocity: CGPoint, fieldFrame: @escaping () -> CGRect?, glyphCenter: @escaping () -> CGPoint?, landed: @escaping () -> Void) {
        self.fromFrame = fromFrame
        self.fieldFrame = fieldFrame
        self.glyphCenter = glyphCenter
        self.landed = landed
        self.position = CGPoint(x: fromFrame.midX, y: fromFrame.midY)

        var finger = velocity
        let fingerSpeed = hypot(finger.x, finger.y)
        if fingerSpeed > ChatTextInputDictationDropIsland.maximumFingerSpeed {
            finger = CGPoint(x: finger.x * ChatTextInputDictationDropIsland.maximumFingerSpeed / fingerSpeed, y: finger.y * ChatTextInputDictationDropIsland.maximumFingerSpeed / fingerSpeed)
        }
        let share = ChatTextInputDictationDropIsland.fingerVelocityShare
        self.velocity = CGPoint(x: ChatTextInputDictationDropIsland.launchVelocity.x + finger.x * share, y: ChatTextInputDictationDropIsland.launchVelocity.y + finger.y * share)

        self.startTime = CACurrentMediaTime()
        self.lastTickTime = self.startTime
        self.layout(center: self.position, size: fromFrame.size, isVisible: true)
        self.displayLink = SharedDisplayLinkDriver.shared.add { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let elapsed = now - self.startTime
        guard let glyph = self.glyphCenter(), let field = self.fieldFrame() else {
            self.displayLink?.invalidate()
            self.displayLink = nil
            self.landed?()
            self.landed = nil
            self.removeFromSuperview()
            return
        }

        if self.landingTime == nil {
            self.updateGlyphColor(min(1.0, CGFloat(elapsed / 0.5)))
            // Small steps keep the springs steady whatever the frame rate.
            var remaining = min(1.0 / 20.0, now - self.lastTickTime)
            self.lastTickTime = now
            var time = elapsed - remaining
            while remaining > 1e-6 {
                let dt = min(1.0 / 240.0, remaining)
                self.step(dt: CGFloat(dt), time: time, target: glyph)
                time += dt
                remaining -= dt
            }

            let distance = hypot(self.position.x - glyph.x, self.position.y - glyph.y)
            let speed = hypot(self.velocity.x, self.velocity.y)
            let isSettled = elapsed > 0.3 && distance < 0.8 && speed < 30.0
            if !isSettled && elapsed < ChatTextInputDictationDropIsland.maximumFlightDuration {
                // From the target's circle down to the entry size as it nears; through the edge the field draws it
                // in, under the square, so inside the field it never shows as a lens of its own.
                let near = 1.0 - smoothstep((distance - 20.0) / 100.0)
                var side = self.fromFrame.width + (ChatTextInputDictationDropIsland.entrySide - self.fromFrame.width) * near
                self.absorption = max(self.absorption, smoothstep((self.position.y - (field.minY - 8.0)) / 22.0))
                side += (ChatTextInputDictationDropIsland.absorbedSide - side) * self.absorption
                let stretch = ChatTextInputDictationDropIsland.maximumStretch * min(1.0, abs(self.velocity.y) / 850.0)
                self.layout(center: self.position, size: CGSize(width: side * (1.0 - stretch * 0.5), height: side * (1.0 + stretch)), isVisible: true)
                return
            }

            self.landingTime = elapsed
            let side = ChatTextInputDictationDropIsland.absorbedSide
            self.layout(center: glyph, size: CGSize(width: side, height: side), isVisible: true)
            // Under the square by now: it goes at once (a fade showed as a faint ring through the square).
            self.glassView.isHidden = true
            // The stop button takes the square over where it is, in the same frame: it is the very same square, and a
            // crossfade would show the two translucent squares on top of each other, darker for a moment.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.glyphLayer.isHidden = true
            CATransaction.commit()
            self.landed?()
            self.landed = nil
        }
        if let landingTime = self.landingTime, elapsed > landingTime + 0.2 {
            self.displayLink?.invalidate()
            self.displayLink = nil
            self.removeFromSuperview()
        }
    }

    /// One step of the flight: free at first, then pulled to `target` ever harder.
    private func step(dt: CGFloat, time: Double, target: CGPoint) {
        let onset = ChatTextInputDictationDropIsland.pullOnset
        let pull = smoothstep(CGFloat((time - onset.start) / (onset.end - onset.start)))
        let friction = ChatTextInputDictationDropIsland.friction
        func acceleration(position: CGFloat, velocity: CGFloat, target: CGFloat, spring: (response: CGFloat, damping: CGFloat)) -> CGFloat {
            let omega = 2.0 * CGFloat.pi / spring.response
            let springForce = -omega * omega * (position - target) - 2.0 * spring.damping * omega * velocity
            return pull * springForce - (1.0 - pull) * friction * velocity
        }
        self.velocity.x += acceleration(position: self.position.x, velocity: self.velocity.x, target: target.x, spring: ChatTextInputDictationDropIsland.horizontalSpring) * dt
        self.velocity.y += acceleration(position: self.position.y, velocity: self.velocity.y, target: target.y, spring: ChatTextInputDictationDropIsland.verticalSpring) * dt
        self.position.x += self.velocity.x * dt
        self.position.y += self.velocity.y * dt
    }

    private func layout(center: CGPoint, size: CGSize, isVisible: Bool) {
        self.glassView.frame = CGRect(origin: CGPoint(x: center.x - size.width * 0.5, y: center.y - size.height * 0.5), size: size)
        self.glassView.update(size: size, cornerRadius: min(size.width, size.height) * 0.5, isDark: self.isDark, tintColor: .init(kind: .panel), isInteractive: false, isVisible: isVisible, transition: .immediate)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.glyphLayer.position = center
        CATransaction.commit()
    }

    private func updateGlyphColor(_ fraction: CGFloat) {
        let end = self.endColor.withAlphaComponent(1.0)
        let color = self.startColor.withAlphaComponent(1.0).mixedWith(end, alpha: fraction)
        self.glyphLayer.fillColor = color.cgColor
        let endAlpha = self.endColor.alpha
        self.glyphLayer.opacity = Float(1.0 + (endAlpha - 1.0) * fraction)
    }
}

private func smoothstep(_ t: CGFloat) -> CGFloat {
    let x = max(0.0, min(1.0, t))
    return x * x * (3.0 - 2.0 * x)
}
