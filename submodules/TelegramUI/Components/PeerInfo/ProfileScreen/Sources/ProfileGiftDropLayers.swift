import Foundation
import UIKit
import Metal
import Display
import MetalEngine
import GlassBackgroundComponent
import ProfileModel

/// The drop's shaders' parameters (`ProfileGiftDrop.metal`'s `ProfileGiftDropParams`).
struct ProfileGiftDropShaderParams: Equatable {
    /// The drop's centre in the layer (points), radius, pixels per point.
    var geometry: SIMD4<Float>
    /// Time, the flow's phase, the edge's wobble, the shade behind the avatar.
    var motion: SIMD4<Float>
    /// The liquid's pull, a neighbour's dent.
    var pullSquash: SIMD4<Float>
    /// The gift's colour, `fill`.
    var tint: SIMD4<Float>
    /// Glow, whether the atlas holds the symbol.
    var extra: SIMD4<Float>
}

/// The drops' pipeline states, built once per process by fragment (on whichever thread asks first; the warm-up's, during
/// the profile's open, so the drops' first frame on the main thread finds them made).
private var profileGiftDropPipelines: [String: MTLRenderPipelineState] = [:]
private let profileGiftDropPipelinesLock = NSLock()

private let profileGiftDropFragments = ["profileGiftDropBodyFragment", "profileGiftDropFrontFragment", "profileGiftLensMapFragment", "profileGiftLensMaskFragment", "profileGiftLightFragment"]
private var profileGiftDropWarmUpStarted = false

/// Builds the drops' five pipeline states off the main thread, once per process. The profile calls it as soon as it
/// knows its orbit gifts, while the open animation runs: compiled on the main thread instead, they would land on the
/// frame the gifts spring in (ProfileScreen/CLAUDE.md, "Gifts on open"). Main thread only.
func profileGiftDropWarmUp() {
    if profileGiftDropWarmUpStarted {
        return
    }
    profileGiftDropWarmUpStarted = true
    let device = MetalEngine.shared.device
    DispatchQueue.global(qos: .utility).async {
        let start = CACurrentMediaTime()
        for fragment in profileGiftDropFragments {
            _ = profileGiftDropPipeline(device: device, fragment: fragment)
        }
        #if DEBUG
        if profileGiftsLogEnabled {
            NSLog("PROFILE-GIFTS warmUp=%.1f", (CACurrentMediaTime() - start) * 1000.0)
        }
        #endif
    }
}

private func profileGiftDropPipeline(device: MTLDevice, fragment: String) -> MTLRenderPipelineState? {
    profileGiftDropPipelinesLock.lock()
    defer {
        profileGiftDropPipelinesLock.unlock()
    }
    if let pipelineState = profileGiftDropPipelines[fragment] {
        return pipelineState
    }
    #if DEBUG
    let start = CACurrentMediaTime()
    defer {
        if Thread.isMainThread, profileGiftsLogEnabled {
            NSLog("PROFILE-GIFTS mainPipeline %@ %.1f", fragment, (CACurrentMediaTime() - start) * 1000.0)
        }
    }
    #endif
    guard let library = profileMetalLibrary(device: device) else {
        return nil
    }
    guard let vertexFunction = library.makeFunction(name: "profileGiftDropVertex"), let fragmentFunction = library.makeFunction(name: fragment) else {
        return nil
    }
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = vertexFunction
    descriptor.fragmentFunction = fragmentFunction
    descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
    descriptor.colorAttachments[0].isBlendingEnabled = true
    descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
    descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
    descriptor.colorAttachments[0].rgbBlendOperation = .add
    descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
    descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
    descriptor.colorAttachments[0].alphaBlendOperation = .add
    let pipelineState = MetalEngine.shared.pipelineCache.makeRenderPipelineState(descriptor: descriptor)
    profileGiftDropPipelines[fragment] = pipelineState
    return pipelineState
}

/// A texture of nothing, for a drop whose symbol has not loaded (the shaders read the atlas only with the flag on, but a
/// texture is always bound).
private var profileGiftEmptyTextureValue: MTLTexture?

