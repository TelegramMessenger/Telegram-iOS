import Foundation
import Accelerate
import AVFoundation
import Speech
import SwiftSignalKit
import TelegramAudio

/// One dictation into the chat composer: the audio of a voice recording (from its very start, see
/// `ChatInputDictationRecordingTap`) → speech recognizer → a running transcript, plus a smoothed level of the live
/// audio for the UI. Every callback is delivered on the main queue.
///
/// On iOS 26+ the on-device `SpeechAnalyzer` + `DictationTranscriber` is used when its model for the locale is
/// installed (it punctuates and finalizes progressively); otherwise `SFSpeechRecognizer`, which may use Apple's servers
/// when it has no on-device model for the locale, and the model is downloaded in the background for the next dictation.
public final class ChatInputDictationSession {
    public struct Transcript: Equatable {
        /// Text the recognizer will not revise any more.
        public var finalized: String
        /// The tail it is still unsure about; replaced by the next update.
        public var volatile: String

        public init(finalized: String, volatile: String) {
            self.finalized = finalized
            self.volatile = volatile
        }

        public var text: String {
            return self.finalized + self.volatile
        }
    }

    public enum Failure {
        case speechDenied
        case unavailable
        case generic
        /// The speech is clearly in this language (a language code), which no recognizer can write.
        case unsupportedLanguage(String)
    }

    public var transcriptUpdated: ((Transcript) -> Void)?
    public var levelUpdated: ((Float) -> Void)?
    /// The recognizer is ready and hearing the recording.
    public var started: (() -> Void)?
    /// The recognizer delivered its last result after `stop()` (or gave up). Not called after `cancel()`.
    public var finished: ((Transcript) -> Void)?
    public var failed: ((Failure) -> Void)?

    private let audio: ChatInputDictationRecordingTap
    private let languages: ChatInputDictationLanguages

    private var recognizer: DictationRecognizer?

    /// The language the speech is heard in: the only one listened for, or the one the languages heard at once were
    /// narrowed to. Nil before that.
    public var language: String? {
        return self.recognizer?.language ?? self.completedLanguage
    }
    /// The recognizer's language, which goes with it when the dictation has completed.
    private var completedLanguage: String?
    private let levelMeter = LevelMeter()

    private var transcript = Transcript(finalized: "", volatile: "")
    private var isStopping = false
    private var isFinished = false
    private var isCancelled = false
    private var didReportStart = false

    /// Listens for all of `languages` at once until one is chosen (on iOS 26+; before, for the first of them only).
    public init(audio: ChatInputDictationRecordingTap, languages: ChatInputDictationLanguages) {
        self.audio = audio
        self.languages = languages
    }

    deinit {
        self.audio.detach()
        self.recognizer?.cancel()
    }

    /// The microphone is already in use by the recording; only the recognizer is prepared.
    public func start() {
        self.prepareRecognizer()
    }

    /// Stops listening; the recognizer still finalizes what it heard and then `finished` fires.
    public func stop() {
        guard !self.isStopping, !self.isFinished, !self.isCancelled else {
            return
        }
        self.isStopping = true
        self.levelUpdated?(0.0)
        if let recognizer = self.recognizer {
            self.finish(recognizer: recognizer)
        } else {
            // The recognizer is still being made (the model loads, the permission prompt is up): what was recorded
            // stays kept for it, and `recognizerReady` finishes it.
            self.audio.stopListening()
        }
    }

    /// Lets `recognizer` hear the rest of what was recorded, then tells it no more is coming.
    private func finish(recognizer: DictationRecognizer) {
        self.audio.detach(completion: { [weak self, weak recognizer] in
            guard let self, let recognizer, !self.isFinished, !self.isCancelled else {
                return
            }
            recognizer.finish()
            // A recognizer that heard nothing may never answer; don't keep the UI waiting on it.
            Queue.mainQueue().after(2.5, { [weak self] in
                self?.complete()
            })
        })
    }

