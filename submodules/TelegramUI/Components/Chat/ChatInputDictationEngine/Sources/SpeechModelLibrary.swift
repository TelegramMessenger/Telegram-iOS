import Foundation

/// How the app fetches a record's document (TelegramCore's media path). Calls may come on any queue.
public protocol SpeechModelFetching: AnyObject {
    /// `progress` 0...1; `completion` with the complete gzipped file's path, or nil when it failed. Returns its cancel.
    func fetch(_ record: SpeechModelRecord, progress: @escaping (Double) -> Void, completion: @escaping (URL?) -> Void) -> () -> Void
    /// Its fetched copy has been unzipped: the media cache may drop it.
    func discardFetched(_ record: SpeechModelRecord)
}

/// Whether a request's callbacks may still run: false from the moment it is cancelled or released, so a callback
/// already queued on the callback queue is dropped too.
final class SpeechModelRequestLiveness: @unchecked Sendable {
    private let lock = NSLock()
    private var alive = true

    var isAlive: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.alive
    }

    func end() {
        self.lock.lock()
        self.alive = false
        self.lock.unlock()
    }
}

/// One `ensure`: its callbacks, until it completes, is cancelled or released.
public final class SpeechModelRequest {
    fileprivate let id: Int
    fileprivate weak var library: SpeechModelLibrary?
    fileprivate let liveness: SpeechModelRequestLiveness

    fileprivate init(id: Int, library: SpeechModelLibrary, liveness: SpeechModelRequestLiveness) {
        self.id = id
        self.library = library
        self.liveness = liveness
    }

    /// Stops the downloads no other request is waiting for (a dictation's switch to another pack). No more callbacks,
    /// from this call on.
    public func cancel() {
        self.liveness.end()
        self.library?.cancel(self.id)
    }

    /// Stops this request's callbacks, from this call on; its downloads finish for next time (Bin, a cancelled
    /// dictation).
    public func release() {
        self.liveness.end()
        self.library?.release(self.id)
    }

    /// The person paused the download (Speech to Text): it stops unless another live request waits for it (a
    /// dictation), even when an earlier request was released to let it finish. No more callbacks, from this call on.
    public func pause() {
        self.liveness.end()
        self.library?.pause(self.id)
    }
}

/// The speech models on this device: downloads what a dictation or a transcription needs (through the app's fetcher),
/// unzips it, and keeps it in `folder` for next time
/// (`docs/superpowers/specs/2026-11-16-tinyasr-server-models-design.md`, "Downloading and storing a file").
///
/// - Files are `<documentId>-<unzippedFileName>`, listed in `manifest.json`. A gzipped file is unzipped to `.partial`
///   and renamed when it checks out, any other stored as it came (the guide); then it is entered in the manifest: a
///   partial file or one the manifest doesn't name is a leftover, removed at the next launch.
/// - A file the libraries can't load (`fileDidNotLoad`) counts as missing: removed, and downloaded again at its next
///   use, at most `maxBadCopies` times a launch.
/// - A download shared by several requests is one fetch. `cancel()` stops it only when no other request waits and
///   nothing asked to keep it; a stall (no progress for `stallTimeout`) fails it for every request.
/// - A record whose line (its languages) an older file serves counts as present: its own file downloads in the
///   background when `allowsUpdates` says so (the app: Wi-Fi with auto-download on), and replaces the older one once
///   in; `downloadUpdates()` starts every such download that is allowed.
///
/// Any queue; the state is on a queue of its own, the callbacks on `callbackQueue`.
public final class SpeechModelLibrary {
    private struct Manifest: Codable {
        var downloaded: [SpeechModelRecord] = []
        /// The codes each downloaded file named when it loaded (`noteLanguages`), by document id. Optional: a manifest
        /// written before has none (and an older build reading this one ignores it).
        var fileLanguages: [String: [String]]?
    }

    private final class Download {
        let record: SpeechModelRecord
        let token: Int
        /// The fetcher that runs it: told to drop its copy, whichever fetcher is bound by then.
        var fetcher: SpeechModelFetching?
        var cancelFetch: (() -> Void)?
        var progress: Double = 0.0
        var waiting: Set<Int> = []
        /// Finishes for next time even with no request waiting (a background refresh, or a request released it).
        var keep: Bool
        var stallTimer: DispatchWorkItem?
        var loggedQuarter = 0

