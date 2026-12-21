import UIKit
import Metal

/// The trimmed ends of the preview's strip turn to dust as a handle cuts across them — Telegram's "Thanos" dust:
/// every grain of the strip breaks off a moment after the end of the kept block (rounded, as the strip's ends are)
/// passes over it, so the dust has exactly the shape of what goes, and blows away, up and outwards with a little
/// swirl, shrinking and fading. Moved back, the block takes in again what hasn't broken off yet; cut again, it
/// gives off new dust while the old flies on. The grains are drawn by a small Metal shader, compiled at runtime as
/// the delete's dust is.
@available(iOS 17.0, *)
final class TrimDustView: UIView {
    override class var layerClass: AnyClass {
        return CAMetalLayer.self
    }

    /// Layout must match `TrimUniforms` in the shader (48 bytes).
    private struct Uniforms {
        var viewSize: SIMD2<Float>
        var rectOrigin: SIMD2<Float>
        var rectSize: SIMD2<Float>
        var grid: SIMD2<UInt32>
        var time: Float
        var cell: Float
        var lifetime: Float
        var generations: UInt32
    }

    private static let grain: CGFloat = 1.5
    /// How long a grain flies (each a little more or less), after breaking off within ~0.09 s.
    private static let lifetime: Float = 0.85
    private static let settled: Float = lifetime * 1.3 + 0.1
    /// Cuts remembered per column and end, so jiggling a handle never makes flying dust vanish.
    private static let generations = 3
    private static let never: Float = -1.0e7

    private let resources: Resources
    private var texture: MTLTexture?
    private var rect: CGRect = .zero
    private var columns = 0
    private var rows = 0
    /// Per end of the kept block (start, end) and column, newest first: when that end passed over the column
    /// going in (seconds since `epoch`; `never` for none), and when it came back out (-1 while it hasn't).
    private var cuts: [SIMD2<Float>] = [] {
        didSet {
            self.cutsBuffer = nil
        }
    }
    /// The cuts as the GPU reads them: made again only when they change (a new one each time, never written into while
    /// a frame may still be reading it), not on every frame.
    private var cutsBuffer: MTLBuffer?
    private let epoch = CACurrentMediaTime()
    private var link: CADisplayLink?
    private let renderQueue = DispatchQueue(label: "trim-dust.render", qos: .userInteractive)
    private let renderLock = NSLock()
    private var renderInFlight = false

    private var metalLayer: CAMetalLayer {
        return self.layer as! CAMetalLayer
    }

    /// nil without Metal (the ends then just go).
    static func make() -> TrimDustView? {
        return self.resources().map { TrimDustView(resources: $0) }
    }

    private init(resources: Resources) {
        self.resources = resources
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        self.backgroundColor = .clear
        self.metalLayer.device = resources.device
        self.metalLayer.pixelFormat = .bgra8Unorm
        self.metalLayer.isOpaque = false
        self.metalLayer.framebufferOnly = true
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.link?.invalidate()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = self.traitCollection.displayScale
        self.metalLayer.contentsScale = scale
        self.metalLayer.drawableSize = CGSize(width: self.bounds.width * scale, height: self.bounds.height * scale)
    }

    // MARK: Cutting

    /// The strip's picture (premultiplied, its rounded ends clear), lying at `rect` in this view; what lies
    /// outside `kept` (x) is gone already. Dust still flying flies on (unless the strip moved).
    func setPicture(_ image: CGImage, rect: CGRect, kept: ClosedRange<CGFloat>) {
        guard let texture = Self.makeTexture(image, device: self.resources.device) else {
            return
        }
        self.texture = texture
        let columns = max(1, Int((rect.width / Self.grain).rounded()))
        let rows = max(1, Int((rect.height / Self.grain).rounded()))
        guard rect != self.rect || columns != self.columns || rows != self.rows || self.cuts.isEmpty else {
            return
        }
        self.rect = rect
        self.columns = columns
        self.rows = rows
        self.cuts = Array(repeating: SIMD2(Self.never, -1.0), count: 2 * columns * Self.generations)
        _ = self.update(kept, now: -1000.0)
    }

