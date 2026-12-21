import Foundation

/// The dictation's model files and the models loaded from them. Loads on its own queue, once (a message's tap may start
/// its pack's load beside the queue, `startLoading`); keeps at most one tinyasr pack loaded (a pack is ~46 MB once
/// loaded, its int4 weights kept int4), since a dictation uses one at a time.
/// Packs load with the device's threads (`DictationDeviceCapability.tinyASRThreads`).
/// Streams keep their own reference to the pack they run on, so releasing never pulls one from under a dictation.
public final class DictationModelStore {
    public struct Locations {
        public var languageIdentifier: URL?
        public var voiceActivity: URL?
        public var packs: [TinyASRPack: URL]

        public init(languageIdentifier: URL? = nil, voiceActivity: URL? = nil, packs: [TinyASRPack: URL] = [:]) {
            self.languageIdentifier = languageIdentifier
            self.voiceActivity = voiceActivity
            self.packs = packs
        }
    }

    private let locationsProvider: () -> Locations
    public let log: ((String) -> Void)?
    /// A file that is there but won't load (the library refuses it). Called on the store's queue.
    public var refused: ((URL) -> Void)?
    /// A pack's file loaded, with the codes it names (`TinyASRModels.languages`, the guide's §3.1): for the library to
    /// keep (`SpeechModelLibrary.noteLanguages`). Called on the store's queue, once a load.
    public var loaded: ((URL, [String]) -> Void)?
    /// A pack's file is about to load on the store's queue (not one loaded ahead, `startLoading`). Tests.
    public var willLoad: ((URL) -> Void)?

    /// Where the files are now: read at every load, so files that arrive later (downloads) are found.
    public var locations: Locations {
        return self.locationsProvider()
    }

    private let queue = DispatchQueue(label: "org.telegram.dictation.models", qos: .userInitiated)
    // Queue only.
    private var languageIdentifierModel: TinyLIDModel?
    /// The file `languageIdentifierModel` was loaded from: a replaced file (an update) loads anew, as a pack's does.
    private var languageIdentifierURL: URL?
    /// Each loaded pack with the file it was loaded from: a replaced file (an update) loads anew.
    private var recognizerModels: [TinyASRPack: (url: URL, models: TinyASRModels)] = [:] {
        didSet {
            self.aheadLock.lock()
            self.packsLoaded = self.recognizerModels.count
            self.aheadLock.unlock()
        }
    }
    // `hostLock` only: the host's parts are made from the files alone, at the tap (`startHostBuilds`) or at the models'
    // first ask, whichever comes first.
    private let hostLock = NSLock()
    /// The tinylid file's host classifier (nil kept when the maker had none).
    private var languageClassifiers: [URL: TinyLIDHostClassifier?] = [:]

    /// A pack's load started at a message's tap (`startLoading`), off the queue, beside tinylid's: the queue's next ask
    /// for that file takes it (waiting for it if it runs still). One behind the other on the queue put the pack's load
    /// after the verdict (2026-12-04, the MacBook Neo, files not cached: 37 ms).
    private final class AheadLoad: @unchecked Sendable {
        let pack: TinyASRPack
        let url: URL
        let done = DispatchGroup()
        // set before `done` is left
        var result: Result<TinyASRModels, Error>?
        var milliseconds = 0

        init(pack: TinyASRPack, url: URL) {
            self.pack = pack
            self.url = url
        }
    }
    // `aheadLock` only.
    private let aheadLock = NSLock()
    private var aheadLoad: AheadLoad?
    /// `recognizerModels.count`, for `startLoading` off the queue.
    private var packsLoaded = 0
    /// The queue is loading a pack itself: a tap then starts no load beside it (it would never be taken).
    private var queueLoading = false

    /// How many tinyasr packs stay loaded at once: one for dictation and messages; live captions keep two (speakers in
    /// languages of different packs), letting go of the least recently asked for.
    public let maximumPacks: Int
    // Queue only: the loaded packs, the least recently asked for first.
    private var packOrder: [TinyASRPack] = []

    public init(locations: @escaping () -> Locations, maximumPacks: Int = 1, log: ((String) -> Void)? = nil) {
        self.locationsProvider = locations
        self.maximumPacks = max(1, maximumPacks)
        self.log = log
    }

    /// Fixed files (tests).
    public convenience init(locations: Locations, maximumPacks: Int = 1, log: ((String) -> Void)? = nil) {
        self.init(locations: { locations }, maximumPacks: maximumPacks, log: log)
    }

