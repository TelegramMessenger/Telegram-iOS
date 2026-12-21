import CoreImage
import Foundation
import DualRoundVideoModel
import Metal
import simd

/// A circle of video under glass, in one Metal pass inside the Core Image graph (so the preview and the recorded
/// file get the same pixels):
/// - the picture bends only in a thin band at the rim, like the rounded edge of a glass disc — identity inside
///   the band, then pulled in a little more towards the rim (smooth and monotonic: no lens rings, nothing deep
///   inside the circle is distorted);
/// - the edge's thickness darkens the outermost band a touch;
/// - a crisp bright contour runs along the rim, strongest at the top left, with a faint second line just inside
///   it (the far side of the rounded edge) — no soft glow;
/// - the circle itself is antialiased analytically (one pixel).
/// The shader is compiled at runtime, so the app builds without the Metal toolchain.
enum GlassDisc {
    /// Width of the bending band, relative to the radius: only the outermost few points of the picture bend.
    static let band: CGFloat = 0.017
    /// How far the very rim samples inwards, relative to the band (< 0.5 keeps the mapping monotonic).
    static let depth: CGFloat = 0.36

    /// - Parameters:
    ///   - image: the picture, already scaled to fill `rect` (and clamped, so the rim never samples outside it).
    ///   - rect: the circle's square in Core Image coordinates (y up), in output pixels.
    /// The contour's width (~1.5pt on screen, ~2px in the 480px message; never thinner than a pixel).
    static func contour(radius: CGFloat) -> CGFloat {
        return max(1.0, radius * 0.0085)
    }

    /// Where the rim does nothing, as distances from the centre in output pixels: a pixel nearer than `inside` is the
    /// picture's own (times the alpha), one farther than `outside` is clear. The shader draws those without the rim's
    /// work, which only the ring between needs (on a phone, the rim's work for every pixel took 5.5 ms a frame).
    /// Bounds that hold for any outline the samples make: a cubic B-spline lies between its smallest and largest
    /// sample, and its slope between the steepest steps from one sample to the next.
    static func plainRegion(radius: CGFloat, shape: DualRoundVideoShapeProfile) -> (inside: CGFloat, outside: CGFloat) {
        var smallest: CGFloat = 1.0
        var largest: CGFloat = 1.0
        var steepest: CGFloat = 0.0
        if !shape.isCircle, let first = shape.radii.first {
            smallest = CGFloat(first)
            largest = CGFloat(first)
            var previous = shape.radii[shape.radii.count - 1]
            for value in shape.radii {
                smallest = min(smallest, CGFloat(value))
                largest = max(largest, CGFloat(value))
                steepest = max(steepest, CGFloat(abs(value - previous)))
                previous = value
            }
        }
        guard smallest > 0.0 else {
            return (0.0, .greatestFiniteMagnitude)
        }
        // The slope per radian (`outlineAt` in the shader), against the outline's radius: how much farther from the
        // outline, along its normal, a pixel is than along its ray, at most.
        let slope = steepest * CGFloat(shape.radii.count) / (2.0 * .pi)
        let slant = (1.0 + (slope / smallest) * (slope / smallest)).squareRoot()
        // Inside, every term of the rim is nought: the bend (within the band), the contour (and its pixel of smoothing),
        // the faint inner line, the edge's half pixel of antialiasing. A pixel more, for the shader's rounding.
        let contour = self.contour(radius: radius)
        let reach = max(radius * self.band, contour + 1.0, contour * 2.4 + max(contour * 0.5, 0.7), 0.5) + 1.0
        let inside = max(0.0, radius * smallest - reach * slant)
        let outside = radius * largest + 0.5 * slant + 1.0
        return (inside, outside)
    }

