import Metal
import UIKit

/// The circle pours out of the chat's button the way a window comes out of the Dock on a Mac (the genie) — and, like
/// the dust a delete sucks into the trash, it swirls: the picture is turned about its middle, the more the deeper it
/// is in the funnel. Coming out, it rises up the curved funnel unwinding, lands with its momentum (a hair past its
/// place, the turn a hair past straight, both springing back) as the funnel straightens into the circle. Going
/// back (`absorbing`), it first draws a breath (rises a hair), then the funnel bends to the button and the circle is
/// sucked down it, faster and faster, winding up as it goes. Drawn with Metal — a mesh over the live preview's frame
/// — while the preview itself waits unseen; it takes over exactly where the last frame left off.
@available(iOS 17.0, *)
final class GenieRevealView: UIView {
    override class var layerClass: AnyClass {
        return CAMetalLayer.self
    }

    /// Layout must match `GenieUniforms` in the shader (56 bytes).
    private struct Uniforms {
        var viewSize: SIMD2<Float>
        var canvasOrigin: SIMD2<Float>
        var canvasSize: SIMD2<Float>
        var mouth: SIMD2<Float>
        var mouthWidth: Float
        var slide: Float
        var curve: Float
        var rows: Float
        var twist: Float
        var squash: Float
    }

    private static let rows = 120

    private let resources: Resources
    private var absorbing: Bool
    private var duration: Double
    /// Where it was when a reveal was turned back (its shape then, less the circle's at rest): the way back starts
    /// from there and grows into the usual one.
    private var turnedFrom: (slide: Float, curve: Float, twist: Float)?
    /// As drawn last.
    private var shown: (slide: Float, curve: Float, twist: Float) = (0.0, 1.0, 0.0)
    /// How fast it was coming out then (slides per second), and still was as it turned back: it carries on a moment.
    private var shownSpeed: Float = 0.0
    private var turnedSpeed: Float = 0.0
    /// Turned back: its first frame back is a frame along already (not the last one again, standing still).
    private var startsMoving = false
    /// Once its first frame is drawn: what it stands in for can go from that frame on (gone before, the circle would
    /// be missing for a frame).
    var onFirstFrame: (() -> Void)?
    /// Where the button it goes into is on screen now, every frame (a slide to cancel leaves it under the finger, on
    /// its way back): the funnel follows it. Otherwise the mouth it was made with.
    var mouthFollows: (() -> CGRect?)?
    private let canvas: CGRect
    private let mouth: CGRect
    private let renderCanvas: (MTLTexture, MTLCommandBuffer, CFTimeInterval) -> Void
    private var texture: MTLTexture?
    private var link: CADisplayLink?
    private var start: CFTimeInterval?
    private var completion: (() -> Void)?
    /// Coming out: once the circle is all but in place (it still settles for a moment).
    var onLanded: (() -> Void)?

    private var metalLayer: CAMetalLayer {
        return self.layer as! CAMetalLayer
    }

    /// `canvas`: where the preview lies, and `mouth`: the button, in the view this one will cover; `absorbing`: back
    /// into the button. nil while the shader isn't ready yet (`warmUp`), or without Metal.
    static func make(canvas: CGRect, mouth: CGRect, absorbing: Bool = false, renderCanvas: @escaping (_ texture: MTLTexture, _ commandBuffer: MTLCommandBuffer, _ time: CFTimeInterval) -> Void) -> GenieRevealView? {
        guard mouth.midY > canvas.maxY, let resources = self.readyResources() else {
            return nil
        }
        return GenieRevealView(resources: resources, canvas: canvas, mouth: mouth, absorbing: absorbing, renderCanvas: renderCanvas)
    }

    private init(resources: Resources, canvas: CGRect, mouth: CGRect, absorbing: Bool, renderCanvas: @escaping (MTLTexture, MTLCommandBuffer, CFTimeInterval) -> Void) {
        self.resources = resources
        self.absorbing = absorbing
        self.duration = absorbing ? Self.absorbDuration : Self.revealDuration
        self.canvas = canvas
        self.mouth = mouth
        self.renderCanvas = renderCanvas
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
        self.metalLayer.drawableSize = CGSize(width: (self.bounds.width * scale).rounded(), height: (self.bounds.height * scale).rounded())
    }

