import CoreImage
import Foundation
import DualRoundVideoModel
import Metal
import simd

/// Single-camera switch: the circle turns over like a flexible sticker and lies back down in the same place,
/// its back showing the other camera. A bending wave runs across it (the leading edge first, the trailing
/// edge last), and the sheet rises towards the viewer while it turns.
///
/// It is a real 3D mesh rendered with Metal inside the Core Image graph: perspective, a depth buffer,
/// 4× MSAA, diffuse and specular light, and a soft shadow on the table (it also falls on the part of the sheet
/// that still lies flat). Because it runs inside Core Image, the live preview and the recorded file get exactly
/// the same pixels. The Metal shaders are compiled at runtime, so the app builds without the Metal toolchain.
///
/// Telegram counterpart: the camera-switch transition in `CameraRoundVideoFilter`.
public enum StickerFlip {
    /// Renders the flip of two glass discs (`old` face up at progress 0, `new` face up at 1), with the soft
    /// shadow the lifted sheet casts on whatever is behind it.
    /// - Parameters:
    ///   - center, radius: the disc, in Core Image coordinates (y up).
    ///   - direction: unit vector (Core Image space, y up) the leading edge points to.
    static func apply(old: CIImage, new: CIImage, center: CGPoint, radius: CGFloat, progress: CGFloat, direction: CGPoint, extent: CGRect) -> CIImage? {
        let g = min(max(progress, 0.0), 1.0)
        let points = DualRoundVideoStickerFlipGeometry.profile(progress: g)
        let dirLength = max(0.0001, hypot(direction.x, direction.y))
        let dir = CGPoint(x: direction.x / dirLength, y: direction.y / dirLength)

        var floats: [Float] = []
        floats.reserveCapacity(points.count * 4)
        for p in points {
            floats += [Float(p.x), Float(p.z), Float(cos(p.angle)), Float(sin(p.angle))]
        }
        let profile = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        let disc = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2.0, height: radius * 2.0)
        let arguments: [String: Any] = [
            "profile": profile,
            "center": CIVector(x: center.x, y: center.y),
            "radius": radius,
            "direction": CIVector(x: dir.x, y: dir.y),
            "scale": DualRoundVideoStickerFlipGeometry.fitScale(progress: g),
            "progress": g,
            "disc": CIVector(cgRect: disc)
        ]
        let sheet: CIImage
        do {
            sheet = try StickerFlipProcessor.apply(withExtent: extent, inputs: [old, new], arguments: arguments)
        } catch {
            NSLog("[StickerFlip] render failed: \(error)")
            return nil
        }

        // The shadow: the sheet's own silhouette, darkened, blurred and dropped a little down-right — as soft as
        // the sheet is high off the picture plane, and faded out before the edge of the round frame so it is
        // never cut by it.
        let lift = sin(.pi * g)
        let strength = 0.3 * lift * lift
        guard strength > 0.002 else {
            return sheet
        }
        let blur = radius * (0.035 + 0.06 * lift)
        let shadow = sheet
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: strength)
            ])
            .clampedToExtent()
            .applyingGaussianBlur(sigma: blur)
            .transformed(by: CGAffineTransform(translationX: radius * 0.04 * lift, y: -radius * 0.07 * lift))
            .cropped(to: extent)
        let fade = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: center.x, y: center.y),
            "inputRadius0": radius * 0.86,
            "inputRadius1": radius * 1.0,
            "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
            "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: 0)
        ])?.outputImage?.cropped(to: extent)
        let fadedShadow = fade.map { mask in
            shadow.applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: extent),
                kCIInputMaskImageKey: mask
            ])
        } ?? shadow
        return sheet.composited(over: fadedShadow)
    }

    /// Compiles the shaders and pipelines off the main thread, so the first flip starts instantly.
    public static func warmUp(device: MTLDevice?) {
        guard let device else {
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? StickerFlipRenderer.renderer(for: device).pipeline(for: .bgra8Unorm)
            _ = DualRoundVideoStickerFlipGeometry.fitStrength
        }
    }
}

enum StickerFlipError: Error {
    case unavailable
}

// MARK: - Core Image processor

final class StickerFlipProcessor: CIImageProcessorKernel {
    override class var outputFormat: CIFormat {
        return .BGRA8
    }

    override class func formatForInput(at input: Int32) -> CIFormat {
        return .BGRA8
    }

    override class func roi(forInput input: Int32, arguments: [String: Any]?, outputRect: CGRect) -> CGRect {
        return (arguments?["disc"] as? CIVector)?.cgRectValue ?? outputRect
    }

