import Foundation
import UIKit
import Display
import Metal
import MetalEngine
import simd

private final class ChatInputDictationGlowBundleMarker: NSObject {
}

/// The glow's pipeline, compiled once (in the background when a recording starts, see
/// `prewarmChatInputDictationGlow`) from ChatInputDictationMetalSourcesBundle's default.metallib.
private final class ChatInputDictationGlowPipeline {
    static let shared = ChatInputDictationGlowPipeline()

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
        let mainBundle = Bundle(for: ChatInputDictationGlowBundleMarker.self)
        guard let path = mainBundle.path(forResource: "ChatInputDictationMetalSourcesBundle", ofType: "bundle"), let bundle = Bundle(path: path), let library = try? device.makeDefaultLibrary(bundle: bundle) else {
            return nil
        }
        guard let vertexFunction = library.makeFunction(name: "dictationGlowVertex"), let fragmentFunction = library.makeFunction(name: "dictationGlowFragment") else {
            return nil
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        // Every pixel is written, so no blending.
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipelineState = MetalEngine.shared.pipelineCache.makeRenderPipelineState(descriptor: descriptor) else {
            return nil
        }
        self.lock.lock()
        self.pipelineState = pipelineState
        self.lock.unlock()
        return pipelineState
    }
}

private final class ChatInputDictationGlowRenderState: RenderToLayerState {
    let pipelineState: MTLRenderPipelineState

    init?(device: MTLDevice) {
        guard let pipelineState = ChatInputDictationGlowPipeline.shared.state(device: device) else {
            return nil
        }
        self.pipelineState = pipelineState
    }
}

/// Compiles the glow's shaders in the background, ahead of a dictation that may follow (a voice recording started).
public func prewarmChatInputDictationGlow() {
    ChatInputDictationGlowPipeline.shared.prewarm()
}

/// The dictation light on the composer's field. The field is glass: lights travel around it just outside its edge,
/// and the edge catches them as fine glints with a little glitter, sheds a light haze around the field, and lets the
/// light into the glass, where it pools under the text beside each light and swells with the voice. A wave of light
/// spreads over the field when dictation starts, and sheens of light run through it while an AI style is applied
/// (`ChatInputDictationSheen`).
///
/// The view goes over the field with `margin` to spare around it for the haze; `interiorView` goes inside the
/// field, under the text. Both are rendered with Metal on every frame while anything is visible. They are laid out
/// with the transition the field moves with, so they change with the field frame for frame as it grows with the
/// text; each frame is drawn for the size they have on screen right then.
public final class ChatInputDictationGlowView: UIView {
    /// Room around the field for the haze.
    public static let margin: CGFloat = 34.0

    public let interiorView: UIView

    /// Called once nothing is shown any more (after the fade out), so the owner can let go of the view.
    public var becameIdle: (() -> Void)?

    private final class Subject: MetalEngineSubject {
        var internalData: MetalEngineSubjectInternalData?
        weak var owner: ChatInputDictationGlowView?

        func update(context: MetalEngineSubjectContext) {
            self.owner?.render(context: context)
        }
    }

    private let subject = Subject()
    private let exteriorLayer: MetalEngineSubjectLayer
    private let interiorLayer: MetalEngineSubjectLayer
    private let model = ChatInputDictationGlowModel()

    private var cornerRadius: CGFloat = 20.0
    private var colors = ChatInputDictationGlowColors(lights: [], halo: SIMD4<Float>(), inner: SIMD4<Float>(), core: SIMD3<Float>(), sheenLead: SIMD3<Float>(), sheenWake: SIMD3<Float>())
    private var isDark = false

    private var displayLink: SharedDisplayLinkDriver.Link?
    private var lastTimestamp: Double?
    private var isFadingOut = false
    private var fadeOutGeneration = 0

    override public init(frame: CGRect) {
        self.exteriorLayer = MetalEngineSubjectLayer()
        self.interiorLayer = MetalEngineSubjectLayer()
        self.interiorView = UIView()

        super.init(frame: frame)

        self.isUserInteractionEnabled = false
        self.interiorView.isUserInteractionEnabled = false
        self.layer.addSublayer(self.exteriorLayer)
        self.interiorView.layer.addSublayer(self.interiorLayer)
        self.subject.owner = self

        prewarmChatInputDictationGlow()
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        self.updateDisplayLink()
    }

    /// The frame the owner gives the view for a field at `fieldFrame`: the field, outset by `margin`. `interiorView`
    /// goes in the field, filling it.
    public static func frame(fieldFrame: CGRect) -> CGRect {
        return fieldFrame.insetBy(dx: -ChatInputDictationGlowView.margin, dy: -ChatInputDictationGlowView.margin)
    }