    public func cancel() {
        guard !self.isCancelled else {
            return
        }
        self.isCancelled = true
        self.audio.detach()
        self.recognizer?.cancel()
        self.recognizer = nil
    }

    // MARK: - Setup

    private static func requestSpeechRecognitionPermission(_ completion: @escaping (Bool) -> Void) {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            completion(true)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { status in
                Queue.mainQueue().async {
                    completion(status == .authorized)
                }
            }
        default:
            completion(false)
        }
    }

    private func prepareRecognizer() {
        let handlers = DictationRecognizerHandlers(
            update: { [weak self] transcript in
                guard let self, !self.isCancelled, !self.isFinished else {
                    return
                }
                if self.transcript != transcript {
                    self.transcript = transcript
                    self.transcriptUpdated?(transcript)
                }
            },
            completed: { [weak self] in
                self?.complete()
            },
            failed: { [weak self] in
                guard let self else {
                    return
                }
                if self.isStopping || !self.transcript.text.isEmpty {
                    self.complete()
                } else {
                    self.fail(.generic)
                }
            },
            unsupportedLanguage: { [weak self] language in
                self?.fail(.unsupportedLanguage(language))
            }
        )

        let locale = self.languages.locales.first ?? Locale.current
        let useSpeechFramework: () -> Void = { [weak self] in
            ChatInputDictationSession.requestSpeechRecognitionPermission { [weak self] granted in
                guard let self, !self.isCancelled else {
                    return
                }
                if !granted {
                    self.fail(.speechDenied)
                } else if let recognizer = SpeechFrameworkRecognizer(locale: locale, handlers: handlers) {
                    dictationLog("using SFSpeechRecognizer for \(locale.identifier)")
                    self.recognizerReady(recognizer)
                } else {
                    dictationLog("no SFSpeechRecognizer for \(locale.identifier)")
                    self.fail(.unavailable)
                }
            }
        }

        if #available(iOS 26.0, *) {
            let languages = self.languages
            Task { [weak self] in
                let recognizer: DictationRecognizer?
                if languages.locales.count > 1 {
                    recognizer = await LanguageRaceRecognizer.make(languages: languages, handlers: handlers)
                } else {
                    recognizer = await AnalyzerRecognizer.make(locale: locale, handlers: handlers)
                }
                Queue.mainQueue().async {
                    guard let self, !self.isCancelled else {
                        recognizer?.cancel()
                        return
                    }
                    if let recognizer {
                        dictationLog("using SpeechAnalyzer for \(languages.locales.map(\.identifier))")
                        self.recognizerReady(recognizer)
                    } else {
                        useSpeechFramework()
                    }
                }
            }
        } else {
            useSpeechFramework()
        }
    }

    private func recognizerReady(_ recognizer: DictationRecognizer) {
        guard !self.isStopping else {
            // Stopped before the recognizer was ready: it still gets what was recorded.
            self.recognizer = recognizer
            self.attachAudio(recognizer: recognizer)
            self.finish(recognizer: recognizer)
            return
        }
        self.recognizer = recognizer
        self.attachAudio(recognizer: recognizer)
        self.reportStarted()
    }

    private func attachAudio(recognizer: DictationRecognizer) {
        let levelMeter = self.levelMeter
        self.audio.attach { [weak self, weak recognizer] buffer, isLive in
            recognizer?.append(buffer)
            if isLive, let level = levelMeter.process(buffer) {
                Queue.mainQueue().async {
                    guard let self, !self.isStopping, !self.isCancelled else {
                        return
                    }
                    self.levelUpdated?(level)
                }
            }
        }
    }

    private func reportStarted() {
        if !self.didReportStart {
            self.didReportStart = true
            self.started?()
        }
    }

    private func complete() {
        guard !self.isFinished, !self.isCancelled else {
            return
        }
        self.isFinished = true
        self.audio.detach()
        self.completedLanguage = self.recognizer?.language
        // It may still be working (it never answered after `finish`, or failed after hearing something).
        self.recognizer?.cancel()
        self.recognizer = nil
        // Whatever was still volatile is the best we will get.
        let result = Transcript(finalized: self.transcript.text, volatile: "")
        self.transcript = result
        self.finished?(result)
    }

    private func fail(_ failure: Failure) {
        dictationLog("failed: \(failure)")
        guard !self.isFinished, !self.isCancelled else {
            return
        }
        self.isFinished = true
        self.audio.detach()
        self.recognizer?.cancel()
        self.recognizer = nil
        self.failed?(failure)
    }
}

