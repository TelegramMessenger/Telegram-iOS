import Foundation
import UIKit
import Display

/// The agent composer: light running around the outline of a rounded shape, the way the dictation glow lights its field's edge:
/// glints travelling along the edge over a faint line that keeps the shape between them. A glint is light, not a line:
/// a thin bright streak along the edge with a white-hot middle inside a soft bloom, all of them fading out smoothly
/// towards both ends, sharper at the front and with a longer tail behind. Each is built from soft sprites laid along
/// the outline, which is what lets the light taper; a stroked path can only end abruptly. The effort slider lights its
/// track with it, at Max a ripple of it runs around the whole menu, and the menu folding back at Max sends one around
/// the input field.
final class AgentComposerContourGlowView: UIView {
    private struct Glint {
        /// Where along the outline, 0...1 (it wraps), clockwise from the middle of the right edge.
        var position: CGFloat
        /// Outline lengths per second; negative runs counterclockwise.
        var speed: CGFloat
        /// Its length along the outline, as a part of it.
        var length: CGFloat
        var intensity: CGFloat
        /// How fast it fades, per second; zero for one that stays.
        var decay: CGFloat
        /// How fast it slows down, per second: a ripple thrown by an impulse runs on by inertia.
        var friction: CGFloat
        let initialSpeed: CGFloat
        /// Its sprites are hidden while it is too faint to see, so a still glow costs nothing per frame.
        var isHidden: Bool
        let bloom: [CALayer]
        let streak: [CALayer]
        let hot: [CALayer]
        /// The light it pours into the glass beside it.
        let pool: CAGradientLayer
    }

    private static let bloomCount = 16
    private static let streakCount = 44
    private static let hotCount = 16

    private let rimLayer = CAShapeLayer()
    private var samples: [CGPoint] = []
    /// The outline's length in points.
    private var outlineLength: CGFloat = 0.0
    private var outlineCenter = CGPoint()
    private var glints: [Glint] = []
    private var animator: ConstantDisplayLinkAnimator?
    private var lastFrameTime: Double?
    private var outlineSize = CGSize()
    private var outlineRadius: CGFloat = 0.0
    private var spriteColor: UIColor?
    private var bloomImage: UIImage?
    private var streakImage: UIImage?
    private var hotImage: UIImage?

