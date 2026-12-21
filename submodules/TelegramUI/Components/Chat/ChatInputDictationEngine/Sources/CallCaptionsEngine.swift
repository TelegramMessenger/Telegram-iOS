import Foundation

/// One caption: a sentence one speaker said, as tinyasr wrote it so far.
public struct CallCaption: Equatable {
    /// Stable for the caption, rising.
    public let id: Int64
    /// The call tap's key: the speaker's audio SSRC, 0 for the user.
    public let key: UInt32
    public var finalized: String
    public var volatile: String
    public var isFinished: Bool
    public var language: String
    /// The engine's clock (seconds) at its last change.
    public var lastUpdate: Double

    public init(id: Int64, key: UInt32, finalized: String, volatile: String, isFinished: Bool, language: String, lastUpdate: Double) {
        self.id = id
        self.key = key
        self.finalized = finalized
        self.volatile = volatile
        self.isFinished = isFinished
        self.language = language
        self.lastUpdate = lastUpdate
    }
}

/// Live captions in a group call (the speech guide's §8.4; spec docs/superpowers/specs/2026-12-07-group-call-captions-
/// tinyasr-design.md): every speaker's audio, drained from the call's tap every 60 ms, captioned sentence by sentence by
/// a tinyasr stream of their own (at most 4 at once), in the language tinylid finds for them.
///
/// Everything runs on one worker queue, which steps the streams in turn (at most one tinyasr step at a time: the
/// threads' cap); tinylid's verdicts come from its own queue. Captions and status reach the main queue. No caption text
/// is ever logged.
public final class CallCaptionsEngine {
    public enum Need: Hashable {
        case languageIdentifier
        case recognizer(TinyASRPack)
    }

    public enum Status: Equatable {
        case running
        /// The starting pack downloads; nothing can be captioned yet.
        case downloading(percent: Int?)
        case unavailable
    }

    public struct Configuration {
        /// The packs the server lists and which are on the device, for someone else's speech (no candidates).
        public var routing: () -> SpeechRouting
        /// The user's languages, in order (their last dictation language, their keyboards' with Telegram's, the
        /// system's): the call's starting route (`callRoute`), where someone captions know nothing of starts.
        public var startLanguages: [String] = []
        /// The user's own speech (key 0) starts in their last dictation language.
        public var userLanguage: String?
        public var preferredCodes: [String: String] = [:]
        public var pollInterval: Double = 0.06
        public var maximumSessions: Int = CallCaptionGate.maximumSessions
        /// The call tap's counts (rings claimed, frames dropped), logged every 10 s and at the stop.
        public var tapStatistics: (() -> String?)?
        /// A speaker's language from before, by who they are (an earlier session or call: the app's memory per user),
        /// or nil. Asked on the engine's queue at a session's open and at its steps until it answers, while tinylid has
        /// been sure of nothing for them (who a speaker is may be known only later).
        public var rememberedLanguage: ((UInt32) -> String?)?
        /// A sure verdict made a language a pack writes the speaker's rated language, or confirmed it: what the memory
        /// keeps. On the engine's queue.
        public var languageFound: ((UInt32, String) -> Void)?

        public init(routing: @escaping () -> SpeechRouting) {
            self.routing = routing
        }
    }

    /// A step's audio: 320 ms (the guide's replay piece).
    private static let maximumPush = 5120
    private static let sampleRate = 16000.0
    private static let identifierWindow = 30 * 16000
    /// A finished caption is dropped this long after its last change; the app shows it for 5 s.
    private static let finishedLifetime = 10.0
    /// A model whose download failed is asked for again no sooner than this, when it is needed then.
    private static let retrySeconds = 30.0
    private static let statisticsInterval = 10.0

