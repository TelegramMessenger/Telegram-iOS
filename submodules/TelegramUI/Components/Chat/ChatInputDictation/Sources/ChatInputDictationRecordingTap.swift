import Foundation
import Accelerate
import AVFoundation
import SwiftSignalKit
import AccountContext

/// The audio of a voice recording, kept from its first moment, so that the recording can turn into dictation
/// partway through and the dictation still hears everything that was said. It listens from the moment the recording
/// starts; a consumer attached later first gets what was kept, as fast as it takes it, then the live audio, in order,
/// on one queue of its own.
///
/// A consumer attaches to the tap itself (the field's dictation: the tap hands what it kept over and stops keeping) or
/// to a `fork()` (the live card's: one per language it is heard in). A fork hears what the tap kept, then the live
/// audio, and the tap goes on keeping, so a later fork hears it all again; a fork's `stopListening` and `detach` are
/// its own.
///
/// The audio is kept as 16-bit samples at 16 kHz (the recognizers' rate), at most `maximumDuration` of it (the oldest
/// goes, in whole recognizer frames: `frameSamples`). Most recordings never become dictation, so keeping is only a
/// resample and a copy; the float buffers the recognizers take are made only once one is attached. Times (`cut`,
/// `seed`, `handedOverStart`) are seconds from the recording's start, as the voice draft's trim handles have them, also
/// once the oldest audio is gone.
public final class ChatInputDictationRecordingTap {
    public static let maximumDuration: Double = 150.0

    /// A buffer, and whether it is live (or replayed from what was kept).
    public typealias Consumer = (AVAudioPCMBuffer, Bool) -> Void

    /// What a recording that goes on in another recorder (one made from its voice draft) has heard before: the audio
    /// the draft holds, as far as it was kept.
    public struct Seed {
        fileprivate let samples: [Int16]
        /// The recording's length, in samples; `samples` are its last ones.
        fileprivate let recorded: Int
    }

    private static let sampleRate: Double = 16000.0
    private static let maximumSamples = Int(ChatInputDictationRecordingTap.maximumDuration * ChatInputDictationRecordingTap.sampleRate)
    /// tinyasr's frame (40 ms): the oldest audio goes in whole frames from where the first kept sample was (the
    /// recording's start, or what a cut or a seed kept of it), so a recognizer that starts over past the window hears its
    /// frames where the one before it heard them, and the words both wrote of the same sound are timed alike (the live
    /// card's seam, `chatInputDictationLiveJoinedTranscript`). What is kept is then at most a frame longer than
    /// `maximumDuration`, never shorter.
    private static let frameSamples = 640

    fileprivate let queue = DispatchQueue(label: "org.telegram.dictation.recordingTap", qos: .userInitiated)
    private var sampleTapDisposable: Disposable?

    // Queue only.
    private let keptFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var converterInputRate: Double = 0.0
    private var kept: [Int16] = []
    private var keptStart = 0
    /// The recording's length so far, in samples: where the next sample is. What is kept are its last ones.
    private var recorded = 0
    /// Where the recording was paused (`setPaused`): a cut applies to what came before.
    private var pausedAt: Int?
    private var isKeeping = true
    private var consumer: Consumer?
    /// The attached forks that hear the live audio, by `Fork.id`.
    private var forkConsumers: [Int: Consumer] = [:]

    private let forkIdLock = NSLock()
    private var nextForkId = 0

    private let startLock = NSLock()
    private var _handedOverStart: Double = 0.0

