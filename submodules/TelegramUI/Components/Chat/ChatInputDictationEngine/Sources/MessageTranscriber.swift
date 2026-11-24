import Foundation

/// Why the device doesn't transcribe a message. It isn't sent to the server either (the user, 2026-11-24): the app keeps
/// the reason on the message for its bubble (`LocalTranscriptionFailure`).
public enum MessageServerReason: Equatable {
    /// tinyasr wrote nothing.
    case noSpeech
    /// tinylid hears a language no pack writes (its top class, `other` included).
    case otherLanguage(String)
    /// Longer than transcribing on the device is allowed for.
    case tooLong
    /// tinylid, the VAD or the pack isn't on the device, or doesn't load.
    case noModel
    /// Fetching, decoding or tinyasr failed before any text.
    case failed
}

/// One message transcribed on the device, as the integration guide's §7.2 does it: the first 90 s cut to speech by
/// energy (`SpeechTrim`), tinylid on the first 30 s of that, then the route (sure at 0.60 → `routeFor`, unsure →
/// `routeAmong`, no verdict → the default route; never the dictation's `other` mapping, and no sibling rule), then
/// tinyasr's whole-file mode in the route's languages, the text reported as it grows. Only a language no pack writes,
/// or a step that fails, ends `.server(reason)`: not written here (and never sent to the server by the app). With
/// "Force SpeechAnalyzer" (`analyzer`), a sure language whose Apple
/// model is installed is Apple's first (`decide`). Runs on a queue of its own; the models come from the dictation's store.
public final class MessageTranscriber {
    public struct Configuration {
        /// Seconds of the message cut to speech for tinylid.
        public var head: Double = 90.0
        /// Seconds of speech tinylid hears.
        public var languageWindow: Double = 30.0
        /// Seconds of speech a verdict needs.
        public var minimumSpeech: Double = 0.5
        /// A verdict is sure at this.
        public var sureBar: Double = 0.60
        /// The first time, how long tinylid's download is waited for before the default route is taken.
        public var identifierWait: Double = 30.0
        public var beam: UInt32 = DictationDeviceCapability.beamWidth
        /// The pack's code for a label that has several (`TinyASRLanguageCodes`: "uz": "uz-Cyrl", from the person's
        /// keyboards); none: the Latin one.
        public var preferredCodes: [String: String] = [:]
        /// The text so far is reported at most this often (seconds).
        public var updateInterval: Double = 0.5
        /// Tests: tinylid's scores for the speech, in place of the model.
        public var identify: (([Float]) -> [String: Double]?)?
        /// SpeechAnalyzer forced: how long the read of what it serves may take (seconds) before the message goes as with
        /// the flag off (the review of "Force SpeechAnalyzer", I3).
        public var analyzerReadTimeout: Double = 2.0

        public init() {
        }
    }

    public enum Outcome: Equatable {
        /// `words`: the text's words with their times (`TranscriptionWordTimings`).
        case transcribed(language: String, text: String, words: [TinyASRWord])
        case server(MessageServerReason)
        case cancelled
    }

    /// What a message needs before a step runs: tinylid, then the route's pack (with the VAD every pack needs).
    public enum Need: Equatable {
        case languageIdentifier
        case recognizer(TinyASRPack)
    }

    /// Apple's SpeechAnalyzer when "Force SpeechAnalyzer" is on (iOS 26+; the app's,
    /// `ChatInputDictationSpeechAnalyzer.messageAnalyzer`). Its closures are called on the transcriber's queue;
    /// `transcribe` may block it.
    public struct Analyzer {
        /// The languages it supports and those whose Apple model is installed, read now: answered once, on any queue (or
        /// never: the transcriber waits `Configuration.analyzerReadTimeout` at most).
        public var languages: (_ completion: @escaping (SpeechAnalyzerLanguages) -> Void) -> Void
        /// The message in `language` (a tinylid label): its text with each word's times from the first sample; nil when
        /// it couldn't, wrote nothing, or `isCancelled` turned true.
        public var transcribe: (_ language: String, _ samples: [Float], _ isCancelled: @escaping () -> Bool) -> DictationTranscript?
        /// Asks iOS to install Apple's model for a language (returns at once).
        public var requestModel: (String) -> Void

