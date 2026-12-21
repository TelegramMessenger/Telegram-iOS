import UIKit
import DualRoundVideoModel
import DualRoundVideoRendering
import Metal
import CoreImage
import ImageIO

/// Live preview of a dual round video. Every frame is rendered by the same `DualRoundVideoCompositor` that
/// writes the file (camera frames + `DualRoundVideoLayoutAnimator` at display-link time), so the screen and
/// the recorded message match pixel for pixel — glass lenses, jelly, the swap orbit and the sticker flip.
/// The recording progress (UI only) is an arc under the circle, drawn by the camera screen.
///
/// Telegram counterpart: `previewContainerView` + `mainPreviewView` / `additionalPreviewView`
/// + `RecordingProgressView` inside `VideoMessageCameraScreen`.
@available(iOS 17.0, *)
final class DualRoundVideoPreviewView: UIView, DualRoundVideoPreviewSink {
    override class var layerClass: AnyClass {
        return CAMetalLayer.self
    }

    private var metalLayer: CAMetalLayer {
        return self.layer as! CAMetalLayer
    }

    private let device = MTLCreateSystemDefaultDevice()
    private lazy var commandQueue = self.device?.makeCommandQueue()

    private weak var animator: DualRoundVideoLayoutAnimator?
    private var compositor: DualRoundVideoCompositor?
    private var pictures: (() -> DualRoundVideoLivePictures)?
    /// Draws the usual frame, one camera's circle at rest, in one pass from the camera's buffer (`tick`).
    private lazy var directRenderer: DualRoundVideoDirectRenderer? = self.device.flatMap { DualRoundVideoDirectRenderer(device: $0) }
    private var stats: DualRoundVideoRecordingStats?
    private var displayLink: CADisplayLink?
    private let frameLock = NSLock()
    private var hasNewFrame = false
    /// Last layout handed to the render queue (main thread).
    private var scheduledLayout: DualRoundVideoLayout?
    private(set) var currentLayout: DualRoundVideoLayout?

    /// Frames are encoded off the main thread (building the Core Image graph and waiting for a drawable must
    /// never stall gestures); at most one frame is in flight — when the GPU is behind, frames are dropped
    /// instead of queued, so the picture never lags behind the finger.
    private let renderQueue = DispatchQueue(label: "dual-round-video.preview", qos: .userInteractive)
    private let renderLock = NSLock()
    private var renderInFlight = false

    /// Frozen: no rendering (and no display-link ticks) — from the moment recording stops, the last frame
    /// stays on screen until the recorded message takes its place.
    var isRenderingPaused = false {
        didSet {
            self.displayLink?.isPaused = self.isRenderingPaused
            self.stats?.refreshesPaused()
            if !self.isRenderingPaused {
                self.scheduledLayout = nil
            }
        }
    }

    private static let placeholderImages: [DualCameraPosition: CIImage] = {
        guard let image = CameraLastFrames.plain(width: 64, height: 64, draw: { context in
            context.setFillColor(red: 0.16, green: 0.17, blue: 0.19, alpha: 1.0)
            context.fill(CGRect(x: 0.0, y: 0.0, width: 64.0, height: 64.0))
        }) else {
            return [:]
        }
        return [.front: image, .back: image]
    }()

    /// Drawn this much sharper than its own size needs: it sits in something scaled up (the paywall's phone), and is
    /// drawn for what shows on the screen.
    var resolutionScale: CGFloat = 1.0 {
        didSet {
            self.setNeedsLayout()
        }
    }
    /// Told once (main thread) when its next picture is drawn, so on the screen at the refresh it was drawn for: a second
    /// picture of the circle takes over from the first only then (until it has drawn, it is empty).
    var onNextFramePresented: (() -> Void)?

