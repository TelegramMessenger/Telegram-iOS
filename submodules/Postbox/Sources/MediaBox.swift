import Foundation
import SwiftSignalKit
import ManagedFile
import RangeSet

private final class ResourceStatusContext {
    var status: MediaResourceStatus?
    let subscribers = Bag<(MediaResourceStatus) -> Void>()
    let disposable: Disposable
    
    init(disposable: Disposable) {
        self.disposable = disposable
    }
}

private final class ResourceDataContext {
    var data: MediaResourceData
    var processedFetch: Bool = false
    let progresiveDataSubscribers = Bag<(waitUntilFetchStatus: Bool, sink: (MediaResourceData) -> Void)>()
    let completeDataSubscribers = Bag<(waitUntilFetchStatus: Bool, sink: (MediaResourceData) -> Void)>()
    
    var fetchDisposable: Disposable?
    let fetchSubscribers = Bag<Void>()
    
    init(data: MediaResourceData) {
        self.data = data
    }
}

public enum ResourceDataRangeMode {
    case complete
    case incremental
    case partial
}

public enum FetchResourceSourceType {
    case local
    case remote
}

public enum FetchResourceError {
    case generic
}

public struct ResourceStorePaths {
    public let partial: String
    public let complete: String
}

public struct MediaResourceData: Equatable {
    public let storagePath: String
    public let offset: Int64
    public let size: Int64
    public let complete: Bool
    
    public init(path: String, offset: Int64, size: Int64, complete: Bool) {
        self.storagePath = path
        self.offset = offset
        self.size = size
        self.complete = complete
    }

    @available(macOS, deprecated, message: "The file may be encrypted: use read(), reader(), lease(fileName:) or export(to:), or storagePath for file management")
    public var path: String {
        return self.storagePath
    }
}

public protocol MediaResourceDataFetchCopyLocalItem {
    func copyTo(url: URL) -> Bool
}

public enum MediaBoxFetchPriority: Int32 {
    case `default` = 0
    case elevated = 1
    case maximum = 2
}

public enum MediaResourceDataFetchResult {
    case dataPart(resourceOffset: Int64, data: Data, range: Range<Int64>, complete: Bool)
    case resourceSizeUpdated(Int64)
    case progressUpdated(Float)
    case replaceHeader(data: Data, range: Range<Int64>)
    case moveLocalFile(path: String)
    case moveTempFile(file: TempBoxFile)
    case copyLocalItem(MediaResourceDataFetchCopyLocalItem)
    case reset
}

public enum MediaResourceDataFetchError {
    case generic
}

public enum CachedMediaResourceRepresentationResult {
    case reset
    case data(Data)
    case done
    case temporaryPath(String)
    case tempFile(TempBoxFile)
}

public enum CachedMediaRepresentationKeepDuration {
    case general
    case shortLived
}

private struct CachedMediaResourceRepresentationKey: Hashable {
    let resourceId: String?
    let representation: String
}

private final class CachedMediaResourceRepresentationSubscriber {
    let update: (MediaResourceData) -> Void
    let onlyComplete: Bool
    
    init(update: @escaping (MediaResourceData) -> Void, onlyComplete: Bool) {
        self.update = update
        self.onlyComplete = onlyComplete
    }
}

private final class CachedMediaResourceRepresentationContext {
    var currentData: MediaResourceData?
    let dataSubscribers = Bag<CachedMediaResourceRepresentationSubscriber>()
    let disposable = MetaDisposable()
    var initialized = false
}

public enum ResourceDataRequestOption {
    case complete(waitUntilFetchStatus: Bool)
    case incremental(waitUntilFetchStatus: Bool)
}

private final class MediaBoxKeepResourceContext {
    let subscribers = Bag<Void>()
    
    var isEmpty: Bool {
        return self.subscribers.isEmpty
    }
}

public final class MediaBox {
    public let basePath: String
    public let isMainProcess: Bool
    
    private let statusQueue = Queue()
    private let concurrentQueue = Queue.concurrentDefaultQueue()
    public let dataQueue = Queue(name: "MediaBox-Data")
    public let dataFileManager: MediaBoxFileManager
    private let cacheQueue = Queue()
    private let timeBasedCleanup: TimeBasedCleanup
    
    public let storageBox: StorageBox
    public let cacheStorageBox: StorageBox
    
    private let didRemoveResourcesPipe = ValuePipe<Void>()
    public var didRemoveResources: Signal<Void, NoError> {
        return .single(Void()) |> then(self.didRemoveResourcesPipe.signal())
    }
    
    private var statusContexts: [MediaResourceId: ResourceStatusContext] = [:]
    private var cachedRepresentationContexts: [CachedMediaResourceRepresentationKey: CachedMediaResourceRepresentationContext] = [:]
    let resourceStorageAccess = MediaBoxResourceAccess()
    private let purgeJournal: MediaBoxPurgeJournal
    
    var fileContexts: [MediaResourceId: MediaBoxFileContext] = [:]
    public let encryption: MediaBoxEncryption
    private var keepResourceContexts: [MediaResourceId: MediaBoxKeepResourceContext] = [:]
    
    private var wrappedFetchResource = Promise<(MediaResource, Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError>, MediaResourceFetchParameters?) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>>()

    public var fetchResource: ((MediaResource, Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError>, MediaResourceFetchParameters?) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>)? {
        didSet {
            if let fetchResource = self.fetchResource {
                wrappedFetchResource.set(.single(fetchResource))
            } else {
                wrappedFetchResource.set(.never())
            }
        }
    }
    
