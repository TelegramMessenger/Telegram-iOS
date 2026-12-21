import Foundation
import TelegramCore
import DeviceModel
import DualRoundVideoModel
import DualRoundVideoRendering
import AVFoundation
import CoreImage
import Metal
import QuartzCore

/// Told when a new camera frame is available (capture queue). The preview then renders
/// `latestImages()` through the same compositor as the recording.
public protocol DualRoundVideoPreviewSink: AnyObject {
    func cameraFrameDidArrive()
}

/// The cameras' latest pictures, with the frames those that are a frame's own came from (`latestPictures()`).
public struct DualRoundVideoLivePictures {
    public var images: [DualCameraPosition: CIImage]
    public var frames: [DualCameraPosition: DualRoundVideoCameraFrame]

    public init(images: [DualCameraPosition: CIImage] = [:], frames: [DualCameraPosition: DualRoundVideoCameraFrame] = [:]) {
        self.images = images
        self.frames = frames
    }
}

/// Glue between capture, layout animation, compositing and writing.
/// UI talks only to this object: `setState(_:spring:)`, `startRecording`, `stopRecording`.
public final class DualRoundVideoPipeline {
    /// The message's canvas: a 480px circle with room around it for shapes that bulge past it.
    public static let outputSide = Int((480.0 * DualRoundVideoLayout.canvasScale / 16.0).rounded()) * 16
    /// Frames a second in the file: the clock camera's, one each. The motion between them is the player's: it draws
    /// the layout at its own rate.
    public static let frameRate = 30
    /// Where the two sides sit in the file's frame.
    public static let frameGeometry = DualRoundVideoFrameGeometry.standard

    public let source: DualCameraSource
    public let animator: DualRoundVideoLayoutAnimator
    public private(set) var state: DualRoundVideoState
    public weak var previewSink: DualRoundVideoPreviewSink?

    /// Called on main queue with the recorded duration (throttled to frames).
    public var onDurationUpdated: ((Double) -> Void)?
    /// A reaction shown with a gesture while recording (main queue): play it live.
    public var onReaction: ((DualRoundVideoReaction) -> Void)?
    /// While recording, the voice's loudness, 0…1 (-50…-10 dBFS: the loudest moment of every 1/30 s), main queue.
    public var onAudioLevel: ((CGFloat) -> Void)?
    /// The part being recorded can't be written (main queue, once a part): its writer would not start, or failed on
    /// the way (the encoder, the disk). What it holds is lost; the screen ends the take and says so.
    public var onWriterFailed: (() -> Void)?
    /// The camera's session was taken away or failed (on any thread).
    public var onCaptureInterrupted: (() -> Void)?
    /// Where the recording's files go (the temporary directory; a test points it at one that isn't there).
    public var fileDirectory: URL = FileManager.default.temporaryDirectory
    /// Capture queue: the failure of this part was told.
    private var didReportWriterFailure = false
    /// Capture queue: the loudest so far in this 1/30 s, and when it was last told.
    private var levelPeak: Float = 0.0
    private var levelReported: Double = 0.0

    /// A finished message.
    public struct Recording {
        public let url: URL?
        public let duration: Double
        public let hasAlpha: Bool
        /// The outline over the message's time.
        public let shapes: DualRoundVideoShapeTimeline
        /// Reactions shown while recording, at their moments in the message.
        public let reactions: [DualRoundVideoReaction]
        /// When its picture is turning over (a single camera's flip), in the message's time.
        public let flips: [ClosedRange<Double>]
        /// What the message carries: the layout's inputs (this part's, in its own time), its reactions and flips.
        public let metadata: DualRoundVideoMetadata
    }

    /// Every input the layout took since the pipeline was made, mapped onto each part's time (each part is a
    /// segment of its own, at file offset 0: parts are joined later, like their shape timelines).
    private let inputRecorder: DualRoundVideoInputRecorder
    /// Capture queue: where this part's inputs begin in the recorder's, once its first frame is written.
    private var partInputsStart: Int?
    /// Capture queue: the part is a resumed one; the layout settles on its state before its first frame.
    private var isResumedPart = false
    /// The state was dual at some moment (main queue).
    private var hadDual: Bool