        init(record: SpeechModelRecord, token: Int, keep: Bool) {
            self.record = record
            self.token = token
            self.keep = keep
        }
    }

    private final class Request {
        let awaited: [SpeechModelRecord]
        var done: Set<Int64> = []
        let liveness: SpeechModelRequestLiveness
        let progress: (Double) -> Void
        let completion: (Bool) -> Void

        init(awaited: [SpeechModelRecord], liveness: SpeechModelRequestLiveness, progress: @escaping (Double) -> Void, completion: @escaping (Bool) -> Void) {
            self.awaited = awaited
            self.liveness = liveness
            self.progress = progress
            self.completion = completion
        }
    }

    /// A stalled download is given up after this long without progress (the guide of 2026-11-24, §2.3: 2 minutes; was
    /// 20 s).
    public static let defaultStallTimeout: Double = 120.0

    public let folder: URL
    private let stallTimeout: Double
    private let callbackQueue: DispatchQueue
    private let log: ((String) -> Void)?
    private let queue = DispatchQueue(label: "org.telegram.speechModels", qos: .userInitiated)
    private let unzipQueue = DispatchQueue(label: "org.telegram.speechModels.unzip", qos: .userInitiated)

    // Queue only.
    private var manifest = Manifest()
    /// False while a manifest that is there can't be read (before the first unlock after a reboot): nothing in the
    /// folder is touched or rewritten until it can.
    private var isManifestLoaded = false
    private var records: [SpeechModelRecord] = []
    private var fetcherValue: SpeechModelFetching?
    private var downloadFailedValue: ((SpeechModelRecord) -> Void)?
    private var downloads: [Int64: Download] = [:]
    private var requests: [Int: Request] = [:]
    private var nextId = 0
    /// Downloads of a document that came bad this launch: at `maxBadCopies` it isn't downloaded again until the next
    /// launch (or Delete Downloaded), so a broken upload doesn't cost a full download at every use.
    private var badCopies: [Int64: Int] = [:]
    private let maxBadCopies = 2
    /// Background updates that failed this launch: at `maxFailedUpdates` one isn't started again until the next launch
    /// (tinylid's, on any network, looped through failure, list refresh and update; the review of phase 2). An explicit
    /// request still tries.
    private var failedUpdates: [Int64: Int] = [:]
    private let maxFailedUpdates = 2

    /// The catalog as of the last change of the list or the refusals, for readers on any thread without a queue hop
    /// (the composer asks on every layout). Nil until the manifest is read.
    private let catalogLock = NSLock()
    private var cachedCatalog: SpeechModelCatalog?
    /// Under `catalogLock`: some language model (a tinyasr pack, not tinylid or the VAD) is on the device.
    private var cachedHasPack = false

    public init(folder: URL, stallTimeout: Double = SpeechModelLibrary.defaultStallTimeout, callbackQueue: DispatchQueue, log: ((String) -> Void)?) {
        self.folder = folder
        self.stallTimeout = stallTimeout
        self.callbackQueue = callbackQueue
        self.log = log
        self.queue.sync {
            self.loadManifest()
        }
    }

    /// A download failed or stalled (called on `callbackQueue`): the app asks for the list again, so an expired file
    /// reference works on the next try.
    public var downloadFailed: ((SpeechModelRecord) -> Void)? {
        get {
            return self.queue.sync { self.downloadFailedValue }
        }
        set {
            self.queue.sync {
                self.downloadFailedValue = newValue
            }
        }
    }

    public var fetcher: SpeechModelFetching? {
        get {
            return self.queue.sync { self.fetcherValue }
        }
        set {
            self.queue.sync {
                self.fetcherValue = newValue
            }
        }
    }

    /// Whether a newer document of a line already served may download now; called on the library's queue, so it must
    /// be safe from any thread. Nil: always.
    public var allowsUpdates: (() -> Bool)? {
        get {
            return self.queue.sync { self.allowsUpdatesValue }
        }
        set {
            self.queue.sync {
                self.allowsUpdatesValue = newValue
            }
        }
    }