    /// Lays the light out for the view's `size` (see `frame(fieldFrame:)`), with the transition the field is moving
    /// with.
    public func update(size: CGSize, cornerRadius: CGFloat, accentColor: UIColor, isDark: Bool, transition: ContainedViewLayoutTransition) {
        let fieldSize = CGSize(width: max(0.0, size.width - ChatInputDictationGlowView.margin * 2.0), height: max(0.0, size.height - ChatInputDictationGlowView.margin * 2.0))
        transition.updateFrame(layer: self.exteriorLayer, frame: CGRect(origin: CGPoint(), size: size))
        transition.updateFrame(layer: self.interiorLayer, frame: CGRect(origin: CGPoint(), size: fieldSize))

        self.cornerRadius = cornerRadius
        self.isDark = isDark
        self.colors = ChatInputDictationGlowView.colors(accentColor: accentColor, isDark: isDark)
        if !self.model.isIdle {
            self.setNeedsRender()
        }
    }

    /// Listening begins: the wave spreads from `origin` (in this view) and the lights set off from the nearest point
    /// of the field's edge, running both ways around it.
    public func start(origin: CGPoint) {
        let fieldRect = self.bounds.insetBy(dx: ChatInputDictationGlowView.margin, dy: ChatInputDictationGlowView.margin)
        let position = chatInputDictationNearestOutlinePosition(rect: fieldRect, radius: self.cornerRadius, point: origin)
        self.model.start(origin: origin, outlinePosition: position)
        self.model.isListening = true
        self.updateDisplayLink()
    }

    public func setListening(_ isListening: Bool) {
        self.model.isListening = isListening
        if !isListening {
            self.model.targetLevel = 0.0
        }
        self.updateDisplayLink()
    }

    /// An AI style is being applied: sheens of light run through the glass, setting out at `lightStartTime`
    /// (`CACurrentMediaTime()`), when the text starts lighting up with them (see `ChatInputDictationSheen`).
    /// `risesQuickly`: the glow is up at once rather than easing in.
    public func setProcessing(_ isProcessing: Bool, lightStartTime: Double? = nil, risesQuickly: Bool = false) {
        if isProcessing {
            self.cancelFadeOut()
        }
        if isProcessing && (!self.model.isProcessing || lightStartTime != nil) {
            self.model.processingStartTime = lightStartTime ?? CACurrentMediaTime()
        }
        self.model.risesQuickly = risesQuickly
        self.model.isProcessing = isProcessing
        self.updateDisplayLink()
    }