    /// Shared by the writer (capture queue) and the live preview (main queue); CIContext is thread-safe.
    public let compositor = DualRoundVideoCompositor(outputSide: DualRoundVideoPipeline.outputSide)
    private let delegateProxy = DelegateProxy()
    private let imagesLock = NSLock()
    private var images: [DualCameraPosition: CIImage] = [:]
    private var frames: [DualCameraPosition: DualRoundVideoCameraFrame] = [:]
    /// Capture queue: draws the file's frame in one Metal pass from the cameras' buffers where it can
    /// (`DualRoundVideoDirectRenderer.renderSides`), made with the first frame written. Nil without Metal.
    private lazy var fileRenderer: (renderer: DualRoundVideoDirectRenderer, queue: MTLCommandQueue)? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let renderer = DualRoundVideoDirectRenderer(device: device) else {
            return nil
        }
        return (renderer, queue)
    }()

    /// Latest frame of each camera (thread-safe).
    public func latestImages() -> [DualCameraPosition: CIImage] {
        self.imagesLock.lock()
        defer { self.imagesLock.unlock() }
        return self.images
    }

    /// Each camera's latest picture (`latestImages()`) and, while that picture is its frame's own with no mask or effect
    /// on it, the frame as the camera gave it: the preview draws such a picture in one pass from the buffer
    /// (`DualRoundVideoDirectRenderer`). Read together, so that no frame lands between the two. Thread-safe.
    public func latestPictures() -> DualRoundVideoLivePictures {
        self.imagesLock.lock()
        defer { self.imagesLock.unlock() }
        return DualRoundVideoLivePictures(images: self.images, frames: self.frames)
    }

    private var writer: RoundVideoWriter?
    private let withAudio: Bool
    /// Capture queue: once recording stops, frames reach neither the preview nor the file, so the last
    /// picture on screen is exactly the last one written (the player then takes over seamlessly).
    private var isFrozen = false
    /// Capture queue: the recording is paused. The part so far is finished into its file, as a stop does, but the cameras
    /// go on and their pictures still reach the screen (and the paywall's live circles): nothing is recorded, that is all.
    private var isPaused = false
    /// Capture queue: when each camera last gave a picture that was taken (the writer is clocked by a live camera)…
    private var lastFrameTimes: [DualCameraPosition: Double] = [:]
    /// …and when it last delivered a frame at all, taken or skipped while it starts up: a gap between those is a
    /// camera that went quiet.
    private var lastDeliveries: [DualCameraPosition: Double] = [:]
    /// The file has its first frame; the first camera frame of the recording (capture queue).
    private var hasWrittenFrame = false
    private var firstFrameTime: Double?
    /// The microphone has given sound since the capture (re)started (capture queue), and how long the file waits for it
    /// after the first picture.
    private var hasSound = false
    private static let soundWait = 2.0

    static func waitsForSound(withAudio: Bool, hasSound: Bool, sinceFirstPicture: Double) -> Bool {
        return withAudio && !hasSound && sinceFirstPicture < self.soundWait
    }

    /// The cameras that have given a picture since the capture (re)started (capture queue): a part recorded after
    /// a stop begins with new pictures, never the ones the stop froze.
    private var freshCameras: Set<DualCameraPosition> = []
    /// Each camera starting up since the capture (re)started (capture queue).
    private var startUps: [DualCameraPosition: DualCameraStartUp] = [:]
    /// Shapes picked so far (host time, main queue); the finished message gets them in its own time.
    private var shapePicks: [DualRoundVideoShapeTimeline.Pick] = []
    /// Reactions so far (host time, main queue), likewise.
    private var reactions: [DualRoundVideoReaction] = []
    /// When the circle turned over (host time, main queue), likewise.
    private var flips: [ClosedRange<Double>] = []
    /// Small pictures of the part being recorded, as the file gets them (capture queue): the preview's strip of frames
    /// has them the moment the recording stops, not once the file is written and read back. A few a second at first,
    /// fewer as it goes on (never more than `thumbnailLimit`), each the biggest square inside the outline it has then.
    private var thumbnails: [(time: Double, image: CGImage)] = []
    private var thumbnailInterval = DualRoundVideoPipeline.thumbnailStartInterval
    private static let thumbnailStartInterval = 0.25
    private static let thumbnailLimit = 24
    /// The canvas they are drawn at (the strip's frames are 36 pt tall: the square inside a circle comes out ~120 px).
    private static let thumbnailCanvas: CGFloat = 216.0
    /// Reaction signs (hands, faces) in the visible cameras while recording.
    private let gestures = ReactionGestureDetector()
    private let masks = DualCameraMasks()
    /// What the recording costs (the preview counts its own pictures in it).
    let stats = DualRoundVideoRecordingStats()

    public var isDualSupported: Bool {
        return self.source.isDualSupported
    }

    public init(source: DualCameraSource, state: DualRoundVideoState, audio: Bool = true) {
        self.source = source
        self.state = state
        self.hadDual = state.isDualEnabled
        self.withAudio = audio && !DualCameraSourceFactory.isSynthetic(source)
        self.animator = DualRoundVideoLayoutAnimator(state: state)
        let inputRecorder = DualRoundVideoInputRecorder(initialState: state)
        self.inputRecorder = inputRecorder
        self.animator.inputObserver = { input, time in
            inputRecorder.record(input, at: time)
        }
        self.delegateProxy.pipeline = self
        source.delegate = self.delegateProxy
        source.setActiveCamera(state.mainCamera)
        self.gestures.onSign = { [weak self] detection in
            guard let self else {
                return
            }
            // (For a demo: there, not in the recording.)
            if let demoSignHandler = self.demoSignHandler {
                demoSignHandler(detection)
                return
            }
            let reaction = DualRoundVideoReaction(kind: detection.kind, time: detection.time, position: self.signPosition(detection, in: self.animator))
            self.reactions.append(reaction)
            self.onReaction?(reaction)
        }
    }

    /// A demo of the signs (the paywall's effects): main queue.
    private var demoSignHandler: ((ReactionGestureDetector.Detection) -> Void)?

    /// Signs shown to the cameras on screen go to `handler` (main queue), recording or not, whether or not they are
    /// switched on, and not into the recording; nil: as before. A paused pipeline looks for them only then.
    func demoSigns(_ handler: ((ReactionGestureDetector.Detection) -> Void)?) {
        self.demoSignHandler = handler
        self.gestures.isDemoing = handler != nil
        #if DEBUG
        self.debugSignTimer?.invalidate()
        self.debugSignTimer = nil
        let interval = UserDefaults.standard.double(forKey: "DVMDebugSign")
        if handler != nil, interval > 0.0 {
            self.debugSignTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] timer in
                guard let self else {
                    timer.invalidate()
                    return
                }
                self.gestures.onSign?(ReactionGestureDetector.Detection(kind: .like, camera: self.state.mainCamera, point: CGPoint(x: 0.5, y: 0.5), imageSize: CGSize(width: 540.0, height: 960.0), time: CACurrentMediaTime()))
            }
        }
        #endif
    }

    #if DEBUG
    /// `-DVMDebugSign <s>`: while a demo looks on, a 👍 in the middle of the picture every `<s>` seconds.
    private var debugSignTimer: Timer?
    #endif

    /// Whether gestures are looked for while recording (off: no Vision work at all).
    public var gestureReactionsEnabled: Bool {
        get {
            return self.gestures.isEnabled
        }
        set {
            self.gestures.isEnabled = newValue
        }
    }

    /// The front camera's mask, on screen and in the file alike (any queue).
    public var mask: DualCameraMask {
        get {
            return self.masks.mask
        }
        set {
            self.masks.mask = newValue
        }
    }

    /// Compiles what the masks need ahead of their use (any queue).
    func prepareMasks() {
        self.masks.prepare()
    }

    /// Records a reaction at this moment (e.g. not shown with a gesture); returns it with its host time.
    @discardableResult
    public func addReaction(_ kind: DualRoundVideoReaction.Kind, position: CGPoint) -> DualRoundVideoReaction {
        let reaction = DualRoundVideoReaction(kind: kind, time: CACurrentMediaTime(), position: position)
        self.reactions.append(reaction)
        return reaction
    }

    /// Where a detection is in the square of a circle drawn by `animator` (the recording's, or one of the paywall's): the
    /// camera's picture fills its circle (aspect-fill).
    func signPosition(_ detection: ReactionGestureDetector.Detection, in animator: DualRoundVideoLayoutAnimator) -> CGPoint {
        let layout = animator.layout(at: detection.time)
        let frame = layout[detection.camera].frame
        let size = detection.imageSize
        guard size.width > 0.0, size.height > 0.0 else {
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        let scale = max(frame.width / size.width, frame.height / size.height)
        return CGPoint(x: frame.midX + (detection.point.x - 0.5) * size.width * scale, y: frame.midY + (detection.point.y - 0.5) * size.height * scale)
    }

    public func startCapture() {
        self.stats.opened()
        self.source.startRunning()
    }

    public func stopCapture() {
        self.source.stopRunning()
    }

    /// Music from another app plays on while recording, into the message — or is paused (see `DualCameraSource`).
    public func setMusicOn(_ on: Bool) {
        self.source.setAllowsOtherAudio(on)
    }

    /// Returns what the transition will do (nil when not animated). `flipDirection`: a single camera switched by
    /// a swipe turns over that way (see `DualRoundVideoLayoutAnimator.setState`).
    @discardableResult
    public func setState(_ state: DualRoundVideoState, animated: Bool, flipDirection: CGPoint? = nil) -> DualRoundVideoTransition? {
        #if DEBUG
        // `-DVMDebugStall 0.4`: the capture hitches for that long as the camera changes (as a busy phone's may), to
        // check that the cameras' pictures come back after it.
        let stall = UserDefaults.standard.double(forKey: "DVMDebugStall")
        if stall > 0.0, state.mainCamera != self.state.mainCamera {
            self.source.queue.async {
                DebugLog.print("capture stalled for \(stall) s")
                Thread.sleep(forTimeInterval: stall)
            }
        }
        #endif
        self.state = state
        if state.isDualEnabled {
            self.hadDual = true
        }
        let choreography = self.animator.setState(state, animated: animated, flipDirection: flipDirection)
        self.source.setActiveCamera(state.mainCamera)
        if let choreography, choreography.kind == .flip {
            let start = CACurrentMediaTime() + choreography.startDelay
            self.flips.append(start ... start + DualRoundVideoLayoutAnimator.flipDuration)
        }
        return choreography
    }

    /// The message's shape (morphs on screen and in the file alike).
    /// `animated` false: the message starts in `shape` (it is in the file from its first frame).
    public func setShape(_ shape: DualRoundVideoShape, animated: Bool = true) {
        let now = CACurrentMediaTime()
        self.animator.setShape(shape, animated: animated, at: now)
        // (Picked long before the file starts, its morph is long over by its first frame.)
        self.shapePicks.append(DualRoundVideoShapeTimeline.Pick(time: animated ? now : now - 60.0, shape: shape))
    }

    // MARK: PiP corners (the finger drags the small circle to any corner, it snaps there)

    /// Returns the PiP's centre (square coordinates, y down), or nil when it can't be dragged now.
    public func beginPipDrag() -> CGPoint? {
        return self.animator.beginPipDrag()
    }

    public func updatePipDrag(center: CGPoint) {
        self.animator.updatePipDrag(center: center)
    }

    /// `velocity`: square sides per second (y down). Returns the corner it snaps into.
    @discardableResult
    public func endPipDrag(velocity: CGPoint) -> DualRoundVideoCorner {
        return self.animator.endPipDrag(velocity: velocity)
    }

    // MARK: Recording

    public func startRecording() {
        let url = self.fileDirectory.appendingPathComponent("dual-round-\(UUID().uuidString).mp4")
        self.source.queue.async {
            // Once per pipeline: a second call (e.g. the screen re-appearing) must not orphan the recording, nor start
            // one while it is paused.
            guard self.writer == nil, !self.isFrozen, !self.isPaused else {
                return
            }
            self.isResumedPart = false
            self.partInputsStart = nil
            self.resetThumbnails()
            self.writer = self.makeWriter(url: url)
        }
    }

    /// The part's writer (capture queue); nil, logged and told (`onWriterFailed`) when it would not start.
    private func makeWriter(url: URL) -> RoundVideoWriter? {
        self.didReportWriterFailure = false
        self.stats.beginPart()
        do {
            return try RoundVideoWriter(url: url, geometry: Self.frameGeometry, audio: self.withAudio)
        } catch {
            self.reportWriterFailure(error)
            return nil
        }
    }

    /// Tells the screen, once a part, that the part can't be written; the log has the error's domain and code (in
    /// release builds too: a lost take leaves a trace).
    private func reportWriterFailure(_ error: Error?) {
        guard !self.didReportWriterFailure else {
            return
        }
        self.didReportWriterFailure = true
        let nsError = error.map { $0 as NSError }
        Logger.shared.log("DualVideoMessageCamera", "writer failed: \(nsError?.domain ?? "no error") \(nsError?.code ?? 0)")
        DispatchQueue.main.async {
            self.onWriterFailed?()
        }
    }

    /// Goes on after a stop, into a file of its own (the next part of the message), from the next pictures the
    /// cameras give (the caller starts the capture again).
    public func resumeRecording() {
        let url = self.fileDirectory.appendingPathComponent("dual-round-\(UUID().uuidString).mp4")
        self.source.queue.async {
            guard self.writer == nil, self.isFrozen else {
                return
            }
            self.isFrozen = false
            self.isResumedPart = true
            self.partInputsStart = nil
            self.hasWrittenFrame = false
            self.firstFrameTime = nil
            self.hasSound = false
            self.freshCameras = []
            self.startUps = [:]
            self.lastFrameTimes = [:]
            self.lastDeliveries = [:]
            self.resetThumbnails()
            self.writer = self.makeWriter(url: url)
        }
    }

    /// Finishes the file; `nil` when nothing was written. `thumbnails` first (main queue), at once: small pictures of the
    /// part, seconds into it — the file is still being written then.
    public func stopRecording(thumbnails: (([(time: Double, image: CGImage)]) -> Void)? = nil, completion: @escaping (Recording?) -> Void) {
        self.endPart(pausing: false, thumbnails: thumbnails, completion: completion)
    }

    /// Finishes the part so far into its file, as `stopRecording` does, while the cameras go on: their pictures reach the
    /// screen as before, only nothing is recorded. A pause ends with a stop (which then has nothing of its own) or a
    /// cancel; the recording goes on from the stop, with `resumeRecording`. Stopped already, it gives nil.
    public func pauseRecording(thumbnails: (([(time: Double, image: CGImage)]) -> Void)? = nil, completion: @escaping (Recording?) -> Void) {
        self.endPart(pausing: true, thumbnails: thumbnails, completion: completion)
    }

    private func endPart(pausing: Bool, thumbnails: (([(time: Double, image: CGImage)]) -> Void)?, completion: @escaping (Recording?) -> Void) {
        let picks = self.shapePicks
        let reactions = self.reactions
        let flips = self.flips
        let hadDual = self.hadDual
        self.source.queue.async {
            if pausing {
                guard !self.isFrozen else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                self.isPaused = true
            } else {
                self.isFrozen = true
                self.isPaused = false
            }
            self.inputRecorder.endSegment(at: CACurrentMediaTime())
            let inputs: [DualRoundVideoTimedInput]
            if let start = self.partInputsStart {
                inputs = Array(self.inputRecorder.inputs[start...])
            } else {
                inputs = []
            }
            let pictures = self.thumbnails
            // (Handed over: a stop straight after a pause has nothing of its own.)
            self.partInputsStart = nil
            self.resetThumbnails()
            if let thumbnails {
                DispatchQueue.main.async {
                    thumbnails(pictures)
                }
            }
            guard let writer = self.writer else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.writer = nil
            self.finish(writer, picks: picks, reactions: reactions, flips: flips, inputs: inputs, hadDual: hadDual, completion: completion)
        }
    }

    private func finish(_ writer: RoundVideoWriter, picks: [DualRoundVideoShapeTimeline.Pick], reactions: [DualRoundVideoReaction], flips: [ClosedRange<Double>], inputs: [DualRoundVideoTimedInput], hadDual: Bool, completion: @escaping (Recording?) -> Void) {
        do {
            let duration = writer.duration
            self.logStats(of: writer)
            let hasAlpha = writer.hasAlpha
            // Into the message's own time.
            let start = writer.startSeconds ?? 0.0
            let shapes = DualRoundVideoShapeTimeline(picks: picks.map { DualRoundVideoShapeTimeline.Pick(time: $0.time - start, shape: $0.shape) }, frameTimes: writer.frameTimes.map { $0 - start })
            let moments = reactions.compactMap { reaction -> DualRoundVideoReaction? in
                var reaction = reaction
                reaction.time -= start
                return reaction.time >= 0.0 && reaction.time <= duration ? reaction : nil
            }
            let turns = flips.compactMap { flip -> ClosedRange<Double>? in
                let lower = max(flip.lowerBound - start, 0.0)
                let upper = min(flip.upperBound - start, duration)
                return lower < upper ? lower ... upper : nil
            }
            // (What came after the last frame shows in none.)
            let metadata = DualRoundVideoMetadata(hadDual: hadDual, frame: Self.frameGeometry, duration: duration, initialState: self.inputRecorder.initialState, inputs: inputs.filter { $0.time <= duration }, reactions: moments, flips: turns)
            writer.finish { url in
                if url == nil, duration > 0.0 {
                    // A take with frames whose file is lost (in release builds too, as `reportWriterFailure`'s).
                    let nsError = writer.error.map { $0 as NSError }
                    Logger.shared.log("DualVideoMessageCamera", "file lost at finish: \(String(format: "%.2f", duration)) s, \(nsError?.domain ?? "no error") \(nsError?.code ?? 0)")
                }
                DispatchQueue.main.async {
                    completion(Recording(url: url, duration: duration, hasAlpha: hasAlpha, shapes: shapes, reactions: moments, flips: turns, metadata: metadata))
                }
            }
        }
    }

    /// The part's cost, once it is over (capture queue): a phone that records badly shows why in its log.
    private func logStats(of writer: RoundVideoWriter) {
        let duration = writer.duration
        guard duration > 0.0 else {
            return
        }
        let frames = writer.frameTimes.count
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let text = String(format: "recorded %.2f s, %d frames (%.1f fps), %d not taken by the encoder", duration, frames, Double(frames - 1) / duration, writer.droppedFrames)
        let line = "\(text); \(self.stats.summary()); \(self.source.loadDescription); thermal state \(ProcessInfo.processInfo.thermalState.rawValue), low power \(ProcessInfo.processInfo.isLowPowerModeEnabled); \(DeviceModel.currentModelCode()) iOS \(version.majorVersion).\(version.minorVersion)"
        Logger.shared.log("DualVideoMessageCamera", line)
        #if DEBUG
        DebugLog.print(line)
        #endif
    }

    /// No camera in the circle a while after the screen opened (main thread): a camera that never shows leaves no
    /// other trace in the log. Says what the capture and the preview were doing; put together off main, since the
    /// session's own state can wait for its queue.
    func logNoLivePicture(after seconds: Double, preview: String) {
        let stats = self.stats
        let source = self.source
        DispatchQueue.global(qos: .utility).async {
            let version = ProcessInfo.processInfo.operatingSystemVersion
            let line = String(format: "no live picture %.1f s after opening", seconds) + "; \(preview); \(stats.summary()); \(source.loadDescription); thermal state \(ProcessInfo.processInfo.thermalState.rawValue), low power \(ProcessInfo.processInfo.isLowPowerModeEnabled); \(DeviceModel.currentModelCode()) iOS \(version.majorVersion).\(version.minorVersion)"
            Logger.shared.log("DualVideoMessageCamera", line)
            #if DEBUG
            DebugLog.print(line)
            #endif
        }
    }

    public func cancelRecording() {
        self.source.queue.async {
            self.inputRecorder.endSegment(at: CACurrentMediaTime())
            self.isFrozen = true
            self.isPaused = false
            if let writer = self.writer {
                self.logStats(of: writer)
                writer.cancel()
            }
            self.writer = nil
        }
    }

    // MARK: Frames (capture queue)

    /// How bright a picture is, 0...255: a sparse look (BGRA: green for the luma). Nil if it can't be read.
    private static func brightness(_ pixelBuffer: CVPixelBuffer) -> Int? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else {
            return nil
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let row = CVPixelBufferGetBytesPerRow(pixelBuffer)
        var sum = 0
        for j in 0 ..< 8 {
            for i in 0 ..< 8 {
                sum += Int(bytes[(2 * j + 1) * height / 16 * row + (2 * i + 1) * width / 16 * 4 + 1])
            }
        }
        return sum / 64
    }

    /// A camera starting up (`DualCameraStartUp`): its frames are not shown or recorded yet.
    private func isStartingUp(_ camera: DualCameraPosition, _ pixelBuffer: CVPixelBuffer, at time: Double) -> Bool {
        var startUp = self.startUps[camera] ?? DualCameraStartUp()
        let isStartingUp = startUp.isStartingUp(brightness: Self.brightness(pixelBuffer), at: time)
        self.startUps[camera] = startUp
        #if DEBUG
        if !isStartingUp {
            DebugLog.print(String(format: "\(camera) taken %.3f s after its first frame; brightness while starting: %@", startUp.elapsed(at: time), startUp.seen.map(String.init).joined(separator: " ")))
        }
        #endif
        return isStartingUp
    }

    private static let workingColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    /// (Built once: a camera's frame, 60 a second, built its own.)
    private static let pictureOptions: [CIImageOption: Any] = [.colorSpace: DualRoundVideoPipeline.workingColorSpace]

    /// A camera's frame as it is drawn.
    static func picture(of pixelBuffer: CVPixelBuffer) -> CIImage {
        return CIImage(cvPixelBuffer: pixelBuffer, options: Self.pictureOptions)
    }

    fileprivate func handleDroppedVideo(of camera: DualCameraPosition, reason: String) {
        self.stats.dropped(camera, reason: reason)
    }

    fileprivate func handleVideo(_ sampleBuffer: CMSampleBuffer, camera: DualCameraPosition) {
        let start = CACurrentMediaTime()
        self.stats.delivered(camera, age: start - CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
        self.stats.reached(camera == .front ? .frontFrame : .backFrame, at: start)
        self.process(sampleBuffer, camera: camera)
        self.stats.add(.handler, CACurrentMediaTime() - start)
        #if DEBUG
        if DebugLog.isEnabled, let text = self.stats.secondSummary() {
            DebugLog.print("\(text); \(self.source.loadDescription); thermal state \(ProcessInfo.processInfo.thermalState.rawValue)")
        }
        #endif
    }

    private func process(_ sampleBuffer: CMSampleBuffer, camera: DualCameraPosition) {
        guard !self.isFrozen, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        let orientation = self.source.orientation(of: camera)
        let picture = Self.picture(of: pixelBuffer)
        let turned = picture.oriented(orientation)
        var image = turned
        let frameTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        #if DEBUG
        if self.lastDeliveries[camera] == nil {
            DebugLog.print("first \(camera) frame \(CVPixelBufferGetWidth(pixelBuffer))x\(CVPixelBufferGetHeight(pixelBuffer))")
        }
        #endif
        // A camera that went quiet for a while (interrupted, restarted under system pressure, switched over, or its
        // frames dropped while this queue was held up) starts up again, dark again. Quiet between the frames it
        // delivers, skipped ones too: counted from the last one taken, every frame after the gap would be after a gap
        // again — skipped as starting up, for good, the picture frozen and nothing more recorded.
        if let last = self.lastDeliveries[camera], frameTime - last > 0.25 {
            #if DEBUG
            DebugLog.print("\(camera) quiet for \(String(format: "%.2f", frameTime - last)) s: starting up again")
            #endif
            self.freshCameras.remove(camera)
            self.startUps[camera] = nil
        }
        self.lastDeliveries[camera] = frameTime
        // A camera's first frames are dark while it starts up: they are skipped, so neither the screen nor the
        // message ever shows them (the screen keeps the cameras' blurred last pictures meanwhile).
        if !self.freshCameras.contains(camera), self.isStartingUp(camera, pixelBuffer, at: frameTime) {
            return
        }
        if camera == .front {
            image = self.stats.measure(.masks) {
                return self.masks.apply(to: image, pixelBuffer: pixelBuffer, orientation: orientation, time: frameTime) {
                    return self.animator.layout(at: frameTime).drawsPicture(of: .front)
                }
            }
        }
        self.imagesLock.lock()
        self.images[camera] = image
        self.frames[camera] = image === turned ? DualRoundVideoCameraFrame(pixelBuffer: pixelBuffer, image: turned, orientation: picture.orientationTransform(for: orientation)) : nil
        let latestImages = self.images
        let latestFrames = self.frames
        self.imagesLock.unlock()
        self.freshCameras.insert(camera)
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        self.lastFrameTimes[camera] = time.seconds
        var layout = self.stats.measure(.layout) {
            return self.animator.layout(at: time.seconds)
        }
        let isVisible = layout.drawsPicture(of: camera)
        // The screen redraws for a picture it shows — not for a hidden camera's (the same picture again), unless that
        // one stands in for the camera on screen, which has none yet.
        if isVisible || latestImages[camera.other] == nil {
            self.previewSink?.cameraFrameDidArrive()
        }

        // Gestures, while recording (or for a demo of them), in the cameras on screen.
        if isVisible, self.writer != nil || self.gestures.isDemoing {
            self.stats.measure(.gestures) {
                self.gestures.offer(pixelBuffer, camera: camera, time: frameTime)
            }
        }

        // One camera drives the file's clock, so each of its frames is written once and in step with the sound: the
        // main one on screen while it delivers, otherwise whichever camera does (one interrupted under system
        // pressure, say). (Clocked by a hidden camera, the picture on screen was sampled at another sensor's times,
        // a frame written twice here and none there.)
        let mainCamera = layout.leftCamera
        let clockCamera: DualCameraPosition
        if self.source.isDualSupported, let last = self.lastFrameTimes[mainCamera], time.seconds - last < 0.3 {
            clockCamera = mainCamera
        } else {
            clockCamera = camera
        }
        guard camera == clockCamera, let writer = self.writer else {
            return
        }
        // The file can't be written any more: the take is lost, and the screen is told (the timer would otherwise
        // stand still while the cameras run on).
        if writer.hasFailed {
            self.reportWriterFailure(writer.error)
            return
        }
        // A multi-cam session starts its cameras one after the other: the message begins once every camera on
        // screen has a picture (never with an empty or borrowed circle).
        // (A camera that never shows up doesn't hold the recording back for more than a moment.)
        let firstFrameTime = self.firstFrameTime ?? time.seconds
        self.firstFrameTime = firstFrameTime
        if !self.hasWrittenFrame, self.source.isDualSupported, time.seconds - firstFrameTime < 0.6, DualCameraPosition.allCases.contains(where: { !self.freshCameras.contains($0) && layout.drawsPicture(of: $0) }) {
            return
        }
        // Nor before the microphone gives sound: it starts once the app's audio session is active, a moment after the
        // cameras show their pictures. (One that never does doesn't hold the recording back for ever.)
        if !self.hasWrittenFrame, Self.waitsForSound(withAudio: self.withAudio, hasSound: self.hasSound, sinceFirstPicture: time.seconds - firstFrameTime) {
            return
        }
        if !self.hasWrittenFrame, self.isResumedPart {
            // A part recorded after a stop starts with the layout at rest in its state: its metadata replays from
            // there, whatever was moving when the last part stopped.
            self.animator.reset(to: self.animator.currentState, shape: self.animator.currentShape, corner: self.animator.pipCorner, at: time.seconds)
            layout = self.animator.layout(at: time.seconds)
        }
        self.hasWrittenFrame = true

        // One frame per frame of the clock camera: each side holds its camera's picture as the layout fills it now, the
        // main side the camera the side rule puts there. The motion in between (flips, swaps, morphs, a dragged PiP) is
        // the player's, which draws the layout from the message's metadata.
        if writer.isReadyForVideo, let pool = writer.pixelBufferPool {
            var outputBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outputBuffer)
            if let outputBuffer {
                let fileLayout = layout
                self.stats.measure(.sides) {
                    // In one pass from the cameras' buffers where that draws the same frame (each side its camera's
                    // own picture, not shrunk too far), else through Core Image.
                    if let fileRenderer = self.fileRenderer, fileRenderer.renderer.renderSides(frames: latestFrames, images: latestImages, layout: fileLayout, geometry: Self.frameGeometry, into: outputBuffer, queue: fileRenderer.queue) {
                        return
                    }
                    self.compositor.renderSides(images: latestImages, layout: fileLayout, geometry: Self.frameGeometry, into: outputBuffer)
                }
                self.stats.measure(.append) {
                    writer.appendVideo(outputBuffer, time: time, left: fileLayout.leftCamera)
                }
                self.stats.reached(.writtenFrame)
                if self.partInputsStart == nil, let start = writer.startSeconds {
                    // The part's time starts at its first frame: the inputs from here on (and those held for it) are its own.
                    self.partInputsStart = self.inputRecorder.inputs.count
                    self.inputRecorder.beginSegment(at: start, fileOffset: 0.0)
                }
                if let start = writer.startSeconds {
                    self.takeThumbnail(images: latestImages, layout: layout, at: time.seconds - start)
                }
            }
        }

        let duration = writer.duration
        DispatchQueue.main.async {
            self.onDurationUpdated?(duration)
        }
    }

    private func resetThumbnails() {
        self.thumbnails = []
        self.thumbnailInterval = Self.thumbnailStartInterval
    }

    /// The biggest square inside the outline.
    static func thumbnail(images: [DualCameraPosition: CIImage], layout: DualRoundVideoLayout, context: CIContext) -> CGImage? {
        let side = Self.thumbnailCanvas
        let radius = side / DualRoundVideoLayout.canvasScale / 2.0
        let inner = (2.0 * radius * layout.shape.inscribedSquare * 0.97).rounded()
        let crop = CGRect(x: ((side - inner) / 2.0).rounded(), y: ((side - inner) / 2.0).rounded(), width: inner, height: inner)
        return context.createCGImage(DualRoundVideoCompositor.compose(images: images, layout: layout, side: side), from: crop)
    }

    /// A small picture of the frame just written, `time` seconds into the part, if one is due (capture queue). Past the
    /// limit every other one goes, and they are taken half as often: a long message never holds more than a few.
    private func takeThumbnail(images: [DualCameraPosition: CIImage], layout: DualRoundVideoLayout, at time: Double) {
        if let last = self.thumbnails.last, time - last.time < self.thumbnailInterval {
            return
        }
        let image = self.stats.measure(.thumbnail) {
            return Self.thumbnail(images: images, layout: layout, context: self.compositor.context)
        }
        guard let image else {
            return
        }
        self.thumbnails.append((time, image))
        if self.thumbnails.count > Self.thumbnailLimit {
            self.thumbnails = stride(from: 0, to: self.thumbnails.count, by: 2).map { self.thumbnails[$0] }
            self.thumbnailInterval *= 2.0
        }
    }

    fileprivate func handleAudio(_ sampleBuffer: CMSampleBuffer) {
        #if DEBUG
        if !self.hasSound {
            DebugLog.print(String(format: "first sound, %.0f ms old", (CACurrentMediaTime() - CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds) * 1000.0))
        }
        #endif
        self.hasSound = true
        self.writer?.appendAudio(sampleBuffer)
        guard self.writer != nil, let level = Self.level(of: sampleBuffer) else {
            return
        }
        self.levelPeak = max(self.levelPeak, level)
        let now = CACurrentMediaTime()
        guard now - self.levelReported >= 1.0 / 30.0 else {
            return
        }
        self.levelReported = now
        let peak = CGFloat(self.levelPeak)
        self.levelPeak = 0.0
        DispatchQueue.main.async {
            self.onAudioLevel?(peak)
        }
    }

    /// The sound's loudness, as Speech To Text's level meter has it: its RMS in dBFS, -50 → 0 and -10 → 1.
    private static func level(of sampleBuffer: CMSampleBuffer) -> Float? {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer), let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else {
            return nil
        }
        var blockBuffer: CMBlockBuffer?
        var list = AudioBufferList()
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: &list, bufferListSize: MemoryLayout<AudioBufferList>.size, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &blockBuffer)
        guard status == noErr, let data = list.mBuffers.mData else {
            return nil
        }
        let bytes = Int(list.mBuffers.mDataByteSize)
        var sum: Float = 0.0
        var count = 0
        if description.mFormatFlags & kAudioFormatFlagIsFloat != 0, description.mBitsPerChannel == 32 {
            let samples = data.assumingMemoryBound(to: Float.self)
            count = bytes / 4
            for i in 0 ..< count {
                sum += samples[i] * samples[i]
            }
        } else if description.mBitsPerChannel == 16 {
            let samples = data.assumingMemoryBound(to: Int16.self)
            count = bytes / 2
            for i in 0 ..< count {
                let sample = Float(samples[i]) / 32768.0
                sum += sample * sample
            }
        }
        guard count > 0 else {
            return nil
        }
        let decibels = 20.0 * log10(max((sum / Float(count)).squareRoot(), 0.000001))
        return max(0.0, min(1.0, (decibels + 50.0) / 40.0))
    }
}

private final class DelegateProxy: DualCameraSourceDelegate {
    weak var pipeline: DualRoundVideoPipeline?

    func cameraSource(_ source: DualCameraSource, didOutputVideo sampleBuffer: CMSampleBuffer, camera: DualCameraPosition) {
        self.pipeline?.handleVideo(sampleBuffer, camera: camera)
    }

    func cameraSource(_ source: DualCameraSource, didOutputAudio sampleBuffer: CMSampleBuffer) {
        self.pipeline?.handleAudio(sampleBuffer)
    }

    func cameraSource(_ source: DualCameraSource, didDropVideoOf camera: DualCameraPosition, reason: String) {
        self.pipeline?.handleDroppedVideo(of: camera, reason: reason)
    }

    func cameraSourceWasInterrupted(_ source: DualCameraSource, description: String) {
        Logger.shared.log("DualVideoMessageCamera", description)
        self.pipeline?.onCaptureInterrupted?()
    }
}
