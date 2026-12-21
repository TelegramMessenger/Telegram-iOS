import Foundation
import DualRoundVideoModel
import AVFoundation

/// Real capture: `AVCaptureMultiCamSession` with back + front cameras streaming at the same time
/// (the same approach Telegram uses when `isDualCameraSupported(forRoundVideo: true)`).
/// Falls back to a regular session with a switchable single camera on devices without multi-cam.
@available(iOS 17.0, *)
public final class AVDualCameraSource: NSObject, DualCameraSource {
    public weak var delegate: DualCameraSourceDelegate?
    public let queue = DispatchQueue(label: "DualCameraSource.queue", qos: .userInteractive)
    let sessionQueue = DispatchQueue(label: "DualCameraSource.session")

    public let isDualSupported: Bool
    let session: AVCaptureSession
    /// The microphone's, apart from the cameras': it can run only once the app's audio session is active, which the cameras
    /// needn't wait for, and joining them while they run hangs a multi-camera session (an iPhone XS, iOS 18.7: no frame
    /// after it).
    let microphoneSession: AVCaptureSession
    private let withAudio: Bool
    /// The app's audio session: this never touches `AVAudioSession` itself.
    private let audioSessionHost: DualCameraAudioSessionHost

    private var videoOutputs: [DualCameraPosition: AVCaptureVideoDataOutput] = [:]
    /// The interface's turn from portrait (`setInterfaceRotation`). Session queue.
    private var interfaceRotation: CGFloat = 0.0
    private var videoInputs: [DualCameraPosition: AVCaptureDeviceInput] = [:]
    private let audioOutput = AVCaptureAudioDataOutput()
    /// Music from another app (Spotify…) goes on while recording — out of the speaker, into the microphone —
    /// instead of pausing. Session queue.
    private var allowsOtherAudio = false
    private var isConfigured = false
    /// What the screen last asked of the session (session queue): an activation's late completion obeys it.
    private var runState = DualCameraRunState()
    /// The app's audio session was asked for this many times (session queue): the microphone starts for the last one only.
    private var audioRequest = 0
    private var activeCamera: DualCameraPosition = .back
    /// Without a back camera only the front one records (whatever the state asks for).
    private let hasBackCamera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil

    // The back camera's zoom: `zoom` is read from any thread (under the lock), the rest on the session queue.
    private let zoomLock = NSLock()
    private var zoom = DualCameraZoom.none
    private var pendingZoom: CGFloat?
    /// Shown zoom per device zoom factor: 0.5 where the device's 1.0 is its ultra wide.
    private var zoomMultiplier: CGFloat = 1.0
    /// The shown zoom last asked for (kept while the single-camera fallback switches cameras).
    private var backZoomFactor: CGFloat = 1.0
    /// The back camera's light asked for (session queue): on whenever that camera is there and running.
    private var torchLevel: Float = 0.0
    private let torchLock = NSLock()
    /// The torch's level asked for and not yet taken by the session (a finger sliding it asks many times a second).
    private var pendingTorch: Float?

    public convenience init(audio: Bool, audioSessionHost: DualCameraAudioSessionHost) {
        self.init(audio: audio, audioSessionHost: audioSessionHost, session: nil, microphoneSession: nil)
    }

    /// `session`, `microphoneSession`: stand-ins for the capture sessions (tests); nil makes the real ones.
    init(audio: Bool, audioSessionHost: DualCameraAudioSessionHost, session: AVCaptureSession?, microphoneSession: AVCaptureSession?) {
        self.withAudio = audio
        self.audioSessionHost = audioSessionHost
        self.isDualSupported = AVCaptureMultiCamSession.isMultiCamSupported && !Self.debugUsesOneCamera
        self.session = session ?? (self.isDualSupported ? AVCaptureMultiCamSession() : AVCaptureSession())
        self.microphoneSession = microphoneSession ?? AVCaptureSession()
        super.init()
        // The app's audio session is the host's.
        self.session.automaticallyConfiguresApplicationAudioSession = false
        self.microphoneSession.automaticallyConfiguresApplicationAudioSession = false
        self.audioOutput.setSampleBufferDelegate(self, queue: self.queue)
        if !self.hasBackCamera {
            self.activeCamera = .front
        }
        // Only this source's own sessions: another one's interruption (a screen recording, the system camera) is not ours.
        // (The microphone's too: a call may take that alone.)
        let center = NotificationCenter.default
        for session in [self.session, self.microphoneSession] {
            center.addObserver(self, selector: #selector(self.sessionInterrupted), name: AVCaptureSession.wasInterruptedNotification, object: session)
            center.addObserver(self, selector: #selector(self.sessionInterrupted), name: AVCaptureSession.runtimeErrorNotification, object: session)
        }
    }

    /// Device checks: `-DVMDebugSingleCamera 1` records as a phone that can't run both cameras at once.
    private static var debugUsesOneCamera: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "DVMDebugSingleCamera")
        #else
        return false
        #endif
    }