    /// Whether tinylid's model is on the device. Any queue.
    public var isLanguageIdentifierAvailable: Bool {
        return DictationModelStore.exists(self.locations.languageIdentifier)
    }

    /// Whether Silero VAD's model is on the device. Any queue.
    public var isVoiceActivityAvailable: Bool {
        return DictationModelStore.exists(self.locations.voiceActivity)
    }

    /// tinylid and the VAD: what every dictation needs, so what offering dictation needs. Any queue.
    public var isLanguageChoiceAvailable: Bool {
        return self.isLanguageIdentifierAvailable && self.isVoiceActivityAvailable
    }

    /// The packs on the device (with the voice activity model they all need). Any queue.
    public var availablePacks: Set<TinyASRPack> {
        guard DictationModelStore.exists(self.locations.voiceActivity) else {
            return []
        }
        return Set(self.locations.packs.filter { DictationModelStore.exists($0.value) }.map(\.key))
    }

    /// The packs loaded now. Any queue.
    public var loadedPacks: Set<TinyASRPack> {
        return self.queue.sync {
            Set(self.recognizerModels.keys)
        }
    }

    /// tinylid's model, loaded on first use; nil when there is none. `completion` runs on the store's queue.
    public func languageIdentifier(completion: @escaping (TinyLIDModel?) -> Void) {
        self.queue.async {
            if let url = self.locations.languageIdentifier, self.languageIdentifierModel == nil || self.languageIdentifierURL != url, DictationModelStore.exists(url) {
                let start = CFAbsoluteTimeGetCurrent()
                if let data = try? Data(contentsOf: url, options: .mappedIfSafe), let model = TinyLIDModel(data: data) {
                    self.languageIdentifierModel = model
                    self.languageIdentifierURL = url
                    // one made at the tap for this file stays; any other file's goes
                    self.hostLock.lock()
                    self.languageClassifiers = self.languageClassifiers.filter { $0.key == url }
                    self.hostLock.unlock()
                    self.log?("models: loaded \(url.lastPathComponent) in \(DictationModelStore.milliseconds(since: start)) ms")
                } else {
                    self.log?("models: can't load \(url.lastPathComponent)")
                    self.refused?(url)
                }
            }
            completion(self.languageIdentifierModel)
        }
    }

    /// Starts loading `pack` now, off the store's queue, so it loads beside tinylid (a message's tap, `MessageTranscriber
    /// .loadAhead`); the queue's next `recognizerModels` for its file takes it. Only when no pack is loaded or loading
    /// (at most one pack in memory) and its files are on the device. Any queue.
    public func startLoading(_ pack: TinyASRPack) {
        let locations = self.locations
        guard let url = locations.packs[pack], DictationModelStore.exists(url), let vadURL = locations.voiceActivity, DictationModelStore.exists(vadURL) else {
            return
        }
        self.aheadLock.lock()
        guard self.packsLoaded == 0, self.aheadLoad == nil, !self.queueLoading else {
            self.aheadLock.unlock()
            return
        }
        let load = AheadLoad(pack: pack, url: url)
        load.done.enter()
        self.aheadLoad = load
        self.aheadLock.unlock()
        DispatchQueue.global(qos: .userInitiated).async {
            let start = CFAbsoluteTimeGetCurrent()
            do {
                let asr = try Data(contentsOf: url, options: .mappedIfSafe)
                let vad = try Data(contentsOf: vadURL, options: .mappedIfSafe)
                load.result = .success(try TinyASRModels(asr: asr, vad: vad, threads: DictationDeviceCapability.tinyASRThreads))
            } catch {
                load.result = .failure(error)
            }
            load.milliseconds = DictationModelStore.milliseconds(since: start)
            self.log?("models: \(pack.name) loaded ahead in \(load.milliseconds) ms")
            load.done.leave()
        }
    }