    private var allowsUpdatesValue: (() -> Bool)?

    /// The files changed: a download landed, a file was pruned, deleted or refused (called on `callbackQueue`).
    public var filesChanged: (() -> Void)? {
        get {
            return self.queue.sync { self.filesChangedValue }
        }
        set {
            self.queue.sync {
                self.filesChangedValue = newValue
            }
        }
    }

    private var filesChangedValue: (() -> Void)?

    private var updatesAllowed: Bool {
        return self.allowsUpdatesValue?() ?? true
    }

    /// Starts the download of every listed record whose line an older file serves: of a pack's line only its newest record
    /// (`SpeechModelCatalog.packs`; the server lists Uzbek's version 2 beside its version 3, and taking version 2 as an
    /// "update" of version 3's file replaced it, and the next update fetched version 3 again). tinylid's on any network
    /// (the guide of 2026-11-24, §2.3: an old file doesn't know the newer languages); the rest only when allowed.
    public func downloadUpdates() {
        self.queue.async {
            self.loadManifestIfNeeded()
            guard self.isManifestLoaded else {
                return
            }
            let allowed = self.updatesAllowed
            // Of every line only its newest record (a pack's, tinylid's, the VAD's): two of one line replaced each other.
            let catalog = self.currentCatalog()
            let newest = Set(catalog.packs.map(\.documentId) + [catalog.languageIdentifier, catalog.voiceActivity].compactMap { $0?.documentId })
            for record in self.records where newest.contains(record.documentId) && self.ownFile(record) == nil && self.servingFile(record) != nil {
                guard allowed || record.isLanguageIdentifier else {
                    continue
                }
                if self.downloads[record.documentId] == nil && (self.failedUpdates[record.documentId] ?? 0) >= self.maxFailedUpdates {
                    continue
                }
                self.startDownload(record, keep: true)
            }
        }
    }

    /// The bytes the downloaded files take.
    public var downloadedSize: Int64 {
        return self.queue.sync {
            self.loadManifestIfNeeded()
            var total: Int64 = 0
            for record in self.manifest.downloaded {
                let size = (try? FileManager.default.attributesOfItem(atPath: self.fileURL(record).path)[.size] as? NSNumber)?.int64Value ?? 0
                total += size
            }
            return total
        }
    }

    /// The current account's list.
    public func update(records: [SpeechModelRecord]) {
        self.queue.sync {
            self.records = records
            self.refreshCatalog()
        }
    }

    public var catalog: SpeechModelCatalog {
        self.catalogLock.lock()
        let cached = self.cachedCatalog
        self.catalogLock.unlock()
        if let cached {
            return cached
        }
        return self.queue.sync {
            self.loadManifestIfNeeded()
            return self.currentCatalog()
        }
    }

    /// Some language model (a tinyasr pack's file, listed or not; not tinylid or the VAD) is on the device: dictation is
    /// offered then whatever the keyboards (the user, 2026-11-26). Any thread, cached: the composer asks on every layout.
    /// False until the manifest is read.
    public var hasDownloadedPack: Bool {
        self.catalogLock.lock()
        defer {
            self.catalogLock.unlock()
        }
        return self.cachedHasPack
    }

    /// Queue only: the list, with the downloaded packs it doesn't name (the guide's §3.3: usable unless superseded).
    private func currentCatalog() -> SpeechModelCatalog {
        return SpeechModelCatalog(records: self.records, unlisted: self.manifest.downloaded)
    }

    /// Queue only: after any change of `records`, the downloaded files or the refusals.
    private func refreshCatalog() {
        let catalog: SpeechModelCatalog? = self.isManifestLoaded ? self.currentCatalog() : nil
        let hasPack = self.isManifestLoaded && self.manifest.downloaded.contains(where: { $0.pack != nil })
        self.catalogLock.lock()
        self.cachedCatalog = catalog
        self.cachedHasPack = hasPack
        self.catalogLock.unlock()
        if let filesChanged = self.filesChangedValue {
            self.callbackQueue.async {
                filesChanged()
            }
        }
    }

