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
/// The audio is kept as 16-bit samples at 16 kHz (the recognizers' rate), at most `maximumDuration` of it (the oldest
/// goes). Most recordings never become dictation, so keeping is only a resample and a copy; the float buffers the
/// recognizers take are made only once one is attached.
public final class ChatInputDictationRecordingTap {
    public static let maximumDuration: Double = 150.0

    /// A buffer, and whether it is live (or replayed from what was kept).
    public typealias Consumer = (AVAudioPCMBuffer, Bool) -> Void

    private static let sampleRate: Double = 16000.0

    private let queue = DispatchQueue(label: "org.telegram.dictation.recordingTap", qos: .userInitiated)
    private var sampleTapDisposable: Disposable?

    // Queue only.
    private let keptFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var converterInputRate: Double = 0.0
    private var kept: [Int16] = []
    private var keptStart = 0
    private var isKeeping = true
    private var consumer: Consumer?

    public init(recorder: ManagedAudioRecorder) {
        self.keptFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: ChatInputDictationRecordingTap.sampleRate, channels: 1, interleaved: true)!
        self.outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: ChatInputDictationRecordingTap.sampleRate, channels: 1, interleaved: false)!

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

    /// Hands what was kept to `consumer`, then everything that follows, until `detach()`.
    public func attach(_ consumer: @escaping Consumer) {
        self.queue.async {
            self.isKeeping = false
            // In chunks of 100 ms, as a live recognizer would get them.
            let chunk = Int(ChatInputDictationRecordingTap.sampleRate / 10.0)
            self.kept.withUnsafeBufferPointer { kept in
                var offset = self.keptStart
                while offset < kept.count {
                    let count = min(chunk, kept.count - offset)
                    if let buffer = self.makeBuffer(samples: UnsafeBufferPointer(rebasing: kept[offset ..< offset + count])) {
                        consumer(buffer, false)
                    }
                    offset += count
                }
            }
            self.kept = []
            self.keptStart = 0
            self.consumer = consumer
        }
    }

    /// Takes no more audio from the recorder; what was kept stays for `attach`.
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

    /// Queue only.
    private func receive(buffer: AVAudioPCMBuffer) {
        guard self.isKeeping || self.consumer != nil, let converted = self.convert(buffer), let channel = converted.int16ChannelData?[0] else {
            return
        }
        let samples = UnsafeBufferPointer(start: channel, count: Int(converted.frameLength))
        if let consumer = self.consumer {
            if let output = self.makeBuffer(samples: samples) {
                consumer(output, true)
            }
        } else if self.isKeeping {
            self.kept.append(contentsOf: samples)
            let limit = Int(ChatInputDictationRecordingTap.maximumDuration * ChatInputDictationRecordingTap.sampleRate)
            if self.kept.count - self.keptStart > limit {
                self.keptStart = self.kept.count - limit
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