func profileGiftEmptyTexture(device: MTLDevice) -> MTLTexture? {
    if let profileGiftEmptyTextureValue {
        return profileGiftEmptyTextureValue
    }
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
    descriptor.usage = .shaderRead
    guard let texture = device.makeTexture(descriptor: descriptor) else {
        return nil
    }
    var pixel: UInt32 = 0
    texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &pixel, bytesPerRow: 4)
    profileGiftEmptyTextureValue = texture
    return texture
}

/// One of a drop's Metal layers: the body under the sticker, the front over it, and the lens's map and mask (slice 8d).
final class ProfileGiftDropMetalLayer: MetalEngineSubjectLayer, MetalEngineSubject {
    enum Kind {
        case body
        case front
        case lensMap
        case lensMask
    }

    final class LensMapState: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState

        required init?(device: MTLDevice) {
            guard let pipelineState = profileGiftDropPipeline(device: device, fragment: "profileGiftLensMapFragment") else {
                return nil
            }
            self.pipelineState = pipelineState
        }
    }

    final class LensMaskState: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState

        required init?(device: MTLDevice) {
            guard let pipelineState = profileGiftDropPipeline(device: device, fragment: "profileGiftLensMaskFragment") else {
                return nil
            }
            self.pipelineState = pipelineState
        }
    }

    final class BodyState: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState

        required init?(device: MTLDevice) {
            guard let pipelineState = profileGiftDropPipeline(device: device, fragment: "profileGiftDropBodyFragment") else {
                return nil
            }
            self.pipelineState = pipelineState
        }
    }

    final class FrontState: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState

        required init?(device: MTLDevice) {
            guard let pipelineState = profileGiftDropPipeline(device: device, fragment: "profileGiftDropFrontFragment") else {
                return nil
            }
            self.pipelineState = pipelineState
        }
    }

    var internalData: MetalEngineSubjectInternalData?
    let kind: Kind

    var params: ProfileGiftDropShaderParams? {
        didSet {
            if self.params != oldValue {
                self.setNeedsUpdate()
            }
        }
    }
    var stars: [Float] = [1e4, 1e4, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0]
    var icon: MTLTexture? {
        didSet {
            if self.icon !== oldValue {
                self.setNeedsUpdate()
            }
        }
    }

    init(kind: Kind) {
        self.kind = kind
        super.init()
        self.isOpaque = false
    }

    override init(layer: Any) {
        self.kind = (layer as? ProfileGiftDropMetalLayer)?.kind ?? .body
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var bounds: CGRect {
        didSet {
            if self.bounds.size != oldValue.size {
                self.setNeedsUpdate()
            }
        }
    }

    func update(context: MetalEngineSubjectContext) {
        guard let params = self.params else {
            return
        }
        let scale = self.contentsScale
        let renderSize = RenderSize(width: Int(self.bounds.width * scale), height: Int(self.bounds.height * scale))
        if renderSize.width <= 0 || renderSize.height <= 0 {
            return
        }
        let stars = self.stars
        let icon = self.icon ?? profileGiftEmptyTexture(device: MetalEngine.shared.device)
        let commands: (MTLRenderCommandEncoder, RenderLayerPlacement) -> Void = { encoder, placement in
            let effectiveRect = placement.effectiveRect
            var rect = SIMD4<Float>(Float(effectiveRect.minX), Float(effectiveRect.minY), Float(effectiveRect.width), Float(effectiveRect.height))
            encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
            var resolution = SIMD2<Float>(Float(renderSize.width), Float(renderSize.height))
            encoder.setVertexBytes(&resolution, length: MemoryLayout<SIMD2<Float>>.size, index: 1)
            var params = params
            encoder.setFragmentBytes(&params, length: MemoryLayout<ProfileGiftDropShaderParams>.size, index: 0)
            stars.withUnsafeBytes { buffer in
                if let base = buffer.baseAddress {
                    encoder.setFragmentBytes(base, length: buffer.count, index: 1)
                }
            }
            var count = Int32(stars.count)
            encoder.setFragmentBytes(&count, length: MemoryLayout<Int32>.size, index: 2)
            if let icon {
                encoder.setFragmentTexture(icon, index: 0)
            }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        // Redrawn every frame the orbits move: a surface of its own, so a frame does not load and store a shared one.
        let spec = RenderLayerSpec(size: renderSize, prefersDedicatedSurface: true)
        switch self.kind {
        case .body:
            context.renderToLayer(spec: spec, state: BodyState.self, layer: self, commands: { encoder, placement in
                commands(encoder, placement)
            })
        case .front:
            context.renderToLayer(spec: spec, state: FrontState.self, layer: self, commands: { encoder, placement in
                commands(encoder, placement)
            })
        case .lensMap:
            context.renderToLayer(spec: spec, state: LensMapState.self, layer: self, commands: { encoder, placement in
                commands(encoder, placement)
            })
        case .lensMask:
            context.renderToLayer(spec: spec, state: LensMaskState.self, layer: self, commands: { encoder, placement in
                commands(encoder, placement)
            })
        }
    }
}

/// A drop's lens (slice 8d; the user, 2026-11-13: "Use MetalEngine and backdrop refraction like we did in voice recording
/// blobs"): the content behind the drop, refracted by a displacement map MetalEngine renders, as `LiquidGlassBackdropLayers`
/// does for the voice-recording blob. The rim samples the backdrop from outside the drop, so the capture is displaced
/// unmasked and the result masked after: an outer container masked by the drop's shape, an inner one
/// with the `displacementMap` filter over the capture (a little blurred) and the named map. Nil where the filters are
/// missing.
final class ProfileGiftLensLayers {
    let containerLayer: SimpleLayer
    private let filterLayer: SimpleLayer
    private let backdropLayer: CALayer
    private let backdropLayerDelegate: SimpleLayerDelegate
    private let mapLayer = ProfileGiftDropMetalLayer(kind: .lensMap)
    private let maskLayer = ProfileGiftDropMetalLayer(kind: .lensMask)
    private let displacementMapFilter: NSObject
    private var amount: CGFloat = 0.0

    init?() {
        guard let displacementMapFilter = CALayer.displacementMap(), let backdropLayer = createBackdropLayer() else {
            return nil
        }
        self.displacementMapFilter = displacementMapFilter
        self.backdropLayer = backdropLayer
        self.backdropLayerDelegate = SimpleLayerDelegate()
        self.containerLayer = SimpleLayer()
        self.filterLayer = SimpleLayer()

        self.containerLayer.mask = self.maskLayer
        self.maskLayer.contentsScale = UIScreenScale
        // The map is smooth, and a linear filter reproduces the middle's linear shift exactly: at 1× it is a ninth of the
        // pixels (8d review I2). The mask keeps the screen's scale, so the rim stays a pixel.
        self.mapLayer.contentsScale = 1.0

        backdropLayer.delegate = self.backdropLayerDelegate
        backdropLayer.setValue(UIScreenScale as NSNumber, forKey: "scale")
        backdropLayer.rasterizationScale = UIScreenScale
        // The demo softens the backdrop through the glass with four samples, wider towards the rim: a light blur here.
        if let blurFilter = CALayer.blur() {
            blurFilter.setValue(0.5 as NSNumber, forKey: "inputRadius")
            backdropLayer.filters = [blurFilter]
        }
        self.filterLayer.addSublayer(backdropLayer)

        let mapLayerName = "profileGiftLensMap"
        self.mapLayer.name = mapLayerName
        self.mapLayer.zPosition = -1.0
        self.mapLayer.magnificationFilter = .linear
        self.filterLayer.addSublayer(self.mapLayer)
        displacementMapFilter.setValue(mapLayerName, forKey: "inputSourceSublayerName")
        displacementMapFilter.setValue(NSValue(cgPoint: CGPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
        self.filterLayer.filters = [displacementMapFilter]
        self.containerLayer.addSublayer(self.filterLayer)
    }

    /// `center`, `radius`: the drop's, in its view; `bodyFrame`: the body's frame there, which holds the drop's shape and
    /// steps as the body does; `params`: the body's.
    func update(center: CGPoint, radius: CGFloat, bodyFrame: CGRect, params: ProfileGiftDropShaderParams) {
        let amount = profileGiftLensNextAmount(radius: radius, current: self.amount)
        if amount != self.amount {
            self.amount = amount
            self.displacementMapFilter.setValue((-amount) as NSNumber, forKey: "inputAmount")
            // A filter's value takes effect once the filters are set again.
            self.filterLayer.filters = [self.displacementMapFilter]
        }
        let frame = profileGiftLensFrame(center: center, radius: radius, amount: amount)
        if self.containerLayer.frame != frame {
            let resized = self.containerLayer.bounds.size != frame.size
            self.containerLayer.frame = frame
            if resized {
                let bounds = CGRect(origin: CGPoint(), size: frame.size)
                self.filterLayer.frame = bounds
                self.backdropLayer.frame = bounds
                self.mapLayer.frame = bounds
            }
        }
        // The mask is read only inside the drop: the body's frame, at the screen's scale (8d review I2).
        let maskFrame = bodyFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        if self.maskLayer.frame != maskFrame {
            self.maskLayer.frame = maskFrame
        }
        // The lens passes read no fill: the map's slots carry the curve's two terms and the amount; its centre is in the
        // capture's points, at its own scale.
        var mapParams = params
        mapParams.geometry.x = Float(center.x - frame.minX)
        mapParams.geometry.y = Float(center.y - frame.minY)
        mapParams.geometry.w = Float(self.mapLayer.contentsScale)
        mapParams.tint.w = Float(profileGiftLensMagnification)
        mapParams.extra.z = Float(amount)
        mapParams.extra.w = Float(profileGiftLensRimPull)
        self.mapLayer.params = mapParams
        self.maskLayer.params = params
    }
}

/// The drops' light on round glass (Task 6): the avatar's rim or a glass button's glint, drawn plus-lighter
/// (`profileGiftLightFragment`).
final class ProfileGiftLightLayer: MetalEngineSubjectLayer, MetalEngineSubject {
    struct Params: Equatable {
        /// The canvas's centre (points), the shape's half sides.
        var shape: SIMD4<Float>
        /// Pixels per point, 1 for a circle, the corner radius.
        var extra: SIMD4<Float>
    }

    final class State: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState

        required init?(device: MTLDevice) {
            guard let pipelineState = profileGiftDropPipeline(device: device, fragment: "profileGiftLightFragment") else {
                return nil
            }
            self.pipelineState = pipelineState
        }
    }

    var internalData: MetalEngineSubjectInternalData?
    var params: Params? {
        didSet {
            if self.params != oldValue {
                self.setNeedsUpdate()
            }
        }
    }
    var drops: [Float] = [] {
        didSet {
            if self.drops != oldValue {
                self.setNeedsUpdate()
            }
        }
    }

    override init() {
        super.init()
        self.isOpaque = false
        self.compositingFilter = "plusL"
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var bounds: CGRect {
        didSet {
            if self.bounds.size != oldValue.size {
                self.setNeedsUpdate()
            }
        }
    }

    func update(context: MetalEngineSubjectContext) {
        guard let params = self.params, !self.drops.isEmpty else {
            return
        }
        let scale = self.contentsScale
        let renderSize = RenderSize(width: Int(self.bounds.width * scale), height: Int(self.bounds.height * scale))
        if renderSize.width <= 0 || renderSize.height <= 0 {
            return
        }
        let drops = self.drops
        context.renderToLayer(spec: RenderLayerSpec(size: renderSize, prefersDedicatedSurface: true), state: State.self, layer: self, commands: { encoder, placement in
            let effectiveRect = placement.effectiveRect
            var rect = SIMD4<Float>(Float(effectiveRect.minX), Float(effectiveRect.minY), Float(effectiveRect.width), Float(effectiveRect.height))
            encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
            var resolution = SIMD2<Float>(Float(renderSize.width), Float(renderSize.height))
            encoder.setVertexBytes(&resolution, length: MemoryLayout<SIMD2<Float>>.size, index: 1)
            var params = params
            encoder.setFragmentBytes(&params, length: MemoryLayout<Params>.size, index: 0)
            drops.withUnsafeBytes { buffer in
                if let base = buffer.baseAddress {
                    encoder.setFragmentBytes(base, length: buffer.count, index: 1)
                }
            }
            var count = Int32(drops.count)
            encoder.setFragmentBytes(&count, length: MemoryLayout<Int32>.size, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        })
    }
}
