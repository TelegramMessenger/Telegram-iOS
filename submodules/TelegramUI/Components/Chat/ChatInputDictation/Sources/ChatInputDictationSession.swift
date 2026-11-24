import Foundation
import AVFoundation
import SwiftSignalKit
import TelegramAudio
import ChatInputDictationEngine

/// One dictation into the chat composer or the live card: the audio of a voice recording (from its very start, see
/// `ChatInputDictationRecordingTap` and its forks) → `DictationCoordinator` (the integration guide's flow: recognition
/// starts at once on the starting route; tinylid's verdicts confirm or switch it) → a running transcript with each
/// word's times (seconds from the recording's start), plus a smoothed level of the live audio for the UI. Every
/// callback is delivered on the main queue.
///
/// On-device only (the user's decisions, 2026-11-17 and 2026-11-18): tinyasr writes the languages the server's packs
/// list, and nothing else is written; a candidate no pack writes is left out. Apple's recognizers are no route
/// (`systemLanguages` is empty): only the coordinator's stand-in while a pack downloads, on device
/// (`makeAppleDictationStandIn`, which never asks for Apple's speech permission: its `SFSpeechRecognizer` path runs only
/// when it is granted already). With "Force SpeechAnalyzer" (`speechAnalyzer`, iOS 26+; the user, 2026-11-18) a
/// language SpeechAnalyzer supports is a candidate too, one whose Apple model is installed is a system route
/// (`AnalyzerRecognizer`) before any pack, and one whose model isn't is asked of iOS (`ChatInputDictationSpeechAnalyzer
/// .requestInstall`) while this dictation goes on without it. The models come from the server (`ChatInputDictationModels.library`): tinylid and the VAD download
/// before the dictation begins (the audio stays in the recording tap meanwhile), a pack when its route is made, with
/// `downloadProgressUpdated` reporting it (spec 2026-11-16) unless a stand-in writes meanwhile.
public final class ChatInputDictationSession {
    public typealias Transcript = DictationTranscript

    public enum Failure {
        case speechDenied
        case unavailable
        case generic
    }

    /// The running transcript. Its words' times (`segments`) are seconds from the recording's start (the source's
    /// `handedOverStart` added), as the voice draft's trim handles count; `finished`'s too. `replacesText`: Apple's
    /// stand-in's text gives way to the pack's in one piece (`DictationCoordinator`'s hand-over, once the pack's has caught
    /// up): shown at once, as a whole, without its words coming in again (the stand-in is transparent to the user).
    public var transcriptUpdated: ((_ transcript: Transcript, _ replacesText: Bool) -> Void)?
    public var levelUpdated: ((Float) -> Void)?
    /// The recognizer is ready and hearing the recording.
    public var started: (() -> Void)?
    /// The recognizer delivered its last result after `stop()` (or gave up). Not called after `cancel()`.
    public var finished: ((Transcript) -> Void)?
    public var failed: ((Failure) -> Void)?
    /// 0...1 while a model downloads for this dictation, nil otherwise, and nil while Apple's stand-in writes during that
    /// download; while one is asked for, as it was (`ChatInputDictationDownloadText.shownProgress`).
    public var downloadProgressUpdated: ((Double?) -> Void)?

    private let audio: ChatInputDictationAudioSource
    /// The candidates as tinylid labels, in order, and the locale identifier each stands for. At `start()`, only those
    /// a pack writes stay.
    private var labels: [String]
    private var localeByLabel: [String: String]
    /// Whether tinylid chooses among the candidates (a picked language is written as it is).
    private let identifiesLanguage: Bool
    /// The keyboard up and the enabled keyboards, for what tinylid's `other` counts for.
    private let currentKeyboard: String?
    private let keyboards: [String]
    /// The pack codes this dictation asks tinyasr for where one language has several (tinyasr 3's Uzbek: by keyboard,
    /// else Latin; `ChatInputDictationLanguages.preferredPackCodes`).
    private var preferredPackCodes: [String: String] {
        return ChatInputDictationLanguages.preferredPackCodes(currentKeyboard: self.currentKeyboard, keyboards: self.keyboards, chosen: ChatInputDictationModels.speechSettings.variants)
    }

