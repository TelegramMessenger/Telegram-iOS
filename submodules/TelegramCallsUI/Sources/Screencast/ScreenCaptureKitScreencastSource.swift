import Foundation
import CoreMedia
import CoreVideo
import ImageIO
import QuartzCore
import VideoToolbox
import SwiftSignalKit
import TelegramCore
import TelegramVoip
#if canImport(ScreenCaptureKit)
@_weakLinked import ScreenCaptureKit
#endif

/// One call's handle on the in-app screen capture (ScreenCaptureKit, iOS 27+).
///
/// The capture is process-wide (the system picker is a singleton), but a share belongs to the call
/// whose handle presented the picker: only that handle's `isActive` turns true and only its sink gets
/// the frames and audio, and a stop or detach from any other call's handle leaves the share alone (a
/// call that merely rings while another one shares must not take the screen, nor end it when declined).
/// The owning call detaching ends the share, unless it handed the share over first (a private call
/// moving to the conference it was upgraded to).
protocol ScreencastCaptureKitSource: ScreencastFrameSource {
    /// Presents the system's full-display picker. A share the user starts there belongs to this call.
    func presentPicker()
    /// Passes this call's running share, if any, to `other` (another call's handle).
    func handOverShare(to other: ScreencastCaptureKitSource)
}

/// The in-app capture's entry points, compiled in every build: the simulator SDK has no
/// ScreenCaptureKit, so everything that uses it is device-only (and linked weakly).
enum ScreencastCaptureKit {
    /// iOS 27+, built with ScreenCaptureKit, the `ios_screencast_capturekit` killswitch on (absent or
    /// non-zero), and screen capture allowed on this device (`SCContentSharingPicker.isAvailable`).
    /// Read once per call: app-config reads are expensive.
    static func isEnabled(appConfiguration: AppConfiguration) -> Bool {
        if let data = appConfiguration.data, let value = data["ios_screencast_capturekit"] as? Double, value == 0.0 {
            Logger.shared.log("Screencast", "capture path: broadcast extension (ios_screencast_capturekit = 0)")
            return false
        }
        #if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) {
            let isAvailable = SCContentSharingPicker.shared.isAvailable
            Logger.shared.log("Screencast", isAvailable ? "capture path: in-app (ScreenCaptureKit)" : "capture path: broadcast extension (SCContentSharingPicker.isAvailable is false)")
            return isAvailable
        }
        Logger.shared.log("Screencast", "capture path: broadcast extension (before iOS 27)")
        #else
        Logger.shared.log("Screencast", "capture path: broadcast extension (built without ScreenCaptureKit)")
        #endif
        return false
    }

    /// A new call's handle on the capture, on iOS 27+ device builds; else nil.
    static func makeSource() -> ScreencastCaptureKitSource? {
        #if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) {
            return ScreenCaptureKitScreencastClient(capture: ScreenCaptureKitScreencastSource.shared)
        }
        #endif
        return nil
    }
}

#if canImport(ScreenCaptureKit)

private func screencastCaptureKitLog(_ text: String) {
    Logger.shared.log("Screencast", "CaptureKit: \(text)")
}

private func describeCaptureKitError(_ error: Error) -> String {
    let error = error as NSError
    return "\(error.domain) \(error.code) (\(error.localizedDescription))"
}

private func fourCharacterCode(_ value: OSType) -> String {
    let bytes = [UInt8((value >> 24) & 0xff), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff)]
    if bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7f }) {
        return String(decoding: bytes, as: UTF8.self)
    }
    return String(value)
}

/// One call's `ScreencastCaptureKitSource`: its attached sink, and its view of whether the share is
/// its own.
@available(iOS 27.0, *)
final class ScreenCaptureKitScreencastClient: ScreencastCaptureKitSource {
    private struct Attachment {
        let sink: ScreencastVideoSink
        let audioData: (Data) -> Void
    }

