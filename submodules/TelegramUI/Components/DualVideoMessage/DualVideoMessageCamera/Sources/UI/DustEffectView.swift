import UIKit
import Metal

/// Telegram-style "Thanos" dust that disintegrates a picture and sucks it into a target point (the trash) through
/// a tornado (see `DustEffectShaders`).
/// The Metal pipeline is built once off the main thread (`warmUp`), the picture is uploaded off the main
/// thread (`prepare`), and frames are encoded on a render queue — nothing heavy runs on the main thread while
/// the effect plays. Telegram counterpart: `DustEffectLayer` (message deletion).
@available(iOS 17.0, *)
final class DustEffectView: UIView {
    override class var layerClass: AnyClass {
        return CAMetalLayer.self
    }

    /// Layout must match `DustUniforms` in the shader source (64 bytes).
    private struct Uniforms {
        var viewSize: SIMD2<Float>
        var rectOrigin: SIMD2<Float>
        var rectSize: SIMD2<Float>
        var target: SIMD2<Float>
        var top: SIMD2<Float>
        var grid: SIMD2<UInt32>
        var time: Float
        var cell: Float
        var topRadius: Float
        var pass: UInt32
        var radius: Float
    }

    /// The choreography is made for 1.5 s and played faster: the whole deletion takes under a second.
    private static let speed: Double = 2.3
    static let duration: Double = 1.5 / speed
    private static let grain: CGFloat = 1.6

    private let resources: Resources
    private var texture: MTLTexture?
    private var uniforms: Uniforms?
    private var grainCount = 0
    private var displayLink: CADisplayLink?
    private var startTime: Double?
    private var completion: (() -> Void)?
    private let renderQueue = DispatchQueue(label: "dust-effect.render", qos: .userInteractive)
    private let renderLock = NSLock()
    private var renderInFlight = false

    private var metalLayer: CAMetalLayer {
        return self.layer as! CAMetalLayer
    }

    /// nil without Metal (the caller falls back to a plain animation).
    static func make(frame: CGRect) -> DustEffectView? {
        guard let resources = self.resources() else {
            return nil
        }
        return DustEffectView(frame: frame, resources: resources)
    }

    private init(frame: CGRect, resources: Resources) {
        self.resources = resources
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.backgroundColor = .clear
        self.metalLayer.device = resources.device
        self.metalLayer.pixelFormat = .bgra8Unorm
        self.metalLayer.isOpaque = false
        self.metalLayer.framebufferOnly = true
        self.metalLayer.contentsScale = self.traitCollection.displayScale
        self.registerForTraitChanges([UITraitDisplayScale.self]) { (self: DustEffectView, _) in
            self.metalLayer.contentsScale = self.traitCollection.displayScale
        }
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.displayLink?.invalidate()
    }

    // MARK: Shared Metal resources

    private struct Resources {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipeline: MTLRenderPipelineState
    }

    private static let resourcesLock = NSLock()
    private static var cachedResources: Resources?

    /// Device, queue and pipeline (the shader is compiled at runtime), built once.
    private static func resources() -> Resources? {
        self.resourcesLock.lock()
        defer { self.resourcesLock.unlock() }
        if let cachedResources {
            return cachedResources
        }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            NSLog("[DustEffect] no Metal device")
            return nil
        }
        do {
            let library = try device.makeLibrary(source: DustEffectShaders.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "dustVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "dustFragment")
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = .bgra8Unorm
            attachment.isBlendingEnabled = true
            attachment.rgbBlendOperation = .add
            attachment.alphaBlendOperation = .add
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            let resources = Resources(device: device, queue: queue, pipeline: pipeline)
            self.cachedResources = resources
            return resources
        } catch {
            NSLog("[DustEffect] shader/pipeline error: \(error)")
            return nil
        }
    }

