import Foundation
import CryptoKit
import SwiftSignalKit
import TelegramCore

/// Opus DRED's weights, for group and 1:1 calls: libopus's neural weights, which libopus is built without (tgcalls
/// `group/GroupOpusDred.h`). They are a model file the server lists (`messages.getVoipModels`), downloaded on first
/// need and kept in `directory` under their sha256, and are only ever used once their size and sha256 match the pinned
/// ones.
///
/// A group call never waits for them for more than its start timeout (4 s in the app): one that starts without cached
/// weights waits that long at most and then starts without DRED, while the download goes on for the next call. A 1:1
/// call never waits (`prefetch`). A failed or refused download is tried again by the next call. Test:
/// `OpusDredWeightsLoaderTests`.
final class OpusDredWeightsLoader {
    struct Expected: Equatable {
        let size: Int
        /// Lowercase hex.
        let sha256: String

        /// `//third-party/opus:opus_dnn_weights` for libopus 1.6.1: a library and a blob of another Opus release do
        /// not fit together.
        static let opus161 = Expected(size: 1998208, sha256: "f4aed08a74ad36089194989e17514f0d9cd17ecde4d5c866470ea764387a84c8")
    }

    private let directory: URL
    private let expected: Expected

    private let lock = NSLock()
    private var weights: Data?
    // The running download: its disposable and its outcome (the weights, or nil when it failed or was refused).
    private var download: (disposable: MetaDisposable, outcome: Promise<Data?>)?
    // A call has waited its whole timeout for a download that did not come (it hangs): no later call of this session
    // waits again; they start at once without DRED, and the first after a download lands has the weights.
    private var waitedInVain = false

    private let log: (String) -> Void

    /// `log`: the download's outcome (the app's call log; tests have no Logger).
    init(directory: URL, expected: Expected, log: @escaping (String) -> Void = { _ in }) {
        self.directory = directory
        self.expected = expected
        self.log = log
    }

    private var fileURL: URL {
        return self.directory.appendingPathComponent("opus-dnn-weights-\(self.expected.sha256).bin")
    }

    private func matches(_ data: Data) -> Bool {
        guard data.count == self.expected.size else {
            return false
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == self.expected.sha256
    }

    /// The weights if they are here (in memory, or a matching file), without downloading.
    func cachedWeights() -> Data? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if let weights = self.weights {
            return weights
        }
        guard let data = try? Data(contentsOf: self.fileURL, options: .alwaysMapped), self.matches(data) else {
            return nil
        }
        self.weights = data
        return data
    }

    /// For a call that is starting: the cached weights at once, or the download's outcome if it comes within `timeout`
    /// seconds (nil at once when the download fails), else nil at `timeout`, the download going on. With none running,
    /// this call's `fetch` starts one: it downloads the blob's bytes and completes (nil when it could not), through the
    /// call's own account. Once a call has waited in vain, later ones get nil at once (`waitedInVain`).
    func weightsForCallStart(timeout seconds: Double, fetch: @escaping () -> Signal<Data?, NoError>) -> Signal<Data?, NoError> {
        if let weights = self.cachedWeights() {
            return .single(weights)
        }
        let outcome = self.startDownloadIfNeeded(fetch: fetch)
        self.lock.lock()
        let waitedInVain = self.waitedInVain
        self.lock.unlock()
        if waitedInVain {
            return .single(nil)
        }
        let inVain = Signal<Data?, NoError> { [weak self] subscriber in
            if let self {
                self.lock.lock()
                self.waitedInVain = true
                self.lock.unlock()
            }
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        return outcome.get()
        |> take(1)
        |> timeout(seconds, queue: Queue.concurrentDefaultQueue(), alternate: inVain)
    }

    /// For a 1:1 call, which never waits (it takes `cachedWeights()` or starts without DRED): starts the download for
    /// the next call when the weights are not here and none runs, and returns at once.
    func prefetch(fetch: @escaping () -> Signal<Data?, NoError>) {
        if self.cachedWeights() != nil {
            return
        }
        let _ = self.startDownloadIfNeeded(fetch: fetch)
    }

    /// The running download's outcome, starting one if none runs.
    private func startDownloadIfNeeded(fetch: @escaping () -> Signal<Data?, NoError>) -> Promise<Data?> {
        let outcome = Promise<Data?>()
        let disposable = MetaDisposable()
        self.lock.lock()
        if let weights = self.weights {
            self.lock.unlock()
            outcome.set(.single(weights))
            return outcome
        }
        if let download = self.download {
            self.lock.unlock()
            return download.outcome
        }
        self.download = (disposable, outcome)
        self.lock.unlock()

        // Outside the lock: a fetch may deliver at once. Its first value (or its end without one) settles it.
        let settled = Atomic<Bool>(value: false)
        disposable.set((fetch() |> take(1)).start(next: { [weak self] data in
            if !settled.swap(true) {
                self?.downloadFinished(data, outcome: outcome)
            }
        }, completed: { [weak self] in
            if !settled.swap(true) {
                self?.downloadFinished(nil, outcome: outcome)
            }
        }))
        return outcome
    }

    private func downloadFinished(_ data: Data?, outcome: Promise<Data?>) {
        var accepted: Data?
        if let data, self.matches(data) {
            accepted = data
            // Kept for the next launches; this run uses them even if they could not be written.
            try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
            try? data.write(to: self.fileURL, options: .atomic)
            self.log("Opus DRED weights: downloaded and kept, \(data.count) bytes")
        } else if let data {
            self.log("Opus DRED weights: downloaded \(data.count) bytes that are not the pinned weights, refused")
        } else {
            self.log("Opus DRED weights: the download failed")
        }
        self.lock.lock()
        self.download = nil
        if let accepted {
            self.weights = accepted
        }
        self.lock.unlock()
        outcome.set(.single(accepted))
    }
}

extension OpusDredWeightsLoader {
    /// What `messages.getVoipModels` is asked with. Whatever it lists is used only when it is the pinned blob
    /// (`Expected`, libopus 1.6.1's): a new Opus release means a new pin.
    static let voipModelsVersion: Int32 = 1

