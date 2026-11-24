import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramUIPreferences
import PhoneNumberFormat
import ChatInputDictationEngine

/// The dictation's models: tinylid, Silero VAD and the tinyasr packs, which come from the server
/// (`messages.getTranscriptionModels`, `docs/superpowers/specs/2026-11-16-tinyasr-server-models-design.md`). No build
/// embeds them. Main queue.
public enum ChatInputDictationModels {
    /// App config: when present, dictation is off entirely (both Rust libraries abort the app on a bug).
    public static let killswitchKey = "ios_killswitch_disable_dictation"

    /// How long loaded models stay after a dictation, for the next one.
    static let idleRelease: Double = 60.0

    /// The downloaded models, app-wide (a second account reuses them): Application Support/SpeechModels, out of the
    /// media cache, so Clear Cache leaves them, and out of iCloud backup.
    public static let library: SpeechModelLibrary = {
        let fileManager = FileManager.default
        let support = (try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? URL(fileURLWithPath: NSTemporaryDirectory())
        var folder = support.appendingPathComponent("SpeechModels", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        let library = SpeechModelLibrary(folder: folder, callbackQueue: DispatchQueue.main, log: { line in
            dictationLog(line)
        })
        // A failed or stalled download may be an expired file reference: the list is asked again (the guide; the
        // schedule keeps it to once a minute), so the next try has fresh ones.
        library.downloadFailed = { _ in
            guard let engine = ChatInputDictationModels.boundEngine else {
                return
            }
            dictationLog("models: a download failed, asking for the list again")
            engine.messages.requestTranscriptionModelsRefresh()
        }
        // A newer file for a line already here downloads only on Wi-Fi with auto-download on (the guide).
        let gate = ChatInputDictationModels.updateGate
        library.allowsUpdates = {
            return gate.allowed
        }
        return library
    }()

    /// Main queue.
    private static var boundEngine: TelegramEngine?

    /// The network and auto-download state `allowsUpdates` reads on the library's queue.
    private final class UpdateGate: @unchecked Sendable {
        private let lock = NSLock()
        private var isWifi = false
        private var settings = MediaAutoDownloadSettings.defaultSettings

        var allowed: Bool {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return ChatInputDictationModels.updatesAllowed(isWifi: self.isWifi, settings: self.settings)
        }

        /// Whether the gate opened.
        func set(isWifi: Bool, settings: MediaAutoDownloadSettings) -> Bool {
            self.lock.lock()
            let wasAllowed = ChatInputDictationModels.updatesAllowed(isWifi: self.isWifi, settings: self.settings)
            self.isWifi = isWifi
            self.settings = settings
            let allowed = ChatInputDictationModels.updatesAllowed(isWifi: isWifi, settings: settings)
            self.lock.unlock()
            return allowed && !wasAllowed
        }
    }

    private static let updateGate = UpdateGate()

    /// Whether an update to a model file already here may download now: on Wi-Fi, with Wi-Fi auto-download on.
    static func updatesAllowed(isWifi: Bool, settings: MediaAutoDownloadSettings) -> Bool {
        return isWifi && settings.wifi.enabled
    }

    /// The account whose list (and fetcher) the library follows: a production one, since a test-DC account gets an
    /// empty list; the primary when it is one (-1), else the first other (its index), nil without any.
    static func productionAccountIndex(primaryIsTest: Bool?, accountsAreTest: [Bool]) -> Int? {
        if primaryIsTest == false {
            return -1
        }
        return accountsAreTest.firstIndex(of: false)
    }

    /// Tells TelegramCore which speech library this build has (`tinyasr_version()`, what the list is asked with) and
    /// which build it is (a new one asks again), before any account asks. At launch.
    public static func registerClient() {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        setTranscriptionModelsClient(version: Int32(TinyASRLibrary.version), appBuild: build)
    }

    /// The models loaded from the library's files, wherever they are now.
    public static let store: DictationModelStore = {
        ChatInputDictationModels.observeMemoryWarnings()
        let library = ChatInputDictationModels.library
        let store = DictationModelStore(locations: {
            return ChatInputDictationModels.locations(catalog: library.catalog, localURL: { library.localURL(for: $0) })
        }, log: { line in
            dictationLog(line)
        })
        store.refused = { url in
            library.fileDidNotLoad(at: url)
        }
        return store
    }()

    /// Where the store finds the catalog's models: those the library has a file for.
    static func locations(catalog: SpeechModelCatalog, localURL: (SpeechModelRecord) -> URL?) -> DictationModelStore.Locations {
        var packs: [TinyASRPack: URL] = [:]
        for record in catalog.packs {
            if let pack = record.pack, let url = localURL(record) {
                packs[pack] = url
            }
        }
        return DictationModelStore.Locations(languageIdentifier: catalog.languageIdentifier.flatMap(localURL), voiceActivity: catalog.voiceActivity.flatMap(localURL), packs: packs)
    }

    /// What the current account's list offers. Any queue.
    public static var catalog: SpeechModelCatalog {
        return ChatInputDictationModels.library.catalog
    }

    /// Whether the list has tinylid and Silero VAD: every dictation needs both, so dictation is offered only then. They
    /// download when a dictation starts. Any queue.
    public static var isAvailable: Bool {
        return ChatInputDictationModels.catalog.offersLanguageChoice
    }

    /// Whether on-device speech is there at all (the guide: an empty list means none): the list, a device that runs
    /// tinyasr, no killswitch. The speech settings are shown only then. Main queue.
    public static func isOfferedOnDevice(context: AccountContext) -> Bool {
        return ChatInputDictationModels.isAvailable && DictationDeviceCapability.supportsTinyASR && context.getAppConfigValue(ChatInputDictationModels.killswitchKey) == nil
    }

    /// Whether Apple's SpeechAnalyzer is forced (the user, 2026-11-18): Debug Settings ▸ "Force SpeechAnalyzer" forces it
    /// whatever the server says, off defers to the server's `ios_dictation_speech_analyzer` (missing = off), and the
    /// dictation killswitch wins over both (`SpeechAnalyzerGate`). Below iOS 26 never. The one place that answers it: a
    /// dictation reads it as it starts, a message's transcription as it runs. Main queue.
    public static func isSpeechAnalyzerForced(context: AccountContext) -> Bool {
        var hasAnalyzer = false
        if #available(iOS 26.0, *) {
            hasAnalyzer = true
        }
        return SpeechAnalyzerGate.isForced(debugFlag: context.sharedContext.immediateExperimentalUISettings.forceSpeechAnalyzer, appConfigValue: context.getAppConfigValue(SpeechAnalyzerGate.appConfigKey), killswitchValue: context.getAppConfigValue(ChatInputDictationModels.killswitchKey), hasAnalyzer: hasAnalyzer)
    }

    /// The speech settings (Settings ▸ Data and Storage ▸ Speech to Text), kept current by `bind`. Any queue (bubbles
    /// read it while laying out).
    public static var speechSettings: SpeechRecognitionSettings {
        return ChatInputDictationModels.speechSettingsValue.with { $0 }
    }
    private static let speechSettingsValue = Atomic<SpeechRecognitionSettings>(value: SpeechRecognitionSettings.defaultSettings)
    private static var settingsDisposable: Disposable?

    /// The primary account's phone number's country ("RU"), a dictation candidate's source. Main queue.
    public private(set) static var phoneRegion: String?
    private static var phoneRegionDisposable: Disposable?

    private static var bindDisposable: Disposable?
    private static var updatesDisposable: Disposable?
    private static var reservationsDisposable: Disposable?
    private static var loggedList: [SpeechModelRecord]?

    #if DEBUG
    /// Debug builds launched with `-tinyasr-benchmark` (the review of the threads change; the engine's guide): once the
    /// account's list is read and a pack writing Russian and Silero VAD are on the device (a Russian dictation downloads
    /// them), `TinyASRBenchmark` over `Documents/tinyasr-benchmark.wav` (16 kHz mono 16-bit Russian speech, copied in with
    /// `devicectl`), 3 rounds, a 20 s stream paced in real time. Its lines go to stdout, line by line, which `devicectl
    /// device process launch --console` streams (no `TG_LOG_TO_CONSOLE`, whose app log would load the timed run; the
    /// review of fix pass 4, M-6). en-ru-uk when both Russian packs are here. Waits up to 2 minutes for the files, then
    /// says why it can't run. Once a launch.
    public static func runBenchmarkIfAsked() {
        guard CommandLine.arguments.contains("-tinyasr-benchmark") else {
            return
        }
        let say: (String) -> Void = { line in
            fputs(line + "\n", stdout)
            fflush(stdout)
        }
        let clipURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("tinyasr-benchmark.wav")
        func attempt(_ remaining: Int) {
            let locations = ChatInputDictationModels.store.locations
            let russian = locations.packs.filter { $0.key.languages.contains("ru") }.sorted { ($0.key.name == "en-ru-uk" ? 0 : 1, $0.key.name) < ($1.key.name == "en-ru-uk" ? 0 : 1, $1.key.name) }
            guard let vad = locations.voiceActivity, let pack = russian.first else {
                if remaining > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        attempt(remaining - 1)
                    }
                } else {
                    say("TinyASRBenchmark: no pack writing ru and Silero VAD on the device after 2 minutes (dictate in Russian once first)")
                }
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                guard let wav = try? Data(contentsOf: clipURL), let samples = TinyASRBenchmark.samples(wav: wav) else {
                    say("TinyASRBenchmark: no 16 kHz mono 16-bit WAV at \(clipURL.path)")
                    return
                }
                guard let asr = try? Data(contentsOf: pack.value, options: .mappedIfSafe), let vadData = try? Data(contentsOf: vad, options: .mappedIfSafe) else {
                    say("TinyASRBenchmark: can't read the models")
                    return
                }
                say("TinyASRBenchmark: \(pack.key.name), clip \(clipURL.lastPathComponent), performance cores \(DictationDeviceCapability.tinyASRThreads)")
                TinyASRBenchmark.run(asr: asr, vad: vadData, samples: samples, language: "ru", threads: DictationDeviceCapability.tinyASRThreads, beam: DictationDeviceCapability.beamWidth, rounds: 3, streamSeconds: 20.0, paced: true, log: say)
                say("TinyASRBenchmark: done")
            }
        }
        attempt(60)
    }
    #endif

    /// The library follows a production account's stored list (`CachedTranscriptionModels`; the primary when it is
    /// one) and downloads through it; files no production account's list names are pruned. Updates to files already here
    /// wait for Wi-Fi with auto-download on. Once, at launch.
    public static func bind(sharedContext: SharedAccountContext) {
        guard ChatInputDictationModels.bindDisposable == nil else {
            return
        }
        if sharedContext.immediateExperimentalUISettings.forceSpeechAnalyzer {
            // SpeechAnalyzer's supported locales, for the synchronous reads before the first recording (the server's
            // flag warms them at the composer's first `canDictate`).
            ChatInputDictationSpeechAnalyzer.warm()
        }
        // "Force SpeechAnalyzer" off at launch (the debug switch and the primary account's stored app config, as its
        // context is made): the Apple reservations this app made for it are released, only those (the review of "Force
        // SpeechAnalyzer", M4). Once.
        ChatInputDictationModels.reservationsDisposable = (sharedContext.activeAccountContexts
        |> map { primary, _, _ -> AccountContext? in
            return primary
        }
        |> filter { $0 != nil }
        |> take(1)
        |> deliverOnMainQueue).startStrict(next: { primary in
            guard let primary else {
                return
            }
            if ChatInputDictationModels.isSpeechAnalyzerForced(context: primary) {
                return
            }
            ChatInputDictationSpeechAnalyzer.releaseOurReservations()
        })
        let production: Signal<(AccountContext?, [AccountContext]), NoError> = sharedContext.activeAccountContexts
        |> map { primary, accounts, _ -> (AccountContext?, [AccountContext]) in
            let contexts = accounts.map(\.1)
            let index = ChatInputDictationModels.productionAccountIndex(primaryIsTest: primary.map { $0.account.testingEnvironment }, accountsAreTest: contexts.map { $0.account.testingEnvironment })
            let chosen: AccountContext? = index.flatMap { $0 == -1 ? primary : contexts[$0] }
            return (chosen, contexts.filter { !$0.account.testingEnvironment })
        }
        let lists = production
        |> mapToSignal { chosen, accounts -> Signal<(TelegramEngine?, CachedTranscriptionModels?, [CachedTranscriptionModels?]), NoError> in
            let chosenList: Signal<CachedTranscriptionModels?, NoError> = chosen.map { $0.engine.messages.cachedTranscriptionModels() } ?? .single(nil)
            let all: Signal<[CachedTranscriptionModels?], NoError> = accounts.isEmpty ? .single([]) : combineLatest(accounts.map { $0.engine.messages.cachedTranscriptionModels() })
            return combineLatest(chosenList, all)
            |> map { chosenList, all in
                return (chosen?.engine, chosenList, all)
            }
        }
        |> deliverOnMainQueue
        // The network the chosen account sees and the auto-download settings: the gate for updates.
        let gateInputs = production
        |> mapToSignal { chosen, _ -> Signal<Bool, NoError> in
            guard let chosen else {
                return .single(false)
            }
            return chosen.account.networkType
            |> map { type -> Bool in
                if case .wifi = type {
                    return true
                }
                return false
            }
        }
        |> distinctUntilChanged
        ChatInputDictationModels.phoneRegionDisposable = (sharedContext.activeAccountContexts
        |> mapToSignal { primary, _, _ -> Signal<String?, NoError> in
            guard let primary else {
                return .single(nil)
            }
            return primary.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: primary.account.peerId))
            |> map { peer -> String? in
                guard case let .user(user)? = peer, let phone = user.phone, !phone.isEmpty else {
                    return nil
                }
                return lookupCountryIdByNumber(phone, configuration: primary.currentCountriesConfiguration.with { $0 })?.0.id
            }
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { region in
            ChatInputDictationModels.phoneRegion = region
        })
        ChatInputDictationModels.settingsDisposable = (sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.speechRecognitionSettings])
        |> map { sharedData -> SpeechRecognitionSettings in
            return sharedData.entries[ApplicationSpecificSharedDataKeys.speechRecognitionSettings]?.get(SpeechRecognitionSettings.self) ?? SpeechRecognitionSettings.defaultSettings
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { settings in
            let _ = ChatInputDictationModels.speechSettingsValue.swap(settings)
        })
        ChatInputDictationModels.updatesDisposable = (combineLatest(gateInputs, sharedContext.automaticMediaDownloadSettings)
        |> deliverOnMainQueue).startStrict(next: { isWifi, settings in
            if ChatInputDictationModels.updateGate.set(isWifi: isWifi, settings: settings) {
                ChatInputDictationModels.library.downloadUpdates()
            }
        })
        ChatInputDictationModels.bindDisposable = lists.startStrict(next: { engine, list, all in
            let library = ChatInputDictationModels.library
            let models = list?.models ?? []
            let records = models.map(ChatInputDictationModels.record)
            library.update(records: records)
            var files: [Int64: TelegramMediaFile] = [:]
            for model in models {
                let file = model.file._parse()
                files[file.fileId.id] = file
            }
            library.fetcher = engine.map { ChatInputDictationModelFetcher(engine: $0, files: files) }
            ChatInputDictationModels.boundEngine = engine
            if ChatInputDictationModels.loggedList != records {
                ChatInputDictationModels.loggedList = records
                dictationLog("models list: \(records.count) records\(list == nil ? " (none stored yet)" : "")")
                for record in records {
                    dictationLog("models list: \(record.languages.joined(separator: ",")) v\(record.version) \(record.fileName) \(record.size) bytes")
                }
            }
            // Only with every production account's list known: a list still loading names nothing yet. A line still
            // listed keeps its older file until the new one is in.
            if all.allSatisfy({ $0 != nil }) {
                let lists = all.compactMap { $0 }.flatMap { $0.models.map(ChatInputDictationModels.record) }
                library.prune(keeping: Set(lists.map(\.documentId)), lines: Set(lists.map(\.line)))
            }
            library.downloadUpdates()
        })
    }

    static func record(_ model: CachedTranscriptionModels.Model) -> SpeechModelRecord {
        let file = model.file._parse()
        return SpeechModelRecord(documentId: file.fileId.id, languages: model.languages, version: model.version, size: file.size ?? 0, fileName: file.fileName ?? "\(file.fileId.id).gz")
    }

    private static var idleReleaseWork: DispatchWorkItem?
    private static var memoryWarningObserver: NSObjectProtocol?
    /// The two users of the loaded models, each held until it ends: a dictation, and the message transcriptions'
    /// queue. Flags, not a count: a dictation can end twice (cancelled after it completed), and the queue holds per job
    /// but lets go once it is empty.
    private static var isDictating = false
    private static var isTranscribing = false
    /// Story captions' transcriptions running (each holds once and lets go once), separate from the message queue's
    /// flag so one ending does not release the models under the other.
    private static var storyTranscriptionCount = 0

    private static var isHeld: Bool {
        return ChatInputDictationModels.isDictating || ChatInputDictationModels.isTranscribing || ChatInputDictationModels.storyTranscriptionCount > 0
    }

    /// Whether deleting the downloaded files (Debug Settings) also releases what is loaded: not while something uses it,
    /// since a mapped file outlives its name; the idle release after the use frees it.
    static var releasesLoadedModelsOnDeletion: Bool {
        return !ChatInputDictationModels.isHeld
    }

    /// Debug Settings ▸ Delete Downloaded: every downloaded file goes, and the loaded models with them unless in use.
    public static func deleteDownloaded() {
        if ChatInputDictationModels.releasesLoadedModelsOnDeletion {
            ChatInputDictationModels.store.releaseLoadedModels()
        }
        ChatInputDictationModels.library.deleteAll()
    }

    /// The loaded models will be released after `idleRelease` unless a dictation starts (tests).
    static var isIdleReleaseScheduled: Bool {
        return ChatInputDictationModels.idleReleaseWork != nil
    }

    /// A voice message is being recorded by someone who could dictate: tinylid, Silero VAD, and the pack of
    /// `leadingLanguage` (the last dictation's locale) when tinyasr writes it, are loaded ahead.
    public static func prepare(leadingLanguage: String?) {
        // Most recordings never become a dictation: what is loaded for one goes after `idleRelease` unless one starts
        // (or a message transcription holds it: its end schedules the release).
        ChatInputDictationModels.scheduleIdleReleaseIfUnused()
        let store = ChatInputDictationModels.store
        store.languageIdentifier { _ in
        }
        // Only what is already on the device: a download waits for a dictation that needs it.
        if let leadingLanguage, let pack = ChatInputDictationModels.catalog.pack(for: DictationLanguageLabel.label(forIdentifier: leadingLanguage))?.pack, store.availablePacks.contains(pack) {
            store.recognizerModels(pack) { _ in
            }
        }
    }

    /// Whether a dictation is running: message transcription (`ChatMessageLocalTranscription`) gives way to it.
    public static let dictationActivity = ValuePromise<Bool>(false, ignoreRepeated: true)

    /// A dictation started: what is loaded stays.
    static func dictationStarted() {
        ChatInputDictationModels.isDictating = true
        ChatInputDictationModels.cancelIdleRelease()
        ChatInputDictationModels.dictationActivity.set(true)
    }

    /// A dictation ended (finished, failed or cancelled): the models go after `idleRelease` unless another starts.
    public static func dictationEnded() {
        ChatInputDictationModels.dictationActivity.set(false)
        ChatInputDictationModels.isDictating = false
        ChatInputDictationModels.scheduleIdleReleaseIfUnused()
    }

    /// Whether the message transcriptions' queue has work (from its hold until it is empty): a story's captions
    /// transcription waits for it, as message transcription waits for a dictation.
    public static let messageTranscriptionActivity = ValuePromise<Bool>(false, ignoreRepeated: true)

    /// The message transcriptions' queue uses the models: no idle release meanwhile.
    public static func holdModels() {
        ChatInputDictationModels.isTranscribing = true
        ChatInputDictationModels.cancelIdleRelease()
        ChatInputDictationModels.messageTranscriptionActivity.set(true)
    }

    /// The message transcriptions' queue is empty: the models go after `idleRelease`, unless a dictation holds them or
    /// something holds them again.
    public static func releaseModelsWhenIdle() {
        ChatInputDictationModels.isTranscribing = false
        ChatInputDictationModels.messageTranscriptionActivity.set(false)
        ChatInputDictationModels.scheduleIdleReleaseIfUnused()
    }

    /// A story's captions transcription uses the models: no idle release until it lets go. Main queue.
    public static func holdModelsForStory() {
        ChatInputDictationModels.storyTranscriptionCount += 1
        ChatInputDictationModels.cancelIdleRelease()
    }

    /// A story's captions transcription ended: the models go after `idleRelease` unless something else holds them.
    public static func releaseStoryModelsWhenIdle() {
        ChatInputDictationModels.storyTranscriptionCount = max(0, ChatInputDictationModels.storyTranscriptionCount - 1)
        ChatInputDictationModels.scheduleIdleReleaseIfUnused()
    }

    static func cancelIdleRelease() {
        ChatInputDictationModels.idleReleaseWork?.cancel()
        ChatInputDictationModels.idleReleaseWork = nil
    }

    private static func scheduleIdleReleaseIfUnused() {
        guard !ChatInputDictationModels.isHeld else {
            return
        }
        ChatInputDictationModels.idleReleaseWork?.cancel()
        let work = DispatchWorkItem {
            ChatInputDictationModels.idleReleaseWork = nil
            ChatInputDictationModels.store.releaseLoadedModels()
        }
        ChatInputDictationModels.idleReleaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatInputDictationModels.idleRelease, execute: work)
    }

    private static func observeMemoryWarnings() {
        guard ChatInputDictationModels.memoryWarningObserver == nil else {
            return
        }
        ChatInputDictationModels.memoryWarningObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main, using: { _ in
            ChatInputDictationModels.store.releaseLoadedModels()
        })
    }
}