    /// Tap on a circle (PiP: swap). Dragging the PiP must make it fail (see the camera screen).
    private(set) lazy var tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.handleTap(_:)))

    /// The main camera's own picture is drawn for the first time (main thread; nothing but stand-ins until then).
    var onFirstLivePicture: (() -> Void)?
    private(set) var hasLivePicture = false
    /// What the preview is doing, for the log line of a camera that never shows (main thread): whether its display link
    /// runs, whether it is in a window with a drawable, whether a frame is being drawn, which cameras' pictures it has.
    var stateDescription: String {
        self.renderLock.lock()
        let inFlight = self.renderInFlight
        self.renderLock.unlock()
        let link = self.displayLink.map { $0.isPaused ? "paused" : "running" } ?? "none"
        let drawableSize = self.metalLayer.drawableSize
        let cameras = (self.pictures?().images.keys).map { keys in keys.map { $0 == .front ? "front" : "back" }.sorted() } ?? []
        let leftCamera = self.currentLayout.map { $0.leftCamera == .front ? "front" : "back" } ?? "-"
        return "preview: live picture \(self.hasLivePicture), link \(link), window \(self.window != nil), drawable \(Int(drawableSize.width))x\(Int(drawableSize.height)), compositor \(self.compositor != nil), drawing \(inFlight), paused \(self.isRenderingPaused), pictures \(cameras.isEmpty ? "none" : cameras.joined(separator: "+")), main camera \(leftCamera)"
    }

    var onPipTap: (() -> Void)?
    var onMainTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.backgroundColor = .clear
        self.metalLayer.device = self.device
        self.metalLayer.pixelFormat = .bgra8Unorm
        self.metalLayer.framebufferOnly = false
        self.metalLayer.isOpaque = false
        self.metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        self.metalLayer.contentsScale = self.traitCollection.displayScale
        self.registerForTraitChanges([UITraitDisplayScale.self]) { (self: DualRoundVideoPreviewView, _) in
            self.metalLayer.contentsScale = self.traitCollection.displayScale
        }

        self.addGestureRecognizer(self.tapRecognizer)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.displayLink?.invalidate()
    }

    /// `pictures`: the cameras' latest pictures, with their frames as the cameras gave them while a picture is its frame's
    /// own (`DualRoundVideoPipeline.latestPictures()`); `stats`: where its pictures are counted.
    func attach(animator: DualRoundVideoLayoutAnimator, compositor: DualRoundVideoCompositor, stats: DualRoundVideoRecordingStats, pictures: @escaping () -> DualRoundVideoLivePictures) {
        self.animator = animator
        self.compositor = compositor
        self.pictures = pictures
        self.stats = stats
        self.startDisplayLink()
    }

    /// A state change just means "render the animator from now on".
    func drive(_ animator: DualRoundVideoLayoutAnimator) {
        self.animator = animator
        self.startDisplayLink()
    }

    // MARK: DualRoundVideoPreviewSink (capture queue)

    func cameraFrameDidArrive() {
        self.frameLock.lock()
        self.hasNewFrame = true
        self.frameLock.unlock()
    }

    // MARK: Rendering

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window == nil {
            self.displayLink?.invalidate()
            self.displayLink = nil
        } else if self.animator != nil {
            self.startDisplayLink()
        }
    }

    private func startDisplayLink() {
        guard self.displayLink == nil, self.window != nil || self.superview != nil else {
            return
        }
        let link = CADisplayLink(target: DisplayLinkTarget(self), selector: #selector(DisplayLinkTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.isPaused = self.isRenderingPaused
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = self.traitCollection.displayScale * self.resolutionScale
        let size = CGSize(width: (self.bounds.width * scale).rounded(), height: (self.bounds.height * scale).rounded())
        if self.metalLayer.drawableSize != size, size.width > 0.0 {
            self.metalLayer.contentsScale = scale
            self.metalLayer.drawableSize = size
            self.scheduledLayout = nil
        }
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard let animator = self.animator else {
            return
        }
        self.stats?.refreshed(at: link.timestamp)
        let layout = animator.layout(at: link.targetTimestamp)
        self.currentLayout = layout
        guard !self.isRenderingPaused else {
            return
        }
        self.frameLock.lock()
        let newFrame = self.hasNewFrame
        self.frameLock.unlock()
        guard newFrame || layout != self.scheduledLayout else {
            return
        }
        guard let compositor = self.compositor, let queue = self.commandQueue, self.metalLayer.drawableSize.width > 0.0 else {
            return
        }
        self.renderLock.lock()
        let busy = self.renderInFlight
        if !busy {
            self.renderInFlight = true
        }
        self.renderLock.unlock()
        guard !busy else {
            // Still encoding the previous frame: try again on the next tick.
            self.stats?.previewSkipped()
            return
        }
        self.frameLock.lock()
        self.hasNewFrame = false
        self.frameLock.unlock()
        // The pictures and the frames they are from, read together.
        let live = self.pictures?() ?? DualRoundVideoLivePictures()
        let images = self.currentImages(live: live.images)
        // One camera's circle at rest, its picture as the camera gave it: one pass straight from the camera's buffer,
        // where the compositor makes three through Core Image for the same picture (on an iPhone XS 0.75 ms of the GPU
        // a frame against 5.7).
        var direct: (renderer: DualRoundVideoDirectRenderer, frame: DualRoundVideoCameraFrame, camera: DualCameraPosition)?
        if let renderer = self.directRenderer, let camera = DualRoundVideoDirectRenderer.camera(drawing: layout, images: images, frames: live.frames), let frame = live.frames[camera] {
            direct = (renderer, frame, camera)
        }
        self.scheduledLayout = layout
        let layer = self.metalLayer
        // Shown exactly at the refresh the layout was computed for: even frame pacing, so motion never judders.
        let presentationTime = link.targetTimestamp
        let stats = self.stats
        if !self.hasLivePicture, live.images[layout.leftCamera] != nil {
            self.hasLivePicture = true
            self.onFirstLivePicture?()
        }
        let isLive = self.hasLivePicture
        let presented = self.onNextFramePresented
        self.onNextFramePresented = nil
        self.renderQueue.async { [weak self] in
            var rendered = false
            let start = CACurrentMediaTime()
            if let commandBuffer = queue.makeCommandBuffer(), let drawable = layer.nextDrawable() {
                let encodingStart = CACurrentMediaTime()
                stats?.add(.drawable, encodingStart - start)
                let isDrawnDirectly = direct.map { $0.renderer.render(frame: $0.frame, layout: layout, camera: $0.camera, to: drawable.texture, commandBuffer: commandBuffer) } ?? false
                if !isDrawnDirectly {
                    compositor.render(images: images, layout: layout, to: drawable.texture, commandBuffer: commandBuffer)
                }
                commandBuffer.present(drawable, atTime: presentationTime)
                if let stats {
                    commandBuffer.addCompletedHandler { buffer in
                        stats.add(.previewGPU, buffer.gpuEndTime - buffer.gpuStartTime)
                    }
                }
                if let presented {
                    commandBuffer.addCompletedHandler { _ in
                        DispatchQueue.main.async(execute: presented)
                    }
                }
                commandBuffer.commit()
                stats?.add(.preview, CACurrentMediaTime() - encodingStart)
                stats?.reached(.previewFrame)
                if isLive {
                    stats?.reached(.livePicture)
                }
                rendered = true
            }
            self?.finishRender()
            if !rendered {
                DispatchQueue.main.async {
                    self?.scheduledLayout = nil
                    // (Told with the next one that does get drawn.)
                    if let presented, self?.onNextFramePresented == nil {
                        self?.onNextFramePresented = presented
                    }
                }
            }
        }
    }

    /// When each camera's first picture came (main thread): from then on it dissolves in over what stood in for it.
    private var liveSince: [DualCameraPosition: CFTimeInterval] = [:]
    /// Going on after a stop: the pictures it stopped on, which stand in until each camera gives a new one.
    private var stoppedOn: [DualCameraPosition: CIImage] = [:]

    /// The recording goes on: each camera's new pictures dissolve in over the one it stopped on, when they come (the
    /// cameras start up again), instead of replacing it in a frame.
    func warmUp(from pictures: [DualCameraPosition: CIImage]) {
        self.stoppedOn = pictures
        self.liveSince = [:]
    }
    private static let warmUpDissolve = 0.35

    /// A camera that hasn't delivered yet never leaves its circle empty. Starting up, it shows its last picture
    /// from the time before, small and blurred, as Telegram does (so the circle comes out of the button with a
    /// picture, not a dark disc); a single-camera device switching over shows the other camera's picture; failing
    /// both, a dark glass disc. Its first pictures then dissolve in over that instead of replacing it in one frame.
    private func currentImages(live: [DualCameraPosition: CIImage], at now: CFTimeInterval = CACurrentMediaTime()) -> [DualCameraPosition: CIImage] {
        var images = live
        for camera in DualCameraPosition.allCases {
            let stoppedOn = self.stoppedOn[camera]
            let standIn = (self.liveSince[camera] == nil ? stoppedOn ?? CameraLastFrames.image(of: camera) : nil) ?? live[camera.other] ?? Self.placeholderImages[camera]
            // (Still the picture it stopped on: no new one yet.)
            guard let picture = live[camera], picture !== stoppedOn else {
                images[camera] = standIn
                continue
            }
            let since = self.liveSince[camera] ?? now
            self.liveSince[camera] = since
            let progress = (now - since) / Self.warmUpDissolve
            if progress < 1.0, let from = stoppedOn ?? CameraLastFrames.image(of: camera) ?? Self.placeholderImages[camera] {
                images[camera] = Self.dissolve(from: from, to: picture, progress: progress)
            } else if stoppedOn != nil {
                self.stoppedOn[camera] = nil
            }
        }
        return images
    }

    /// `before` (stretched over the picture) fading off `after`, `progress` of the way, easing out.
    static func dissolve(from before: CIImage, to after: CIImage, progress: Double) -> CIImage {
        let extent = after.extent
        let fit = CGAffineTransform(translationX: extent.minX, y: extent.minY).scaledBy(x: extent.width / before.extent.width, y: extent.height / before.extent.height).translatedBy(x: -before.extent.minX, y: -before.extent.minY)
        let left = 1.0 - progress
        let faded = before.transformed(by: fit).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0.0, y: 0.0, z: 0.0, w: CGFloat(left * left))])
        return faded.composited(over: after).cropped(to: extent)
    }

    /// What it shows at `time`, into `texture` (as big as its drawable): the genie draws it while this view
    /// waits unseen.
    func renderFrame(to texture: MTLTexture, commandBuffer: MTLCommandBuffer, at time: CFTimeInterval) {
        guard let animator = self.animator, let compositor = self.compositor else {
            return
        }
        compositor.render(images: self.currentImages(live: self.pictures?().images ?? [:]), layout: animator.layout(at: time), to: texture, commandBuffer: commandBuffer)
    }

    private func finishRender() {
        self.renderLock.lock()
        self.renderInFlight = false
        self.renderLock.unlock()
    }

    // MARK: Gestures

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard let layout = self.currentLayout else {
            return
        }
        let point = recognizer.location(in: self)
        // The view is the canvas; the layout is in the circle's square in its middle.
        let square = self.bounds.width / DualRoundVideoLayout.canvasScale
        let margin = square * DualRoundVideoLayout.canvasInset
        let normalized = CGPoint(x: (point.x - margin) / square, y: (point.y - margin) / square)
        for camera in layout.orderedCameras.reversed() {
            let item = layout[camera]
            guard item.alpha > 0.5 else {
                continue
            }
            if hypot(normalized.x - item.center.x, normalized.y - item.center.y) <= item.radius {
                if item.scale < 0.9 {
                    self.onPipTap?()
                } else {
                    self.onMainTap?()
                }
                return
            }
        }
    }
}

