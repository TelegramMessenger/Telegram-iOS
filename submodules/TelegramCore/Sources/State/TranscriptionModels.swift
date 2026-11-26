import Foundation
internal import TelegramApi
import Postbox
import SwiftSignalKit
import FlatBuffers
import FlatSerialization

/// The speech library's version (`tinyasr_version()`) and the app's build, set by the app at launch: the version is
/// what `messages.getTranscriptionModels` is asked with (the server returns only files that library reads), and a change
/// of either asks again at once (the integration guide, §2). TelegramCore can't link tinyasr, so the app passes it in;
/// no request runs before it does.
private let transcriptionModelsClientValue = Atomic<(version: Int32, appBuild: String)>(value: (0, ""))

public func setTranscriptionModelsClient(version: Int32, appBuild: String) {
    let _ = transcriptionModelsClientValue.swap((version, appBuild))
}

func transcriptionModelsClient() -> (version: Int32, appBuild: String) {
    return transcriptionModelsClientValue.with { $0 }
}

/// What the list is asked with (Debug Settings).
public func transcriptionModelsClientVersion() -> Int32 {
    return transcriptionModelsClient().version
}

/// A request to ask again (the speech settings opened, a model download failed); the schedule still waits a minute
/// since the last request.
let transcriptionModelsRefreshRequests = ValuePipe<Void>()

/// The server's speech model list as stored per account, as available reactions and message effects are: tinylid,
/// Silero VAD and tinyasr's packs, each a document with the languages of its line.
public final class CachedTranscriptionModels: Codable, Equatable {
    public struct Model: Codable, Equatable {
        private enum CodingKeys: String, CodingKey {
            case file
            case languages
            case version
        }

        public let file: TelegramMediaFile.Accessor
        public let languages: [String]
        public let version: Int32

        public init(file: TelegramMediaFile.Accessor, languages: [String], version: Int32) {
            self.file = file
            self.languages = languages
            self.version = version
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let data = try container.decode(Data.self, forKey: .file)
            var byteBuffer = ByteBuffer(data: data)
            self.file = TelegramMediaFile.Accessor(FlatBuffers_getRoot(byteBuffer: &byteBuffer) as TelegramCore_TelegramMediaFile, data)
            self.languages = try container.decode([String].self, forKey: .languages)
            self.version = try container.decode(Int32.self, forKey: .version)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            // As message effects store theirs: the file's FlatBuffers form.
            if let data = self.file._wrappedData {
                try container.encode(data, forKey: .file)
            } else if let file = self.file._wrappedFile {
                var builder = FlatBufferBuilder(initialSize: 1024)
                let value = file.encodeToFlatBuffers(builder: &builder)
                builder.finish(offset: value)
                try container.encode(builder.data, forKey: .file)
            } else {
                preconditionFailure()
            }
            try container.encode(self.languages, forKey: .languages)
            try container.encode(self.version, forKey: .version)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case clientVersion
        case models
        case fetchedAt
        case appBuild
    }

    /// The version the list was asked with.
    public let clientVersion: Int32
    public let models: [Model]
    /// When it was fetched (Unix seconds), and by which app build: the schedule counts from them. 0 and "" for a list
    /// stored before the schedule, which is then due at once.
    public let fetchedAt: Int32
    public let appBuild: String

    public init(clientVersion: Int32, models: [Model], fetchedAt: Int32, appBuild: String) {
        self.clientVersion = clientVersion
        self.models = models
        self.fetchedAt = fetchedAt
        self.appBuild = appBuild
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.clientVersion = try container.decode(Int32.self, forKey: .clientVersion)
        self.models = try container.decode([Model].self, forKey: .models)
        self.fetchedAt = try container.decodeIfPresent(Int32.self, forKey: .fetchedAt) ?? 0
        self.appBuild = try container.decodeIfPresent(String.self, forKey: .appBuild) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.clientVersion, forKey: .clientVersion)
        try container.encode(self.models, forKey: .models)
        try container.encode(self.fetchedAt, forKey: .fetchedAt)
        try container.encode(self.appBuild, forKey: .appBuild)
    }

