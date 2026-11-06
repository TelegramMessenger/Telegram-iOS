import Foundation
import CoreGraphics
import QuartzCore
import simd

/// Must match DictationGlowUniforms (ChatInputDictationGlow.metal) field for field.
struct ChatInputDictationGlowUniforms {
    var fieldRect: SIMD4<Float>
    var lights: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var lightColors: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var haloColor: SIMD4<Float>
    var innerColor: SIMD4<Float>
    var coreColor: SIMD4<Float>
    var sheenLeadColor: SIMD4<Float>
    var sheenWakeColor: SIMD4<Float>
    var sheenPassTiming: (SIMD4<Float>, SIMD4<Float>)
    var sheenPassShape: (SIMD4<Float>, SIMD4<Float>)
    var boundsSize: SIMD2<Float>
    var renderSize: SIMD2<Float>
    var waveOrigin: SIMD2<Float>
    var cornerRadius: Float
    var edgeInset: Float
    var time: Float
    var level: Float
    var presence: Float
    var wave: Float
    var processing: Float
    var isDark: Float
    var pass: Float
    var lightHeight: Float
    var processingTime: Float
}

/// The colors the glow is drawn with, as linear-ish rgb.
struct ChatInputDictationGlowColors: Equatable {
    /// One per light.
    var lights: [SIMD3<Float>]
    /// The haze around the field; `w` is its strength at rest.
    var halo: SIMD4<Float>
    /// The glow inside the glass; `w` is its strength at rest.
    var inner: SIMD4<Float>
    /// The hottest core of a highlight.
    var core: SIMD3<Float>
    /// What a sheen of light breaks into just ahead of its front and in its wake (`ChatInputDictationSheen`).
    var sheenLead: SIMD3<Float>
    var sheenWake: SIMD3<Float>
}

/// A point on the outline of a rounded rectangle and the outline's outward direction there. `position` runs once
/// around for 0...1 (it wraps), clockwise on screen, from the middle of the right edge.
func chatInputDictationOutlinePoint(rect: CGRect, radius: CGFloat, position: Double) -> (point: CGPoint, normal: CGPoint) {
    let r = max(0.0, min(radius, min(rect.width, rect.height) * 0.5))
    let a = max(0.0, rect.width - 2.0 * r)
    let b = max(0.0, rect.height - 2.0 * r)
    let c = CGFloat.pi * 0.5 * r
    let length = 2.0 * a + 2.0 * b + 4.0 * c
    guard length > 0.0 else {
        return (CGPoint(x: rect.midX, y: rect.midY), CGPoint(x: 1.0, y: 0.0))
    }
    var t = CGFloat(position - floor(position)) * length

    func arc(center: CGPoint, from angle: CGFloat, distance: CGFloat) -> (CGPoint, CGPoint) {
        let theta = angle + (r > 0.0 ? distance / r : 0.0)
        let normal = CGPoint(x: cos(theta), y: sin(theta))
        return (CGPoint(x: center.x + normal.x * r, y: center.y + normal.y * r), normal)
    }

    // The right edge's lower half, going down.
    if t <= b * 0.5 {
        return (CGPoint(x: rect.maxX, y: rect.midY + t), CGPoint(x: 1.0, y: 0.0))
    }
    t -= b * 0.5
    if t <= c {
        return arc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), from: 0.0, distance: t)
    }
    t -= c
    // The bottom edge, right to left.
    if t <= a {
        return (CGPoint(x: rect.maxX - r - t, y: rect.maxY), CGPoint(x: 0.0, y: 1.0))
    }
    t -= a
    if t <= c {
        return arc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), from: CGFloat.pi * 0.5, distance: t)
    }
    t -= c
    // The left edge, going up.
    if t <= b {
        return (CGPoint(x: rect.minX, y: rect.maxY - r - t), CGPoint(x: -1.0, y: 0.0))
    }
    t -= b
    if t <= c {
        return arc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), from: CGFloat.pi, distance: t)
    }
    t -= c
    // The top edge, left to right.
    if t <= a {
        return (CGPoint(x: rect.minX + r + t, y: rect.minY), CGPoint(x: 0.0, y: -1.0))
    }
    t -= a
    if t <= c {
        return arc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), from: CGFloat.pi * 1.5, distance: t)
    }
    t -= c
    // The right edge's upper half, going down to where it started.
    return (CGPoint(x: rect.maxX, y: rect.minY + r + t), CGPoint(x: 1.0, y: 0.0))
}

/// Where along the outline (see `chatInputDictationOutlinePoint`) it comes closest to `point`.
func chatInputDictationNearestOutlinePosition(rect: CGRect, radius: CGFloat, point: CGPoint) -> Double {
    var best = 0.0
    var bestDistance = CGFloat.greatestFiniteMagnitude
    let steps = 96
    for i in 0 ..< steps {
        let position = Double(i) / Double(steps)
        let outlinePoint = chatInputDictationOutlinePoint(rect: rect, radius: radius, position: position).point
        let distance = (outlinePoint.x - point.x) * (outlinePoint.x - point.x) + (outlinePoint.y - point.y) * (outlinePoint.y - point.y)
        if distance < bestDistance {
            bestDistance = distance
            best = position
        }
    }
    return best
}