/// Breaks the CADisplayLink → target retain cycle.
@available(iOS 17.0, *)
private final class DisplayLinkTarget {
    weak var view: DualRoundVideoPreviewView?

    init(_ view: DualRoundVideoPreviewView) {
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

/// Each camera's last picture, small and blurred: its circle shows it while the camera starts up the next time
/// (Telegram keeps the same). In memory, and in the caches folder so that it outlives a relaunch.
@available(iOS 17.0, *)
enum CameraLastFrames {
    private static let lock = NSLock()
    private static var images: [DualCameraPosition: CIImage] = [:]
    private static let queue = DispatchQueue(label: "dual-round-video.last-frames", qos: .utility)

    static func image(of camera: DualCameraPosition) -> CIImage? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.images[camera]
    }

    /// Every picture that stands in for a camera (a last picture, just kept or read back, or the plain placeholder before
    /// there is any) is made here, as a bitmap of one kind: the kind `DualRoundVideoWarmUp` draws ahead, so that none
    /// needs a program of its own compiled, or its file decoded, as the circle comes out of the button (main thread).
    static func plain(width: Int, height: Int, draw: (CGContext) -> Void) -> CIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        draw(context)
        return context.makeImage().map { CIImage(cgImage: $0) }
    }

    static func plain(_ image: CGImage) -> CIImage? {
        return self.plain(width: image.width, height: image.height, draw: { context in
            context.draw(image, in: CGRect(x: 0.0, y: 0.0, width: CGFloat(image.width), height: CGFloat(image.height)))
        })
    }

