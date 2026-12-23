import Foundation
import UIKit
import Display

/// The send button while a message is rewritten before it goes ("Always use in this chat"). The paper plane is in
/// flight, the way Telegram's plane logo flies on the QR code screen (PlaneLogoPlain: a fine shake, a slow drift and
/// sway, speed streaks rushing past it inside the button), a little smaller so it keeps clear of the button's edge. A
/// comet of light with a fading, prism-tinted tail runs round the button's capsule just inside its edge for as long as
/// the rewrite lasts, and the rim glows and breathes. When the message goes, the light dies down and the plane dashes
/// off into the button's edge, gone through it, together with the message. It covers the button's own glyph (the owner
/// hides that one) and draws the very same image in the same place.
public final class ChatInputDictationSendFlightView: UIView {
    /// PlaneLogoPlain's numbers (a 512-unit canvas at 60 fps), in the glyph's terms: its plane is 270 units wide.
    private static let loopDuration: Double = 54.0 / 60.0
    private static let planeUnits: CGFloat = 270.0
    private static let glyphWidth: CGFloat = 22.0
    /// The plane in flight, so it keeps clear of the light on the edge.
    private static let flightScale: CGFloat = 0.78
    /// The light's line, inside the button's edge.
    private static let ringInset: CGFloat = 2.25
    private static let lineWidth: CGFloat = 2.0
    /// One lap of the chasing comet.
    private static let lapDuration: Double = 1.25
    /// The comet's tail, in laps: brightest nearest the head.
    private static let tail: [(length: CGFloat, alpha: CGFloat)] = [(0.06, 1.0), (0.13, 0.75), (0.22, 0.45), (0.34, 0.22)]

    private struct Streak {
        let from: CGPoint
        let to: CGPoint
        /// In frames of the loop: shown from `start` to `end`, fading in over 3 and out over 2.
        let start: Double
        let end: Double
    }

    /// The streaks of PlaneLogoPlain, folded into one loop (positions on its 512 canvas).
    private static let streaks: [Streak] = [
        Streak(from: CGPoint(x: 306.0, y: 219.75), to: CGPoint(x: 156.0, y: 433.75), start: 6.0, end: 24.0),
        Streak(from: CGPoint(x: 295.0, y: 115.75), to: CGPoint(x: 61.0, y: 251.75), start: 7.0, end: 24.0),
        Streak(from: CGPoint(x: 425.5, y: 256.75), to: CGPoint(x: 330.0, y: 420.75), start: 16.0, end: 34.0),
        Streak(from: CGPoint(x: 274.0, y: 94.75), to: CGPoint(x: 98.0, y: 197.75), start: 20.0, end: 37.0),
        Streak(from: CGPoint(x: 342.0, y: 179.75), to: CGPoint(x: 91.0, y: 347.75), start: 19.0, end: 37.0),
        Streak(from: CGPoint(x: 421.0, y: 171.75), to: CGPoint(x: 206.0, y: 447.75), start: 26.0, end: 45.0),
        Streak(from: CGPoint(x: 307.0, y: 75.75), to: CGPoint(x: 80.0, y: 166.75), start: 34.0, end: 52.0),
        Streak(from: CGPoint(x: 443.0, y: 285.75), to: CGPoint(x: 354.0, y: 427.25), start: 39.0, end: 57.0),
        Streak(from: CGPoint(x: 331.0, y: 123.75), to: CGPoint(x: 59.0, y: 254.75), start: 47.0, end: 64.0),
        Streak(from: CGPoint(x: 419.0, y: 205.75), to: CGPoint(x: 231.0, y: 452.75), start: 53.0, end: 70.0)
    ]

    private let auraLayer: SimpleLayer
    private let streakContainer: SimpleLayer
    private let streakMask: SimpleShapeLayer
    private var streakLayers: [SimpleShapeLayer] = []
    /// Shake and the flight's size (outer), then drift and sway (inner), so the loops run on their own.
    private let shakeLayer: SimpleLayer
    private let planeLayer: SimpleLayer
    private let ringContainer: SimpleLayer
    private let tailLayers: [SimpleShapeLayer]
    private let headLayer: SimpleLayer