    /// The weights among the server's records: the first whose document has the pinned size (the downloaded bytes'
    /// sha256 decides). Nil: no record of that size, no download.
    static func weightsDocument(in models: [TelegramEngine.Calls.VoipModel], expected: Expected) -> TelegramMediaFile? {
        return models.first(where: { $0.document.size == Int64(expected.size) })?.document
    }

    /// The app's loader: Application Support/OpusDredWeights, outside the media cache (Clear Cache leaves it, as it
    /// leaves the speech-to-text models) and out of backups.
    static let shared: OpusDredWeightsLoader = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        var directory = base.appendingPathComponent("OpusDredWeights", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        return OpusDredWeightsLoader(directory: directory, expected: .opus161, log: { Logger.shared.log("OpusDred", $0) })
    }()

    /// Asks `messages.getVoipModels` with `voipModelsVersion` and downloads the weights' document through `engine`
    /// (`weightsDocument`), as a standalone file: every download asks for the list again, so the file reference is
    /// fresh. Nil when the request fails, no record has the pinned size, the download fails, or it all takes over 2
    /// minutes (the next call then tries again). The call log names what the server listed.
    static func voipModelsFetch(engine: TelegramEngine, expected: Expected = .opus161) -> () -> Signal<Data?, NoError> {
        return {
            let version = OpusDredWeightsLoader.voipModelsVersion
            let download = engine.calls.getVoipModels(version: version)
            |> map { models -> [TelegramEngine.Calls.VoipModel]? in
                return models
            }
            |> `catch` { error -> Signal<[TelegramEngine.Calls.VoipModel]?, NoError> in
                Logger.shared.log("OpusDred", "Opus DRED weights: messages.getVoipModels(\(version)) failed: \(error.errorCode) \(error.errorDescription ?? "")")
                return .single(nil)
            }
            |> mapToSignal { models -> Signal<Data?, NoError> in
                guard let models else {
                    return .single(nil)
                }
                let listed = models.map { model in
                    return "v\(model.version) \(model.document.fileName ?? "-") \(model.document.mimeType) \(model.document.size.flatMap { "\($0)" } ?? "?") bytes"
                }
                Logger.shared.log("OpusDred", "Opus DRED weights: messages.getVoipModels(\(version)) lists \(models.count): [\(listed.joined(separator: ", "))]")
                guard let file = OpusDredWeightsLoader.weightsDocument(in: models, expected: expected) else {
                    Logger.shared.log("OpusDred", "Opus DRED weights: no record of \(expected.size) bytes")
                    return .single(nil)
                }
                let reference = FileMediaReference.standalone(media: file).resourceReference(file.resource)
                return Signal { subscriber in
                    let fetchDisposable = engine.resources.fetch(reference: reference, userLocation: .other, userContentType: .file).start(error: { _ in
                        subscriber.putNext(nil)
                        subscriber.putCompletion()
                    })
                    // read(): the media box may keep the file encrypted.
                    let dataDisposable = (engine.resources.data(resource: EngineMediaResource(file.resource))
                    |> filter { $0.isComplete }
                    |> take(1)).start(next: { data in
                        subscriber.putNext(data.read())
                        subscriber.putCompletion()
                    })
                    return ActionDisposable {
                        fetchDisposable.dispose()
                        dataDisposable.dispose()
                    }
                }
            }
            return download
            |> take(1)
            |> timeout(120.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
        }
    }
}