    private let capture: ScreenCaptureKitScreencastSource
    private let attachment = Atomic<Attachment?>(value: nil)
    /// Set by the capture, on the main queue: true while this call owns a running share.
    fileprivate let isActivePromise = ValuePromise<Bool>(false, ignoreRepeated: true)

    fileprivate init(capture: ScreenCaptureKitScreencastSource) {
        self.capture = capture
    }

    var isActive: Signal<Bool, NoError> {
        return self.isActivePromise.get()
    }

    func attach(sink: ScreencastVideoSink, audioData: @escaping (Data) -> Void) {
        var replacedOther = false
        let _ = self.attachment.modify { current in
            if let current, current.sink !== sink {
                replacedOther = true
            }
            return Attachment(sink: sink, audioData: audioData)
        }
        if replacedOther {
            screencastCaptureKitLog("a new sink replaced the attached one")
        }
    }

    func detach(sink: ScreencastVideoSink) {
        var wasCurrent = false
        let _ = self.attachment.modify { current in
            if let current, current.sink === sink {
                wasCurrent = true
                return nil
            }
            return current
        }
        if wasCurrent {
            self.capture.clientDetached(self)
        }
    }

    func stop(sink: ScreencastVideoSink) {
        let isCurrent = self.attachment.with { current -> Bool in
            return current?.sink === sink
        }
        if isCurrent {
            self.capture.stop(from: self)
        }
    }

    func presentPicker() {
        self.capture.presentPicker(from: self)
    }

    func handOverShare(to other: ScreencastCaptureKitSource) {
        guard let other = other as? ScreenCaptureKitScreencastClient, other !== self else {
            return
        }
        self.capture.handOver(from: self, to: other)
    }

    fileprivate var currentSink: ScreencastVideoSink? {
        return self.attachment.with { $0?.sink }
    }

    fileprivate var currentAudioData: ((Data) -> Void)? {
        return self.attachment.with { $0?.audioData }
    }
}