    /// Once it is in place over the view: `completion` comes when the circle is where the preview is.
    func run(completion: @escaping () -> Void) {
        self.completion = completion
        let scale = self.traitCollection.displayScale
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: max(1, Int((self.canvas.width * scale).rounded())), height: max(1, Int((self.canvas.height * scale).rounded())), mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        self.texture = self.resources.device.makeTexture(descriptor: descriptor)
        let link = CADisplayLink(target: GenieTarget(self), selector: #selector(GenieTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Let go before it was all out: back into the button from where it has got to — not from the circle in place —
    /// in as much less time as it has less far to go. Returns that time (nil: it isn't coming out).
    func turnBack(completion: @escaping () -> Void) -> Double? {
        guard !self.absorbing, self.link != nil else {
            return nil
        }
        self.absorbing = true
        self.turnedFrom = self.shown
        self.turnedSpeed = max(self.shownSpeed, 0.0)
        self.duration = Self.absorbDuration * Double(0.45 + 0.55 * min(max(self.shown.slide, 0.0), 1.0))
        self.start = nil
        self.startsMoving = true
        self.completion = completion
        return self.duration
    }

    /// Coming out, then turned back on its way (it takes the circle back into the button itself).
    var isTurningBack: Bool {
        return self.turnedFrom != nil && self.link != nil
    }

    /// Straight to the end: the circle in place.
    func finish() {
        self.link?.invalidate()
        self.link = nil
        let completion = self.completion
        self.completion = nil
        completion?()
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let time = link.targetTimestamp
        let start = self.start ?? (self.startsMoving ? time - (link.targetTimestamp - link.timestamp) : time)
        self.startsMoving = false
        self.start = start
        let progress = min(max((time - start) / self.duration, 0.0), 1.0)
        self.draw(Float(progress), at: time)
        if let first = self.onFirstFrame {
            self.onFirstFrame = nil
            first()
        }
        if !self.absorbing, progress >= 0.78, let landed = self.onLanded {
            self.onLanded = nil
            landed()
        }
        if progress >= 1.0 {
            self.finish()
        }
    }

    private func draw(_ progress: Float, at time: CFTimeInterval) {
        guard let texture = self.texture, self.metalLayer.drawableSize.width > 0.0, let commandBuffer = self.resources.queue.makeCommandBuffer(), let drawable = self.metalLayer.nextDrawable() else {
            return
        }
        self.renderCanvas(texture, commandBuffer, time)
        let slide: Float
        let curve: Float
        let twist: Float
        var squash: Float = 0.0
        if self.absorbing {
            // A breath in first: it rises a hair as the funnel starts to bend…
            let bend = min(progress / 0.42, 1.0)
            let straighten = Self.smoothstep(1.0 - bend * bend * (3.0 - 2.0 * bend))
            let breath = 0.015 * sin(Float.pi * min(progress / 0.24, 1.0))
            // …then down the funnel, faster and faster (gently: no rush at the very end), winding up as it goes.
            let fall = min(max((progress - 0.1) / 0.9, 0.0), 1.0)
            var path = (slide: 1.0 - pow(fall, 2.2) + breath, curve: 1.0 - straighten, twist: 1.0 * fall * fall)
            // Turned back on its way out: from where it was, carrying on a moment with the speed it had and then down
            // the funnel, bending into the button as it goes — not first on out along the usual way back (that took a
            // circle let go a third of the way out nearly all the way out before it turned).
            if let from = self.turnedFrom {
                let p = progress
                let carry = self.turnedSpeed * Float(self.duration) * p * (1.0 - p) * (1.0 - p)
                path.slide = from.slide * (1.0 - pow(p, 2.2)) + carry
                path.curve = from.curve + (1.0 - from.curve) * Self.smoothstep(p / 0.42)
                path.twist = from.twist * (1.0 - Self.smoothstep(p / 0.45)) + fall * fall
            }
            slide = path.slide
            curve = path.curve
            twist = path.twist
        } else {
            let shape = Self.revealShape(progress)
            slide = shape.slide
            self.shownSpeed = shape.speed
            curve = shape.curve
            twist = shape.twist
            squash = shape.squash
        }
        self.shown = (slide, curve, twist)
        let mouth = self.mouthFollows?() ?? self.mouth
        var uniforms = Uniforms(
            viewSize: SIMD2(Float(self.bounds.width), Float(self.bounds.height)),
            canvasOrigin: SIMD2(Float(self.canvas.minX), Float(self.canvas.minY)),
            canvasSize: SIMD2(Float(self.canvas.width), Float(self.canvas.height)),
            mouth: SIMD2(Float(mouth.midX), Float(mouth.midY)),
            mouthWidth: Float(mouth.width * 0.4),
            slide: slide,
            curve: curve,
            rows: Float(Self.rows),
            twist: twist,
            squash: squash
        )
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        pass.colorAttachments[0].storeAction = .store
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
            encoder.setRenderPipelineState(self.resources.pipeline)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: Self.rows * 6)
            encoder.endEncoding()
        }
        commandBuffer.present(drawable, atTime: time)
        commandBuffer.commit()
    }