    /// The part of the strip kept now (x in this view): what the ends have just passed over breaks off, the
    /// start's dust blowing left, the end's right.
    func setKept(_ kept: ClosedRange<CGFloat>) {
        guard self.texture != nil, self.update(kept, now: Float(CACurrentMediaTime() - self.epoch)), self.link == nil else {
            return
        }
        let link = CADisplayLink(target: TrimDustTarget(self), selector: #selector(TrimDustTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Notes which columns each end has just passed over, going in or coming back; true if any was cut.
    private func update(_ kept: ClosedRange<CGFloat>, now: Float) -> Bool {
        let generations = Self.generations
        var isCutting = false
        for end in 0 ..< 2 {
            for column in 0 ..< self.columns {
                let x = self.rect.minX + (CGFloat(column) + 0.5) * self.rect.width / CGFloat(self.columns)
                let isOut = end == 0 ? x < kept.lowerBound : x > kept.upperBound
                let index = (end * self.columns + column) * generations
                let isCut = self.cuts[index].x > Self.never && self.cuts[index].y < 0.0
                if isOut, !isCut {
                    // The older cuts' dust flies on.
                    for older in stride(from: generations - 1, to: 0, by: -1) {
                        self.cuts[index + older] = self.cuts[index + older - 1]
                    }
                    self.cuts[index] = SIMD2(now, -1.0)
                    isCutting = true
                } else if !isOut, isCut {
                    self.cuts[index].y = now
                }
            }
        }
        return isCutting
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let now = Float(link.targetTimestamp - self.epoch)
        let isFlying = self.cuts.contains { $0.x > Self.never && now - $0.x < Self.settled }
        self.render(time: now)
        if !isFlying {
            // (That frame drew nothing: all of it has gone.)
            link.invalidate()
            self.link = nil
        }
    }

    // MARK: Drawing

    private func render(time: Float) {
        guard let texture = self.texture, self.bounds.width > 0.0 else {
            return
        }
        self.renderLock.lock()
        let isBusy = self.renderInFlight
        self.renderInFlight = true
        self.renderLock.unlock()
        guard !isBusy else {
            return
        }
        var uniforms = Uniforms(
            viewSize: SIMD2(Float(self.bounds.width), Float(self.bounds.height)),
            rectOrigin: SIMD2(Float(self.rect.minX), Float(self.rect.minY)),
            rectSize: SIMD2(Float(self.rect.width), Float(self.rect.height)),
            grid: SIMD2(UInt32(self.columns), UInt32(self.rows)),
            time: time,
            cell: Float(self.rect.width / CGFloat(self.columns)),
            lifetime: Self.lifetime,
            generations: UInt32(Self.generations)
        )
        if self.cutsBuffer == nil {
            let cuts = self.cuts.isEmpty ? [SIMD2<Float>(Self.never, -1.0)] : self.cuts
            self.cutsBuffer = self.resources.device.makeBuffer(bytes: cuts, length: MemoryLayout<SIMD2<Float>>.stride * cuts.count, options: .storageModeShared)
        }
        let cutsBuffer = self.cutsBuffer
        // Every grain, once for each end and remembered cut.
        let count = self.columns * self.rows * 2 * Self.generations
        let layer = self.metalLayer
        let resources = self.resources
        self.renderQueue.async { [weak self] in
            if let drawable = layer.nextDrawable(), let commands = resources.queue.makeCommandBuffer(), let cutsBuffer {
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = drawable.texture
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
                pass.colorAttachments[0].storeAction = .store
                if let encoder = commands.makeRenderCommandEncoder(descriptor: pass) {
                    encoder.setRenderPipelineState(resources.pipeline)
                    encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
                    encoder.setVertexBuffer(cutsBuffer, offset: 0, index: 1)
                    encoder.setVertexTexture(texture, index: 0)
                    encoder.setFragmentTexture(texture, index: 0)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: count)
                    encoder.endEncoding()
                    commands.present(drawable)
                }
                commands.commit()
            }
            guard let self else {
                return
            }
            self.renderLock.lock()
            self.renderInFlight = false
            self.renderLock.unlock()
        }
    }

    private static func makeTexture(_ image: CGImage, device: MTLDevice) -> MTLTexture? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let bytes = context.data else {
            return nil
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        let texture = device.makeTexture(descriptor: descriptor)
        texture?.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: context.bytesPerRow)
        return texture
    }

    // MARK: Metal

    private struct Resources {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipeline: MTLRenderPipelineState
    }

    private static let resourcesLock = NSLock()
    private static var cachedResources: Resources?

    private static func resources() -> Resources? {
        self.resourcesLock.lock()
        defer { self.resourcesLock.unlock() }
        if let cachedResources {
            return cachedResources
        }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            return nil
        }
        do {
            let library = try device.makeLibrary(source: Self.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "trimVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "trimFragment")
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = .bgra8Unorm
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            let resources = Resources(device: device, queue: queue, pipeline: try device.makeRenderPipelineState(descriptor: descriptor))
            self.cachedResources = resources
            return resources
        } catch {
            NSLog("[TrimDust] shader/pipeline error: \(error)")
            return nil
        }
    }

    /// Builds the pipeline off the main thread, so the first cut is instant.
    static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            _ = self.resources()
        }
    }

    static let source = #"""
#include <metal_stdlib>
using namespace metal;

struct TrimUniforms {
    float2 viewSize;     // points
    float2 rectOrigin;   // points, top-left of the strip
    float2 rectSize;     // points
    uint2 grid;          // columns, rows
    float time;          // seconds
    float cell;          // points, grain size
    float lifetime;      // seconds a grain flies (about)
    uint generations;    // cuts remembered per column and end
};

struct TrimOut {
    float4 position [[position]];
    float2 uv;
    float2 local;
    float alpha;
    float roundness;
};

constant float2 corners[6] = {
    float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
    float2(1.0, 0.0), float2(0.0, 1.0), float2(1.0, 1.0)
};

static inline uint trimHash(uint x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x;
}