public func dictationLog(_ text: @autoclosure () -> String) {
    #if DEBUG
    NSLog("[Dictation] %@", text())
    #endif
}

// MARK: - Level

/// RMS of each buffer mapped from -50…-10 dBFS to 0…1, delivered at most ~30 times a second.
private final class LevelMeter {
    private var lastReport: CFAbsoluteTime = 0.0
    private var peak: Float = 0.0

    func process(_ buffer: AVAudioPCMBuffer) -> Float? {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
            return nil
        }
        let count = Int(buffer.frameLength)
        var sum: Float = 0.0
        for i in 0 ..< count {
            let sample = channel[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(count))
        let decibels = 20.0 * log10(max(rms, 0.000001))
        let level = max(0.0, min(1.0, (decibels + 50.0) / 40.0))
        self.peak = max(self.peak, level)

        let timestamp = CFAbsoluteTimeGetCurrent()
        if timestamp - self.lastReport < 1.0 / 30.0 {
            return nil
        }
        self.lastReport = timestamp
        let result = self.peak
        self.peak = 0.0
        return result
    }
}

// MARK: - Recognizers

private struct DictationRecognizerHandlers {
    /// Main queue.
    let update: (ChatInputDictationSession.Transcript) -> Void
    /// Main queue. The recognizer delivered its final result.
    let completed: () -> Void
    /// Main queue.
    let failed: () -> Void
    /// Main queue. How well it is hearing the speech, after each result (SpeechAnalyzer only).
    var heard: ((ChatInputDictationLanguageEvidence) -> Void)? = nil
    /// Main queue. The speech is in a language that can't be written (a language race only).
    var unsupportedLanguage: ((String) -> Void)? = nil
}

private protocol DictationRecognizer: AnyObject {
    /// Audio thread.
    func append(_ buffer: AVAudioPCMBuffer)
    /// No more audio; finalize.
    func finish()
    func cancel()
    /// The language it is hearing the speech in; nil while that is still being decided.
    var language: String? { get }
}

private final class SpeechFrameworkRecognizer: DictationRecognizer {
    /// The task does not keep its recognizer alive.
    private let recognizer: SFSpeechRecognizer
    private let request: SFSpeechAudioBufferRecognitionRequest
    private var task: SFSpeechRecognitionTask?
    private var isDone = false

    var language: String? {
        return self.recognizer.locale.identifier
    }

    init?(locale: Locale, handlers: DictationRecognizerHandlers) {
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            return nil
        }
        self.recognizer = recognizer
        recognizer.defaultTaskHint = .dictation
        recognizer.queue = OperationQueue.main

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if #available(iOS 16.0, *) {
            request.addsPunctuation = true
        }
        // Without the on-device model for the language, the audio goes to Apple's servers.
        request.requiresOnDeviceRecognition = false
        self.request = request

        self.task = recognizer.recognitionTask(with: request, resultHandler: { [weak self] result, error in
            guard let self, !self.isDone else {
                return
            }
            if let result {
                let text = result.bestTranscription.formattedString
                if result.isFinal {
                    handlers.update(ChatInputDictationSession.Transcript(finalized: text, volatile: ""))
                    self.isDone = true
                    handlers.completed()
                } else {
                    // Partial results re-read the whole utterance; only the last word is really still moving.
                    let (stable, tail) = splitLastWord(text)
                    handlers.update(ChatInputDictationSession.Transcript(finalized: stable, volatile: tail))
                }
            } else if let error {
                dictationLog("SFSpeechRecognizer error: \(error)")
                self.isDone = true
                handlers.failed()
            }
        })
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        self.request.append(buffer)
    }

    func finish() {
        self.request.endAudio()
    }

    func cancel() {
        self.isDone = true
        self.task?.cancel()
        self.task = nil
    }
}