    public func isDownloaded(_ record: SpeechModelRecord) -> Bool {
        return self.queue.sync {
            self.loadManifestIfNeeded()
            return self.ownFile(record) != nil
        }
    }

    /// The file serving `record`'s line now: its own, else an older downloaded file of the same line.
    public func localURL(for record: SpeechModelRecord) -> URL? {
        return self.queue.sync {
            self.loadManifestIfNeeded()
            return self.servingFile(record)
        }
    }

    public func ensure(_ records: [SpeechModelRecord], updatingOlder: Bool = false, progress: @escaping (Double) -> Void, completion: @escaping (Bool) -> Void) -> SpeechModelRequest {
        return self.queue.sync {
            self.loadManifestIfNeeded()
            self.nextId += 1
            let id = self.nextId
            var awaited: [SpeechModelRecord] = []
            for record in records {
                if self.ownFile(record) != nil {
                    continue
                }
                // `updatingOlder` (a language checked in Speech to Text, an explicit action): the newest file is
                // downloaded now, on any network, and waited for, rather than the older one serving.
                if !updatingOlder, let older = self.servingFile(record) {
                    // tinylid's update downloads at once on any network (§2.3), the older file serving meanwhile.
                    if self.updatesAllowed || record.isLanguageIdentifier {
                        self.log?("models: \(record.fileName) served by the older \(older.lastPathComponent) while it downloads")
                        self.startDownload(record, keep: true)
                    } else {
                        self.log?("models: \(record.fileName) served by the older \(older.lastPathComponent); the update waits for Wi-Fi")
                    }
                    continue
                }
                awaited.append(record)
            }
            let liveness = SpeechModelRequestLiveness()
            let request = Request(awaited: awaited, liveness: liveness, progress: progress, completion: completion)
            guard !awaited.isEmpty else {
                self.callbackQueue.async {
                    if liveness.isAlive {
                        completion(true)
                    }
                }
                return SpeechModelRequest(id: id, library: self, liveness: liveness)
            }
            self.requests[id] = request
            for record in awaited {
                if let download = self.downloads[record.documentId] {
                    download.waiting.insert(id)
                } else if let download = self.startDownload(record, keep: false) {
                    download.waiting.insert(id)
                } else {
                    // No fetcher, or the file came bad too often: nothing can come.
                    self.finish(id, success: false)
                    break
                }
            }
            self.reportProgress(id)
            return SpeechModelRequest(id: id, library: self, liveness: liveness)
        }
    }

    /// The file at `url` loaded and named `codes` as its languages (`DictationModelStore.loaded`, `tinyasr_lang`): kept
    /// while the file is on the device, across launches (the guide's §3.1: once a model is loaded, its file's own list
    /// wins). A file the library doesn't hold is ignored.
    public func noteLanguages(_ codes: [String], ofFileAt url: URL) {
        self.queue.sync {
            self.loadManifestIfNeeded()
            guard let record = self.manifest.downloaded.first(where: { self.fileURL($0).standardizedFileURL.path == url.standardizedFileURL.path }) else {
                return
            }
            let key = String(record.documentId)
            guard self.manifest.fileLanguages?[key] != codes else {
                return
            }
            self.log?("models: \(record.fileName) writes \(codes)")
            var languages = self.manifest.fileLanguages ?? [:]
            languages[key] = codes
            self.manifest.fileLanguages = languages
            self.saveManifest()
        }
    }

    /// The codes the file serving `record` (its own, else an older one of its line) named when it loaded; nil until it
    /// has loaded once.
    public func fileLanguages(for record: SpeechModelRecord) -> [String]? {
        return self.queue.sync {
            self.loadManifestIfNeeded()
            guard let url = self.servingFile(record), let serving = self.manifest.downloaded.first(where: { self.fileURL($0) == url }) else {
                return nil
            }
            return self.manifest.fileLanguages?[String(serving.documentId)]
        }
    }

