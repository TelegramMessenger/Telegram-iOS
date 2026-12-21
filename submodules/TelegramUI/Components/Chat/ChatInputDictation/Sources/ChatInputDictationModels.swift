import Foundation
import UIKit
import Metal
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramUIPreferences
import ChatInputDictationEngine
import ChatInputDictationGPU

private final class ChatInputDictationGPUBundleMarker {
}

/// The dictation's models: tinylid, Silero VAD and the tinyasr packs, which come from the server
/// (`messages.getTranscriptionModels`, `docs/superpowers/specs/2026-11-16-tinyasr-server-models-design.md`). No build
/// embeds them. Main queue.
public enum ChatInputDictationModels {
    /// App config: when present, dictation is off entirely (both Rust libraries abort the app on a bug).
    public static let killswitchKey = "ios_killswitch_disable_dictation"

    /// App config (any value): no GPU encoder; whole-file passes encode on the CPU as before. Dictation and messages go
    /// on.
    public static let gpuEncoderKillswitchKey = "ios_killswitch_disable_speech_gpu"

    private static let gpuEncoderEnabledKey = "ChatInputDictation.gpuEncoderEnabled"

    /// Debug Settings ▸ "Speech: GPU" (on unless turned off there): tinyasr's GPU encoder and tinylid's GPU classifier.
    public static var gpuEncoderEnabled: Bool {
        get {
            return UserDefaults.standard.object(forKey: ChatInputDictationModels.gpuEncoderEnabledKey) as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: ChatInputDictationModels.gpuEncoderEnabledKey)
        }
    }

    private static let retranscribesEveryTimeKey = "ChatInputDictation.retranscribesEveryTime"

    /// Debug Settings ▸ "Speech: Re-transcribe Every Time" (off unless turned on there): every open of a voice or video
    /// message's transcription transcribes it anew on the device, ignoring the text stored on the message, to time the
    /// device's path (`LocalTranscriptionWay.remakes`'s `forcedOnDevice`).
    public static var retranscribesEveryTime: Bool {
        get {
            return UserDefaults.standard.bool(forKey: ChatInputDictationModels.retranscribesEveryTimeKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: ChatInputDictationModels.retranscribesEveryTimeKey)
        }
    }

    /// A release build's speech log line (`dictationLog`, the messages' `transcriptionLog`; debug builds `NSLog` them):
    /// only while "Speech: Re-transcribe Every Time" times the device's path, and only to stdout, which `devicectl device
    /// process launch --console` streams; nothing reaches the system log or a file. The lines hold no transcribed words.
    public static func releaseTimingLog(_ line: @autoclosure () -> String) {
        guard ChatInputDictationModels.retranscribesEveryTime else {
            return
        }
        // The time of day to the millisecond, as NSLog stamps a debug build's lines.
        var now = timeval()
        gettimeofday(&now, nil)
        var seconds = now.tv_sec
        var parts = tm()
        localtime_r(&seconds, &parts)
        let stamp = String(format: "%02d:%02d:%02d.%03d", Int(parts.tm_hour), Int(parts.tm_min), Int(parts.tm_sec), Int(now.tv_usec / 1000))
        fputs(stamp + " " + line() + "\n", stdout)
        fflush(stdout)
    }

    /// The GPU encoder's shaders (`TinyASRGPU.metallib` in the `ChatInputDictationGPUShaders` bundle).
    static let gpuLibraryURL: URL? = {
        let mainBundle = Bundle(for: ChatInputDictationGPUBundleMarker.self)
        guard let path = mainBundle.path(forResource: "ChatInputDictationGPUShaders", ofType: "bundle"), let bundle = Bundle(path: path) else {
            return nil
        }
        return TinyASRGPUSupport.libraryURL(in: bundle)
    }()

    /// This device runs the GPU encoder (`TinyASRGPUSupport`: iOS 26, a Metal 4 GPU, not on a Mac) and the app has its
    /// shaders. Any queue.
    public static let gpuSupported: Bool = {
        guard ChatInputDictationModels.gpuLibraryURL != nil, let device = MTLCreateSystemDefaultDevice() else {
            return false
        }
        return TinyASRGPUSupport.isSupported(device: device)
    }()

    /// The encoder of `context`'s whole-file passes (its voice and video messages, a dictation's pass at the stop): the
    /// GPU's on a device that runs it, with no killswitch in the account's app config and the Debug switch on; else
    /// tinyasr's own, with why (each pass logs it). A live dictation never uses the GPU. Main queue.
    public static func fileEncoder(context: AccountContext) -> FilePassEncoder {
        if !ChatInputDictationModels.gpuEncoderEnabled {
            return .own(reason: "Debug Settings: Speech: GPU off")
        }
        if context.getAppConfigValue(ChatInputDictationModels.gpuEncoderKillswitchKey) != nil {
            return .own(reason: "\(ChatInputDictationModels.gpuEncoderKillswitchKey)")
        }
        if !ChatInputDictationModels.gpuSupported {
            return .own(reason: ChatInputDictationModels.gpuLibraryURL == nil ? "no GPU shaders in the app" : "no Metal 4 GPU path on this device")
        }
        return .host
    }

    /// tinylid's classification of `context`'s voice and video messages (and story captions): the GPU's under the same
    /// conditions as the GPU encoder (`fileEncoder`: the device, the killswitch, Debug Settings ▸ "Speech: GPU"), its
    /// clear-cut answers taken; else tinylid's CPU, with why (the verdict's log line). A dictation's tinylid never uses
    /// the GPU (the user, 2026-12-03: "Messages only for now"). Main queue.
    public static func languageClassification(context: AccountContext) -> FilePassEncoder {
        return ChatInputDictationModels.fileEncoder(context: context)
    }

    private static var foregroundDisposable: Disposable?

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
        // The files changed (a download landed, a prune): the speech settings redraw (the review of phase 2: a
        // background update that landed left "Update" shown).
        library.filesChanged = {
            ChatInputDictationModels.filesChangedPipe.putNext(Void())
        }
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

    private static let filesChangedPipe = ValuePipe<Void>()

    /// The downloaded files changed (on the main queue): a download landed, a file was pruned, deleted or refused.
    public static var filesChanged: Signal<Void, NoError> {
        return ChatInputDictationModels.filesChangedPipe.signal()
    }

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
        // LATENCY PROBE (temporary): tinyasr's stage profile (patch 0004), which it reads once at its first use, so set
        // before any model loads (`-SpeechLatencyProbeTinyASR YES`, with "Speech: Re-transcribe Every Time" on).
        if ChatInputDictationModels.retranscribesEveryTime && UserDefaults.standard.bool(forKey: "SpeechLatencyProbeTinyASR") {
            setenv("TINYASR_PROFILE", "1", 1)
            setenv("TINYASR_TIMELINE", "1", 1)
        }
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
        store.loaded = { url, codes in
            library.noteLanguages(codes, ofFileAt: url)
        }
        // The GPU encoder of a pack's file, for the passes that ask for it (`fileEncoder`): made at the pack's first such
        // pass, built in the background meanwhile, let go with the pack's models.
        store.hostEncoderMaker = { packURL in
            guard ChatInputDictationModels.gpuSupported, let libraryURL = ChatInputDictationModels.gpuLibraryURL else {
                return nil
            }
            return TinyASRGPUEncoder.make(packURL: packURL, libraryURL: libraryURL, log: { line in
                dictationLog(line)
            })
        }
        // tinylid's GPU classifier for a message's verdict (`languageClassification`): made with tinylid's file at the
        // first message that asks for it (at the tap, `loadAhead`), built in the background meanwhile, let go with it.
        store.languageClassifierMaker = { fileURL in
            guard ChatInputDictationModels.gpuSupported, let libraryURL = ChatInputDictationModels.gpuLibraryURL else {
                return nil
            }
            return TinyLIDGPUClassifier.make(fileURL: fileURL, libraryURL: libraryURL, log: { line in
                dictationLog(line)
            })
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

    /// Whether the list offers on-device speech: tinylid, Silero VAD and at least one tinyasr model (the guide of
    /// 2026-11-24, §2.1; every dictation needs the first two, which download when a dictation starts). Any queue.
    public static var isAvailable: Bool {
        return ChatInputDictationModels.catalog.offersSpeech
    }

    /// A language model this device runs is on it (`SpeechModelLibrary.hasDownloadedPack`): its languages are the
    /// person's too, so dictation is offered (the user, 2026-11-26). Any queue.
    public static var hasDownloadedPack: Bool {
        return DictationDeviceCapability.supportsTinyASR && ChatInputDictationModels.library.hasDownloadedPack
    }

    /// The `speech_to_text` app config key (the guide's §2.1): `enabled` (absent too), `premium`, `disabled`.
    public static func speechToTextAllows(context: AccountContext) -> Bool {
        return SpeechToTextGate(appConfigValue: context.getAppConfigValue(SpeechToTextGate.appConfigKey)).allows(isPremium: context.isPremium)
    }

    /// Whether on-device speech is there at all (the guide: an empty list means none): the list, the `speech_to_text`
    /// gate, a device that runs tinyasr, no killswitch. The speech settings are shown only then. Main queue.
    public static func isOfferedOnDevice(context: AccountContext) -> Bool {
        return ChatInputDictationModels.isAvailable && ChatInputDictationModels.speechToTextAllows(context: context) && DictationDeviceCapability.supportsTinyASR && context.getAppConfigValue(ChatInputDictationModels.killswitchKey) == nil
    }

    /// When the list in use was fetched, and when the hourly check last asked for it (Unix seconds). Main queue.
    private static var listFetchedAt: Int32?
    private static var listLastAskedAt: Int32?

    /// tinylid is about to run (a dictation, a voice message): the list is asked for again when it is an hour old or more
    /// (the guide's §2.3), at most once an hour, so a newer tinylid is seen and downloads at once, on any network
    /// (`SpeechModelLibrary.downloadUpdates`). Main queue.
    public static func languageIdentifierWillRun() {
        let now = Int32(Date().timeIntervalSince1970)
        let last = [ChatInputDictationModels.listFetchedAt, ChatInputDictationModels.listLastAskedAt].compactMap { $0 }.max()
        guard let engine = ChatInputDictationModels.boundEngine, SpeechModelListCheck.isDueBeforeLanguageIdentification(fetchedAt: last, now: now) else {
            return
        }
        ChatInputDictationModels.listLastAskedAt = now
        dictationLog("models: the list is an hour old or more as tinylid is about to run: asking for it again")
        engine.messages.requestTranscriptionModelsRefresh()
    }

    /// The speech settings (Settings ▸ Data and Storage ▸ Speech to Text), kept current by `bind`. Any queue (bubbles
    /// read it while laying out).
    public static var speechSettings: SpeechRecognitionSettings {
        return ChatInputDictationModels.speechSettingsValue.with { $0 }
    }
    private static let speechSettingsValue = Atomic<SpeechRecognitionSettings>(value: SpeechRecognitionSettings.defaultSettings)
    private static var settingsDisposable: Disposable?

    private static var bindDisposable: Disposable?
    private static var updatesDisposable: Disposable?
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
                // with the store's maker, an arm on the GPU encoder too (off with the Debug switch)
                let hostEncoder = ChatInputDictationModels.gpuEncoderEnabled ? ChatInputDictationModels.store.hostEncoderMaker?(pack.value) : nil
                say("TinyASRBenchmark: \(pack.key.name), clip \(clipURL.lastPathComponent), performance cores \(DictationDeviceCapability.tinyASRThreads), GPU encoder \(hostEncoder == nil ? "no" : "yes")")
                TinyASRBenchmark.run(asr: asr, vad: vadData, samples: samples, language: "ru", threads: DictationDeviceCapability.tinyASRThreads, beam: DictationDeviceCapability.beamWidth, rounds: 3, streamSeconds: 20.0, paced: true, hostEncoder: hostEncoder, log: say)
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
        // The GPU encoder runs only while the app is in front (iOS refuses a background app's GPU work): its calls go
        // to the CPU otherwise.
        ChatInputDictationModels.foregroundDisposable = (sharedContext.applicationBindings.applicationInForeground
        |> deliverOnMainQueue).startStrict(next: { inForeground in
            TinyASRGPUEncoder.isAppInFront = inForeground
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
            ChatInputDictationModels.listFetchedAt = list?.fetchedAt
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