    @objc private func sessionInterrupted(_ notification: Notification) {
        let isMicrophone = (notification.object as AnyObject?) === self.microphoneSession
        let description = Self.describeInterruption(notification.name, userInfo: notification.userInfo, isMicrophone: isMicrophone)
        self.delegate?.cameraSourceWasInterrupted(self, description: description)
    }

    /// What an interruption or a runtime error of one of the source's sessions says in the log: which session, the
    /// system's reason (or the error's domain and code) and the phone's thermal state (system pressure on a hot phone,
    /// for one, would take the cameras away at the opening).
    static func describeInterruption(_ name: Notification.Name, userInfo: [AnyHashable: Any]?, isMicrophone: Bool) -> String {
        let session = isMicrophone ? "microphone's session" : "cameras' session"
        let text: String
        if name == AVCaptureSession.runtimeErrorNotification {
            let error = userInfo?[AVCaptureSessionErrorKey] as? NSError
            text = "\(session) failed: " + (error.map { "\($0.domain) \($0.code)" } ?? "no error")
        } else {
            let rawReason = (userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue
            text = "\(session) interrupted: " + (rawReason.map { Self.interruptionReasonName($0) } ?? "no reason")
        }
        return text + ", thermal state \(ProcessInfo.processInfo.thermalState.rawValue)"
    }

    private static func interruptionReasonName(_ rawValue: Int) -> String {
        guard let reason = AVCaptureSession.InterruptionReason(rawValue: rawValue) else {
            return "reason \(rawValue)"
        }
        switch reason {
        case .videoDeviceNotAvailableInBackground:
            return "video device not available in background"
        case .audioDeviceInUseByAnotherClient:
            return "audio device in use by another client"
        case .videoDeviceInUseByAnotherClient:
            return "video device in use by another client"
        case .videoDeviceNotAvailableWithMultipleForegroundApps:
            return "video device not available with multiple foreground apps"
        case .videoDeviceNotAvailableDueToSystemPressure:
            return "video device not available due to system pressure"
        @unknown default:
            return "reason \(rawValue)"
        }
    }

    public func setActiveCamera(_ camera: DualCameraPosition) {
        guard !self.isDualSupported else {
            return
        }
        let camera = self.hasBackCamera ? camera : .front
        self.sessionQueue.async {
            guard self.activeCamera != camera else {
                return
            }
            // (Not set up yet: `configure` adds it, after the session's preset — added before, its format would be
            // replaced by the preset's.)
            guard self.isConfigured else {
                self.activeCamera = camera
                return
            }
            self.activeCamera = camera
            self.session.beginConfiguration()
            for input in self.videoInputs.values {
                self.session.removeInput(input)
            }
            for output in self.videoOutputs.values {
                self.session.removeOutput(output)
            }
            self.videoInputs.removeAll()
            self.videoOutputs.removeAll()
            self.addCamera(camera, multiCam: false)
            self.session.commitConfiguration()
            // (The back camera back: its light on again, if asked for.)
            self.applyTorch()
        }
    }

    public var backZoom: DualCameraZoom {
        self.zoomLock.lock()
        defer { self.zoomLock.unlock() }
        return self.zoom
    }

    /// Only the latest factor is applied (a pinch asks many times a frame's time).
    public func setBackZoom(_ factor: CGFloat) {
        self.zoomLock.lock()
        let isScheduled = self.pendingZoom != nil
        self.pendingZoom = factor
        self.zoomLock.unlock()
        guard !isScheduled else {
            return
        }
        self.sessionQueue.async {
            self.zoomLock.lock()
            let factor = self.pendingZoom
            self.pendingZoom = nil
            self.zoomLock.unlock()
            if let factor {
                self.backZoomFactor = factor
                self.applyBackZoom()
            }
        }
    }

    /// Session queue.
    private func applyBackZoom() {
        guard let device = self.videoInputs[.back]?.device, (try? device.lockForConfiguration()) != nil else {
            return
        }
        let factor = self.backZoomFactor / self.zoomMultiplier
        device.videoZoomFactor = min(max(factor, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
        device.unlockForConfiguration()
    }

    public var hasTorch: Bool {
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)?.hasTorch ?? false
    }

    public func setTorch(_ level: Float) {
        self.torchLock.lock()
        let isScheduled = self.pendingTorch != nil
        self.pendingTorch = level
        self.torchLock.unlock()
        guard !isScheduled else {
            return
        }
        self.sessionQueue.async {
            self.torchLock.lock()
            let level = self.pendingTorch
            self.pendingTorch = nil
            self.torchLock.unlock()
            if let level, level != self.torchLevel {
                self.torchLevel = level
                self.applyTorch()
            }
        }
    }

    /// Session queue: the back camera's light as asked for — once its camera is there and running (stopped, the light
    /// goes out with it, and comes back on with it).
    private func applyTorch() {
        guard let device = self.videoInputs[.back]?.device, device.hasTorch, self.session.isRunning, (try? device.lockForConfiguration()) != nil else {
            return
        }
        defer {
            device.unlockForConfiguration()
        }
        if self.torchLevel > 0.0, device.isTorchAvailable {
            try? device.setTorchModeOn(level: min(max(self.torchLevel, 0.02), AVCaptureDevice.maxAvailableTorchLevel))
        } else if device.torchMode != .off {
            device.torchMode = .off
        }
    }

    /// The connections already deliver upright (and, for the front camera, mirrored) frames.
    public func orientation(of camera: DualCameraPosition) -> CGImagePropertyOrientation {
        return .up
    }

    /// Sensors are mounted differently (the iPhone 17's square front camera is upright at 0°, older front
    /// cameras and every back camera at 90°), so the angle comes from the system. Its rotation coordinators
    /// report angles for the way the phone is held right now (flat on a table: anything), but for a back and a
    /// front camera those turn in opposite directions, so their sum doesn't depend on it: with the back camera
    /// upright at 90°, the front one is upright at (front + back − 90)°. The cameras stay where they are, and asking takes
    /// a while (an iPhone XS: 65 ms, 250 the first time), so it is asked once per launch.
    private static func portraitAngle(of camera: DualCameraPosition) -> CGFloat {
        self.portraitAnglesLock.lock()
        defer { self.portraitAnglesLock.unlock() }
        if let angle = self.portraitAngles[camera] {
            return angle
        }
        var angles: [DualCameraPosition: CGFloat] = [.back: 90.0, .front: 90.0]
        var isSettled = true
        if let back = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
            let backCoordinator = AVCaptureDevice.RotationCoordinator(device: back, previewLayer: nil)
            let frontCoordinator = AVCaptureDevice.RotationCoordinator(device: front, previewLayer: nil)
            let backNow = backCoordinator.videoRotationAngleForHorizonLevelCapture
            let frontNow = frontCoordinator.videoRotationAngleForHorizonLevelCapture
            // (Turned between the two: right or wrong for this session, but not kept for the next.)
            isSettled = backCoordinator.videoRotationAngleForHorizonLevelCapture == backNow
            let front = (frontNow + backNow - 90.0).truncatingRemainder(dividingBy: 360.0)
            angles[.front] = front < 0.0 ? front + 360.0 : front
            #if DEBUG
            DebugLog.print("rotation now: back \(backNow), front \(frontNow) → portrait: back 90, front \(angles[.front]!)")
            #endif
        }
        if isSettled {
            self.portraitAngles = angles
        }
        return angles[camera] ?? 90.0
    }

    /// Upright angles of the cameras for a portrait screen, once worked out.
    private static var portraitAngles: [DualCameraPosition: CGFloat] = [:]
    private static let portraitAnglesLock = NSLock()

    /// Works out ahead what starting needs to know about the cameras (off the main thread; only with the camera allowed).
    static func prepare() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            _ = self.portraitAngle(of: .front)
        }
    }

    /// Upright for the interface as it is turned now: the back camera's angle turns with the interface, the front
    /// one's (it faces the other way) the opposite way — as their angles for the way the phone is held do.
    private func uprightAngle(of camera: DualCameraPosition) -> CGFloat {
        let turn = camera == .back ? self.interfaceRotation : -self.interfaceRotation
        let angle = (Self.portraitAngle(of: camera) + turn).truncatingRemainder(dividingBy: 360.0)
        return angle < 0.0 ? angle + 360.0 : angle
    }

    public func setInterfaceRotation(_ degrees: CGFloat) {
        self.sessionQueue.async {
            guard self.interfaceRotation != degrees else {
                return
            }
            self.interfaceRotation = degrees
            for (camera, output) in self.videoOutputs {
                if let connection = output.connection(with: .video) {
                    Self.apply(self.uprightAngle(of: camera), to: connection)
                }
            }
            #if DEBUG
            DebugLog.print("interface turned \(degrees): back \(self.uprightAngle(of: .back)), front \(self.uprightAngle(of: .front))")
            #endif
        }
    }

    private static func apply(_ angle: CGFloat, to connection: AVCaptureConnection) {
        if connection.isVideoRotationAngleSupported(angle), connection.videoRotationAngle != angle {
            connection.videoRotationAngle = angle
        }
    }

    public func startRunning() {
        self.sessionQueue.async { [weak self] in
            guard let self else {
                return
            }
            let generation = self.runState.start()
            // The app's audio session takes a third of a second to become active on an older phone: the cameras don't wait
            // for it, the microphone runs when it is (and the recording starts with its sound).
            if self.withAudio {
                self.requestMicrophone(generation: generation)
            }
            if !self.isConfigured {
                #if DEBUG
                DebugLog.print("capture session: setting up")
                #endif
                self.configure()
                self.isConfigured = true
                #if DEBUG
                self.logSession()
                #endif
            }
            self.startSession(generation: generation)
        }
    }

    /// Session queue: asks for the app's audio session, active for recording; the microphone runs from then on, unless the
    /// capture has been stopped or the session asked for again meanwhile.
    private func requestMicrophone(generation: Int) {
        self.audioRequest += 1
        let request = self.audioRequest
        self.audioSessionHost.activate(allowsOtherAudio: self.allowsOtherAudio, completion: { [weak self] in
            guard let self else {
                return
            }
            #if DEBUG
            DebugLog.print("audio session active")
            #endif
            self.sessionQueue.async {
                guard self.runState.shouldStartSession(generation: generation), request == self.audioRequest else {
                    return
                }
                self.startMicrophone()
                #if DEBUG
                DebugLog.print("the microphone runs")
                #endif
            }
        })
    }

    /// (Read from the session itself: what this class keeps of it belongs to the session queue.)
    public var loadDescription: String {
        var parts: [String] = []
        // Whether the sessions run: a camera that never shows tells "not running" from "running, no frames" by this.
        for (name, session) in [("cameras'", self.session), ("microphone's", self.microphoneSession)] {
            parts.append("\(name) session running \(session.isRunning), interrupted \(session.isInterrupted)")
        }
        if let session = self.session as? AVCaptureMultiCamSession {
            parts.append(String(format: "multi-cam cost: hardware %.2f, system pressure %.2f", session.hardwareCost, session.systemPressureCost))
        }
        for device in self.session.inputs.compactMap({ ($0 as? AVCaptureDeviceInput)?.device }) where device.hasMediaType(.video) {
            let dimensions = device.activeFormat.formatDescription.dimensions
            let pressure = device.systemPressureState
            let type = device.deviceType.rawValue.replacingOccurrences(of: "AVCaptureDeviceTypeBuiltIn", with: "")
            parts.append("\(device.position == .front ? "front" : "back") \(type) \(dimensions.width)x\(dimensions.height) pressure \(pressure.level.rawValue)\(pressure.factors.isEmpty ? "" : " (factors \(pressure.factors.rawValue))")")
        }
        return parts.joined(separator: ", ")
    }

    /// Session queue.
    private func startSession(generation: Int) {
        guard self.runState.shouldStartSession(generation: generation) else {
            return
        }
        if !self.session.isRunning {
            #if DEBUG
            DebugLog.print("capture session: starting")
            #endif
            self.session.startRunning()
            #if DEBUG
            DebugLog.print("capture session: running")
            #endif
        }
        self.applyTorch()
    }

    #if DEBUG
    /// Device checks: what the session costs, and anything that goes wrong with it while it runs.
    private func logSession() {
        if let session = self.session as? AVCaptureMultiCamSession {
            DebugLog.print("multi-cam hardware cost \(session.hardwareCost), system pressure cost \(session.systemPressureCost)")
        }
        guard DebugLog.isEnabled else {
            return
        }
        let center = NotificationCenter.default
        center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: self.session, queue: nil) { note in
            DebugLog.print("session runtime error: \(RoundVideoWriter.describe(note.userInfo?[AVCaptureSessionErrorKey] as? Error))")
        }
        center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: self.session, queue: nil) { note in
            DebugLog.print("session interrupted: \(String(describing: note.userInfo?[AVCaptureSessionInterruptionReasonKey]))")
        }
        for (camera, input) in self.videoInputs {
            let device = input.device
            DebugLog.print("\(camera) device \(device.deviceType.rawValue): \(device.activeFormat.formatDescription.dimensions), field of view \(device.activeFormat.videoFieldOfView)°, at \(String(format: "%.1f", 1.0 / max(device.activeVideoMinFrameDuration.seconds, 0.001))) fps max")
        }
    }
    #endif

    public func setAllowsOtherAudio(_ allow: Bool) {
        self.sessionQueue.async { [weak self] in
            guard let self else {
                return
            }
            guard allow != self.allowsOtherAudio else {
                return
            }
            self.allowsOtherAudio = allow
            // (Stopped: the next start asks for it as it is then.)
            guard self.withAudio, self.isConfigured, let generation = self.runState.currentGeneration else {
                return
            }
            // The other app only resumes when our session hands the sound back (deactivates, telling the
            // others), and that works only with no audio running: the microphone stops for that moment.
            self.stopMicrophone()
            if allow {
                self.audioSessionHost.deactivate()
            }
            self.requestMicrophone(generation: generation)
        }
    }

    public func stopRunning() {
        self.sessionQueue.async {
            self.runState.stop()
            if self.session.isRunning {
                self.session.stopRunning()
            }
            // Music we paused goes on again.
            if self.withAudio {
                self.stopMicrophone()
                self.audioSessionHost.deactivate()
            }
        }
    }

    private func configure() {
        self.session.beginConfiguration()
        defer { self.session.commitConfiguration() }

        if self.isDualSupported {
            self.addCamera(.back, multiCam: true)
            self.addCamera(.front, multiCam: true)
            // More than the hardware can run: the front camera at a lower resolution first (it sees as much)…
            if let session = self.session as? AVCaptureMultiCamSession, session.hardwareCost > 1.0, let front = self.videoInputs[.front]?.device {
                Self.selectFormat(front, multiCam: true, maxWidth: 640)
            }
            // …then, as a lens-switching back camera costs more, the plain wide one instead.
            if let session = self.session as? AVCaptureMultiCamSession, session.hardwareCost > 1.0, let back = self.videoInputs[.back], back.device.deviceType != .builtInWideAngleCamera, let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
                #if DEBUG
                DebugLog.print("multi-cam hardware cost \(session.hardwareCost) with \(back.device.deviceType.rawValue): the wide camera instead")
                #endif
                session.removeInput(back)
                if let output = self.videoOutputs[.back] {
                    session.removeOutput(output)
                }
                self.videoInputs[.back] = nil
                self.videoOutputs[.back] = nil
                if self.addCamera(.back, device: wide, multiCam: true) {
                    self.setUpZoom(wide)
                }
            }
        } else {
            self.session.sessionPreset = .hd1280x720
            self.addCamera(self.activeCamera, multiCam: false)
        }
    }

    /// Session queue: the microphone runs, in a session of its own.
    private func startMicrophone() {
        if self.microphoneSession.inputs.isEmpty, let microphone = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: microphone) {
            self.microphoneSession.beginConfiguration()
            if self.microphoneSession.canAddInput(input) {
                self.microphoneSession.addInput(input)
            }
            if self.microphoneSession.canAddOutput(self.audioOutput) {
                self.microphoneSession.addOutput(self.audioOutput)
            }
            self.microphoneSession.commitConfiguration()
        }
        if !self.microphoneSession.isRunning {
            self.microphoneSession.startRunning()
        }
    }

    /// Session queue.
    private func stopMicrophone() {
        if self.microphoneSession.isRunning {
            self.microphoneSession.stopRunning()
        }
    }

    /// The microphone's sound on the cameras' clock, which the file goes by.
    private func onCamerasClock(_ sampleBuffer: CMSampleBuffer) -> CMSampleBuffer {
        guard let from = self.microphoneSession.synchronizationClock, let to = self.session.synchronizationClock, !CFEqual(from, to) else {
            return sampleBuffer
        }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        var timing = CMSampleTimingInfo(duration: CMSampleBufferGetDuration(sampleBuffer), presentationTimeStamp: CMSyncConvertTime(time, from: from, to: to), decodeTimeStamp: .invalid)
        if CMSampleBufferGetSampleTimingInfo(sampleBuffer, at: 0, timingInfoOut: &timing) == noErr {
            timing.presentationTimeStamp = CMSyncConvertTime(time, from: from, to: to)
        }
        var converted: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sampleBuffer, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &converted)
        return converted ?? sampleBuffer
    }

    private func addCamera(_ camera: DualCameraPosition, multiCam: Bool) {
        if camera == .back {
            for device in Self.backCameras(multiCam: multiCam) where self.addCamera(.back, device: device, multiCam: multiCam) {
                self.setUpZoom(device)
                return
            }
        } else if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
            _ = self.addCamera(.front, device: device, multiCam: multiCam)
        }
    }

    /// Back cameras to try, the most capable first: the triple camera (ultra wide, main and telephoto — it switches
    /// lenses as it zooms), the dual ones, the plain wide camera. With both cameras streaming, only those the
    /// hardware runs together with the front camera.
    private static func backCameras(multiCam: Bool) -> [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified)
        var devices = types.compactMap { type in
            discovery.devices.first { $0.deviceType == type && $0.position == .back }
        }
        if multiCam, let front = discovery.devices.first(where: { $0.deviceType == .builtInWideAngleCamera && $0.position == .front }) {
            let sets = discovery.supportedMultiCamDeviceSets
            devices = devices.filter { device in
                sets.contains { set in
                    set.contains { $0.uniqueID == device.uniqueID } && set.contains { $0.uniqueID == front.uniqueID }
                }
            }
        }
        #if DEBUG
        DebugLog.print("back cameras to try: \(devices.map(\.deviceType.rawValue))")
        // `-DVMDebugWideBack 1`: the plain wide camera, to tell a lens-switching camera's trouble from others.
        if UserDefaults.standard.bool(forKey: "DVMDebugWideBack"), let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
            return [wide]
        }
        #endif
        if devices.isEmpty, let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
            return [wide]
        }
        return devices
    }

    /// The back camera's zoom as the camera app shows it, then the main camera to start with (a lens-switching
    /// device's own 1.0 is its ultra wide). The buttons are the camera app's — the phone's own lenses, from its
    /// triple camera even where that can't run with the front camera (on an iPhone 17 Pro only two back lenses can:
    /// there the telephoto's 4× and 8× are the main camera's digital zoom) — within the reach of the camera in use.
    private func setUpZoom(_ device: AVCaptureDevice) {
        let multiplier = Self.displayMultiplier(device)
        let presets = Self.lensPresets(AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) ?? device)
        let low = device.minAvailableVideoZoomFactor * multiplier
        let high = min(device.maxAvailableVideoZoomFactor, device.activeFormat.videoMaxZoomFactor) * multiplier
        var distinct: [CGFloat] = []
        for preset in presets.sorted() where preset >= low - 0.01 && preset <= high + 0.01 {
            if distinct.last.map({ preset > $0 * 1.05 }) ?? true {
                distinct.append(preset)
            }
        }
        // A single lens: its 2× crop anyway, so there is something to switch to.
        if distinct.count < 2, high >= 2.0 {
            distinct = [1.0, 2.0]
        }
        let zoom = DualCameraZoom(presets: distinct, range: low ... max(low, min(high, max(10.0, (distinct.last ?? 1.0) * 2.5))))
        self.zoomLock.lock()
        self.zoom = zoom
        self.zoomLock.unlock()
        self.zoomMultiplier = multiplier
        self.applyBackZoom()
        #if DEBUG
        DebugLog.print("back camera \(device.deviceType.rawValue): multiplier \(multiplier), presets \(zoom.presets), range \(zoom.range), device zoom \(device.videoZoomFactor), format upscale above \(device.activeFormat.videoZoomFactorUpscaleThreshold)")
        #endif
    }

    /// Shown zoom per device zoom factor: 0.5 where the device's own 1.0 is its ultra wide.
    private static func displayMultiplier(_ device: AVCaptureDevice) -> CGFloat {
        if #available(iOS 18.0, *) {
            return device.displayVideoZoomFactorMultiplier
        }
        if device.constituentDevices.contains(where: { $0.deviceType == .builtInUltraWideCamera }), let first = device.virtualDeviceSwitchOverVideoZoomFactors.first, first.doubleValue > 0.0 {
            return 1.0 / CGFloat(truncating: first)
        }
        return 1.0
    }

    /// A camera's lenses as the camera app shows them: each from where it takes over, widest first, and the 2×
    /// full-resolution crop of the 48 MP ones — but not of the ultra wide (its crop is about the main camera's 1×).
    private static func lensPresets(_ device: AVCaptureDevice) -> [CGFloat] {
        let multiplier = Self.displayMultiplier(device)
        let switchOvers = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
        let order: [AVCaptureDevice.DeviceType] = [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera]
        let lenses = device.isVirtualDevice ? device.constituentDevices.sorted { (order.firstIndex(of: $0.deviceType) ?? order.count) < (order.firstIndex(of: $1.deviceType) ?? order.count) } : [device]
        var presets: [CGFloat] = []
        for (lens, start) in zip(lenses, [1.0] + switchOvers) {
            let shown = start * multiplier
            presets.append(shown)
            if lens.deviceType != .builtInUltraWideCamera || lenses.count == 1, lens.formats.contains(where: { $0.secondaryNativeResolutionZoomFactors.contains { abs($0 - 2.0) < 0.1 } }) {
                presets.append(shown * 2.0)
            }
        }
        return presets
    }

    /// Adds one camera's input, output and connection — or nothing, and false, if the session can't take them.
    private func addCamera(_ camera: DualCameraPosition, device: AVCaptureDevice, multiCam: Bool) -> Bool {
        let position: AVCaptureDevice.Position = camera == .back ? .back : .front
        guard let input = try? AVCaptureDeviceInput(device: device) else {
            return false
        }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: self.queue)

        let connection: AVCaptureConnection
        if multiCam, let session = self.session as? AVCaptureMultiCamSession {
            Self.selectFormat(device, multiCam: true)
            guard session.canAddInput(input), session.canAddOutput(output) else {
                return false
            }
            session.addInputWithNoConnections(input)
            session.addOutputWithNoConnections(output)
            guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: position).first else {
                session.removeOutput(output)
                session.removeInput(input)
                return false
            }
            let multiCamConnection = AVCaptureConnection(inputPorts: [port], output: output)
            guard session.canAddConnection(multiCamConnection) else {
                session.removeOutput(output)
                session.removeInput(input)
                return false
            }
            session.addConnection(multiCamConnection)
            connection = multiCamConnection
        } else {
            if camera == .back, self.session.canSetSessionPreset(.hd1280x720) {
                self.session.sessionPreset = .hd1280x720
            }
            guard self.session.canAddInput(input), self.session.canAddOutput(output) else {
                return false
            }
            self.session.addInput(input)
            self.session.addOutput(output)
            if camera == .front {
                Self.selectFormat(device, multiCam: false)
            }
            guard let defaultConnection = output.connection(with: .video) else {
                self.session.removeOutput(output)
                self.session.removeInput(input)
                return false
            }
            connection = defaultConnection
        }

        // Upright for the screen (portrait on a phone), whatever way it is held right now; the front camera mirrored
        // like a selfie.
        Self.apply(self.uprightAngle(of: camera), to: connection)
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = camera == .front
        }
        #if DEBUG
        DebugLog.print("\(camera) connection: rotation 90 supported \(connection.isVideoRotationAngleSupported(90.0)), angle \(connection.videoRotationAngle), mirrored \(connection.isVideoMirrored), format \(device.activeFormat.formatDescription.dimensions)")
        #endif
        self.videoInputs[camera] = input
        self.videoOutputs[camera] = output
        return true
    }

    /// Whether a format can run at exactly 30 fps (min and max frame duration are both set to 1/30): some range must
    /// contain it, as a format of only 60-60 or 120-120 raises an Objective-C exception when it is asked for.
    static func supportsFixed30(_ ranges: [(min: Double, max: Double)]) -> Bool {
        return ranges.contains { $0.min <= 30.0 && $0.max >= 30.0 }
    }

    /// Multi-cam sessions ignore presets. The back camera: a ~720p format, to keep bandwidth and heat low. The
    /// front one: the format that sees the most across its short side — the circle takes all of it — at about
    /// 1280 wide: a 4:3 one (as Telegram picks) fits a third more of the face than 16:9.
    private static func selectFormat(_ device: AVCaptureDevice, multiCam: Bool, maxWidth: Int = 1920) {
        let width = { (format: AVCaptureDevice.Format) in Int(CMVideoFormatDescriptionGetDimensions(format.formatDescription).width) }
        let candidates = device.formats.filter { format in
            let supports30 = Self.supportsFixed30(format.videoSupportedFrameRateRanges.map { ($0.minFrameRate, $0.maxFrameRate) })
            return (format.isMultiCamSupported || !multiCam) && width(format) <= maxWidth && supports30
        }
        let best: AVCaptureDevice.Format?
        if device.position == .front {
            // The view across the short side, in degrees (`videoFieldOfView` is across the long one).
            let reach = { (format: AVCaptureDevice.Format) -> Double in
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let half = Double(format.videoFieldOfView) * .pi / 360.0
                return 2.0 * atan(tan(half) * Double(min(dimensions.width, dimensions.height)) / Double(max(dimensions.width, dimensions.height, 1))) * 180.0 / .pi
            }
            let widest = candidates.map(reach).max() ?? 0.0
            best = candidates.filter { reach($0) > widest - 0.5 }.min { lhs, rhs in
                let l = abs(width(lhs) - 1280)
                let r = abs(width(rhs) - 1280)
                return l != r ? l < r : width(lhs) > width(rhs)
            }
        } else {
            // ~720p; of those, the one that zooms furthest before it starts upscaling.
            best = candidates.min { lhs, rhs in
                let l = abs(width(lhs) - 1280)
                let r = abs(width(rhs) - 1280)
                return l != r ? l < r : lhs.videoZoomFactorUpscaleThreshold > rhs.videoZoomFactorUpscaleThreshold
            }
        }
        guard let format = best, (try? device.lockForConfiguration()) != nil else {
            return
        }
        device.activeFormat = format
        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
        device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
        device.unlockForConfiguration()
    }
}

@available(iOS 17.0, *)
extension AVDualCameraSource: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    public func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let position = connection.inputPorts.first(where: { $0.mediaType == .video })?.sourceDevicePosition else {
            return
        }
        let reason = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_DroppedFrameReason, attachmentModeOut: nil) as? String
        self.delegate?.cameraSource(self, didDropVideoOf: position == .front ? .front : .back, reason: reason ?? "unknown")
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === self.audioOutput {
            self.delegate?.cameraSource(self, didOutputAudio: self.onCamerasClock(sampleBuffer))
            return
        }
        // Which camera this frame is from comes from the connection itself: `videoOutputs` is changed on the
        // session queue (single-camera switching) and must not be read here.
        guard let position = connection.inputPorts.first(where: { $0.mediaType == .video })?.sourceDevicePosition else {
            return
        }
        switch position {
        case .front:
            self.delegate?.cameraSource(self, didOutputVideo: sampleBuffer, camera: .front)
        case .back:
            self.delegate?.cameraSource(self, didOutputVideo: sampleBuffer, camera: .back)
        default:
            break
        }
    }
}