private func splitLastWord(_ text: String) -> (String, String) {
    guard let range = text.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards) else {
        return ("", text)
    }
    return (String(text[..<range.upperBound]), String(text[range.upperBound...]))
}

/// Appended to from the audio queue, finished and cancelled from the main queue, made on a task of its own; its
/// converter is behind a lock.
@available(iOS 26.0, *)
private final class AnalyzerRecognizer: DictationRecognizer, @unchecked Sendable {
    let locale: Locale
    var language: String? {
        return self.locale.identifier
    }
    private let transcriber: DictationTranscriber
    private let analyzer: SpeechAnalyzer
    private let analyzerFormat: AVAudioFormat
    private let inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    private var resultsTask: Task<Void, Never>?

    private let converterLock = NSLock()
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?

    /// Nil when the locale is unsupported or its model is not installed yet (the download is started then).
    static func make(locale: Locale, handlers: DictationRecognizerHandlers) async -> AnalyzerRecognizer? {
        guard let supportedLocale = await DictationTranscriber.supportedLocale(equivalentTo: locale) else {
            dictationLog("DictationTranscriber: \(locale.identifier) unsupported")
            return nil
        }
        let transcriber = DictationTranscriber(
            locale: supportedLocale,
            contentHints: [],
            transcriptionOptions: [.punctuation],
            reportingOptions: [.volatileResults, .frequentFinalization],
            attributeOptions: [.transcriptionConfidence]
        )
        let status = await AssetInventory.status(forModules: [transcriber])
        dictationLog("DictationTranscriber \(supportedLocale.identifier) assets: \(status)")
        if status != .installed {
            if status == .supported {
                Task.detached {
                    if let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                        try? await request.downloadAndInstall()
                    }
                }
            }
            return nil
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            dictationLog("SpeechAnalyzer: no audio format")
            return nil
        }
        dictationLog("SpeechAnalyzer format: \(format)")
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        do {
            try await analyzer.prepareToAnalyze(in: format)
            try await analyzer.start(inputSequence: stream)
        } catch {
            dictationLog("SpeechAnalyzer start failed: \(error)")
            continuation.finish()
            return nil
        }
        return AnalyzerRecognizer(locale: locale, transcriber: transcriber, analyzer: analyzer, format: format, continuation: continuation, handlers: handlers)
    }

    private init(locale: Locale, transcriber: DictationTranscriber, analyzer: SpeechAnalyzer, format: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation, handlers: DictationRecognizerHandlers) {
        self.locale = locale
        self.transcriber = transcriber
        self.analyzer = analyzer
        self.analyzerFormat = format
        self.inputContinuation = continuation

        self.resultsTask = Task {
            var finalized = ""
            var finalizedEvidence = ChatInputDictationLanguageEvidence()
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    var evidence = finalizedEvidence
                    for run in result.text.runs {
                        evidence.textCount += result.text[run.range].characters.count
                        if let confidence = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] {
                            let count = result.text[run.range].characters.count
                            evidence.confidenceTotal += confidence * Double(count)
                            evidence.characterCount += count
                        }
                    }
                    let end = result.range.end.seconds
                    if end.isFinite {
                        evidence.heardUntil = max(evidence.heardUntil, end)
                    }
                    let update: ChatInputDictationSession.Transcript
                    if result.isFinal {
                        finalized += text
                        finalizedEvidence = evidence
                        update = ChatInputDictationSession.Transcript(finalized: finalized, volatile: "")
                    } else {
                        // A volatile result's own confidence counts until it is replaced; its time is heard already.
                        finalizedEvidence.heardUntil = evidence.heardUntil
                        update = ChatInputDictationSession.Transcript(finalized: finalized, volatile: text)
                    }
                    Queue.mainQueue().async {
                        handlers.heard?(evidence)
                        handlers.update(update)
                    }
                }
                Queue.mainQueue().async {
                    handlers.completed()
                }
            } catch {
                dictationLog("SpeechAnalyzer results failed: \(error)")
                Queue.mainQueue().async {
                    handlers.failed()
                }
            }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converted = self.convert(buffer) else {
            return
        }
        self.inputContinuation.yield(AnalyzerInput(buffer: converted))
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let inputFormat = buffer.format
        if inputFormat == self.analyzerFormat {
            return buffer
        }
        self.converterLock.lock()
        defer {
            self.converterLock.unlock()
        }
        if self.converter == nil || self.converterInputFormat != inputFormat {
            self.converter = AVAudioConverter(from: inputFormat, to: self.analyzerFormat)
            self.converter?.primeMethod = .none
            self.converterInputFormat = inputFormat
        }
        guard let converter = self.converter else {
            return nil
        }
        let ratio = self.analyzerFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: self.analyzerFormat, frameCapacity: capacity) else {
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

    func finish() {
        self.inputContinuation.finish()
        let analyzer = self.analyzer
        Task {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
        }
    }

    func cancel() {
        self.inputContinuation.finish()
        self.resultsTask?.cancel()
        let analyzer = self.analyzer
        Task {
            await analyzer.cancelAndFinishNow()
        }
    }
}