    /// - Parameters:
    ///   - skipsPlainPixels: whether pixels the rim does nothing to are drawn without its work (`plainRegion`); the
    ///     picture is the same either way.
    static func apply(image: CIImage, rect: CGRect, alpha: CGFloat, shape: DualRoundVideoShapeProfile = .circle, skipsPlainPixels: Bool = true) -> CIImage? {
        let radius = rect.width / 2.0
        guard radius > 1.0 else {
            return nil
        }
        // The shape may reach past the circle.
        let reach = shape.extent
        let bounds = rect.insetBy(dx: -radius * (reach.width - 1.0) - 1.0, dy: -radius * (reach.height - 1.0) - 1.0)
        let plain = skipsPlainPixels ? self.plainRegion(radius: radius, shape: shape) : (inside: -1.0, outside: CGFloat.greatestFiniteMagnitude)
        let arguments: [String: Any] = [
            "center": CIVector(x: rect.midX, y: rect.midY),
            "radius": radius,
            "band": radius * self.band,
            "depth": radius * self.band * self.depth,
            "contour": self.contour(radius: radius),
            "alpha": alpha,
            "inside": plain.inside,
            "outside": plain.outside,
            "shape": shape.radii.withUnsafeBufferPointer { Data(buffer: $0) },
            "source": CIVector(cgRect: bounds)
        ]
        do {
            return try GlassDiscProcessor.apply(withExtent: bounds, inputs: [image], arguments: arguments)
        } catch {
            NSLog("[GlassDisc] render failed: \(error)")
            return nil
        }
    }

    /// Compiles the pipeline off the main thread.
    static func warmUp(device: MTLDevice?) {
        guard let device else {
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? GlassDiscRenderer.renderer(for: device).pipeline(for: .bgra8Unorm)
        }
    }
}

final class GlassDiscProcessor: CIImageProcessorKernel {
    override class var outputFormat: CIFormat {
        return .BGRA8
    }

    override class func formatForInput(at input: Int32) -> CIFormat {
        return .BGRA8
    }

    override class func roi(forInput input: Int32, arguments: [String: Any]?, outputRect: CGRect) -> CGRect {
        // The rim samples inwards only: the circle's own square is all it needs.
        return (arguments?["source"] as? CIVector)?.cgRectValue ?? outputRect
    }

    override class func process(with inputs: [CIImageProcessorInput]?, arguments: [String: Any]?, output: CIImageProcessorOutput) throws {
        guard let input = inputs?.first, let source = input.metalTexture,
              let commandBuffer = output.metalCommandBuffer, let target = output.metalTexture,
              let arguments,
              let center = arguments["center"] as? CIVector,
              let radius = (arguments["radius"] as? NSNumber)?.floatValue,
              let band = (arguments["band"] as? NSNumber)?.floatValue,
              let depth = (arguments["depth"] as? NSNumber)?.floatValue,
              let contour = (arguments["contour"] as? NSNumber)?.floatValue,
              let alpha = (arguments["alpha"] as? NSNumber)?.floatValue,
              let inside = (arguments["inside"] as? NSNumber)?.floatValue,
              let outside = (arguments["outside"] as? NSNumber)?.floatValue,
              let shape = arguments["shape"] as? Data else {
            throw StickerFlipError.unavailable
        }
        let renderer = try GlassDiscRenderer.renderer(for: commandBuffer.device)
        try renderer.encode(
            commandBuffer: commandBuffer,
            target: target,
            outputRegion: output.region,
            source: source,
            sourceRegion: input.region,
            center: SIMD2(Float(center.x), Float(center.y)),
            radius: radius,
            band: band,
            depth: depth,
            contour: contour,
            alpha: alpha,
            inside: inside,
            outside: outside,
            shape: shape
        )
    }
}

/// Layout must match `GlassUniforms` in the shader source (80 bytes).
private struct GlassUniforms {
    var outputRegion: SIMD4<Float> // minX, maxY, width, height (Core Image coordinates)
    var sourceRegion: SIMD4<Float>
    var center: SIMD2<Float>
    var radius: Float
    var band: Float
    var depth: Float
    var contour: Float
    var alpha: Float
    var inside: Float
    var outside: Float
    var padding0: Float = 0.0
    var padding1: Float = 0.0
    var padding2: Float = 0.0
}

