import Foundation
import UIKit
import Display
import Metal
import MetalEngine
import simd

private final class ChatInputDictationDustBundleMarker: NSObject {
}

/// The dust's pipeline, compiled once (in the background when a recording starts, see
/// `prewarmChatInputDictationDust`) from ChatInputDictationMetalSourcesBundle's default.metallib.
private final class ChatInputDictationDustPipeline {
    static let shared = ChatInputDictationDustPipeline()

    private let lock = NSLock()
    private var pipelineState: MTLRenderPipelineState?
    private var isPrewarming = false

    func prewarm() {
        self.lock.lock()
        let start = self.pipelineState == nil && !self.isPrewarming
        self.isPrewarming = true
        self.lock.unlock()
        if start {
            DispatchQueue.global(qos: .userInitiated).async {
                let _ = self.state(device: MetalEngine.shared.device)
            }
        }
    }

    /// Compiles on the calling thread if it is not ready yet.
    func state(device: MTLDevice) -> MTLRenderPipelineState? {
        self.lock.lock()
        let cached = self.pipelineState
        self.lock.unlock()
        if let cached {
            return cached
        }
        let mainBundle = Bundle(for: ChatInputDictationDustBundleMarker.self)
        guard let path = mainBundle.path(forResource: "ChatInputDictationMetalSourcesBundle", ofType: "bundle"), let bundle = Bundle(path: path), let library = try? device.makeDefaultLibrary(bundle: bundle) else {
            return nil
        }
        guard let vertexFunction = library.makeFunction(name: "chatInputDictationDustVertex"), let fragmentFunction = library.makeFunction(name: "chatInputDictationDustFragment") else {
            return nil
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        // Premultiplied particles over each other.
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].rgbBlendOperation = .add
        descriptor.colorAttachments[0].alphaBlendOperation = .add
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipelineState = MetalEngine.shared.pipelineCache.makeRenderPipelineState(descriptor: descriptor) else {
            return nil
        }
        self.lock.lock()
        self.pipelineState = pipelineState
        self.lock.unlock()
        return pipelineState
    }
}

private final class ChatInputDictationDustRenderState: RenderToLayerState {
    let pipelineState: MTLRenderPipelineState

    init?(device: MTLDevice) {
        guard let pipelineState = ChatInputDictationDustPipeline.shared.state(device: device) else {
            return nil
        }
        self.pipelineState = pipelineState
    }
}

/// Compiles the dust's shaders in the background, ahead of a voice draft that may turn into text (a voice recording
/// started).
public func prewarmChatInputDictationDust() {
    ChatInputDictationDustPipeline.shared.prewarm()
}

/// Laid out as `ChatInputDictationDustUniforms` in ChatInputDictationDust.metal.
private struct ChatInputDictationDustUniforms {
    var rect: SIMD4<Float>
    var size: SIMD2<Float>
    var resolution: SIMD2<UInt32>
    var time: Float
    var sweep: Float
}

/// A picture breaking up into dust that drifts up and away, from left to right, or gathering back out of the same dust
/// (the break-up played backwards): the voice draft's waveform as its text takes its place in the field, and as Undo
/// gives it back. Either way can turn back halfway, from where the dust is.
///
/// Every particle is a point of the picture whose way is worked out from the time alone (see the shader), rendered with
/// Metal on every frame while it runs. The view is laid out around the picture with room for the dust; it does not
/// take touches.
public final class ChatInputDictationDustView: UIView {
    /// How far the dust can get from the picture: the view is this much bigger than it.
    private static let insets = UIEdgeInsets(top: 200.0, left: 70.0, bottom: 30.0, right: 120.0)
    /// How long the break-up takes to cross the picture: quick, so that all of it is going as the text comes down onto it
    /// rather than its far end waiting its turn.
    private static let sweep: Double = 0.12
    /// From the first particle letting go to the last one gone: the shader's release jitter (0.04 s) and longest
    /// lifetime (0.45 s) after the sweep. About as long as the field's change it goes with (0.55 s), most of the dust
    /// gone by then.
    private static let duration: Double = ChatInputDictationDustView.sweep + 0.04 + 0.45

    private final class Subject: MetalEngineSubject {
        var internalData: MetalEngineSubjectInternalData?
        weak var owner: ChatInputDictationDustView?