    var color = UIColor(rgb: 0x9b5cff) {
        didSet {
            if !oldValue.isEqual(self.color) {
                self.applyColors()
            }
        }
    }
    /// The strength and pace of the glints that stay. At zero they stop and cost nothing.
    var restIntensity: CGFloat = 1.0 {
        didSet {
            if self.restIntensity > 0.0 && oldValue <= 0.0 && !self.glints.isEmpty {
                self.startAnimating()
            }
        }
    }
    var restSpeedFactor: CGFloat = 1.0
    /// The light each glint pours into the glass, as for a field of glass: a soft pool just inside the stretch of edge
    /// it lights, following it around. Zero turns it off.
    var poolStrength: CGFloat = 0.0
    var rimIntensity: CGFloat = 0.0 {
        didSet {
            self.rimLayer.opacity = Float(self.rimIntensity)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        // Layers made outside a view draw at 1x unless told otherwise.
        self.rimLayer.contentsScale = UIScreenScale
        self.rimLayer.fillColor = nil
        self.rimLayer.lineWidth = 0.8
        self.rimLayer.opacity = 0.0
        self.layer.addSublayer(self.rimLayer)
        self.applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.animator?.invalidate()
    }

    /// Lays the outline out: a rounded rectangle filling `size`, `inset` in from its edge.
    func update(size: CGSize, cornerRadius: CGFloat, inset: CGFloat) {
        guard self.outlineSize != size || self.outlineRadius != cornerRadius else {
            return
        }
        self.outlineSize = size
        self.outlineRadius = cornerRadius
        let rect = CGRect(origin: CGPoint(), size: size).insetBy(dx: inset, dy: inset)
        let radius = max(0.0, min(cornerRadius - inset, min(rect.width, rect.height) * 0.5))
        self.outlineLength = 2.0 * max(0.0, rect.width - 2.0 * radius) + 2.0 * max(0.0, rect.height - 2.0 * radius) + 2.0 * CGFloat.pi * radius
        let count = max(48, min(800, Int(self.outlineLength / 2.0)))
        self.samples = (0 ..< count).map { index in
            return outlinePoint(rect: rect, radius: radius, position: CGFloat(index) / CGFloat(count))
        }
        self.outlineCenter = CGPoint(x: rect.midX, y: rect.midY)
        self.rimLayer.path = UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath
        self.renderGlints()
    }

    /// Where along the outline it comes closest to `point`.
    func nearestPosition(to point: CGPoint) -> CGFloat {
        var best = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (index, sample) in self.samples.enumerated() {
            let distance = (sample.x - point.x) * (sample.x - point.x) + (sample.y - point.y) * (sample.y - point.y)
            if distance < bestDistance {
                bestDistance = distance
                best = index
            }
        }
        return self.samples.isEmpty ? 0.0 : CGFloat(best) / CGFloat(self.samples.count)
    }

    /// A glint that keeps circling.
    func addGlint(position: CGFloat, speed: CGFloat, length: CGFloat, intensity: CGFloat) {
        self.add(position: position, speed: speed, length: length, intensity: intensity, decay: 0.0, friction: 0.0)
    }

    /// A ripple of light running both ways around the outline from `position`, fading as it goes.
    /// With `friction` it is thrown: it starts fast, drawn out by its speed, and slows down as it goes.
    func ripple(from position: CGFloat, speed: CGFloat, length: CGFloat, intensity: CGFloat, decay: CGFloat, friction: CGFloat = 0.0) {
        for direction in [-1.0, 1.0] as [CGFloat] {
            self.add(position: position, speed: speed * direction, length: length, intensity: intensity, decay: decay, friction: friction)
        }
        // The edge flares where the ripple meets it and then settles.
        self.rimLayer.animateAlpha(from: CGFloat(min(1.0, self.rimIntensity + 0.6)), to: CGFloat(self.rimIntensity), duration: 1.2, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue)
    }

    private func add(position: CGFloat, speed: CGFloat, length: CGFloat, intensity: CGFloat, decay: CGFloat, friction: CGFloat) {
        func makeSprites(count: Int) -> [CALayer] {
            return (0 ..< count).map { _ in
                let layer = CALayer()
                layer.contentsScale = UIScreenScale
                layer.opacity = 0.0
                return layer
            }
        }
        let glint = Glint(position: position, speed: speed, length: length, intensity: intensity, decay: decay, friction: friction, initialSpeed: speed, isHidden: false, bloom: makeSprites(count: Self.bloomCount), streak: makeSprites(count: Self.streakCount), hot: makeSprites(count: Self.hotCount), pool: CAGradientLayer())
        glint.pool.contentsScale = UIScreenScale
        glint.pool.type = .radial
        glint.pool.startPoint = CGPoint(x: 0.5, y: 0.5)
        glint.pool.endPoint = CGPoint(x: 1.0, y: 1.0)
        glint.pool.compositingFilter = "screenBlendMode"
        glint.pool.opacity = 0.0
        self.layer.addSublayer(glint.pool)
        for layer in glint.bloom + glint.streak + glint.hot {
            self.layer.addSublayer(layer)
        }
        self.glints.append(glint)
        self.applyColors()
        self.renderGlints()
        self.startAnimating()
    }

    private func applyColors() {
        let color = self.color
        self.rimLayer.strokeColor = color.withAlphaComponent(0.5).cgColor
        // Each sprite fades out along its length too, so neighbours melt into one stroke of light.
        if self.spriteColor.flatMap({ !$0.isEqual(color) }) ?? true {
            self.spriteColor = color
            let sprites = glowSprites(color: color)
            self.bloomImage = sprites.bloom
            self.streakImage = sprites.streak
            self.hotImage = sprites.hot
        }
        for glint in self.glints {
            for layer in glint.bloom {
                layer.contents = self.bloomImage?.cgImage
            }
            for layer in glint.streak {
                layer.contents = self.streakImage?.cgImage
            }
            for layer in glint.hot {
                layer.contents = self.hotImage?.cgImage
            }
            glint.pool.colors = [color.mixedWith(.white, alpha: 0.55).withAlphaComponent(0.9).cgColor, color.withAlphaComponent(0.45).cgColor, color.withAlphaComponent(0.0).cgColor]
            glint.pool.locations = [0.0, 0.4, 1.0]
        }
    }

    private func startAnimating() {
        if self.animator == nil {
            self.animator = ConstantDisplayLinkAnimator(update: { [weak self] in
                self?.step()
            })
        }
        self.lastFrameTime = nil
        self.animator?.isPaused = false
    }

    private func step() {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(1.0 / 30.0, max(1.0 / 240.0, now - (self.lastFrameTime ?? (now - 1.0 / 60.0)))))
        self.lastFrameTime = now

        var index = 0
        while index < self.glints.count {
            var glint = self.glints[index]
            glint.position += glint.speed * (glint.decay > 0.0 ? 1.0 : self.restSpeedFactor) * dt
            glint.position -= floor(glint.position)
            if glint.decay > 0.0 {
                // Fades fast at first and lingers, like light dying out.
                glint.intensity *= exp(-glint.decay * dt)
                if glint.friction > 0.0 {
                    glint.speed *= exp(-glint.friction * dt)
                } else {
                    // Stretches as it runs.
                    glint.length = min(0.22, glint.length * (1.0 + 0.9 * dt))
                }
            }
            if glint.decay > 0.0 && glint.intensity < 0.02 {
                for layer in glint.bloom + glint.streak + glint.hot {
                    layer.removeFromSuperlayer()
                }
                glint.pool.removeFromSuperlayer()
                self.glints.remove(at: index)
                continue
            }
            self.glints[index] = glint
            index += 1
        }
        self.renderGlints()
        // Nothing left to move: no glints, or only resting ones that are switched off.
        if self.glints.isEmpty || (self.restIntensity <= 0.0 && !self.glints.contains(where: { $0.decay > 0.0 })) {
            self.animator?.isPaused = true
        }
    }

