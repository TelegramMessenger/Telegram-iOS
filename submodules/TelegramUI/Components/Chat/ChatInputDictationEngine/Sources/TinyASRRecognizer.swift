import Foundation

/// tinyasr as a dictation recognizer: one stream in one or more languages, run on a queue of its own. Each `append` is
/// pushed in pieces of at most 320 ms, each reported as it is processed, so a replayed recording's text grows (the
/// guide, §7.1) rather than appearing at once.
public final class TinyASRRecognizer: DictationRecognizing {
    /// The language it writes now: the first given, then the one tinyasr settles on.
    public var language: String {
        self.stateLock.lock()
        defer {
            self.stateLock.unlock()
        }
        return self.currentLanguage
    }
    /// `finish()` always completes once every append before it has been processed, which for a long handed-over
    /// recording can take longer than any no-answer timeout.
    public var answersFinish: Bool {
        return true
    }

    private let stream: TinyASRStream
    private let callbacks: DictationRecognizerCallbacks
    private let log: ((String) -> Void)?
    private let workQueue = DispatchQueue(label: "org.telegram.dictation.tinyasr", qos: .userInitiated)

    private let stateLock = NSLock()
    // Under `stateLock`.
    private var isCancelled = false
    private var currentLanguage: String

    // Work queue only.
    private var builder = TinyASRTranscriptBuilder()
    private var lastTranscript = DictationTranscript(finalized: "", volatile: "")
    private var processingTime: Double = 0.0
    private var processedSamples = 0

    /// 320 ms (the guide's replay piece).
    public static let maximumPush = DictationAudioStore.sampleRate * 32 / 100

    private init(stream: TinyASRStream, callbacks: DictationRecognizerCallbacks, log: ((String) -> Void)?) {
        self.currentLanguage = stream.currentLanguage
        self.stream = stream
        self.callbacks = callbacks
        self.log = log
    }

    /// A recognizer for a route's `languages` (the dictation's labels, the most likely first: it starts in that one) on
    /// `pack`, loaded from `store`, with `beam` for its full-context passes; `preferredCodes`: the pack's code for a label
    /// that has several (`TinyASRLanguageCodes`: "uz": "uz-Cyrl", from the person's keyboard). Fails with `.unavailable`
    /// when its files aren't there or don't load.
    public static func make(languages: [String], pack: TinyASRPack, store: DictationModelStore, beam: UInt32, preferredCodes: [String: String] = [:], callbacks: DictationRecognizerCallbacks, completion: @escaping (Result<DictationRecognizing, DictationFailure>) -> Void) {
        let start = CFAbsoluteTimeGetCurrent()
        let names = languages.joined(separator: ",")
        store.recognizerModels(pack) { models in
            guard let models, let first = languages.first, let stream = TinyASRStream(models: models, languages: languages, startLanguage: first, beam: beam, preferredCodes: preferredCodes) else {
                store.log?("tinyasr: can't start \(names) on \(pack.name)")
                completion(.failure(.unavailable))
                return
            }
            store.log?("tinyasr: \(names) on \(pack.name), beam \(beam), ready in \(DictationModelStore.milliseconds(since: start)) ms (dotprod \(DictationDeviceCapability.supportsTinyASR), threads \(models.threads))")
            completion(.success(TinyASRRecognizer(stream: stream, callbacks: callbacks, log: store.log)))
        }
    }

    /// The samples tinyasr has processed so far; waits for the work in flight (tests, logs).
    public var processedSampleCount: Int {
        return self.workQueue.sync {
            self.processedSamples
        }
    }

    private var cancelled: Bool {
        self.stateLock.lock()
        defer {
            self.stateLock.unlock()
        }
        return self.isCancelled
    }

    public func append(_ samples: [Float]) {
        guard !samples.isEmpty else {
            return
        }
        self.workQueue.async {
            guard !self.cancelled else {
                return
            }
            var offset = 0
            while offset < samples.count {
                // A cancel stops it between pieces: a long handed-over recording is up to minutes of work.
                if self.cancelled {
                    return
                }
                let start = CFAbsoluteTimeGetCurrent()
                let end = min(offset + TinyASRRecognizer.maximumPush, samples.count)
                let events = TinyASREvent.parse(self.stream.push(Array(samples[offset ..< end])))
                self.processedSamples += end - offset
                self.processingTime += CFAbsoluteTimeGetCurrent() - start
                offset = end
                // Each piece reported as it is done: a replay's text grows.
                self.deliver(events, completed: false)
            }
        }
    }

    public func finish() {
        self.workQueue.async {
            guard !self.cancelled else {
                return
            }
            let start = CFAbsoluteTimeGetCurrent()
            let events = TinyASREvent.parse(self.stream.finish())
            self.processingTime += CFAbsoluteTimeGetCurrent() - start
            let audio = Double(self.processedSamples) / Double(DictationAudioStore.sampleRate)
            let factor = audio > 0.0 ? self.processingTime / audio : 0.0
            self.log?("tinyasr: \(self.stream.currentLanguage) finished, \(String(format: "%.2f", audio)) s of audio in \(String(format: "%.2f", self.processingTime)) s, real-time factor \(String(format: "%.3f", factor)), dotprod \(DictationDeviceCapability.supportsTinyASR)")
            self.deliver(events, completed: true)
        }
    }

    public func cancel() {
        self.stateLock.lock()
        self.isCancelled = true
        self.stateLock.unlock()
    }

    /// Work queue.
    private func deliver(_ events: [TinyASREvent], completed: Bool) {
        for case let .endOfTurn(at, probability) in events {
            self.log?("tinyasr: end of turn at \(String(format: "%.2f", at)) s, p \(String(format: "%.2f", probability))")
        }
        var changedLanguage: String?
        for case let .language(language) in events {
            self.stateLock.lock()
            if self.currentLanguage != language {
                self.currentLanguage = language
                changedLanguage = language
            }
            self.stateLock.unlock()
        }
        if let changedLanguage {
            self.log?("tinyasr: settled on \(changedLanguage)")
            let callbacks = self.callbacks
            callbacks.queue.async {
                guard !self.cancelled else {
                    return
                }
                callbacks.languageChanged?(changedLanguage)
            }
        }
        let transcript = self.builder.apply(events)
        let changed = transcript != self.lastTranscript
        self.lastTranscript = transcript
        let callbacks = self.callbacks
        // Every piece reports how far it has got (`consumed`), text or not: in a silence nothing else would.
        guard changed || completed || callbacks.consumed != nil else {
            return
        }
        let consumed = self.processedSamples
        callbacks.queue.async {
            guard !self.cancelled else {
                return
            }
            if changed {
                callbacks.update(transcript)
            }
            callbacks.consumed?(consumed)
            if completed {
                callbacks.completed()
            }
        }
    }
}