        func update(context: MetalEngineSubjectContext) {
            self.owner?.render(context: context)
        }
    }

    /// The picture, and where it is in the superview the view was made for.
    public let picture: UIImage
    public let pictureFrame: CGRect
    /// Gathering back into the picture, rather than breaking up.
    public private(set) var isGathering = false
    /// Under way (it has not reached the end of its way).
    public private(set) var isRunning = false

    private let subject = Subject()
    private let dustLayer = MetalEngineSubjectLayer()
    /// The picture as it is, shown until the dust has been drawn for the first time.
    private let pictureView: UIImageView
    private let texture: MTLTexture?
    private var time: Double = 0.0
    private var speed: Double = 1.0
    private var heldFrames = 0
    private var displayLink: SharedDisplayLinkDriver.Link?
    private var lastTimestamp: Double?
    private var completion: (() -> Void)?

    /// `pictureFrame` is in the superview the view is going to be added to.
    public init(picture: UIImage, pictureFrame: CGRect) {
        self.picture = picture
        self.pictureFrame = pictureFrame
        self.pictureView = UIImageView(image: picture)
        self.texture = ChatInputDictationDustView.makeTexture(picture)

        let insets = ChatInputDictationDustView.insets
        super.init(frame: CGRect(x: pictureFrame.minX - insets.left, y: pictureFrame.minY - insets.top, width: pictureFrame.width + insets.left + insets.right, height: pictureFrame.height + insets.top + insets.bottom))

        self.isUserInteractionEnabled = false
        self.dustLayer.frame = self.bounds
        self.layer.addSublayer(self.dustLayer)
        self.pictureView.frame = CGRect(origin: CGPoint(x: insets.left, y: insets.top), size: pictureFrame.size)
        self.pictureView.isHidden = true
        self.addSubview(self.pictureView)
        self.subject.owner = self
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
    }

    /// `view` as it is drawn now, to break up.
    public static func picture(of view: UIView) -> UIImage? {
        let size = view.bounds.size
        guard size.width >= 1.0, size.height >= 1.0 else {
            return nil
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreenScale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.translateBy(x: -view.bounds.minX, y: -view.bounds.minY)
            view.layer.render(in: context.cgContext)
        }
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window == nil, self.isRunning {
            // Off screen there is nothing to see of it: it is at its end.
            self.time = self.isGathering ? 0.0 : ChatInputDictationDustView.duration
            self.finish()
        }
    }

    /// The picture breaks up into dust that drifts up and away, left to right; `completion` once it is all gone. A
    /// gathering under way turns back from where it is.
    public func disintegrate(speed: Double = 1.0, completion: @escaping () -> Void) {
        if !self.isRunning && self.time == 0.0 {
            // The picture stays as it is until the dust has been drawn in its place (the dust's first frame is the picture
            // itself, asked for at once), and it goes from there.
            self.pictureView.isHidden = false
            self.heldFrames = 2
        }
        self.isGathering = false
        self.run(speed: speed, completion: completion)
    }

    /// The picture gathers back out of its dust, the break-up played backwards (so right to left); `completion` once it
    /// is whole again, when the dust is drawn as the picture. A break-up under way turns back from where it is.
    public func gather(speed: Double = 1.0, completion: @escaping () -> Void) {
        if !self.isRunning && self.time == 0.0 {
            self.time = ChatInputDictationDustView.duration
        }
        self.isGathering = true
        self.run(speed: speed, completion: completion)
    }

