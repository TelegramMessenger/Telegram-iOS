import Foundation
import AVFoundation
import CoreMedia
import QuartzCore
import VideoToolbox
import TelegramCore

/// A video end of the player that decodes and keeps frames for its owner instead of showing them. It takes what the
/// player gives an AVSampleBufferDisplayLayer, through the same protocol.
///
/// - Compressed samples are decoded by a `VTDecompressionSession` (hardware, VideoToolbox's default) into
///   IOSurface-backed buffers; decoded ones are kept as they are when IOSurface-backed, otherwise copied once into one
///   (layers show only IOSurface-backed buffers).
/// - The owner takes frames with `frame(atOrBefore:)` at its own pace (a display link), against the player's clock
///   (`timebase`, `time(atHostTime:)`); taking frames is what makes room for more.
///
/// `enqueue`, `flush` and the readiness calls come from the player's queue; `frame(atOrBefore:)` and `onFrame` are the
/// main queue's.
public final class MediaPlayerFrameOutput: NSObject, AVQueuedSampleBufferRendering {
    public struct Frame {
        public let pixelBuffer: CVPixelBuffer
        /// Movie seconds.
        public let presentationTime: Double

        public init(pixelBuffer: CVPixelBuffer, presentationTime: Double) {
            self.pixelBuffer = pixelBuffer
            self.presentationTime = presentationTime
        }
    }

    /// Frames kept ahead of the clock before the output stops asking for more.
    public static let maxQueuedFrames = 6

    private let lock = NSLock()
    private var currentTimebase: CMTimebase
    /// Kept frames, ascending by presentation time: at most one at or before the clock (the one to show), the rest
    /// ahead of it.
    private var frames: [Frame] = []
    /// Bumped by every flush: a frame decoded for an earlier generation is dropped.
    private var generation = 0
    private var request: (id: Int, queue: DispatchQueue, block: @Sendable () -> Void)?
    private var nextRequestId = 0
    /// The request's block is on its way to its queue.
    private var isRequestScheduled = false

    /// The decoder's state: `enqueue` runs on the player's queue, `flush` may come from another (recursive: a sample
    /// that resets the decoder flushes from inside `enqueue`).
    private let decoderLock = NSRecursiveLock()
    private var decompressionSession: VTDecompressionSession?
    private var transferPool: CVPixelBufferPool?
    private var transferPoolFormat: (width: Int, height: Int, pixelFormat: OSType)?
    private var didLogTransfer = false
    /// A decode failure that keeps the session, or a session that cannot be created, is logged once until the format
    /// changes or the output is flushed.
    private var decodeFailureLog = DecodeFailureLog()

    /// Main queue, after each decoded frame is kept.
    public var onFrame: (() -> Void)?
    /// Main queue, once: the first frame is kept (the node's `hasSentFramesToDisplay`).
    var onFirstFrame: (() -> Void)?
    private var didNotifyFirstFrame = false
    /// Main queue: the clock's rate changed, or the output follows another clock. A paused player that resumes keeps
    /// frames it already has until they are taken, so an owner that stops drawing while the clock stands learns here
    /// when to draw again.
    public var onClockChanged: (() -> Void)?
    private var clockObserver: NSObjectProtocol?

    public var timebase: CMTimebase {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.currentTimebase
    }

    public override init() {
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        let created = timebase!
        CMTimebaseSetTime(created, time: .zero)
        CMTimebaseSetRate(created, rate: 0.0)
        self.currentTimebase = created
        super.init()
    }

    deinit {
        if let session = self.decompressionSession {
            VTDecompressionSessionInvalidate(session)
        }
        if let clockObserver = self.clockObserver {
            NotificationCenter.default.removeObserver(clockObserver)
        }
    }