    /// `pack`, loaded on first use (releasing another pack); nil when its files aren't there or don't load.
    /// `completion` runs on the store's queue.
    public func recognizerModels(_ pack: TinyASRPack, completion: @escaping (TinyASRModels?) -> Void) {
        self.queue.async {
            let locations = self.locations
            if let loaded = self.recognizerModels[pack], loaded.url == locations.packs[pack] {
                self.packOrder.removeAll(where: { $0 == pack })
                self.packOrder.append(pack)
                completion(loaded.models)
                return
            }
            guard let url = locations.packs[pack], DictationModelStore.exists(url), let vadURL = locations.voiceActivity, DictationModelStore.exists(vadURL) else {
                self.log?("models: no \(pack.name) on the device")
                completion(nil)
                return
            }
            // At most `maximumPacks`: let go of the least recently asked for (and this pack's replaced file) before the
            // new one adds its memory. A stream still running on one keeps its own reference, freed when it ends. Their
            // host encoders go too (a pass running on one keeps its own).
            self.recognizerModels[pack] = nil
            self.packOrder.removeAll(where: { $0 == pack })
            while self.recognizerModels.count >= self.maximumPacks, let oldest = self.packOrder.first {
                self.packOrder.removeFirst()
                self.recognizerModels[oldest] = nil
            }
            // the packs still loaded keep theirs; one made at the tap for this file stays
            let stillLoaded = self.recognizerModels
            self.hostLock.lock()
            self.hostEncoders = self.hostEncoders.filter { entry in
                if entry.key == pack {
                    return entry.value.url == url
                }
                return stillLoaded[entry.key]?.url == entry.value.url
            }
            self.hostLock.unlock()
            // a load started at the tap: this file's is taken (waited for if it runs still); another's is dropped. Else
            // the queue loads it, and no tap starts another meanwhile.
            self.aheadLock.lock()
            let ahead = self.aheadLoad
            self.aheadLoad = nil
            self.queueLoading = true
            self.aheadLock.unlock()
            defer {
                self.aheadLock.lock()
                self.queueLoading = false
                self.aheadLock.unlock()
            }
            let start = CFAbsoluteTimeGetCurrent()
            do {
                let models: TinyASRModels
                let how: String
                if let ahead, ahead.pack == pack, ahead.url == url {
                    ahead.done.wait()
                    models = try ahead.result!.get()
                    how = "\(ahead.milliseconds) ms, ahead (waited \(DictationModelStore.milliseconds(since: start)) ms)"
                } else {
                    self.willLoad?(url)
                    let asr = try Data(contentsOf: url, options: .mappedIfSafe)
                    let vad = try Data(contentsOf: vadURL, options: .mappedIfSafe)
                    models = try TinyASRModels(asr: asr, vad: vad, threads: DictationDeviceCapability.tinyASRThreads)
                    how = "\(DictationModelStore.milliseconds(since: start)) ms"
                }
                self.recognizerModels[pack] = (url, models)
                self.packOrder.append(pack)
                self.loaded?(url, models.languages)
                self.log?("models: loaded \(pack.name) in \(how), \(models.threads) threads")
                completion(models)
            } catch {
                self.log?("models: can't load \(pack.name): \(error)")
                self.refused?(url)
                completion(nil)
            }
        }
    }

    /// Lets go of every loaded model (a memory warning, or the dictation has been idle), and the loaded pack's host
    /// encoder.
    public func releaseLoadedModels() {
        self.queue.async {
            if self.languageIdentifierModel != nil || !self.recognizerModels.isEmpty {
                self.log?("models: released")
            }
            self.languageIdentifierModel = nil
            self.languageIdentifierURL = nil
            self.recognizerModels = [:]
            self.packOrder = []
            self.hostLock.lock()
            self.languageClassifiers = [:]
            self.hostEncoders = [:]
            self.hostLock.unlock()
            // a load started at the tap and not taken: its models go when it ends
            self.aheadLock.lock()
            self.aheadLoad = nil
            self.aheadLock.unlock()
        }
    }

    /// Makes the host's parts (the GPU's tinylid classifier, `pack`'s encoder) now, from the files alone, so their
    /// builds run beside the models' loads instead of after them; the models' first asks (`languageClassifier()`,
    /// `hostEncoder(for:)`) then take these. Only for files on the device; a later file of either gets its own. Any
    /// queue; the makers return at once (they build on their own queues).
    public func startHostBuilds(classifier: Bool = true, pack: TinyASRPack?) {
        let locations = self.locations
        if classifier, let url = locations.languageIdentifier, DictationModelStore.exists(url) {
            let _ = self.classifier(for: url)
        }
        if let pack, let url = locations.packs[pack], DictationModelStore.exists(url) {
            let _ = self.encoder(for: pack, url: url)
        }
    }

    /// The host encoder made already for `pack`'s current file (at the tap, `startHostBuilds`, or by a load), without
    /// loading anything: a message begins its pass on it as its audio arrives, so it prepares meanwhile. Any queue.
    public func hostEncoderMade(for pack: TinyASRPack) -> TinyASRHostEncoder? {
        guard let url = self.locations.packs[pack] else {
            return nil
        }
        self.hostLock.lock()
        defer {
            self.hostLock.unlock()
        }
        guard let made = self.hostEncoders[pack], made.url == url else {
            return nil
        }
        return made.encoder
    }

