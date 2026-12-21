import Foundation
import AVFoundation
import DualRoundVideoFile
import DualRoundVideoModel

/// AVAssetWriter wrapper for the dual round video's file: an opaque H.264 `.mp4` holding the two cameras side by side
/// (`DualRoundVideoFrameGeometry`), one frame per frame of the clock camera, and the side track saying which camera is
/// on the left. The layout is not in the file: the message's metadata replays it, and the player draws it.
public final class RoundVideoWriter {
    public let url: URL
    /// Always false: the file is opaque (kept for the prototype's callers).
    public let hasAlpha: Bool = false
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    /// Which camera each written frame has on the left; nil when the writer could not take the track.
    private let sideTrack: DualRoundVideoSideTrackWriter?
    /// Video may be appended from another queue than audio (the quality line writes a little behind the
    /// camera): the bookkeeping below is shared, so it is locked.
    private let lock = NSLock()
    private var startTime: CMTime?
    private var lastVideoTime: CMTime?
    /// The frame before the last one: the last frame lasts as long as the previous interval.
    private var previousVideoTime: CMTime?
    /// Sound that came before the first picture was written (the session starts at the picture's time, which the
    /// camera delivers later than the microphone does its sound): what of it is from then on goes in first.
    private var earlyAudio: [CMSampleBuffer] = []

    public var pixelBufferPool: CVPixelBufferPool? {
        return self.adaptor.pixelBufferPool
    }

