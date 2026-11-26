import Foundation

/// The dictation's model files and the models loaded from them. Loads on its own queue, once; keeps at most one
/// tinyasr pack loaded (a pack is ~46 MB once loaded, its int4 weights kept int4), since a dictation uses one at a time.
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

    /// Where the files are now: read at every load, so files that arrive later (downloads) are found.
    public var locations: Locations {
        return self.locationsProvider()
    }

    private let queue = DispatchQueue(label: "org.telegram.dictation.models", qos: .userInitiated)
    // Queue only.
    private var languageIdentifierModel: TinyLIDModel?
    /// Each loaded pack with the file it was loaded from: a replaced file (an update) loads anew.
    private var recognizerModels: [TinyASRPack: (url: URL, models: TinyASRModels)] = [:]

    public init(locations: @escaping () -> Locations, log: ((String) -> Void)? = nil) {
        self.locationsProvider = locations
        self.log = log
    }

    /// Fixed files (tests).
    public convenience init(locations: Locations, log: ((String) -> Void)? = nil) {
        self.init(locations: { locations }, log: log)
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
            if self.languageIdentifierModel == nil, let url = self.locations.languageIdentifier, DictationModelStore.exists(url) {
                let start = CFAbsoluteTimeGetCurrent()
                if let data = try? Data(contentsOf: url, options: .mappedIfSafe), let model = TinyLIDModel(data: data) {
                    self.languageIdentifierModel = model
                    self.log?("models: loaded \(url.lastPathComponent) in \(DictationModelStore.milliseconds(since: start)) ms")
                } else {
                    self.log?("models: can't load \(url.lastPathComponent)")
                    self.refused?(url)
                }
            }
            completion(self.languageIdentifierModel)
        }
    }

    /// `pack`, loaded on first use (releasing another pack); nil when its files aren't there or don't load.
    /// `completion` runs on the store's queue.
    public func recognizerModels(_ pack: TinyASRPack, completion: @escaping (TinyASRModels?) -> Void) {
        self.queue.async {
            let locations = self.locations
            if let loaded = self.recognizerModels[pack], loaded.url == locations.packs[pack] {
                completion(loaded.models)
                return
            }
            guard let url = locations.packs[pack], DictationModelStore.exists(url), let vadURL = locations.voiceActivity, DictationModelStore.exists(vadURL) else {
                self.log?("models: no \(pack.name) on the device")
                completion(nil)
                return
            }
            // At most one pack: let go of the other (or the replaced file's) before the new one doubles the memory. A
            // stream still running on it keeps its own reference, freed when it ends.
            self.recognizerModels = [:]
            let start = CFAbsoluteTimeGetCurrent()
            do {
                let asr = try Data(contentsOf: url, options: .mappedIfSafe)
                let vad = try Data(contentsOf: vadURL, options: .mappedIfSafe)
                let models = try TinyASRModels(asr: asr, vad: vad, threads: DictationDeviceCapability.tinyASRThreads)
                self.recognizerModels[pack] = (url, models)
                self.loaded?(url, models.languages)
                self.log?("models: loaded \(pack.name) in \(DictationModelStore.milliseconds(since: start)) ms, \(models.threads) threads")
                completion(models)
            } catch {
                self.log?("models: can't load \(pack.name): \(error)")
                self.refused?(url)
                completion(nil)
            }
        }
    }

    /// Lets go of every loaded model (a memory warning, or the dictation has been idle).
    public func releaseLoadedModels() {
        self.queue.async {
            if self.languageIdentifierModel != nil || !self.recognizerModels.isEmpty {
                self.log?("models: released")
            }
            self.languageIdentifierModel = nil
            self.recognizerModels = [:]
        }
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
