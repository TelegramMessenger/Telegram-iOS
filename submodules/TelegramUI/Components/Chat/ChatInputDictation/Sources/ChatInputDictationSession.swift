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
/// when it is granted already). The models come from the server (`ChatInputDictationModels.library`): tinylid and the
/// VAD download before the dictation begins (the audio stays in the recording tap meanwhile), a pack when its route is
/// made, with `downloadProgressUpdated` reporting it (spec 2026-11-16) unless a stand-in writes meanwhile.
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
    /// The language tinylid was last sure of, as a label: it starts the dictation when a pack writes it.
    private let remembered: String?
    /// The pack codes this dictation asks tinyasr for where one language has several (Uzbek's scripts, Arabic's
    /// dialects): the variants picked in Speech to Text; any other gets the model's default (the guide of 2026-11-24,
    /// §3.2; `TinyASRLanguageCodes.code`). No keyboard counts.
    private var preferredPackCodes: [String: String] {
        return ChatInputDictationModels.speechSettings.variants
    }

    private var coordinator: DictationCoordinator?
    /// The server's list as it was at `start()`: one dictation keeps it, whatever the next poll brings.
    private var catalog = SpeechModelCatalog(records: [])
    /// The languages dictation writes, and those tinyasr writes, with that list.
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
    /// tinylid was sure of this language (a locale identifier): remembered at once for the next dictation (the user,
    /// 2026-11-25), not only once the text is sent or kept. Main queue.
    public var languageConfirmed: ((String) -> Void)?

    private var isStopping = false
    private var isFinished = false
    private var isCancelled = false
    private var didReportStart = false

    /// The recording this session hears, for Debug Settings ▸ "Record Dictation Audio": the live card's sessions of one
    /// recording share it (a language change, a resume after a pause), so they keep one slot.
    public var archiveTake: String = UUID().uuidString
    /// The encoder of the full-context pass at the stop (`DictationFilePass`): the GPU's where
    /// `ChatInputDictationModels.fileEncoder` says so for the chat's account; the live recognizer never uses it. Main
    /// queue.
    public var fileEncoder: FilePassEncoder = .own(reason: "not asked")
    /// What this session hears and does while "Record Dictation Audio" is on (from `start()`); kept at its first end.
    private var recording: ChatInputDictationAudioRecording?
    /// The text as last shown, for a recording that ends without a finished transcript.
    private var lastText: String = ""

    public init(audio: ChatInputDictationAudioSource, languages: ChatInputDictationLanguages) {
        self.audio = audio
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
        self.remembered = languages.remembered
    }

    deinit {
        self.archiveRecording("ended without a stop or a cancel; the text so far: \(self.lastText)")
        self.audio.detach()
        self.coordinator?.cancel()
    }

    /// The microphone is already in use by the recording; the audio kept so far is handed over once the coordinator is
    /// made (after tinylid and the VAD are in).
    public func start() {
        if ChatInputDictationAudioArchive.shared.isEnabled {
            self.recording = ChatInputDictationAudioRecording(header: self.recordingHeader())
        }
        ChatInputDictationModels.dictationStarted()
        self.catalog = ChatInputDictationModels.catalog
        self.tinyASRLanguages = DictationDeviceCapability.supportsTinyASR ? self.catalog.packLanguages : []
        // On-device only: the packs' languages are all dictation writes (never Apple's).
        self.transcribed = ChatInputDictationLanguages.transcribedLanguages(catalog: self.catalog)
        // A candidate no pack writes is no route. (What tinylid's `other` counts for is worked out in `begin`, from the
        // keyboards and the system's language, not from the candidates.) None left still dictates with tinylid, on the
        // first downloaded pack (the guide's §7.1: `SpeechRouting.startingRoute`); no pack at all (the list not known
        // yet, or this device can't run tinyasr) is unavailable.
        self.labels = self.labels.filter { self.tinyASRLanguages.contains($0) }
        guard !self.tinyASRLanguages.isEmpty, let languageIdentifier = self.catalog.languageIdentifier, let voiceActivity = self.catalog.voiceActivity else {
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
                self.log("tinylid or the VAD couldn't be downloaded")
                self.fail(.unavailable)
                return
            }
            ChatInputDictationModels.store.languageIdentifier { [weak self] model in
                Queue.mainQueue().async {
                    guard let self, !self.isCancelled, !self.isFinished else {
                        return
                    }
                    self.begin(tinylid: model)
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
        self.log("stop")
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
        self.archiveRecording("cancelled; the text so far: \(self.lastText)")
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
        // On the device: a pack whose file serves it, its own or an older one of its line (`isDownloaded` is only the
        // newest; a model the background update hasn't replaced yet runs all the same: the review of b71bb46562).
        let downloaded = Set(packRecords.filter { library.localURL(for: $0) != nil }.compactMap(\.pack))
        return SpeechRouting(packs: packs, downloaded: downloaded, candidates: self.labels, systemLanguages: [], siblingRule: true, qualities: self.catalog.packQualities, fileLanguages: library.fileLanguages(of: packRecords))
    }

    /// `tinylid`: the loaded model (nil when it couldn't be loaded), for which languages are close.
    private func begin(tinylid: TinyLIDModel?) {
        // The list once an hour at most before tinylid runs (the guide's §2.3; a picked language runs none, which costs
        // nothing here: the request is a no-op within the hour).
        ChatInputDictationModels.languageIdentifierWillRun()
        var routing = self.routing()
        var configuration = DictationCoordinator.Configuration(candidates: self.labels, routing: routing)
        configuration.remembered = self.remembered
        // Languages Apple's stand-in can't write in this dictation (neither of its paths: found not on this phone earlier
        // in the launch, or Speech Recognition not granted now): not asked for. Read (Speech Recognition's status with
        // it) only when the coordinator first considers a stand-in, which only a pack downloading brings about.
        let tinyASRLanguages = self.tinyASRLanguages
        configuration.standInsRuledOut = {
            return appleStandInsRuledOut(among: tinyASRLanguages)
        }
        let store = ChatInputDictationModels.store
        // Auto-Detect: tinylid restricted to the person's languages (the user, 2026-11-26: the keyboards', the system's and
        // those of the models on the device; `SpeechRouting.identifiableLanguages(keyboardLanguages:systemLanguage:)`, less
        // the close folds). Auto-Detect off with several languages checked: tinylid among those
        // (one language per tinyasr session, the user, 2026-11-24). One checked, or a picked language: none.
        // With Auto-Detect off, the checked languages a pack writes (`labels`: the candidates as the settings give them);
        // an empty list counts as Auto-Detect, as `dictationCandidates` does.
        let speechSettings = ChatInputDictationModels.speechSettings
        let autoDetect = speechSettings.autoDetect || speechSettings.enabledLanguages.isEmpty
        let identification = ChatInputDictationLanguages.identification(autoDetect: autoDetect, identifiesLanguage: self.identifiesLanguage, enabledLanguages: autoDetect ? [] : self.labels)
        let identifier: DictationLanguageIdentifying?
        switch identification {
        case .none:
            identifier = nil
        case .any:
            // The user, 2026-11-26: tinylid hears only the keyboards' languages (both of a two-language keyboard: it is two
            // input modes), the system language and the languages of the models on the device, so a sure verdict, and a
            // download, is only ever one of those. Then close languages: one with no keyboard that tinylid counts as close
            // to a keyboard language on a model writing both is left out, so its speech counts as that keyboard language
            // (Ukrainian with a Russian keyboard is written in Russian; `SpeechRouting.closeFolds`). A remembered language
            // starts the dictation folded, and only when it is in the list.
            let keyboardLanguages = ChatInputDictationLanguages.keyboardLanguages(currentKeyboard: self.currentKeyboard, keyboards: self.keyboards, written: tinyASRLanguages)
            let systemLanguage = Locale.preferredLanguages.first.map { DictationLanguageLabel.label(forIdentifier: $0) }
            guard let list = routing.dictationLanguageList(keyboardLanguages: keyboardLanguages, systemLanguage: systemLanguage, remembered: self.remembered, closeLanguage: tinylid.map { $0.closeLanguage(of:among:) }) else {
                // None of the person's languages has a model and none is on the device (the review of 0e6f2ae4ad).
                self.log("no language of the person's has a model (keyboards \(keyboardLanguages), system \(systemLanguage ?? "-"))")
                self.fail(.unavailable)
                return
            }
            if list.candidates != self.labels {
                // No candidate: the dictation starts in the list's first language, not on the first model listed.
                self.labels = list.candidates
                routing = self.routing()
                configuration.candidates = self.labels
                configuration.routing = routing
            }
            identifier = TinyLIDIdentifier(store: store, restrictedTo: list.languages)
            configuration.remembered = list.remembered
            self.log("tinylid restricted to \(list.languages)\(list.folds.isEmpty ? "" : ", folded \(list.folds)") (keyboards \(keyboardLanguages), system \(systemLanguage ?? "-"))")
        case let .among(languages):
            identifier = TinyLIDIdentifier(store: store, restrictedTo: languages)
            self.log("tinylid among \(languages)")
        }
        if identification == .any {
            // What tinylid's `other` counts for (the user's call, 2026-11-18): the keyboard up's language, else the first
            // keyboard's, else the system's, the first a pack writes.
            let fallback = ChatInputDictationLanguages.otherFallback(currentKeyboard: self.currentKeyboard, keyboards: self.keyboards, systemLanguage: Locale.preferredLanguages.first, written: tinyASRLanguages)
            configuration.otherFallback = fallback?.label
            if let fallback {
                self.log("other → \(fallback.label) (\(fallback.source.rawValue))")
            } else {
                self.log("other → nothing (keyboard up \(self.currentKeyboard ?? "-"), first keyboard \(self.keyboards.first ?? "-"), system \(Locale.preferredLanguages.first ?? "-"))")
            }
        }
        let coordinator = DictationCoordinator(configuration: configuration, identifier: identifier, makeRecognizer: { [weak self] route, callbacks, downloading, completion in
            guard let self else {
                completion(.failure(.generic))
                return {}
            }
            return self.makeRecognizer(route: route, callbacks: callbacks, downloading: downloading, completion: completion)
        }, transcribeFile: { [weak self] route, samples, completion in
            // Only a pack's: dictation has no system route.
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
            let fileEncoder = self?.fileEncoder ?? .own(reason: "the session went")
            DispatchQueue.global(qos: .userInitiated).async {
                let transcript = DictationFilePass.run(pack: pack, languages: languages, samples: samples, store: store, beam: DictationDeviceCapability.beamWidth, preferredCodes: preferredCodes, encoder: fileEncoder, isCancelled: {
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
        let recording = self.recording
        coordinator.log = { line in
            dictationLog(line)
            recording?.log(line)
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
            self.lastText = transcript.text
            self.transcriptUpdated?(self.inRecordingTime(transcript), replacesText)
        }
        coordinator.languageConfirmed = { [weak self] label in
            guard let self else {
                return
            }
            let language = self.localeByLabel[label] ?? label
            self.confirmedLanguage = language
            self.languageConfirmed?(language)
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
                self.recording?.append(samples, isLive: isLive)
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
            self.log("route \(route.firstLanguage): tinyasr \(pack.name)")
            // The route's pack, downloaded first when it isn't on the device.
            guard let record = self.catalog.packs.first(where: { $0.pack == pack }) else {
                self.log("tinyasr: no record for \(pack.name)")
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
                    self.log("tinyasr: \(pack.name) couldn't be downloaded")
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
        // A system route: never made (`routing()` has no system languages; on-device only). Apple's recognizers only
        // stand in while a pack downloads (`makeStandIn`).
        self.log("no system recognizer: dictation is on-device only (\(route.firstLanguage))")
        completion(.failure(.unavailable))
        return {}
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
        case .unavailable:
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

    /// A line of this session's: the debug console, and "Record Dictation Audio"'s note when it is on.
    private func log(_ line: @autoclosure () -> String) {
        let text = line()
        dictationLog(text)
        self.recording?.log(text)
    }

    /// What the session was given, at the top of "Record Dictation Audio"'s note.
    private func recordingHeader() -> [String] {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "-"
        let build = info?["CFBundleVersion"] as? String ?? "-"
        let settings = ChatInputDictationModels.speechSettings
        let variants = settings.variants.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
        let candidates = self.labels.map { "\($0) (\(self.localeByLabel[$0] ?? "-"))" }.joined(separator: ", ")
        return [
            "App \(version) (\(build))",
            "Candidates: \(candidates); tinylid chooses: \(self.identifiesLanguage ? "yes" : "no (picked)")",
            "Current keyboard: \(self.currentKeyboard ?? "-"); keyboards: \(self.keyboards.joined(separator: ", ")); remembered: \(self.remembered ?? "-"); system: \(Locale.preferredLanguages.first ?? "-")",
            "Settings: Auto-Detect \(settings.autoDetect ? "on" : "off"); languages: \(settings.enabledLanguages.joined(separator: ", ")); variants: \(variants.isEmpty ? "-" : variants)"
        ]
    }

    /// Debug Settings ▸ "Record Dictation Audio": what this session heard, kept at its first end (finished, failed,
    /// cancelled or let go), as `archiveTake`'s.
    private func archiveRecording(_ outcome: String) {
        guard let recording = self.recording else {
            return
        }
        self.recording = nil
        recording.log("handed over from \(String(format: "%.2f", self.audio.handedOverStart)) s of the recording")
        ChatInputDictationAudioArchive.shared.store(recording, outcome: outcome, take: self.archiveTake)
    }

    private func complete(_ transcript: Transcript) {
        guard !self.isFinished, !self.isCancelled else {
            return
        }
        self.isFinished = true
        self.archiveRecording("finished in \(self.coordinator?.language ?? "-"): \(transcript.text)")
        self.releaseModelRequests()
        self.audio.detach()
        self.completedLanguage = self.coordinator?.language
        self.coordinator = nil
        ChatInputDictationModels.dictationEnded()
        self.finished?(self.inRecordingTime(transcript))
    }

    private func fail(_ failure: Failure) {
        self.log("failed: \(failure)")
        guard !self.isFinished, !self.isCancelled else {
            return
        }
        self.isFinished = true
        self.archiveRecording("failed (\(failure)); the text so far: \(self.lastText)")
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
    #else
    ChatInputDictationModels.releaseTimingLog("[Dictation] \(text())")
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