/// Layout must match `AffineMap` in the shader source: from a point of the target (Core Image coordinates, y up) to the
/// picture's texture coordinates, `(ux · (x, y, 1), uy · (x, y, 1))`.
struct GlassDirectMap {
    var ux: SIMD4<Float>
    var uy: SIMD4<Float>

    init(_ transform: CGAffineTransform) {
        self.ux = SIMD4(Float(transform.a), Float(transform.c), Float(transform.tx), 0.0)
        self.uy = SIMD4(Float(transform.b), Float(transform.d), Float(transform.ty), 0.0)
    }
}

final class GlassDiscRenderer {
    private static let lock = NSLock()
    private static var renderers: [ObjectIdentifier: GlassDiscRenderer] = [:]

    static func renderer(for device: MTLDevice) throws -> GlassDiscRenderer {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let renderer = self.renderers[ObjectIdentifier(device)] {
            return renderer
        }
        let renderer = try GlassDiscRenderer(device: device)
        self.renderers[ObjectIdentifier(device)] = renderer
        return renderer
    }

    private let device: MTLDevice
    private let library: MTLLibrary
    private let stateLock = NSLock()
    private var pipelineCache: [MTLPixelFormat: MTLRenderPipelineState] = [:]
    private var directPipelineCache: [MTLPixelFormat: MTLRenderPipelineState] = [:]
    private var sidesPipelineCache: [MTLPixelFormat: MTLRenderPipelineState] = [:]

    private init(device: MTLDevice) throws {
        self.device = device
        self.library = try device.makeLibrary(source: GlassDiscShaders.source, options: nil)
    }

    func pipeline(for format: MTLPixelFormat) throws -> MTLRenderPipelineState {
        return try self.pipeline(fragment: "glassFragment", format: format, cache: \.pipelineCache)
    }

    /// The direct pass's (`encodeDirect`); compiled ahead by the recorder's warm-up (`DualRoundVideoWarmUp`).
    func directPipeline(for format: MTLPixelFormat) throws -> MTLRenderPipelineState {
        return try self.pipeline(fragment: "glassDirectFragment", format: format, cache: \.directPipelineCache)
    }

    /// The file's sides' (`encodeSides`); compiled ahead by the recorder's warm-up.
    func sidesPipeline(for format: MTLPixelFormat) throws -> MTLRenderPipelineState {
        return try self.pipeline(fragment: "sideFragment", format: format, cache: \.sidesPipelineCache)
    }