/// The screen, captured in-app with ScreenCaptureKit: the process-wide owner of the system picker and
/// the stream. Calls reach it through their `ScreenCaptureKitScreencastClient`s.
///
/// Threads: the picker, the stream and who owns the share (`ScreencastShareOwnership`) live on the main
/// queue; screen samples, pacing and the last frame on `videoQueue`; audio samples and their converter
/// on `audioQueue`. The sample queues read the owner from `sampleOwner`.
///
/// Frames go to the owner's sink at up to 60 per second, never while the previous one is still being
/// converted by the capturer (`ScreencastFrameScheduler`). The latest image is kept: a frame held back
/// is sent once the stream goes quiet (the last image of a scroll), and while the screen does not change
/// (ScreenCaptureKit then sends no image) it is sent again every 0.5 s, so a viewer who joins still gets
/// a picture.
@available(iOS 27.0, *)
final class ScreenCaptureKitScreencastSource: NSObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    static let shared = ScreenCaptureKitScreencastSource()

    private struct Frame {
        let pixelBuffer: CVPixelBuffer
        let rotation: CGImagePropertyOrientation
        /// When the window server displayed it (`SCStreamFrameInfo.displayTime`), in seconds on the clock
        /// of `CACurrentMediaTime`; nil when the sample carries none.
        let displayTime: Double?
    }

    private static let machTimebase: mach_timebase_info_data_t = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return timebase
    }()

    private static let repeatTimerInterval: Double = 0.1
    private static let statsInterval: Double = 5.0
    /// A frame the capturer has not finished after this long no longer holds the next one back.
    private static let maxFrameInFlightDuration: Double = 1.0

    private let videoQueue = DispatchQueue(label: "org.telegram.Telegram.screencast-capturekit.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "org.telegram.Telegram.screencast-capturekit.audio", qos: .userInteractive)

    /// `ownership.owner`, for the sample queues: updated on the main queue after every change.
    private let sampleOwner = Atomic<ScreenCaptureKitScreencastClient?>(value: nil)
    /// `stream`, for the sample queues: samples of any other stream are dropped (a replaced stream keeps
    /// delivering until its stop completes, and its frames and audio would interleave with the new one's).
    private let sampleStream = Atomic<SCStream?>(value: nil)

    // Main queue.
    private var isObservingPicker = false
    private var stream: SCStream? {
        didSet {
            let stream = self.stream
            let _ = self.sampleStream.modify { _ in stream }
        }
    }
    private var isCaptureStarted = false
    private var ownership = ScreencastShareOwnership<ScreenCaptureKitScreencastClient>()

    // videoQueue.
    private var isVideoRunning = false
    private var scheduler = ScreencastFrameScheduler()
    private var latestFrame: Frame?
    private var frameInFlight = ScreencastFrameInFlight(maxDuration: ScreenCaptureKitScreencastSource.maxFrameInFlightDuration)
    private var repeatTimer: DispatchSourceTimer?
    private var didLogFrameFormat = false
    private var statsWindowStart: Double = 0.0
    private var statsDeliveredFrames = 0
    private var statsRepeatedFrames = 0
    private var timingStats = ScreencastFrameTimingStats()
    // The GPU scaler bringing frames down to ScreencastCaptureSize, and its output pool.
    private var pixelTransferSession: VTPixelTransferSession?
    private var scaledBufferPool: CVPixelBufferPool?
    private var scaledBufferWidth = 0
    private var scaledBufferHeight = 0
    private var scaledBufferFormat: OSType = 0
    private var didLogScalingFailure = false

    // audioQueue.
    private let audioConverter = ScreencastAudioConverter()

    private override init() {
        super.init()
    }

    // MARK: - Clients

    private func updateSampleOwner() {
        let owner = self.ownership.owner
        let _ = self.sampleOwner.modify { _ in owner }
    }

    fileprivate func handOver(from client: ScreenCaptureKitScreencastClient, to other: ScreenCaptureKitScreencastClient) {
        Queue.mainQueue().async {
            guard self.ownership.handOver(from: client, to: other) else {
                return
            }
            // A private call moving to the conference it was upgraded to: the conference takes the
            // running share over without a new pick.
            screencastCaptureKitLog("the share passes to another call")
            self.updateSampleOwner()
            client.isActivePromise.set(false)
            if self.isCaptureStarted {
                other.isActivePromise.set(true)
            }
        }
    }

    fileprivate func clientDetached(_ client: ScreenCaptureKitScreencastClient) {
        Queue.mainQueue().async {
            switch self.ownership.detached(client) {
            case .none:
                break
            case .stop:
                // Nobody consumes the frames any more: do not keep capturing the screen.
                self.stopStream(reason: "the call detached")
            }
        }
    }

    fileprivate func stop(from client: ScreenCaptureKitScreencastClient) {
        Queue.mainQueue().async {
            if self.ownership.isOwner(client) {
                self.stopStream(reason: "stopped by the call")
            }
        }
    }

    // MARK: - Picker

    fileprivate func presentPicker(from client: ScreenCaptureKitScreencastClient) {
        Queue.mainQueue().async {
            self.ownership.presentedPicker(client)

            let picker = SCContentSharingPicker.shared
            if !self.isObservingPicker {
                self.isObservingPicker = true
                picker.add(self)
            }
            // The call owns the microphone and the camera; the picker offers neither.
            // (Those two controls exist in the iOS picker only; the Mac picker never shows them.)
            #if !targetEnvironment(macCatalyst)
            var configuration = picker.defaultConfiguration
            configuration.showsMicrophoneControl = false
            configuration.showsCameraControl = false
            picker.defaultConfiguration = configuration
            #endif
            picker.isActive = true
            screencastCaptureKitLog("presenting the picker")
            picker.present()
        }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Queue.mainQueue().async {
            screencastCaptureKitLog("picker cancelled")
            self.ownership.cancelledPick()
            self.deactivatePickerIfIdle()
        }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Queue.mainQueue().async {
            self.startStream(filter: filter)
        }
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Queue.mainQueue().async {
            screencastCaptureKitLog("picker failed to start: \(describeCaptureKitError(error))")
            self.ownership.cancelledPick()
            self.deactivatePickerIfIdle()
        }
    }

    private func deactivatePickerIfIdle() {
        if self.stream == nil && self.isObservingPicker {
            SCContentSharingPicker.shared.isActive = false
        }
    }

    // MARK: - Stream lifecycle (main queue)

    private func startStream(filter: SCContentFilter) {
        // A pick belongs to the call that presented the picker; a pick while sharing with no new
        // presenter (the system's own re-pick) stays with the call that owns the share.
        guard case let .start(newOwner, previousOwner) = self.ownership.picked() else {
            screencastCaptureKitLog("a pick with no call to share into; ignored")
            self.deactivatePickerIfIdle()
            return
        }

        // A new pick while sharing replaces the stream. For the same call, its isActive stays true, so
        // the call keeps its screencast participant.
        if let previousStream = self.stream {
            self.stream = nil
            self.isCaptureStarted = false
            screencastCaptureKitLog("replacing the running stream")
            previousStream.stopCapture { error in
                if let error {
                    screencastCaptureKitLog("stopping the replaced stream failed: \(describeCaptureKitError(error))")
                }
            }
        }
        self.updateSampleOwner()
        if let previousOwner, previousOwner !== newOwner {
            screencastCaptureKitLog("the share moves to another call")
            previousOwner.isActivePromise.set(false)
        }

        // No width/height: the full-display filter's content rect does not describe the frames iOS
        // delivers (it reported 1280x720 at scale 3 for a 2007x2853 screen), and the frames come at the
        // screen's size anyway. They are brought down to ScreencastCaptureSize in deliver().
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.sampleRate = 48000
        configuration.channelCount = 1
        configuration.excludesCurrentProcessAudio = true

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.videoQueue)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.audioQueue)
        } catch let error {
            screencastCaptureKitLog("adding the stream outputs failed: \(describeCaptureKitError(error))")
            self.didEndStream()
            return
        }
        self.stream = stream
        self.videoQueue.async {
            self.beginVideo()
        }

        screencastCaptureKitLog("starting capture (content \(filter.contentRect.size), scale \(filter.pointPixelScale))")
        stream.startCapture { error in
            Queue.mainQueue().async {
                guard self.stream === stream else {
                    return
                }
                if let error {
                    screencastCaptureKitLog("starting capture failed: \(describeCaptureKitError(error))")
                    self.stream = nil
                    self.didEndStream()
                } else {
                    screencastCaptureKitLog("capture started")
                    self.isCaptureStarted = true
                    self.ownership.owner?.isActivePromise.set(true)
                }
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Queue.mainQueue().async {
            guard self.stream === stream else {
                return
            }
            // The user stopped it from the system, or the system did (e.g. backgrounded without the
            // screen-capture background mode).
            screencastCaptureKitLog("stream stopped: \(describeCaptureKitError(error))")
            self.stream = nil
            self.didEndStream()
        }
    }

    private func stopStream(reason: String) {
        if let stream = self.stream {
            self.stream = nil
            screencastCaptureKitLog("stopping capture: \(reason)")
            stream.stopCapture { error in
                if let error {
                    screencastCaptureKitLog("stopping capture failed: \(describeCaptureKitError(error))")
                }
            }
        }
        self.didEndStream()
    }

    /// The share is over (no stream remains): frames stop, the owning call is told, the picker goes
    /// inactive. The owner is cleared before it is told, so a stop it sends back is a no-op.
    private func didEndStream() {
        self.isCaptureStarted = false
        self.videoQueue.async {
            self.endVideo()
        }
        let previousOwner = self.ownership.ended()
        self.updateSampleOwner()
        previousOwner?.isActivePromise.set(false)
        self.deactivatePickerIfIdle()
    }

    // MARK: - Samples

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard self.sampleStream.with({ $0 }) === stream else {
            return
        }
        if type == .screen {
            self.handleScreenSample(sampleBuffer)
        } else if type == .audio {
            self.handleAudioSample(sampleBuffer)
        }
    }

    /// audioQueue.
    private func handleAudioSample(_ sampleBuffer: CMSampleBuffer) {
        guard let audioData = self.sampleOwner.with({ $0 })?.currentAudioData else {
            return
        }
        if let data = self.audioConverter.convert(sampleBuffer: sampleBuffer) {
            audioData(data)
        }
    }

    /// videoQueue.
    private func handleScreenSample(_ sampleBuffer: CMSampleBuffer) {
        guard self.isVideoRunning, sampleBuffer.isValid else {
            return
        }
        let info = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        let status = (info?[.status] as? NSNumber)?.intValue
        guard ScreencastFrameStatus.carriesImage(statusRawValue: status), let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        var rotation: CGImagePropertyOrientation = .up
        if let value = (info?[.videoOrientation] as? NSNumber)?.uint32Value, let orientation = CGImagePropertyOrientation(rawValue: value) {
            rotation = orientation
        }
        let timebase = ScreenCaptureKitScreencastSource.machTimebase
        let displayTime = ((info?[.displayTime] as? NSNumber)?.uint64Value).map {
            ScreencastFrameTimingStats.seconds(machAbsoluteTime: $0, numer: timebase.numer, denom: timebase.denom)
        }
        let now = CACurrentMediaTime()

        if !self.didLogFrameFormat {
            self.didLogFrameFormat = true
            let displayTimeText = displayTime.map { String(format: "%.4f", $0) } ?? "none"
            let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            screencastCaptureKitLog("first frame: pixel format \(fourCharacterCode(CVPixelBufferGetPixelFormatType(pixelBuffer))), \(CVPixelBufferGetWidth(pixelBuffer))x\(CVPixelBufferGetHeight(pixelBuffer)), orientation \(rotation.rawValue); display time \(displayTimeText), presentation time \(String(format: "%.4f", presentationTime)), now \(String(format: "%.4f", now))")
        }

        let frame = Frame(pixelBuffer: pixelBuffer, rotation: rotation, displayTime: displayTime)
        self.latestFrame = frame
        let decision = self.scheduler.frameArrived(at: now, isPreviousFrameInFlight: self.frameInFlight.isInFlight(at: now))
        self.timingStats.imageArrived(displayTime: displayTime, at: now, decision: decision)
        if decision == .send {
            self.statsDeliveredFrames += 1
            self.deliver(frame, now: now)
        }
    }

    /// videoQueue: sends a held-back latest frame once the stream is quiet, or repeats it while the
    /// screen is still (`ScreencastFrameScheduler`).
    private func repeatTimerFired() {
        guard self.isVideoRunning else {
            return
        }
        let now = CACurrentMediaTime()
        if let frame = self.latestFrame {
            switch self.scheduler.tick(at: now, isPreviousFrameInFlight: self.frameInFlight.isInFlight(at: now)) {
            case .none:
                break
            case .sendLatest:
                self.statsDeliveredFrames += 1
                self.timingStats.heldBackFrameSent(displayTime: frame.displayTime, at: now)
                self.deliver(frame, now: now)
            case .repeatLatest:
                self.statsRepeatedFrames += 1
                self.deliver(frame, now: now)
            }
        }

        let elapsed = now - self.statsWindowStart
        if elapsed >= ScreenCaptureKitScreencastSource.statsInterval {
            let framesPerSecond = Double(self.statsDeliveredFrames) / elapsed
            screencastCaptureKitLog("delivered \(self.statsDeliveredFrames) frames (\(String(format: "%.1f", framesPerSecond)) fps) and \(self.statsRepeatedFrames) idle repeats in \(String(format: "%.1f", elapsed)) s")
            screencastCaptureKitLog(self.timingStats.takeSummary())
            self.statsWindowStart = now
            self.statsDeliveredFrames = 0
            self.statsRepeatedFrames = 0
        }
    }

    /// videoQueue: `pixelBuffer` brought down to `ScreencastCaptureSize` on the GPU; the frame itself when it
    /// already has that size, or when scaling fails.
    private func encodedPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let target = ScreencastCaptureSize.encodedSize(width: width, height: height)
        if target.width == width && target.height == height {
            return pixelBuffer
        }
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        if self.scaledBufferPool == nil || self.scaledBufferWidth != target.width || self.scaledBufferHeight != target.height || self.scaledBufferFormat != format {
            let attributes: [String: Any] = [
                kCVPixelBufferWidthKey as String: target.width,
                kCVPixelBufferHeightKey as String: target.height,
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            var pool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
            self.scaledBufferPool = pool
            self.scaledBufferWidth = target.width
            self.scaledBufferHeight = target.height
            self.scaledBufferFormat = format
            screencastCaptureKitLog("encoding \(width)x\(height) frames at \(target.width)x\(target.height)")
        }
        if self.pixelTransferSession == nil {
            var session: VTPixelTransferSession?
            if VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &session) == noErr {
                self.pixelTransferSession = session
            }
        }
        guard let pool = self.scaledBufferPool, let session = self.pixelTransferSession else {
            return pixelBuffer
        }
        var scaledBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &scaledBuffer) == kCVReturnSuccess, let scaledBuffer else {
            return pixelBuffer
        }
        let status = VTPixelTransferSessionTransferImage(session, from: pixelBuffer, to: scaledBuffer)
        if status != noErr {
            if !self.didLogScalingFailure {
                self.didLogScalingFailure = true
                screencastCaptureKitLog("scaling a frame failed: \(status); sending frames at their own size")
            }
            return pixelBuffer
        }
        return scaledBuffer
    }

    /// videoQueue.
    private func deliver(_ frame: Frame, now: Double) {
        guard let sink = self.sampleOwner.with({ $0 })?.currentSink else {
            return
        }
        guard let sampleBuffer = sampleBufferFromPixelBuffer(pixelBuffer: self.encodedPixelBuffer(frame.pixelBuffer)) else {
            return
        }
        let generation = self.frameInFlight.sent(at: now)
        sink.injectSampleBuffer(sampleBuffer, rotation: frame.rotation, completion: {
            // On the media thread, once the capturer has converted the frame. A frame held back
            // meanwhile is not sent from here: the next one arrives on time, and the tick sends it if
            // the stream has gone quiet.
            let completedAt = CACurrentMediaTime()
            self.videoQueue.async {
                self.frameInFlight.completed(generation: generation)
                if self.isVideoRunning {
                    self.timingStats.conversionCompleted(duration: completedAt - now)
                }
            }
        })
    }

    /// videoQueue.
    private func beginVideo() {
        self.isVideoRunning = true
        self.scheduler = ScreencastFrameScheduler()
        self.latestFrame = nil
        self.frameInFlight.reset()
        self.didLogFrameFormat = false
        self.statsWindowStart = CACurrentMediaTime()
        self.statsDeliveredFrames = 0
        self.statsRepeatedFrames = 0
        self.timingStats = ScreencastFrameTimingStats()

        if self.repeatTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: self.videoQueue)
            timer.schedule(deadline: .now() + ScreenCaptureKitScreencastSource.repeatTimerInterval, repeating: ScreenCaptureKitScreencastSource.repeatTimerInterval)
            timer.setEventHandler(handler: {
                self.repeatTimerFired()
            })
            timer.resume()
            self.repeatTimer = timer
        }
    }

    /// videoQueue.
    private func endVideo() {
        guard self.isVideoRunning else {
            return
        }
        self.isVideoRunning = false
        self.repeatTimer?.cancel()
        self.repeatTimer = nil
        // Releases the last captured buffer back to ScreenCaptureKit's pool, and the scaled frames' pool.
        self.latestFrame = nil
        self.frameInFlight.reset()
        self.scaledBufferPool = nil
    }
}

#endif