    private final class Speaker {
        let key: UInt32
        var preRoll: [Float] = []
        var isOpen = false
        /// The engine's clock at their last chunk loud enough to be speech: their pauses are timed from it (so a speaker
        /// the drains stop bringing, a muted microphone, is silent too).
        var lastVoice = 0.0
        var audioSeconds = 0.0
        /// The session's speech as `SpeechTrim` finds it (Android's `speechOnly`): tinylid's input and its checks' clock.
        var speechSeconds = 0.0
        var trim = SpeechTrim()
        /// The session's audio from its open, while tinylid may still hear it (at most 60 s: its schedule ends there).
        var sessionAudio: [Float] = []
        /// The current sentence's audio, for the replay on a switch.
        var sentenceAudio: [Float] = []
        var pending: [Float] = []
        var stream: TinyASRStream?
        var route: SpeechRoute?
        var language: String = ""
        /// Streams being made, and the language of the last one asked for: the one the speaker ends up in (the loads
        /// complete in order, the last one's stream stays).
        var loads = 0
        var loadingLanguage: String?
        var isLoading: Bool {
            return self.loads > 0
        }
        /// The language their stream runs in, or will once the loads asked for complete.
        var targetLanguage: String {
            return self.loadingLanguage ?? self.language
        }
        /// The current sentence's words: started over at each sentence end.
        var builder = TinyASRTranscriptBuilder()
        /// When the current sentence ends.
        var sentence = CallCaptionSentenceEnd()
        var captionId: Int64?
        var schedule = CallCaptionIdentificationSchedule()
        var rating: CallCaptionLanguageRating
        var isIdentifying = false
        var speechAtLastVerdict = 0.0
        /// The pack the speaker moves to as soon as it is there.
        var awaitedPack: TinyASRPack?
        /// The session's tinyasr time (wall seconds) and the audio it was given: its real-time factor.
        var recognitionSeconds = 0.0
        var recognizedSeconds = 0.0

        init(key: UInt32, language: String?) {
            self.key = key
            self.rating = CallCaptionLanguageRating(language: language)
        }
    }

    private let configuration: Configuration
    private let store: DictationModelStore
    private let identifier: DictationLanguageIdentifying
    private let drain: () -> [UInt32: [Float]]
    private let prepare: (Need, @escaping (Bool) -> Void) -> Void
    private let clock: () -> Double
    private let captionsChanged: ([CallCaption]) -> Void
    private let status: (Status) -> Void
    private let log: ((String) -> Void)?

    private let queue = DispatchQueue(label: "org.telegram.callCaptions", qos: .userInitiated)
    // Queue only.
    private var timer: DispatchSourceTimer?
    private var isStopped = false
    private var speakers: [UInt32: Speaker] = [:]
    private var captions: [CallCaption] = []
    private var captionsDirty = false
    private var nextCaptionId: Int64 = 1
    private var hasBegun = false
    /// The downloads running, and when each that failed did.
    private var inFlight: Set<Need> = []
    private var failedAt: [Need: Double] = [:]
    private var hasLanguageIdentifier = false
    private var loadsInFlight = 0
    private var currentStatus: Status?
    private var statusNeedsUpdate = false
    private var lastStatisticsAt = 0.0

    public init(configuration: Configuration, store: DictationModelStore, identifier: DictationLanguageIdentifying, drain: @escaping () -> [UInt32: [Float]], prepare: @escaping (Need, @escaping (Bool) -> Void) -> Void, clock: @escaping () -> Double = { CFAbsoluteTimeGetCurrent() }, captionsChanged: @escaping ([CallCaption]) -> Void, status: @escaping (Status) -> Void, log: ((String) -> Void)?) {
        self.configuration = configuration
        self.store = store
        self.identifier = identifier
        self.drain = drain
        self.prepare = prepare
        self.clock = clock
        self.captionsChanged = captionsChanged
        self.status = status
        self.log = log
    }