    /// `fileLanguages(for:)` of each of `records`' packs that has them, for routing (`SpeechRouting.fileLanguages`).
    public func fileLanguages(of records: [SpeechModelRecord]) -> [TinyASRPack: [String]] {
        var result: [TinyASRPack: [String]] = [:]
        for record in records {
            if let pack = record.pack, let codes = self.fileLanguages(for: record) {
                result[pack] = codes
            }
        }
        return result
    }

    /// `record`'s document came bad `maxBadCopies` times this launch: it isn't downloaded again until the next launch (or
    /// Delete All Models), so asking for it fails at once.
    public func hasGivenUp(on record: SpeechModelRecord) -> Bool {
        return self.queue.sync {
            (self.badCopies[record.documentId] ?? 0) >= self.maxBadCopies
        }
    }

    /// The file at `url` didn't load (the model store reports it): it counts as missing (the guide). It goes, with its
    /// cached download, and counts as a bad copy, so it is downloaded again at its next use, `maxBadCopies` times a
    /// launch at most. That may be an older file serving its line, and then the line's current one downloads.
    public func fileDidNotLoad(at url: URL) {
        self.queue.sync {
            self.loadManifestIfNeeded()
            guard let record = self.manifest.downloaded.first(where: { self.fileURL($0).standardizedFileURL.path == url.standardizedFileURL.path }) else {
                self.log?("models: \(url.lastPathComponent) didn't load, and is no file of the library")
                return
            }
            self.log?("models: \(record.fileName) (\(record.documentId)) didn't load: removed, downloaded again at its next use")
            self.removeFile(record)
            self.manifest.downloaded.removeAll(where: { $0.documentId == record.documentId })
            self.badCopies[record.documentId, default: 0] += 1
            self.fetcherValue?.discardFetched(record)
            self.saveManifest()
            self.refreshCatalog()
        }
    }

    /// Deletes the files nothing uses (an empty set never deletes anything: an empty answer isn't a list). tinylid and the
    /// VAD: kept while a list names them, by document or by line. A pack: kept while it is one of the catalog's packs
    /// (listed, or downloaded and no longer listed: the guide of 2026-11-24, §3.3, keeps those usable unless superseded;
    /// until then they were deleted); a file serving a pack's line, older or withdrawn-newer (it serves until the listed
    /// one is in, which then replaces it), whatever `lines` says (it can lag); or one another account's list names while
    /// this one's doesn't. This list's superseded records go (the old `id` beside `id-ms`: kept, it was never used,
    /// updated or deleted; the review of phase 1).
    public func prune(keeping documentIds: Set<Int64>, lines: Set<String> = []) {
        guard !documentIds.isEmpty else {
            return
        }
        self.queue.sync {
            self.loadManifestIfNeeded()
            guard self.isManifestLoaded else {
                return
            }
            let catalog = self.currentCatalog()
            let packIds = Set(catalog.packs.map(\.documentId))
            let packLines = Set(catalog.packs.map(\.line))
            let listedHere = Set(catalog.records.map(\.documentId))
            let gone = self.manifest.downloaded.filter { record in
                if self.downloads[record.documentId] != nil {
                    return false
                }
                if record.pack == nil {
                    return !documentIds.contains(record.documentId) && !lines.contains(record.line)
                }
                // Kept: a pack of the catalog; a file serving one's line (an older or withdrawn file of a listed line,
                // whatever `lines` says: they come from a second subscription that can lag; the re-review of
                // 21de266078); one another account's list names that this one doesn't (this one's own superseded
                // records go).
                if packIds.contains(record.documentId) || packLines.contains(record.line) {
                    return false
                }
                return !(documentIds.contains(record.documentId) && !listedHere.contains(record.documentId))
            }
            for record in gone {
                self.log?("models: pruned \(record.fileName) (nothing uses it)")
                self.removeFile(record)
            }
            self.manifest.downloaded.removeAll(where: { record in gone.contains(where: { $0.documentId == record.documentId }) })
            self.saveManifest()
            self.refreshCatalog()
        }
    }

