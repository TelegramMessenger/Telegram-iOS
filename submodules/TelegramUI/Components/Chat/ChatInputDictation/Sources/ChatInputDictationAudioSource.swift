import Foundation
import AVFoundation

/// Where a dictation's audio comes from: the voice recording (`ChatInputDictationRecordingTap`, or a fork of it), or,
/// in debug builds, a clip. 16 kHz mono float buffers; a consumer attached later first gets what was kept, then the
/// live audio.
public protocol ChatInputDictationAudioSource: AnyObject {
    /// Hands what was kept to `consumer`, then everything that follows (the `Bool`: live, or replayed), until `detach`.
    func attach(_ consumer: @escaping (AVAudioPCMBuffer, Bool) -> Void)
    /// Takes no more audio in; what was kept stays for `attach`.
    func stopListening()
    /// Nothing more goes to the consumer; `completion` runs on the main queue once it has had everything before.
    func detach(completion: (() -> Void)?)
    /// Where in the recording the first sample `attach` handed over was, in seconds (0 unless the oldest audio had
    /// gone): the dictation's word times are moved by it, so they count from the recording's start. Settled before the
    /// first buffer reaches the consumer.
    var handedOverStart: Double { get }
}

public extension ChatInputDictationAudioSource {
    func detach() {
        self.detach(completion: nil)
    }

    var handedOverStart: Double {
        return 0.0
    }
}

extension ChatInputDictationRecordingTap: ChatInputDictationAudioSource {
}

/// Debug builds only: launch-environment overrides that let a dictation run without anyone speaking (the simulator
/// check, `xcrun simctl launch` with `SIMCTL_CHILD_` variables). Release builds return what they are given.
public enum ChatInputDictationDebugOverrides {
    /// `TG_DICTATION_REPLAY_CLIP`: a 16 kHz mono WAV played as the microphone instead of `audio`.
    public static func audio(_ audio: ChatInputDictationAudioSource) -> ChatInputDictationAudioSource {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["TG_DICTATION_REPLAY_CLIP"], !path.isEmpty {
            if let clip = ChatInputDictationClipAudioSource(url: URL(fileURLWithPath: path)) {
                dictationLog("debug: replaying \(path) as the microphone")
                return clip
            }
            dictationLog("debug: can't read the clip \(path)")
        }
        #endif
        return audio
    }

    /// `TG_DICTATION_CANDIDATES`: comma-separated locale identifiers ("de-DE,ru-RU") instead of `languages`.
    public static func languages(_ languages: ChatInputDictationLanguages) -> ChatInputDictationLanguages {
        #if DEBUG
        if let list = ProcessInfo.processInfo.environment["TG_DICTATION_CANDIDATES"], !list.isEmpty {
            let locales = list.split(separator: ",").map { Locale(identifier: $0.trimmingCharacters(in: .whitespaces)) }
            dictationLog("debug: candidates \(locales.map(\.identifier))")
            return ChatInputDictationLanguages(locales: locales, currentKeyboard: languages.currentKeyboard, keyboards: languages.keyboards, userLanguages: languages.userLanguages)
        }
        #endif
        return languages
    }
}

#if DEBUG
/// A 16 kHz mono WAV as if it were the microphone: once attached, 100 ms buffers in real time to the end of the file.
final class ChatInputDictationClipAudioSource: ChatInputDictationAudioSource {
    private static let chunk = 1600

    private let samples: [Float]
    private let format: AVAudioFormat
    private let queue = DispatchQueue(label: "org.telegram.dictation.clip")
    // Queue only.
    private var consumer: ((AVAudioPCMBuffer, Bool) -> Void)?
    private var timer: DispatchSourceTimer?
    private var offset = 0

    init?(url: URL) {
        guard let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false) else {
            return nil
        }
        let format = file.processingFormat
        guard format.sampleRate == 16000.0, format.channelCount == 1, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            return nil
        }
        do {
            try file.read(into: buffer)
        } catch {
            return nil
        }
        guard let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        self.samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        self.format = format
    }

    func attach(_ consumer: @escaping (AVAudioPCMBuffer, Bool) -> Void) {
        self.queue.async { [weak self] in
            guard let self else {
                return
            }
            self.consumer = consumer
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: 0.1)
            timer.setEventHandler { [weak self] in
                self?.deliverNext()
            }
            self.timer = timer
            timer.resume()
        }
    }

    func stopListening() {
        self.queue.async {
            self.stopTimer()
        }
    }

    func detach(completion: (() -> Void)?) {
        self.queue.async {
            self.stopTimer()
            self.consumer = nil
            if let completion {
                DispatchQueue.main.async(execute: completion)
            }
        }
    }

    /// Queue only.
    private func deliverNext() {
        guard let consumer = self.consumer, self.offset < self.samples.count else {
            self.stopTimer()
            return
        }
        let end = min(self.offset + ChatInputDictationClipAudioSource.chunk, self.samples.count)
        let count = end - self.offset
        guard let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(count)), let channel = buffer.floatChannelData?[0] else {
            return
        }
        self.samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                channel.update(from: base + self.offset, count: count)
            }
        }
        buffer.frameLength = AVAudioFrameCount(count)
        self.offset = end
        consumer(buffer, true)
    }

    /// Queue only.
    private func stopTimer() {
        self.timer?.cancel()
        self.timer = nil
    }
}
#endif