        public init(languages: @escaping (_ completion: @escaping (SpeechAnalyzerLanguages) -> Void) -> Void, transcribe: @escaping (_ language: String, _ samples: [Float], _ isCancelled: @escaping () -> Bool) -> DictationTranscript?, requestModel: @escaping (String) -> Void) {
            self.languages = languages
            self.transcribe = transcribe
            self.requestModel = requestModel
        }
    }

    /// Where a message goes (`decide`). Values only.
    public struct Route: Equatable {
        /// First: a pack, Apple's (SpeechAnalyzer forced, its model installed), or nil for the server.
        public var route: SpeechRoute?
        /// Without SpeechAnalyzer: where the message goes should Apple's write nothing (the same as `route` otherwise).
        public var usual: SpeechRoute?
        /// Why the server, when `usual` is nil.
        public var server: MessageServerReason?
        /// SpeechAnalyzer forced: a sure language whose Apple model isn't installed: iOS is asked for it.
        public var install: String?

        public init(route: SpeechRoute?, usual: SpeechRoute?, server: MessageServerReason?, install: String?) {
            self.route = route
            self.usual = usual
            self.server = server
            self.install = install
        }
    }

    /// The guide's §7.2 route, and SpeechAnalyzer's place in it (the user, 2026-11-18): tinylid's top class sure at
    /// `sureBar` → `routeFor`, unsure → `routeAmong`, no verdict (`scores` nil or empty: too little speech, no model) →
    /// the default route (the starting route of `routing`'s candidates); `other` on top, or a language no route writes →
    /// the server. With `speechAnalyzer` (forced): a sure language whose Apple model is installed goes to SpeechAnalyzer,
    /// even where a pack writes it (`usual` stays for when it writes nothing); one it supports without the model asks for
    /// it and goes the usual way. Apple writes a message only in a language tinylid is sure of: unsure and no verdict go
    /// as without it.
    public static func decide(scores: [String: Double]?, speechSeconds: Double, routing: SpeechRouting, speechAnalyzer: SpeechAnalyzerLanguages?, sureBar: Double) -> Route {
        guard let scores, let verdict = SpeechVerdict.judge(scores, speechSeconds: speechSeconds, confirmed: nil) else {
            let usual = routing.startingRoute()
            return Route(route: usual, usual: usual, server: usual == nil ? .noModel : nil, install: nil)
        }
        if SpeechVerdict.catchAll.contains(verdict.language) {
            // A language tinylid can't name (`other` on top) is one no pack writes: the server (spec §7).
            return Route(route: nil, usual: nil, server: .otherLanguage(verdict.language), install: nil)
        }
        guard verdict.probability >= sureBar else {
            let usual = routing.routeAmong(scores, current: nil)
            return Route(route: usual, usual: usual, server: usual == nil ? .otherLanguage(verdict.language) : nil, install: nil)
        }
        let usual = routing.route(for: verdict.language, current: nil, isSure: true)
        let server: MessageServerReason? = usual == nil ? .otherLanguage(verdict.language) : nil
        guard let speechAnalyzer else {
            return Route(route: usual, usual: usual, server: server, install: nil)
        }
        let decided = routing.withSpeechAnalyzer(speechAnalyzer, decide: { $0.route(for: verdict.language, current: nil, isSure: true) })
        return Route(route: decided.route, usual: usual, server: server, install: decided.install)
    }

    /// The language tinylid is sure of (its top class a real language at `sureBar`, as `decide` takes it), the only one
    /// Apple may write a message in; nil for no verdict, unsure, or `other` on top.
    static func sureLanguage(scores: [String: Double]?, speechSeconds: Double, sureBar: Double) -> String? {
        guard let scores, let verdict = SpeechVerdict.judge(scores, speechSeconds: speechSeconds, confirmed: nil), !SpeechVerdict.catchAll.contains(verdict.language), verdict.probability >= sureBar else {
            return nil
        }
        return verdict.language
    }