    public func start() {
        self.queue.async { [weak self] in
            guard let self, self.timer == nil, !self.isStopped else {
                return
            }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + self.configuration.pollInterval, repeating: self.configuration.pollInterval)
            timer.setEventHandler { [weak self] in
                self?.tick()
            }
            self.timer = timer
            timer.resume()
            self.log?("captions: started")
        }
    }

    /// Every stream cancelled, the store's packs let go, no more polling.
    public func stop() {
        self.queue.sync {
            self.isStopped = true
            self.timer?.cancel()
            self.timer = nil
            for speaker in self.speakers.values {
                speaker.stream = nil
            }
            self.speakers = [:]
            if let statistics = self.configuration.tapStatistics?() {
                self.log?("captions: stopped; tap: \(statistics)")
            } else {
                self.log?("captions: stopped")
            }
        }
        self.store.releaseLoadedModels()
    }

    /// Tests: polls until the source and the work in flight are done; with `untilClosed`, also until every session has
    /// closed (or `timeout` seconds have passed).
    public func flushForTesting(untilClosed: Bool = false, timeout: Double = 600.0) {
        let deadline = Date().addingTimeInterval(timeout)
        var idleRounds = 0
        while Date() < deadline {
            let isIdle: Bool = self.queue.sync {
                let drained = self.tick()
                let busy = drained || self.loadsInFlight > 0 || self.speakers.values.contains(where: { $0.isIdentifying || $0.isLoading || !$0.pending.isEmpty || (untilClosed && $0.isOpen) })
                return !busy
            }
            if isIdle {
                idleRounds += 1
                // Idle rounds with nothing drained: the source is empty too.
                if idleRounds >= 3 {
                    break
                }
            } else {
                idleRounds = 0
            }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    /// Tests: the captions held now.
    public var captionsForTesting: [CallCaption] {
        return self.queue.sync {
            self.captions
        }
    }

    // MARK: - The worker

    /// Whether anything was drained.
    @discardableResult
    private func tick() -> Bool {
        if self.isStopped {
            return false
        }
        if !self.hasBegun {
            self.hasBegun = true
            self.begin()
        }
        let chunks = self.drain()
        let now = self.clock()
        for (key, samples) in chunks where !samples.isEmpty {
            self.receive(samples, key: key, now: now)
        }
        for speaker in self.speakers.values {
            self.step(speaker)
            self.checkPause(speaker, now: now)
            self.identifyIfDue(speaker)
        }
        if self.statusNeedsUpdate {
            self.statusNeedsUpdate = false
            self.publishStatus(self.derivedStatus())
        }
        if let tapStatistics = self.configuration.tapStatistics, now - self.lastStatisticsAt >= CallCaptionsEngine.statisticsInterval {
            self.lastStatisticsAt = now
            if let statistics = tapStatistics() {
                self.log?("captions: tap: \(statistics)")
            }
        }
        let before = self.captions.count
        self.captions.removeAll(where: { $0.isFinished && now - $0.lastUpdate > CallCaptionsEngine.finishedLifetime })
        if self.captions.count != before {
            self.captionsDirty = true
        }
        if self.captionsDirty {
            self.captionsDirty = false
            let captions = self.captions
            let captionsChanged = self.captionsChanged
            DispatchQueue.main.async {
                captionsChanged(captions)
            }
        }
        return chunks.values.contains(where: { !$0.isEmpty })
    }

    /// The first tick: what the captions need before anyone speaks (tinylid, the call's starting pack) is asked for.
    private func begin() {
        self.lastStatisticsAt = self.clock()
        self.hasLanguageIdentifier = self.store.isLanguageIdentifierAvailable
        if !self.hasLanguageIdentifier {
            self.ask(.languageIdentifier)
        }
        if let route = self.callRoute(), case let .pack(pack, _) = route, !self.store.availablePacks.contains(pack) {
            self.ask(.recognizer(pack))
        }
        self.statusNeedsUpdate = true
    }

    /// A speaker's pause, timed from their last voiced chunk by the engine's clock (Android's `LiveCaptions`): past 6 s
    /// the session closes; past 1.6 s the sentence ends, but only when its words are all settled (a pause the end-of-turn
    /// head let pass). A speaker the drains stop bringing (a muted microphone, a channel the custom engine removed: the
    /// tap writes nothing for them) is silent by the same clock, with nothing more pushed to their stream.
    private func checkPause(_ speaker: Speaker, now: Double) {
        guard speaker.isOpen else {
            return
        }
        let quiet = now - speaker.lastVoice
        if quiet > CallCaptionGate.closeAfterSilenceSeconds {
            // Audio waiting for a stream being made goes to it first; with no stream (its pack missing) nothing would
            // ever take it.
            if speaker.stream == nil || (speaker.pending.isEmpty && !speaker.isLoading) {
                self.close(speaker)
            }
        } else if speaker.stream != nil, speaker.sentence.pauseEnds(quiet: quiet) {
            self.endSentence(speaker)
        }
    }

    private func receive(_ samples: [Float], key: UInt32, now: Double) {
        let speaker: Speaker
        if let current = self.speakers[key] {
            speaker = current
        } else {
            speaker = Speaker(key: key, language: nil)
            self.speakers[key] = speaker
        }
        let seconds = Double(samples.count) / CallCaptionsEngine.sampleRate
        let isSpeech = CallCaptionGate.isSpeech(samples)
        if isSpeech {
            speaker.lastVoice = now
        }
        if !speaker.isOpen {
            speaker.preRoll.append(contentsOf: samples)
            let preRollCount = Int(CallCaptionGate.preRollSeconds * CallCaptionsEngine.sampleRate)
            if speaker.preRoll.count > preRollCount {
                speaker.preRoll.removeFirst(speaker.preRoll.count - preRollCount)
            }
            if isSpeech && self.openSessions < self.configuration.maximumSessions {
                self.open(speaker)
            }
            return
        }
        speaker.pending.append(contentsOf: samples)
        if speaker.stream == nil, speaker.pending.count > CallCaptionsEngine.identifierWindow {
            speaker.pending.removeFirst(speaker.pending.count - CallCaptionsEngine.identifierWindow)
        }
        speaker.sentenceAudio.append(contentsOf: samples)
        if speaker.sentenceAudio.count > CallCaptionsEngine.identifierWindow {
            speaker.sentenceAudio.removeFirst(speaker.sentenceAudio.count - CallCaptionsEngine.identifierWindow)
        }
        if speaker.schedule.isDone {
            // tinylid hears this session no more: its audio goes.
            if !speaker.sessionAudio.isEmpty {
                speaker.sessionAudio = []
                speaker.trim = SpeechTrim()
            }
        } else {
            speaker.sessionAudio.append(contentsOf: samples)
            speaker.trim.append(samples)
            speaker.speechSeconds = speaker.trim.speechSeconds
        }
        speaker.audioSeconds += seconds
    }

    private var openSessions: Int {
        return self.speakers.values.filter(\.isOpen).count
    }

    private func open(_ speaker: Speaker) {
        speaker.isOpen = true
        speaker.audioSeconds = Double(speaker.preRoll.count) / CallCaptionsEngine.sampleRate
        speaker.pending = speaker.preRoll
        speaker.sentenceAudio = speaker.preRoll
        speaker.sessionAudio = speaker.preRoll
        speaker.trim = SpeechTrim()
        speaker.trim.append(speaker.preRoll)
        speaker.speechSeconds = speaker.trim.speechSeconds
        speaker.preRoll = []
        speaker.schedule = CallCaptionIdentificationSchedule()
        speaker.speechAtLastVerdict = 0.0
        speaker.builder = TinyASRTranscriptBuilder()
        speaker.sentence = CallCaptionSentenceEnd()
        speaker.recognitionSeconds = 0.0
        speaker.recognizedSeconds = 0.0
        self.log?("captions: speaker \(speaker.key) opened (\(self.openSessions) open)")
        self.recall(speaker)
        self.startStreamIfPossible(speaker)
    }

    /// Who a speaker is may bring their language from before (`Configuration.rememberedLanguage`: an earlier session or
    /// call): asked while tinylid has been sure of nothing for them, at the session's open and at its steps (the call may
    /// learn who they are later). It is their rated language, counting `CallCaptionLanguageRating.rememberedMilliseconds`:
    /// their speech starts in it, one misheard second doesn't move them, two sure verdicts for another language do. A
    /// stream already running in another language moves to it, the sentence replayed.
    private func recall(_ speaker: Speaker) {
        guard speaker.rating.language == nil, !speaker.isLoading, let rememberedLanguage = self.configuration.rememberedLanguage, let language = rememberedLanguage(speaker.key) else {
            return
        }
        speaker.rating = CallCaptionLanguageRating(language: language, milliseconds: CallCaptionLanguageRating.rememberedMilliseconds)
        self.log?("captions: speaker \(speaker.key) remembered in \(language)")
        if speaker.stream != nil {
            self.follow(speaker)
        } else if let route = self.configuration.routing().route(for: language, current: nil, isSure: true), case let .pack(pack, _) = route, !self.store.availablePacks.contains(pack) {
            // Their first stream starts on the call's route meanwhile (`startingRoute`), and moves when it lands.
            speaker.awaitedPack = pack
            self.ask(.recognizer(pack))
        }
    }

    /// The speaker's stream to their rated language: at once when its pack is here, the sentence replayed; else when it
    /// lands (`packArrived`).
    private func follow(_ speaker: Speaker) {
        guard let language = speaker.rating.language, language != speaker.targetLanguage else {
            return
        }
        guard let route = self.configuration.routing().route(for: language, current: speaker.route, isSure: true), case let .pack(pack, _) = route else {
            return
        }
        if !self.store.availablePacks.contains(pack) {
            speaker.awaitedPack = pack
            self.ask(.recognizer(pack))
            return
        }
        speaker.awaitedPack = nil
        self.switchStream(speaker, to: route, replay: true)
    }

    /// The session's first stream, on its starting route; none while that route's pack downloads (tried again at the
    /// next step).
    private func startStreamIfPossible(_ speaker: Speaker) {
        guard speaker.isOpen, speaker.stream == nil, !speaker.isLoading else {
            return
        }
        guard let route = self.startingRoute(for: speaker) else {
            return
        }
        self.switchStream(speaker, to: route, replay: false)
    }

    private func close(_ speaker: Speaker) {
        if let stream = speaker.stream {
            // What was pushed but not final yet is recognized (Android's `Stream.close`), then the sentence ends.
            let start = CFAbsoluteTimeGetCurrent()
            let events = stream.finish()
            speaker.recognitionSeconds += CFAbsoluteTimeGetCurrent() - start
            self.handle(TinyASREvent.parse(events), speaker: speaker)
            self.statusNeedsUpdate = true
        }
        self.finishCaption(speaker)
        speaker.stream = nil
        speaker.isOpen = false
        speaker.pending = []
        speaker.sentenceAudio = []
        speaker.sessionAudio = []
        speaker.trim = SpeechTrim()
        speaker.speechSeconds = 0.0
        speaker.awaitedPack = nil
        if speaker.recognizedSeconds > 0.0 {
            self.log?("captions: speaker \(speaker.key) closed after \(Int(speaker.audioSeconds)) s, real-time factor \(String(format: "%.3f", speaker.recognitionSeconds / speaker.recognizedSeconds)) (\(String(format: "%.1f", speaker.recognizedSeconds)) s recognized)")
        } else {
            self.log?("captions: speaker \(speaker.key) closed after \(Int(speaker.audioSeconds)) s, nothing recognized")
        }
    }

    /// The last language tinylid was sure of for them in this call; for the user their last dictation language; else
    /// the call's starting route. A route whose pack isn't on the device falls back to the call's.
    private func startingRoute(for speaker: Speaker) -> SpeechRoute? {
        let routing = self.configuration.routing()
        let callRoute = self.callRoute(routing)
        var language = speaker.rating.language
        if language == nil, speaker.key == 0 {
            language = self.configuration.userLanguage
        }
        if let language, let route = routing.route(for: language, current: nil, isSure: true), case let .pack(pack, _) = route, self.store.availablePacks.contains(pack) {
            return route
        }
        if let callRoute, case let .pack(pack, _) = callRoute, !self.store.availablePacks.contains(pack) {
            self.ask(.recognizer(pack))
            return nil
        }
        return callRoute
    }

    /// Where someone captions know nothing of starts (Android's call route, from the user's languages): the first of
    /// `startLanguages` whose pack is on the device; with no pack on the device, the first of them a pack writes, which
    /// downloads; else the first pack on the device in its first language, else the server's first.
    private func callRoute(_ routing: SpeechRouting? = nil) -> SpeechRoute? {
        let routing = routing ?? self.configuration.routing()
        let available = self.store.availablePacks
        var firstWritten: SpeechRoute?
        for language in self.configuration.startLanguages {
            guard let route = routing.route(for: language, current: nil, isSure: true), case let .pack(pack, _) = route else {
                continue
            }
            if available.contains(pack) {
                return route
            }
            if firstWritten == nil {
                firstWritten = route
            }
        }
        if let firstWritten, available.isDisjoint(with: routing.packs) {
            return firstWritten
        }
        return routing.startingRoute()
    }

    private static func name(of need: Need) -> String {
        switch need {
        case .languageIdentifier:
            return "tinylid"
        case let .recognizer(pack):
            return pack.name
        }
    }

    /// Downloads a model the captions need now: once while its download runs, and after a failure again no sooner
    /// than `retrySeconds` later, when it is needed then (a speaker's step, a verdict, tinylid's next check).
    private func ask(_ need: Need) {
        if self.inFlight.contains(need) {
            return
        }
        if let failedAt = self.failedAt[need], self.clock() - failedAt < CallCaptionsEngine.retrySeconds {
            return
        }
        self.inFlight.insert(need)
        self.statusNeedsUpdate = true
        self.log?("captions: \(CallCaptionsEngine.name(of: need)) is not on the device, asking for it")
        self.prepare(need) { [weak self] success in
            guard let self else {
                return
            }
            self.queue.async {
                self.inFlight.remove(need)
                self.statusNeedsUpdate = true
                if self.isStopped {
                    return
                }
                if success {
                    self.failedAt[need] = nil
                    self.log?("captions: \(CallCaptionsEngine.name(of: need)) came")
                    switch need {
                    case .languageIdentifier:
                        self.hasLanguageIdentifier = true
                    case let .recognizer(pack):
                        self.packArrived(pack)
                    }
                } else {
                    self.failedAt[need] = self.clock()
                    self.log?("captions: \(CallCaptionsEngine.name(of: need)) did not come")
                }
            }
        }
    }

    /// The speakers waiting for `pack` move to it now, with their sentence replayed (tinylid's checks may be over).
    private func packArrived(_ pack: TinyASRPack) {
        guard self.store.availablePacks.contains(pack) else {
            return
        }
        let routing = self.configuration.routing()
        for speaker in self.speakers.values where speaker.isOpen && speaker.awaitedPack == pack {
            speaker.awaitedPack = nil
            guard let language = speaker.rating.language, language != speaker.targetLanguage else {
                continue
            }
            guard let route = routing.route(for: language, current: speaker.route, isSure: true), case let .pack(routePack, _) = route, routePack == pack else {
                continue
            }
            self.switchStream(speaker, to: route, replay: true)
        }
    }

    /// Running once a stream runs or the call's starting pack is here; downloading while that pack downloads;
    /// unavailable when it failed, or with no pack to start on. Another speaker's download changes nothing.
    private func derivedStatus() -> Status {
        if self.speakers.values.contains(where: { $0.isOpen && $0.stream != nil }) {
            return .running
        }
        guard let route = self.callRoute() else {
            return .unavailable
        }
        guard case let .pack(pack, _) = route else {
            return .running
        }
        if self.store.availablePacks.contains(pack) {
            return .running
        }
        if self.inFlight.contains(.recognizer(pack)) {
            return .downloading(percent: nil)
        }
        return .unavailable
    }

    private func switchStream(_ speaker: Speaker, to route: SpeechRoute, replay: Bool) {
        guard case let .pack(pack, languages) = route, let language = languages.first else {
            return
        }
        speaker.loads += 1
        speaker.loadingLanguage = language
        self.loadsInFlight += 1
        self.store.recognizerModels(pack) { [weak self] models in
            guard let self else {
                return
            }
            self.queue.async {
                self.loadsInFlight -= 1
                speaker.loads -= 1
                if speaker.loads == 0 {
                    speaker.loadingLanguage = nil
                }
                if self.isStopped || !speaker.isOpen {
                    return
                }
                guard let models, let stream = TinyASRStream(models: models, languages: [language], startLanguage: language, beam: DictationDeviceCapability.beamWidth, preferredCodes: self.configuration.preferredCodes) else {
                    self.log?("captions: can't start \(language) on \(pack.name)")
                    return
                }
                let hadStream = speaker.stream != nil
                speaker.stream = stream
                speaker.route = route
                speaker.language = language
                speaker.builder = TinyASRTranscriptBuilder()
                speaker.sentence = CallCaptionSentenceEnd()
                if replay || !hadStream {
                    // The current sentence again, in the new language (the session's first stream: its pre-roll and
                    // what came while the pack loaded).
                    speaker.pending = speaker.sentenceAudio
                }
                if hadStream, let id = speaker.captionId, let index = self.captions.firstIndex(where: { $0.id == id }) {
                    self.captions[index].finalized = ""
                    self.captions[index].volatile = ""
                    self.captions[index].language = language
                    self.captionsDirty = true
                }
                self.statusNeedsUpdate = true
                self.log?("captions: speaker \(speaker.key) on \(language) (\(pack.name))\(replay ? ", sentence replayed" : "")")
            }
        }
    }

    private func step(_ speaker: Speaker) {
        if speaker.isOpen {
            self.recall(speaker)
        }
        if speaker.isOpen && speaker.stream == nil {
            self.startStreamIfPossible(speaker)
        }
        guard speaker.isOpen, let stream = speaker.stream, !speaker.isLoading else {
            return
        }
        while !speaker.pending.isEmpty {
            let count = min(CallCaptionsEngine.maximumPush, speaker.pending.count)
            let piece = Array(speaker.pending.prefix(count))
            speaker.pending.removeFirst(count)
            let start = CFAbsoluteTimeGetCurrent()
            let events = stream.push(piece)
            speaker.recognitionSeconds += CFAbsoluteTimeGetCurrent() - start
            speaker.recognizedSeconds += Double(count) / CallCaptionsEngine.sampleRate
            self.handle(TinyASREvent.parse(events), speaker: speaker)
        }
    }

    /// A push's (or the finish's) events, as Android's `DictationAsr.Stream.handle` takes them: the caption reads the
    /// text, then the sentence ends if its rule says so (`CallCaptionSentenceEnd`: an end of turn above 0.5, or past
    /// 180 characters, once no word is open).
    private func handle(_ events: [TinyASREvent], speaker: Speaker) {
        if events.isEmpty {
            return
        }
        let transcript = speaker.builder.apply(events)
        let endOfTurn = events.contains(where: { event in
            if case let .endOfTurn(_, probability) = event {
                return probability > CallCaptionSentence.endOfTurnProbability
            }
            return false
        })
        self.update(speaker, transcript: transcript)
        if speaker.sentence.noteText(transcript, endOfTurn: endOfTurn) {
            self.endSentence(speaker)
        }
    }

    /// The caption reads the sentence's settled words and its open ones (Android's `onText`).
    private func update(_ speaker: Speaker, transcript: DictationTranscript) {
        let now = self.clock()
        if !transcript.text.isEmpty {
            if speaker.captionId == nil {
                let id = self.nextCaptionId
                self.nextCaptionId += 1
                speaker.captionId = id
                self.captions.append(CallCaption(id: id, key: speaker.key, finalized: "", volatile: "", isFinished: false, language: speaker.language, lastUpdate: now))
            }
            if let id = speaker.captionId, let index = self.captions.firstIndex(where: { $0.id == id }) {
                if self.captions[index].finalized != transcript.finalized || self.captions[index].volatile != transcript.volatile {
                    self.captions[index].finalized = transcript.finalized
                    self.captions[index].volatile = transcript.volatile
                    self.captions[index].language = speaker.language
                    self.captions[index].lastUpdate = now
                    self.captionsDirty = true
                }
            }
        }
    }

    /// Ends the current sentence (Android's `endSentence`): its caption is finished as it reads, and the stream's next
    /// words begin another, with the sentence's audio (a switch's replay) started over.
    private func endSentence(_ speaker: Speaker) {
        self.finishCaption(speaker)
        speaker.builder = TinyASRTranscriptBuilder()
        speaker.sentence = CallCaptionSentenceEnd()
        speaker.sentenceAudio = []
    }

    /// The caption is finished as it reads: words still open (only at a stop) stay in it.
    private func finishCaption(_ speaker: Speaker) {
        guard let id = speaker.captionId else {
            return
        }
        speaker.captionId = nil
        if let index = self.captions.firstIndex(where: { $0.id == id }) {
            self.captions[index].isFinished = true
            self.captions[index].finalized += self.captions[index].volatile
            self.captions[index].volatile = ""
            self.captions[index].lastUpdate = self.clock()
            if self.captions[index].finalized.isEmpty {
                self.captions.remove(at: index)
            }
            self.captionsDirty = true
        }
    }

    // MARK: - Languages

    private func identifyIfDue(_ speaker: Speaker) {
        guard speaker.isOpen, !speaker.isIdentifying, !speaker.sessionAudio.isEmpty else {
            return
        }
        if !self.hasLanguageIdentifier {
            // Its checks wait for it (their schedule untouched), and it is asked for, by the retry rule.
            if self.store.isLanguageIdentifierAvailable {
                self.hasLanguageIdentifier = true
            } else {
                self.ask(.languageIdentifier)
                return
            }
        }
        guard speaker.schedule.shouldIdentify(speechSeconds: speaker.speechSeconds, audioSeconds: speaker.audioSeconds) else {
            return
        }
        // The speech alone, its first 30 s (tinylid's window), as dictation and Android hand it over.
        var samples: [Float] = []
        for range in speaker.trim.keptRanges(limitSamples: CallCaptionsEngine.identifierWindow) where range.upperBound <= speaker.sessionAudio.count {
            samples += speaker.sessionAudio[range]
        }
        guard !samples.isEmpty else {
            return
        }
        speaker.isIdentifying = true
        let speechSeconds = Double(samples.count) / CallCaptionsEngine.sampleRate
        self.identifier.identify(samples, exact: false) { [weak self] scores in
            guard let self else {
                return
            }
            self.queue.async {
                speaker.isIdentifying = false
                if self.isStopped || !speaker.isOpen {
                    return
                }
                self.handle(scores, speaker: speaker, speechSeconds: speechSeconds)
            }
        }
    }

    private func handle(_ scores: [String: Double]?, speaker: Speaker, speechSeconds: Double) {
        guard let scores, let verdict = SpeechVerdict.judge(scores, speechSeconds: speechSeconds, confirmed: speaker.rating.language) else {
            speaker.schedule.noteVerdict(isSure: false)
            return
        }
        let isSure = verdict.isSure && !verdict.isOther && !SpeechVerdict.catchAll.contains(verdict.language)
        let routing = self.configuration.routing()
        // A sure language no pack writes isn't theirs (Android's `routeForCaptions` null: stay): not rated, and heard
        // again as after an unsure verdict. (tinylid takes Portuguese for Slovak at 1–2 s.)
        let isWritten = isSure && routing.route(for: verdict.language, current: speaker.route, isSure: true) != nil
        speaker.schedule.noteVerdict(isSure: isWritten)
        self.log?("captions: speaker \(speaker.key) verdict \(verdict.language) \(String(format: "%.2f", verdict.probability))\(isSure ? (isWritten ? " sure" : " sure, no pack writes it") : "") after \(String(format: "%.1f", speechSeconds)) s")
        guard isWritten else {
            return
        }
        let milliseconds = Int(((speechSeconds - speaker.speechAtLastVerdict) * 1000.0).rounded())
        speaker.speechAtLastVerdict = speechSeconds
        _ = speaker.rating.noteSure(verdict.language, speechMilliseconds: max(0, milliseconds))
        // What the rating decided is kept, not the verdict: a rival it refused is not their language.
        if speaker.rating.language == verdict.language {
            self.configuration.languageFound?(speaker.key, verdict.language)
        }
        self.follow(speaker)
    }

    private func publishStatus(_ status: Status) {
        if self.currentStatus == status {
            return
        }
        self.currentStatus = status
        let callback = self.status
        DispatchQueue.main.async {
            callback(status)
        }
    }
}