    /// Out of the button, back into it (the camera screen keeps its button in step with these).
    static let revealDuration = 0.5
    static let absorbDuration = 0.32

    /// Coming out, `progress` of the way: how far its top is out (1: in its place), how bent the funnel still is, the
    /// picture's swirl and its give, and how fast its top is coming out (slides per second).
    ///
    /// All of it physics, as a soft thing with some weight moves — and as striking as its way back in. Its top comes out
    /// of the button and up the funnel on a spring — quick out of the button, then coasting, slowing down over most of
    /// the way, the last of it gently (never braking hard), a hair past its place and back, settled well before the end.
    /// Its bottom follows a beat behind on a softer spring: the funnel straightens into the circle of itself, not on a
    /// clock. It comes out wound up like the dust of a delete (more than it goes back in) and unwinds as the funnel
    /// straightens — not as soon as its top is out — a hair past straight and back. Slowing down as it lands, it gives a
    /// little with the deceleration — a touch wider and lower — and comes back.
    ///
    /// The top's spring alone would carry it 5 pt past its place on a phone and still be 5 pt out when the reveal ends,
    /// where the preview takes over at its place: the picture stood too high and then dropped. So once its top is in its
    /// place, how far past it is fades out within `settleFraction` of the reveal, and its way out stays the spring's.
    static func revealShape(_ progress: Float) -> (slide: Float, curve: Float, twist: Float, squash: Float, speed: Float) {
        let seconds = Double(progress) * Self.revealDuration
        let top = Self.spring(seconds, response: Self.topResponse, damping: Self.topDamping)
        let bottom = Self.spring(seconds - 0.04, response: 0.56, damping: 0.9)
        let settleSeconds = Self.revealDuration * Self.settleFraction
        let past = Float((seconds - Self.topArrival) / settleSeconds)
        let keep: Float = past > 0.0 ? 1.0 - Self.smoothstep(past) : 1.0
        let keepSpeed: Float = past > 0.0 && past < 1.0 ? -6.0 * past * (1.0 - past) / Float(settleSeconds) : 0.0
        let topValue = 1.0 + (top.value - 1.0) * keep
        let topSpeed = top.velocity * keep + (top.value - 1.0) * keepSpeed
        // (The last hair of both, exactly: the preview takes over on the very next frame.)
        let rest = Self.smoothstep((progress - 0.92) / 0.08)
        let slide = topValue + (1.0 - topValue) * rest
        let curve = (1.0 - bottom.value) * (1.0 - rest)
        let squash = min(max(-top.acceleration * 0.1, -0.03), 0.03) * min(max(bottom.value, 0.0), 1.0) * (1.0 - rest)
        return (slide, curve, -1.15 * curve, squash, topSpeed * (1.0 - rest))
    }

    private static let topResponse = 0.46
    private static let topDamping = 0.84
    private static let settleFraction = 0.12

    /// When the top's spring first reaches its place (1), in seconds: where `cos + ζω/ω_d · sin` first crosses zero.
    private static let topArrival: Double = {
        let omega = 2.0 * Double.pi / GenieRevealView.topResponse
        let damped = omega * (1.0 - GenieRevealView.topDamping * GenieRevealView.topDamping).squareRoot()
        return (Double.pi - atan(damped / (GenieRevealView.topDamping * omega))) / damped
    }()

    /// A damped spring from 0 to 1 (`response`: its undamped period; `damping` under 1: a hair past and back): where
    /// it is at `t`, and how hard it is being sped up or slowed down then (in its own ω², 1 at the start).
    private static func spring(_ t: Double, response: Double, damping: Double) -> (value: Float, velocity: Float, acceleration: Float) {
        guard t > 0.0 else {
            return (0.0, 0.0, 0.0)
        }
        let omega = 2.0 * Double.pi / response
        let damped = omega * (1.0 - damping * damping).squareRoot()
        let decay = exp(-damping * omega * t)
        let value = 1.0 - decay * (cos(damped * t) + damping * omega / damped * sin(damped * t))
        let velocity = decay * omega * omega / damped * sin(damped * t)
        let acceleration = -(value - 1.0) - 2.0 * damping * velocity / omega
        return (Float(value), Float(velocity), Float(acceleration))
    }

    private static func smoothstep(_ x: Float) -> Float {
        let x = min(max(x, 0.0), 1.0)
        return x * x * (3.0 - 2.0 * x)
    }

    // MARK: Metal

    private struct Resources {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipeline: MTLRenderPipelineState
    }

    private static let resourcesLock = NSLock()
    private static var cachedResources: Resources?
    private static var isWarmingUp = false

    private static func readyResources() -> Resources? {
        self.resourcesLock.lock()
        defer { self.resourcesLock.unlock() }
        return self.cachedResources
    }