    /// "Force SpeechAnalyzer" as it was when the dictation was made (`ChatInputDictationModels.isSpeechAnalyzerForced`).
    private let forcesSpeechAnalyzer: Bool
    /// What SpeechAnalyzer serves on this phone, read at `start()` and kept for the dictation (Apple's model landing
    /// mid-way switches nothing). Nil: not forced, before iOS 26, or Speech Recognition refused (`speechAnalyzerOff`).
    private var speechAnalyzer: SpeechAnalyzerLanguages?
    private var speechAnalyzerOff = "flag off"
    /// Languages whose Apple model this dictation asked iOS for.
    private var speechAnalyzerInstalls: Set<String> = []
    /// The person's dictation languages (tinylid labels: the remembered one, the app's, the keyboards', the device's),
    /// whose Apple reservations an install this dictation asks for never releases (the review of "Force
    /// SpeechAnalyzer", I1), with the candidates.
    private let userLanguages: Set<String>
    /// tinylid's classes (the loaded model's), for whether it can name `other`'s fallback (`DictationCoordinator
    /// .Configuration.identifiedLanguages`).
    private var identifiedLanguages: Set<String>?

    private var coordinator: DictationCoordinator?
    /// The server's list as it was at `start()`: one dictation keeps it, whatever the next poll brings.
    private var catalog = SpeechModelCatalog(records: [])
    /// The languages some recognizer writes, and those tinyasr writes, with that list.
    private var transcribed: [String] = []
    private var tinyASRLanguages: Set<String> = []
    /// The downloads this dictation waits for, until each completes: released (they finish for next time) when it
    /// ends.
    private var modelRequests: [SpeechModelRequest] = []

    /// A request's own reference, for its completion (which the library delivers after `ensure` has returned).
    private final class RequestHolder {
        var request: SpeechModelRequest?
    }
    private let levelMeter = LevelMeter()

    /// The language the speech is heard in, as the candidate's locale identifier ("ru-RU"): the one confirmed (`other`'s
    /// fallback included), else the route's first; the live card's language menu checks it. Nil before it is decided.
    /// What the next dictation leads with is `confirmedLanguage`.
    public var language: String? {
        guard let label = self.coordinator?.language ?? self.completedLanguage else {
            return nil
        }
        return self.localeByLabel[label] ?? label
    }
    private var completedLanguage: String?

    /// The language tinylid was sure of in this dictation (during the recording, or at the stop over all the speech, sure
    /// at the live bar for that much of it and its route writing it), as a locale identifier: the next dictation starts
    /// in it. Nil when none was (Auto-Detect off, or a phrase
    /// too short or unclear). Never the fallback that a sure `other` confirmed: the
    /// coordinator doesn't report that one (`languageConfirmed`), as the guide remembers only a language tinylid was sure
    /// of in the user's own speech.
    public private(set) var confirmedLanguage: String?

    private var isStopping = false
    private var isFinished = false
    private var isCancelled = false
    private var didReportStart = false

    /// `speechAnalyzer`: "Force SpeechAnalyzer" (`ChatInputDictationModels.isSpeechAnalyzerForced`), read by the caller
    /// as the dictation is made.
    public init(audio: ChatInputDictationAudioSource, languages: ChatInputDictationLanguages, speechAnalyzer: Bool = false) {
        self.audio = audio
        self.forcesSpeechAnalyzer = speechAnalyzer
        var labels: [String] = []
        var localeByLabel: [String: String] = [:]
        for locale in languages.locales {
            let label = DictationLanguageLabel.label(forIdentifier: locale.identifier)
            if localeByLabel[label] == nil {
                labels.append(label)
                localeByLabel[label] = locale.identifier
            }
        }
        self.labels = labels
        self.localeByLabel = localeByLabel
        self.identifiesLanguage = languages.identifiesLanguage
        self.currentKeyboard = languages.currentKeyboard
        self.keyboards = languages.keyboards
        self.userLanguages = languages.userLanguages.union(labels)
    }

    deinit {
        self.audio.detach()
        self.coordinator?.cancel()
    }