    /// The point at `position` along the outline and the direction of the outline there.
    private func outlineFrame(at position: CGFloat) -> (point: CGPoint, tangent: CGPoint) {
        let count = self.samples.count
        let x = (position - floor(position)) * CGFloat(count)
        let index = Int(x) % count
        let fraction = x - floor(x)
        let a = self.samples[index]
        let b = self.samples[(index + 1) % count]
        let point = CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
        let ahead = self.samples[(index + 2) % count]
        let behind = self.samples[(index - 1 + count) % count]
        var tangent = CGPoint(x: ahead.x - behind.x, y: ahead.y - behind.y)
        let length = max(0.001, sqrt(tangent.x * tangent.x + tangent.y * tangent.y))
        tangent = CGPoint(x: tangent.x / length, y: tangent.y / length)
        return (point, tangent)
    }

    private func renderGlints() {
        guard !self.samples.isEmpty, self.outlineLength > 0.0 else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in self.glints.indices {
            let glint = self.glints[index]
            let strength = glint.decay > 0.0 ? glint.intensity : glint.intensity * self.restIntensity
            if strength < 0.004 {
                if !glint.isHidden {
                    self.glints[index].isHidden = true
                    for layer in glint.bloom + glint.streak + glint.hot {
                        layer.opacity = 0.0
                    }
                    glint.pool.opacity = 0.0
                }
                continue
            }
            self.glints[index].isHidden = false
            let direction: CGFloat = glint.speed >= 0.0 ? 1.0 : -1.0
            // A thrown glint is drawn out by its speed and gathers up as it slows.
            let motionStretch = glint.friction > 0.0 ? 0.55 + 0.9 * abs(glint.speed) / max(0.001, abs(glint.initialSpeed)) : 1.0
            let length = glint.length * motionStretch
            let lengthInPoints = length * self.outlineLength

            // u runs from the tail (-1) to the head (1); the light rises fast at the head and trails off behind.
            func lay(_ layers: [CALayer], spread: CGFloat, head: CGFloat, tail: CGFloat, offset: CGFloat, size: CGSize, opacity: CGFloat) {
                let count = layers.count
                let spacing = lengthInPoints * spread / CGFloat(max(1, count - 1))
                for (index, layer) in layers.enumerated() {
                    let u = (CGFloat(index) / CGFloat(max(1, count - 1)) * 2.0 - 1.0) * spread
                    let sigma = u >= offset ? head : tail
                    let profile = exp(-pow((u - offset) / sigma, 2.0))
                    let alpha = strength * opacity * profile
                    if alpha < 0.004 {
                        layer.opacity = 0.0
                        continue
                    }
                    let (point, tangent) = self.outlineFrame(at: glint.position + direction * u * length * 0.5)
                    // At least three neighbours overlap, so the sprites read as one stroke.
                    layer.bounds = CGRect(x: 0.0, y: 0.0, width: max(size.width, spacing * 3.0), height: size.height)
                    layer.position = point
                    layer.setAffineTransform(CGAffineTransform(rotationAngle: atan2(tangent.y, tangent.x)))
                    layer.opacity = Float(alpha)
                }
            }
            lay(glint.bloom, spread: 1.15, head: 0.5, tail: 0.85, offset: 0.1, size: CGSize(width: 22.0, height: 22.0), opacity: 1.0)
            lay(glint.streak, spread: 1.0, head: 0.38, tail: 0.7, offset: 0.12, size: CGSize(width: 12.0, height: 6.0), opacity: 1.0)
            lay(glint.hot, spread: 0.55, head: 0.16, tail: 0.28, offset: 0.2, size: CGSize(width: 10.0, height: 4.0), opacity: 0.95)

            if self.poolStrength > 0.0 {
                // Just inside the edge at the glint, stretched along the edge.
                let (point, tangent) = self.outlineFrame(at: glint.position)
                var normal = CGPoint(x: -tangent.y, y: tangent.x)
                if normal.x * (self.outlineCenter.x - point.x) + normal.y * (self.outlineCenter.y - point.y) < 0.0 {
                    normal = CGPoint(x: -normal.x, y: -normal.y)
                }
                let along = max(24.0, lengthInPoints * 1.4)
                let across: CGFloat = min(26.0, self.bounds.height * 0.9)
                glint.pool.bounds = CGRect(x: 0.0, y: 0.0, width: along, height: across)
                glint.pool.position = CGPoint(x: point.x + normal.x * across * 0.3, y: point.y + normal.y * across * 0.3)
                glint.pool.setAffineTransform(CGAffineTransform(rotationAngle: atan2(tangent.y, tangent.x)))
                glint.pool.opacity = Float(strength * self.poolStrength)
            }
        }
        CATransaction.commit()
    }
}