    public static func ==(lhs: CachedTranscriptionModels, rhs: CachedTranscriptionModels) -> Bool {
        return lhs.clientVersion == rhs.clientVersion && lhs.models == rhs.models && lhs.fetchedAt == rhs.fetchedAt && lhs.appBuild == rhs.appBuild
    }
}

/// What is stored after a request: the answer (an empty one included: the server has no models) with when and by which
/// build it was fetched, or the stored list when the request failed (nil), so downloaded models keep working offline.
func nextStoredTranscriptionModels(stored: CachedTranscriptionModels?, answer: [TelegramEngine.Messages.TranscriptionModel]?, clientVersion: Int32, now: Int32, appBuild: String) -> CachedTranscriptionModels? {
    guard let answer else {
        return stored
    }
    return CachedTranscriptionModels(clientVersion: clientVersion, models: answer.map { model in
        CachedTranscriptionModels.Model(file: TelegramMediaFile.Accessor(model.document), languages: model.languages, version: model.version)
    }, fetchedAt: now, appBuild: appBuild)
}

/// When the list is next asked for (Unix seconds; 0: now), the integration guide's §2: at once with nothing stored,
/// after an app update or a change of the library's version, or on request; an hour after a failed request; hourly
/// while the list is empty; daily otherwise. Never within a minute of the last request (the method's flood limit is 20
/// a minute).
func transcriptionModelsNextRequest(stored: CachedTranscriptionModels?, version: Int32, appBuild: String, lastAttempt: Int32?, lastAttemptFailed: Bool, refreshRequested: Bool) -> Int32 {
    let earliest = lastAttempt.map { $0 + 60 } ?? 0
    let due: Int32
    if lastAttemptFailed, let lastAttempt {
        due = refreshRequested ? 0 : lastAttempt + 60 * 60
    } else if let stored, stored.clientVersion == version, stored.appBuild == appBuild, !refreshRequested {
        due = stored.fetchedAt + (stored.models.isEmpty ? 60 * 60 : 24 * 60 * 60)
    } else {
        due = 0
    }
    return max(earliest, due)
}

private func transcriptionModelsCacheKey() -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: 0)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.transcriptionModels, key: key)
}

func _internal_cachedTranscriptionModels(postbox: Postbox) -> Signal<CachedTranscriptionModels?, NoError> {
    let key = PostboxViewKey.cachedItem(transcriptionModelsCacheKey())
    return postbox.combinedView(keys: [key])
    |> map { views -> CachedTranscriptionModels? in
        guard let view = views.views[key] as? CachedItemView else {
            return nil
        }
        return view.value?.get(CachedTranscriptionModels.self)
    }
    |> distinctUntilChanged
}

/// One request, and what it leaves stored.
func _internal_refreshTranscriptionModels(postbox: Postbox, network: Network) -> Signal<Never, NoError> {
    let client = transcriptionModelsClient()
    guard client.version != 0 else {
        return .complete()
    }
    return requestTranscriptionModels(postbox: postbox, network: network, clientVersion: client.version, appBuild: client.appBuild, now: Int32(Date().timeIntervalSince1970))
    |> ignoreValues
}

/// One request, and what it leaves stored; true when the server answered.
func requestTranscriptionModels(postbox: Postbox, network: Network, clientVersion: Int32, appBuild: String, now: Int32) -> Signal<Bool, NoError> {
    return network.request(Api.functions.messages.getTranscriptionModels(version: clientVersion), automaticFloodWait: false)
    |> map { models -> [TelegramEngine.Messages.TranscriptionModel]? in
        return models.compactMap { model -> TelegramEngine.Messages.TranscriptionModel? in
            guard case let .transcriptionModel(data) = model, let document = telegramMediaFileFromApiDocument(data.document, altDocuments: nil) else {
                return nil
            }
            return TelegramEngine.Messages.TranscriptionModel(document: document, languages: data.languages, version: data.version)
        }
    }
    |> `catch` { error -> Signal<[TelegramEngine.Messages.TranscriptionModel]?, NoError> in
        Logger.shared.log("TranscriptionModels", "the request failed: \(error.errorCode) \(error.errorDescription ?? "")")
        return .single(nil)
    }
    |> mapToSignal { answer -> Signal<Bool, NoError> in
        return postbox.transaction { transaction -> Bool in
            let key = transcriptionModelsCacheKey()
            let stored = transaction.retrieveItemCacheEntry(id: key)?.get(CachedTranscriptionModels.self)
            guard let answer, let next = nextStoredTranscriptionModels(stored: stored, answer: answer, clientVersion: clientVersion, now: now, appBuild: appBuild) else {
                return false
            }
            if next.models != stored?.models || next.clientVersion != stored?.clientVersion {
                Logger.shared.log("TranscriptionModels", "\(next.models.count) records")
            }
            // Always stored: the schedule counts from `fetchedAt`.
            if let entry = CodableEntry(next) {
                transaction.putItemCacheEntry(id: key, entry: entry)
            }
            return true
        }
    }
}