    /// All the light goes out gently over `duration`. The sheens keep running meanwhile; the fade is on the layers, so
    /// that the render server carries it through any moment the main thread is busy.
    public func fadeOut(duration: Double) {
        self.cancelFadeOut()
        self.fadeOutGeneration += 1
        let generation = self.fadeOutGeneration
        for layer in [self.exteriorLayer, self.interiorLayer] {
            layer.animateAlpha(from: 1.0, to: 0.0, duration: duration, removeOnCompletion: false)
        }
        self.isFadingOut = true
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.fadeOutGeneration == generation else {
                return
            }
            self.model.goOut()
            self.updateDisplayLink()
            self.becameIdle?()
            // The fade holds until the empty frame is drawn: the layers still hold the last lit one.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, self.fadeOutGeneration == generation else {
                    return
                }
                self.cancelFadeOut()
            }
        }
    }

    private func cancelFadeOut() {
        guard self.isFadingOut else {
            return
        }
        self.isFadingOut = false
        self.fadeOutGeneration += 1
        self.exteriorLayer.removeAnimation(forKey: "opacity")
        self.interiorLayer.removeAnimation(forKey: "opacity")
    }

    /// The voice level, 0...1.
    public func setLevel(_ level: CGFloat) {
        self.model.targetLevel = max(0.0, min(1.0, level))
    }

    /// Nothing is shown any more and nothing will be until it starts again.
    public var isIdle: Bool {
        return self.model.isIdle
    }

    private static func colors(accentColor: UIColor, isDark: Bool) -> ChatInputDictationGlowColors {
        let palette = chatInputDictationPalette(accentColor: accentColor)
        func vector(_ color: UIColor) -> SIMD3<Float> {
            var r: CGFloat = 0.0
            var g: CGFloat = 0.0
            var b: CGFloat = 0.0
            var a: CGFloat = 0.0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return SIMD3<Float>(Float(r), Float(g), Float(b))
        }
        let base = vector(palette[0])
        let deeper = vector(palette[1])
        let ice = vector(palette[2])
        let azure = vector(palette[4])
        let white = SIMD3<Float>(1.0, 1.0, 1.0)
        let sheen = chatInputDictationSheenColors(accentColor: accentColor, isDark: isDark, forText: false)
        if isDark {
            return ChatInputDictationGlowColors(
                lights: [azure, deeper * 1.1, ice],
                halo: SIMD4<Float>(base.x, base.y, base.z, 0.3),
                inner: SIMD4<Float>(base.x, base.y, base.z, 0.22),
                core: simd_mix(ice, white, SIMD3<Float>(repeating: 0.6)),
                sheenLead: vector(sheen.lead),
                sheenWake: vector(sheen.wake)
            )
        } else {
            return ChatInputDictationGlowColors(
                lights: [azure, deeper, simd_mix(ice, base, SIMD3<Float>(repeating: 0.4))],
                halo: SIMD4<Float>(base.x, base.y, base.z, 0.24),
                inner: SIMD4<Float>(base.x, base.y, base.z, 0.16),
                core: simd_mix(base, white, SIMD3<Float>(repeating: 0.55)),
                sheenLead: vector(sheen.lead),
                sheenWake: vector(sheen.wake)
            )
        }
    }

    // MARK: - Frames

    private func updateDisplayLink() {
        let isActive = self.window != nil && !self.model.isIdle
        if isActive {
            if self.displayLink == nil {
                self.lastTimestamp = nil
                // A send's light goes on beside what the render server moves at the screen's full rate.
                self.displayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: self.model.risesQuickly ? .max : .fps(60)) { [weak self] _ in
                    self?.tick()
                }
            }
        } else if let displayLink = self.displayLink {
            self.displayLink = nil
            displayLink.invalidate()
            // The last frame drawn was the faded one; leave nothing behind.
            self.setNeedsRender()
        }
    }

    private func tick() {
        let timestamp = CACurrentMediaTime()
        let deltaTime: Double
        if let lastTimestamp = self.lastTimestamp {
            deltaTime = timestamp - lastTimestamp
        } else {
            deltaTime = 1.0 / 60.0
        }
        self.lastTimestamp = timestamp
        self.model.advance(by: deltaTime)
        self.setNeedsRender()
        if self.model.isIdle {
            self.updateDisplayLink()
            self.becameIdle?()
        }
    }

    private func setNeedsRender() {
        self.subject.setNeedsUpdate()
    }

    private func render(context: MetalEngineSubjectContext) {
        // Drawn for the size the layers have on screen now: while they animate with the field the drawing is stretched
        // only by as much as they change before it is shown.
        let exteriorSize = (self.exteriorLayer.presentation() ?? self.exteriorLayer).bounds.size
        let interiorSize = (self.interiorLayer.presentation() ?? self.interiorLayer).bounds.size
        let margin = ChatInputDictationGlowView.margin
        guard self.window != nil, exteriorSize.width > margin * 2.0, exteriorSize.height > margin * 2.0, interiorSize.width > 0.0, interiorSize.height > 0.0 else {
            return
        }
        let fieldRect = CGRect(origin: CGPoint(x: margin, y: margin), size: CGSize(width: exteriorSize.width - margin * 2.0, height: exteriorSize.height - margin * 2.0))

        let scale = UIScreenScale
        let model = self.model
        let cornerRadius = self.cornerRadius
        let colors = self.colors
        let isDark = self.isDark

        func renderPass(layer: MetalEngineSubjectLayer, size: CGSize, fieldRect: CGRect, offset: CGPoint, pass: Int) {
            let renderSize = RenderSize(width: max(1, Int(ceil(size.width * scale))), height: max(1, Int(ceil(size.height * scale))))
            var uniforms = model.uniforms(fieldRect: fieldRect, cornerRadius: cornerRadius, boundsSize: size, renderSize: CGSize(width: CGFloat(renderSize.width), height: CGFloat(renderSize.height)), colors: colors, isDark: isDark, pass: pass)
            // The wave's origin is kept in this view.
            uniforms.waveOrigin -= SIMD2<Float>(Float(offset.x), Float(offset.y))
            // Rendered on every frame while visible, so a surface of its own is the cheapest place for it.
            let spec = RenderLayerSpec(size: renderSize, edgeInset: 0, prefersDedicatedSurface: true)
            context.renderToLayer(spec: spec, state: ChatInputDictationGlowRenderState.self, layer: layer, commands: { encoder, placement in
                let effectiveRect = placement.effectiveRect
                var rect = SIMD4<Float>(Float(effectiveRect.minX), Float(effectiveRect.minY), Float(effectiveRect.width), Float(effectiveRect.height))
                encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
                var uniforms = uniforms
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ChatInputDictationGlowUniforms>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            })
        }

        renderPass(layer: self.exteriorLayer, size: exteriorSize, fieldRect: fieldRect, offset: CGPoint(), pass: 0)
        renderPass(layer: self.interiorLayer, size: interiorSize, fieldRect: CGRect(origin: CGPoint(), size: interiorSize), offset: fieldRect.origin, pass: 1)
    }
}