    override class func process(with inputs: [CIImageProcessorInput]?, arguments: [String: Any]?, output: CIImageProcessorOutput) throws {
        guard let inputs, inputs.count == 2, let arguments,
              let commandBuffer = output.metalCommandBuffer, let target = output.metalTexture,
              let oldTexture = inputs[0].metalTexture, let newTexture = inputs[1].metalTexture,
              let profile = arguments["profile"] as? Data,
              let center = arguments["center"] as? CIVector,
              let direction = arguments["direction"] as? CIVector,
              let radius = (arguments["radius"] as? NSNumber)?.doubleValue,
              let scale = (arguments["scale"] as? NSNumber)?.doubleValue,
              let progress = (arguments["progress"] as? NSNumber)?.doubleValue else {
            throw StickerFlipError.unavailable
        }
        let renderer = try StickerFlipRenderer.renderer(for: commandBuffer.device)
        try renderer.encode(
            commandBuffer: commandBuffer,
            target: target,
            region: output.region,
            old: (oldTexture, inputs[0].region),
            new: (newTexture, inputs[1].region),
            profile: profile,
            center: CGPoint(x: center.x, y: center.y),
            radius: CGFloat(radius),
            direction: CGPoint(x: direction.x, y: direction.y),
            scale: CGFloat(scale),
            progress: CGFloat(progress)
        )
    }
}

// MARK: - Metal renderer

/// Layout must match `FlipUniforms` in the shader source (112 bytes).
private struct FlipUniforms {
    var centerNDC: SIMD2<Float>
    var radiusNDC: SIMD2<Float>
    var direction: SIMD2<Float>
    var oldUVCenter: SIMD2<Float>
    var oldUVRadius: SIMD2<Float>
    var newUVCenter: SIMD2<Float>
    var newUVRadius: SIMD2<Float>
    var padding: SIMD2<Float> = .zero
    var light: SIMD4<Float>
    var halfway: SIMD4<Float>
    var distance: Float
    var scale: Float
    var count: Float
    var edge: Float
}

final class StickerFlipRenderer {
    private static let lock = NSLock()
    private static var renderers: [ObjectIdentifier: StickerFlipRenderer] = [:]

    static func renderer(for device: MTLDevice) throws -> StickerFlipRenderer {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let renderer = self.renderers[ObjectIdentifier(device)] {
            return renderer
        }
        let renderer = try StickerFlipRenderer(device: device)
        self.renderers[ObjectIdentifier(device)] = renderer
        return renderer
    }

    private static let sampleCount = 4
    private static let depthFormat: MTLPixelFormat = .depth32Float
    /// Mesh: a disc in polar rings, so its rim is real geometry (antialiased by MSAA).
    private static let rings = 56
    private static let segments = 224

    private let device: MTLDevice
    private let library: MTLLibrary
    private let vertices: MTLBuffer
    private let indices: MTLBuffer
    private let indexCount: Int
    private let depthState: MTLDepthStencilState
    private let stateLock = NSLock()
    private var pipelineCache: [MTLPixelFormat: MTLRenderPipelineState] = [:]
    private var attachmentCache: [String: (color: MTLTexture, depth: MTLTexture)] = [:]

    private init(device: MTLDevice) throws {
        self.device = device
        self.library = try device.makeLibrary(source: StickerFlipShaders.source, options: nil)

        var disc: [SIMD2<Float>] = [SIMD2(0.0, 0.0)]
        for ring in 1 ... Self.rings {
            let r = Float(ring) / Float(Self.rings)
            for segment in 0 ..< Self.segments {
                let a = Float(segment) / Float(Self.segments) * 2.0 * .pi
                disc.append(SIMD2(r * cos(a), r * sin(a)))
            }
        }
        var triangles: [UInt16] = []
        func index(_ ring: Int, _ segment: Int) -> UInt16 {
            return UInt16(1 + (ring - 1) * Self.segments + (segment % Self.segments))
        }
        // Counter-clockwise in disc coordinates: at rest the old face is the front face.
        for segment in 0 ..< Self.segments {
            triangles += [0, index(1, segment), index(1, segment + 1)]
        }
        for ring in 1 ..< Self.rings {
            for segment in 0 ..< Self.segments {
                triangles += [index(ring, segment), index(ring + 1, segment), index(ring + 1, segment + 1)]
                triangles += [index(ring, segment), index(ring + 1, segment + 1), index(ring, segment + 1)]
            }
        }
        guard let vertices = device.makeBuffer(bytes: disc, length: disc.count * MemoryLayout<SIMD2<Float>>.stride, options: .storageModeShared),
              let indices = device.makeBuffer(bytes: triangles, length: triangles.count * MemoryLayout<UInt16>.stride, options: .storageModeShared) else {
            throw StickerFlipError.unavailable
        }
        self.vertices = vertices
        self.indices = indices
        self.indexCount = triangles.count

        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .less
        depth.isDepthWriteEnabled = true
        guard let depthState = device.makeDepthStencilState(descriptor: depth) else {
            throw StickerFlipError.unavailable
        }
        self.depthState = depthState
    }