    public var wrappedFetchCachedResourceRepresentation = Promise<(MediaResource, CachedMediaResourceRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError>>()
    public var fetchCachedResourceRepresentation: ((MediaResource, CachedMediaResourceRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError>)? {
        didSet {
            if let fetchCachedResourceRepresentation = self.fetchCachedResourceRepresentation {
                wrappedFetchCachedResourceRepresentation.set(.single(fetchCachedResourceRepresentation))
            } else {
                wrappedFetchCachedResourceRepresentation.set(.never())
            }
        }
    }
    
    lazy var ensureDirectoryCreated: Void = {
        let _ = try? FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true, attributes: nil)
        let _ = try? FileManager.default.createDirectory(atPath: self.basePath + "/cache", withIntermediateDirectories: true, attributes: nil)
        let _ = try? FileManager.default.createDirectory(atPath: self.basePath + "/short-cache", withIntermediateDirectories: true, attributes: nil)
    }()
    
    public init(basePath: String, isMainProcess: Bool) {
        self.basePath = basePath
        self.isMainProcess = isMainProcess
        self.encryption = MediaBoxEncryption(configuredMarkerPath: basePath + "/" + MediaBoxEncryption.configuredMarkerName)
        MediaBoxEncryptionRegistry.register(basePath: basePath, encryption: self.encryption)
        self.purgeJournal = MediaBoxPurgeJournal(directory: basePath + "/.purge-journal")
        
        self.storageBox = StorageBox(logger: StorageBox.Logger(impl: { string in
            postboxLog(string)
        }), basePath: basePath + "/storage", isMainProcess: isMainProcess)
        self.cacheStorageBox = StorageBox(logger: StorageBox.Logger(impl: { string in
            postboxLog(string)
        }), basePath: basePath + "/cache-storage", isMainProcess: isMainProcess)
        
        self.timeBasedCleanup = TimeBasedCleanup(storageBox: self.storageBox, cacheStorageBox: self.cacheStorageBox, generalPaths: [
            self.basePath + "/cache",
            self.basePath + "/animation-cache"
        ], totalSizeBasedPath: self.basePath, shortLivedPaths: [
            self.basePath + "/short-cache"
        ])
        
        self.dataFileManager = MediaBoxFileManager(queue: self.dataQueue)
        
        let _ = self.ensureDirectoryCreated
        
        if isMainProcess {
            self.finishPendingPurges()
            Queue.concurrentBackgroundQueue().async {
                let _ = MediaBox.removeEncryptionScratchFilesIfConfiguredBefore(basePath: basePath, olderThan: Int(Date().timeIntervalSince1970) - 10 * 60)
            }
            Queue.concurrentBackgroundQueue().after(30.0, { [weak self] in
                self?.removeStaleEmptyPartialFiles(olderThan: Int(Date().timeIntervalSince1970) - 24 * 60 * 60, completion: { _ in })
            })
        }
    }
    
    public static var encryptsNewMediaByDefault: Bool = false

    public func protect(directory: String) {
        MediaBoxEncryptionRegistry.register(basePath: directory, encryption: self.encryption)
    }

    func hasKeepResourceContext(_ id: MediaResourceId) -> Bool {
        return self.keepResourceContexts[id] != nil
    }

    func hasOpenRepresentationContext(resourceId: String) -> Bool {
        return self.cachedRepresentationContexts.keys.contains(where: { ($0.resourceId ?? $0.representation) == resourceId })
    }

    public static var migrationDelay: Double = 60.0

    static func recordedEncryptionKeyId(markerPath: String) -> UInt32? {
        guard let data = FileManager.default.contents(atPath: markerPath), data.count == 4 else {
            return nil
        }
        let bytes = [UInt8](data)
        return UInt32(bytes[0]) | (UInt32(bytes[1]) << 8) | (UInt32(bytes[2]) << 16) | (UInt32(bytes[3]) << 24)
    }

    public func configureEncryption(key: MediaBoxEncryptionKey) {
        let markerPath = self.basePath + "/" + MediaBoxEncryption.configuredMarkerName
        let recordedKeyId = MediaBox.recordedEncryptionKeyId(markerPath: markerPath)
        self.encryption.keyProvider = {
            return key
        }
        self.encryption.encryptsWrites = MediaBox.encryptsNewMediaByDefault
        var replacedKey = false
        if self.isMainProcess && recordedKeyId != key.id {
            replacedKey = recordedKeyId != nil
            let id = key.id
            let _ = try? Data([UInt8(id & 0xff), UInt8((id >> 8) & 0xff), UInt8((id >> 16) & 0xff), UInt8((id >> 24) & 0xff)]).write(to: URL(fileURLWithPath: markerPath), options: [.atomic])
        }
        if self.isMainProcess && MediaBox.encryptsNewMediaByDefault {
            let basePath = self.basePath
            if replacedKey {
                postboxLog("MediaBoxEncryption: \(basePath) has a new key, files sealed with the previous one are removed")
            }
            Queue.concurrentBackgroundQueue().after(replacedKey ? 0.0 : MediaBox.migrationDelay, { [weak self] in
                self?.migrateExistingFilesToEncryption(completion: { result in
                    postboxLog("MediaBoxEncryption: migration of \(basePath): encrypted \(result.encrypted), already \(result.alreadyEncrypted), deferred \(result.deferred), failed \(result.failed), stale partials removed \(result.removedStalePartials), unreadable removed \(result.removedUnreadable)")
                })
            })
        }
    }

    public var isEncryptionConfigured: Bool {
        return self.encryption.isConfigured
    }

    public var encryptionKeyProvider: (() -> MediaBoxEncryptionKey?)? {
        get {
            return self.encryption.keyProvider
        }
        set {
            self.encryption.keyProvider = newValue
        }
    }
    
    public var encryptWrites: Bool {
        get {
            return self.encryption.encryptsWrites
        }
        set {
            self.encryption.encryptsWrites = newValue
        }
    }
    
    public func contentReader(path: String) -> MediaBoxFileReader.OpenResult {
        return self.encryption.openReader(path: path)
    }
    
    public func readContent(_ data: MediaResourceData) -> Data? {
        guard case let .reader(reader) = self.encryption.openReader(path: data.storagePath) else {
            return nil
        }
        if data.offset == 0 && data.size == reader.contentSize {
            return reader.readAll()
        }
        let lowerBound = min(max(0, data.offset), reader.contentSize)
        let upperBound = min(max(lowerBound, data.offset + data.size), reader.contentSize)
        if upperBound - lowerBound > Int64(Int.max) {
            return nil
        }
        return reader.readData(offset: lowerBound, count: Int(upperBound - lowerBound))
    }
    
    public func setMaxStoreTimes(general: Int32, shortLived: Int32, gigabytesLimit: Int32) {
        self.timeBasedCleanup.setMaxStoreTimes(general: general, shortLived: shortLived, gigabytesLimit: gigabytesLimit)
    }
    
    static func removeEncryptionScratchFilesIfConfiguredBefore(basePath: String, olderThan minTimestamp: Int, listDirectory: (String) -> [String]? = { try? FileManager.default.contentsOfDirectory(atPath: $0) }) -> Bool {
        var value = stat()
        if lstat(basePath + "/" + MediaBoxEncryption.configuredMarkerName, &value) != 0 {
            return false
        }
        MediaBox.removeEncryptionScratchFiles(directories: [basePath, basePath + "/cache", basePath + "/short-cache"], olderThan: minTimestamp, listDirectory: listDirectory)
        return true
    }
    
    static func removeEncryptionScratchFiles(directories: [String], olderThan minTimestamp: Int, listDirectory: (String) -> [String]? = { try? FileManager.default.contentsOfDirectory(atPath: $0) }) {
        for directory in directories {
            guard let names = listDirectory(directory) else {
                continue
            }
            for name in names where MediaBoxEncryption.isScratchFileName(name) {
                let path = directory + "/" + name
                var value = stat()
                if lstat(path, &value) == 0, (value.st_mode & S_IFMT) == S_IFREG, value.st_mtimespec.tv_sec < minTimestamp {
                    unlink(path)
                }
            }
        }
    }
    
    public static func idForFileName(name: String) -> String {
        if name.hasSuffix("_partial.meta") {
            return String(name[name.startIndex ..< name.index(name.endIndex, offsetBy: -13)])
        } else if name.hasSuffix("_partial") {
            return String(name[name.startIndex ..< name.index(name.endIndex, offsetBy: -8)])
        } else {
            return name
        }
    }
    
    private func fileNameForId(_ id: MediaResourceId) -> String {
        return "\(id.stringRepresentation)"
    }
    
    private func fileNameForId(_ id: String) -> String {
        return "\(id)"
    }
    
    private func pathForId(_ id: MediaResourceId) -> String {
        return "\(self.basePath)/\(fileNameForId(id))"
    }
    
    public func storePathsForId(_ id: MediaResourceId) -> ResourceStorePaths {
        return ResourceStorePaths(partial: "\(self.basePath)/\(fileNameForId(id))_partial", complete: "\(self.basePath)/\(fileNameForId(id))")
    }
    
    public func fileSizeForId(_ id: MediaResourceId) -> Int64 {
        let paths = self.storePathsForId(id)
        if let size = fileSize(paths.complete, useTotalFileAllocatedSize: false) {
            return size
        } else if let size = fileSize(paths.partial, useTotalFileAllocatedSize: true) {
            return size
        } else {
            return 0
        }
    }
    
    private func fileNamesForId(_ id: MediaResourceId) -> ResourceStorePaths {
        return ResourceStorePaths(partial: "\(fileNameForId(id))_partial", complete: "\(fileNameForId(id))")
    }
    
    private func cachedRepresentationPathsForId(_ id: String, representationId: String, keepDuration: CachedMediaRepresentationKeepDuration) -> ResourceStorePaths {
        let cacheString: String
        switch keepDuration {
            case .general:
                cacheString = "cache"
            case .shortLived:
                cacheString = "short-cache"
        }
        return ResourceStorePaths(partial:  "\(self.basePath)/\(cacheString)/\(fileNameForId(id))_partial:\(representationId)", complete: "\(self.basePath)/\(cacheString)/\(fileNameForId(id)):\(representationId)")
    }
    
    @available(macOS, deprecated, message: "The file may be encrypted: read it with MediaBoxContent, or use the StoragePath variant for file management")
    public func cachedRepresentationPathForId(_ id: String, representationId: String, keepDuration: CachedMediaRepresentationKeepDuration) -> String {
        return self.cachedRepresentationStoragePathForId(id, representationId: representationId, keepDuration: keepDuration)
    }

    public func cachedRepresentationStoragePathForId(_ id: String, representationId: String, keepDuration: CachedMediaRepresentationKeepDuration) -> String {
        let cacheString: String
        switch keepDuration {
            case .general:
                cacheString = "cache"
            case .shortLived:
                cacheString = "short-cache"
        }
        return "\(self.basePath)/\(cacheString)/\(fileNameForId(id)):\(representationId)"
    }
    
    @available(macOS, deprecated, message: "The file may be encrypted: read it with MediaBoxContent, or use the StoragePath variant for file management")
    public func cachedRepresentationCompletePath(_ id: MediaResourceId, representation: CachedMediaResourceRepresentation) -> String {
        return self.cachedRepresentationStoragePath(id, representation: representation)
    }

    public func cachedRepresentationStoragePath(_ id: MediaResourceId, representation: CachedMediaResourceRepresentation) -> String {
        let cacheString: String
        switch representation.keepDuration {
        case .general:
            cacheString = "cache"
        case .shortLived:
            cacheString = "short-cache"
        }
        return "\(self.basePath)/\(cacheString)/\(fileNameForId(id)):\(representation.uniqueId)"
    }
    
    @available(macOS, deprecated, message: "The file may be encrypted: read it with MediaBoxContent, or use the StoragePath variant for file management")
    public func cachedRepresentationCompletePath(_ id: MediaResourceId, keepDuration: CachedMediaRepresentationKeepDuration, representationId: String) -> String {
        return self.cachedRepresentationStoragePath(id, keepDuration: keepDuration, representationId: representationId)
    }

    public func cachedRepresentationStoragePath(_ id: MediaResourceId, keepDuration: CachedMediaRepresentationKeepDuration, representationId: String) -> String {
        let cacheString: String
        switch keepDuration {
        case .general:
            cacheString = "cache"
        case .shortLived:
            cacheString = "short-cache"
        }
        return "\(self.basePath)/\(cacheString)/\(fileNameForId(id)):\(representationId)"
    }
    
    @available(macOS, deprecated, message: "The file may be encrypted: read it with MediaBoxContent, or use the StoragePath variant for file management")
    public func shortLivedResourceCachePathPrefix(_ id: MediaResourceId) -> String {
        return self.shortLivedResourceCacheStoragePathPrefix(id)
    }

    public func shortLivedResourceCacheStoragePathPrefix(_ id: MediaResourceId) -> String {
        let cacheString = "short-cache"
        return "\(self.basePath)/\(cacheString)/\(fileNameForId(id))"
    }
    
    public func suspendResourceStorage(_ ids: [MediaResourceId]) {
        let names = Set(ids.map(\.stringRepresentation))
        self.resourceStorageAccess.suspend(Array(names))
        self.dataQueue.async {
            self.cancelResourceContexts(names)
        }
    }

    public func trackResourceStorage(_ id: MediaResourceId) {
        if self.resourceStorageAccess.track(id.stringRepresentation) {
            self.purgeJournal.add([id.stringRepresentation])
        }
    }

    public func purgeResourceStorage(_ ids: [MediaResourceId], scanDirectories: Bool = false, completion: @escaping () -> Void = {}) {
        let names = Set(ids.map(\.stringRepresentation))
        if names.isEmpty {
            completion()
            return
        }
        let generations = self.resourceStorageAccess.invalidate(Array(names))
        self.purgeJournal.add(names)
        let basePath = self.basePath
        let removeFiles: (String, Set<String>, [String]) -> Void = { name, recorded, leftovers in
            let paths = self.storePathsForId(MediaResourceId(name))
            unlink(paths.complete)
            unlink(paths.partial)
            unlink(paths.partial + ".meta")
            for path in recorded {
                unlink(path)
            }
            for path in leftovers {
                unlink(path)
            }
        }
        let finish: (Set<String>) -> Void = { purged in
            self.purgeJournal.remove(purged, includingAbandoned: scanDirectories, where: { name in
                guard let generation = generations[name] else { return false }
                return self.resourceStorageAccess.isPurged(name, generation: generation)
            })
            self.notifyRemovedResources(purged.map(MediaResourceId.init))
            completion()
        }
        self.dataQueue.async {
            self.cancelResourceContexts(names)
            self.resourceStorageAccess.waitForWriters(generations)
            var purged = Set<String>()
            for name in names {
                guard let generation = generations[name] else { continue }
                if self.resourceStorageAccess.purge(name, generation: generation, { recorded in removeFiles(name, recorded, []) }) {
                    purged.insert(name)
                }
            }
            if !scanDirectories {
                finish(purged)
                return
            }
            DispatchQueue.global(qos: .utility).async {
                let leftovers = MediaBox.purgeLeftovers(basePath: basePath, names: names)
                self.dataQueue.async {
                    var purged = Set<String>()
                    for name in names {
                        guard let generation = generations[name] else { continue }
                        if self.resourceStorageAccess.purge(name, generation: generation, { recorded in removeFiles(name, recorded, leftovers[name] ?? []) }) {
                            purged.insert(name)
                        }
                    }
                    finish(purged)
                }
            }
        }
    }

    public func isResourceStorageSuspended(_ id: MediaResourceId) -> Bool {
        return self.resourceStorageAccess.isSuspended(id.stringRepresentation)
    }

    private func finishPendingPurges() {
        let names = self.purgeJournal.abandoned()
        if !names.isEmpty {
            self.purgeResourceStorage(names.map(MediaResourceId.init), scanDirectories: true)
        }
    }

    private func notifyRemovedResources(_ ids: [MediaResourceId]) {
        if ids.isEmpty {
            return
        }
        self.statusQueue.async {
            for id in ids {
                if let context = self.statusContexts[id] {
                    context.status = .Remote(progress: 0.0)
                    for f in context.subscribers.copyItems() {
                        f(.Remote(progress: 0.0))
                    }
                }
            }
            self.didRemoveResourcesPipe.putNext(Void())
        }
    }

    private func cancelResourceContexts(_ names: Set<String>) {
        let matching = self.cachedRepresentationContexts.keys.filter { names.contains($0.resourceId ?? $0.representation) }
        for key in matching {
            self.cachedRepresentationContexts.removeValue(forKey: key)?.disposable.dispose()
        }
        for name in names {
            let id = MediaResourceId(name)
            self.fileContexts[id]?.cancelFullRangeFetches()
            self.fileContexts.removeValue(forKey: id)
        }
    }

    private static func purgeLeftovers(basePath: String, names: Set<String>) -> [String: [String]] {
        var result: [String: [String]] = [:]
        MediaBox.enumerateDirectory(basePath) { entry in
            var index = entry.startIndex
            while let dot = entry[index...].firstIndex(of: ".") {
                let owner = String(entry[entry.startIndex ..< dot])
                let suffix = entry[entry.index(after: dot)...]
                if names.contains(owner) && MediaBox.isLinkSuffix(suffix, ownerHasDot: owner.contains(".")) {
                    result[owner, default: []].append(basePath + "/" + entry)
                    return
                }
                index = entry.index(after: dot)
            }
        }
        for folder in ["cache", "short-cache"] {
            let directory = basePath + "/" + folder
            MediaBox.enumerateDirectory(directory) { entry in
                var index = entry.startIndex
                while let colon = entry[index...].firstIndex(of: ":") {
                    var owner = String(entry[entry.startIndex ..< colon])
                    if !names.contains(owner) && owner.hasSuffix("_partial") {
                        owner.removeLast("_partial".count)
                    }
                    if names.contains(owner) {
                        result[owner, default: []].append(directory + "/" + entry)
                        return
                    }
                    index = entry.index(after: colon)
                }
            }
        }
        return result
    }

    private static func isLinkSuffix(_ suffix: Substring, ownerHasDot: Bool) -> Bool {
        if suffix.isEmpty {
            return false
        }
        if ownerHasDot {
            return suffix.count <= 8 && suffix.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        } else {
            return !suffix.contains("/") && !suffix.contains(where: { $0.isWhitespace })
        }
    }

    private static func enumerateDirectory(_ path: String, _ f: (String) -> Void) {
        guard let directory = opendir(path) else { return }
        defer { closedir(directory) }
        while let entry = readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                return pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name != "." && name != ".." {
                f(name)
            }
        }
    }

    public func resumeResourceStorage(_ id: MediaResourceId) {
        self.resourceStorageAccess.resume(id.stringRepresentation)
    }

    public func storeResourceData(_ id: MediaResourceId, data: Data, synchronous: Bool = false) {
        let lease = self.resourceStorageAccess.lease(id.stringRepresentation)
        let begin = {
            self.resourceStorageAccess.perform(lease) {
                let paths = self.storePathsForId(id)
                if let cipher = self.encryption.writeCipher() {
                    let _ = self.encryption.writeEncrypted(data: data, to: paths.complete, cipher: cipher, atomic: true)
                } else {
                    let _ = try? data.write(to: URL(fileURLWithPath: paths.complete), options: [.atomic])
                }
            }
        }
        if synchronous {
            _ = begin()
        } else {
            self.dataQueue.async { _ = begin() }
        }
    }
    
    public func storeResourceData(_ id: MediaResourceId, range: Range<Int64>, data: Data) {
        let lease = self.resourceStorageAccess.lease(id.stringRepresentation)
        self.dataQueue.async {
            self.resourceStorageAccess.perform(lease) {
                if let (fileContext, dispose) = self.fileContext(for: id) {
                    fileContext.internalStore(data: data, range: range)
                    dispose()
                }
            }
        }
    }

    public func moveResourceData(_ id: MediaResourceId, fromTempPath: String) {
        let lease = self.resourceStorageAccess.lease(id.stringRepresentation)
        self.dataQueue.async {
            self.resourceStorageAccess.perform(lease) {
                let paths = self.storePathsForId(id)
                if let cipher = self.encryption.writeCipher() {
                    if self.encryption.encryptFile(from: fromTempPath, to: paths.complete, cipher: cipher) {
                        unlink(fromTempPath)
                    }
                } else {
                    let _ = try? FileManager.default.moveItem(at: URL(fileURLWithPath: fromTempPath), to: URL(fileURLWithPath: paths.complete))
                }
            }
        }
    }