    /// Delete All Models: every download stops (kept ones and updates too, so none puts its model back afterwards) and
    /// the requests waiting for one fail; every downloaded file goes, and the bad-copy counts, so each is tried again.
    public func deleteAll() {
        self.queue.sync {
            self.loadManifestIfNeeded()
            for download in Array(self.downloads.values) {
                self.log?("models: \(download.record.fileName) stopped (Delete All Models)")
                download.cancelFetch?()
                self.endDownload(download)
            }
            for id in Array(self.requests.keys) {
                self.finish(id, success: false)
            }
            for record in self.manifest.downloaded {
                self.removeFile(record)
            }
            self.log?("models: deleted \(self.manifest.downloaded.count) downloaded files")
            self.manifest = Manifest()
            self.badCopies = [:]
            self.failedUpdates = [:]
            self.saveManifest()
            self.refreshCatalog()
        }
    }

    // MARK: - Requests (queue)

    fileprivate func cancel(_ id: Int) {
        self.queue.async {
            guard self.requests.removeValue(forKey: id) != nil else {
                return
            }
            for download in Array(self.downloads.values) where download.waiting.contains(id) {
                download.waiting.remove(id)
                if download.waiting.isEmpty && !download.keep {
                    self.log?("models: \(download.record.fileName) cancelled")
                    download.cancelFetch?()
                    self.endDownload(download)
                }
            }
        }
    }

    fileprivate func pause(_ id: Int) {
        self.queue.async {
            guard self.requests.removeValue(forKey: id) != nil else {
                return
            }
            for download in Array(self.downloads.values) where download.waiting.contains(id) {
                download.waiting.remove(id)
                if download.waiting.isEmpty {
                    self.log?("models: \(download.record.fileName) paused")
                    download.cancelFetch?()
                    self.endDownload(download)
                }
            }
        }
    }

    fileprivate func release(_ id: Int) {
        self.queue.async {
            guard self.requests.removeValue(forKey: id) != nil else {
                return
            }
            for download in self.downloads.values where download.waiting.contains(id) {
                download.waiting.remove(id)
                download.keep = true
            }
        }
    }

    private func finish(_ id: Int, success: Bool) {
        guard let request = self.requests.removeValue(forKey: id) else {
            return
        }
        for download in self.downloads.values {
            download.waiting.remove(id)
        }
        self.callbackQueue.async {
            if request.liveness.isAlive {
                request.completion(success)
            }
        }
    }

    private func reportProgress(_ id: Int) {
        guard let request = self.requests[id] else {
            return
        }
        var total = 0.0
        var done = 0.0
        for record in request.awaited {
            let weight = Double(max(record.size, 1))
            total += weight
            if request.done.contains(record.documentId) {
                done += weight
            } else if let download = self.downloads[record.documentId] {
                done += weight * min(max(download.progress, 0.0), 1.0)
            }
        }
        let value = total > 0.0 ? done / total : 1.0
        self.callbackQueue.async {
            if request.liveness.isAlive {
                request.progress(value)
            }
        }
    }

    // MARK: - Downloads (queue)

    @discardableResult
    private func startDownload(_ record: SpeechModelRecord, keep: Bool) -> Download? {
        if let download = self.downloads[record.documentId] {
            download.keep = download.keep || keep
            return download
        }
        guard let fetcher = self.fetcherValue else {
            self.log?("models: can't download \(record.fileName): no account")
            return nil
        }
        guard (self.badCopies[record.documentId] ?? 0) < self.maxBadCopies else {
            self.log?("models: \(record.fileName) came bad \(self.maxBadCopies) times: not downloaded again this launch")
            return nil
        }
        self.nextId += 1
        let download = Download(record: record, token: self.nextId, keep: keep)
        download.fetcher = fetcher
        self.downloads[record.documentId] = download
        let token = download.token
        self.log?("models: downloading \(record.fileName) (\(record.size) bytes)\(keep ? ", in the background" : "")")
        self.armStallTimer(download)
        download.cancelFetch = fetcher.fetch(record, progress: { [weak self] value in
            self?.queue.async {
                self?.progressed(record.documentId, token: token, value: value)
            }
        }, completion: { [weak self] url in
            self?.queue.async {
                self?.fetched(record.documentId, token: token, url: url)
            }
        })
        return download
    }