    /// Builds the pipeline off the main thread ahead of the first camera (the chat calls it as it opens).
    static func warmUp() {
        self.resourcesLock.lock()
        defer { self.resourcesLock.unlock() }
        guard self.cachedResources == nil, !self.isWarmingUp else {
            return
        }
        self.isWarmingUp = true
        DispatchQueue.global(qos: .utility).async {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
                return
            }
            do {
                let library = try device.makeLibrary(source: Self.source, options: nil)
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: "genieVertex")
                descriptor.fragmentFunction = library.makeFunction(name: "genieFragment")
                let attachment = descriptor.colorAttachments[0]!
                attachment.pixelFormat = .bgra8Unorm
                attachment.isBlendingEnabled = true
                attachment.sourceRGBBlendFactor = .one
                attachment.sourceAlphaBlendFactor = .one
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                let resources = Resources(device: device, queue: queue, pipeline: try device.makeRenderPipelineState(descriptor: descriptor))
                self.resourcesLock.lock()
                self.cachedResources = resources
                self.resourcesLock.unlock()
            } catch {
                NSLog("[Genie] shader/pipeline error: \(error)")
            }
        }
    }

    static let source = #"""
#include <metal_stdlib>
using namespace metal;

struct GenieUniforms {
    float2 viewSize;      // points
    float2 canvasOrigin;  // points: the preview's top-left
    float2 canvasSize;    // points
    float2 mouth;         // points: the button's centre (below the preview)
    float mouthWidth;     // points: half the funnel's narrow end
    float slide;          // 0: all in the button … 1: all out
    float curve;          // 1: the whole funnel … 0: straight
    float rows;
    float twist;          // radians: how far the picture is turned at the button (less higher up)
    float squash;         // the circle a touch wider and lower (> 0) or narrower and taller, about its middle
};

struct GenieOut {
    float4 position [[position]];
    float2 uv;
    float angle;          // the turn of the picture in this row
};

constant float2 corners[6] = {
    float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
    float2(1.0, 0.0), float2(0.0, 1.0), float2(1.0, 1.0)
};

// The picture in thin rows: each lies across the funnel at its height.
vertex GenieOut genieVertex(uint vid [[vertex_id]], constant GenieUniforms &u [[buffer(0)]]) {
    float2 corner = corners[vid % 6u];
    float v = (float(vid / 6u) + corner.y) / u.rows;
    // Its top edge rises from the button; a row still in the button is squeezed into its mouth.
    float top = mix(u.mouth.y, u.canvasOrigin.y, u.slide);
    float y = min(top + v * u.canvasSize.y, u.mouth.y);
    // The funnel: the preview's sides at its top, bending down into the button. Below where the preview's bottom
    // ends up, it always narrows into the button — the button is its mouth, whatever comes out (or goes in) comes
    // through it; only above that does it straighten out into the circle.
    float reach = max(u.mouth.y - u.canvasOrigin.y, 1.0);
    float t = clamp((y - u.canvasOrigin.y) / reach, 0.0, 1.0);
    float bend = (1.0 - cos(M_PI_F * t)) * 0.5 * u.curve;
    bend = mix(bend, 1.0, smoothstep(min(u.canvasSize.y / reach, 0.99), 1.0, t));
    float left = mix(u.canvasOrigin.x, u.mouth.x - u.mouthWidth, bend);
    float right = mix(u.canvasOrigin.x + u.canvasSize.x, u.mouth.x + u.mouthWidth, bend);
    // Giving a little with the speed it is losing as it lands: a touch wider and shorter about its middle (and back).
    float2 middle = u.canvasOrigin + u.canvasSize * 0.5;
    float x = middle.x + (mix(left, right, corner.x) - middle.x) * (1.0 + u.squash);
    y = middle.y + (y - middle.y) * (1.0 - u.squash);
    GenieOut out;
    out.position = float4(x / u.viewSize.x * 2.0 - 1.0, 1.0 - y / u.viewSize.y * 2.0, 0.0, 1.0);
    out.uv = float2(corner.x, v);
    // The swirl: the deeper in the funnel, the more the picture is turned (like the dust in the delete's tornado).
    out.angle = u.twist * t * t;
    return out;
}

fragment float4 genieFragment(GenieOut in [[stage_in]], texture2d<float> canvas [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_zero);
    // Turned about the picture's middle (the circle stays a circle).
    float2 d = in.uv - 0.5;
    float c = cos(in.angle);
    float n = sin(in.angle);
    return canvas.sample(s, 0.5 + float2(d.x * c - d.y * n, d.x * n + d.y * c)); // premultiplied
}
"""#
}

@available(iOS 17.0, *)
private final class GenieTarget {
    weak var view: GenieRevealView?

    init(_ view: GenieRevealView) {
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