func setCachedTranscriptionModels(transaction: Transaction, _ models: CachedTranscriptionModels) {
    if let entry = CodableEntry(models) {
        transaction.putItemCacheEntry(id: transcriptionModelsCacheKey(), entry: entry)
    }
}

/// The transcription models' attempts on the refresh machine (launch sync time, Part 4; the old path's
/// `TranscriptionModelsSynchronizer` keeps its own): the last request, whether it failed, and whether a refresh was asked
/// for since.
final class TranscriptionModelsSchedule {
    struct Attempts {
        var lastAttempt: Int32?
        var lastAttemptFailed: Bool
        var refreshRequested: Bool
    }

    private let attempts = Atomic<Attempts>(value: Attempts(lastAttempt: nil, lastAttemptFailed: false, refreshRequested: false))

    var current: Attempts {
        return self.attempts.with { $0 }
    }

    func requestRefresh() {
        let _ = self.attempts.modify { attempts in
            var attempts = attempts
            attempts.refreshRequested = true
            return attempts
        }
    }

    fileprivate func started(at now: Int32) {
        let _ = self.attempts.modify { attempts in
            var attempts = attempts
            attempts.lastAttempt = now
            attempts.refreshRequested = false
            return attempts
        }
    }

    fileprivate func finished(failed: Bool) {
        let _ = self.attempts.modify { attempts in
            var attempts = attempts
            attempts.lastAttemptFailed = failed
            return attempts
        }
    }
}

/// One refresh of the speech model list for the refresh machine, on the integration guide's schedule
/// (`transcriptionModelsNextRequest`): no request while the next one is not due (the answer carries the wait), else one
/// request, whose answer carries the wait until the next. A failed request is retried on that schedule too (an hour
/// later, never within a minute of the last: the method's flood limit), so it is reported as an answer with that wait.
/// `enabled` false (a test-DC account): nothing, no wait.
func synchronizeTranscriptionModelsOnce(postbox: Postbox, network: Network, schedule: TranscriptionModelsSchedule, enabled: Bool) -> Signal<RefreshOutcome, NoError> {
    guard enabled else {
        return .single(.answered(nextMillis: nil))
    }
    return _internal_cachedTranscriptionModels(postbox: postbox)
    |> take(1)
    |> mapToSignal { stored -> Signal<RefreshOutcome, NoError> in
        let client = transcriptionModelsClient()
        let now = Int32(Date().timeIntervalSince1970)
        if client.version == 0 {
            // The app hasn't said which library it has yet.
            return .single(.answered(nextMillis: 60 * 1000))
        }
        let attempts = schedule.current
        let next = transcriptionModelsNextRequest(stored: stored, version: client.version, appBuild: client.appBuild, lastAttempt: attempts.lastAttempt, lastAttemptFailed: attempts.lastAttemptFailed, refreshRequested: attempts.refreshRequested)
        if next > now {
            return .single(.answered(nextMillis: Int(next - now) * 1000))
        }
        schedule.started(at: now)
        Logger.shared.log("TranscriptionModels", "asking with version \(client.version)")
        return requestTranscriptionModels(postbox: postbox, network: network, clientVersion: client.version, appBuild: client.appBuild, now: now)
        |> mapToSignal { success -> Signal<RefreshOutcome, NoError> in
            schedule.finished(failed: !success)
            return _internal_cachedTranscriptionModels(postbox: postbox)
            |> take(1)
            |> map { stored -> RefreshOutcome in
                let attempts = schedule.current
                let next = transcriptionModelsNextRequest(stored: stored, version: client.version, appBuild: client.appBuild, lastAttempt: attempts.lastAttempt, lastAttemptFailed: attempts.lastAttemptFailed, refreshRequested: attempts.refreshRequested)
                return .answered(nextMillis: max(0, Int(next) - Int(Int32(Date().timeIntervalSince1970))) * 1000)
            }
        }
    }
}