    private func current(_ documentId: Int64, token: Int) -> Download? {
        guard let download = self.downloads[documentId], download.token == token else {
            return nil
        }
        return download
    }

    private func progressed(_ documentId: Int64, token: Int, value: Double) {
        guard let download = self.current(documentId, token: token) else {
            return
        }
        if value > download.progress {
            download.progress = value
            self.armStallTimer(download)
            let quarter = Int(value * 4.0)
            if quarter > download.loggedQuarter && quarter < 4 {
                download.loggedQuarter = quarter
                self.log?("models: \(download.record.fileName) \(quarter * 25)%")
            }
            for id in download.waiting {
                self.reportProgress(id)
            }
        }
    }

    private func armStallTimer(_ download: Download) {
        download.stallTimer?.cancel()
        let documentId = download.record.documentId
        let token = download.token
        let timer = DispatchWorkItem { [weak self] in
            guard let self, let download = self.current(documentId, token: token) else {
                return
            }
            self.log?("models: \(download.record.fileName) stalled (no progress for \(self.stallTimeout) s)")
            download.cancelFetch?()
            self.fail(download)
        }
        download.stallTimer = timer
        self.queue.asyncAfter(deadline: .now() + self.stallTimeout, execute: timer)
    }

    private func fetched(_ documentId: Int64, token: Int, url: URL?) {
        guard let download = self.current(documentId, token: token) else {
            return
        }
        download.stallTimer?.cancel()
        download.stallTimer = nil
        guard let url else {
            self.log?("models: \(download.record.fileName) failed to download")
            self.fail(download)
            return
        }
        let record = download.record
        let destination = self.fileURL(record)
        let start = CFAbsoluteTimeGetCurrent()
        self.unzipQueue.async { [weak self] in
            var failure: Error?
            do {
                if Gunzip.isGzip(url) {
                    try Gunzip.decompress(url, to: destination)
                } else {
                    // Not gzipped: stored as it came, through the same partial-then-rename.
                    try SpeechModelLibrary.storeRaw(url, to: destination)
                }
            } catch {
                failure = error
            }
            self?.queue.async {
                self?.unzipped(documentId, token: token, failure: failure, start: start)
            }
        }
    }