/// One recognizer per language of `ChatInputDictationLanguages`, all hearing the same audio. The first one's words are
/// shown until `ChatInputDictationLanguages.decisionDelay` seconds of the audio have been heard; then the one that hears the speech with the most
/// confidence goes on alone (and is remembered for the next dictation), its words replacing the leader's if it is
/// another. A dictation shorter than that is decided once all of them have finished.
///
/// When the model is on the device, the choice waits for the 4 seconds of the audio the acoustic language identification
/// takes (`ChatInputDictationLanguageIdentification`): when it is sure, its language is the one chosen; when it isn't, has
/// no model, is late or the dictation is shorter than that, the confidence of the recognizers decides. When it is sure
/// of a language no recognizer exists for, and no recognizer is hearing words clearly, the dictation stops.
@available(iOS 26.0, *)
private final class LanguageRaceRecognizer: DictationRecognizer {
    /// The recognizers report here by index; they are made before the race is.
    private final class Router {
        weak var race: LanguageRaceRecognizer?
    }

    private final class Entry {
        let recognizer: AnalyzerRecognizer
        var transcript = ChatInputDictationSession.Transcript(finalized: "", volatile: "")
        var evidence = ChatInputDictationLanguageEvidence()
        var isCompleted = false
        var isFailed = false

        init(recognizer: AnalyzerRecognizer) {
            self.recognizer = recognizer
        }
    }

    /// How long the choice waits for a recognizer that is behind once another has heard enough.
    private static let laggardGrace: Double = 1.0
    /// How much longer it waits, once, for a recognizer whose words have no confidence until they are final.
    private static let confidenceGrace: Double = 2.0

    private let handlers: DictationRecognizerHandlers
    private let delay: Double
    /// The language codes recognizers exist for; empty if unknown.
    private let supportedLanguages: Set<String>

    // Main queue.
    private let entries: [Entry]
    private var leader = 0
    private var isDecided = false

    var language: String? {
        return self.isDecided ? self.entries[self.leader].recognizer.locale.identifier : nil
    }
    private var isFinishing = false
    private var laggardTimer: SwiftSignalKit.Timer?
    private var waitedForConfidence = false
    private var detection = 0
    /// The identification's answer is still to come, from the start of the race if there is a model.
    private var isDetecting: Bool
    /// The audio it takes is still being kept, which no timer hurries.
    private var isCollectingDetectionAudio: Bool
    /// The language the acoustic identification is sure of.
    private var detectedLanguage: String?

    /// The recognizers the audio goes to, and the start of the audio, kept for the acoustic identification.
    private let audioLock = NSLock()
    private var listening: [AnalyzerRecognizer]
    private var detectionSamples: [Float]?