    public func moveResourceData(_ id: MediaResourceId, toTempPath: String) {
        let lease = self.resourceStorageAccess.lease(id.stringRepresentation)
        self.dataQueue.async {
            self.resourceStorageAccess.perform(lease) {
                let paths = self.storePathsForId(id)
                if self.encryption.isConfigured && mediaBoxFileHasHeader(path: paths.complete) {
                    if self.encryption.decryptFile(from: paths.complete, to: toTempPath) {
                        unlink(paths.complete)
                    }
                } else {
                    let _ = try? FileManager.default.moveItem(at: URL(fileURLWithPath: paths.complete), to: URL(fileURLWithPath: toTempPath))
                }
            }
        }
    }

    public func copyResourceData(_ id: MediaResourceId, fromTempPath: String) {
        let lease = self.resourceStorageAccess.lease(id.stringRepresentation)
        self.dataQueue.async {
            self.resourceStorageAccess.perform(lease) {
                let _ = self.copyResourceDataNow(id, fromTempPath: fromTempPath)
            }
        }
    }
    
    public func copyResourceData(_ id: MediaResourceId, fromTempPath: String, synchronous: Bool) -> Bool {
        if !synchronous {
            self.copyResourceData(id, fromTempPath: fromTempPath)
            return true
        }
        let lease = self.resourceStorageAccess.lease(id.stringRepresentation)
        var copied = false
        self.resourceStorageAccess.perform(lease) {
            copied = self.copyResourceDataNow(id, fromTempPath: fromTempPath)
        }
        return copied
    }
    
    private func copyResourceDataNow(_ id: MediaResourceId, fromTempPath: String) -> Bool {
        let paths = self.storePathsForId(id)
        if let cipher = self.encryption.writeCipher() {
            return self.encryption.encryptFile(from: fromTempPath, to: paths.complete, cipher: cipher)
        } else {
            do {
                try FileManager.default.copyItem(at: URL(fileURLWithPath: fromTempPath), to: URL(fileURLWithPath: paths.complete))
                return true
            } catch {
                return false
            }
        }
    }

    public func moveResourceData(from: MediaResourceId, to: MediaResourceId, synchronous: Bool = false) {
        if from == to { return }
        let sourceLease = self.resourceStorageAccess.lease(from.stringRepresentation)
        let targetLease = self.resourceStorageAccess.lease(to.stringRepresentation)
        let begin: () -> Void = {
            self.resourceStorageAccess.perform(sourceLease) {
                self.resourceStorageAccess.perform(targetLease) {
                    let pathsFrom = self.storePathsForId(from)
                    let pathsTo = self.storePathsForId(to)
                    link(pathsFrom.partial, pathsTo.partial)
                    link(pathsFrom.complete, pathsTo.complete)
                    unlink(pathsFrom.partial)
                    unlink(pathsFrom.complete)
                }
            }
        }
        if synchronous { begin() } else { self.dataQueue.async(begin) }
    }

    public func copyResourceData(from: MediaResourceId, to: MediaResourceId, synchronous: Bool = false) {
        if from == to { return }
        let sourceLease = self.resourceStorageAccess.lease(from.stringRepresentation)
        let targetLease = self.resourceStorageAccess.lease(to.stringRepresentation)
        let begin: () -> Void = {
            self.resourceStorageAccess.perform(sourceLease) {
                self.resourceStorageAccess.perform(targetLease) {
                    let pathsFrom = self.storePathsForId(from)
                    let pathsTo = self.storePathsForId(to)
                    let _ = try? FileManager.default.copyItem(atPath: pathsFrom.partial, toPath: pathsTo.partial)
                    let _ = try? FileManager.default.copyItem(atPath: pathsFrom.complete, toPath: pathsTo.complete)
                }
            }
        }
        if synchronous { begin() } else { self.dataQueue.async(begin) }
    }

    private func isPartialFileComplete(_ path: String, size: Int64?) -> Bool {
        guard let size = size, size >= 0, self.encryption.contentSize(path) == size else {
            return false
        }
        if size == 0 {
            return true
        }
        // A write at the end can extend the file to its final length while earlier ranges are missing.
        let manager = MediaBoxFileManager(queue: nil)
        let fileMap = try? MediaBoxFileMap.read(manager: manager, path: path + ".meta")
        let range = 0 ..< size
        return fileMap?.contains(range) == range
    }

    public func resourceStatus(_ resource: MediaResource, approximateSynchronousValue: Bool = false) -> Signal<MediaResourceStatus, NoError> {
        return self.resourceStatus(resource.id, resourceSize: resource.size, approximateSynchronousValue: approximateSynchronousValue)
    }
    
    public func resourceStatus(_ resourceId: MediaResourceId, resourceSize: Int64?, approximateSynchronousValue: Bool = false) -> Signal<MediaResourceStatus, NoError> {
        let signal = Signal<MediaResourceStatus, NoError> { subscriber in
            let disposable = MetaDisposable()
            
            self.concurrentQueue.async {
                let paths = self.storePathsForId(resourceId)
                
                if let _ = fileSize(paths.complete) {
                    self.timeBasedCleanup.touch(paths: [
                        paths.complete
                    ])
                    subscriber.putNext(.Local)
                    subscriber.putCompletion()
                } else {
                    self.statusQueue.async {
                        let statusContext: ResourceStatusContext
                        var statusUpdateDisposable: MetaDisposable?
                        if let current = self.statusContexts[resourceId] {
                            statusContext = current
                        } else {
                            let statusUpdateDisposableValue = MetaDisposable()
                            statusContext = ResourceStatusContext(disposable: statusUpdateDisposableValue)
                            self.statusContexts[resourceId] = statusContext
                            statusUpdateDisposable = statusUpdateDisposableValue
                        }
                        
                        let index = statusContext.subscribers.add({ status in
                            subscriber.putNext(status)
                        })
                        
                        if let status = statusContext.status {
                            subscriber.putNext(status)
                        }
                        
                        if let statusUpdateDisposable = statusUpdateDisposable {
                            let statusQueue = self.statusQueue
                            self.dataQueue.async { [statusContext] in
                                if let (fileContext, releaseContext) = self.fileContext(for: resourceId) {
                                    let statusDisposable = fileContext.status(next: { [weak statusContext] value in
                                        statusQueue.async {
                                            if let current = self.statusContexts[resourceId], current === statusContext, current.status != value {
                                                current.status = value
                                                for subscriber in current.subscribers.copyItems() {
                                                    subscriber(value)
                                                }
                                            }
                                        }
                                    }, completed: { [weak statusContext] in
                                        statusQueue.async {
                                            if let current = self.statusContexts[resourceId], current ===  statusContext {
                                                current.subscribers.remove(index)
                                                if current.subscribers.isEmpty {
                                                    self.statusContexts.removeValue(forKey: resourceId)
                                                    current.disposable.dispose()
                                                }
                                            }
                                        }
                                    }, size: resourceSize)
                                    statusUpdateDisposable.set(ActionDisposable {
                                        statusDisposable.dispose()
                                        releaseContext()
                                    })
                                }
                            }
                        }
                        
                        disposable.set(ActionDisposable { [weak statusContext] in
                            self.statusQueue.async {
                                if let current = self.statusContexts[resourceId], current ===  statusContext {
                                    current.subscribers.remove(index)
                                    if current.subscribers.isEmpty {
                                        self.statusContexts.removeValue(forKey: resourceId)
                                        current.disposable.dispose()
                                    }
                                }
                            }
                        })
                    }
                }
            }
            
            return disposable
        }
        if approximateSynchronousValue {
            return Signal<Signal<MediaResourceStatus, NoError>, NoError> { subscriber in
                let paths = self.storePathsForId(resourceId)
                if fileSize(paths.complete) != nil || self.isPartialFileComplete(paths.partial, size: resourceSize) {
                    subscriber.putNext(.single(.Local))
                } else {
                    subscriber.putNext(.single(.Remote(progress: 0.0)) |> then(signal))
                }
                subscriber.putCompletion()
                return EmptyDisposable
            } |> switchToLatest
        } else {
            return signal
        }
    }
    
    @available(macOS, deprecated, message: "The file may be encrypted: read it with MediaBoxContent, or use the StoragePath variant for file management")
    public func resourcePath(_ resource: MediaResource) -> String {
        return self.resourceStoragePath(resource)
    }

    public func resourceStoragePath(_ resource: MediaResource) -> String {
        let paths = self.storePathsForId(resource.id)
        return paths.complete
    }
    
    @available(macOS, deprecated, message: "The file may be encrypted: read it with MediaBoxContent, or use the StoragePath variant for file management")
    public func completedResourcePath(_ resource: MediaResource, pathExtension: String? = nil) -> String? {
        return self.completedResourceStoragePath(resource, pathExtension: pathExtension)
    }

    public func completedResourceStoragePath(_ resource: MediaResource, pathExtension: String? = nil) -> String? {
        return self.completedResourceStoragePath(id: resource.id, pathExtension: pathExtension)
    }
    
    @available(macOS, deprecated, message: "The file may be encrypted: read it with MediaBoxContent, or use the StoragePath variant for file management")
    public func completedResourcePath(id: MediaResourceId, pathExtension: String? = nil) -> String? {
        return self.completedResourceStoragePath(id: id, pathExtension: pathExtension)
    }

    public func completedResourceStoragePath(id: MediaResourceId, pathExtension: String? = nil) -> String? {
        let paths = self.storePathsForId(id)
        if let _ = fileSize(paths.complete) {
            self.timeBasedCleanup.touch(paths: [
                paths.complete
            ])
            if let pathExtension = pathExtension {
                let symlinkPath = paths.complete + ".\(pathExtension)"
                guard self.resourceStorageAccess.performNow(id.stringRepresentation, recording: symlinkPath, {
                    if fileSize(symlinkPath) == nil {
                        let _ = try? FileManager.default.linkItem(atPath: paths.complete, toPath: symlinkPath)
                    }
                }) else { return nil }
                return symlinkPath
            } else {
                return paths.complete
            }
        } else {
            return nil
        }
    }

    public func resourceData(_ resource: MediaResource, pathExtension: String? = nil, option: ResourceDataRequestOption = .complete(waitUntilFetchStatus: false), attemptSynchronously: Bool = false) -> Signal<MediaResourceData, NoError> {
        return self.resourceData(id: resource.id, pathExtension: pathExtension, option: option, attemptSynchronously: attemptSynchronously)
    }
    
    public func resourceData(id: MediaResourceId, pathExtension: String? = nil, option: ResourceDataRequestOption = .complete(waitUntilFetchStatus: false), attemptSynchronously: Bool = false) -> Signal<MediaResourceData, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            let lease = pathExtension == nil ? nil : self.resourceStorageAccess.lease(id.stringRepresentation)
            
            let begin: () -> Void = {
                let paths = self.storePathsForId(id)
                
                if let completeSize = self.encryption.contentSize(paths.complete) {
                    self.timeBasedCleanup.touch(paths: [
                        paths.complete
                    ])
                    if let pathExtension = pathExtension {
                        let symlinkPath = paths.complete + ".\(pathExtension)"
                        guard self.resourceStorageAccess.perform(lease, recording: symlinkPath, {
                            if fileSize(symlinkPath) == nil {
                                let _ = try? FileManager.default.linkItem(atPath: paths.complete, toPath: symlinkPath)
                            }
                        }) else {
                            subscriber.putCompletion()
                            return
                        }
                        subscriber.putNext(MediaResourceData(path: symlinkPath, offset: 0, size: completeSize, complete: true))
                        subscriber.putCompletion()
                    } else {
                        subscriber.putNext(MediaResourceData(path: paths.complete, offset: 0, size: completeSize, complete: true))
                        subscriber.putCompletion()
                    }
                } else {
                    if attemptSynchronously, case .complete(false) = option {
                        subscriber.putNext(MediaResourceData(path: paths.partial, offset: 0, size: self.encryption.contentSize(paths.partial) ?? 0, complete: false))
                    }
                    self.dataQueue.async {
                        if let (fileContext, releaseContext) = self.fileContext(for: id) {
                            let waitUntilAfterInitialFetch: Bool
                            let incremental: Bool
                            switch option {
                                case let .complete(waitUntilFetchStatus):
                                    waitUntilAfterInitialFetch = waitUntilFetchStatus
                                    incremental = false
                                case let .incremental(waitUntilFetchStatus):
                                    waitUntilAfterInitialFetch = waitUntilFetchStatus
                                    incremental = true
                            }
                            let dataDisposable = fileContext.data(range: 0 ..< Int64.max, incremental: incremental, waitUntilAfterInitialFetch: waitUntilAfterInitialFetch, next: { value in
                                self.dataQueue.async {
                                    if value.complete {
                                        if let pathExtension = pathExtension {
                                            let symlinkPath = paths.complete + ".\(pathExtension)"
                                            guard self.resourceStorageAccess.perform(lease, recording: symlinkPath, {
                                                if fileSize(symlinkPath) == nil {
                                                    let _ = try? FileManager.default.linkItem(atPath: paths.complete, toPath: symlinkPath)
                                                }
                                            }) else {
                                                subscriber.putCompletion()
                                                return
                                            }
                                            subscriber.putNext(MediaResourceData(path: symlinkPath, offset: 0, size: value.size, complete: true))
                                        } else {
                                            subscriber.putNext(value)
                                        }
                                        subscriber.putCompletion()
                                    } else {
                                        subscriber.putNext(value)
                                    }
                                }
                            })
                            disposable.set(ActionDisposable {
                                dataDisposable.dispose()
                                releaseContext()
                            })
                        }
                    }
                }
            }
            if attemptSynchronously {
                begin()
            } else {
                self.concurrentQueue.async(begin)
            }
            