    func pipeline(for format: MTLPixelFormat) throws -> MTLRenderPipelineState {
        self.stateLock.lock()
        defer { self.stateLock.unlock() }
        if let cached = self.pipelineCache[format] {
            return cached
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = self.library.makeFunction(name: "sheetVertex")
        descriptor.fragmentFunction = self.library.makeFunction(name: "sheetFragment")
        descriptor.rasterSampleCount = Self.sampleCount
        descriptor.depthAttachmentPixelFormat = Self.depthFormat
        let color = descriptor.colorAttachments[0]!
        color.pixelFormat = format
        color.isBlendingEnabled = true
        color.rgbBlendOperation = .add
        color.alphaBlendOperation = .add
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        let pipeline = try self.device.makeRenderPipelineState(descriptor: descriptor)
        self.pipelineCache[format] = pipeline
        return pipeline
    }

    /// Multisampled color + depth attachments (memoryless on devices: they never leave tile memory).
    private func attachments(width: Int, height: Int, format: MTLPixelFormat) throws -> (color: MTLTexture, depth: MTLTexture) {
        self.stateLock.lock()
        defer { self.stateLock.unlock() }
        let key = "\(width)x\(height)x\(format.rawValue)"
        if let cached = self.attachmentCache[key] {
            return cached
        }
        #if targetEnvironment(simulator)
        let storage: MTLStorageMode = .private
        #else
        let storage: MTLStorageMode = .memoryless
        #endif
        func make(_ pixelFormat: MTLPixelFormat) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: width, height: height, mipmapped: false)
            descriptor.textureType = .type2DMultisample
            descriptor.sampleCount = Self.sampleCount
            descriptor.usage = .renderTarget
            descriptor.storageMode = storage
            return self.device.makeTexture(descriptor: descriptor)
        }
        guard let color = make(format), let depth = make(Self.depthFormat) else {
            throw StickerFlipError.unavailable
        }
        if self.attachmentCache.count > 4 {
            self.attachmentCache.removeAll()
        }
        self.attachmentCache[key] = (color, depth)
        return (color, depth)
    }

    func encode(
        commandBuffer: MTLCommandBuffer,
        target: MTLTexture,
        region: CGRect,
        old: (texture: MTLTexture, region: CGRect),
        new: (texture: MTLTexture, region: CGRect),
        profile: Data,
        center: CGPoint,
        radius: CGFloat,
        direction: CGPoint,
        scale: CGFloat,
        progress: CGFloat
    ) throws {
        let pipeline = try self.pipeline(for: target.pixelFormat)
        let attachments = try self.attachments(width: target.width, height: target.height, format: target.pixelFormat)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = attachments.color
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = attachments.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1.0
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw StickerFlipError.unavailable
        }
        encoder.label = "StickerFlip"

        // Core Image space is y-up; Metal textures here are top-down (row 0 = the region's maxY), NDC is y-up.
        func uv(_ point: CGPoint, in rect: CGRect) -> SIMD2<Float> {
            return SIMD2(Float((point.x - rect.minX) / rect.width), Float(1.0 - (point.y - rect.minY) / rect.height))
        }
        let dir = SIMD2<Float>(Float(direction.x), Float(direction.y))
        let across = SIMD2<Float>(-dir.y, dir.x)
        // Light from the top left, in front of the screen — expressed in the sheet's frame (along, across, up).
        let lightScreen = simd_normalize(SIMD3<Float>(-0.45, 0.55, 0.75))
        let light = SIMD3<Float>(simd_dot(SIMD2(lightScreen.x, lightScreen.y), dir), simd_dot(SIMD2(lightScreen.x, lightScreen.y), across), lightScreen.z)
        let halfway = simd_normalize(light + SIMD3<Float>(0.0, 0.0, 1.0))
        let count = profile.count / MemoryLayout<SIMD4<Float>>.stride
        var uniforms = FlipUniforms(
            centerNDC: SIMD2(Float((center.x - region.minX) / region.width * 2.0 - 1.0), Float((center.y - region.minY) / region.height * 2.0 - 1.0)),
            radiusNDC: SIMD2(Float(radius / region.width * 2.0), Float(radius / region.height * 2.0)),
            direction: dir,
            oldUVCenter: uv(center, in: old.region),
            oldUVRadius: SIMD2(Float(radius / old.region.width), Float(-radius / old.region.height)),
            newUVCenter: uv(center, in: new.region),
            newUVRadius: SIMD2(Float(radius / new.region.width), Float(-radius / new.region.height)),
            light: SIMD4(light, 0.0),
            halfway: SIMD4(halfway, 0.0),
            distance: Float(DualRoundVideoStickerFlipGeometry.distance),
            scale: Float(scale),
            count: Float(count),
            edge: 1.0 + Float(1.2 / max(radius * scale, 1.0))
        )

        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.none)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(self.depthState)
        encoder.setVertexBuffer(self.vertices, offset: 0, index: 0)
        profile.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                encoder.setVertexBytes(base, length: bytes.count, index: 1)
            }
        }
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<FlipUniforms>.stride, index: 2)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FlipUniforms>.stride, index: 0)
        encoder.setFragmentTexture(old.texture, index: 0)
        encoder.setFragmentTexture(new.texture, index: 1)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: self.indexCount, indexType: .uint16, indexBuffer: self.indices, indexBufferOffset: 0)
        encoder.endEncoding()
    }
}