    /// Nil when no recognizer could be made (no language's model is installed).
    static func make(languages: ChatInputDictationLanguages, handlers: DictationRecognizerHandlers) async -> LanguageRaceRecognizer? {
        let router = Router()
        let made = await withTaskGroup(of: (Int, AnalyzerRecognizer?).self) { group -> [(Int, AnalyzerRecognizer)] in
            for (index, locale) in languages.locales.enumerated() {
                group.addTask {
                    let entryHandlers = DictationRecognizerHandlers(
                        update: { transcript in
                            router.race?.updated(index, transcript)
                        },
                        completed: {
                            router.race?.completed(index)
                        },
                        failed: {
                            router.race?.failed(index)
                        },
                        heard: { evidence in
                            router.race?.heard(index, evidence)
                        }
                    )
                    return (index, await AnalyzerRecognizer.make(locale: locale, handlers: entryHandlers))
                }
            }
            var made: [(Int, AnalyzerRecognizer)] = []
            for await (index, recognizer) in group {
                if let recognizer {
                    made.append((index, recognizer))
                }
            }
            return made.sorted(by: { $0.0 < $1.0 })
        }
        guard !made.isEmpty else {
            return nil
        }
        // The recognizers report by their index among the languages; the race keeps only those it has.
        let supportedLanguages = await DictationTranscriber.supportedLocales.map(\.identifier)
        let race = LanguageRaceRecognizer(recognizers: made, delay: ChatInputDictationLanguages.decisionDelay, supportedLanguages: Set(supportedLanguages.map(ChatInputDictationLanguageIdentification.modelLabel)), handlers: handlers)
        router.race = race
        return race
    }

    private var indexMap: [Int: Int] = [:]

    private init(recognizers: [(Int, AnalyzerRecognizer)], delay: Double, supportedLanguages: Set<String>, handlers: DictationRecognizerHandlers) {
        self.supportedLanguages = supportedLanguages
        self.entries = recognizers.map { Entry(recognizer: $0.1) }
        for (position, item) in recognizers.enumerated() {
            self.indexMap[item.0] = position
        }
        self.listening = recognizers.map(\.1)
        self.delay = delay
        self.handlers = handlers
        let identifies = ChatInputDictationLanguageIdentification.isAvailable
        self.isDetecting = identifies
        self.isCollectingDetectionAudio = identifies
        self.detectionSamples = identifies ? [] : nil
        dictationLog("race: \(recognizers.map(\.1.locale.identifier)), deciding after \(delay)s, identification \(identifies)")
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        self.audioLock.lock()
        let listening = self.listening
        var detectionSamples: [Float]?
        var detectionAbandoned = false
        if self.detectionSamples != nil {
            detectionSamples = self.keepForDetection(buffer)
            detectionAbandoned = self.detectionSamples == nil && detectionSamples == nil
        }
        self.audioLock.unlock()
        for recognizer in listening {
            recognizer.append(buffer)
        }
        if let detectionSamples {
            Queue.mainQueue().async {
                self.detect(detectionSamples)
            }
        } else if detectionAbandoned {
            Queue.mainQueue().async {
                self.stopWaitingForDetectionAudio()
                self.decideIfReady()
            }
        }
    }