    private var color: UIColor?
    private var tint: UIColor = .white
    private var buttonFrame = CGRect()
    private var capsule = ChatInputDictationCapsule(rect: CGRect())
    private var isFlying = false

    override public init(frame: CGRect) {
        self.auraLayer = SimpleLayer()
        self.streakContainer = SimpleLayer()
        self.streakMask = SimpleShapeLayer()
        self.shakeLayer = SimpleLayer()
        self.planeLayer = SimpleLayer()
        self.ringContainer = SimpleLayer()
        self.tailLayers = ChatInputDictationSendFlightView.tail.map { _ in SimpleShapeLayer() }
        self.headLayer = SimpleLayer()

        super.init(frame: frame)

        self.isUserInteractionEnabled = false

        // The rim's glow: a shadow cast by a band round the edge, nothing drawn itself.
        self.auraLayer.shadowOffset = CGSize()
        self.auraLayer.shadowRadius = 5.0
        self.auraLayer.shadowOpacity = 0.0
        self.layer.addSublayer(self.auraLayer)

        self.streakContainer.mask = self.streakMask
        self.streakContainer.opacity = 0.0
        self.layer.addSublayer(self.streakContainer)
        for _ in ChatInputDictationSendFlightView.streaks {
            let streak = SimpleShapeLayer()
            streak.opacity = 0.0
            self.streakContainer.addSublayer(streak)
            self.streakLayers.append(streak)
        }

        self.shakeLayer.addSublayer(self.planeLayer)
        self.layer.addSublayer(self.shakeLayer)

        for layer in self.tailLayers {
            layer.fillColor = nil
            layer.lineWidth = ChatInputDictationSendFlightView.lineWidth
            layer.lineCap = .round
            layer.lineJoin = .round
            layer.strokeStart = 0.0
            layer.strokeEnd = 0.0
            self.ringContainer.addSublayer(layer)
        }
        // The comet glows as it goes.
        for layer in self.tailLayers {
            layer.shadowOffset = CGSize()
            layer.shadowRadius = 2.0
            layer.shadowOpacity = 0.7
        }
        // The head: a bright bead with a halo.
        let headSize = ChatInputDictationSendFlightView.lineWidth + 1.5
        self.headLayer.bounds = CGRect(x: 0.0, y: 0.0, width: headSize, height: headSize)
        self.headLayer.cornerRadius = headSize * 0.5
        self.headLayer.shadowOffset = CGSize()
        self.headLayer.shadowRadius = 3.5
        self.headLayer.shadowOpacity = 1.0
        self.headLayer.opacity = 0.0
        self.ringContainer.addSublayer(self.headLayer)
        self.ringContainer.opacity = 0.0
        self.layer.addSublayer(self.ringContainer)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `icon` is the button's glyph image, centered at `iconCenter`; `buttonFrame` is the button's capsule; `tint`
    /// colors the light's tail and the rim's glow.
    public func update(size: CGSize, color: UIColor, tint: UIColor, icon: UIImage?, iconCenter: CGPoint, buttonFrame: CGRect) {
        if self.color != color || self.tint != tint {
            self.color = color
            self.tint = tint
            for streak in self.streakLayers {
                streak.fillColor = color.cgColor
            }
            for (index, layer) in self.tailLayers.enumerated() {
                // From the head's color into the tint along the tail.
                let fraction = CGFloat(index) / CGFloat(max(1, self.tailLayers.count - 1))
                layer.strokeColor = color.mixedWith(tint, alpha: 0.15 + 0.4 * fraction).withAlphaComponent(ChatInputDictationSendFlightView.tail[index].alpha).cgColor
            }
            for layer in self.tailLayers {
                layer.shadowColor = tint.cgColor
            }
            self.headLayer.backgroundColor = color.cgColor
            self.headLayer.shadowColor = color.mixedWith(tint, alpha: 0.3).cgColor
            self.auraLayer.shadowColor = tint.cgColor
        }
        self.planeLayer.contents = icon?.cgImage
        let iconSize = icon?.size ?? CGSize(width: 34.0, height: 34.0)
        self.shakeLayer.bounds = CGRect(origin: CGPoint(), size: iconSize)
        self.shakeLayer.position = iconCenter
        self.planeLayer.frame = CGRect(origin: CGPoint(), size: iconSize)

        if self.buttonFrame != buttonFrame || self.streakContainer.bounds.size != size {
            self.buttonFrame = buttonFrame
            let radius = min(buttonFrame.width, buttonFrame.height) * 0.5
            self.streakContainer.frame = CGRect(origin: CGPoint(), size: size)
            self.streakMask.frame = self.streakContainer.bounds
            self.streakMask.path = UIBezierPath(roundedRect: buttonFrame, cornerRadius: radius).cgPath
            let scale = ChatInputDictationSendFlightView.glyphWidth / ChatInputDictationSendFlightView.planeUnits
            for streak in self.streakLayers {
                streak.path = chatInputDictationStreakPath(scale: scale)
            }

            self.capsule = ChatInputDictationCapsule(rect: buttonFrame.insetBy(dx: ChatInputDictationSendFlightView.ringInset, dy: ChatInputDictationSendFlightView.ringInset))
            self.ringContainer.frame = CGRect(origin: CGPoint(), size: size)
            // Two laps: the chasing tail runs on over the start without wrapping.
            let doublePath = self.capsule.path(laps: 2)
            for layer in self.tailLayers {
                layer.frame = self.ringContainer.bounds
                layer.path = doublePath
            }

            self.auraLayer.frame = CGRect(origin: CGPoint(), size: size)
            let outer = UIBezierPath(roundedRect: buttonFrame.insetBy(dx: -1.0, dy: -1.0), cornerRadius: radius + 1.0)
            outer.append(UIBezierPath(roundedRect: buttonFrame.insetBy(dx: 1.0, dy: 1.0), cornerRadius: radius - 1.0).reversing())
            self.auraLayer.shadowPath = outer.cgPath
        }
    }

    private func canvasPoint(_ point: CGPoint, center: CGPoint) -> CGPoint {
        let scale = ChatInputDictationSendFlightView.glyphWidth / ChatInputDictationSendFlightView.planeUnits
        return CGPoint(x: center.x + (point.x - 256.0) * scale, y: center.y + (point.y - 256.0) * scale)
    }

    // MARK: - Flight

    /// The plane takes off and the comet starts chasing round the edge.
    public func start() {
        if self.isFlying {
            return
        }
        self.isFlying = true
        self.planeLayer.opacity = 1.0
        let loop = ChatInputDictationSendFlightView.loopDuration
        let scale = ChatInputDictationSendFlightView.glyphWidth / ChatInputDictationSendFlightView.planeUnits
        let ease = CAMediaTimingFunction(controlPoints: 0.31, 0.0, 0.69, 1.0)

        // Take-off: it ducks, then settles smaller, in flight.
        let flightScale = ChatInputDictationSendFlightView.flightScale
        self.shakeLayer.transform = CATransform3DMakeScale(flightScale, flightScale, 1.0)
        self.shakeLayer.animateKeyframes(values: [1.0 as NSNumber, 0.66 as NSNumber, (flightScale + 0.05) as NSNumber, flightScale as NSNumber], keyTimes: [0.0, 0.3, 0.7, 1.0], duration: 0.5, keyPath: "transform.scale", mediaTimingFunction: CAMediaTimingFunction(name: .easeInEaseOut))

        // Shake: Null 2 jumps between two points every ~4.5 frames.
        let shake = CAKeyframeAnimation(keyPath: "position")
        let base = self.shakeLayer.position
        let a = CGPoint(x: base.x - 3.56 * scale, y: base.y - 3.25 * scale)
        let b = CGPoint(x: base.x + 3.56 * scale, y: base.y + 3.25 * scale)
        shake.values = [a, b, a, b, a, b, a, b, a, b, a, b, a].map { NSValue(cgPoint: $0) }
        shake.keyTimes = [20, 24, 28, 33, 38, 42, 47, 51, 55, 60, 64, 69, 73].map { NSNumber(value: ($0 - 20.0) / 53.0) }
        shake.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 12)
        shake.duration = loop
        shake.repeatCount = .infinity
        self.shakeLayer.add(shake, forKey: "flight-shake")

        // Drift (Null 1 with the plane's own path) and sway, eased.
        let drift = CAKeyframeAnimation(keyPath: "position")
        let p = self.planeLayer.position
        let offsets: [CGPoint] = [CGPoint(x: -1.0, y: -22.5), CGPoint(x: 21.0, y: -2.2), CGPoint(x: -3.0, y: 5.5), CGPoint(x: -1.0, y: -22.5)]
        let driftScale = scale * 1.3
        drift.values = offsets.map { NSValue(cgPoint: CGPoint(x: p.x + $0.x * driftScale, y: p.y + ($0.y + 22.5) * driftScale)) }
        drift.keyTimes = [0.0, 22.0 / 53.0, 33.0 / 53.0, 1.0].map { NSNumber(value: $0) }
        drift.timingFunctions = Array(repeating: ease, count: 3)
        drift.duration = loop
        drift.repeatCount = .infinity
        self.planeLayer.add(drift, forKey: "flight-drift")
        let sway = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        sway.values = [-4.0, 4.0, -4.0].map { NSNumber(value: Double($0) * Double.pi / 180.0) }
        sway.keyTimes = [0.0, 25.0 / 51.0, 1.0].map { NSNumber(value: $0) }
        sway.timingFunctions = Array(repeating: ease, count: 2)
        sway.duration = loop
        sway.repeatCount = .infinity
        self.planeLayer.add(sway, forKey: "flight-sway")

        // Streaks rush past behind it, down and to the left.
        let center = self.shakeLayer.position
        let frames = loop * 60.0
        for (layer, streak) in zip(self.streakLayers, ChatInputDictationSendFlightView.streaks) {
            let from = self.canvasPoint(streak.from, center: center)
            let to = self.canvasPoint(streak.to, center: center)
            let start = streak.start / frames, end = streak.end / frames
            let fadeIn = min(end, (streak.start + 3.0) / frames), fadeOut = max(start, (streak.end - 2.0) / frames)

            let move = CAKeyframeAnimation(keyPath: "position")
            move.values = [from, from, to, to].map { NSValue(cgPoint: $0) }
            move.keyTimes = [0.0, start, end, 1.0].map { NSNumber(value: $0) }
            move.duration = loop
            move.repeatCount = .infinity
            layer.add(move, forKey: "flight-move")

            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 0.0, 0.45, 0.45, 0.0, 0.0].map { NSNumber(value: $0) }
            fade.keyTimes = [0.0, start, fadeIn, fadeOut, end, 1.0].map { NSNumber(value: $0) }
            fade.duration = loop
            fade.repeatCount = .infinity
            layer.add(fade, forKey: "flight-fade")
        }
        self.streakContainer.removeAnimation(forKey: "opacity")
        self.streakContainer.opacity = 1.0
        self.streakContainer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)

        // The rim breathes.
        self.auraLayer.removeAllAnimations()
        self.auraLayer.shadowRadius = 5.0
        self.auraLayer.shadowOpacity = 0.55
        let breathe = CAKeyframeAnimation(keyPath: "shadowOpacity")
        breathe.values = [0.25, 0.85, 0.25].map { NSNumber(value: $0) }
        breathe.keyTimes = [0.0, 0.5, 1.0].map { NSNumber(value: $0) }
        breathe.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 2)
        breathe.duration = 1.4
        breathe.repeatCount = .infinity
        self.auraLayer.add(breathe, forKey: "breathe")

        // The comet: its head and a fading tail, at an even speed round the capsule.
        self.ringContainer.removeAllAnimations()
        self.ringContainer.opacity = 1.0
        self.ringContainer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
        let now = CACurrentMediaTime()
        let lap = ChatInputDictationSendFlightView.lapDuration
        let maxTail = ChatInputDictationSendFlightView.tail.map(\.length).max() ?? 0.0
        // In the two-lap path's terms (a lap is 0.5): it starts with the whole tail on the path.
        let headStart = maxTail * 0.5
        for (layer, segment) in zip(self.tailLayers, ChatInputDictationSendFlightView.tail) {
            layer.removeAllAnimations()
            layer.opacity = 1.0
            let length = segment.length * 0.5
            layer.strokeStart = headStart - length
            layer.strokeEnd = headStart
            for (keyPath, from) in [("strokeStart", headStart - length), ("strokeEnd", headStart)] {
                let animation = CABasicAnimation(keyPath: keyPath)
                animation.fromValue = from as NSNumber
                animation.toValue = (from + 0.5) as NSNumber
                animation.duration = lap
                animation.repeatCount = .infinity
                animation.beginTime = layer.convertTime(now, from: nil)
                layer.add(animation, forKey: "chase-\(keyPath)")
            }
            layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
        }
        let head = CAKeyframeAnimation(keyPath: "position")
        head.path = self.capsule.path(laps: 1)
        head.calculationMode = .paced
        head.duration = lap
        head.repeatCount = .infinity
        head.timeOffset = Double(headStart * 2.0) * lap
        head.beginTime = self.headLayer.convertTime(now, from: nil)
        self.headLayer.removeAllAnimations()
        self.headLayer.position = self.capsule.point(at: headStart * 2.0)
        self.headLayer.add(head, forKey: "chase")
        self.headLayer.opacity = 1.0
        self.headLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
    }

    /// The message goes: the light dies down and the plane dashes off into the button's edge at once, so it leaves
    /// together with the message's bubble. `departing` comes right away (send then), `completion` once it is over, the
    /// button left empty.
    public func finish(departing: @escaping () -> Void, completion: @escaping () -> Void) {
        guard self.isFlying else {
            departing()
            completion()
            return
        }
        self.isFlying = false

        self.fadeOutLight(duration: 0.3)

        self.depart()
        departing()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            completion()
        }
    }

    /// The comet and the rim's glow fade out where they are; the plane flies on.
    public func fadeOutLight(duration: Double) {
        let ringOpacity = self.ringContainer.presentation()?.opacity ?? self.ringContainer.opacity
        self.ringContainer.opacity = 0.0
        self.ringContainer.animateAlpha(from: CGFloat(ringOpacity), to: 0.0, duration: duration, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue)
        let glow = self.auraLayer.presentation()?.shadowOpacity ?? self.auraLayer.shadowOpacity
        self.auraLayer.removeAnimation(forKey: "breathe")
        self.auraLayer.shadowOpacity = 0.0
        self.auraLayer.animate(from: glow as NSNumber, to: 0.0 as NSNumber, keyPath: "shadowOpacity", timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, duration: duration)
    }

    /// The plane dashes up and to the right into the button's edge and is gone through it, never outside the button.
    private func depart() {
        // Where the plane is on screen now: the flight's size and shake (outer), its drift and sway (inner).
        let shake = self.shakeLayer.presentation() ?? self.shakeLayer
        let plane = self.planeLayer.presentation() ?? self.planeLayer
        let scale = (shake.value(forKeyPath: "transform.scale") as? NSNumber).flatMap { CGFloat($0.doubleValue) } ?? ChatInputDictationSendFlightView.flightScale
        let rotation = (plane.value(forKeyPath: "transform.rotation.z") as? NSNumber).flatMap { CGFloat($0.doubleValue) } ?? 0.0
        let local = CGPoint(x: plane.position.x - self.shakeLayer.bounds.midX, y: plane.position.y - self.shakeLayer.bounds.midY)
        let start = CGPoint(x: shake.position.x + local.x * scale, y: shake.position.y + local.y * scale)

        self.stopLoops()
        self.planeLayer.opacity = 0.0
        self.streakContainer.opacity = 0.0
        self.streakContainer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15)

        // A copy of it, clipped to just inside the button's capsule.
        let clip = SimpleLayer()
        clip.frame = self.bounds
        let mask = SimpleShapeLayer()
        mask.frame = self.bounds
        let maskRect = self.buttonFrame.insetBy(dx: 1.0, dy: 1.0)
        mask.path = UIBezierPath(roundedRect: maskRect, cornerRadius: min(maskRect.width, maskRect.height) * 0.5).cgPath
        mask.fillColor = UIColor.white.cgColor
        clip.mask = mask
        self.layer.addSublayer(clip)

        let outgoing = SimpleLayer()
        outgoing.contents = self.planeLayer.contents
        outgoing.bounds = self.planeLayer.bounds
        outgoing.transform = CATransform3DRotate(CATransform3DMakeScale(scale, scale, 1.0), rotation, 0.0, 0.0, 1.0)
        // Far enough along its nose (up and to the right) to be through the edge, and quick: the send fades the
        // button out in about as long.
        let away = CGPoint(x: start.x + 24.0, y: start.y - 24.0)
        outgoing.position = away
        clip.addSublayer(outgoing)
        outgoing.animatePosition(from: start, to: away, duration: 0.16, timingFunction: CAMediaTimingFunctionName.easeIn.rawValue, completion: { [weak clip] _ in
            clip?.removeFromSuperlayer()
        })
    }

    /// Lands without sending: the light fades and the plane settles back where it rests.
    public func cancel(completion: @escaping () -> Void) {
        guard self.isFlying else {
            completion()
            return
        }
        self.isFlying = false
        let planePosition = self.planeLayer.presentation()?.position ?? self.planeLayer.position
        let shakePosition = self.shakeLayer.presentation()?.position ?? self.shakeLayer.position
        let shakeScale = (self.shakeLayer.presentation()?.value(forKeyPath: "transform.scale") as? NSNumber).flatMap { CGFloat($0.doubleValue) } ?? ChatInputDictationSendFlightView.flightScale
        self.stopLoops()
        self.shakeLayer.transform = CATransform3DIdentity
        self.shakeLayer.animateScale(from: shakeScale, to: 1.0, duration: 0.3)
        self.planeLayer.animatePosition(from: planePosition, to: self.planeLayer.position, duration: 0.3)
        self.shakeLayer.animatePosition(from: shakePosition, to: self.shakeLayer.position, duration: 0.3)
        self.auraLayer.removeAnimation(forKey: "breathe")
        self.auraLayer.shadowOpacity = 0.0
        self.auraLayer.animate(from: 0.5 as NSNumber, to: 0.0 as NSNumber, keyPath: "shadowOpacity", timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, duration: 0.25)
        self.ringContainer.opacity = 0.0
        self.ringContainer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25)
        self.streakContainer.opacity = 0.0
        self.streakContainer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, completion: { _ in
            completion()
        })
    }

    private func stopLoops() {
        self.shakeLayer.removeAnimation(forKey: "flight-shake")
        self.planeLayer.removeAnimation(forKey: "flight-drift")
        self.planeLayer.removeAnimation(forKey: "flight-sway")
        for layer in self.tailLayers {
            layer.removeAllAnimations()
            layer.opacity = 0.0
        }
        self.headLayer.removeAnimation(forKey: "chase")
        for streak in self.streakLayers {
            streak.removeAllAnimations()
        }
    }
}