    /// A kept picture, decoded here and now (not when it is first drawn).
    static func read(_ url: URL) -> CIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return self.plain(image)
    }

    /// Back from the caches folder (the host calls it as the chat opens).
    static func load() {
        self.queue.async {
            for camera in DualCameraPosition.allCases where self.image(of: camera) == nil {
                guard let image = self.read(self.url(of: camera)) else {
                    continue
                }
                self.lock.lock()
                if self.images[camera] == nil {
                    self.images[camera] = image
                }
                self.lock.unlock()
            }
        }
    }

    /// The cameras' pictures as the camera closes: shrunk, blurred and kept (off the main thread).
    static func store(_ pictures: [DualCameraPosition: CIImage], context: CIContext) {
        self.queue.async {
            for (camera, picture) in pictures {
                let extent = picture.extent
                guard extent.width > 1.0, extent.height > 1.0, extent.width.isFinite, extent.height.isFinite else {
                    continue
                }
                let scale = 72.0 / min(extent.width, extent.height)
                let small = picture.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let blurred = small.clampedToExtent().applyingGaussianBlur(sigma: 3.5).cropped(to: small.extent)
                guard let cgImage = context.createCGImage(blurred, from: blurred.extent), let image = self.plain(cgImage) else {
                    continue
                }
                self.lock.lock()
                self.images[camera] = image
                self.lock.unlock()
                try? UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.85)?.write(to: self.url(of: camera), options: .atomic)
            }
        }
    }

    private static func url(of camera: DualCameraPosition) -> URL {
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("dual-round-last-\(camera).jpg")
    }
}
