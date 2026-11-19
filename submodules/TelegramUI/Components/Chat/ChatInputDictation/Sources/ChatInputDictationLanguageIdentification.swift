import Foundation
import CoreML
import SwiftSignalKit
import TelegramCore
import AccountContext
import ZipArchive

/// Which of the candidate languages the start of the audio is in, by sound alone: the LID Core ML model. The app has no
/// model of its own: the zip for this OS is taken from the `languageid` channel (the source model and its labels) once,
/// compiled on the device and kept in the temporary directory, when a voice message is first recorded. Dictation isn't
/// offered before that.
public enum ChatInputDictationLanguageIdentification {
    /// The candidates' share of the model's probabilities the leading one must have to count.
    public static let minimumShare: Double = 0.75
    /// The model hears exactly this many samples of mono 16 kHz audio: 4 seconds.
    public static let sampleCount = 64000
    /// The model's score for a language no recognizer exists for at which the dictation stops. High: stopping a
    /// dictation that was going well is much worse than writing a few wrong words.
    public static let minimumUnsupportedScore: Double = 0.8

    private struct Model {
        let model: MLModel
        let labels: [String]
    }

    private static let modelPeer = "languageid"

    private static let queue = DispatchQueue(label: "org.telegram.dictation.languageIdentification", qos: .userInitiated)
    // Queue only.
    private static var model: Model?
    private static var isUnavailable = false

    private static let stateLock = NSLock()
    // Under `stateLock`.
    private static var isLoaded = false

    // Main queue.
    private static var isDownloading = false
    private static let downloadDisposable = MetaDisposable()

    #if DEBUG
    /// What each identification found, for the chat to show. Main queue.
    public static var debugResult: ((String) -> Void)?
    #endif

    private static func reportDebugResult(_ text: String) {
        #if DEBUG
        DispatchQueue.main.async {
            ChatInputDictationLanguageIdentification.debugResult?(text)
        }
        #endif
    }

    /// Whether a model is ready to answer: a race waits for its answer only then. Any queue.
    public static var isAvailable: Bool {
        ChatInputDictationLanguageIdentification.stateLock.lock()
        defer {
            ChatInputDictationLanguageIdentification.stateLock.unlock()
        }
        return ChatInputDictationLanguageIdentification.isLoaded
    }

    /// Debug settings: the next voice message recorded downloads it again.
    public static func removeDownloadedModel() {
        ChatInputDictationLanguageIdentification.queue.async {
            ChatInputDictationLanguageIdentification.model = nil
            ChatInputDictationLanguageIdentification.isUnavailable = false
            ChatInputDictationLanguageIdentification.stateLock.lock()
            ChatInputDictationLanguageIdentification.isLoaded = false
            ChatInputDictationLanguageIdentification.stateLock.unlock()
            try? FileManager.default.removeItem(at: ChatInputDictationLanguageIdentification.directory)
        }
    }

    /// Whether the model is on the device. Any queue.
    public static var isDownloaded: Bool {
        return FileManager.default.fileExists(atPath: ChatInputDictationLanguageIdentification.compiledModelURL.path)
    }

    /// Loads the model ahead of the identification, downloading it first when it isn't on the device. Main queue.
    public static func prepare(context: AccountContext) {
        ChatInputDictationLanguageIdentification.queue.async {
            guard ChatInputDictationLanguageIdentification.loadedModel() == nil, !ChatInputDictationLanguageIdentification.isUnavailable else {
                return
            }
            Queue.mainQueue().async {
                ChatInputDictationLanguageIdentification.download(context: context)
            }
        }
    }

    /// `samples`: mono 16 kHz in -1...1, `sampleCount` of them. `supportedLanguages`: the model's labels recognizers
    /// exist for. `completion` runs on the main queue with the candidate identified, nil when none is clearly the one or
    /// there is no model, and the language the speech clearly is in if that is none of `supportedLanguages`.
    public static func identify(_ samples: [Float], candidates: [String], supportedLanguages: Set<String>, completion: @escaping (String?, String?) -> Void) {
        ChatInputDictationLanguageIdentification.queue.async {
            var language: String?
            var unsupportedLanguage: String?
            if let model = ChatInputDictationLanguageIdentification.loadedModel() {
                let start = CFAbsoluteTimeGetCurrent()
                do {
                    let scores = try ChatInputDictationLanguageIdentification.languageScores(samples, model: model)
                    language = ChatInputDictationLanguageIdentification.choose(languageScores: scores, candidates: candidates)
                    unsupportedLanguage = ChatInputDictationLanguageIdentification.unsupportedLanguage(languageScores: scores, supportedLanguages: supportedLanguages)
                    let candidateScores = candidates.map { candidate in
                        "\(candidate) \(String(format: "%.3f", ChatInputDictationLanguageIdentification.score(scores, candidate)))"
                    }
                    let elapsed = String(format: "%.3f", CFAbsoluteTimeGetCurrent() - start)
                    let top = scores.sorted(by: { $0.value > $1.value }).prefix(3).map { "\($0.key) \(String(format: "%.3f", $0.value))" }
                    dictationLog("language identification: \(language ?? "none") in \(elapsed)s, \(candidateScores), model's top \(top)")
                    let total = candidates.reduce(0.0, { $0 + ChatInputDictationLanguageIdentification.score(scores, $1) })
                    let shares = candidates.map { candidate in
                        "\(candidate) \(total > 0.0 ? Int((ChatInputDictationLanguageIdentification.score(scores, candidate) / total * 100.0).rounded()) : 0)%"
                    }
                    ChatInputDictationLanguageIdentification.reportDebugResult("Model: \(language ?? "none")\n\(shares.joined(separator: ", "))")
                } catch {
                    dictationLog("language identification failed: \(error)")
                    ChatInputDictationLanguageIdentification.reportDebugResult("Model failed: \(error.localizedDescription)")
                }
            } else {
                ChatInputDictationLanguageIdentification.reportDebugResult("No model")
            }
            DispatchQueue.main.async {
                completion(language, unsupportedLanguage)
            }
        }
    }