/// The send button's outline (a capsule, its radius half its shorter side), traced clockwise from the top middle.
private struct ChatInputDictationCapsule {
    let rect: CGRect

    private var radius: CGFloat {
        return min(self.rect.width, self.rect.height) * 0.5
    }

    private var isHorizontal: Bool {
        return self.rect.width >= self.rect.height
    }

    /// The length of each of the two straight sides.
    private var straight: CGFloat {
        return abs(self.rect.width - self.rect.height)
    }

    private var perimeter: CGFloat {
        return 2.0 * self.straight + 2.0 * CGFloat.pi * self.radius
    }

    /// `laps` times round (angles grow clockwise on screen, whose y axis points down).
    func path(laps: Int) -> CGPath {
        let path = CGMutablePath()
        let r = self.radius
        let rect = self.rect
        if rect.width <= 0.0 || rect.height <= 0.0 {
            return path
        }
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        for _ in 0 ..< laps {
            if self.isHorizontal {
                path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
                path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.midY), radius: r, startAngle: -CGFloat.pi * 0.5, endAngle: CGFloat.pi * 0.5, clockwise: false)
                path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
                path.addArc(center: CGPoint(x: rect.minX + r, y: rect.midY), radius: r, startAngle: CGFloat.pi * 0.5, endAngle: CGFloat.pi * 1.5, clockwise: false)
                path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            } else {
                path.addArc(center: CGPoint(x: rect.midX, y: rect.minY + r), radius: r, startAngle: -CGFloat.pi * 0.5, endAngle: 0.0, clockwise: false)
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
                path.addArc(center: CGPoint(x: rect.midX, y: rect.maxY - r), radius: r, startAngle: 0.0, endAngle: CGFloat.pi, clockwise: false)
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
                path.addArc(center: CGPoint(x: rect.midX, y: rect.minY + r), radius: r, startAngle: CGFloat.pi, endAngle: CGFloat.pi * 1.5, clockwise: false)
            }
        }
        return path
    }

    /// The point a share `t` (0…1, and on round) of the way round from the top middle.
    func point(at t: CGFloat) -> CGPoint {
        let rect = self.rect
        let r = self.radius
        var d = (t - floor(t)) * self.perimeter
        if self.isHorizontal {
            let half = self.straight * 0.5
            let arc = CGFloat.pi * r
            if d <= half {
                return CGPoint(x: rect.midX + d, y: rect.minY)
            }
            d -= half
            if d <= arc {
                let angle = -CGFloat.pi * 0.5 + d / r
                return CGPoint(x: rect.maxX - r + cos(angle) * r, y: rect.midY + sin(angle) * r)
            }
            d -= arc
            if d <= self.straight {
                return CGPoint(x: rect.maxX - r - d, y: rect.maxY)
            }
            d -= self.straight
            if d <= arc {
                let angle = CGFloat.pi * 0.5 + d / r
                return CGPoint(x: rect.minX + r + cos(angle) * r, y: rect.midY + sin(angle) * r)
            }
            d -= arc
            return CGPoint(x: rect.minX + r + min(d, half), y: rect.minY)
        } else {
            let quarter = CGFloat.pi * r * 0.5
            if d <= quarter {
                let angle = -CGFloat.pi * 0.5 + d / r
                return CGPoint(x: rect.midX + cos(angle) * r, y: rect.minY + r + sin(angle) * r)
            }
            d -= quarter
            if d <= self.straight {
                return CGPoint(x: rect.maxX, y: rect.minY + r + d)
            }
            d -= self.straight
            if d <= 2.0 * quarter {
                let angle = d / r
                return CGPoint(x: rect.midX + cos(angle) * r, y: rect.maxY - r + sin(angle) * r)
            }
            d -= 2.0 * quarter
            if d <= self.straight {
                return CGPoint(x: rect.minX, y: rect.maxY - r - d)
            }
            d -= self.straight
            let angle = CGFloat.pi + min(d, quarter) / r
            return CGPoint(x: rect.midX + cos(angle) * r, y: rect.minY + r + sin(angle) * r)
        }
    }
}

/// A speed streak of PlaneLogoPlain: a thin crescent from its head (the origin) back along the flight.
private func chatInputDictationStreakPath(scale: CGFloat) -> CGPath {
    let v0 = CGPoint(x: 15.662, y: 84.004), v1 = CGPoint(x: -90.5, y: 140.75)
    let o0 = CGPoint(x: -52.592, y: 18.536), i0 = CGPoint(x: -48.764, y: 37.839)
    func p(_ point: CGPoint) -> CGPoint {
        return CGPoint(x: point.x * scale, y: point.y * scale)
    }
    let path = CGMutablePath()
    path.move(to: p(v0))
    path.addCurve(to: p(v1), control1: p(CGPoint(x: v0.x + o0.x, y: v0.y + o0.y)), control2: p(v1))
    path.addCurve(to: p(v0), control1: p(v1), control2: p(CGPoint(x: v0.x + i0.x, y: v0.y + i0.y)))
    path.closeSubpath()
    return path
}