    private func pipeline(fragment: String, format: MTLPixelFormat, cache: ReferenceWritableKeyPath<GlassDiscRenderer, [MTLPixelFormat: MTLRenderPipelineState]>) throws -> MTLRenderPipelineState {
        self.stateLock.lock()
        defer { self.stateLock.unlock() }
        if let cached = self[keyPath: cache][format] {
            return cached
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = self.library.makeFunction(name: "glassVertex")
        descriptor.fragmentFunction = self.library.makeFunction(name: fragment)
        descriptor.colorAttachments[0].pixelFormat = format
        let pipeline = try self.device.makeRenderPipelineState(descriptor: descriptor)
        self[keyPath: cache][format] = pipeline
        return pipeline
    }

    /// The glass straight into the whole of `target`, cleared around it: the picture is `source`, where `map` takes a
    /// point of the target (Core Image coordinates, y up, the target's bottom row at 0). Only `scissor` is drawn.
    func encodeDirect(commandBuffer: MTLCommandBuffer, target: MTLTexture, source: MTLTexture, map: GlassDirectMap, scissor: MTLScissorRect, center: SIMD2<Float>, radius: Float, band: Float, depth: Float, contour: Float, alpha: Float, inside: Float, outside: Float, shape: Data) throws {
        let pipeline = try self.directPipeline(for: target.pixelFormat)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw StickerFlipError.unavailable
        }
        encoder.label = "GlassDiscDirect"
        if scissor.width > 0, scissor.height > 0 {
            let height = Float(target.height)
            var uniforms = GlassUniforms(
                outputRegion: SIMD4(0.0, height, Float(target.width), height),
                sourceRegion: SIMD4(0.0, 0.0, 1.0, 1.0),
                center: center,
                radius: radius,
                band: band,
                depth: depth,
                contour: contour,
                alpha: alpha,
                inside: inside,
                outside: outside
            )
            var map = map
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<GlassUniforms>.stride, index: 0)
            shape.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress {
                    encoder.setFragmentBytes(base, length: bytes.count, index: 1)
                }
            }
            encoder.setFragmentBytes(&map, length: MemoryLayout<GlassDirectMap>.stride, index: 2)
            encoder.setFragmentTexture(source, index: 0)
            encoder.setViewport(MTLViewport(originX: 0.0, originY: 0.0, width: Double(target.width), height: Double(target.height), znear: 0.0, zfar: 1.0))
            encoder.setScissorRect(scissor)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
    }

    /// A side of the file's frame: `source`'s picture in `scissor` (the target's pixels, rows from the top), sampled where
    /// `map` takes a pixel of the target (the same pixels) clamped to `box` (texture coordinates: the least x and y, the
    /// largest), transparent past the picture, over white.
    struct SideDraw {
        var source: MTLTexture
        var map: GlassDirectMap
        var box: SIMD4<Float>
        var scissor: MTLScissorRect
    }

    /// `sideFragment`'s `SideMap`.
    private struct SideMap {
        var map: GlassDirectMap
        var box: SIMD4<Float>
    }

    /// The file's frame into the whole of `target`: white, each of `sides` its picture.
    func encodeSides(commandBuffer: MTLCommandBuffer, target: MTLTexture, sides: [SideDraw]) throws {
        let pipeline = try self.sidesPipeline(for: target.pixelFormat)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw StickerFlipError.unavailable
        }
        encoder.label = "DualRoundVideoSides"
        encoder.setRenderPipelineState(pipeline)
        encoder.setViewport(MTLViewport(originX: 0.0, originY: 0.0, width: Double(target.width), height: Double(target.height), znear: 0.0, zfar: 1.0))
        for side in sides where side.scissor.width > 0 && side.scissor.height > 0 {
            var map = SideMap(map: side.map, box: side.box)
            encoder.setFragmentBytes(&map, length: MemoryLayout<SideMap>.stride, index: 0)
            encoder.setFragmentTexture(side.source, index: 0)
            encoder.setScissorRect(side.scissor)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
    }

    func encode(commandBuffer: MTLCommandBuffer, target: MTLTexture, outputRegion: CGRect, source: MTLTexture, sourceRegion: CGRect, center: SIMD2<Float>, radius: Float, band: Float, depth: Float, contour: Float, alpha: Float, inside: Float, outside: Float, shape: Data) throws {
        let pipeline = try self.pipeline(for: target.pixelFormat)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw StickerFlipError.unavailable
        }
        encoder.label = "GlassDisc"
        var uniforms = GlassUniforms(
            outputRegion: SIMD4(Float(outputRegion.minX), Float(outputRegion.maxY), Float(outputRegion.width), Float(outputRegion.height)),
            sourceRegion: SIMD4(Float(sourceRegion.minX), Float(sourceRegion.maxY), Float(sourceRegion.width), Float(sourceRegion.height)),
            center: center,
            radius: radius,
            band: band,
            depth: depth,
            contour: contour,
            alpha: alpha,
            inside: inside,
            outside: outside
        )
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<GlassUniforms>.stride, index: 0)
        shape.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                encoder.setFragmentBytes(base, length: bytes.count, index: 1)
            }
        }
        encoder.setFragmentTexture(source, index: 0)
        // Output pixels map 1:1 to the region; the shader works in Core Image coordinates from there.
        encoder.setViewport(MTLViewport(originX: 0.0, originY: 0.0, width: Double(target.width), height: Double(target.height), znear: 0.0, zfar: 1.0))
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}