    /// The candidate with at least `minimumShare` of the candidates' probabilities; the model's other classes don't
    /// count.
    public static func choose(languageScores: [String: Double], candidates: [String]) -> String? {
        let scores = candidates.map { ChatInputDictationLanguageIdentification.score(languageScores, $0) }
        let total = scores.reduce(0.0, +)
        guard total > 0.0, let best = scores.indices.max(by: { scores[$0] < scores[$1] }), scores[best] / total >= ChatInputDictationLanguageIdentification.minimumShare else {
            return nil
        }
        return candidates[best]
    }

    /// The language the model is sure of, if that is none of `supportedLanguages`. An empty list means they aren't known.
    public static func unsupportedLanguage(languageScores: [String: Double], supportedLanguages: Set<String>) -> String? {
        guard !supportedLanguages.isEmpty, let best = languageScores.max(by: { $0.value < $1.value }), best.value >= ChatInputDictationLanguageIdentification.minimumUnsupportedScore, best.key != "nospeech", !supportedLanguages.contains(best.key) else {
            return nil
        }
        return best.key
    }

    /// The model's label for a locale identifier.
    public static func modelLabel(_ identifier: String) -> String {
        let language = ChatInputDictationLanguages.languageCode(identifier)
        // Norwegian.
        return language == "nb" ? "no" : language
    }

    private static func score(_ languageScores: [String: Double], _ candidate: String) -> Double {
        return languageScores[ChatInputDictationLanguageIdentification.modelLabel(candidate)] ?? 0.0
    }

    // MARK: - Model

    private static var directory: URL {
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("LID", isDirectory: true)
    }

    private static var compiledModelURL: URL {
        return ChatInputDictationLanguageIdentification.directory.appendingPathComponent("LID.mlmodelc", isDirectory: true)
    }

    private static var labelsURL: URL {
        return ChatInputDictationLanguageIdentification.directory.appendingPathComponent("labels.json")
    }