/// A point on the outline of a rounded rectangle; `position` runs once around for 0...1, clockwise on screen, from the
/// middle of the right edge.
private func outlinePoint(rect: CGRect, radius: CGFloat, position: CGFloat) -> CGPoint {
    let r = max(0.0, min(radius, min(rect.width, rect.height) * 0.5))
    let a = max(0.0, rect.width - 2.0 * r)
    let b = max(0.0, rect.height - 2.0 * r)
    let c = CGFloat.pi * 0.5 * r
    let length = 2.0 * a + 2.0 * b + 4.0 * c
    guard length > 0.0 else {
        return CGPoint(x: rect.midX, y: rect.midY)
    }
    var t = (position - floor(position)) * length

    func arc(center: CGPoint, from angle: CGFloat, distance: CGFloat) -> CGPoint {
        let theta = angle + (r > 0.0 ? distance / r : 0.0)
        return CGPoint(x: center.x + cos(theta) * r, y: center.y + sin(theta) * r)
    }

    if t <= b * 0.5 {
        return CGPoint(x: rect.maxX, y: rect.midY + t)
    }
    t -= b * 0.5
    if t <= c {
        return arc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), from: 0.0, distance: t)
    }
    t -= c
    if t <= a {
        return CGPoint(x: rect.maxX - r - t, y: rect.maxY)
    }
    t -= a
    if t <= c {
        return arc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), from: CGFloat.pi * 0.5, distance: t)
    }
    t -= c
    if t <= b {
        return CGPoint(x: rect.minX, y: rect.maxY - r - t)
    }
    t -= b
    if t <= c {
        return arc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), from: CGFloat.pi, distance: t)
    }
    t -= c
    if t <= a {
        return CGPoint(x: rect.minX + r + t, y: rect.minY)
    }
    t -= a
    if t <= c {
        return arc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), from: CGFloat.pi * 1.5, distance: t)
    }
    t -= c
    return CGPoint(x: rect.maxX, y: rect.minY + r + t)
}