            return disposable
        }
    }
    
    private func fileContext(for id: MediaResourceId) -> (MediaBoxFileContext, () -> Void)? {
        assert(self.dataQueue.isCurrent())
        if self.resourceStorageAccess.isSuspended(id.stringRepresentation) {
            return nil
        }
        
        let resourceId = id
        
        var context: MediaBoxFileContext?
        if let current = self.fileContexts[resourceId] {
            context = current
        } else {
            let paths = self.storePathsForId(id)
            self.timeBasedCleanup.touch(paths: [
                paths.complete,
                paths.partial,
                paths.partial + ".meta"
            ])
            
            if let fileContext = MediaBoxFileContextV2Impl(queue: self.dataQueue, manager: self.dataFileManager, storageBox: self.storageBox, resourceId: id.stringRepresentation.data(using: .utf8)!, path: paths.complete, partialPath: paths.partial, metaPath: paths.partial + ".meta", encryption: self.encryption) {
                context = fileContext
                self.fileContexts[resourceId] = fileContext
            } else {
                return nil
            }
        }
        if let context = context {
            let index = context.addReference()
            let queue = self.dataQueue
            return (context, { [weak self, weak context] in
                queue.async {
                    guard let strongSelf = self, let previousContext = context, let context = strongSelf.fileContexts[resourceId], context === previousContext else {
                        return
                    }
                    context.removeReference(index)
                    if context.isEmpty {
                        strongSelf.fileContexts.removeValue(forKey: resourceId)
                    }
                }
            })
        } else {
            return nil
        }
    }
    
    public func fetchedResourceData(_ resource: MediaResource, in range: Range<Int64>, priority: MediaBoxFetchPriority = .default, parameters: MediaResourceFetchParameters?) -> Signal<Void, FetchResourceError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            
            self.dataQueue.async {
                let paths = self.storePathsForId(resource.id)
                if let _ = fileSize(paths.complete) {
                    subscriber.putCompletion()
                    return
                }
                
                if let parameters = parameters, let location = parameters.location {
                    var messageNamespace: Int32 = 0
                    var messageIdValue: Int32 = 0
                    if let messageId = location.messageId {
                        messageNamespace = messageId.namespace
                        messageIdValue = messageId.id
                    }
                    
                    self.storageBox.add(reference: StorageBox.Reference(peerId: location.peerId.toInt64(), messageNamespace: UInt8(clamping: messageNamespace), messageId: messageIdValue), to: resource.id.stringRepresentation.data(using: .utf8)!, contentType: parameters.contentType)
                } else {
                    self.storageBox.add(reference: StorageBox.Reference(peerId: 0, messageNamespace: 0, messageId: 0), to: resource.id.stringRepresentation.data(using: .utf8)!, contentType: parameters?.contentType ?? 0)
                }
                
                guard let (fileContext, releaseContext) = self.fileContext(for: resource.id) else {
                    subscriber.putCompletion()
                    return
                }
                
                var range = range
                if let parameters = parameters, !parameters.isRandomAccessAllowed {
                    range = 0 ..< range.upperBound
                }
                
                let fetchResource = self.wrappedFetchResource.get()
                let fetchedDisposable = fileContext.fetched(range: range.lowerBound ..< range.upperBound, priority: priority, fetch: { intervals in
                    return fetchResource
                    |> castError(MediaResourceDataFetchError.self)
                    |> mapToSignal { fetch in
                        return fetch(resource, intervals, parameters)
                    }
                }, error: { _ in
                    subscriber.putCompletion()
                }, completed: {
                    subscriber.putCompletion()
                })
                
                disposable.set(ActionDisposable {
                    fetchedDisposable.dispose()
                    releaseContext()
                })
            }
            
            return disposable
        }
    }

    public func resourceData(_ resource: MediaResource, size: Int64, in range: Range<Int64>, mode: ResourceDataRangeMode = .complete, notifyAboutIncomplete: Bool = false, attemptSynchronously: Bool = false) -> Signal<(Data, Bool), NoError> {
        return self.resourceData(id: resource.id, size: size, in: range, mode: mode, notifyAboutIncomplete: notifyAboutIncomplete, attemptSynchronously: attemptSynchronously)
    }
    
    public func internal_resourceData(id: MediaResourceId, size: Int64, in range: Range<Int64>) -> (file: ManagedFile, length: Int)? {
        let paths = self.storePathsForId(id)
        
        self.timeBasedCleanup.touch(paths: [
            paths.complete
        ])
        
        let isEncryptionConfigured = self.encryption.isConfigured
        
        if let file = ManagedFile(queue: nil, path: paths.complete, mode: .read), let completeSize = file.getSize() {
            if isEncryptionConfigured && completeSize >= MediaBoxFileCipher.headerLength && mediaBoxManagedFileHasHeader(file) {
                return nil
            }
            let clippedLowerBound = min(completeSize, max(0, range.lowerBound))
            let clippedUpperBound = min(completeSize, max(0, range.upperBound))
            if clippedLowerBound < clippedUpperBound && (clippedUpperBound - clippedLowerBound) <= 64 * 1024 * 1024 {
                let _ = file.seek(position: clippedLowerBound)
                return (file, Int(clippedUpperBound - clippedLowerBound))
            } else {
                return nil
            }
        } else {
            let tempManager = MediaBoxFileManager(queue: nil)
            return MediaBoxPartialFile.internal_extractPartialData(manager: tempManager, path: paths.partial, metaPath: paths.partial + ".meta", range: range, isEncryptionConfigured: isEncryptionConfigured)
        }
    }
    
    public func internal_readResourceData(id: MediaResourceId, size: Int64, in range: Range<Int64>, into buffer: UnsafeMutableRawPointer, maxCount: Int) -> Int? {
        if maxCount <= 0 {
            return 0
        }
        let paths = self.storePathsForId(id)
        
        self.timeBasedCleanup.touch(paths: [
            paths.complete
        ])
        
        switch self.encryption.openReader(path: paths.complete) {
        case let .reader(reader):
            let completeSize = reader.contentSize
            let clippedLowerBound = min(completeSize, max(0, range.lowerBound))
            let clippedUpperBound = min(completeSize, max(0, range.upperBound))
            if clippedLowerBound < clippedUpperBound && (clippedUpperBound - clippedLowerBound) <= 64 * 1024 * 1024 {
                let count = Int(min(Int64(maxCount), clippedUpperBound - clippedLowerBound))
                let result = reader.read(buffer, count: count, at: clippedLowerBound)
                return result >= 0 ? result : nil
            } else {
                return nil
            }
        case .unavailable:
            return nil
        case .missing:
            let tempManager = MediaBoxFileManager(queue: nil)
            guard let fileMap = try? MediaBoxFileMap.read(manager: tempManager, path: paths.partial + ".meta"), let clippedRange = fileMap.contains(range) else {
                return nil
            }
            guard case let .reader(reader) = self.encryption.openReader(path: paths.partial) else {
                return nil
            }
            let count = Int(min(Int64(maxCount), clippedRange.upperBound - clippedRange.lowerBound))
            if count <= 0 {
                return nil
            }
            let result = reader.read(buffer, count: count, at: clippedRange.lowerBound)
            return result >= 0 ? result : nil
        }
    }
    
    public func internal_resourceDataIsCached(id: MediaResourceId, size: Int64, in range: Range<Int64>) -> Bool {
        let paths = self.storePathsForId(id)
        
        if let _ = fileSize(paths.complete) {
            return true
        } else {
            let tempManager = MediaBoxFileManager(queue: nil)
            return MediaBoxPartialFile.internal_isPartialDataCached(manager: tempManager, path: paths.partial, metaPath: paths.partial + ".meta", range: range)
        }
    }
    
    public func resourceData(id: MediaResourceId, size: Int64, in range: Range<Int64>, mode: ResourceDataRangeMode = .complete, notifyAboutIncomplete: Bool = false, attemptSynchronously: Bool = false) -> Signal<(Data, Bool), NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            let isEncryptionConfigured = self.encryption.isConfigured
            
            if attemptSynchronously {
                let paths = self.storePathsForId(id)
                
                if !isEncryptionConfigured, let completeSize = fileSize(paths.complete) {
                    self.timeBasedCleanup.touch(paths: [
                        paths.complete
                    ])
                    
                    if let file = ManagedFile(queue: nil, path: paths.complete, mode: .read) {
                        let clippedLowerBound = min(completeSize, max(0, range.lowerBound))
                        let clippedUpperBound = min(completeSize, max(0, range.upperBound))
                        if clippedLowerBound < clippedUpperBound && (clippedUpperBound - clippedLowerBound) <= 64 * 1024 * 1024 {
                            let _ = file.seek(position: clippedLowerBound)
                            let data = file.readData(count: Int(clippedUpperBound - clippedLowerBound))
                            subscriber.putNext((data, true))
                        } else {
                            subscriber.putNext((Data(), isComplete: true))
                        }
                        subscriber.putCompletion()
                        return EmptyDisposable
                    } else {
                        let tempManager = MediaBoxFileManager(queue: nil)
                        let data = withExtendedLifetime(tempManager, {
                            return MediaBoxPartialFile.extractPartialData(manager: tempManager, path: paths.partial, metaPath: paths.partial + ".meta", range: range)
                        })
                        if let data = data {
                            subscriber.putNext((data, true))
                            subscriber.putCompletion()
                            return EmptyDisposable
                        }
                    }
                } else if isEncryptionConfigured, let _ = fileSize(paths.complete) {
                    self.timeBasedCleanup.touch(paths: [
                        paths.complete
                    ])
                    
                    if case let .reader(file) = self.encryption.openReader(path: paths.complete) {
                        let completeSize = file.contentSize
                        let clippedLowerBound = min(completeSize, max(0, range.lowerBound))
                        let clippedUpperBound = min(completeSize, max(0, range.upperBound))
                        if clippedLowerBound < clippedUpperBound && (clippedUpperBound - clippedLowerBound) <= 64 * 1024 * 1024 {
                            let data = file.readData(offset: clippedLowerBound, count: Int(clippedUpperBound - clippedLowerBound))
                            subscriber.putNext((data, true))
                        } else {
                            subscriber.putNext((Data(), isComplete: true))
                        }
                        subscriber.putCompletion()
                        return EmptyDisposable
                    } else {
                        let tempManager = MediaBoxFileManager(queue: nil)
                        let data = withExtendedLifetime(tempManager, {
                            return MediaBoxPartialFile.extractPartialContent(manager: tempManager, path: paths.partial, metaPath: paths.partial + ".meta", range: range, encryption: self.encryption)
                        })
                        if let data = data {
                            subscriber.putNext((data, true))
                            subscriber.putCompletion()
                            return EmptyDisposable
                        }
                    }
                }
            }
            
            self.dataQueue.async {
                guard let (fileContext, releaseContext) = self.fileContext(for: id) else {
                    subscriber.putCompletion()
                    return
                }
                
                let dataDisposable = fileContext.data(range: range, incremental: false, waitUntilAfterInitialFetch: false, next: { result in
                    if !isEncryptionConfigured {
                        if let file = ManagedFile(queue: self.dataQueue, path: result.storagePath, mode: .read), let fileSize = file.getSize() {
                            if result.complete {
                                let clippedLowerBound = min(result.offset, fileSize)
                                let clippedUpperBound = min(result.offset + result.size, fileSize)
                                if clippedUpperBound == clippedLowerBound {
                                    subscriber.putNext((Data(), true))
                                    subscriber.putCompletion()
                                } else if clippedUpperBound <= fileSize && (clippedUpperBound - clippedLowerBound) <= 64 * 1024 * 1024 {
                                    let _ = file.seek(position: Int64(clippedLowerBound))
                                    let resultData = file.readData(count: Int(clippedUpperBound - clippedLowerBound))
                                    subscriber.putNext((resultData, true))
                                    subscriber.putCompletion()
                                } else {
                                    assertionFailure()
                                }
                            } else {
                                switch mode {
                                    case .complete, .incremental:
                                        if notifyAboutIncomplete {
                                            subscriber.putNext((Data(), false))
                                        }
                                    case .partial:
                                        subscriber.putNext((Data(), false))
                                }
                            }
                        } else {
                            switch mode {
                                case .complete, .incremental:
                                    if notifyAboutIncomplete {
                                        subscriber.putNext((Data(), false))
                                    }
                                case .partial:
                                    subscriber.putNext((Data(), false))
                            }
                        }
                    } else if case let .reader(file) = self.encryption.openReader(path: result.storagePath) {
                        let fileSize = file.contentSize
                        if result.complete {
                            let clippedLowerBound = min(result.offset, fileSize)
                            let clippedUpperBound = min(result.offset + result.size, fileSize)
                            if clippedUpperBound == clippedLowerBound {
                                subscriber.putNext((Data(), true))
                                subscriber.putCompletion()
                            } else if clippedUpperBound <= fileSize && (clippedUpperBound - clippedLowerBound) <= 64 * 1024 * 1024 {
                                let resultData = file.readData(offset: Int64(clippedLowerBound), count: Int(clippedUpperBound - clippedLowerBound))
                                subscriber.putNext((resultData, true))
                                subscriber.putCompletion()
                            } else {
                                assertionFailure()
                            }
                        } else {
                            switch mode {
                                case .complete, .incremental:
                                    if notifyAboutIncomplete {
                                        subscriber.putNext((Data(), false))
                                    }
                                case .partial:
                                    subscriber.putNext((Data(), false))
                            }
                        }
                    } else {
                        switch mode {
                            case .complete, .incremental:
                                if notifyAboutIncomplete {
                                    subscriber.putNext((Data(), false))
                                }
                            case .partial:
                                subscriber.putNext((Data(), false))
                        }
                    }
                })
                
                disposable.set(ActionDisposable {
                    dataDisposable.dispose()
                    releaseContext()
                })
            }
            
            return disposable
        }
    }
    
    public func resourceRangesStatus(_ resource: MediaResource) -> Signal<RangeSet<Int64>, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            
            self.dataQueue.async {
                guard let (fileContext, releaseContext) = self.fileContext(for: resource.id) else {
                    subscriber.putCompletion()
                    return
                }
                
                let statusDisposable = fileContext.rangeStatus(next: { result in
                    subscriber.putNext(result)
                }, completed: {
                    subscriber.putCompletion()
                })
                
                disposable.set(ActionDisposable {
                    statusDisposable.dispose()
                    releaseContext()
                })
            }
            
            return disposable
        }
    }
    
    public func fetchedResource(_ resource: MediaResource, parameters: MediaResourceFetchParameters?, implNext: Bool = false) -> Signal<FetchResourceSourceType, FetchResourceError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            
            self.dataQueue.async {
                let paths = self.storePathsForId(resource.id)
                
                if let parameters = parameters, let location = parameters.location {
                    var messageNamespace: Int32 = 0
                    var messageIdValue: Int32 = 0
                    if let messageId = location.messageId {
                        messageNamespace = messageId.namespace
                        messageIdValue = messageId.id
                    }
                    
                    self.storageBox.add(reference: StorageBox.Reference(peerId: location.peerId.toInt64(), messageNamespace: UInt8(clamping: messageNamespace), messageId: messageIdValue), to: resource.id.stringRepresentation.data(using: .utf8)!, contentType: parameters.contentType)
                } else {
                    self.storageBox.add(reference: StorageBox.Reference(peerId: 0, messageNamespace: 0, messageId: 0), to: resource.id.stringRepresentation.data(using: .utf8)!, contentType: parameters?.contentType ?? 0)
                }
                
                if let _ = fileSize(paths.complete) {
                    if implNext {
                        subscriber.putNext(.local)
                    }
                    subscriber.putCompletion()
                } else {
                    if let (fileContext, releaseContext) = self.fileContext(for: resource.id) {
                        let fetchResource = self.wrappedFetchResource.get()
                        let fetchedDisposable = fileContext.fetchedFullRange(fetch: { ranges in
                            return fetchResource
                            |> castError(MediaResourceDataFetchError.self)
                            |> mapToSignal { fetch in
                                return fetch(resource, ranges, parameters)
                            }
                        }, error: { _ in
                            subscriber.putError(.generic)
                        }, completed: {
                            if implNext {
                                subscriber.putNext(.remote)
                            }
                            subscriber.putCompletion()
                        })
                        disposable.set(ActionDisposable {
                            fetchedDisposable.dispose()
                            releaseContext()
                        })
                    }
                }
            }
            
            return disposable
        }
    }
    
    public func keepResource(id: MediaResourceId) -> Signal<Never, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            
            let dataQueue = self.dataQueue
            self.dataQueue.async { [self] in
                let context: MediaBoxKeepResourceContext
                if let current = self.keepResourceContexts[id] {
                    context = current
                } else {
                    context = MediaBoxKeepResourceContext()
                    self.keepResourceContexts[id] = context
                }
                let index = context.subscribers.add(Void())
                
                disposable.set(ActionDisposable { [weak self, weak context] in
                    dataQueue.async {
                        guard let strongSelf = self, let context = context, let currentContext = strongSelf.keepResourceContexts[id], currentContext === context else {
                            return
                        }
                        currentContext.subscribers.remove(index)
                        if currentContext.isEmpty {
                            strongSelf.keepResourceContexts.removeValue(forKey: id)
                        }
                    }
                })
            }
            
            return disposable
        }
    }
    
    public func cancelInteractiveResourceFetch(_ resource: MediaResource) {
        self.cancelInteractiveResourceFetch(resourceId: resource.id)
    }
    
    public func cancelInteractiveResourceFetch(resourceId: MediaResourceId) {
        self.dataQueue.async {
            if let (fileContext, releaseContext) = self.fileContext(for: resourceId) {
                fileContext.cancelFullRangeFetches()
                releaseContext()
            }
        }
    }
    
    public func storeCachedResourceRepresentation(_ resource: MediaResource, representation: CachedMediaResourceRepresentation, data: Data) {
        let lease = self.resourceStorageAccess.lease(resource.id.stringRepresentation)
        self.dataQueue.async {
            let path = self.cachedRepresentationPathsForId(resource.id.stringRepresentation, representationId: representation.uniqueId, keepDuration: representation.keepDuration).complete
            self.resourceStorageAccess.perform(lease, recording: path) {
                if let pathData = path.data(using: .utf8) {
                    self.cacheStorageBox.update(id: pathData, size: Int64(data.count))
                }
                self.writeRepresentationData(data, to: path)
            }
        }
    }

    public func storeCachedResourceRepresentation(_ resource: MediaResource, representationId: String, keepDuration: CachedMediaRepresentationKeepDuration, data: Data, completion: @escaping (String) -> Void = { _ in }) {
        self.storeCachedResourceRepresentation(resource.id.stringRepresentation, representationId: representationId, keepDuration: keepDuration, data: data, completion: completion)
    }

    public func storeCachedResourceRepresentation(_ resourceId: String, representationId: String, keepDuration: CachedMediaRepresentationKeepDuration, data: Data, completion: @escaping (String) -> Void = { _ in }) {
        let lease = self.resourceStorageAccess.lease(resourceId)
        self.dataQueue.async {
            let path = self.cachedRepresentationPathsForId(resourceId, representationId: representationId, keepDuration: keepDuration).complete
            let stored = self.resourceStorageAccess.perform(lease, recording: path) {
                self.writeRepresentationData(data, to: path)
                if let pathData = path.data(using: .utf8) {
                    self.cacheStorageBox.update(id: pathData, size: Int64(data.count))
                }
            }
            completion(stored ? path : "")
        }
    }

    public func storeCachedResourceRepresentation(_ resourceId: String, representationId: String, keepDuration: CachedMediaRepresentationKeepDuration, tempFile: TempBoxFile, completion: @escaping (String) -> Void = { _ in }) {
        let lease = self.resourceStorageAccess.lease(resourceId)
        self.dataQueue.async {
            let path = self.cachedRepresentationPathsForId(resourceId, representationId: representationId, keepDuration: keepDuration).complete
            let stored = self.resourceStorageAccess.perform(lease, recording: path) {
                if let cipher = self.encryption.writeCipher() {
                    if self.encryption.encryptFile(from: tempFile.path, to: path, cipher: cipher) {
                        unlink(tempFile.path)
                    }
                } else {
                    let _ = try? FileManager.default.moveItem(atPath: tempFile.path, toPath: path)
                }
                if let fileSize = fileSize(path), fileSize != 0, let pathData = path.data(using: .utf8) {
                    self.cacheStorageBox.update(id: pathData, size: fileSize)
                }
            }
            if !stored { TempBox.shared.dispose(tempFile) }
            completion(stored ? path : "")
        }
    }

    private func writeRepresentationData(_ data: Data, to path: String) {
        if let cipher = self.encryption.writeCipher() {
            let _ = self.encryption.writeEncrypted(data: data, to: path, cipher: cipher, atomic: false)
        } else {
            let _ = try? data.write(to: URL(fileURLWithPath: path))
        }
    }
    
    private func storeRepresentationFile(from temporaryPath: String, to completePath: String) {
        if let cipher = self.encryption.writeCipher() {
            let _ = self.encryption.encryptFile(from: temporaryPath, to: completePath, cipher: cipher)
            unlink(temporaryPath)
        } else {
            rename(temporaryPath, completePath)
        }
    }
    
    private func appendRepresentationData(_ dataPart: Data, to partialPath: String) -> ManagedFile? {
        if !self.encryption.isConfigured {
            let file = ManagedFile(queue: self.dataQueue, path: partialPath, mode: .append)
            let dataCount = dataPart.count
            dataPart.withUnsafeBytes { rawBytes -> Void in
                let bytes = rawBytes.baseAddress!.assumingMemoryBound(to: UInt8.self)
                let _ = file?.write(bytes, count: dataCount)
            }
            return file
        }
        var keystream: MediaBoxFileKeystream?
        if let size = fileSize(partialPath), size > 0 {
            switch self.encryption.format(path: partialPath) ?? .plain {
            case .plain:
                break
            case let .encrypted(value):
                keystream = value
            case .unverifiable:
                self.encryption.reportUnverifiableFile(partialPath)
                return nil
            case .noKey:
                return nil
            }
        }
        if keystream == nil, (fileSize(partialPath) ?? 0) == 0, let cipher = self.encryption.writeCipher() {
            let (header, value) = cipher.makeHeader()
            let headerFile = ManagedFile(queue: self.dataQueue, path: partialPath, mode: .readwrite)
            headerFile?.truncate(count: 0)
            if headerFile?.write(header) == header.count {
                keystream = value
            } else {
                headerFile?.truncate(count: 0)
            }
        }
        let file = ManagedFile(queue: self.dataQueue, path: partialPath, mode: .append)
        let dataCount = dataPart.count
        if let keystream = keystream {
            let contentOffset = max(0, (file?.getSize() ?? 0) - MediaBoxFileCipher.headerLength)
            var encrypted = dataPart
            if keystream.apply(&encrypted, at: contentOffset) {
                let _ = file?.write(encrypted)
            }
        } else {
            dataPart.withUnsafeBytes { rawBytes -> Void in
                let bytes = rawBytes.baseAddress!.assumingMemoryBound(to: UInt8.self)
                let _ = file?.write(bytes, count: dataCount)
            }
        }
        return file
    }
    
    private static func discardCachedRepresentationResult(_ result: CachedMediaResourceRepresentationResult) {
        switch result {
        case let .temporaryPath(path): unlink(path)
        case let .tempFile(file): TempBox.shared.dispose(file)
        default: break
        }
    }

    public func cachedResourceRepresentation(_ resource: MediaResource, representation: CachedMediaResourceRepresentation, pathExtension: String? = nil, complete: Bool, fetch: Bool = true, attemptSynchronously: Bool = false) -> Signal<MediaResourceData, NoError> {
        return Signal { subscriber in
            let lease = self.resourceStorageAccess.lease(resource.id.stringRepresentation)
            let disposable = MetaDisposable()
            
            let begin: () -> Void = {
                guard self.resourceStorageAccess.isValid(lease) else { subscriber.putCompletion(); return }
                let paths = self.cachedRepresentationPathsForId(resource.id.stringRepresentation, representationId: representation.uniqueId, keepDuration: representation.keepDuration)
                if let size = self.encryption.contentSize(paths.complete) {
                    self.timeBasedCleanup.touch(paths: [
                        paths.complete
                    ])
                    
                    if let pathExtension = pathExtension {
                        let symlinkPath = paths.complete + ".\(pathExtension)"
                        guard self.resourceStorageAccess.perform(lease, recording: symlinkPath, {
                            if fileSize(symlinkPath) == nil {
                                let _ = try? FileManager.default.linkItem(atPath: paths.complete, toPath: symlinkPath)
                            }
                        }) else { subscriber.putCompletion(); return }
                        subscriber.putNext(MediaResourceData(path: symlinkPath, offset: 0, size: size, complete: true))
                        subscriber.putCompletion()
                    } else {
                        subscriber.putNext(MediaResourceData(path: paths.complete, offset: 0, size: size, complete: true))
                        subscriber.putCompletion()
                    }
                } else if fetch {
                    if attemptSynchronously && complete {
                        subscriber.putNext(MediaResourceData(path: paths.partial, offset: 0, size: 0, complete: false))
                    }
                    self.dataQueue.async { [self] in
                        guard self.resourceStorageAccess.isValid(lease) else { subscriber.putCompletion(); return }
                        let key = CachedMediaResourceRepresentationKey(resourceId: resource.id.stringRepresentation, representation: representation.uniqueId)
                        let context: CachedMediaResourceRepresentationContext
                        if let currentContext = self.cachedRepresentationContexts[key] {
                            context = currentContext
                        } else {
                            context = CachedMediaResourceRepresentationContext()
                            self.cachedRepresentationContexts[key] = context
                        }
                        
                        let index = context.dataSubscribers.add(CachedMediaResourceRepresentationSubscriber(update: { data in
                            if !complete || data.complete {
                                if let pathExtension = pathExtension, data.complete {
                                    let symlinkPath = data.storagePath + ".\(pathExtension)"
                                    guard self.resourceStorageAccess.perform(lease, recording: symlinkPath, {
                                        if fileSize(symlinkPath) == nil {
                                            let _ = try? FileManager.default.linkItem(atPath: data.storagePath, toPath: symlinkPath)
                                        }
                                    }) else { subscriber.putCompletion(); return }
                                    subscriber.putNext(MediaResourceData(path: symlinkPath, offset: data.offset, size: data.size, complete: data.complete))
                                } else {
                                    subscriber.putNext(data)
                                }
                            }
                            if data.complete {
                                subscriber.putCompletion()
                            }
                        }, onlyComplete: complete))
                        if let currentData = context.currentData {
                            if !complete || currentData.complete {
                                subscriber.putNext(currentData)
                            }
                            if currentData.complete {
                                subscriber.putCompletion()
                            }
                        } else if !complete {
                            subscriber.putNext(MediaResourceData(path: paths.partial, offset: 0, size: 0, complete: false))
                        }
                        
                        disposable.set(ActionDisposable { [weak self, weak context] in
                            guard let self else {
                                return
                            }
                            self.dataQueue.async {
                                if let currentContext = self.cachedRepresentationContexts[key], currentContext === context {
                                    currentContext.dataSubscribers.remove(index)
                                    if currentContext.dataSubscribers.isEmpty {
                                        currentContext.disposable.dispose()
                                        self.cachedRepresentationContexts.removeValue(forKey: key)
                                    }
                                }
                            }
                        })
                        
                        if !context.initialized {
                            context.initialized = true
                            let cacheStorageBox = self.cacheStorageBox
                            let signal = self.wrappedFetchCachedResourceRepresentation.get()
                            |> take(1)
                            |> mapToSignal { fetch in
                                return fetch(resource, representation)
                                |> map(Optional.init)
                            }
                            |> deliverOn(self.dataQueue)
                            context.disposable.set(signal.startStrict(next: { [weak self, weak context] next in
                                guard let strongSelf = self else {
                                    if let next { MediaBox.discardCachedRepresentationResult(next) }
                                    return
                                }
                                if let next = next {
                                    var isDone = false
                                    let stored = strongSelf.resourceStorageAccess.perform(lease, recording: paths.partial, and: paths.complete) {
                                        switch next {
                                        case let .temporaryPath(temporaryPath):
                                            strongSelf.storeRepresentationFile(from: temporaryPath, to: paths.complete)
                                            if let size = fileSize(paths.complete), let pathData = paths.complete.data(using: .utf8) {
                                                cacheStorageBox.update(id: pathData, size: size)
                                            }
                                            isDone = true
                                        case let .tempFile(tempFile):
                                            strongSelf.storeRepresentationFile(from: tempFile.path, to: paths.complete)
                                            TempBox.shared.dispose(tempFile)
                                            if let size = fileSize(paths.complete), let pathData = paths.complete.data(using: .utf8) {
                                                cacheStorageBox.update(id: pathData, size: size)
                                            }
                                            isDone = true
                                        case .reset:
                                            let file = ManagedFile(queue: strongSelf.dataQueue, path: paths.partial, mode: .readwrite)
                                            file?.truncate(count: 0)
                                            unlink(paths.complete)
                                            if let pathData = paths.complete.data(using: .utf8) {
                                                cacheStorageBox.update(id: pathData, size: 0)
                                            }
                                        case let .data(dataPart):
                                            let file = strongSelf.appendRepresentationData(dataPart, to: paths.partial)
                                            if let file = file, let size = file.getSize(), let pathData = paths.complete.data(using: .utf8) {
                                                cacheStorageBox.update(id: pathData, size: size)
                                            }
                                        case .done:
                                            link(paths.partial, paths.complete)
                                            if let size = fileSize(paths.complete), let pathData = paths.complete.data(using: .utf8) {
                                                cacheStorageBox.update(id: pathData, size: size)
                                            }
                                            isDone = true
                                        }
                                    }
                                    guard stored else {
                                        MediaBox.discardCachedRepresentationResult(next)
                                        return
                                    }
                                    if let strongSelf = self, let currentContext = strongSelf.cachedRepresentationContexts[key], currentContext === context {
                                        if isDone {
                                            currentContext.disposable.dispose()
                                            strongSelf.cachedRepresentationContexts.removeValue(forKey: key)
                                        }
                                        if let size = strongSelf.encryption.contentSize(paths.complete) {
                                            let data = MediaResourceData(path: paths.complete, offset: 0, size: size, complete: isDone)
                                            currentContext.currentData = data
                                            for subscriber in currentContext.dataSubscribers.copyItems() {
                                                if !subscriber.onlyComplete || isDone {
                                                    subscriber.update(data)
                                                }
                                            }
                                        } else if let size = strongSelf.encryption.contentSize(paths.partial) {
                                            let data = MediaResourceData(path: paths.partial, offset: 0, size: size, complete: isDone)
                                            currentContext.currentData = data
                                            for subscriber in currentContext.dataSubscribers.copyItems() {
                                                if !subscriber.onlyComplete || isDone {
                                                    subscriber.update(data)
                                                }
                                            }
                                        }
                                    }
                                } else {
                                    if let strongSelf = self, let context = strongSelf.cachedRepresentationContexts[key] {
                                        let data = MediaResourceData(path: paths.partial, offset: 0, size: 0, complete: false)
                                        context.currentData = data
                                        for subscriber in context.dataSubscribers.copyItems() {
                                            if !subscriber.onlyComplete {
                                                subscriber.update(data)
                                            }
                                        }
                                    }
                                }
                            }))
                        }
                    }
                } else {
                    subscriber.putNext(MediaResourceData(path: paths.partial, offset: 0, size: 0, complete: false))
                    subscriber.putCompletion()
                }
            }
            if attemptSynchronously {
                begin()
            } else {
                self.concurrentQueue.async(begin)
            }
            return ActionDisposable {
                disposable.dispose()
            }
        }
    }

    public func customResourceData(id: String, baseResourceId: String?, pathExtension: String?, complete: Bool, fetch: (() -> Signal<CachedMediaResourceRepresentationResult, NoError>)?, keepDuration: CachedMediaRepresentationKeepDuration, attemptSynchronously: Bool) -> Signal<MediaResourceData, NoError> {
        return Signal { subscriber in
            let lease = self.resourceStorageAccess.lease(baseResourceId ?? id)
            let disposable = MetaDisposable()

            let begin: () -> Void = {
                guard self.resourceStorageAccess.isValid(lease) else { subscriber.putCompletion(); return }
                let paths: ResourceStorePaths
                if let baseResourceId = baseResourceId {
                    paths = self.cachedRepresentationPathsForId(MediaResourceId(baseResourceId).stringRepresentation, representationId: id, keepDuration: keepDuration)
                } else {
                    paths = self.storePathsForId(MediaResourceId(id))
                }
                if let size = self.encryption.contentSize(paths.complete) {
                    self.timeBasedCleanup.touch(paths: [
                        paths.complete
                    ])

                    if let pathExtension = pathExtension {
                        let symlinkPath = paths.complete + ".\(pathExtension)"
                        guard self.resourceStorageAccess.perform(lease, recording: symlinkPath, {
                            if fileSize(symlinkPath) == nil {
                                let _ = try? FileManager.default.linkItem(atPath: paths.complete, toPath: symlinkPath)
                            }
                        }) else { subscriber.putCompletion(); return }
                        subscriber.putNext(MediaResourceData(path: symlinkPath, offset: 0, size: size, complete: true))
                        subscriber.putCompletion()
                    } else {
                        subscriber.putNext(MediaResourceData(path: paths.complete, offset: 0, size: size, complete: true))
                        subscriber.putCompletion()
                    }
                } else if let fetch = fetch {
                    if attemptSynchronously && complete {
                        subscriber.putNext(MediaResourceData(path: paths.partial, offset: 0, size: 0, complete: false))
                    }
                    self.dataQueue.async { [self] in
                        guard self.resourceStorageAccess.isValid(lease) else { subscriber.putCompletion(); return }
                        let key = CachedMediaResourceRepresentationKey(resourceId: baseResourceId, representation: id)
                        let context: CachedMediaResourceRepresentationContext
                        if let currentContext = self.cachedRepresentationContexts[key] {
                            context = currentContext
                        } else {
                            context = CachedMediaResourceRepresentationContext()
                            self.cachedRepresentationContexts[key] = context
                        }

                        let index = context.dataSubscribers.add(CachedMediaResourceRepresentationSubscriber(update: { data in
                            if !complete || data.complete {
                                if let pathExtension = pathExtension, data.complete {
                                    let symlinkPath = data.storagePath + ".\(pathExtension)"
                                    guard self.resourceStorageAccess.perform(lease, recording: symlinkPath, {
                                        if fileSize(symlinkPath) == nil {
                                            let _ = try? FileManager.default.linkItem(atPath: data.storagePath, toPath: symlinkPath)
                                        }
                                    }) else { subscriber.putCompletion(); return }
                                    subscriber.putNext(MediaResourceData(path: symlinkPath, offset: data.offset, size: data.size, complete: data.complete))
                                } else {
                                    subscriber.putNext(data)
                                }
                            }
                            if data.complete {
                                subscriber.putCompletion()
                            }
                        }, onlyComplete: complete))
                        if let currentData = context.currentData {
                            if !complete || currentData.complete {
                                subscriber.putNext(currentData)
                            }
                            if currentData.complete {
                                subscriber.putCompletion()
                            }
                        } else if !complete {
                            subscriber.putNext(MediaResourceData(path: paths.partial, offset: 0, size: 0, complete: false))
                        }

                        disposable.set(ActionDisposable { [weak self, weak context] in
                            guard let self else {
                                return
                            }
                            self.dataQueue.async {
                                if let currentContext = self.cachedRepresentationContexts[key], currentContext === context {
                                    currentContext.dataSubscribers.remove(index)
                                    if currentContext.dataSubscribers.isEmpty {
                                        currentContext.disposable.dispose()
                                        self.cachedRepresentationContexts.removeValue(forKey: key)
                                    }
                                }
                            }
                        })

                        if !context.initialized {
                            context.initialized = true
                            let cacheStorageBox = self.cacheStorageBox
                            let signal = fetch()
                            |> deliverOn(self.dataQueue)
                            context.disposable.set(signal.startStrict(next: { [weak self, weak context] next in
                                guard let strongSelf = self else {
                                    MediaBox.discardCachedRepresentationResult(next)
                                    return
                                }
                                var isDone = false
                                let stored = strongSelf.resourceStorageAccess.perform(lease, recording: paths.partial, and: paths.complete) {
                                    switch next {
                                    case let .temporaryPath(temporaryPath):
                                        strongSelf.storeRepresentationFile(from: temporaryPath, to: paths.complete)
                                        if let size = fileSize(paths.complete), let pathData = paths.complete.data(using: .utf8) {
                                            cacheStorageBox.update(id: pathData, size: size)
                                        }
                                        isDone = true
                                    case let .tempFile(tempFile):
                                        strongSelf.storeRepresentationFile(from: tempFile.path, to: paths.complete)
                                        TempBox.shared.dispose(tempFile)
                                        if let size = fileSize(paths.complete), let pathData = paths.complete.data(using: .utf8) {
                                            cacheStorageBox.update(id: pathData, size: size)
                                        }
                                        isDone = true
                                    case .reset:
                                        let file = ManagedFile(queue: strongSelf.dataQueue, path: paths.partial, mode: .readwrite)
                                        file?.truncate(count: 0)
                                        unlink(paths.complete)
                                        if let pathData = paths.complete.data(using: .utf8) {
                                            cacheStorageBox.update(id: pathData, size: 0)
                                        }
                                    case let .data(dataPart):
                                        let file = strongSelf.appendRepresentationData(dataPart, to: paths.partial)
                                        if let file = file, let size = file.getSize(), let pathData = paths.complete.data(using: .utf8) {
                                            cacheStorageBox.update(id: pathData, size: size)
                                        }
                                    case .done:
                                        link(paths.partial, paths.complete)
                                        isDone = true
                                        if let size = fileSize(paths.complete), let pathData = paths.complete.data(using: .utf8) {
                                            cacheStorageBox.update(id: pathData, size: size)
                                        }
                                    }
                                }
                                guard stored else {
                                    MediaBox.discardCachedRepresentationResult(next)
                                    return
                                }
                                if let strongSelf = self, let currentContext = strongSelf.cachedRepresentationContexts[key], currentContext === context {
                                    if isDone {
                                        currentContext.disposable.dispose()
                                        strongSelf.cachedRepresentationContexts.removeValue(forKey: key)
                                    }
                                    if let size = strongSelf.encryption.contentSize(paths.complete) {
                                        let data = MediaResourceData(path: paths.complete, offset: 0, size: size, complete: isDone)
                                        currentContext.currentData = data
                                        for subscriber in currentContext.dataSubscribers.copyItems() {
                                            if !subscriber.onlyComplete || isDone {
                                                subscriber.update(data)
                                            }
                                        }
                                    } else if let size = strongSelf.encryption.contentSize(paths.partial) {
                                        let data = MediaResourceData(path: paths.partial, offset: 0, size: size, complete: isDone)
                                        currentContext.currentData = data
                                        for subscriber in currentContext.dataSubscribers.copyItems() {
                                            if !subscriber.onlyComplete || isDone {
                                                subscriber.update(data)
                                            }
                                        }
                                    }
                                }
                            }))
                        }
                    }
                } else {
                    subscriber.putNext(MediaResourceData(path: paths.partial, offset: 0, size: 0, complete: false))
                    subscriber.putCompletion()
                }
            }
            if attemptSynchronously {
                begin()
            } else {
                self.concurrentQueue.async(begin)
            }
            return ActionDisposable {
                disposable.dispose()
            }
        }
    }
    
    public func resourceUsage(id: MediaResourceId) -> Int64 {
        let paths = self.storePathsForId(id)
        if let size = fileSize(paths.complete) {
            return Int64(size)
        } else if let size = fileSize(paths.partial, useTotalFileAllocatedSize: true) {
            return Int64(size)
        } else {
            return 0
        }
    }
    
    public func resourceUsageWithInfo(id: MediaResourceId) -> Int32 {
        let paths = self.storePathsForId(id)
        
        var value = stat()
        
        if stat(paths.complete, &value) == 0 {
            return Int32(value.st_mtimespec.tv_sec)
        }
        
        value = stat()
        
        if stat(paths.partial, &value) == 0 {
            return Int32(value.st_mtimespec.tv_sec)
        }
        
        return 0
    }
    
    public func collectResourceCacheUsage(_ ids: [MediaResourceId]) -> Signal<[MediaResourceId: Int64], NoError> {
        return Signal { subscriber in
            self.dataQueue.async {
                var result: [MediaResourceId: Int64] = [:]
                for id in ids {
                    let wrappedId = id
                    let paths = self.storePathsForId(id)
                    if let size = fileSize(paths.complete) {
                        result[wrappedId] = Int64(size)
                    } else if let size = fileSize(paths.partial, useTotalFileAllocatedSize: true) {
                        result[wrappedId] = Int64(size)
                    }
                }
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
    
    private func updateGeneralResourceIndex(otherResourceContentType: UInt8, lowImpact: Bool, completion: @escaping () -> Void) -> Disposable {
        let basePath = self.basePath
        let storageBox = self.storageBox
        
        var isCancelled: Bool = false
        
        let processQueue = Queue(name: "UpdateResourceIndex", qos: .background)
        processQueue.async {
            if isCancelled {
                return
            }
            
            let scanContext = ScanFilesContext(path: basePath)
            
            func processStale(nextId: Data?) {
                let _ = (storageBox.enumerateItems(startingWith: nextId, limit: 1000)
                |> deliverOn(processQueue)).startStandalone(next: { ids, realNextId in
                    var staleIds: [Data] = []
                    
                    for id in ids {
                        if let name = String(data: id, encoding: .utf8) {
                            if self.resourceUsage(id: MediaResourceId(name)) == 0 {
                                staleIds.append(id)
                            }
                        } else {
                            staleIds.append(id)
                        }
                    }
                    
                    if !staleIds.isEmpty {
                        storageBox.remove(ids: staleIds)
                    }
                    
                    if realNextId == nil {
                        completion()
                    } else {
                        if lowImpact {
                            processQueue.after(0.4, {
                                processStale(nextId: realNextId)
                            })
                        } else {
                            processStale(nextId: realNextId)
                        }
                    }
                })
            }
            
            func processNext() {
                processQueue.async {
                    if isCancelled {
                        return
                    }
                    
                    let results = scanContext.nextBatch(count: 32000)
                    if results.isEmpty {
                        processStale(nextId: nil)
                        return
                    }
                    
                    storageBox.addEmptyReferencesIfNotReferenced(ids: results.filter({ !MediaBoxEncryption.isInternalFileName($0) }).map { name -> (id: Data, size: Int64) in
                        let resourceId = MediaBox.idForFileName(name: name)
                        let paths = self.storePathsForId(MediaResourceId(resourceId))
                        var size: Int64 = 0
                        if let value = fileSize(paths.complete) {
                            size = value
                        } else if let value = fileSize(paths.partial) {
                            size = value
                        }
                        return (resourceId.data(using: .utf8)!, size)
                    }, contentType: otherResourceContentType, completion: { addedCount in
                        if addedCount != 0 {
                            postboxLog("UpdateResourceIndex: added \(addedCount) unreferenced ids")
                        }
                        
                        if lowImpact {
                            processQueue.after(0.4, {
                                processNext()
                            })
                        } else {
                            processNext()
                        }
                    })
                }
            }
            
            processNext()
        }
        
        return ActionDisposable {
            isCancelled = true
        }
    }
    
    /*private func updateCacheResourceIndex(pathPrefix: String, lowImpact: Bool, completion: @escaping () -> Void) -> Disposable {
        let cacheStorageBox = self.cacheStorageBox
        
        var isCancelled: Bool = false
        
        let processQueue = Queue(name: "UpdateResourceIndex", qos: .background)
        processQueue.async {
            if isCancelled {
                return
            }
            
            let scanContext = ScanFilesContext(path: pathPrefix)
            
            func processStale(nextId: Data?) {
                let _ = (storageBox.enumerateItems(startingWith: nextId, limit: 1000)
                |> deliverOn(processQueue)).startStandalone(next: { ids, realNextId in
                    var staleIds: [Data] = []
                    
                    for id in ids {
                        if let name = String(data: id, encoding: .utf8) {
                            if self.resourceUsage(id: MediaResourceId(name)) == 0 {
                                staleIds.append(id)
                            }
                        } else {
                            staleIds.append(id)
                        }
                    }
                    
                    if !staleIds.isEmpty {
                        storageBox.remove(ids: staleIds)
                    }
                    
                    if realNextId == nil {
                        completion()
                    } else {
                        if lowImpact {
                            processQueue.after(0.4, {
                                processStale(nextId: realNextId)
                            })
                        } else {
                            processStale(nextId: realNextId)
                        }
                    }
                })
            }
            
            func processNext() {
                processQueue.async {
                    if isCancelled {
                        return
                    }
                    
                    let results = scanContext.nextBatch(count: 32000)
                    if results.isEmpty {
                        processStale(nextId: nil)
                        return
                    }
                    
                    storageBox.addEmptyReferencesIfNotReferenced(ids: results.filter({ !MediaBoxEncryption.isInternalFileName($0) }).map { name -> (id: Data, size: Int64) in
                        let resourceId = MediaBox.idForFileName(name: name)
                        let paths = self.storePathsForId(MediaResourceId(resourceId))
                        var size: Int64 = 0
                        if let value = fileSize(paths.complete) {
                            size = value
                        } else if let value = fileSize(paths.partial) {
                            size = value
                        }
                        return (resourceId.data(using: .utf8)!, size)
                    }, contentType: MediaResourceUserContentType.other.rawValue, completion: { addedCount in
                        if addedCount != 0 {
                            postboxLog("UpdateResourceIndex: added \(addedCount) unreferenced ids")
                        }
                        
                        if lowImpact {
                            processQueue.after(0.4, {
                                processNext()
                            })
                        } else {
                            processNext()
                        }
                    })
                }
            }
            
            processNext()
        }
        
        return ActionDisposable {
            isCancelled = true
        }
    }*/
    
    public func updateResourceIndex(otherResourceContentType: UInt8, lowImpact: Bool, completion: @escaping () -> Void) -> Disposable {
        return self.updateGeneralResourceIndex(otherResourceContentType: otherResourceContentType, lowImpact: lowImpact, completion: {
            completion()
        })
    }
    
    public func collectAllResourceUsage() -> Signal<[(id: String?, path: String, size: Int64)], NoError> {
        return Signal { subscriber in
            self.dataQueue.async {
                var result: [(id: String?, path: String, size: Int64)] = []
                
                var fileIds = Set<Data>()
                
                if let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: self.basePath), includingPropertiesForKeys: [.fileSizeKey, .fileResourceIdentifierKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants], errorHandler: nil) {
                    loop: for url in enumerator {
                        if let url = url as? URL {
                            if let fileId = (try? url.resourceValues(forKeys: Set([.fileResourceIdentifierKey])))?.fileResourceIdentifier as? Data {
                                if fileIds.contains(fileId) {
                                    //paths.append(url.lastPathComponent)
                                    continue loop
                                }
                            
                                if let value = (try? url.resourceValues(forKeys: Set([.fileSizeKey])))?.fileSize, value != 0 {
                                    fileIds.insert(fileId)
                                    result.append((id: MediaBoxEncryption.isInternalFileName(url.lastPathComponent) ? nil : MediaBox.idForFileName(name: url.lastPathComponent), path: url.lastPathComponent, size: Int64(value)))
                                    //paths.append(url.lastPathComponent)
                                }
                            }
                        }
                    }
                }
                
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
    
    public func collectOtherResourceUsage(excludeIds: Set<MediaResourceId>, combinedExcludeIds: Set<MediaResourceId>) -> Signal<(Int64, [String], Int64), NoError> {
        return Signal { subscriber in
            self.dataQueue.async {
                var result: Int64 = 0
                
                var excludeNames = Set<String>()
                for id in combinedExcludeIds {
                    let partial = "\(self.fileNameForId(id))_partial"
                    let meta = "\(self.fileNameForId(id))_meta"
                    let complete = self.fileNameForId(id)
                    
                    excludeNames.insert(meta)
                    excludeNames.insert(partial)
                    excludeNames.insert(complete)
                }
                
                var fileIds = Set<Data>()
                
                var paths: [String] = []
                
                if let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: self.basePath), includingPropertiesForKeys: [.fileSizeKey, .fileResourceIdentifierKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants], errorHandler: nil) {
                    loop: for url in enumerator {
                        if let url = url as? URL {
                            if excludeNames.contains(url.lastPathComponent) {
                                continue loop
                            }
                            
                            if let fileId = (try? url.resourceValues(forKeys: Set([.fileResourceIdentifierKey])))?.fileResourceIdentifier as? Data {
                                if fileIds.contains(fileId) {
                                    paths.append(url.lastPathComponent)
                                    continue loop
                                }
                            
                                if let value = (try? url.resourceValues(forKeys: Set([.fileSizeKey])))?.fileSize, value != 0 {
                                    fileIds.insert(fileId)
                                    paths.append(url.lastPathComponent)
                                    result += Int64(value)
                                }
                            }
                        }
                    }
                }
                
                var cacheResult: Int64 = 0
                
                var excludePrefixes = Set<String>()
                for id in excludeIds {
                    let cachedRepresentationPrefix = self.fileNameForId(id)
                    
                    excludePrefixes.insert(cachedRepresentationPrefix)
                }
                
                if let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: self.basePath + "/cache"), includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants], errorHandler: nil) {
                    loop: for url in enumerator {
                        if let url = url as? URL {
                            if let prefix = url.lastPathComponent.components(separatedBy: ":").first, excludePrefixes.contains(prefix) {
                                continue loop
                            }
                            
                            if let value = (try? url.resourceValues(forKeys: Set([.fileSizeKey])))?.fileSize, value != 0 {
                                paths.append("cache/" + url.lastPathComponent)
                                cacheResult += Int64(value)
                            }
                        }
                    }
                }
                
                func processRecursive(directoryPath: String, subdirectoryPath: String) {
                    if let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: directoryPath), includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants], errorHandler: nil) {
                        loop: for url in enumerator {
                            if let url = url as? URL {
                                if let prefix = url.lastPathComponent.components(separatedBy: ":").first, excludePrefixes.contains(prefix) {
                                    continue loop
                                }
                                
                                if let isDirectory = (try? url.resourceValues(forKeys: Set([.isDirectoryKey])))?.isDirectory, isDirectory {
                                    processRecursive(directoryPath: url.path, subdirectoryPath: subdirectoryPath + "/\(url.lastPathComponent)")
                                } else if let value = (try? url.resourceValues(forKeys: Set([.fileSizeKey])))?.fileSize, value != 0 {
                                    paths.append("\(subdirectoryPath)/" + url.lastPathComponent)
                                    cacheResult += Int64(value)
                                }
                            }
                        }
                    }
                }
                
                processRecursive(directoryPath: self.basePath + "/animation-cache", subdirectoryPath: "animation-cache")
                
                if let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: self.basePath + "/short-cache"), includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants], errorHandler: nil) {
                    loop: for url in enumerator {
                        if let url = url as? URL {
                            if let prefix = url.lastPathComponent.components(separatedBy: ":").first, excludePrefixes.contains(prefix) {
                                continue loop
                            }
                            
                            if let value = (try? url.resourceValues(forKeys: Set([.fileSizeKey])))?.fileSize, value != 0 {
                                paths.append("short-cache/" + url.lastPathComponent)
                                cacheResult += Int64(value)
                            }
                        }
                    }
                }
                
                subscriber.putNext((result, paths, cacheResult))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
    
    public func removeOtherCachedResources(paths: [String]) -> Signal<Float, NoError> {
        return Signal { subscriber in
            self.dataQueue.async {
                var keepPrefixes: [String] = []
                for id in self.keepResourceContexts.keys {
                    let resourcePaths = self.fileNamesForId(id)
                    keepPrefixes.append(resourcePaths.partial)
                    keepPrefixes.append(resourcePaths.complete)
                }
                
                var count: Int = 0
                let totalCount = paths.count
                if totalCount == 0 {
                    subscriber.putNext(1.0)
                    subscriber.putCompletion()
                    return
                }
                
                let reportProgress: (Int) -> Void = { count in
                    Queue.mainQueue().async {
                        subscriber.putNext(min(1.0, Float(count) / Float(totalCount)))
                    }
                }
                
                outer: for path in paths {
                    for prefix in keepPrefixes {
                        if path.starts(with: prefix) {
                            count += 1
                            continue outer
                        }
                    }
                    
                    count += 1
                    unlink(self.basePath + "/" + path)
                    reportProgress(count)
                }
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
    
    public func removeCachedResources(_ ids: [MediaResourceId], force: Bool = false, notify: Bool = false) -> Signal<Float, NoError> {
        return Signal { subscriber in
            self.dataQueue.async {
                //let uniqueIds = Set(ids.map { $0.stringRepresentation })
                let pathsToDelete: [String] = []
                
                /*for cacheType in ["cache", "short-cache"] {
                    if let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: "\(self.basePath)/\(cacheType)"), includingPropertiesForKeys: [], options: [.skipsSubdirectoryDescendants], errorHandler: nil) {
                        while let item = enumerator.nextObject() {
                            guard let url = item as? NSURL, let path = url.path, let fileName = url.lastPathComponent else {
                                continue
                            }
                            
                            if let range = fileName.range(of: ":") {
                                let resourceId = String(fileName[fileName.startIndex ..< range.lowerBound])
                                if uniqueIds.contains(resourceId) {
                                    pathsToDelete.append(path)
                                }
                            }
                        }
                    }
                }*/
                
                var count: Int = 0
                let totalCount = ids.count * 3 + pathsToDelete.count
                if totalCount == 0 {
                    subscriber.putNext(1.0)
                    subscriber.putCompletion()
                    return
                }
                
                var lastReportValue = 0
                
                let reportProgress: (Int) -> Void = { count in
                    let currentProgress = min(1.0, Float(count) / Float(totalCount))
                    let currentInteger = Int(currentProgress * 100.0)
                    if lastReportValue != currentInteger {
                        lastReportValue = currentInteger
                        subscriber.putNext(currentProgress)
                    }
                }
                
                for id in ids {
                    if !force {
                        if self.fileContexts[id] != nil {
                            count += 3
                            reportProgress(count)
                            continue
                        }
                        if self.keepResourceContexts[id] != nil {
                            count += 3
                            reportProgress(count)
                            continue
                        }
                    }
                    let paths = self.storePathsForId(id)
                    unlink(paths.complete)
                    unlink(paths.partial)
                    unlink(paths.partial + ".meta")
                    self.fileContexts.removeValue(forKey: id)
                    count += 3
                    reportProgress(count)
                }
                
                for path in pathsToDelete {
                    unlink(path)
                    count += 1
                    reportProgress(count)
                }
                
                if notify {
                    for id in ids {
                        if let context = self.statusContexts[id] {
                            context.status = .Remote(progress: 0.0)
                            for f in context.subscribers.copyItems() {
                                f(.Remote(progress: 0.0))
                            }
                        }
                    }
                }
                
                self.dataQueue.justDispatch {
                    self.didRemoveResourcesPipe.putNext(Void())
                }
                
                subscriber.putNext(1.0)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
    
    func removeStaleEmptyPartialFiles(olderThan minTimestamp: Int, completion: @escaping (Int) -> Void) {
        let basePath = self.basePath
        Queue.concurrentBackgroundQueue().async { [weak self] in
            var candidateIds: [String] = []
            var seenIds = Set<String>()
            for name in (try? FileManager.default.contentsOfDirectory(atPath: basePath)) ?? [] {
                let id: String
                if name.hasSuffix("_partial.meta") {
                    id = String(name.dropLast("_partial.meta".count))
                } else if name.hasSuffix("_partial") {
                    id = String(name.dropLast("_partial".count))
                } else {
                    continue
                }
                if id.isEmpty || seenIds.contains(id) {
                    continue
                }
                let partialPath = basePath + "/" + id + "_partial"
                if staleEmptyPartialFileState(partialPath: partialPath, metaPath: partialPath + ".meta", olderThan: minTimestamp) != nil {
                    seenIds.insert(id)
                    candidateIds.append(id)
                }
            }
            guard let strongSelf = self, !candidateIds.isEmpty else {
                completion(0)
                return
            }
            strongSelf.removeStaleEmptyPartialFiles(candidateIds: candidateIds, from: 0, olderThan: minTimestamp, removedCount: 0, completion: completion)
        }
    }
    
    private func removeStaleEmptyPartialFiles(candidateIds: [String], from startIndex: Int, olderThan minTimestamp: Int, removedCount: Int, completion: @escaping (Int) -> Void) {
        self.dataQueue.justDispatch {
            var removedCount = removedCount
            let endIndex = min(startIndex + 64, candidateIds.count)
            for index in startIndex ..< endIndex {
                let id = MediaResourceId(candidateIds[index])
                if self.fileContexts[id] != nil || self.keepResourceContexts[id] != nil {
                    continue
                }
                let paths = self.storePathsForId(id)
                let metaPath = paths.partial + ".meta"
                switch staleEmptyPartialFileState(partialPath: paths.partial, metaPath: metaPath, olderThan: minTimestamp) {
                case .emptyPartial:
                    unlink(paths.partial)
                    unlink(metaPath)
                    removedCount += 1
                case .orphanedMeta:
                    unlink(metaPath)
                    removedCount += 1
                case nil:
                    break
                }
            }
            if endIndex < candidateIds.count {
                self.removeStaleEmptyPartialFiles(candidateIds: candidateIds, from: endIndex, olderThan: minTimestamp, removedCount: removedCount, completion: completion)
            } else {
                completion(removedCount)
            }
        }
    }
    
    public func removeCachedResourcesWithResult(_ ids: [MediaResourceId], force: Bool = false, notify: Bool = false) -> Signal<[MediaResourceId], NoError> {
        return Signal { subscriber in
            self.dataQueue.async {
                var removedIds: [MediaResourceId] = []
                for id in ids {
                    if !force {
                        if self.fileContexts[id] != nil {
                            continue
                        }
                        if self.keepResourceContexts[id] != nil {
                            continue
                        }
                    }
                    let paths = self.storePathsForId(id)
                    unlink(paths.complete)
                    unlink(paths.partial)
                    unlink(paths.partial + ".meta")
                    self.fileContexts.removeValue(forKey: id)
                    removedIds.append(id)
                }
                
                if notify {
                    for id in ids {
                        if let context = self.statusContexts[id] {
                            context.status = .Remote(progress: 0.0)
                            for f in context.subscribers.copyItems() {
                                f(.Remote(progress: 0.0))
                            }
                        }
                    }
                }
                
                self.dataQueue.justDispatch {
                    self.didRemoveResourcesPipe.putNext(Void())
                }
                
                subscriber.putNext(removedIds)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
    
    public func allFileContextResourceIds() -> Signal<Set<MediaResourceId>, NoError> {
        return Signal { subscriber in
            self.dataQueue.async {
                subscriber.putNext(Set(self.fileContexts.map({ $0.key })))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    public func allFileContexts() -> Signal<[(partial: String, complete: String)], NoError> {
        return Signal { subscriber in
            self.dataQueue.async {
                var result: [(partial: String, complete: String)] = []
                for (id, _) in self.fileContexts {
                    let paths = self.storePathsForId(id)
                    result.append((partial: paths.partial, complete: paths.complete))
                }
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

}

private final class ScanFilesContext {
    private let path: String
    private var dirHandle: UnsafeMutablePointer<DIR>?
    private let pathBuffer: UnsafeMutablePointer<Int8>
    
    init(path: String) {
        self.path = path
        self.dirHandle = opendir(path)
        self.pathBuffer = malloc(2048).assumingMemoryBound(to: Int8.self)
    }
    
    deinit {
        if let dirHandle = self.dirHandle {
            closedir(dirHandle)
        }
        free(self.pathBuffer)
    }
    
    func nextBatch(count: Int) -> [String] {
        guard let dirHandle = self.dirHandle else {
            return []
        }
        
        var result: [String] = []
        
        while true {
            guard let dirp = readdir(dirHandle) else {
                closedir(dirHandle)
                self.dirHandle = nil
                break
            }
            
            if dirp.pointee.d_type != DT_REG {
                continue
            }
            
            if strncmp(&dirp.pointee.d_name.0, ".", 1024) == 0 {
                continue
            }
            if strncmp(&dirp.pointee.d_name.0, "..", 1024) == 0 {
                continue
            }
            
            strncpy(self.pathBuffer, self.path, 1024)
            strncat(self.pathBuffer, "/", 1024)
            strncat(self.pathBuffer, &dirp.pointee.d_name.0, 1024)
            
            //puts(pathBuffer)
            //puts("\n")
            
            var value = stat()
            if stat(self.pathBuffer, &value) == 0 {
                if let itemPath = String(data: Data(bytes: &dirp.pointee.d_name.0, count: Int(dirp.pointee.d_namlen)), encoding: .utf8) {
                    result.append(itemPath)
                }
                
                /*result.totalSize += UInt64(value.st_size)
                inodes.append(InodeInfo(
                    inode: value.st_ino,
                    timestamp: Int32(clamping: value.st_mtimespec.tv_sec),
                    size: UInt32(clamping: value.st_size)
                ))*/
            }
        }
        
        return result
    }
}

/*private func scanFiles(at path: String, inodes: inout [InodeInfo]) -> ScanFilesResult {
    var result = ScanFilesResult()
    
    if let dp = opendir(path) {
        let pathBuffer = malloc(2048).assumingMemoryBound(to: Int8.self)
        defer {
            free(pathBuffer)
        }
        
        while true {
            guard let dirp = readdir(dp) else {
                break
            }
            
            if strncmp(&dirp.pointee.d_name.0, ".", 1024) == 0 {
                continue
            }
            if strncmp(&dirp.pointee.d_name.0, "..", 1024) == 0 {
                continue
            }
            strncpy(pathBuffer, path, 1024)
            strncat(pathBuffer, "/", 1024)
            strncat(pathBuffer, &dirp.pointee.d_name.0, 1024)
            
            //puts(pathBuffer)
            //puts("\n")
            
            var value = stat()
            if stat(pathBuffer, &value) == 0 {
                if value.st_mtimespec.tv_sec < minTimestamp {
                    unlink(pathBuffer)
                    result.unlinkedCount += 1
                } else {
                    result.totalSize += UInt64(value.st_size)
                    inodes.append(InodeInfo(
                        inode: value.st_ino,
                        timestamp: Int32(clamping: value.st_mtimespec.tv_sec),
                        size: UInt32(clamping: value.st_size)
                    ))
                }
            }
        }
        closedir(dp)
    }
    
    return result
}*/

private enum StaleEmptyPartialFileState {
    case emptyPartial
    case orphanedMeta
}

private func staleEmptyPartialFileState(partialPath: String, metaPath: String, olderThan minTimestamp: Int) -> StaleEmptyPartialFileState? {
    var metaStat = stat()
    let hasMeta = lstat(metaPath, &metaStat) == 0
    if hasMeta {
        if (metaStat.st_mode & S_IFMT) != S_IFREG || metaStat.st_mtimespec.tv_sec >= minTimestamp {
            return nil
        }
    }
    var partialStat = stat()
    let partialResult = lstat(partialPath, &partialStat)
    let partialError = errno
    if partialResult != 0 {
        if partialError == ENOENT && hasMeta {
            return .orphanedMeta
        }
        return nil
    }
    if (partialStat.st_mode & S_IFMT) != S_IFREG || partialStat.st_size != 0 || partialStat.st_nlink != 1 || partialStat.st_mtimespec.tv_sec >= minTimestamp {
        return nil
    }
    return .emptyPartial
}