/// The animated state of the dictation glow, advanced once per frame: lights travelling around the field just
/// outside its edge (the glass's facets reflect them), the voice level they burn with, the start wave and the fade
/// in and out. Kept free of UIKit.
final class ChatInputDictationGlowModel {
    private struct Light {
        /// Along the outline (see `chatInputDictationOutlinePoint`).
        var position: Double
        /// Laps per second, positive clockwise.
        var speed: Double
        /// Points outside the edge.
        var distance: CGFloat
        var intensity: CGFloat
        /// Points within which it lights the glass fully.
        var reach: CGFloat
        var colorIndex: Int
        /// Seconds after the start before it appears.
        var delay: Double
        /// The run it starts with, in laps (signed), and how long it takes.
        var introDistance: Double
        var introDuration: Double
    }

    private static let lightHeight: Float = 13.0
    private static let waveDuration: Double = 0.85

    private var lights: [Light] = []
    private var startTime: Double = 0.0
    private(set) var time: Double = 0.0

    /// The level the glow follows; it rises quickly and falls back slowly.
    var targetLevel: CGFloat = 0.0
    private(set) var level: CGFloat = 0.0

    /// While listening the glow is up; afterwards it fades out.
    var isListening: Bool = false
    var isProcessing: Bool = false
    /// When the sheens of the AI style being applied started out (`CACurrentMediaTime()`), so the text can light up
    /// with them.
    var processingStartTime: Double?
    /// The glow comes up at once for what has just been tapped, instead of easing in.
    var risesQuickly: Bool = false
    private(set) var presence: CGFloat = 0.0
    private(set) var processing: CGFloat = 0.0

    private var waveStartTime: Double?
    private(set) var waveOrigin = CGPoint()

    init() {
        self.resetLights(origin: 0.0)
    }

    /// Nothing is visible and nothing will change by itself.
    var isIdle: Bool {
        return !self.isListening && !self.isProcessing && self.presence <= 0.001 && self.processing <= 0.001 && self.waveStartTime == nil
    }

    /// All light is gone from now on, without fading.
    func goOut() {
        self.isListening = false
        self.isProcessing = false
        self.presence = 0.0
        self.processing = 0.0
        self.waveStartTime = nil
    }

    /// The lights start from `outlinePosition` (where the outline is closest to the wave's origin) and run both ways
    /// around the field from there.
    func start(origin: CGPoint, outlinePosition: Double) {
        self.startTime = self.time
        self.waveStartTime = self.time
        self.waveOrigin = origin
        self.resetLights(origin: outlinePosition)
    }

    func setWaveOrigin(_ origin: CGPoint) {
        self.waveOrigin = origin
    }

    private func resetLights(origin: Double) {
        self.lights = [
            // Runs from the origin up and along the top to the far end, then keeps lapping that way.
            Light(position: origin, speed: -1.0 / 8.6, distance: 9.0, intensity: 1.0, reach: 36.0, colorIndex: 0, delay: 0.0, introDistance: -0.5, introDuration: 1.0),
            // The same along the bottom.
            Light(position: origin, speed: 1.0 / 7.4, distance: 9.0, intensity: 0.9, reach: 34.0, colorIndex: 1, delay: 0.05, introDistance: 0.5, introDuration: 1.1),
            // A softer, slower one that appears on the far side once the two have met there.
            Light(position: origin + 0.5, speed: 1.0 / 13.0, distance: 15.0, intensity: 0.7, reach: 52.0, colorIndex: 2, delay: 0.9, introDistance: 0.08, introDuration: 1.2)
        ]
    }

    func advance(by deltaTime: Double) {
        let dt = max(0.0, min(0.1, deltaTime))
        self.time += dt

        let levelRate = self.targetLevel > self.level ? 14.0 : 3.5
        self.level += (self.targetLevel - self.level) * CGFloat(min(1.0, dt * levelRate))

        let presenceTarget: CGFloat = (self.isListening || self.isProcessing) ? 1.0 : 0.0
        let presenceRate = presenceTarget > self.presence ? (self.risesQuickly ? 20.0 : 5.0) : 2.4
        self.presence += (presenceTarget - self.presence) * CGFloat(min(1.0, dt * presenceRate))
        if abs(self.presence - presenceTarget) < 0.002 {
            self.presence = presenceTarget
        }

        let processingTarget: CGFloat = self.isProcessing ? 1.0 : 0.0
        let processingRate = processingTarget > self.processing && self.risesQuickly ? 20.0 : 4.0
        self.processing += (processingTarget - self.processing) * CGFloat(min(1.0, dt * processingRate))
        if abs(self.processing - processingTarget) < 0.002 {
            self.processing = processingTarget
        }

        if let waveStartTime = self.waveStartTime, self.time - waveStartTime > ChatInputDictationGlowModel.waveDuration {
            self.waveStartTime = nil
        }

        // The voice hurries the lights along; so does an AI style being applied.
        let speedScale = 1.0 + 0.6 * Double(self.level) + 1.8 * Double(self.processing)
        for i in 0 ..< self.lights.count {
            let elapsed = self.time - self.startTime - self.lights[i].delay
            if elapsed > self.lights[i].introDuration {
                self.lights[i].position += self.lights[i].speed * speedScale * dt
            }
        }
    }