    private func unzipped(_ documentId: Int64, token: Int, failure: Error?, start: CFAbsoluteTime) {
        guard let download = self.current(documentId, token: token) else {
            return
        }
        let record = download.record
        if let failure {
            self.log?("models: \(record.fileName) didn't unzip: \(failure)")
            try? FileManager.default.removeItem(at: self.fileURL(record))
            if let gunzipError = failure as? GunzipError, !gunzipError.isBadData {
                // The copy may be fine (a full disk, no memory): kept for the next try.
            } else {
                // A bad copy: dropped, so the next try downloads it again (at most `maxBadCopies` times a launch).
                download.fetcher?.discardFetched(record)
                self.badCopies[record.documentId, default: 0] += 1
            }
            self.fail(download)
            return
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: self.fileURL(record).path)[.size] as? Int) ?? 0
        self.log?("models: \(record.fileName) unzipped, \(record.size) → \(size) bytes in \(DictationModelStore.milliseconds(since: start)) ms")
        // An older file of the same line goes now that this one is in.
        let older = self.manifest.downloaded.filter { $0.line == record.line && $0.documentId != record.documentId }
        for previous in older {
            self.log?("models: \(previous.fileName) (\(previous.documentId)) replaced by \(record.documentId)")
            self.removeFile(previous)
        }
        self.manifest.downloaded.removeAll(where: { $0.documentId == record.documentId || $0.line == record.line })
        self.manifest.downloaded.append(record)
        self.failedUpdates.removeValue(forKey: record.documentId)
        self.saveManifest()
        self.refreshCatalog()
        download.fetcher?.discardFetched(record)
        let waiting = download.waiting
        self.endDownload(download)
        for id in waiting {
            guard let request = self.requests[id] else {
                continue
            }
            request.done.insert(documentId)
            self.reportProgress(id)
            if request.awaited.allSatisfy({ request.done.contains($0.documentId) }) {
                self.finish(id, success: true)
            }
        }
    }

    private func fail(_ download: Download) {
        let waiting = download.waiting
        if download.keep && waiting.isEmpty {
            self.failedUpdates[download.record.documentId, default: 0] += 1
        }
        self.endDownload(download)
        if let downloadFailed = self.downloadFailedValue {
            let record = download.record
            self.callbackQueue.async {
                downloadFailed(record)
            }
        }
        for id in waiting {
            self.finish(id, success: false)
        }
    }

    private static func storeRaw(_ source: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        let partial = destination.appendingPathExtension("partial")
        try? fileManager.removeItem(at: partial)
        do {
            try fileManager.copyItem(at: source, to: partial)
            try? fileManager.removeItem(at: destination)
            try fileManager.moveItem(at: partial, to: destination)
        } catch {
            try? fileManager.removeItem(at: partial)
            throw GunzipError.io(error.localizedDescription)
        }
    }

    private func endDownload(_ download: Download) {
        download.stallTimer?.cancel()
        download.stallTimer = nil
        if self.downloads[download.record.documentId] === download {
            self.downloads.removeValue(forKey: download.record.documentId)
        }
    }

    // MARK: - Files (queue)

    private var manifestURL: URL {
        return self.folder.appendingPathComponent("manifest.json")
    }

    private func fileURL(_ record: SpeechModelRecord) -> URL {
        // The server's name is a name: its last component only, never a path out of the folder.
        let name = (record.unzippedFileName as NSString).lastPathComponent
        return self.folder.appendingPathComponent("\(record.documentId)-\(name)")
    }

    private func ownFile(_ record: SpeechModelRecord) -> URL? {
        guard self.manifest.downloaded.contains(where: { $0.documentId == record.documentId }) else {
            return nil
        }
        let url = self.fileURL(record)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func servingFile(_ record: SpeechModelRecord) -> URL? {
        if let own = self.ownFile(record) {
            return own
        }
        for previous in self.manifest.downloaded where previous.line == record.line {
            if let url = self.ownFile(previous) {
                return url
            }
        }
        return nil
    }

    private func removeFile(_ record: SpeechModelRecord) {
        try? FileManager.default.removeItem(at: self.fileURL(record))
    }

    private func loadManifestIfNeeded() {
        if !self.isManifestLoaded {
            self.loadManifest()
        }
    }

    private func loadManifest() {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: self.folder, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: self.manifestURL.path) {
            let data: Data
            do {
                data = try Data(contentsOf: self.manifestURL)
            } catch {
                // Protected until the first unlock, most likely: the files stay, and it is read again at the next use.
                self.log?("models: the manifest can't be read yet (\(error)), nothing is touched")
                return
            }
            if let manifest = try? JSONDecoder().decode(Manifest.self, from: data) {
                self.manifest = manifest
            } else {
                self.log?("models: the manifest is corrupt, starting over")
            }
        }
        self.isManifestLoaded = true
        // Entries whose file is gone, and files no entry names (a partial unzip, a file the manifest never got to); the
        // catalog after that (it reads the manifest's unlisted packs: the review of phase 2).
        self.manifest.downloaded.removeAll(where: { !fileManager.fileExists(atPath: self.fileURL($0).path) })
        self.refreshCatalog()
        let named = Set(self.manifest.downloaded.map { self.fileURL($0).lastPathComponent } + ["manifest.json"])
        for name in (try? fileManager.contentsOfDirectory(atPath: self.folder.path)) ?? [] where !named.contains(name) {
            self.log?("models: removing the leftover \(name)")
            try? fileManager.removeItem(at: self.folder.appendingPathComponent(name))
        }
        self.saveManifest()
    }

    private func saveManifest() {
        // A file's languages go with it.
        if let languages = self.manifest.fileLanguages {
            let present = Set(self.manifest.downloaded.map { String($0.documentId) })
            self.manifest.fileLanguages = languages.filter { present.contains($0.key) }
        }
        // Never over a manifest that couldn't be read.
        guard self.isManifestLoaded, let data = try? JSONEncoder().encode(self.manifest) else {
            return
        }
        try? data.write(to: self.manifestURL, options: .atomic)
    }
}