    private let store: DictationModelStore
    private let routing: () -> SpeechRouting
    private let prepare: (Need, @escaping (Double) -> Void) -> Bool
    private let configuration: Configuration
    private let analyzer: Analyzer?
    private let log: ((String) -> Void)?
    private let queue = DispatchQueue(label: "org.telegram.transcription", qos: .userInitiated)

    private let lock = NSLock()
    private var cancelled = false

    /// `routing`: the packs, those downloaded, and the default candidates (`siblingRule` false, `systemLanguages`
    /// empty). `prepare`: makes a step's models available (the app downloads them), blocking, with its progress 0...1;
    /// false when they can't be had. `analyzer`: SpeechAnalyzer, when forced (`decide`).
    public init(store: DictationModelStore, routing: @escaping () -> SpeechRouting, prepare: @escaping (Need, @escaping (Double) -> Void) -> Bool, configuration: Configuration = Configuration(), analyzer: Analyzer? = nil, log: ((String) -> Void)? = nil) {
        self.store = store
        self.routing = routing
        self.prepare = prepare
        self.configuration = configuration
        self.analyzer = analyzer
        self.log = log
    }

    /// `downloadProgress`: 0...1 while a step's models download, then nil; `update`: the text so far, at most every
    /// `updateInterval` s; `completion` once. All on `callbackQueue`.
    public func transcribe(_ samples: [Float], callbackQueue: DispatchQueue, downloadProgress: @escaping (Double?) -> Void, update: @escaping (String) -> Void, completion: @escaping (Outcome) -> Void) {
        self.queue.async {
            let outcome = self.run(samples, callbackQueue: callbackQueue, downloadProgress: downloadProgress, update: update)
            callbackQueue.async {
                completion(outcome)
            }
        }
    }

    /// Stops between tinyasr's pieces; `completion` then gets `.cancelled`.
    public func cancel() {
        self.lock.lock()
        self.cancelled = true
        self.lock.unlock()
    }