    /// The file of the channel, and the source model in it. The two share their labels and their answers.
    private static var variant: (fileName: String, sourceName: String) {
        if #available(iOS 26.0, *) {
            return ("LID.zip", "LID.mlpackage")
        } else {
            return ("LID_Legacy.zip", "LID.mlmodel")
        }
    }

    private static func languageScores(_ samples: [Float], model: Model) throws -> [String: Double] {
        var samples = samples
        let count = NSNumber(value: samples.count)
        let probabilities: MLMultiArray = try samples.withUnsafeMutableBytes { bytes in
            let audio = try MLMultiArray(
                dataPointer: bytes.baseAddress!,
                shape: [1, count],
                dataType: .float32,
                strides: [count, 1],
                deallocator: nil
            )
            let input = try MLDictionaryFeatureProvider(dictionary: ["audio": MLFeatureValue(multiArray: audio)])
            let output = try model.model.prediction(from: input)
            guard let probabilities = output.featureValue(for: "probabilities")?.multiArrayValue else {
                throw CocoaError(.coderValueNotFound)
            }
            return probabilities
        }
        guard probabilities.count == model.labels.count else {
            throw CocoaError(.coderInvalidValue)
        }
        var scores: [String: Double] = [:]
        for index in 0 ..< probabilities.count {
            scores[model.labels[index]] = probabilities[index].doubleValue
        }
        return scores
    }

    /// Queue only. From what is on the device, compiling the source model if that hasn't been done.
    private static func loadedModel() -> Model? {
        if let model = ChatInputDictationLanguageIdentification.model {
            return model
        }
        if ChatInputDictationLanguageIdentification.isUnavailable {
            return nil
        }
        let fileManager = FileManager.default
        let start = CFAbsoluteTimeGetCurrent()
        let compiledURL = ChatInputDictationLanguageIdentification.compiledModelURL
        let sourceURL = ChatInputDictationLanguageIdentification.directory.appendingPathComponent(ChatInputDictationLanguageIdentification.variant.sourceName)
        guard fileManager.fileExists(atPath: compiledURL.path) || fileManager.fileExists(atPath: sourceURL.path) else {
            return nil
        }
        do {
            if !fileManager.fileExists(atPath: compiledURL.path) {
                let temporaryURL = try MLModel.compileModel(at: sourceURL)
                try fileManager.moveItem(at: temporaryURL, to: compiledURL)
                try? fileManager.removeItem(at: sourceURL)
                dictationLog("language identification model compiled in \(String(format: "%.2f", CFAbsoluteTimeGetCurrent() - start))s")
            }
            let labels = try JSONDecoder().decode([String].self, from: Data(contentsOf: ChatInputDictationLanguageIdentification.labelsURL))
            let model = Model(model: try MLModel(contentsOf: compiledURL), labels: labels)
            dictationLog("language identification model loaded in \(String(format: "%.2f", CFAbsoluteTimeGetCurrent() - start))s")
            ChatInputDictationLanguageIdentification.model = model
            ChatInputDictationLanguageIdentification.stateLock.lock()
            ChatInputDictationLanguageIdentification.isLoaded = true
            ChatInputDictationLanguageIdentification.stateLock.unlock()
            return model
        } catch {
            // It won't get better in this run of the app; the next one starts from a clean download.
            dictationLog("language identification model failed: \(error)")
            try? fileManager.removeItem(at: ChatInputDictationLanguageIdentification.directory)
            ChatInputDictationLanguageIdentification.isUnavailable = true
            return nil
        }
    }

    // MARK: - Download

    /// Main queue.
    private static func download(context: AccountContext) {
        guard !ChatInputDictationLanguageIdentification.isDownloading else {
            return
        }
        ChatInputDictationLanguageIdentification.isDownloading = true
        let fileName = ChatInputDictationLanguageIdentification.variant.fileName
        dictationLog("language identification model: fetching \(fileName)")

        let signal = context.engine.peers.resolvePeerByName(name: ChatInputDictationLanguageIdentification.modelPeer, referrer: nil, ageLimit: 0)
        |> mapToSignal { result -> Signal<(TelegramMediaFile, EngineMessage)?, NoError> in
            guard case let .result(maybePeer) = result else {
                return .complete()
            }
            guard let peer = maybePeer else {
                dictationLog("language identification model: can't resolve @\(ChatInputDictationLanguageIdentification.modelPeer)")
                return .single(nil)
            }
            dictationLog("language identification model: resolved @\(ChatInputDictationLanguageIdentification.modelPeer) to \(peer.id)")
            return context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peer.id, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 10, fixedCombinedReadStates: nil)
            |> mapToSignal { view -> Signal<(TelegramMediaFile, EngineMessage)?, NoError> in
                if view.0.isLoading {
                    return .complete()
                }
                dictationLog("language identification model: channel has \(view.0.entries.map { $0.message.media.compactMap { ($0 as? TelegramMediaFile)?.fileName ?? "?" } })")
                // The newest post of the file.
                for entry in view.0.entries.reversed() {
                    if let file = entry.message.media.first(where: { ($0 as? TelegramMediaFile)?.fileName == fileName }) as? TelegramMediaFile {
                        return .single((file, EngineMessage(entry.message)))
                    }
                }
                // A channel not seen before reports its empty history as loaded, ahead of its messages: the view goes on.
                return .complete()
            }
        }
        |> take(1)
        |> mapToSignal { fileAndMessage -> Signal<String?, NoError> in
            guard let (file, message) = fileAndMessage else {
                return .single(nil)
            }
            let fetchedData = context.engine.resources.fetch(reference: FileMediaReference.message(message: MessageReference(message._asMessage()), media: file).resourceReference(file.resource), userLocation: .other, userContentType: .file)
            return Signal { subscriber in
                let fetchedDisposable = fetchedData.start()
                let dataDisposable = context.engine.resources.data(resource: EngineMediaResource(file.resource)).start(next: { next in
                    if next.isComplete {
                        subscriber.putNext(next.path)
                        subscriber.putCompletion()
                    }
                })
                return ActionDisposable {
                    fetchedDisposable.dispose()
                    dataDisposable.dispose()
                }
            }
        }
        |> take(1)

        ChatInputDictationLanguageIdentification.downloadDisposable.set((signal
        |> deliverOnMainQueue).startStrict(next: { path in
            ChatInputDictationLanguageIdentification.isDownloading = false
            guard let path else {
                dictationLog("language identification model: no \(fileName)")
                return
            }
            ChatInputDictationLanguageIdentification.queue.async {
                let directory = ChatInputDictationLanguageIdentification.directory
                try? FileManager.default.removeItem(at: directory)
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                guard SSZipArchive.unzipFile(atPath: path, toDestination: directory.path) else {
                    dictationLog("language identification model: can't unzip \(path)")
                    return
                }
                let _ = ChatInputDictationLanguageIdentification.loadedModel()
            }
        }))
    }
}