    /// Compiles the shader and builds the pipeline off the main thread, so a deletion starts instantly.
    static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            _ = self.resources()
        }
    }

    /// Uploads the picture (with alpha) to a texture on a background queue; calls back on the main queue.
    static func prepare(_ image: CGImage, completion: @escaping (MTLTexture?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let texture = self.resources().flatMap { self.makeTexture(image, device: $0.device) }
            DispatchQueue.main.async {
                completion(texture)
            }
        }
    }

    /// RGBA8, premultiplied (what the shader expects).
    private static func makeTexture(_ image: CGImage, device: MTLDevice) -> MTLTexture? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let bytes = context.data else {
            return nil
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            return nil
        }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: context.bytesPerRow)
        return texture
    }

    // MARK: Running

    /// - Parameters:
    ///   - texture: the picture (from `prepare`) occupying `rect` (in this view's coordinates).
    ///   - radius: the circle's, around `rect`'s centre (the picture may reach a little past it).
    ///   - target: where the dust is sucked in.
    func run(texture: MTLTexture, rect: CGRect, radius: CGFloat, target: CGPoint, completion: @escaping () -> Void) {
        self.texture = texture
        let columns = max(1, Int((rect.width / Self.grain).rounded()))
        let rows = max(1, Int((rect.height / Self.grain).rounded()))
        self.grainCount = columns * rows
        // The funnel: its axis stands upright in the picture, a little above its centre, and its top is
        // somewhat narrower than the picture, so the rim is visibly drawn in.
        self.uniforms = Uniforms(
            viewSize: SIMD2(Float(self.bounds.width), Float(self.bounds.height)),
            rectOrigin: SIMD2(Float(rect.minX), Float(rect.minY)),
            rectSize: SIMD2(Float(rect.width), Float(rect.height)),
            target: SIMD2(Float(target.x), Float(target.y)),
            top: SIMD2(Float(rect.midX), Float(rect.midY - radius * 0.3)),
            grid: SIMD2(UInt32(columns), UInt32(rows)),
            time: 0.0,
            cell: Float(rect.width / CGFloat(columns)),
            topRadius: Float(radius * 0.7),
            pass: 0,
            radius: Float(radius)
        )
        self.completion = completion
        let link = CADisplayLink(target: DustLinkTarget(self), selector: #selector(DustLinkTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    /// Once its first frame is on its way to the screen, for the same vsync: what it replaces goes then (gone before,
    /// the circle would be missing for a frame).
    var onFirstFrame: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = self.traitCollection.displayScale
        self.metalLayer.contentsScale = scale
        self.metalLayer.drawableSize = CGSize(width: self.bounds.width * scale, height: self.bounds.height * scale)
    }

    fileprivate func tick(_ link: CADisplayLink) {
        if self.startTime == nil {
            self.startTime = link.targetTimestamp
        }
        let time = link.targetTimestamp - (self.startTime ?? link.targetTimestamp)
        self.schedule(time: time, presentAt: link.targetTimestamp)
        if let first = self.onFirstFrame {
            self.onFirstFrame = nil
            first()
        }
        if time >= Self.duration {
            link.invalidate()
            self.displayLink = nil
            let completion = self.completion
            self.completion = nil
            completion?()
        }
    }

    /// Encodes one frame on the render queue; skipped when the previous one is still being encoded.
    private func schedule(time: Double, presentAt presentTime: CFTimeInterval) {
        guard var uniforms = self.uniforms, let texture = self.texture else {
            return
        }
        self.renderLock.lock()
        let busy = self.renderInFlight
        if !busy {
            self.renderInFlight = true
        }
        self.renderLock.unlock()
        guard !busy else {
            return
        }
        uniforms.time = Float(time * Self.speed)
        let layer = self.metalLayer
        let resources = self.resources
        let grainCount = self.grainCount
        self.renderQueue.async { [weak self] in
            if let drawable = layer.nextDrawable(), let commandBuffer = resources.queue.makeCommandBuffer() {
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = drawable.texture
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                pass.colorAttachments[0].storeAction = .store
                if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
                    encoder.setRenderPipelineState(resources.pipeline)
                    encoder.setVertexTexture(texture, index: 0)
                    encoder.setFragmentTexture(texture, index: 0)
                    // Back to front: grains behind the column, what is left of the picture, grains in front.
                    for layer in 0 ..< 3 {
                        uniforms.pass = UInt32(layer)
                        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
                        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: grainCount)
                    }
                    encoder.endEncoding()
                    commandBuffer.present(drawable, atTime: presentTime)
                }
                commandBuffer.commit()
            }
            guard let self else {
                return
            }
            self.renderLock.lock()
            self.renderInFlight = false
            self.renderLock.unlock()
        }
    }
}

@available(iOS 17.0, *)
private final class DustLinkTarget {
    weak var view: DustEffectView?

    init(_ view: DustEffectView) {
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