    /// The player's clock: `ChunkMediaPlayerV2`'s render synchronizer's timebase, the legacy player's control timebase.
    public func setTimebase(_ timebase: CMTimebase) {
        // CoreMedia posts a timebase's notifications to the default center too, with the timebase as the object.
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name(kCMTimebaseNotification_EffectiveRateChanged as String), object: timebase, queue: nil, using: { [weak self] _ in
            DispatchQueue.main.async {
                self?.onClockChanged?()
            }
        })
        self.lock.lock()
        self.currentTimebase = timebase
        let previousObserver = self.clockObserver
        self.clockObserver = observer
        self.lock.unlock()
        if let previousObserver {
            NotificationCenter.default.removeObserver(previousObserver)
        }
        DispatchQueue.main.async { [weak self] in
            self?.onClockChanged?()
        }
    }

    /// The clock's time at `hostTime` (`CACurrentMediaTime()`'s timeline): a display link's target time maps to the
    /// frame it should show.
    public func time(atHostTime hostTime: CFTimeInterval) -> Double {
        let timebase = self.timebase
        let now = CMTimebaseGetTime(timebase).seconds
        guard now.isFinite else {
            return 0.0
        }
        return now + (hostTime - CACurrentMediaTime()) * CMTimebaseGetRate(timebase)
    }

    // MARK: AVQueuedSampleBufferRendering

    public func enqueue(_ sampleBuffer: CMSampleBuffer) {
        self.decoderLock.lock()
        defer { self.decoderLock.unlock() }
        if Self.boolAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding) {
            self.flush()
        }
        let doNotDisplay = Self.sampleAttachment(sampleBuffer, key: kCMSampleAttachmentKey_DoNotDisplay)
        let generation = self.currentGeneration()
        if let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            if doNotDisplay {
                return
            }
            // The output timestamp, as the decoder's frames and the display layer: movie time (edits applied).
            let time = CMSampleBufferGetOutputPresentationTimeStamp(sampleBuffer).seconds
            if CVPixelBufferGetIOSurface(imageBuffer) != nil {
                self.keep(Frame(pixelBuffer: imageBuffer, presentationTime: time), generation: generation)
            } else if let copy = self.transferred(imageBuffer) {
                self.keep(Frame(pixelBuffer: copy, presentationTime: time), generation: generation)
            }
            return
        }
        self.decode(sampleBuffer, doNotDisplay: doNotDisplay, generation: generation, isRetry: false)
    }

    public func flush() {
        self.decoderLock.lock()
        self.decodeFailureLog.flushed()
        if let session = self.decompressionSession {
            // Pending output belongs to the old generation and is dropped as it arrives.
            VTDecompressionSessionWaitForAsynchronousFrames(session)
        }
        self.decoderLock.unlock()
        self.lock.lock()
        self.generation += 1
        self.frames.removeAll()
        self.lock.unlock()
    }

    public var isReadyForMoreMediaData: Bool {
        let now = CMTimebaseGetTime(self.timebase).seconds
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.framesAhead(of: now) < Self.maxQueuedFrames
    }

    public func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void) {
        self.lock.lock()
        self.nextRequestId += 1
        self.request = (self.nextRequestId, queue, block)
        self.isRequestScheduled = false
        self.lock.unlock()
        self.runRequestIfReady()
    }

    public func stopRequestingMediaData() {
        self.lock.lock()
        self.request = nil
        self.isRequestScheduled = false
        self.lock.unlock()
    }

    public var hasSufficientMediaDataForReliablePlaybackStart: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return !self.frames.isEmpty
    }

    // MARK: The owner

    /// The latest kept frame at or before `time`; the frames before it are released, and a waiting request for more
    /// data runs once there is room. Main queue.
    public func frame(atOrBefore time: Double) -> Frame? {
        self.lock.lock()
        let tolerance = 0.0001
        guard let index = self.frames.lastIndex(where: { $0.presentationTime <= time + tolerance }) else {
            self.lock.unlock()
            return nil
        }
        let frame = self.frames[index]
        let released = index > 0
        if released {
            self.frames.removeFirst(index)
        }
        self.lock.unlock()
        if released {
            self.runRequestIfReady()
        }
        return frame
    }

    /// For a clock that stands (paused): the latest kept frame at or before `time`, or, with none, the earliest one after
    /// it. A seek while paused (a scrub) stands the clock between two frames, and the player displays nothing from
    /// before the seek, so the frame that shows the seek's time is the first one after it. Releases as
    /// `frame(atOrBefore:)` does. Main queue.
    public func frame(forStandingClockAt time: Double) -> Frame? {
        if let frame = self.frame(atOrBefore: time) {
            return frame
        }
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.frames.first
    }

    /// A seek emptied the output after it had kept frames: an owner drawing a standing clock has nothing for it until the
    /// player decodes again, which a paused player does not do by itself (`ChunkMediaPlayerV2` asks for data only while
    /// its clock runs). Before its first frame the output never needs one this way: a paused message keeps its preview,
    /// as before.
    var needsFrameForStandingClock: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.didNotifyFirstFrame && self.frames.isEmpty
    }

    // MARK: Internals

    private func currentGeneration() -> Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.generation
    }

    /// Frames after `time`. Under the lock.
    private func framesAhead(of time: Double) -> Int {
        var count = 0
        for frame in self.frames.reversed() {
            if frame.presentationTime > time {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    private func keep(_ frame: Frame, generation: Int) {
        let now = CMTimebaseGetTime(self.timebase).seconds
        self.lock.lock()
        guard generation == self.generation else {
            self.lock.unlock()
            return
        }
        // Decode order is not presentation order (frame reordering): insert in place.
        let index = self.frames.firstIndex(where: { $0.presentationTime > frame.presentationTime }) ?? self.frames.count
        if index > 0, abs(self.frames[index - 1].presentationTime - frame.presentationTime) < 0.0001 {
            self.frames[index - 1] = frame
        } else {
            self.frames.insert(frame, at: index)
        }
        // A frame behind the clock that is not the one to show is never shown: nobody may be taking frames.
        if let shown = self.frames.lastIndex(where: { $0.presentationTime <= now }), shown > 0 {
            self.frames.removeFirst(shown)
        }
        let notifyFirst = !self.didNotifyFirstFrame
        self.didNotifyFirstFrame = true
        self.lock.unlock()
        DispatchQueue.main.async {
            if notifyFirst {
                self.onFirstFrame?()
            }
            self.onFrame?()
        }
    }

    private func runRequestIfReady() {
        self.lock.lock()
        guard let request = self.request, !self.isRequestScheduled else {
            self.lock.unlock()
            return
        }
        self.lock.unlock()
        guard self.isReadyForMoreMediaData else {
            return
        }
        self.lock.lock()
        self.isRequestScheduled = true
        self.lock.unlock()
        request.queue.async {
            self.lock.lock()
            let current = self.request
            self.isRequestScheduled = false
            self.lock.unlock()
            // A request replaced or stopped meanwhile is not run.
            guard let current, current.id == request.id else {
                return
            }
            current.block()
        }
    }

    private func decode(_ sampleBuffer: CMSampleBuffer, doNotDisplay: Bool, generation: Int, isRetry: Bool) {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            return
        }
        if let session = self.decompressionSession, !VTDecompressionSessionCanAcceptFormatDescription(session, formatDescription: format) {
            VTDecompressionSessionInvalidate(session)
            self.decompressionSession = nil
            self.decodeFailureLog.sessionMadeForNewFormat()
        }
        if self.decompressionSession == nil {
            // A session recreated after a failure (the retry) does not re-arm the log: a decoder that keeps failing
            // logs once until the format changes or the output is flushed.
            let (made, createStatus) = Self.makeSession(format: format)
            self.decompressionSession = made
            if made == nil, self.decodeFailureLog.failed() {
                Logger.shared.log("MediaPlayerFrameOutput", "decompression session failed: \(createStatus)")
            }
        }
        guard let session = self.decompressionSession else {
            return
        }
        // The handler is this sample's own: it gets this sample's frame (decode order, no delay without temporal
        // processing), at the sample's output presentation time. Without asynchronous decompression the decoder "is
        // compelled to emit every frame before it returns" (VTErrors.h), so the frame is kept by the time `enqueue`
        // returns and readiness counts it at once. No `VTDecompressionSessionWaitForAsynchronousFrames` after it: with
        // the decoder out of process (videocodecd) that is one more synchronous message for every frame, for nothing.
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sampleBuffer, flags: [], infoFlagsOut: nil, outputHandler: { [weak self] status, infoFlags, imageBuffer, presentationTime, _ in
            guard let self, !doNotDisplay, status == noErr, !infoFlags.contains(.frameDropped), let imageBuffer else {
                return
            }
            self.keep(Frame(pixelBuffer: imageBuffer, presentationTime: presentationTime.seconds), generation: generation)
        })
        if Self.recreatesSession(after: status), !isRetry {
            VTDecompressionSessionInvalidate(session)
            self.decompressionSession = nil
            self.decodeFailureLog.sessionRecreatedAfterFailure()
            self.decode(sampleBuffer, doNotDisplay: doNotDisplay, generation: generation, isRetry: true)
        } else if status != noErr, self.decodeFailureLog.failed() {
            Logger.shared.log("MediaPlayerFrameOutput", "decode failed: \(status)")
        }
    }

    /// When a decode failure that keeps the session is logged: once, and again only after the format changed or the
    /// output was flushed (never because the session was recreated after a failure).
    struct DecodeFailureLog {
        private var didLog = false

        /// True when this failure is to be logged.
        mutating func failed() -> Bool {
            if self.didLog {
                return false
            }
            self.didLog = true
            return true
        }

        mutating func sessionMadeForNewFormat() {
            self.didLog = false
        }

        mutating func flushed() {
            self.didLog = false
        }

        /// A session recreated after -12903/-12911: nothing re-arms.
        mutating func sessionRecreatedAfterFailure() {
        }
    }

    /// Whether a failed decode means the decoder itself is gone, so its session is invalidated and made anew (as WebRTC's
    /// H264 decoder does): an invalid session, or a decoder that malfunctioned. Any other status (bad data in one frame)
    /// drops that frame and keeps the session. A recreated session starts decoding at the failing sample, usually not a
    /// sync sample, so frames may be missing or garbled until the next keyframe (as on the old -12903 path).
    static func recreatesSession(after status: OSStatus) -> Bool {
        return status == kVTInvalidSessionErr || status == kVTVideoDecoderMalfunctionErr
    }

    private static func makeSession(format: CMFormatDescription) -> (VTDecompressionSession?, OSStatus) {
        let destination: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: destination as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
        return (status == noErr ? session : nil, status)
    }

    /// `imageBuffer` copied into an IOSurface-backed buffer of its size and format.
    private func transferred(_ imageBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(imageBuffer)
        let height = CVPixelBufferGetHeight(imageBuffer)
        let pixelFormat = CVPixelBufferGetPixelFormatType(imageBuffer)
        if self.transferPoolFormat.map({ $0.width != width || $0.height != height || $0.pixelFormat != pixelFormat }) ?? true {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
            var pool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
            self.transferPool = pool
            self.transferPoolFormat = (width, height, pixelFormat)
            self.didLogTransfer = false
        }
        guard let pool = self.transferPool else {
            return nil
        }
        var destination: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destination) == kCVReturnSuccess, let destination else {
            return nil
        }
        // Same size and format: a copy of the rows (VTPixelTransferSession, which would convert, is iOS 16+).
        guard Self.copyPixels(from: imageBuffer, to: destination) else {
            return nil
        }
        if !self.didLogTransfer {
            self.didLogTransfer = true
            Logger.shared.log("MediaPlayerFrameOutput", "copying decoded \(width)x\(height) frames without an IOSurface into one")
        }
        CVBufferPropagateAttachments(imageBuffer, destination)
        return destination
    }

    /// Every plane's rows of `source` into `destination`, a buffer of the same size and pixel format.
    private static func copyPixels(from source: CVPixelBuffer, to destination: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        func copyRows(_ from: UnsafeMutableRawPointer, _ fromStride: Int, _ to: UnsafeMutableRawPointer, _ toStride: Int, _ rows: Int) {
            let length = min(fromStride, toStride)
            for row in 0 ..< rows {
                memcpy(to + row * toStride, from + row * fromStride, length)
            }
        }
        if CVPixelBufferIsPlanar(source) {
            let planes = CVPixelBufferGetPlaneCount(source)
            guard planes == CVPixelBufferGetPlaneCount(destination) else {
                return false
            }
            for plane in 0 ..< planes {
                guard let from = CVPixelBufferGetBaseAddressOfPlane(source, plane), let to = CVPixelBufferGetBaseAddressOfPlane(destination, plane) else {
                    return false
                }
                copyRows(from, CVPixelBufferGetBytesPerRowOfPlane(source, plane), to, CVPixelBufferGetBytesPerRowOfPlane(destination, plane), CVPixelBufferGetHeightOfPlane(source, plane))
            }
        } else {
            guard let from = CVPixelBufferGetBaseAddress(source), let to = CVPixelBufferGetBaseAddress(destination) else {
                return false
            }
            copyRows(from, CVPixelBufferGetBytesPerRow(source), to, CVPixelBufferGetBytesPerRow(destination), CVPixelBufferGetHeight(source))
        }
        return true
    }

    private static func boolAttachment(_ sampleBuffer: CMSampleBuffer, key: CFString) -> Bool {
        guard let value = CMGetAttachment(sampleBuffer, key: key, attachmentModeOut: nil) else {
            return false
        }
        return (value as? Bool) ?? false
    }

    private static func sampleAttachment(_ sampleBuffer: CMSampleBuffer, key: CFString) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]], let first = attachments.first else {
            return false
        }
        return (first[key] as? Bool) ?? false
    }

    /// Makes the next decode find its session invalid, as after the app returns from the background.
    func invalidateDecoderForTesting() {
        self.decoderLock.lock()
        defer { self.decoderLock.unlock() }
        if let session = self.decompressionSession {
            VTDecompressionSessionInvalidate(session)
        }
    }
}