    private func run(speed: Double, completion: @escaping () -> Void) {
        self.speed = speed
        self.completion = completion
        self.isRunning = true
        if self.displayLink == nil {
            self.lastTimestamp = nil
            self.displayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
                self?.tick()
            })
        }
        self.subject.setNeedsUpdate()
    }

    private func tick() {
        let timestamp = CACurrentMediaTime()
        let deltaTime: Double
        if let lastTimestamp = self.lastTimestamp {
            deltaTime = min(0.1, max(0.0, timestamp - lastTimestamp))
        } else {
            deltaTime = 0.0
        }
        self.lastTimestamp = timestamp
        if self.heldFrames > 0 {
            self.heldFrames -= 1
            if self.heldFrames == 0 {
                self.pictureView.isHidden = true
            }
            self.subject.setNeedsUpdate()
            return
        }
        let step = deltaTime / Double(UIView.animationDurationFactor()) * self.speed
        var isAtEnd = false
        if self.isGathering {
            self.time = max(0.0, self.time - step)
            isAtEnd = self.time <= 0.0
        } else {
            self.time = min(ChatInputDictationDustView.duration, self.time + step)
            isAtEnd = self.time >= ChatInputDictationDustView.duration
        }
        self.subject.setNeedsUpdate()
        if isAtEnd {
            self.finish()
        }
    }

    private func finish() {
        self.isRunning = false
        if let displayLink = self.displayLink {
            self.displayLink = nil
            displayLink.invalidate()
        }
        self.pictureView.isHidden = !(self.isGathering && self.time <= 0.0)
        let completion = self.completion
        self.completion = nil
        completion?()
    }

    private func render(context: MetalEngineSubjectContext) {
        guard let texture = self.texture, self.window != nil else {
            return
        }
        let size = self.bounds.size
        guard size.width >= 1.0, size.height >= 1.0 else {
            return
        }
        let insets = ChatInputDictationDustView.insets
        let pictureRect = CGRect(origin: CGPoint(x: insets.left, y: insets.top), size: self.pictureFrame.size)
        let columns = max(1, Int(pictureRect.width.rounded()))
        let rows = max(1, Int(pictureRect.height.rounded()))
        let scale = UIScreenScale
        let renderSize = RenderSize(width: max(1, Int(ceil(size.width * scale))), height: max(1, Int(ceil(size.height * scale))))
        let time = Float(self.time)
        let sweep = Float(ChatInputDictationDustView.sweep)
        // Rendered on every frame while it runs, so a surface of its own.
        let spec = RenderLayerSpec(size: renderSize, edgeInset: 0, prefersDedicatedSurface: true)
        context.renderToLayer(spec: spec, state: ChatInputDictationDustRenderState.self, layer: self.dustLayer, commands: { encoder, placement in
            let effectiveRect = placement.effectiveRect
            // The render target is y up.
            let rect = SIMD4<Float>(
                Float(effectiveRect.minX + pictureRect.minX / size.width * effectiveRect.width),
                Float(effectiveRect.minY + (size.height - pictureRect.maxY) / size.height * effectiveRect.height),
                Float(pictureRect.width / size.width * effectiveRect.width),
                Float(pictureRect.height / size.height * effectiveRect.height)
            )
            var uniforms = ChatInputDictationDustUniforms(rect: rect, size: SIMD2<Float>(Float(pictureRect.width), Float(pictureRect.height)), resolution: SIMD2<UInt32>(UInt32(columns), UInt32(rows)), time: time, sweep: sweep)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<ChatInputDictationDustUniforms>.stride, index: 0)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: columns * rows)
        })
    }

    /// The picture premultiplied, as BGRA, top row first.
    private static func makeTexture(_ image: UIImage) -> MTLTexture? {
        guard let cgImage = image.cgImage else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else {
            return nil
        }
        // A picture drawn here (`picture(of:)`) already is that: its bytes go in as they are, without drawing it again.
        let alphaInfo = CGImageAlphaInfo(rawValue: cgImage.bitmapInfo.rawValue & CGBitmapInfo.alphaInfoMask.rawValue)
        let byteOrder = cgImage.bitmapInfo.intersection(.byteOrderMask)
        if cgImage.bitsPerPixel == 32, cgImage.bitsPerComponent == 8, (alphaInfo == .premultipliedFirst || alphaInfo == .noneSkipFirst), byteOrder == .byteOrder32Little, let data = cgImage.dataProvider?.data, let bytes = CFDataGetBytePtr(data), CFDataGetLength(data) >= cgImage.bytesPerRow * height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            descriptor.usage = .shaderRead
            guard let texture = MetalEngine.shared.device.makeTexture(descriptor: descriptor) else {
                return nil
            }
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: cgImage.bytesPerRow)
            return texture
        }
        let bytesPerRow = width * 4
        var data = [UInt8](repeating: 0, count: bytesPerRow * height)
        let isDrawn = data.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else {
            return nil
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = MetalEngine.shared.device.makeTexture(descriptor: descriptor) else {
            return nil
        }
        data.withUnsafeBytes { bytes in
            if let baseAddress = bytes.baseAddress {
                texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: baseAddress, bytesPerRow: bytesPerRow)
            }
        }
        return texture
    }
}