    private var isCancelled: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.cancelled
    }

    // MARK: - On the queue

    /// `prepare` for a step, its progress relayed, then nil. With `wait`, gives up after that many seconds (the step
    /// goes on in the background) and answers false.
    private func prepare(_ need: Need, wait: Double? = nil, callbackQueue: DispatchQueue, downloadProgress: @escaping (Double?) -> Void) -> Bool {
        let progress: (Double) -> Void = { value in
            callbackQueue.async {
                downloadProgress(value)
            }
        }
        let ready: Bool
        if let wait {
            final class Answer: @unchecked Sendable {
                let lock = NSLock()
                var value = false
            }
            let answer = Answer()
            let semaphore = DispatchSemaphore(value: 0)
            let prepare = self.prepare
            DispatchQueue.global(qos: .userInitiated).async {
                let value = prepare(need, progress)
                answer.lock.lock()
                answer.value = value
                answer.lock.unlock()
                semaphore.signal()
            }
            if semaphore.wait(timeout: .now() + wait) == .timedOut {
                ready = false
            } else {
                answer.lock.lock()
                ready = answer.value
                answer.lock.unlock()
            }
        } else {
            ready = self.prepare(need, progress)
        }
        callbackQueue.async {
            downloadProgress(nil)
        }
        return ready
    }

    private func run(_ samples: [Float], callbackQueue: DispatchQueue, downloadProgress: @escaping (Double?) -> Void, update: @escaping (String) -> Void) -> Outcome {
        let rate = Double(DictationAudioStore.sampleRate)
        let start = CFAbsoluteTimeGetCurrent()
        let routing = self.routing()

        // Which language: tinylid on the speech of the first 90 s, waited for at most `identifierWait` the first time.
        var scores: [String: Double]?
        let head = Array(samples.prefix(Int(self.configuration.head * rate)))
        let ranges = SpeechTrim.keptRanges(of: head, limitSamples: Int(self.configuration.languageWindow * rate))
        let speechSamples = ranges.reduce(0) { $0 + $1.count }
        let speech = Double(speechSamples) / rate
        self.log?("\(String(format: "%.1f", Double(samples.count) / rate)) s of audio, \(String(format: "%.1f", speech)) s of speech heard")
        if speech >= self.configuration.minimumSpeech {
            var window: [Float] = []
            window.reserveCapacity(speechSamples)
            for range in ranges {
                window += head[range]
            }
            if let identify = self.configuration.identify {
                scores = identify(window)
            } else if self.prepare(.languageIdentifier, wait: self.configuration.identifierWait, callbackQueue: callbackQueue, downloadProgress: downloadProgress), let identifier = self.languageIdentifier() {
                scores = identifier.predict(window, exact: false)
            } else {
                self.log?("tinylid isn't here after \(String(format: "%.1f", self.configuration.identifierWait)) s or can't be had: the default route")
            }
        } else {
            self.log?("under \(self.configuration.minimumSpeech) s of speech: no verdict")
        }
        if self.isCancelled {
            return .cancelled
        }

        // The route (`decide`), and with SpeechAnalyzer forced whether Apple writes it.
        // With SpeechAnalyzer forced, what it serves is read only for a language tinylid is sure of (the only one Apple may
        // write), and at most `analyzerReadTimeout`: then as with the flag off (the review of "Force SpeechAnalyzer",
        // I3).
        var analyzerLanguages: SpeechAnalyzerLanguages?
        var analyzerNote: String?
        if let analyzer = self.analyzer {
            if let sure = MessageTranscriber.sureLanguage(scores: scores, speechSeconds: speech, sureBar: self.configuration.sureBar) {
                let readStart = CFAbsoluteTimeGetCurrent()
                let answer: DictationDeadline.Answer<SpeechAnalyzerLanguages> = DictationDeadline.wait(timeout: self.configuration.analyzerReadTimeout, isCancelled: { self.isCancelled }, work: { completion in
                    analyzer.languages(completion)
                })
                switch answer {
                case let .answered(languages):
                    analyzerLanguages = languages
                    self.log?("SpeechAnalyzer (forced): what it serves read for \(sure) in \(DictationModelStore.milliseconds(since: readStart)) ms")
                case .timedOut:
                    analyzerNote = "what it serves not read in \(self.configuration.analyzerReadTimeout) s: the usual way"
                case .cancelled:
                    return .cancelled
                }
            } else {
                analyzerNote = "not for this message (no sure language): the usual way, what it serves not read"
            }
        }
        let decision = MessageTranscriber.decide(scores: scores, speechSeconds: speech, routing: routing, speechAnalyzer: analyzerLanguages, sureBar: self.configuration.sureBar)
        if let scores, !scores.isEmpty {
            self.log?("language: \(MessageTranscriber.describe(scores)) → \(decision.route.map(MessageTranscriber.describe) ?? "server")")
        } else {
            self.log?("the default route: \(decision.route.map(MessageTranscriber.describe) ?? "none")")
        }
        if let analyzerNote {
            self.log?("SpeechAnalyzer (forced): \(analyzerNote)")
        } else if analyzerLanguages != nil {
            if case let .system(language)? = decision.route {
                self.log?("SpeechAnalyzer (forced): \(language) installed → SpeechAnalyzer")
            } else if let install = decision.install {
                self.log?("SpeechAnalyzer (forced): \(install) not installed: asked; the usual way")
            } else {
                self.log?("SpeechAnalyzer (forced): not for this message (no sure language it serves): the usual way")
            }
        }
        if let install = decision.install {
            self.analyzer?.requestModel(install)
        }
        if self.isCancelled {
            return .cancelled
        }
        var route = decision.route
        if case let .system(language)? = route, let analyzer = self.analyzer {
            let analyzerStart = CFAbsoluteTimeGetCurrent()
            if let transcript = analyzer.transcribe(language, samples, { self.isCancelled }), !transcript.text.isEmpty {
                let words = transcript.timedWords
                self.log?("\(language) on SpeechAnalyzer: \(words.count) words in \(DictationModelStore.milliseconds(since: analyzerStart)) ms, real-time factor \(String(format: "%.3f", (CFAbsoluteTimeGetCurrent() - start) / (Double(samples.count) / rate)))")
                return .transcribed(language: language, text: transcript.text, words: words)
            }
            if self.isCancelled {
                return .cancelled
            }
            self.log?("SpeechAnalyzer wrote nothing in \(language): \(decision.usual.map(MessageTranscriber.describe) ?? "the server")")
            route = decision.usual
        }
        if route == nil, let server = decision.server {
            return .server(server)
        }
        guard case let .pack(pack, languages)? = route else {
            return .server(.noModel)
        }

        // tinyasr.
        guard self.prepare(.recognizer(pack), callbackQueue: callbackQueue, downloadProgress: downloadProgress) else {
            if self.isCancelled {
                return .cancelled
            }
            self.log?("\(pack.name) can't be had → server")
            return .server(.noModel)
        }
        if self.isCancelled {
            return .cancelled
        }
        guard let models = self.recognizerModels(pack) else {
            self.log?("\(pack.name) doesn't load → server")
            return .server(.noModel)
        }
        guard let file = TinyASRFile(models: models, samples: samples, languages: languages, beam: self.configuration.beam, preferredCodes: self.configuration.preferredCodes) else {
            self.log?("tinyasr refused \(languages.joined(separator: ",")) → server")
            return .server(.failed)
        }
        var timedWords: [TinyASRWord] = []
        var lastUpdate: CFAbsoluteTime = 0.0
        var firstText: CFAbsoluteTime?
        while let piece = file.next() {
            if self.isCancelled {
                self.log?("cancelled after \(timedWords.count) words")
                return .cancelled
            }
            let spoken = piece.filter { !$0.text.isEmpty }
            timedWords += spoken
            let now = CFAbsoluteTimeGetCurrent()
            if !timedWords.isEmpty, now - lastUpdate >= self.configuration.updateInterval {
                lastUpdate = now
                if firstText == nil {
                    firstText = now
                }
                let text = TinyASRWord.joinedText(timedWords)
                callbackQueue.async {
                    update(text)
                }
            }
        }
        let text = TinyASRWord.joinedText(timedWords)
        if text.isEmpty {
            self.log?("tinyasr wrote nothing → server")
            return .server(.noSpeech)
        }
        let language = file.language
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        let firstMilliseconds = firstText.map { Int((($0 - start) * 1000.0).rounded()) } ?? 0
        self.log?("\(language) on \(pack.name): \(timedWords.count) words, first text in \(firstMilliseconds) ms, real-time factor \(String(format: "%.3f", elapsed / (Double(samples.count) / rate))), threads \(models.threads)")
        return .transcribed(language: language, text: text, words: timedWords)
    }

    /// The store's models, waited for here (never on the store's own queue).
    private func languageIdentifier() -> TinyLIDModel? {
        final class Box: @unchecked Sendable {
            var value: TinyLIDModel?
        }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        self.store.languageIdentifier { model in
            box.value = model
            semaphore.signal()
        }
        semaphore.wait()
        return box.value
    }

    private func recognizerModels(_ pack: TinyASRPack) -> TinyASRModels? {
        final class Box: @unchecked Sendable {
            var value: TinyASRModels?
        }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        self.store.recognizerModels(pack) { models in
            box.value = models
            semaphore.signal()
        }
        semaphore.wait()
        return box.value
    }

    private static func describe(_ route: SpeechRoute) -> String {
        switch route {
        case let .pack(pack, languages):
            return "route \(pack.name) [\(languages.joined(separator: ","))]"
        case let .system(language):
            return "system \(language)"
        }
    }

    /// The top classes, for the log.
    private static func describe(_ scores: [String: Double]) -> String {
        let top = scores.sorted(by: { $0.value > $1.value }).prefix(3).map { "\($0.key) \(String(format: "%.2f", $0.value))" }
        return "top \(top.joined(separator: ", "))"
    }
}
