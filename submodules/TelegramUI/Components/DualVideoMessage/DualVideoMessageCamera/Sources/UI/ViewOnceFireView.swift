import UIKit
import Metal

/// The "play once" island on fire (`ViewOnceFireShaders`). The user asked for the island to catch fire ("остров прям
/// воспламенился"), to keep burning while on — "динамический градиент, как будто он горит" — and to go out again
/// ("назад тушится… с дымком"), all of it "ненавязчиво, но эффектно, лаконично"; then for it to play the same every
/// time, the right way in both directions, with inertia: "максимально причесанной, предсказуемой… с инерцией".
///
/// One value drives it all: how far the island is alight (0 out, 1 all alight), on a spring. A tap only changes where it
/// is heading — the spring keeps its speed — so a quick tap back turns the fire round where it is, carrying on a little
/// before it does. Everything else follows that value at fixed points on the way (the glyph turning as the front passes
/// its middle, the crackles, the flare over the top and its sparks, the thump once it is all alight) and the time since
/// what started it, with fixed seeds: the same tap plays the same way, every time.
///
/// The fire lies in the island's glass, under the glyph (a press swells it with the glass); the sparks and the smoke fly
/// over the island, out of the glass (a press doesn't). Both are drawn into fixed-size pictures, scaled with the island
/// as it rides and changes size — nothing is made or thrown away while it plays — and handed over as soon as drawn (the
/// glyph isn't in them: nothing has to land in the same frame as anything else).
@available(iOS 17.0, *)
final class ViewOnceFire {
    /// The glyph turns: on as the climbing fire passes its middle; off as soon as the fire starts going out (while the
    /// island is still in the fire's colour: white on bare glass would wash out) — only ever the way it is heading, so
    /// a tap back, carried on a little by the spring, never turns it twice.
    var onGlyph: ((Bool) -> Void)?
    /// A crackle as the fire climbs (how strong).
    var onCrackle: ((CGFloat) -> Void)?
    /// All alight: a soft thump.
    var onAlight: (() -> Void)?

    /// The spring: quicker to catch than to go out (fire takes, then dies down); a tap gives it a push its way.
    private static let catchStiffness = 7.5
    private static let outStiffness = 6.0
    private static let push = 2.0
    private static let glyphOn: CGFloat = 0.45
    private static let glyphOff: CGFloat = 0.8
    private static let sparksAt: CGFloat = 0.7
    private static let alightAt: CGFloat = 0.9
    private static let crackles: [(at: CGFloat, intensity: CGFloat)] = [(0.12, 0.24), (0.27, 0.32), (0.44, 0.26), (0.6, 0.34)]
    private static let sparksLife = 1.0
    private static let smokeLife = 1.8
    private static let seed: Float = 7.3
    private static let airSeed: Float = 3.1

    /// The pictures' room round the island (fractions of its side): over its top for the flare, a little round it.
    private static let fireRoom = UIEdgeInsets(top: 16.0 / 52.0, left: 6.0 / 52.0, bottom: 4.0 / 52.0, right: 6.0 / 52.0)
    /// Round the island for the sparks and the smoke, which spreads a little every way off it as it rises: over two
    /// sides over its top, more than one to either side, half of one under it — room enough for both to fade out before
    /// its edges (the shader fades all of it out there too: nothing is cut off).
    private static let airRoom = UIEdgeInsets(top: 2.4, left: 1.3, bottom: 0.5, right: 1.3)
    /// The island's side the pictures are drawn for (any other size scales them).
    private static let side: CGFloat = 52.0

    private let renderer: Renderer
    private let fire: CanvasView
    private let air: CanvasView
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    private var target: CGFloat = 0.0
    private var progress: CGFloat = 0.0
    private var velocity: CGFloat = 0.0
    private var cooling: CGFloat = 0.0
    private var flameTime: Double = 0.0
    private var clock: Double = 0.0
    private var isGlyphOn = false
    private var sparks: [Double] = []
    private var smoke: [(start: Double, amount: Float)] = []