    /// The classifier for a tinylid file: the one made already, else a new one (the only one kept).
    private func classifier(for url: URL) -> TinyLIDHostClassifier? {
        guard let maker = self.languageClassifierMaker else {
            return nil
        }
        self.hostLock.lock()
        defer {
            self.hostLock.unlock()
        }
        if let made = self.languageClassifiers[url] {
            return made
        }
        let classifier = maker(url)
        self.languageClassifiers = [url: classifier]
        self.log?("models: tinylid \(classifier == nil ? "has no host classifier" : "host classifier made")")
        return classifier
    }

    /// The encoder for a pack's file: the one made already, else a new one (the only one kept).
    private func encoder(for pack: TinyASRPack, url: URL) -> TinyASRHostEncoder? {
        guard let maker = self.hostEncoderMaker else {
            return nil
        }
        self.hostLock.lock()
        defer {
            self.hostLock.unlock()
        }
        if let made = self.hostEncoders[pack], made.url == url {
            return made.encoder
        }
        let encoder = maker(url)
        self.hostEncoders = [pack: (url, encoder)]
        self.log?("models: \(pack.name) \(encoder == nil ? "has no host encoder" : "host encoder made")")
        return encoder
    }

    private let classifierMakerLock = NSLock()
    private var classifierMaker: ((URL) -> TinyLIDHostClassifier?)?

    /// Makes the host classifier for a tinylid file (the app's GPU); nil, or a maker answering nil: none. Called on the
    /// store's queue, once for each tinylid file loaded.
    public var languageClassifierMaker: ((URL) -> TinyLIDHostClassifier?)? {
        get {
            self.classifierMakerLock.lock()
            defer {
                self.classifierMakerLock.unlock()
            }
            return self.classifierMaker
        }
        set {
            self.classifierMakerLock.lock()
            self.classifierMaker = newValue
            self.classifierMakerLock.unlock()
        }
    }

    /// The host classifier for the loaded tinylid file, for a message's verdict (`TinyLIDModel.predict(_:exact:host:
    /// accept:)`; never a dictation's): made at the first ask, kept with tinylid, let go with it (`releaseLoadedModels`,
    /// another file). Nil when there is no maker or tinylid isn't loaded. Call it on the store's queue (in a
    /// `languageIdentifier` completion).
    public func languageClassifier() -> TinyLIDHostClassifier? {
        dispatchPrecondition(condition: .onQueue(self.queue))
        guard self.languageIdentifierModel != nil, let url = self.languageIdentifierURL else {
            return nil
        }
        return self.classifier(for: url)
    }

    private let makerLock = NSLock()
    private var maker: ((URL) -> TinyASRHostEncoder?)?

    /// Makes the host encoder for a pack's file (the app's GPU encoder); nil, or a maker answering nil: none. Called
    /// on the store's queue, once for each pack file loaded.
    public var hostEncoderMaker: ((URL) -> TinyASRHostEncoder?)? {
        get {
            self.makerLock.lock()
            defer {
                self.makerLock.unlock()
            }
            return self.maker
        }
        set {
            self.makerLock.lock()
            self.maker = newValue
            self.makerLock.unlock()
        }
    }

    /// The pack's host encoder, for its file (nil kept when the maker had none). `hostLock` only.
    private var hostEncoders: [TinyASRPack: (url: URL, encoder: TinyASRHostEncoder?)] = [:]

    /// The host encoder for `pack`'s loaded file, for its whole-file passes (`TinyASRFile(…encoder:)`; never a live
    /// session): made at the first ask (or at the tap, `startHostBuilds`), kept with the pack's models, let go with them
    /// (`releaseLoadedModels`, another pack, another file of it). Nil when there is no maker or `pack` isn't loaded. Call
    /// it on the store's queue (in a `recognizerModels` completion).
    public func hostEncoder(for pack: TinyASRPack) -> TinyASRHostEncoder? {
        dispatchPrecondition(condition: .onQueue(self.queue))
        guard let loaded = self.recognizerModels[pack] else {
            return nil
        }
        return self.encoder(for: pack, url: loaded.url)
    }

    private static func exists(_ url: URL?) -> Bool {
        guard let url else {
            return false
        }
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func milliseconds(since start: CFAbsoluteTime) -> Int {
        return Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
    }
}