    /// `seed`: the recording goes on from a voice draft, and this tap has heard what it holds.
    public init(recorder: ManagedAudioRecorder, seed: Seed? = nil) {
        self.keptFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: ChatInputDictationRecordingTap.sampleRate, channels: 1, interleaved: true)!
        self.outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: ChatInputDictationRecordingTap.sampleRate, channels: 1, interleaved: false)!
        if let seed {
            self.kept = seed.samples
            self.recorded = seed.recorded
        }

        var inputFormat: AVAudioFormat?
        self.sampleTapDisposable = recorder.addSampleTap { [weak self] samples, sampleRate in
            guard let self, let base = samples.baseAddress, samples.count > 0 else {
                return
            }
            // The recorder's queue: one format for its fixed rate.
            if inputFormat?.sampleRate != sampleRate {
                inputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true)
            }
            guard let inputFormat, let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(samples.count)), let channel = buffer.int16ChannelData?[0] else {
                return
            }
            // Only valid during this call: copy, then move to our own queue.
            channel.update(from: base, count: samples.count)
            buffer.frameLength = AVAudioFrameCount(samples.count)
            self.queue.async {
                self.receive(buffer: buffer)
            }
        }
    }

    deinit {
        self.sampleTapDisposable?.dispose()
    }

    /// Where in the recording the first sample `attach` handed over was, in seconds: 0, unless the oldest audio had
    /// gone (`maximumDuration`; then a whole number of frames, `frameSamples`, past the first sample kept before, as a
    /// cut's start moves it). Settled before the first buffer reaches the consumer. Nothing is kept once the tap's own
    /// `attach` has taken it: a fork attached after that hears from where the recording is, on no frame.
    public var handedOverStart: Double {
        self.startLock.lock()
        defer {
            self.startLock.unlock()
        }
        return self._handedOverStart
    }

    /// Hands what was kept to `consumer`, then everything that follows, until `detach()`. The tap stops keeping.
    public func attach(_ consumer: @escaping Consumer) {
        self.queue.async {
            self.setHandedOverStart(self.keptOrigin)
            self.isKeeping = false
            self.replay(upTo: self.kept.count, to: consumer)
            self.kept = []
            self.keptStart = 0
            self.consumer = consumer
        }
    }

    /// Takes no more audio from the recorder; what was kept stays for `attach`. The forks hear no more either.
    public func stopListening() {
        self.sampleTapDisposable?.dispose()
        self.sampleTapDisposable = nil
    }

    /// Nothing more goes to the consumer, and nothing is kept. `completion` runs on the main queue once the consumer
    /// has had everything that came before.
    public func detach(completion: (() -> Void)? = nil) {
        self.stopListening()
        self.queue.async {
            self.consumer = nil
            self.isKeeping = false
            self.kept = []
            self.keptStart = 0
            if let completion {
                Queue.mainQueue().async(completion)
            }
        }
    }

    // MARK: - Forks

    /// Another source on the same audio, for a recognizer of its own: once attached it hears everything this tap has
    /// kept, then the live audio. This tap goes on keeping meanwhile.
    public func fork() -> Fork {
        self.forkIdLock.lock()
        let id = self.nextForkId
        self.nextForkId += 1
        self.forkIdLock.unlock()
        return Fork(source: self, id: id)
    }

    /// One consumer's view of a tap (`fork()`). Its `stopListening` and `detach` leave the tap and the other forks as
    /// they are.
    public final class Fork: ChatInputDictationAudioSource {
        private let source: ChatInputDictationRecordingTap
        fileprivate let id: Int

        // The source's queue only.
        fileprivate var isAttached = false
        fileprivate var isDetached = false
        /// Where the recording was when it stopped listening before it was attached: the replay ends there.
        fileprivate var stoppedAt: Int?

        private let startLock = NSLock()
        private var _handedOverStart: Double = 0.0

        fileprivate init(source: ChatInputDictationRecordingTap, id: Int) {
            self.source = source
            self.id = id
        }

        deinit {
            let source = self.source
            let id = self.id
            source.queue.async {
                source.forkConsumers[id] = nil
            }
        }

        public var handedOverStart: Double {
            self.startLock.lock()
            defer {
                self.startLock.unlock()
            }
            return self._handedOverStart
        }

        fileprivate func setHandedOverStart(_ value: Double) {
            self.startLock.lock()
            self._handedOverStart = value
            self.startLock.unlock()
        }

        public func attach(_ consumer: @escaping (AVAudioPCMBuffer, Bool) -> Void) {
            let source = self.source
            source.queue.async {
                source.attachFork(self, consumer: consumer)
            }
        }

        /// No more live audio for this fork; before it is attached, it will get what was kept up to now.
        public func stopListening() {
            let source = self.source
            source.queue.async {
                if self.isAttached {
                    source.forkConsumers[self.id] = nil
                } else if self.stoppedAt == nil {
                    self.stoppedAt = source.recorded
                }
            }
        }

        public func detach(completion: (() -> Void)?) {
            let source = self.source
            source.queue.async {
                self.isDetached = true
                source.forkConsumers[self.id] = nil
                if let completion {
                    Queue.mainQueue().async(completion)
                }
            }
        }
    }

    /// Queue only.
    private func attachFork(_ fork: Fork, consumer: @escaping Consumer) {
        guard !fork.isAttached, !fork.isDetached else {
            return
        }
        fork.isAttached = true
        fork.setHandedOverStart(self.keptOrigin)
        var end = self.kept.count
        if let stoppedAt = fork.stoppedAt {
            end = self.keptStart + max(0, min(self.kept.count - self.keptStart, stoppedAt - (self.recorded - (self.kept.count - self.keptStart))))
        }
        self.replay(upTo: end, to: consumer)
        if fork.stoppedAt == nil {
            self.forkConsumers[fork.id] = consumer
        }
    }

    // MARK: - A paused recording

    /// The recording is paused, or goes on. A `cut` applies to what was recorded up to the pause, so audio heard after
    /// the recording went on stays after it, even when it arrives before the cut does.
    public func setPaused(_ isPaused: Bool) {
        self.queue.async {
            self.pausedAt = isPaused ? self.recorded : nil
        }
    }

    /// The recording goes on trimmed to `range` (seconds from its start, as `ManagedAudioRecorder.resume` trims its
    /// voice draft when the handles cut its end): so does what this tap has kept, so that its forks hear what the
    /// recording holds.
    public func cut(keeping range: Range<Double>) {
        self.queue.async {
            let pausedAt = min(self.pausedAt ?? self.recorded, self.recorded)
            // Heard after the pause (and before this cut came in): it follows the trimmed draft.
            let heardAfterPause = self.recorded - pausedAt
            let afterStart = self.kept.count - min(heardAfterPause, self.kept.count - self.keptStart)
            let after = Array(self.kept[afterStart...])
            let before = Array(self.kept[self.keptStart ..< afterStart])
            let trimmed = ChatInputDictationRecordingTap.cut(before, recorded: pausedAt, keeping: range)
            self.kept = trimmed.samples + after
            self.keptStart = 0
            self.recorded = trimmed.recorded + heardAfterPause
            if self.pausedAt != nil {
                self.pausedAt = trimmed.recorded
            }
        }
    }

    /// What this tap has kept (`range`: only that part of the recording, in seconds from its start), for a tap on the
    /// recorder the recording goes on in.
    public func seed(keeping range: Range<Double>?) -> Seed {
        return self.queue.sync {
            let samples = Array(self.kept[self.keptStart...])
            guard let range else {
                return Seed(samples: samples, recorded: self.recorded)
            }
            let trimmed = ChatInputDictationRecordingTap.cut(samples, recorded: self.recorded, keeping: range)
            return Seed(samples: trimmed.samples, recorded: trimmed.recorded)
        }
    }

    /// `samples`, the last of a recording `recorded` long, as the recording trimmed to `range` holds them: its new
    /// length, and the part of `samples` in it.
    private static func cut(_ samples: [Int16], recorded: Int, keeping range: Range<Double>) -> (samples: [Int16], recorded: Int) {
        let lower = max(0, min(recorded, Int(range.lowerBound * ChatInputDictationRecordingTap.sampleRate)))
        let upper = max(lower, min(recorded, Int(range.upperBound * ChatInputDictationRecordingTap.sampleRate)))
        let origin = recorded - samples.count
        let keptLower = max(origin, lower)
        let keptUpper = max(keptLower, upper)
        return (Array(samples[(keptLower - origin) ..< (keptUpper - origin)]), upper - lower)
    }

    // MARK: - Queue only

    /// Where in the recording the first sample kept is, in seconds.
    private var keptOrigin: Double {
        return Double(self.recorded - (self.kept.count - self.keptStart)) / ChatInputDictationRecordingTap.sampleRate
    }

    private func setHandedOverStart(_ value: Double) {
        self.startLock.lock()
        self._handedOverStart = value
        self.startLock.unlock()
    }

    /// `kept[keptStart ..< end]`, in chunks of 100 ms, as a live recognizer would get them.
    private func replay(upTo end: Int, to consumer: Consumer) {
        let chunk = Int(ChatInputDictationRecordingTap.sampleRate / 10.0)
        self.kept.withUnsafeBufferPointer { kept in
            var offset = self.keptStart
            while offset < end {
                let count = min(chunk, end - offset)
                if let buffer = self.makeBuffer(samples: UnsafeBufferPointer(rebasing: kept[offset ..< offset + count])) {
                    consumer(buffer, false)
                }
                offset += count
            }
        }
    }

    private func makeBuffer(samples: UnsafeBufferPointer<Int16>) -> AVAudioPCMBuffer? {
        guard let base = samples.baseAddress, let buffer = AVAudioPCMBuffer(pcmFormat: self.outputFormat, frameCapacity: AVAudioFrameCount(samples.count)), let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        let count = vDSP_Length(samples.count)
        vDSP_vflt16(base, 1, channel, 1, count)
        var scale: Float = 1.0 / 32768.0
        vDSP_vsmul(channel, 1, &scale, channel, 1, count)
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }

    private func receive(buffer: AVAudioPCMBuffer) {
        guard self.isKeeping || self.consumer != nil || !self.forkConsumers.isEmpty, let converted = self.convert(buffer), let channel = converted.int16ChannelData?[0] else {
            return
        }
        let samples = UnsafeBufferPointer(start: channel, count: Int(converted.frameLength))
        self.recorded += samples.count
        if self.consumer != nil || !self.forkConsumers.isEmpty, let output = self.makeBuffer(samples: samples) {
            // One buffer for all: consumers only read it.
            self.consumer?(output, true)
            for consumer in self.forkConsumers.values {
                consumer(output, true)
            }
        }
        if self.isKeeping {
            self.kept.append(contentsOf: samples)
            let limit = ChatInputDictationRecordingTap.maximumSamples
            let excess = self.kept.count - self.keptStart - limit
            if excess > 0 {
                let frame = ChatInputDictationRecordingTap.frameSamples
                self.keptStart += (excess / frame) * frame
                // Compact now and then rather than on every chunk.
                if self.keptStart > limit / 4 {
                    self.kept.removeFirst(self.keptStart)
                    self.keptStart = 0
                }
            }
        }
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let inputFormat = buffer.format
        if inputFormat.sampleRate == self.keptFormat.sampleRate && inputFormat.commonFormat == .pcmFormatInt16 && inputFormat.channelCount == 1 {
            return buffer
        }
        if self.converter == nil || self.converter?.inputFormat != inputFormat {
            self.converter = AVAudioConverter(from: inputFormat, to: self.keptFormat)
            self.converter?.primeMethod = .none
            self.converterInputRate = inputFormat.sampleRate
        }
        guard let converter = self.converter else {
            return nil
        }
        let ratio = self.keptFormat.sampleRate / self.converterInputRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: self.keptFormat, frameCapacity: capacity) else {
            return nil
        }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error, withInputFrom: { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        })
        if status == .error || output.frameLength == 0 {
            return nil
        }
        return output
    }
}