    /// Host time of every frame written so far, in order.
    public var frameTimes: [Double] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.writtenTimes
    }
    private var writtenTimes: [Double] = []
    /// Frames the encoder wasn't ready for (they are skipped).
    public private(set) var droppedFrames = 0

    /// The encoder can take a frame now.
    public var isReadyForVideo: Bool {
        return self.writer.status == .writing && self.videoInput.isReadyForMoreMediaData
    }

    /// The file can no longer be written (the encoder or the disk failed): what was written is lost at `finish`.
    public var hasFailed: Bool {
        return self.writer.status == .failed || self.debugHasFailed
    }

    /// Device and simulator checks, and tests (DEBUG builds only): `-DVMDebugWriterFailsAfter <seconds>` makes each
    /// part's writer fail once it has written that much, as an encoder or a full disk would; `-DVMDebugWriterFailsAtFinish
    /// YES` makes finishing the file fail. Either way the file is lost at `finish`.
    private var debugHasFailed: Bool {
        #if DEBUG
        guard UserDefaults.standard.object(forKey: "DVMDebugWriterFailsAfter") != nil else {
            return false
        }
        return self.duration >= UserDefaults.standard.double(forKey: "DVMDebugWriterFailsAfter")
        #else
        return false
        #endif
    }

    private static var debugFailsAtFinish: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "DVMDebugWriterFailsAtFinish")
        #else
        return false
        #endif
    }

    /// Why it failed, if it did.
    public var error: Error? {
        return self.writer.error
    }

    /// Host time of the file's first frame (its time zero), once there is one.
    public var startSeconds: Double? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.startTime?.seconds
    }

    public var duration: Double {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let startTime = self.startTime, let lastVideoTime = self.lastVideoTime else {
            return 0.0
        }
        return (lastVideoTime - startTime).seconds
    }

    #if DEBUG
    private var didLogFailure = false
    private var didLogAudio = false

    /// The error and what lies under it (the encoder's OSStatus, for one).
    static func describe(_ error: Error?) -> String {
        guard let error = error as NSError? else {
            return "no error"
        }
        var text = "\(error.domain) \(error.code) \(error.localizedDescription)"
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += " ← \(underlying.domain) \(underlying.code) \(underlying.localizedDescription)"
        }
        return text
    }
    #endif

    /// Bits a second for the picture: the 1.2 Mbit/s a 576 frame had, scaled by the pixels of both sides
    /// (1.2 × (576² + 272²) / 576²).
    static let videoBitRate = 1_470_000

    public init(url: URL, geometry: DualRoundVideoFrameGeometry, audio: Bool) throws {
        self.url = url
        try? FileManager.default.removeItem(at: url)
        self.writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: geometry.width,
            AVVideoHeightKey: geometry.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Self.videoBitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: DualRoundVideoPipeline.frameRate
            ] as [String: Any]
        ]
        self.videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        self.videoInput.expectsMediaDataInRealTime = true
        self.adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: self.videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: geometry.width,
            kCVPixelBufferHeightKey as String: geometry.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            // The pipeline draws into them with Metal (`DualRoundVideoDirectRenderer.renderSides`).
            kCVPixelBufferMetalCompatibilityKey as String: true
        ])
        self.writer.add(self.videoInput)

        let sideTrack = DualRoundVideoSideTrackWriter()
        if self.writer.canAdd(sideTrack.input) {
            self.writer.add(sideTrack.input)
            self.sideTrack = sideTrack
        } else {
            self.sideTrack = nil
        }

        if audio, !Self.debugDropsAudio {
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 48_000,
                AVEncoderBitRateKey: 64_000
            ])
            audioInput.expectsMediaDataInRealTime = true
            if self.writer.canAdd(audioInput) {
                self.writer.add(audioInput)
                self.audioInput = audioInput
            } else {
                self.audioInput = nil
            }
        } else {
            self.audioInput = nil
        }

        guard self.writer.startWriting() else {
            throw self.writer.error ?? NSError(domain: "RoundVideoWriter", code: 1)
        }
    }

    /// A frame of the file, `left` the camera its main side holds (the side track gets it once the frame is in).
    public func appendVideo(_ pixelBuffer: CVPixelBuffer, time: CMTime, left: DualCameraPosition) {
        guard self.writer.status == .writing else {
            #if DEBUG
            if self.writer.status == .failed, !self.didLogFailure {
                self.didLogFailure = true
                DebugLog.print("writer failed after \(self.writtenTimes.count) frames: \(Self.describe(self.writer.error))")
            }
            #endif
            return
        }
        self.lock.lock()
        if self.startTime == nil {
            self.writer.startSession(atSourceTime: time)
            self.startTime = time
        }
        let lastVideoTime = self.lastVideoTime
        self.lock.unlock()
        if let lastVideoTime, time <= lastVideoTime {
            return
        }
        if self.videoInput.isReadyForMoreMediaData, self.adaptor.append(pixelBuffer, withPresentationTime: time) {
            self.lock.lock()
            self.previousVideoTime = self.lastVideoTime
            self.lastVideoTime = time
            self.writtenTimes.append(time.seconds)
            self.lock.unlock()
            self.sideTrack?.setLeft(left, at: time)
        } else {
            self.droppedFrames += 1
        }
    }

    public func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        self.lock.lock()
        let startTime = self.startTime
        var buffers = [sampleBuffer]
        if startTime == nil {
            // (A quarter of a second is plenty: the first picture is never that much later.)
            if self.audioInput != nil {
                let latest = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                self.earlyAudio.append(sampleBuffer)
                self.earlyAudio.removeAll { CMTimeSubtract(latest, CMSampleBufferGetPresentationTimeStamp($0)).seconds > 0.25 }
            }
        } else if !self.earlyAudio.isEmpty {
            buffers = self.earlyAudio + buffers
            self.earlyAudio = []
        }
        self.lock.unlock()
        guard self.writer.status == .writing, let startTime, let audioInput = self.audioInput else {
            return
        }
        for buffer in buffers where CMSampleBufferGetPresentationTimeStamp(buffer) >= startTime {
            self.append(buffer, to: audioInput)
        }
    }

    private func append(_ sampleBuffer: CMSampleBuffer, to audioInput: AVAssetWriterInput) {
        #if DEBUG
        if !self.didLogAudio, let format = CMSampleBufferGetFormatDescription(sampleBuffer), let stream = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
            self.didLogAudio = true
            DebugLog.print("first audio: \(stream.mSampleRate) Hz, \(stream.mChannelsPerFrame) channels, format \(stream.mFormatID)")
        }
        #endif
        if audioInput.isReadyForMoreMediaData, !audioInput.append(sampleBuffer) {
            #if DEBUG
            DebugLog.print("audio append failed: writer \(self.writer.status.rawValue), \(Self.describe(self.writer.error))")
            #endif
        }
    }

    public func finish(completion: @escaping (URL?) -> Void) {
        self.lock.lock()
        let started = self.startTime != nil
        let lastVideoTime = self.lastVideoTime
        let previousVideoTime = self.previousVideoTime
        self.lock.unlock()
        guard self.writer.status == .writing, started, lastVideoTime != nil, !self.debugHasFailed, !Self.debugFailsAtFinish else {
            #if DEBUG
            DebugLog.print("writer not finishing: status \(self.writer.status.rawValue), started \(started), \(Self.describe(self.writer.error))\(self.debugHasFailed || Self.debugFailsAtFinish ? " (DVMDebugWriterFails…)" : "")")
            #endif
            if self.writer.status == .writing {
                self.writer.cancelWriting()
            }
            try? FileManager.default.removeItem(at: self.url)
            completion(nil)
            return
        }
        if let lastVideoTime {
            // End one frame after the last frame, otherwise that frame has no duration and is edited out
            // (and the held last frame would not match the frozen preview).
            var frame = CMTime(value: 1, timescale: 30)
            if let previous = previousVideoTime {
                let interval = CMTimeSubtract(lastVideoTime, previous).seconds
                frame = CMTime(seconds: min(max(interval, 1.0 / 60.0), 1.0 / 15.0), preferredTimescale: 600)
            }
            let end = CMTimeAdd(lastVideoTime, frame)
            self.sideTrack?.finish(at: end)
            self.writer.endSession(atSourceTime: end)
        }
        self.videoInput.markAsFinished()
        self.audioInput?.markAsFinished()
        self.writer.finishWriting { [writer, url] in
            if writer.status == .completed {
                completion(url)
            } else {
                #if DEBUG
                DebugLog.print("writer finished as \(writer.status.rawValue): \(Self.describe(writer.error))")
                #endif
                try? FileManager.default.removeItem(at: url)
                completion(nil)
            }
        }
    }

    /// Device checks: `-DVMDebugNoAudio 1` writes without sound (to tell an encoder's failure from an audio one).
    private static var debugDropsAudio: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "DVMDebugNoAudio")
        #else
        return false
        #endif
    }

    public func cancel() {
        if self.writer.status == .writing {
            self.writer.cancelWriting()
        }
        try? FileManager.default.removeItem(at: self.url)
    }
}