enum GlassDiscShaders {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

struct GlassUniforms {
    float4 outputRegion; // minX, maxY, width, height
    float4 sourceRegion;
    float2 center;
    float radius;
    float band;
    float depth;
    float contour;
    float alpha;
    float inside;   // nearer the centre: the picture's own pixel (see `GlassDisc.plainRegion`)
    float outside;  // farther: clear
    float padding0;
    float padding1;
    float padding2;
};

struct GlassOut {
    float4 position [[position]];
};

vertex GlassOut glassVertex(uint vid [[vertex_id]]) {
    const float2 corners[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    GlassOut out;
    out.position = float4(corners[vid], 0.0, 1.0);
    return out;
}

#define SHAPE_SAMPLES 512

static float shapeSample(constant float *shape, int i) {
    return shape[((i % SHAPE_SAMPLES) + SHAPE_SAMPLES) % SHAPE_SAMPLES];
}

// The outline's radius multiplier and its slope (per radian) at `position` (in samples): a uniform cubic
// B-spline over the samples, exactly like `DualRoundVideoShapeProfile.sample(at:)` — smooth down to its
// curvature, no corners anywhere.
static float2 outlineAt(constant float *shape, float position) {
    float base = floor(position);
    float t = position - base;
    int i = int(base);
    float p0 = shapeSample(shape, i - 1);
    float p1 = shapeSample(shape, i);
    float p2 = shapeSample(shape, i + 1);
    float p3 = shapeSample(shape, i + 2);
    float u = 1.0 - t;
    float value = (u * u * u * p0 + (3.0 * t * t * t - 6.0 * t * t + 4.0) * p1 + (-3.0 * t * t * t + 3.0 * t * t + 3.0 * t + 1.0) * p2 + t * t * t * p3) / 6.0;
    float slope = (-u * u * p0 + (3.0 * t * t - 4.0 * t) * p1 + (-3.0 * t * t + 2.0 * t + 1.0) * p2 + t * t * p3) / 2.0 * float(SHAPE_SAMPLES) / 6.2831853;
    return float2(value, slope);
}

// Where a point (Core Image coordinates, y up) is in the source texture. As Core Image hands a picture over: a region
// of it (minX, maxY, width, height), row 0 at the region's top.
struct RegionMap {
    float4 region;
    float2 operator()(float2 q) const {
        return float2((q.x - region.x) / region.z, (region.y - q.y) / region.w);
    }
};

// Any picture: an affine map to its texture coordinates, (ux · (x, y, 1), uy · (x, y, 1)).
struct AffineMap {
    float4 ux;
    float4 uy;
    float2 operator()(float2 q) const {
        return float2(ux.x * q.x + ux.y * q.y + ux.z, uy.x * q.x + uy.y * q.y + uy.z);
    }
};

// The glass at `p` (Core Image coordinates, y up), its picture sampled where `map` takes a point.
template <typename Map>
static float4 glassColor(float2 p, constant GlassUniforms &u, constant float *shape, texture2d<float> source, Map map) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float2 d = p - u.center;
    float r = length(d);
    // Where the rim does nothing, its work is left out: the same pixel, for a fraction of the cost.
    if (r > u.outside) {
        return float4(0.0);
    }
    if (r < u.inside) {
        return source.sample(linearSampler, map(p)) * u.alpha;
    }
    // The outline at this pixel's direction (screen angles, y down) and its outward normal there; everything
    // below is measured along that normal, so the edge, the rim and the contour keep their width all the way
    // round, also where the outline runs slanted to the ray (a heart's notch, a star's sides).
    float2 screen = float2(d.x, -d.y);
    float angle = atan2(screen.y, screen.x);
    float2 outline = outlineAt(shape, (angle < 0.0 ? angle + 6.2831853 : angle) / 6.2831853 * float(SHAPE_SAMPLES));
    float edge = u.radius * outline.x;
    float edgeSlope = u.radius * outline.y;
    float2 radial = r > 0.0001 ? screen / r : float2(1.0, 0.0);
    float2 tangential = float2(-radial.y, radial.x);
    float2 normalScreen = normalize(edge * radial - edgeSlope * tangential);
    float2 n = float2(normalScreen.x, -normalScreen.y);
    // Distance inside the outline, along its normal (first order: exact at the edge, where it matters).
    float dist = (edge - r) * edge / sqrt(edge * edge + edgeSlope * edgeSlope);
    float coverage = clamp(dist + 0.5, 0.0, 1.0);
    if (coverage <= 0.0) {
        return float4(0.0);
    }

    // Refraction in the rim band only: identity inside it, then pulled in along the normal towards the rim
    // (C¹ at the band's inner edge, monotonic all the way, so no ring and no seam).
    float s = clamp(1.0 - dist / u.band, 0.0, 1.0);
    float2 q = p - n * (u.depth * s * s);
    float4 color = source.sample(linearSampler, map(q));

    // The edge's thickness: a touch darker in the outermost part of the band.
    color.rgb *= 1.0 - 0.14 * s * s * s;

    // Light on the rim, from the top left (y up): a crisp contour of constant width with a one-pixel inner edge
    // (the outer edge is the outline's own), and a faint second line just inside it.
    float key = pow(saturate(dot(n, float2(-0.7071, 0.7071))), 1.4);
    float back = pow(saturate(dot(n, float2(0.7071, -0.7071))), 2.0);
    float light = 0.2 + 0.8 * key + 0.28 * back;
    float contour = 1.0 - smoothstep(u.contour, u.contour + 1.0, dist);
    float innerLine = saturate(1.0 - abs(dist - u.contour * 2.4) / max(u.contour * 0.5, 0.7)) * 0.2 * (0.35 + 0.65 * key);
    float highlight = saturate(contour * light * 0.88 + innerLine);
    color.rgb = color.rgb + (color.a - color.rgb) * highlight;
    return color * (coverage * u.alpha);
}

// Core Image's pass: the picture is the region of a texture Core Image made.
fragment float4 glassFragment(GlassOut in [[stage_in]],
                              texture2d<float> source [[texture(0)]],
                              constant GlassUniforms &u [[buffer(0)]],
                              constant float *shape [[buffer(1)]]) {
    // Core Image coordinates (y up) of this pixel's centre; the texture's row 0 is the region's top.
    float2 p = float2(u.outputRegion.x + in.position.x, u.outputRegion.y - in.position.y);
    return glassColor(p, u, shape, source, RegionMap{u.sourceRegion});
}

// The direct pass (`DualRoundVideoDirectRenderer`): the picture is the camera's buffer, mapped by `map`.
fragment float4 glassDirectFragment(GlassOut in [[stage_in]],
                                    texture2d<float> source [[texture(0)]],
                                    constant GlassUniforms &u [[buffer(0)]],
                                    constant float *shape [[buffer(1)]],
                                    constant AffineMap &map [[buffer(2)]]) {
    float2 p = float2(u.outputRegion.x + in.position.x, u.outputRegion.y - in.position.y);
    return glassColor(p, u, shape, source, AffineMap{map.ux, map.uy});
}

struct SideMap {
    float4 ux;
    float4 uy;
    float4 box;
};

// A side of the file's frame (`DualRoundVideoDirectRenderer.renderSides`), as Core Image draws
// `DualRoundVideoCompositor.sidePicture` over white: the camera's picture where `side`'s map takes this pixel's centre
// (the target's pixels, rows from the top), clamped to its box, transparent past the picture.
fragment float4 sideFragment(GlassOut in [[stage_in]],
                             texture2d<float> source [[texture(0)]],
                             constant SideMap &side [[buffer(0)]]) {
    constexpr sampler linearSampler(filter::linear, address::clamp_to_zero);
    AffineMap toPicture = AffineMap{side.ux, side.uy};
    float4 color = source.sample(linearSampler, clamp(toPicture(in.position.xy), side.box.xy, side.box.zw));
    return float4(color.rgb + (1.0 - color.a), 1.0);
}
"""#
}