/// Keeps the list fresh on `transcriptionModelsNextRequest`'s schedule: waits until the next request is due (a refresh
/// request wakes it early), asks, records the attempt, and again. On a queue of its own.
private final class TranscriptionModelsSynchronizer {
    private let queue = Queue()
    private let postbox: Postbox
    private let network: Network
    // Queue only.
    private var lastAttempt: Int32?
    private var lastAttemptFailed = false
    private var refreshRequested = false
    private var isRequesting = false
    private let requestsDisposable = MetaDisposable()
    private let stepDisposable = MetaDisposable()

    init(postbox: Postbox, network: Network) {
        self.postbox = postbox
        self.network = network
    }

    func start() {
        let queue = self.queue
        self.requestsDisposable.set(transcriptionModelsRefreshRequests.signal().start(next: { [weak self] _ in
            queue.async {
                guard let self else {
                    return
                }
                self.refreshRequested = true
                if !self.isRequesting {
                    self.schedule()
                }
            }
        }))
        queue.async {
            self.schedule()
        }
    }

    func stop() {
        self.requestsDisposable.dispose()
        self.stepDisposable.dispose()
    }

    private func schedule() {
        let queue = self.queue
        self.stepDisposable.set((_internal_cachedTranscriptionModels(postbox: self.postbox)
        |> take(1)
        |> deliverOn(queue)).start(next: { [weak self] stored in
            self?.decide(stored)
        }))
    }

    private func decide(_ stored: CachedTranscriptionModels?) {
        let client = transcriptionModelsClient()
        let now = Int32(Date().timeIntervalSince1970)
        let next: Int32
        if client.version == 0 {
            // The app hasn't said which library it has yet.
            next = now + 60
        } else {
            next = transcriptionModelsNextRequest(stored: stored, version: client.version, appBuild: client.appBuild, lastAttempt: self.lastAttempt, lastAttemptFailed: self.lastAttemptFailed, refreshRequested: self.refreshRequested)
        }
        if next <= now {
            self.request(version: client.version, appBuild: client.appBuild, now: now)
            return
        }
        Logger.shared.log("TranscriptionModels", "next request in \(next - now) s")
        self.stepDisposable.set((Signal<Void, NoError>.single(Void())
        |> suspendAwareDelay(Double(next - now), queue: self.queue)).start(next: { [weak self] _ in
            self?.schedule()
        }))
    }

    private func request(version: Int32, appBuild: String, now: Int32) {
        self.isRequesting = true
        self.refreshRequested = false
        self.lastAttempt = now
        Logger.shared.log("TranscriptionModels", "asking with version \(version)")
        let queue = self.queue
        self.stepDisposable.set((requestTranscriptionModels(postbox: self.postbox, network: self.network, clientVersion: version, appBuild: appBuild, now: now)
        |> deliverOn(queue)).start(next: { [weak self] success in
            guard let self else {
                return
            }
            self.isRequesting = false
            self.lastAttemptFailed = !success
            self.schedule()
        }))
    }
}

/// The list kept fresh on the guide's schedule (`transcriptionModelsNextRequest`). Production accounts only: a test-DC
/// account gets an empty list (`AccountTaskManager`).
func managedSynchronizeTranscriptionModels(postbox: Postbox, network: Network) -> Signal<Never, NoError> {
    return Signal { _ in
        let synchronizer = TranscriptionModelsSynchronizer(postbox: postbox, network: network)
        synchronizer.start()
        return ActionDisposable {
            synchronizer.stop()
        }
    }
}