// MARK: - Shaders

enum StickerFlipShaders {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

struct FlipUniforms {
    float2 centerNDC;
    float2 radiusNDC;
    float2 direction;
    float2 oldUVCenter;
    float2 oldUVRadius;
    float2 newUVCenter;
    float2 newUVRadius;
    float2 padding;
    float4 light;
    float4 halfway;
    float distance;
    float scale;
    float count;
    float edge;
};

struct SheetOut {
    float4 position [[position]];
    float2 disc;
    float3 normal;
};

// `DualRoundVideoStickerFlipGeometry.sheetPoint` and `.project` are the CPU port of `sheetPoint` and `sheetVertex`
// (the chat cuts the message to it): change them together.
// The sheet's cross-section at s (-1 … 1 along the flip direction): (x, height, cos, sin) of its surface.
// Beyond the rim (the antialiasing margin) it continues along the end tangent.
static float4 sheetPoint(float s, constant FlipUniforms &u, const device float4 *profile) {
    float cs = clamp(s, -1.0f, 1.0f);
    float fi = (cs + 1.0f) * 0.5f * (u.count - 1.0f);
    int i0 = min(int(fi), int(u.count) - 2);
    float w = fi - float(i0);
    float4 p = mix(profile[i0], profile[i0 + 1], w);
    float over = s - cs;
    p.x += over * p.z;
    p.y += over * p.w;
    return p;
}

vertex SheetOut sheetVertex(uint vid [[vertex_id]],
                            const device float2 *disc [[buffer(0)]],
                            const device float4 *profile [[buffer(1)]],
                            constant FlipUniforms &u [[buffer(2)]]) {
    float2 d = disc[vid] * u.edge;
    float4 p = sheetPoint(d.x, u, profile);
    float f = u.distance / (u.distance - p.y);
    float2 across = float2(-u.direction.y, u.direction.x);
    float2 screen = (u.direction * p.x + across * d.y) * (f * u.scale);
    SheetOut out;
    // Nearer (higher) points win the depth test.
    out.position = float4(u.centerNDC + screen * u.radiusNDC, 0.5f - 0.15f * p.y, 1.0f);
    out.disc = d;
    out.normal = float3(-p.w, 0.0f, p.z);
    return out;
}

fragment float4 sheetFragment(SheetOut in [[stage_in]],
                              bool front [[front_facing]],
                              texture2d<float> oldFace [[texture(0)]],
                              texture2d<float> newFace [[texture(1)]],
                              constant FlipUniforms &u [[buffer(0)]]) {
    constexpr sampler faceSampler(filter::linear, address::clamp_to_zero);
    float2 across = float2(-u.direction.y, u.direction.x);
    float4 color;
    if (front) {
        float2 offset = u.direction * in.disc.x + across * in.disc.y;
        color = oldFace.sample(faceSampler, u.oldUVCenter + offset * u.oldUVRadius);
    } else {
        // The back is mirrored along the flip direction, so it reads the right way round once turned over.
        float2 offset = u.direction * (-in.disc.x) + across * in.disc.y;
        color = newFace.sample(faceSampler, u.newUVCenter + offset * u.newUVRadius);
    }
    float3 normal = normalize(in.normal) * (front ? 1.0f : -1.0f);
    // Lambert, normalised so a flat sheet keeps its exact colours (no pop when the flip starts or ends).
    float diffuse = max(dot(normal, u.light.xyz), 0.0f);
    float shade = (0.45f + 0.55f * diffuse) / (0.45f + 0.55f * u.light.z);
    // Turned away from the viewer the sheet catches less light: the fold reads as a curl, not a cut.
    float facing = clamp(normal.z, 0.0f, 1.0f);
    shade *= mix(0.72f, 1.0f, smoothstep(0.0f, 0.55f, facing));
    // Gloss sweeping over the bending part (none on a flat sheet).
    float tilt = smoothstep(0.02f, 0.3f, 1.0f - facing);
    float specular = pow(max(dot(normal, u.halfway.xyz), 0.0f), 28.0f) * tilt * 0.45f;
    color.rgb = color.rgb * shade + specular * color.a;
    return color;
}
"""#
}
