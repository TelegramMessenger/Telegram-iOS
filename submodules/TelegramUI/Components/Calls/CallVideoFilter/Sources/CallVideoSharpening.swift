import Foundation
import CoreGraphics

/// How call video is sharpened, chosen from how much it is enlarged and the resolution it was sent at.
///
/// The enlargement is the pixels a video is drawn at against the pixels it has (after the upscaler, if one ran); it
/// decides how much to sharpen. The transmitted resolution decides how: a 180p stream is mostly codec blur and blocks,
/// so it gets the gentlest kernel and the strongest noise floor; a 720p stream has real detail to bring out.
/// Design: docs/superpowers/specs/2026-12-08-call-video-adaptive-sharpening-design.md.
public enum CallVideoSharpening {
    public enum Mode: Int32, Equatable {
        /// Not sharpened (the default without the server's key). Drawn as before any sharpening existed, but for a
        /// main video the upscaler may enlarge, drawn at on-screen resolution unsharpened
        /// (`CallVideoFilterSettings.drawsAtScreenResolution`).
        case off = 0
        /// The fixed 3×3 kernel at the video's own size (the server flag's earlier meaning).
        case fixed = 1
        /// Drawn at on-screen resolution, sharpened by this rule.
        case adaptive = 2
    }

    public struct Parameters: Equatable {
        /// Drawn pixels per input pixel, the smaller of the two axes.
        public var enlargement: Float
        /// 0 at or below the video's own size, 1 from twice its size.
        public var strength: Float
        /// CAS's sharpness knob (0 gentlest, 1 sharpest), from the transmitted resolution.
        public var knob: Float
        /// Debug Settings' multiplier on the sharpening amount.
        public var lobeScale: Float
        /// Local contrast (gamma-encoded, 0...1) below which nothing is sharpened, and above which fully.
        public var coringLow: Float
        public var coringHigh: Float

        public init(enlargement: Float, strength: Float, knob: Float, lobeScale: Float, coringLow: Float, coringHigh: Float) {
            self.enlargement = enlargement
            self.strength = strength
            self.knob = knob
            self.lobeScale = lobeScale
            self.coringLow = coringLow
            self.coringHigh = coringHigh
        }
    }

    /// The largest adaptive render target: 2048 × 2048 pixels.
    public static let maxRenderPixelCount: Int = 2048 * 2048

    /// A render size is kept while the wanted one is within this fraction of it on both axes.
    static let renderSizeHysteresis: CGFloat = 0.1

    /// A render target with a side this long gets a surface of its own.
    static let dedicatedSurfaceMinimumSide: CGFloat = 1024.0

    public static func enlargement(inputSize: CGSize, renderSize: CGSize) -> Float {
        if inputSize.width <= 0.0 || inputSize.height <= 0.0 || renderSize.width <= 0.0 || renderSize.height <= 0.0 {
            return 1.0
        }
        return Float(min(renderSize.width / inputSize.width, renderSize.height / inputSize.height))
    }

    /// - Parameters:
    ///   - transmittedSize: the stream's resolution as sent.
    ///   - inputSize: the image the filter reads: the transmitted size, or the upscaler's output.
    ///   - renderSize: the pixels it is drawn into.
    ///   - isScreenShare: a group call's screen share, which gets the gentlest knob.
    ///   - strengthMultiplier: Debug Settings' strength (×0.5 to ×2), scaling the sharpening amount.
    ///   - sharpens: false for Off at screen resolution: strength 0, which the shader draws as a bilinear resample (an
    ///     anti-aliased one below the video's size).
    public static func parameters(
        transmittedSize: CGSize,
        inputSize: CGSize,
        renderSize: CGSize,
        isScreenShare: Bool,
        strengthMultiplier: Float,
        sharpens: Bool
    ) -> Parameters {
        let enlargement = self.enlargement(inputSize: inputSize, renderSize: renderSize)
        let shortSide = Float(min(transmittedSize.width, transmittedSize.height))

        let strength: Float
        if !sharpens || enlargement <= 1.0 {
            strength = 0.0
        } else if enlargement >= 2.0 {
            strength = 1.0
        } else {
            let t = enlargement - 1.0
            strength = t * t * (3.0 - 2.0 * t)
        }

        let knob: Float
        if isScreenShare {
            knob = 0.0
        } else {
            knob = piecewiseLinear(shortSide, points: [(180.0, 0.0), (360.0, 0.4), (720.0, 0.8)])
        }

        let coringLow = piecewiseLinear(shortSide, points: [(180.0, 3.0 / 255.0), (720.0, 2.0 / 255.0)])
        let coringHigh = piecewiseLinear(shortSide, points: [(180.0, 12.0 / 255.0), (720.0, 8.0 / 255.0)])

        return Parameters(
            enlargement: enlargement,
            strength: strength,
            knob: knob,
            lobeScale: strengthMultiplier,
            coringLow: coringLow,
            coringHigh: coringHigh
        )
    }

    /// The adaptive render target for a layer shown at `displayPixelSize` (its bounds in pixels, in its own space):
    /// that size, scaled down uniformly to `maxRenderPixelCount`; `current` is kept while within 10% on both axes, so a
    /// small layout change does not reallocate the layer's surfaces.
    public static func adaptiveRenderSize(displayPixelSize: CGSize, current: CGSize?) -> CGSize {
        var width = max(1.0, displayPixelSize.width)
        var height = max(1.0, displayPixelSize.height)
        let pixelCount = width * height
        if pixelCount > CGFloat(self.maxRenderPixelCount) {
            let scale = sqrt(CGFloat(self.maxRenderPixelCount) / pixelCount)
            width = max(1.0, floor(width * scale))
            height = max(1.0, floor(height * scale))
        } else {
            width = max(1.0, width.rounded())
            height = max(1.0, height.rounded())
        }
        let target = CGSize(width: width, height: height)

        if let current, current.width > 0.0, current.height > 0.0 {
            let widthRatio = target.width / current.width
            let heightRatio = target.height / current.height
            if abs(1.0 - widthRatio) < self.renderSizeHysteresis && abs(1.0 - heightRatio) < self.renderSizeHysteresis {
                return current
            }
        }
        return target
    }

    public static func prefersDedicatedSurface(renderSize: CGSize) -> Bool {
        return max(renderSize.width, renderSize.height) >= self.dedicatedSurfaceMinimumSide
    }

    private static func piecewiseLinear(_ x: Float, points: [(Float, Float)]) -> Float {
        guard let first = points.first, let last = points.last else {
            return 0.0
        }
        if x <= first.0 {
            return first.1
        }
        if x >= last.0 {
            return last.1
        }
        for i in 1 ..< points.count {
            let (x1, y1) = points[i]
            if x <= x1 {
                let (x0, y0) = points[i - 1]
                let t = (x - x0) / (x1 - x0)
                return y0 + (y1 - y0) * t
            }
        }
        return last.1
    }
}
