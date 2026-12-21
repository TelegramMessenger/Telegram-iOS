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
/// or a step that fails, ends `.server(reason)`: not written here (and never sent to the server by the app). Runs on a
/// queue of its own; the models come from the dictation's store.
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
        /// The pack's code for a label that has several (`TinyASRLanguageCodes`: "uz": "uz-Cyrl", picked in Speech to
        /// Text); none: the model's default.
        public var preferredCodes: [String: String] = [:]
        /// The text so far is reported at most this often (seconds).
        public var updateInterval: Double = 0.5
        /// Tests: tinylid's scores for the speech, in place of the model.
        public var identify: (([Float]) -> [String: Double]?)?
        /// The file pass's encoder: the store's host encoder for the pack if it has one (the GPU's; the app asks for it
        /// where the GPU may be used), or tinyasr's own, and why. The pass logs which.
        public var encoder: FilePassEncoder = .own(reason: "not asked")
        /// tinylid's classification: the store's host classifier for it (the GPU's; the app asks for it where the GPU
        /// may be used), its clear-cut answers taken (`acceptsHostVerdict`), or tinylid's CPU, and why. The verdict's log
        /// line says which ran.
        public var languageClassifier: FilePassEncoder = .own(reason: "not asked")
        /// Measuring only: tinylid also runs on the first this many seconds of the speech, each timed and logged with its
        /// verdict, before the verdict that counts.
        public var languageWindowProbe: [Double] = []
        /// Measuring only: tinyasr's stage profile (patch 0004, on when the process has `TINYASR_PROFILE`) reset before
        /// the pass and logged after it, a line each.
        public var logsTinyASRProfile = false
        /// The VAD's speech flags made from the store's VAD file as soon as the audio is here, beside tinylid
        /// (`TinyASRSpeech`, patch 0005), instead of at the pass's start: the same words; ~46 ms off a 90 s message's
        /// first and whole text on the MacBook Neo (2026-12-04). Off: as before (tests compare).
        public var speechAhead = true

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

    /// Where a message goes (`decide`). Values only.
    public struct Route: Equatable {
        /// A pack, or nil for the server.
        public var route: SpeechRoute?
        /// Why the server, when `route` is nil.
        public var server: MessageServerReason?

        public init(route: SpeechRoute?, server: MessageServerReason?) {
            self.route = route
            self.server = server
        }
    }

    /// The guide's §8.3 route: tinylid's top class sure at `sureBar` → `routeFor`; `other` on top at `sureBar` → an
    /// unknown language; otherwise unsure → `routeAmong` (`other` under the bar too: until 2026-11-25 it was unknown at
    /// any share); no verdict (`scores` nil or empty: too little speech, no model) or `nospeech` on top → the starting
    /// route. A language no route writes, or `routeAmong` finding none → unknown (`server`: the reason).
    public static func decide(scores: [String: Double]?, speechSeconds: Double, routing: SpeechRouting, sureBar: Double) -> Route {
        guard let scores, let verdict = SpeechVerdict.judge(scores, speechSeconds: speechSeconds, confirmed: nil) else {
            let route = routing.startingRoute()
            return Route(route: route, server: route == nil ? .noModel : nil)
        }
        if verdict.language == "nospeech" {
            let route = routing.startingRoute()
            return Route(route: route, server: route == nil ? .noModel : nil)
        }
        guard verdict.probability >= sureBar else {
            let route = routing.routeAmong(scores, current: nil)
            // No route for an unsure verdict (no model of it on the device, §7.3): an unknown language, never one a listed
            // model writes by name ("Russian can't be transcribed on this phone yet" was false: the review of phase 4).
            let language = SpeechVerdict.catchAll.contains(verdict.language) || routing.hasModel(for: verdict.language) ? "other" : verdict.language
            return Route(route: route, server: route == nil ? .otherLanguage(language) : nil)
        }
        if SpeechVerdict.catchAll.contains(verdict.language) {
            // A language tinylid can't name (`other` on top, sure) is one no pack writes.
            return Route(route: nil, server: .otherLanguage(verdict.language))
        }
        let route = routing.route(for: verdict.language, current: nil, isSure: true)
        return Route(route: route, server: route == nil ? .otherLanguage(verdict.language) : nil)
    }

    /// A message's routing (the guide of 2026-11-24, §8.3): someone else's speech, so no candidates (never the keyboard's;
    /// the server's chat languages, `messages.getTranscriptionLangs`, aren't asked, as on Android) and no sibling rule.
    /// With no verdict it starts on the first downloaded model, else the first listed (`startingRoute`); an unsure
    /// verdict counts only downloaded models (`routeAmong`, §7.3: a model that isn't downloaded counts only for a
    /// candidate); a sure one may download (`route(for:)`).
    public static func routing(packs: [TinyASRPack], downloaded: Set<TinyASRPack>, qualities: [TinyASRPack: [String: Int]] = [:], fileLanguages: [TinyASRPack: [String]] = [:]) -> SpeechRouting {
        return SpeechRouting(packs: packs, downloaded: downloaded, candidates: [], systemLanguages: [], siblingRule: false, qualities: qualities, fileLanguages: fileLanguages)
    }

    private let store: DictationModelStore
    private let routing: () -> SpeechRouting
    private let prepare: (Need, @escaping (Double) -> Void) -> Bool
    private let configuration: Configuration
    private let log: ((String) -> Void)?
    private let queue = DispatchQueue(label: "org.telegram.transcription", qos: .userInitiated)

    private let lock = NSLock()
    private var cancelled = false

    /// `routing`: the packs, those downloaded, and the default candidates (`siblingRule` false, `systemLanguages`
    /// empty). `prepare`: makes a step's models available (the app downloads them), blocking, with its progress 0...1;
    /// false when they can't be had.
    public init(store: DictationModelStore, routing: @escaping () -> SpeechRouting, prepare: @escaping (Need, @escaping (Double) -> Void) -> Bool, configuration: Configuration = Configuration(), log: ((String) -> Void)? = nil) {
        self.store = store
        self.routing = routing
        self.prepare = prepare
        self.configuration = configuration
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

    /// What a video's language is found to be (`identify`).
    public enum Identification: Equatable {
        case route(SpeechRoute)
        /// Too little speech, or tinylid hears none: unlike a message's, no starting route is taken (the guide of
        /// 2026-11-24, §8.5: captions are not offered without a verdict).
        case noVerdict
        case server(MessageServerReason)
        case cancelled
    }

    /// The route for a longer recording from the speech of its head, for recognizing it piece by piece (`recognize`).
    public func identify(_ samples: [Float], callbackQueue: DispatchQueue, downloadProgress: @escaping (Double?) -> Void, completion: @escaping (Identification) -> Void) {
        self.queue.async {
            let (scores, speech, hasIdentifier) = self.scores(samples, callbackQueue: callbackQueue, downloadProgress: downloadProgress)
            let result: Identification
            if self.isCancelled {
                result = .cancelled
            } else if !hasIdentifier {
                result = .server(.noModel)
            } else {
                result = MessageTranscriber.identification(scores: scores, speechSeconds: speech, routing: self.routing(), sureBar: self.configuration.sureBar)
            }
            self.log?("identified: \(result)")
            callbackQueue.async {
                completion(result)
            }
        }
    }

    /// Starts loading what a message most likely needs while the app still fetches and decodes the audio: the GPU's
    /// classifier and the starting route's encoder from their files at once, the pack beside tinylid (the store's
    /// `startLoading`), tinylid on the store's queue (kept here, so the verdict doesn't wait behind the pack on that
    /// queue). They loaded after the verdict before, one after the other (~140 ms of a cold run on the iPhone Duo,
    /// 2026-12-03); then the pack's load waited for tinylid's (37 ms after the verdict on the MacBook Neo, files not
    /// cached, 2026-12-04). Only models on the device; nothing waits for them, and a verdict for another pack loads that
    /// one as before.
    public func loadAhead() {
        let store = self.store
        let usesHostClassifier = self.configuration.languageClassifier == .host
        let usesHostEncoder = self.configuration.encoder == .host
        var startingPack: TinyASRPack?
        if case let .pack(pack, _)? = self.routing().startingRoute(), store.availablePacks.contains(pack) {
            startingPack = pack
        }
        // the GPU's parts first, from the files alone: their builds (a shader-cache miss compiles for ~250 ms) run
        // beside the loads, not after them; then the pack's load beside tinylid's (`startLoading`), which the queue's
        // ask below takes
        if usesHostClassifier || (usesHostEncoder && startingPack != nil) {
            store.startHostBuilds(classifier: usesHostClassifier, pack: usesHostEncoder ? startingPack : nil)
        }
        if let startingPack {
            store.startLoading(startingPack)
        }
        if store.isLanguageIdentifierAvailable {
            store.languageIdentifier { [weak self] model in
                // the GPU's classifier is made with it, so it builds while the audio decodes
                let classifier = model != nil && usesHostClassifier ? store.languageClassifier() : nil
                guard let self else {
                    return
                }
                self.lock.lock()
                self.aheadLanguageModels = model.map { ($0, classifier) }
                self.lock.unlock()
            }
        }
        guard let pack = startingPack else {
            return
        }
        store.recognizerModels(pack) { models in
            if models != nil && usesHostEncoder {
                let _ = store.hostEncoder(for: pack)
            }
        }
    }

    /// `identify`'s answer for tinylid's scores: `decide`'s route, but none without a verdict.
    public static func identification(scores: [String: Double]?, speechSeconds: Double, routing: SpeechRouting, sureBar: Double) -> Identification {
        guard let scores, let verdict = SpeechVerdict.judge(scores, speechSeconds: speechSeconds, confirmed: nil), verdict.language != "nospeech" else {
            return .noVerdict
        }
        let decision = MessageTranscriber.decide(scores: scores, speechSeconds: speechSeconds, routing: routing, sureBar: sureBar)
        if let route = decision.route {
            return .route(route)
        }
        return .server(decision.server ?? .noModel)
    }

    /// A piece of a longer recording, in the route `identify` found; its words' times count from the piece's start.
    public func recognize(_ samples: [Float], route: SpeechRoute, callbackQueue: DispatchQueue, downloadProgress: @escaping (Double?) -> Void, completion: @escaping (Outcome) -> Void) {
        self.queue.async {
            let outcome: Outcome
            if self.isCancelled {
                outcome = .cancelled
            } else {
                outcome = self.recognize(samples, route: route, callbackQueue: callbackQueue, downloadProgress: downloadProgress, update: { _ in
                })
            }
            callbackQueue.async {
                completion(outcome)
            }
        }
    }

    /// tinylid and its host classifier (when asked for) as `loadAhead` got them, once.
    private var aheadLanguageModels: (TinyLIDModel, TinyLIDHostClassifier?)?

    private func takeAheadLanguageModels() -> (TinyLIDModel, TinyLIDHostClassifier?)? {
        self.lock.lock()
        defer { self.lock.unlock() }
        let models = self.aheadLanguageModels
        self.aheadLanguageModels = nil
        return models
    }

    /// The guard on the host's (the GPU's) verdict for a message: taken only when clear-cut, its top class at least
    /// `sureBar` + 0.02 and leading the second by at least 0.04, so that with every probability within 0.02 of tinylid's
    /// CPU it gives the CPU's route (`decide`, which a sure verdict leaves to its top language alone). Anything else is
    /// classified again on the CPU from the same log-mel (the design of 2026-12-03).
    public static func acceptsHostVerdict(_ probabilities: [Float], sureBar: Double) -> Bool {
        var top: Float = -1.0
        var second: Float = -1.0
        for value in probabilities {
            if value > top {
                second = top
                top = value
            } else if value > second {
                second = value
            }
        }
        let margin: Float = 0.02
        return top >= Float(sureBar) + margin && top - max(second, 0.0) >= 2.0 * margin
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

    /// tinylid's scores for the speech of the samples' head, waited for at most `identifierWait` the first time.
    /// `hasIdentifier` false: there was speech to hear, but tinylid can't be had.
    private func scores(_ samples: [Float], callbackQueue: DispatchQueue, downloadProgress: @escaping (Double?) -> Void) -> (scores: [String: Double]?, speech: Double, hasIdentifier: Bool) {
        let rate = Double(DictationAudioStore.sampleRate)
        let head = Array(samples.prefix(Int(self.configuration.head * rate)))
        let ranges = SpeechTrim.keptRanges(of: head, limitSamples: Int(self.configuration.languageWindow * rate))
        let speechSamples = ranges.reduce(0) { $0 + $1.count }
        let speech = Double(speechSamples) / rate
        self.log?("\(String(format: "%.1f", Double(samples.count) / rate)) s of audio, \(String(format: "%.1f", speech)) s of speech heard")
        guard speech >= self.configuration.minimumSpeech else {
            self.log?("under \(self.configuration.minimumSpeech) s of speech: no verdict")
            return (nil, speech, true)
        }
        var window: [Float] = []
        window.reserveCapacity(speechSamples)
        for range in ranges {
            window += head[range]
        }
        if let identify = self.configuration.identify {
            return (identify(window), speech, true)
        }
        guard self.prepare(.languageIdentifier, wait: self.configuration.identifierWait, callbackQueue: callbackQueue, downloadProgress: downloadProgress), let (identifier, classifier) = self.takeAheadLanguageModels() ?? self.languageModels() else {
            self.log?("tinylid isn't here after \(String(format: "%.1f", self.configuration.identifierWait)) s or can't be had")
            return (nil, speech, false)
        }
        for seconds in self.configuration.languageWindowProbe where seconds < speech {
            let probeStart = CFAbsoluteTimeGetCurrent()
            let probed = identifier.predict(Array(window.prefix(Int(seconds * rate))), exact: false)
            self.log?("probe: tinylid on \(String(format: "%.0f", seconds)) s: \(MessageTranscriber.milliseconds(since: probeStart)) ms, \(MessageTranscriber.describe(probed))")
        }
        let identifyStart = CFAbsoluteTimeGetCurrent()
        let scores: [String: Double]?
        let classifiedBy: String
        switch self.configuration.languageClassifier {
        case .host:
            // The classifier is held for the call: a release meanwhile (a memory warning) doesn't end it.
            let sureBar = self.configuration.sureBar
            let prediction = identifier.predict(window, exact: false, host: classifier, accept: { MessageTranscriber.acceptsHostVerdict($0, sureBar: sureBar) })
            scores = prediction.scores
            classifiedBy = classifier == nil ? "cpu (no host classifier)" : prediction.classifiedBy
        case let .own(reason):
            scores = identifier.predict(window, exact: false)
            classifiedBy = "cpu (\(reason))"
        }
        self.log?("tinylid: \(MessageTranscriber.milliseconds(since: identifyStart)) ms on \(String(format: "%.1f", speech)) s of speech, \(classifiedBy)")
        return (scores, speech, true)
    }

    private func run(_ samples: [Float], callbackQueue: DispatchQueue, downloadProgress: @escaping (Double?) -> Void, update: @escaping (String) -> Void) -> Outcome {
        let start = CFAbsoluteTimeGetCurrent()
        let routing = self.routing()
        // the VAD's speech flags, beside tinylid: the pass needs them first, and they need only the audio and the VAD
        let speechAhead = self.configuration.speechAhead ? SpeechAhead.start(vadURL: self.store.locations.voiceActivity, samples: samples) : nil
        // the pass begun now on the starting pack's encoder (made at the tap): it prepares its scratch and weights while
        // tinylid runs; the file's own pass runs inside this one, which ends with the transcription
        var early: TinyASRHostEncoder?
        if self.configuration.encoder == .host, case let .pack(pack, _)? = routing.startingRoute(), let encoder = self.store.hostEncoderMade(for: pack) {
            encoder.beginPass(maxFrames: TinyASRFile.maxEncoderFrames(sampleCount: samples.count))
            early = encoder
        }
        defer {
            _ = early?.endPass()
        }

        // Which language: tinylid on the speech of the first 90 s, waited for at most `identifierWait` the first time.
        let (scores, speech, _) = self.scores(samples, callbackQueue: callbackQueue, downloadProgress: downloadProgress)
        if self.isCancelled {
            return .cancelled
        }

        // The route (`decide`).
        let decision = MessageTranscriber.decide(scores: scores, speechSeconds: speech, routing: routing, sureBar: self.configuration.sureBar)
        if let scores, !scores.isEmpty {
            self.log?("language: \(MessageTranscriber.describe(scores)) → \(decision.route.map(MessageTranscriber.describe) ?? "server")")
        } else {
            self.log?("the default route: \(decision.route.map(MessageTranscriber.describe) ?? "none")")
        }
        if self.isCancelled {
            return .cancelled
        }
        guard let route = decision.route else {
            return .server(decision.server ?? .noModel)
        }
        return self.recognize(samples, route: route, start: start, speechAhead: speechAhead, callbackQueue: callbackQueue, downloadProgress: downloadProgress, update: update)
    }

    /// tinyasr's whole-file mode in the route's languages. `start`: what the first text's and the real-time factor's
    /// times count from (a message's: before tinylid); `speechAhead`: the VAD's flags made beside tinylid, if any.
    private func recognize(_ samples: [Float], route: SpeechRoute, start: CFAbsoluteTime = CFAbsoluteTimeGetCurrent(), speechAhead: SpeechAhead? = nil, callbackQueue: DispatchQueue, downloadProgress: @escaping (Double?) -> Void, update: @escaping (String) -> Void) -> Outcome {
        let rate = Double(DictationAudioStore.sampleRate)
        guard case let .pack(pack, languages) = route else {
            return .server(.noModel)
        }
        let modelsStart = CFAbsoluteTimeGetCurrent()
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
        guard let (models, encoder) = self.recognizerModels(pack) else {
            self.log?("\(pack.name) doesn't load → server")
            return .server(.noModel)
        }
        self.log?("models ready in \(MessageTranscriber.milliseconds(since: modelsStart)) ms")
        if self.configuration.logsTinyASRProfile {
            TinyASRProfile.reset()
        }
        let passStart = CFAbsoluteTimeGetCurrent()
        var file: TinyASRFile?
        if let (speech, milliseconds) = speechAhead?.wait() {
            self.log?("speech flags: \(milliseconds) ms beside tinylid, waited \(MessageTranscriber.milliseconds(since: passStart)) ms")
            file = TinyASRFile(models: models, speech: speech, languages: languages, beam: self.configuration.beam, preferredCodes: self.configuration.preferredCodes, encoder: encoder)
        } else {
            file = TinyASRFile(models: models, samples: samples, languages: languages, beam: self.configuration.beam, preferredCodes: self.configuration.preferredCodes, encoder: encoder)
        }
        guard let file else {
            self.log?("tinyasr refused \(languages.joined(separator: ",")) → server")
            return .server(.failed)
        }
        // the pass's encoder: its line when the pass ends (cancelled too), or why it is tinyasr's own
        if encoder != nil {
            let log = self.log
            file.encoderPassEnd = { line in
                log?(line)
            }
        } else {
            switch self.configuration.encoder {
            case let .own(reason):
                self.log?(FilePassEncoder.ownLine(reason))
            case .host:
                self.log?(FilePassEncoder.ownLine("no host encoder for \(pack.name)"))
            }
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
        self.log?("tinyasr pass: \(MessageTranscriber.milliseconds(since: passStart)) ms")
        if self.configuration.logsTinyASRProfile {
            for line in TinyASRProfile.report().split(separator: "\n") {
                self.log?("profile: \(line)")
            }
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        let firstMilliseconds = firstText.map { Int((($0 - start) * 1000.0).rounded()) } ?? 0
        self.log?("\(language) on \(pack.name): \(timedWords.count) words, first text in \(firstMilliseconds) ms, real-time factor \(String(format: "%.3f", elapsed / (Double(samples.count) / rate))), threads \(models.threads)")
        return .transcribed(language: language, text: text, words: timedWords)
    }

    /// A message's speech flags (`TinyASRSpeech`) made on a queue of their own from the VAD's file, beside tinylid, for
    /// the pass to take (`wait`); nil when the VAD isn't on the device. The pack's own VAD is that file, so the flags are
    /// its own.
    private final class SpeechAhead: @unchecked Sendable {
        private let done = DispatchGroup()
        // set before `done` is left
        private var speech: TinyASRSpeech?
        private var milliseconds = 0

        static func start(vadURL: URL?, samples: [Float]) -> SpeechAhead? {
            guard let vadURL, let vad = try? Data(contentsOf: vadURL, options: .mappedIfSafe) else {
                return nil
            }
            let ahead = SpeechAhead()
            ahead.done.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let start = CFAbsoluteTimeGetCurrent()
                ahead.speech = TinyASRSpeech(vad: vad, samples: samples, threads: DictationDeviceCapability.tinyASRThreads)
                ahead.milliseconds = MessageTranscriber.milliseconds(since: start)
                ahead.done.leave()
            }
            return ahead
        }

        /// The flags and how long they took; nil when the VAD didn't load (the pass then runs its own).
        func wait() -> (TinyASRSpeech, Int)? {
            self.done.wait()
            return self.speech.map { ($0, self.milliseconds) }
        }
    }

    /// The store's tinylid and, when the configuration asks for it, its host classifier, waited for here (never on the
    /// store's own queue).
    private func languageModels() -> (TinyLIDModel, TinyLIDHostClassifier?)? {
        final class Box: @unchecked Sendable {
            var value: (TinyLIDModel, TinyLIDHostClassifier?)?
        }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        let store = self.store
        let usesHostClassifier = self.configuration.languageClassifier == .host
        store.languageIdentifier { model in
            box.value = model.map { ($0, usesHostClassifier ? store.languageClassifier() : nil) }
            semaphore.signal()
        }
        semaphore.wait()
        return box.value
    }

    /// The pack's models and, when the configuration asks for it, the store's host encoder for them.
    private func recognizerModels(_ pack: TinyASRPack) -> (TinyASRModels, TinyASRHostEncoder?)? {
        final class Box: @unchecked Sendable {
            var value: (TinyASRModels, TinyASRHostEncoder?)?
        }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        let store = self.store
        let usesHostEncoder = self.configuration.encoder == .host
        store.recognizerModels(pack) { models in
            box.value = models.map { ($0, usesHostEncoder ? store.hostEncoder(for: pack) : nil) }
            semaphore.signal()
        }
        semaphore.wait()
        return box.value
    }

    private static func milliseconds(since start: CFAbsoluteTime) -> Int {
        return Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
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