    /// The microphone is already in use by the recording; the audio kept so far is handed over once the coordinator is
    /// made (after tinylid and the VAD are in).
    public func start() {
        ChatInputDictationModels.dictationStarted()
        self.catalog = ChatInputDictationModels.catalog
        self.tinyASRLanguages = DictationDeviceCapability.supportsTinyASR ? self.catalog.packLanguages : []
        guard self.forcesSpeechAnalyzer else {
            self.continueStart()
            return
        }
        guard #available(iOS 26.0, *) else {
            self.speechAnalyzerOff = "before iOS 26"
            self.continueStart()
            return
        }
        if dictationSpeechRecognitionRefused() {
            self.speechAnalyzerOff = "speech recognition refused"
            self.continueStart()
            return
        }
        // What SpeechAnalyzer serves, read now and kept for this dictation; the recording tap keeps the audio meanwhile.
        // Not in `readTimeout` (2 s): this dictation runs as with the flag off (the review of "Force SpeechAnalyzer",
        // I3), and a late answer is dropped.
        let candidates = self.labels.map { label in
            (label: label, locale: Locale(identifier: self.localeByLabel[label] ?? label))
        }
        let timeout = ChatInputDictationSpeechAnalyzer.readTimeout
        DictationDeadline.first(timeout: timeout, queue: DispatchQueue.main, work: { (answer: @escaping ((languages: SpeechAnalyzerLanguages, installedLocales: [String: Locale])) -> Void) in
            ChatInputDictationSpeechAnalyzer.languages(candidates: candidates, completion: { languages, installedLocales in
                answer((languages, installedLocales))
            })
        }, completion: { [weak self] read in
            guard let self, !self.isCancelled, !self.isFinished else {
                return
            }
            if let read {
                self.speechAnalyzer = read.languages
                dictationLog("SpeechAnalyzer (forced): \(read.languages.supported.count) languages supported, installed \(read.installedLocales.keys.sorted().map { "\($0) \(read.installedLocales[$0]?.identifier ?? "")" })")
            } else {
                self.speechAnalyzerOff = "what it serves wasn't read in \(timeout) s"
                dictationLog("SpeechAnalyzer (forced): \(self.speechAnalyzerOff): this dictation runs as with the flag off")
            }
            self.continueStart()
        })
    }

    private func continueStart() {
        let analyzerSupported = self.speechAnalyzer?.supported ?? []
        // On-device only: the packs' languages are all dictation writes (never Apple's, whatever the stored fallback),
        // and with SpeechAnalyzer forced the languages it supports.
        self.transcribed = ChatInputDictationLanguages.transcribedLanguages(catalog: self.catalog, speechAnalyzerLocales: self.speechAnalyzer == nil ? [] : ChatInputDictationSpeechAnalyzer.supportedIdentifiers)
        // A candidate nothing writes is no route. (What tinylid's `other` counts for is worked out in `begin`, from the
        // keyboards and the system's language, not from the candidates.)
        self.labels = self.labels.filter { self.tinyASRLanguages.contains($0) || analyzerSupported.contains($0) }
        guard !self.labels.isEmpty, let languageIdentifier = self.catalog.languageIdentifier, let voiceActivity = self.catalog.voiceActivity else {
            Queue.mainQueue().async { [weak self] in
                self?.fail(.unavailable)
            }
            return
        }
        logAppleStandInAvailability(candidates: self.labels.map { label in
            (language: label, locale: Locale(identifier: self.localeByLabel[label] ?? label))
        })
        self.prepareLanguageChoice(languageIdentifier: languageIdentifier, voiceActivity: voiceActivity)
    }

    /// tinylid and the VAD, downloaded when they aren't on the device yet, then tinylid loaded (its first verdict
    /// doesn't wait for it), then `begin`. The recording tap keeps the audio meanwhile, up to its 150 s.
    private func prepareLanguageChoice(languageIdentifier: SpeechModelRecord, voiceActivity: SpeechModelRecord) {
        let holder = RequestHolder()
        let request = ChatInputDictationModels.library.ensure([languageIdentifier, voiceActivity], progress: { [weak self] value in
            self?.reportDownload(value)
        }, completion: { [weak self] success in
            guard let self, !self.isCancelled, !self.isFinished else {
                return
            }
            self.modelRequests.removeAll(where: { $0 === holder.request })
            self.reportDownload(nil)
            guard success else {
                dictationLog("tinylid or the VAD couldn't be downloaded")
                self.fail(.unavailable)
                return
            }
            ChatInputDictationModels.store.languageIdentifier { [weak self] model in
                // Its classes: whether tinylid can name `other`'s fallback at all.
                let classes = model.map { Set($0.languages) }
                Queue.mainQueue().async {
                    guard let self, !self.isCancelled, !self.isFinished else {
                        return
                    }
                    self.identifiedLanguages = classes
                    self.begin()
                }
            }
        })
        holder.request = request
        self.modelRequests.append(request)
    }

    /// The download as the library reports it, and the coordinator's stand-in (asked for, or writing).
    private var downloadProgress: Double?
    private var standInState: DictationCoordinator.StandInState = .none
    private var lastReportedDownload: Double?

    private func reportDownload(_ value: Double?) {
        guard !self.isCancelled, !self.isFinished else {
            return
        }
        self.downloadProgress = value
        self.publishDownload()
    }

    private func publishDownload() {
        // While a stand-in is asked for, the line stays as it was (up or not).
        let shown = ChatInputDictationDownloadText.shownProgress(self.downloadProgress, standIn: self.standInState, isShown: self.lastReportedDownload != nil)
        guard !self.isCancelled, !self.isFinished, shown != self.lastReportedDownload else {
            return
        }
        self.lastReportedDownload = shown
        self.downloadProgressUpdated?(shown)
    }

    /// The downloads go on for next time; this dictation hears no more of them.
    private func releaseModelRequests() {
        for request in self.modelRequests {
            request.release()
        }
        self.modelRequests = []
    }

    /// Stops listening; the recognizer still finalizes what it heard and then `finished` fires.
    public func stop() {
        guard !self.isStopping, !self.isFinished, !self.isCancelled else {
            return
        }
        self.isStopping = true
        self.levelUpdated?(0.0)
        if self.coordinator != nil {
            self.finishAudio()
        } else {
            // The models are still coming: what was recorded stays kept for `begin`, which finishes it.
            self.audio.stopListening()
        }
    }

    public func cancel() {
        guard !self.isCancelled else {
            return
        }
        self.isCancelled = true
        self.releaseModelRequests()
        self.audio.detach()
        self.coordinator?.cancel()
        self.coordinator = nil
        ChatInputDictationModels.dictationEnded()
    }

    // MARK: - Setup

    /// The routes this dictation may take: the packs this device runs, and those downloaded. No system recognizer:
    /// dictation is on-device only, so a language no pack writes (a sure one, or `other`'s) is no route.
    private func routing() -> SpeechRouting {
        let library = ChatInputDictationModels.library
        let packRecords = DictationDeviceCapability.supportsTinyASR ? self.catalog.packs : []
        let packs = packRecords.compactMap(\.pack)
        let downloaded = Set(packRecords.filter { library.isDownloaded($0) }.compactMap(\.pack))
        return SpeechRouting(packs: packs, downloaded: downloaded, candidates: self.labels, systemLanguages: [], siblingRule: true)
    }

    private func begin() {
        var configuration = DictationCoordinator.Configuration(candidates: self.labels, routing: self.routing())
        // SpeechAnalyzer forced: its installed languages before any pack, the rest asked of iOS.
        configuration.speechAnalyzer = self.speechAnalyzer
        configuration.identifiedLanguages = self.identifiedLanguages
        if self.speechAnalyzer == nil {
            dictationLog("SpeechAnalyzer: \(self.speechAnalyzerOff)")
        }
        // Languages Apple's stand-in can't write in this dictation (neither of its paths: found not on this phone earlier
        // in the launch, or Speech Recognition not granted now): not asked for. Read (Speech Recognition's status with
        // it) only when the coordinator first considers a stand-in, which only a pack downloading brings about.
        let tinyASRLanguages = self.tinyASRLanguages
        configuration.standInsRuledOut = {
            return appleStandInsRuledOut(among: tinyASRLanguages)
        }
        let store = ChatInputDictationModels.store
        // Auto-Detect off: no verdicts, the enabled languages only (the guide's §6.1). A picked language: none either.
        let identifier: DictationLanguageIdentifying? = ChatInputDictationModels.speechSettings.autoDetect && self.identifiesLanguage ? TinyLIDIdentifier(store: store) : nil
        if identifier != nil {
            // What tinylid's `other` counts for (the user's call, 2026-11-18): the keyboard up's language, else the first
            // keyboard's, else the system's, the first a pack writes (or, with SpeechAnalyzer forced, it supports: a
            // Polish keyboard's Polish, which tinylid has no class for, goes to Apple, or asks for its model).
            let fallback = ChatInputDictationLanguages.otherFallback(currentKeyboard: self.currentKeyboard, keyboards: self.keyboards, systemLanguage: Locale.preferredLanguages.first, written: tinyASRLanguages.union(self.speechAnalyzer?.supported ?? []))
            configuration.otherFallback = fallback?.label
            if let fallback {
                dictationLog("other → \(fallback.label) (\(fallback.source.rawValue))")
            } else {
                dictationLog("other → nothing (keyboard up \(self.currentKeyboard ?? "-"), first keyboard \(self.keyboards.first ?? "-"), system \(Locale.preferredLanguages.first ?? "-"))")
            }
        }
        let coordinator = DictationCoordinator(configuration: configuration, identifier: identifier, makeRecognizer: { [weak self] route, callbacks, downloading, completion in
            guard let self else {
                completion(.failure(.generic))
                return {}
            }
            return self.makeRecognizer(route: route, callbacks: callbacks, downloading: downloading, completion: completion)
        }, transcribeFile: { [weak self] route, samples, completion in
            if case let .system(language) = route {
                // The stop's pass on Apple's route (SpeechAnalyzer forced): SpeechAnalyzer over the whole capture.
                guard let self, self.speechAnalyzer != nil, #available(iOS 26.0, *) else {
                    completion(nil)
                    return {}
                }
                return ChatInputDictationSpeechAnalyzer.transcribe(language: language, locale: Locale(identifier: self.localeByLabel[language] ?? language), samples: samples, completion: completion)
            }
            guard case let .pack(pack, languages) = route else {
                completion(nil)
                return {}
            }
            final class Cancelled: @unchecked Sendable {
                let lock = NSLock()
                var value = false
            }
            let cancelled = Cancelled()
            let preferredCodes = self?.preferredPackCodes ?? [:]
            DispatchQueue.global(qos: .userInitiated).async {
                let transcript = DictationFilePass.run(pack: pack, languages: languages, samples: samples, store: store, beam: DictationDeviceCapability.beamWidth, preferredCodes: preferredCodes, isCancelled: {
                    cancelled.lock.lock()
                    defer {
                        cancelled.lock.unlock()
                    }
                    return cancelled.value
                })
                completion(transcript)
            }
            return {
                cancelled.lock.lock()
                cancelled.value = true
                cancelled.lock.unlock()
            }
        }, makeStandIn: { [weak self] language, callbacks, completion in
            guard let self, !self.isCancelled, !self.isFinished else {
                completion(nil)
                return
            }
            self.makeStandIn(language: language, callbacks: callbacks, completion: completion)
        }, queue: DispatchQueue.main)
        coordinator.log = { line in
            dictationLog(line)
        }
        coordinator.standInChanged = { [weak self] state in
            guard let self else {
                return
            }
            self.standInState = state
            self.publishDownload()
        }
        coordinator.transcriptUpdated = { [weak self] transcript, replacesText in
            guard let self, !self.isCancelled, !self.isFinished else {
                return
            }
            self.transcriptUpdated?(self.inRecordingTime(transcript), replacesText)
        }
        coordinator.languageConfirmed = { [weak self] label in
            guard let self else {
                return
            }
            self.confirmedLanguage = self.localeByLabel[label] ?? label
        }
        coordinator.speechAnalyzerModelWanted = { [weak self] label in
            self?.requestSpeechAnalyzerModel(label)
        }
        coordinator.speechAnalyzerNotMade = { label, miss in
            // Apple's recognizer for a system route wasn't made, or not in time: a language counted as installed only
            // because its install request found nothing to install may not run, so it isn't counted any more (M-b);
            // after a timeout the next such answer counts it again.
            ChatInputDictationSpeechAnalyzer.nothingToInstallFailed(language: label, why: miss == .failed ? "its recognizer wasn't made" : "its recognizer wasn't made in time or for now", miss: miss)
        }
        coordinator.recognizerStarted = { [weak self] in
            self?.reportStarted()
        }
        coordinator.finished = { [weak self] transcript in
            self?.complete(transcript)
        }
        coordinator.failed = { [weak self] failure in
            self?.fail(ChatInputDictationSession.failure(failure))
        }
        self.coordinator = coordinator

        let levelMeter = self.levelMeter
        self.audio.attach { [weak self] buffer, isLive in
            let samples = ChatInputDictationSession.samples(buffer)
            let level = isLive ? levelMeter.process(buffer) : nil
            Queue.mainQueue().async {
                guard let self, !self.isCancelled, !self.isFinished else {
                    return
                }
                // Replayed audio (kept before the dictation) arrives faster than real time; the coordinator tells
                // collapsed language checks from late ones by it.
                self.coordinator?.append(samples, isLive: isLive)
                if let level, !self.isStopping {
                    self.levelUpdated?(level)
                }
            }
        }
        if self.isStopping {
            // Stopped while the models were coming: it still gets what was recorded.
            self.finishAudio()
        }
    }

    /// The coordinator's times count from the first sample the source handed over (a replay after a switch, and the
    /// stop's file pass, from that sample too); the source says where that was in the recording.
    private func inRecordingTime(_ transcript: Transcript) -> Transcript {
        return transcript.offsetting(by: self.audio.handedOverStart)
    }

    /// The source hands over the rest of what it recorded, then the coordinator hears that no more is coming.
    private func finishAudio() {
        self.audio.detach(completion: { [weak self] in
            guard let self, !self.isFinished, !self.isCancelled else {
                return
            }
            self.coordinator?.finish()
        })
    }

    /// Returns the cancel of a pack download it started: the coordinator calls it when a switch makes that pack
    /// unwanted.
    private func makeRecognizer(route: SpeechRoute, callbacks: DictationRecognizerCallbacks, downloading: @escaping () -> Void, completion: @escaping (Result<DictationRecognizing, DictationFailure>) -> Void) -> () -> Void {
        // A language found outside the candidates gets a locale here, which is also what the dictation records as its
        // language for next time.
        for label in route.languages where self.localeByLabel[label] == nil {
            self.localeByLabel[label] = ChatInputDictationLanguages.locale(forLabel: label, transcribed: self.transcribed, region: Locale.current.regionCode)
        }
        if case let .pack(pack, languages) = route {
            dictationLog("route \(route.firstLanguage): \(self.speechAnalyzerNote(language: route.firstLanguage, pack: pack))")
            // The route's pack, downloaded first when it isn't on the device.
            guard let record = self.catalog.packs.first(where: { $0.pack == pack }) else {
                dictationLog("tinyasr: no record for \(pack.name)")
                completion(.failure(.unavailable))
                return {}
            }
            // Nothing on the device serves the pack yet (only then does `ensure` wait for a download): the coordinator
            // may have Apple's on-device recognizer stand in meanwhile.
            if ChatInputDictationModels.library.localURL(for: record) == nil {
                downloading()
            }
            let holder = RequestHolder()
            let request = ChatInputDictationModels.library.ensure([record], progress: { [weak self] value in
                self?.reportDownload(value)
            }, completion: { [weak self] success in
                guard let self, !self.isCancelled, !self.isFinished else {
                    completion(.failure(.generic))
                    return
                }
                self.modelRequests.removeAll(where: { $0 === holder.request })
                self.reportDownload(nil)
                guard success else {
                    dictationLog("tinyasr: \(pack.name) couldn't be downloaded")
                    completion(.failure(.unavailable))
                    return
                }
                TinyASRRecognizer.make(languages: languages, pack: pack, store: ChatInputDictationModels.store, beam: DictationDeviceCapability.beamWidth, preferredCodes: self.preferredPackCodes, callbacks: callbacks, completion: completion)
            })
            holder.request = request
            self.modelRequests.append(request)
            return { [weak self] in
                request.cancel()
                guard let self else {
                    return
                }
                self.modelRequests.removeAll(where: { $0 === request })
                // The coordinator asks for the new recognizer first: a download it waits for keeps the line.
                if self.modelRequests.isEmpty {
                    self.reportDownload(nil)
                }
            }
        }
        if case let .system(language) = route, self.speechAnalyzer != nil, #available(iOS 26.0, *) {
            // SpeechAnalyzer forced, Apple's model installed (the coordinator routes only those here): its recognizer,
            // as the stand-in's, word times from `audioTimeRange`; the coordinator's no-answer rule applies. Made the
            // way the installed set was read (`standInLocale`). Not made: the coordinator routes the language without it.
            let locale = Locale(identifier: self.localeByLabel[language] ?? language)
            Task {
                let made = await AnalyzerRecognizer.make(language: language, locale: locale, callbacks: callbacks)
                DispatchQueue.main.async {
                    if let recognizer = made.recognizer {
                        dictationLog("route \(language): SpeechAnalyzer \(recognizer.locale.identifier) installed (forced)")
                        completion(.success(recognizer))
                    } else {
                        dictationLog("route \(language): SpeechAnalyzer couldn't be made (\(String(describing: made.refusal)))")
                        // Not made for now (the analyzer didn't start, no audio format, its model downloading): the heal
                        // of a "nothing to install" mark counts it as a timeout (the user, 2026-11-21).
                        completion(.failure(made.refusal == .unavailableNow ? .unavailableNow : .unavailable))
                    }
                }
            }
            return {}
        }
        // A system route without SpeechAnalyzer forced: never made (`routing()` has no system languages; on-device
        // only). Apple's recognizers only stand in while a pack downloads (`makeStandIn`).
        dictationLog("no system recognizer: dictation is on-device only (\(route.firstLanguage))")
        completion(.failure(.unavailable))
        return {}
    }

    /// The per-route log line's why, for a pack route (`route ru: …`): the flag off (or why not), Apple's model being
    /// installed, not supported, or not made.
    private func speechAnalyzerNote(language: String, pack: TinyASRPack) -> String {
        guard let analyzer = self.speechAnalyzer else {
            return "tinyasr \(pack.name) (SpeechAnalyzer: \(self.speechAnalyzerOff))"
        }
        if self.speechAnalyzerInstalls.contains(language) {
            return "SpeechAnalyzer \(language) installing; tinyasr \(pack.name) meanwhile (forced)"
        }
        if analyzer.installed.contains(language) {
            return "tinyasr \(pack.name) (SpeechAnalyzer \(language) couldn't be made; forced)"
        }
        if analyzer.supported.contains(language) {
            return "tinyasr \(pack.name) (SpeechAnalyzer \(language) not installed; forced)"
        }
        return "tinyasr \(pack.name) (SpeechAnalyzer doesn't support \(language); forced)"
    }

    /// SpeechAnalyzer forced: Apple would have taken `label` had its model been installed (the coordinator's
    /// `speechAnalyzerModelWanted`): iOS is asked to install it, in the candidate's locale when there is one; this
    /// dictation goes on without it. The person's dictation languages (`userLanguages`, and the candidates) are never
    /// released to make room for it.
    private func requestSpeechAnalyzerModel(_ label: String) {
        self.speechAnalyzerInstalls.insert(label)
        guard #available(iOS 26.0, *) else {
            return
        }
        ChatInputDictationSpeechAnalyzer.requestInstall(language: label, locale: self.localeByLabel[label].map { Locale(identifier: $0) }, asker: .dictation(keeping: self.userLanguages.union(self.labels)))
    }

    /// Apple's on-device recognizer in `language` (a tinylid label), standing in while the route's pack downloads
    /// (`DictationCoordinator`'s stand-in): nil when it can't (no permission, not on device).
    private func makeStandIn(language: String, callbacks: DictationRecognizerCallbacks, completion: @escaping (DictationRecognizing?) -> Void) {
        let locale = Locale(identifier: self.localeByLabel[language] ?? language)
        makeAppleDictationStandIn(language: language, locale: locale, callbacks: callbacks, completion: completion)
    }

    private static func failure(_ failure: DictationFailure) -> Failure {
        switch failure {
        case .speechDenied:
            return .speechDenied
        case .unavailable, .unavailableNow:
            return .unavailable
        case .generic:
            return .generic
        }
    }

    private static func samples(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
            return []
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    private func reportStarted() {
        if !self.didReportStart {
            self.didReportStart = true
            self.started?()
        }
    }

    private func complete(_ transcript: Transcript) {
        guard !self.isFinished, !self.isCancelled else {
            return
        }
        self.isFinished = true
        self.releaseModelRequests()
        self.audio.detach()
        self.completedLanguage = self.coordinator?.language
        self.coordinator = nil
        ChatInputDictationModels.dictationEnded()
        self.finished?(self.inRecordingTime(transcript))
    }

    private func fail(_ failure: Failure) {
        dictationLog("failed: \(failure)")
        guard !self.isFinished, !self.isCancelled else {
            return
        }
        self.isFinished = true
        self.releaseModelRequests()
        self.audio.detach()
        self.coordinator?.cancel()
        self.coordinator = nil
        ChatInputDictationModels.dictationEnded()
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