private var glowSpriteCache: [UInt32: (bloom: UIImage?, streak: UIImage?, hot: UIImage?)] = [:]

/// The three sprites of a glint in `color`, made once per color: a wide soft bloom; a thin streak, the color lifted
/// towards white; a thinner white-hot middle.
private func glowSprites(color: UIColor) -> (bloom: UIImage?, streak: UIImage?, hot: UIImage?) {
    let key = color.argb
    if let cached = glowSpriteCache[key] {
        return cached
    }
    let sprites = (
        bloom: generateGlowSprite(size: CGSize(width: 22.0, height: 22.0), color: color, alongSigma: 5.0, acrossSigma: 5.0, peak: 0.42),
        streak: generateGlowSprite(size: CGSize(width: 12.0, height: 6.0), color: color.mixedWith(.white, alpha: 0.3), alongSigma: 2.6, acrossSigma: 0.9, peak: 1.0),
        hot: generateGlowSprite(size: CGSize(width: 10.0, height: 4.0), color: .white, alongSigma: 2.2, acrossSigma: 0.5, peak: 1.0)
    )
    glowSpriteCache[key] = sprites
    return sprites
}

/// A soft sprite of light: `color` with a gaussian falloff along (x) and across (y) from its middle, premultiplied.
private func generateGlowSprite(size: CGSize, color: UIColor, alongSigma: CGFloat, acrossSigma: CGFloat, peak: CGFloat) -> UIImage? {
    let scale = UIScreenScale
    let width = Int(ceil(size.width * scale))
    let height = Int(ceil(size.height * scale))
    var red: CGFloat = 0.0
    var green: CGFloat = 0.0
    var blue: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0 ..< height {
        let dy = (CGFloat(y) + 0.5) / scale - size.height * 0.5
        let across = exp(-(dy * dy) / (2.0 * acrossSigma * acrossSigma))
        for x in 0 ..< width {
            let dx = (CGFloat(x) + 0.5) / scale - size.width * 0.5
            let value = min(1.0, peak * alpha * across * exp(-(dx * dx) / (2.0 * alongSigma * alongSigma)))
            let offset = (y * width + x) * 4
            bytes[offset] = UInt8(red * value * 255.0)
            bytes[offset + 1] = UInt8(green * value * 255.0)
            bytes[offset + 2] = UInt8(blue * value * 255.0)
            bytes[offset + 3] = UInt8(value * 255.0)
        }
    }
    guard let provider = CGDataProvider(data: Data(bytes) as CFData), let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
        return nil
    }
    return UIImage(cgImage: image, scale: scale, orientation: .up)
}