static inline float trimRandom(uint grain, uint salt) {
    return float(trimHash(grain * 0x9e3779b9u + salt) >> 8) * (1.0 / 16777216.0);
}

static inline float4 toClip(float2 p, constant TrimUniforms &u) {
    return float4(p.x / u.viewSize.x * 2.0 - 1.0, 1.0 - p.y / u.viewSize.y * 2.0, 0.0, 1.0);
}

vertex TrimOut trimVertex(uint vid [[vertex_id]],
                          uint iid [[instance_id]],
                          constant TrimUniforms &u [[buffer(0)]],
                          device const float2 *cuts [[buffer(1)]],
                          texture2d<float> picture [[texture(0)]]) {
    constexpr sampler nearestSampler(filter::nearest, address::clamp_to_edge);
    uint grains = u.grid.x * u.grid.y;
    uint grain = iid % grains;
    uint slot = iid / grains;
    uint end = slot / u.generations;       // 0: the start's end of the block, 1: the end's
    uint generation = slot % u.generations;
    float2 grid = float2(u.grid);
    float2 cell = float2(float(grain % u.grid.x), float(grain / u.grid.x));
    float2 corner = corners[vid];

    TrimOut out;
    out.uv = (cell + corner) / grid;
    out.local = corner * 2.0 - 1.0;
    out.alpha = 0.0;
    out.roundness = 0.0;
    out.position = float4(0.0, 0.0, 0.0, 1.0); // degenerate unless it is drawn

    // The block's end is rounded: at this grain's height it lies further in, and the grain goes when it passes.
    float2 p0 = u.rectOrigin + (cell + 0.5) / grid * u.rectSize;
    float radius = u.rectSize.y * 0.5;
    float dy = p0.y - (u.rectOrigin.y + radius);
    float inset = radius - sqrt(max(radius * radius - dy * dy, 0.0));
    float along = p0.x + (end == 0 ? -inset : inset);
    uint column = uint(clamp(floor((along - u.rectOrigin.x) / u.cell), 0.0, grid.x - 1.0));
    float2 cut = cuts[(end * u.grid.x + column) * u.generations + generation];
    if (cut.x < -1.0e6) {
        return out;
    }
    uint seed = grain * 2654435761u ^ as_type<uint>(cut.x);
    float r1 = trimRandom(seed, 1u);
    float r2 = trimRandom(seed, 2u);
    float r3 = trimRandom(seed, 3u);
    float r4 = trimRandom(seed, 4u);
    float r5 = trimRandom(seed, 5u);
    float r6 = trimRandom(seed, 6u);
    // It breaks off a moment after it is cut, grain by grain (fine sand, not chunks)…
    float breakTime = cut.x + 0.012 + 0.08 * r1;
    // …unless the block took it back in first.
    if ((cut.y >= 0.0 && breakTime > cut.y) || picture.sample(nearestSampler, (cell + 0.5) / grid, level(0.0)).a < 0.01) {
        return out;
    }
    float age = u.time - breakTime;
    if (age < 0.0) {
        // Still whole: its tile of the picture, in place.
        out.position = toClip(u.rectOrigin + (cell + corner) / grid * u.rectSize, u);
        out.alpha = 1.0;
        return out;
    }
    float life = u.lifetime * (0.7 + 0.6 * r2);
    float e = age / life;
    if (e >= 1.0) {
        return out;
    }
    float side = end == 0 ? -1.0 : 1.0;
    // Blown away: up and outwards, faster and faster, with a little swirl.
    float2 velocity = float2(side * (4.0 + 30.0 * r3), -(12.0 + 40.0 * r4));
    float2 lift = float2(side * (24.0 + 46.0 * r5), -(40.0 + 70.0 * r6));
    float2 swirl = float2(sin(age * 7.0 + r5 * 6.283), cos(age * 5.0 + r6 * 6.283)) * 6.0 * e;
    float2 p = p0 + velocity * age + 0.5 * lift * age * age + swirl;
    float size = u.cell * mix(1.05, 0.35, e) * (r1 > 0.93 ? 1.6 : 1.0);
    out.position = toClip(p + out.local * size * 0.5, u);
    out.alpha = 1.0 - smoothstep(0.4, 1.0, e);
    out.roundness = smoothstep(0.0, 0.12, e);
    return out;
}

fragment float4 trimFragment(TrimOut in [[stage_in]],
                             texture2d<float> picture [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    // Whole tiles are squares that tile the picture seamlessly; flying grains are round.
    float disc = 1.0 - smoothstep(0.55, 1.0, length(in.local));
    float shape = mix(1.0, disc, in.roundness);
    return picture.sample(s, in.uv) * (shape * in.alpha); // premultiplied
}
"""#
}

@available(iOS 17.0, *)
private final class TrimDustTarget {
    weak var view: TrimDustView?

    init(_ view: TrimDustView) {
        self.view = view
    }

    @objc func tick(_ link: CADisplayLink) {
        if let view = self.view {
            view.tick(link)
        } else {
            link.invalidate()
        }
    }
}