    /// Under `audioLock`. Returns the kept samples once there are as many as the identification takes.
    private func keepForDetection(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        let sampleRate = buffer.format.sampleRate
        guard sampleRate == 16000.0, let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
            // The identification takes 16 kHz.
            self.detectionSamples = nil
            return nil
        }
        let count = Int(buffer.frameLength)
        var samples = [Float](repeating: 0.0, count: count)
        var low: Float = -1.0
        var high: Float = 1.0
        vDSP_vclip(channel, 1, &low, &high, &samples, 1, vDSP_Length(count))
        self.detectionSamples?.append(contentsOf: samples)
        guard let kept = self.detectionSamples, kept.count >= ChatInputDictationLanguageIdentification.sampleCount else {
            return nil
        }
        self.detectionSamples = nil
        return Array(kept.prefix(ChatInputDictationLanguageIdentification.sampleCount))
    }

    /// The audio the identification takes won't come: the recognizers' confidence decides.
    private func stopWaitingForDetectionAudio() {
        guard self.isCollectingDetectionAudio else {
            return
        }
        self.isCollectingDetectionAudio = false
        self.isDetecting = false
    }

    private func detect(_ samples: [Float]) {
        guard !self.isDecided, self.isCollectingDetectionAudio else {
            return
        }
        self.isCollectingDetectionAudio = false
        let candidates = self.entries.filter { !$0.isFailed }.map(\.recognizer.locale.identifier)
        self.detection += 1
        let detection = self.detection
        self.isDetecting = true
        ChatInputDictationLanguageIdentification.identify(samples, candidates: candidates, supportedLanguages: self.supportedLanguages, completion: { [weak self] language, unsupportedLanguage in
            guard let self, self.detection == detection, self.isDetecting else {
                return
            }
            self.isDetecting = false
            if !self.isDecided, let unsupportedLanguage, !self.entries.contains(where: { !$0.isFailed && ChatInputDictationLanguageRace.isHeardClearly($0.evidence) }) {
                dictationLog("race: stopped, the speech is in \(unsupportedLanguage), which has no recognizer")
                self.isDecided = true
                self.laggardTimer?.invalidate()
                self.laggardTimer = nil
                self.handlers.unsupportedLanguage?(unsupportedLanguage)
                return
            }
            self.detectedLanguage = language
            if self.isFinishing {
                self.decideIfAllFinished()
            } else {
                self.decideIfReady()
            }
        })
        // A late answer isn't waited for long.
        self.decideIfReady()
    }

    func finish() {
        self.isFinishing = true
        self.audioLock.lock()
        self.detectionSamples = nil
        self.audioLock.unlock()
        // A dictation shorter than the identification's audio goes without it: padding it is not how the model was checked.
        self.stopWaitingForDetectionAudio()
        if self.isDecided {
            self.entries[self.leader].recognizer.finish()
        } else {
            for entry in self.entries where !entry.isFailed {
                entry.recognizer.finish()
            }
            if self.isDetecting {
                self.startLaggardTimer()
            }
            self.decideIfAllFinished()
        }
    }

    func cancel() {
        self.laggardTimer?.invalidate()
        self.laggardTimer = nil
        self.detection += 1
        self.isDetecting = false
        self.isCollectingDetectionAudio = false
        self.audioLock.lock()
        self.detectionSamples = nil
        self.audioLock.unlock()
        self.setListening([])
        for entry in self.entries {
            entry.recognizer.cancel()
        }
    }

    private func setListening(_ recognizers: [AnalyzerRecognizer]) {
        self.audioLock.lock()
        self.listening = recognizers
        self.audioLock.unlock()
    }

    // MARK: - Reports

    private func updated(_ index: Int, _ transcript: ChatInputDictationSession.Transcript) {
        guard let position = self.indexMap[index] else {
            return
        }
        self.entries[position].transcript = transcript
        if position == self.leader {
            self.handlers.update(transcript)
        }
    }

    private func heard(_ index: Int, _ evidence: ChatInputDictationLanguageEvidence) {
        guard let position = self.indexMap[index] else {
            return
        }
        self.entries[position].evidence = evidence
        self.decideIfReady()
    }

    private func completed(_ index: Int) {
        guard let position = self.indexMap[index] else {
            return
        }
        self.entries[position].isCompleted = true
        if self.isDecided {
            if position == self.leader {
                self.handlers.completed()
            }
        } else if self.isFinishing {
            self.decideIfAllFinished()
        }
    }

    private func failed(_ index: Int) {
        guard let position = self.indexMap[index] else {
            return
        }
        let entry = self.entries[position]
        entry.isFailed = true
        self.setListening(self.entries.filter({ !$0.isFailed && (!self.isDecided || $0 === self.entries[self.leader]) }).map(\.recognizer))
        if self.isDecided {
            if position == self.leader {
                self.handlers.failed()
            }
            return
        }
        guard let next = self.entries.firstIndex(where: { !$0.isFailed }) else {
            self.handlers.failed()
            return
        }
        if position == self.leader {
            self.leader = next
            self.handlers.update(self.entries[next].transcript)
        }
        if self.isFinishing {
            self.decideIfAllFinished()
        } else {
            self.decideIfReady()
        }
    }

    // MARK: - Choice

    private func decideIfReady() {
        guard !self.isDecided, !self.isFinishing else {
            return
        }
        let running = self.entries.filter { !$0.isFailed }
        let evidence = running.map(\.evidence)
        if ChatInputDictationLanguageRace.isReady(evidence, delay: self.delay) && !self.isDetecting {
            self.decide()
        } else if !self.isCollectingDetectionAudio && evidence.contains(where: { $0.heardUntil >= self.delay && $0.characterCount > 0 }) {
            // Another has heard enough: don't wait long for one that is behind (or hears no speech at all), nor for
            // the acoustic identification.
            self.startLaggardTimer()
        }
    }

    private func startLaggardTimer(timeout: Double = LanguageRaceRecognizer.laggardGrace) {
        guard self.laggardTimer == nil else {
            return
        }
        let timer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: { [weak self] in
            guard let self, !self.isDecided else {
                return
            }
            self.laggardTimer = nil
            if !self.isFinishing && !self.waitedForConfidence && self.entries.contains(where: { !$0.isFailed && $0.evidence.isAwaitingConfidence }) {
                // Its words may be the right ones: a volatile result has no confidence to compare.
                self.waitedForConfidence = true
                self.startLaggardTimer(timeout: LanguageRaceRecognizer.confidenceGrace)
                return
            }
            if self.isFinishing {
                // Only the identification is waited for once the audio has ended.
                self.isDetecting = false
                self.decideIfAllFinished()
            } else {
                self.decide()
            }
        }, queue: Queue.mainQueue())
        self.laggardTimer = timer
        timer.start()
    }

    private func decideIfAllFinished() {
        guard !self.isDecided, !self.isDetecting, self.entries.allSatisfy({ $0.isCompleted || $0.isFailed }) else {
            return
        }
        self.decide()
    }

    private func decide() {
        guard !self.isDecided else {
            return
        }
        self.isDecided = true
        self.laggardTimer?.invalidate()
        self.laggardTimer = nil

        let running = self.entries.indices.filter { !self.entries[$0].isFailed }
        guard let leaderPosition = running.firstIndex(of: self.leader) else {
            self.handlers.failed()
            return
        }
        var chosen = running[ChatInputDictationLanguageRace.choose(running.map { self.entries[$0].evidence }, leader: leaderPosition)]
        if let detectedLanguage = self.detectedLanguage, let detected = running.first(where: { ChatInputDictationLanguages.isSameLanguage(self.entries[$0].recognizer.locale.identifier, detectedLanguage) }) {
            if detected != chosen {
                dictationLog("race: identification overrides \(self.entries[chosen].recognizer.locale.identifier) with \(detectedLanguage)")
            }
            chosen = detected
        }
        let report = running.map { position -> String in
            let entry = self.entries[position]
            let confidence = entry.evidence.confidence.map { String(format: "%.2f", $0) } ?? "-"
            return "\(entry.recognizer.locale.identifier) \(confidence) (\(entry.evidence.characterCount)/\(entry.evidence.textCount) chars, \(String(format: "%.1f", entry.evidence.heardUntil))s) \"\(entry.transcript.text)\""
        }
        dictationLog("race: " + report.joined(separator: " | ") + " -> \(self.entries[chosen].recognizer.locale.identifier)")

        let winner = self.entries[chosen]
        self.setListening(self.isFinishing ? [] : [winner.recognizer])
        for entry in self.entries where entry !== winner {
            entry.recognizer.cancel()
        }
        if chosen != self.leader {
            self.leader = chosen
            self.handlers.update(winner.transcript)
        }
        if self.isFinishing && winner.isCompleted {
            self.handlers.completed()
        }
    }
}