    /// nil without Metal (the island then turns its own way: its glass and its glyph).
    init?(in glass: UIView, under glyph: UIView, island: UIView) {
        guard let renderer = Renderer.shared() else {
            return nil
        }
        self.renderer = renderer
        let scale = island.traitCollection.displayScale
        self.fire = CanvasView(device: renderer.device, size: Self.canvasSize(Self.fireRoom), scale: scale)
        // (Soft smoke and small sparks: two pixels a point is plenty.)
        self.air = CanvasView(device: renderer.device, size: Self.canvasSize(Self.airRoom), scale: scale, maxScale: 2.0)
        glass.insertSubview(self.fire, belowSubview: glyph)
        island.addSubview(self.air)
        self.layout(island: island.bounds.size)
    }

    deinit {
        self.link?.invalidate()
    }

    /// Compiles the shaders off the main thread, so the first tap catches at once.
    static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            _ = Renderer.shared()
        }
    }

    private static func canvasSize(_ room: UIEdgeInsets) -> CGSize {
        return CGSize(width: self.side * (1.0 + room.left + room.right), height: self.side * (1.0 + room.top + room.bottom))
    }

    private static func frame(_ room: UIEdgeInsets, island: CGSize) -> CGRect {
        return CGRect(x: -island.width * room.left, y: -island.height * room.top, width: island.width * (1.0 + room.left + room.right), height: island.height * (1.0 + room.top + room.bottom))
    }

    /// Round the island at its size — inside an animation block, riding and changing size with it (the pictures are
    /// scaled, never redrawn for it).
    func layout(island: CGSize) {
        self.fire.frame = Self.frame(Self.fireRoom, island: island)
        self.air.frame = Self.frame(Self.airRoom, island: island)
    }

    /// Catches (on) or goes out (off), from wherever it is now.
    func setOn(_ on: Bool) {
        let target: CGFloat = on ? 1.0 : 0.0
        guard target != self.target else {
            return
        }
        let wasOut = self.progress < 0.002 && abs(self.velocity) < 0.01 && self.target == 0.0
        self.target = target
        self.velocity += CGFloat(Self.push) * (on ? 1.0 : -1.0)
        if on, wasOut {
            // (From out, it catches the same way every time.)
            self.flameTime = 0.0
            self.cooling = 0.0
        }
        if !on, self.progress > 0.2 {
            // Smoke off what was alight, the more the more there was.
            let amount = Float(Self.smoothstep(0.2, 0.9, self.progress))
            self.smoke.append((self.clock, amount))
            if self.smoke.count > 2 {
                self.smoke.removeFirst()
            }
        }
        self.run()
    }

    private func run() {
        if self.link == nil {
            let link = CADisplayLink(target: LinkTarget(self), selector: #selector(LinkTarget.tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        self.lastTimestamp = nil
        self.link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        self.link?.isPaused = false
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard self.fire.window != nil else {
            link.isPaused = true
            return
        }
        let now = link.targetTimestamp
        // (The first frame after a tap: a frame's worth.)
        let dt = min(max(now - (self.lastTimestamp ?? (now - link.duration)), 0.0), 1.0 / 20.0)
        self.lastTimestamp = now
        self.clock += dt
        self.flameTime += dt
        self.advance(dt)
        let settled = abs(self.progress - self.target) < 0.0005 && abs(self.velocity) < 0.005
        if settled {
            self.progress = self.target
            self.velocity = 0.0
        }
        let coolingSettled = abs(self.cooling - (self.target > 0.5 ? 0.0 : 1.0)) < 0.002
        self.sparks.removeAll { self.clock - $0 > Self.sparksLife }
        self.smoke.removeAll { self.clock - $0.start > Self.smokeLife }
        let isAirborne = !self.sparks.isEmpty || !self.smoke.isEmpty

        self.drawFire()
        self.drawAir(isAirborne)

        if !settled || !coolingSettled || isAirborne {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        } else if self.target > 0.5 {
            // All alight: it burns on — slowly, at a low frame rate.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 24.0, maximum: 30.0, preferred: 30.0)
        } else {
            link.isPaused = true
        }
    }

    /// The spring (exact for any step: critically damped), the cooling following where it is heading, and what happens at
    /// fixed points on the way.
    private func advance(_ dt: Double) {
        let before = self.progress
        let stiffness = self.target > 0.5 ? Self.catchStiffness : Self.outStiffness
        let x0 = Double(self.progress - self.target)
        let v0 = Double(self.velocity)
        let b = v0 + stiffness * x0
        let decay = exp(-stiffness * dt)
        self.progress = self.target + CGFloat((x0 + b * dt) * decay)
        self.velocity = CGFloat((v0 - stiffness * b * dt) * decay)
        let cool: CGFloat = self.target > 0.5 ? 0.0 : 1.0
        self.cooling += (cool - self.cooling) * CGFloat(1.0 - exp(-dt / 0.07))

        let p = self.progress
        if self.target > 0.5, !self.isGlyphOn, p >= Self.glyphOn {
            self.isGlyphOn = true
            self.onGlyph?(true)
        } else if self.target < 0.5, self.isGlyphOn, p <= Self.glyphOff {
            self.isGlyphOn = false
            self.onGlyph?(false)
        }
        guard self.target > 0.5, p > before else {
            return
        }
        for crackle in Self.crackles where before < crackle.at && p >= crackle.at {
            self.onCrackle?(crackle.intensity)
        }
        if before < Self.sparksAt, p >= Self.sparksAt {
            self.sparks.append(self.clock)
            if self.sparks.count > 2 {
                self.sparks.removeFirst()
            }
        }
        if before < Self.alightAt, p >= Self.alightAt {
            self.onAlight?()
        }
    }

    private func drawFire() {
        let visible = self.progress > 0.0005 || self.target > 0.5
        guard visible else {
            if !self.fire.isHidden {
                // (A clear picture before it goes, so that it never comes back showing an old one.)
                self.renderer.clear(self.fire)
                self.fire.isHidden = true
            }
            return
        }
        let size = Self.canvasSize(Self.fireRoom)
        let radius = Self.side / 2.0
        let center = CGPoint(x: Self.side * Self.fireRoom.left + radius, y: Self.side * Self.fireRoom.top + radius)
        var uniforms = FireUniforms(
            size: SIMD2(Float(size.width), Float(size.height)),
            center: SIMD2(Float(center.x), Float(center.y)),
            radius: Float(radius),
            edge: 0.36,
            front: Float(-0.3 + 1.75 * self.progress),
            cooling: Float(self.cooling),
            time: Float(self.flameTime),
            seed: Self.seed
        )
        self.renderer.draw(self.fire, pipeline: self.renderer.fire, uniforms: &uniforms)
        self.fire.isHidden = false
    }

    private func drawAir(_ isAirborne: Bool) {
        guard isAirborne else {
            if !self.air.isHidden {
                self.renderer.clear(self.air)
                self.air.isHidden = true
            }
            return
        }
        let size = Self.canvasSize(Self.airRoom)
        let radius = Self.side / 2.0
        let center = CGPoint(x: Self.side * Self.airRoom.left + radius, y: Self.side * Self.airRoom.top + radius)
        var sparks = SIMD2<Float>(-1.0, -1.0)
        var smoke = SIMD2<Float>(-1.0, -1.0)
        var amount = SIMD2<Float>(0.0, 0.0)
        for (index, start) in self.sparks.enumerated() {
            sparks[index] = Float(self.clock - start)
        }
        for (index, wisp) in self.smoke.enumerated() {
            smoke[index] = Float(self.clock - wisp.start)
            amount[index] = wisp.amount
        }
        var uniforms = AirUniforms(
            size: SIMD2(Float(size.width), Float(size.height)),
            center: SIMD2(Float(center.x), Float(center.y)),
            radius: Float(radius),
            seed: Self.airSeed,
            sparks: sparks,
            smoke: smoke,
            amount: amount
        )
        self.renderer.draw(self.air, pipeline: self.renderer.air, uniforms: &uniforms)
        self.air.isHidden = false
    }

    private static func smoothstep(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(max((x - a) / (b - a), 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    // MARK: Drawing

    /// Layout must match `FireUniforms` in the shader source (40 bytes).
    private struct FireUniforms {
        var size: SIMD2<Float>
        var center: SIMD2<Float>
        var radius: Float
        var edge: Float
        var front: Float
        var cooling: Float
        var time: Float
        var seed: Float
    }

    /// Layout must match `AirUniforms` in the shader source (48 bytes).
    private struct AirUniforms {
        var size: SIMD2<Float>
        var center: SIMD2<Float>
        var radius: Float
        var seed: Float
        var sparks: SIMD2<Float>
        var smoke: SIMD2<Float>
        var amount: SIMD2<Float>
    }

    /// A picture of a fixed size, scaled to the view (it is laid out round the island, at the island's size).
    private final class CanvasView: UIView {
        override class var layerClass: AnyClass {
            return CAMetalLayer.self
        }

        var metalLayer: CAMetalLayer {
            return self.layer as! CAMetalLayer
        }

        /// Frames handed to the GPU and not drawn yet: never more than two (a third would wait for a drawable).
        let inFlight = DispatchSemaphore(value: 2)

        /// The picture's pixels a point: the screen's (`scale`, at first), at most `maxScale`.
        init(device: MTLDevice, size: CGSize, scale: CGFloat, maxScale: CGFloat = .greatestFiniteMagnitude) {
            super.init(frame: CGRect(origin: .zero, size: size))
            self.isUserInteractionEnabled = false
            self.backgroundColor = .clear
            self.isHidden = true
            self.metalLayer.device = device
            self.metalLayer.pixelFormat = .bgra8Unorm
            self.metalLayer.isOpaque = false
            self.metalLayer.framebufferOnly = true
            self.metalLayer.maximumDrawableCount = 3
            self.setScale(min(scale, maxScale), size: size)
            // (Moved to a screen of another scale.)
            self.registerForTraitChanges([UITraitDisplayScale.self]) { (self: CanvasView, _) in
                self.setScale(min(self.traitCollection.displayScale, maxScale), size: size)
            }
        }

        private func setScale(_ scale: CGFloat, size: CGSize) {
            self.metalLayer.contentsScale = scale
            self.metalLayer.drawableSize = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        }

        required init?(coder: NSCoder) {
            fatalError()
        }
    }

    private final class Renderer {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let fire: MTLRenderPipelineState
        let air: MTLRenderPipelineState

        private init(device: MTLDevice, queue: MTLCommandQueue, fire: MTLRenderPipelineState, air: MTLRenderPipelineState) {
            self.device = device
            self.queue = queue
            self.fire = fire
            self.air = air
        }

        private static let lock = NSLock()
        private static var cached: Renderer?
        private static var failed = false

        static func shared() -> Renderer? {
            self.lock.lock()
            defer { self.lock.unlock() }
            if let cached = self.cached {
                return cached
            }
            guard !self.failed, let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
                return nil
            }
            do {
                let library = try device.makeLibrary(source: ViewOnceFireShaders.source, options: nil)
                func pipeline(_ fragment: String) throws -> MTLRenderPipelineState {
                    let descriptor = MTLRenderPipelineDescriptor()
                    descriptor.vertexFunction = library.makeFunction(name: "fireVertex")
                    descriptor.fragmentFunction = library.makeFunction(name: fragment)
                    descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                    return try device.makeRenderPipelineState(descriptor: descriptor)
                }
                let renderer = Renderer(device: device, queue: queue, fire: try pipeline("fireFragment"), air: try pipeline("airFragment"))
                self.cached = renderer
                return renderer
            } catch {
                self.failed = true
                NSLog("[ViewOnceFire] shader/pipeline error: \(error)")
                return nil
            }
        }

        /// One picture, handed over as soon as it is drawn (nothing waits for it).
        func draw<U: BitwiseCopyable>(_ view: CanvasView, pipeline: MTLRenderPipelineState?, uniforms: inout U) {
            guard view.inFlight.wait(timeout: .now()) == .success else {
                return
            }
            guard let drawable = view.metalLayer.nextDrawable(), let buffer = self.queue.makeCommandBuffer() else {
                view.inFlight.signal()
                return
            }
            let inFlight = view.inFlight
            buffer.addCompletedHandler { _ in
                inFlight.signal()
            }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
                buffer.commit()
                return
            }
            if let pipeline {
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<U>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
        }

        func clear(_ view: CanvasView) {
            var nothing: Float = 0.0
            self.draw(view, pipeline: nil, uniforms: &nothing)
        }
    }

    private final class LinkTarget {
        weak var fire: ViewOnceFire?

        init(_ fire: ViewOnceFire) {
            self.fire = fire
        }

        @objc func tick(_ link: CADisplayLink) {
            if let fire = self.fire {
                fire.tick(link)
            } else {
                link.invalidate()
            }
        }
    }
}