    func uniforms(fieldRect: CGRect, cornerRadius: CGFloat, boundsSize: CGSize, renderSize: CGSize, colors: ChatInputDictationGlowColors, isDark: Bool, pass: Int) -> ChatInputDictationGlowUniforms {
        var lightVectors: [SIMD4<Float>] = []
        var lightColors: [SIMD4<Float>] = []
        let voice = 0.78 + 0.62 * self.level
        let pulse = 1.0 + 0.25 * self.processing * CGFloat(sin(self.time * 7.0))
        for light in self.lights {
            let elapsed = self.time - self.startTime - light.delay
            var position = light.position
            var intensity = light.intensity * voice * pulse
            if elapsed < 0.0 {
                intensity = 0.0
            } else if elapsed < light.introDuration {
                // Ease out of a fast start, the last stretch at about the lap speed.
                let t = elapsed / light.introDuration
                let eased = 1.0 - pow(1.0 - t, 2.6)
                position += light.introDistance * eased
                intensity *= CGFloat(min(1.0, elapsed / 0.18))
            } else {
                position += light.introDistance
            }
            let (point, normal) = chatInputDictationOutlinePoint(rect: fieldRect, radius: cornerRadius, position: position)
            let lightPoint = CGPoint(x: point.x + normal.x * light.distance, y: point.y + normal.y * light.distance)
            lightVectors.append(SIMD4<Float>(Float(lightPoint.x), Float(lightPoint.y), Float(intensity), Float(light.reach)))
            let color = colors.lights.isEmpty ? SIMD3<Float>(0.3, 0.6, 1.0) : colors.lights[light.colorIndex % colors.lights.count]
            lightColors.append(SIMD4<Float>(color.x, color.y, color.z, 1.0))
        }
        while lightVectors.count < 4 {
            lightVectors.append(SIMD4<Float>(0.0, 0.0, 0.0, 1.0))
            lightColors.append(SIMD4<Float>(0.0, 0.0, 0.0, 1.0))
        }

        var wave: Float = -1.0
        if let waveStartTime = self.waveStartTime {
            wave = Float(min(1.0, (self.time - waveStartTime) / ChatInputDictationGlowModel.waveDuration))
        }

        let sheenPasses = ChatInputDictationSheen.shaderPasses
        return ChatInputDictationGlowUniforms(
            fieldRect: SIMD4<Float>(Float(fieldRect.minX), Float(fieldRect.minY), Float(fieldRect.width), Float(fieldRect.height)),
            lights: (lightVectors[0], lightVectors[1], lightVectors[2], lightVectors[3]),
            lightColors: (lightColors[0], lightColors[1], lightColors[2], lightColors[3]),
            haloColor: colors.halo,
            innerColor: colors.inner,
            coreColor: SIMD4<Float>(colors.core.x, colors.core.y, colors.core.z, 1.0),
            sheenLeadColor: SIMD4<Float>(colors.sheenLead.x, colors.sheenLead.y, colors.sheenLead.z, 1.0),
            sheenWakeColor: SIMD4<Float>(colors.sheenWake.x, colors.sheenWake.y, colors.sheenWake.z, 1.0),
            sheenPassTiming: sheenPasses.timing,
            sheenPassShape: sheenPasses.shape,
            boundsSize: SIMD2<Float>(Float(boundsSize.width), Float(boundsSize.height)),
            renderSize: SIMD2<Float>(Float(renderSize.width), Float(renderSize.height)),
            waveOrigin: SIMD2<Float>(Float(self.waveOrigin.x), Float(self.waveOrigin.y)),
            cornerRadius: Float(cornerRadius),
            edgeInset: 0.0,
            time: Float(self.time),
            level: Float(self.level),
            presence: Float(self.presence),
            wave: wave,
            processing: Float(self.processing),
            isDark: isDark ? 1.0 : 0.0,
            pass: Float(pass),
            lightHeight: ChatInputDictationGlowModel.lightHeight,
            processingTime: Float(self.processingStartTime.map { max(0.0, CACurrentMediaTime() - $0) } ?? 0.0)
        )
    }
}
