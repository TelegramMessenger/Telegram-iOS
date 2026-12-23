import Foundation
import RangeSet
import SwiftSignalKit

public final class MediaBoxFileContextV2Impl: MediaBoxFileContext {
    private final class RangeRequest {
        let value: Range<Int64>
        let priority: MediaBoxFetchPriority
        let isFullRange: Bool
        let error: (MediaResourceDataFetchError) -> Void
        let completed: () -> Void
        
        init(
            value: Range<Int64>,
            priority: MediaBoxFetchPriority,
            isFullRange: Bool,
            error: @escaping (MediaResourceDataFetchError) -> Void,
            completed: @escaping () -> Void
        ) {
            self.value = value
            self.priority = priority
            self.isFullRange = isFullRange
            self.error = error
            self.completed = completed
        }
    }
    
    private final class StatusRequest {
        let size: Int64?
        let next: (MediaResourceStatus) -> Void
        let completed: () -> Void
        
        var reportedStatus: MediaResourceStatus?
        
        init(size: Int64?, next: @escaping (MediaResourceStatus) -> Void, completed: @escaping () -> Void) {
            self.size = size
            self.next = next
            self.completed = completed
        }
    }
    
    private final class PartialDataRequest {
        let range: Range<Int64>
        let incremental: Bool
        let next: (MediaResourceData) -> Void
        
        var waitingUntilAfterInitialFetch: Bool
        var reportedStatus: MediaResourceData?
        
        init(
            range: Range<Int64>,
            incremental: Bool,
            waitUntilAfterInitialFetch: Bool,
            next: @escaping (MediaResourceData) -> Void
        ) {
            self.range = range
            self.incremental = incremental
            self.waitingUntilAfterInitialFetch = waitUntilAfterInitialFetch
            self.next = next
        }
    }
    
    private final class RangeStatusRequest {
        let next: (RangeSet<Int64>) -> Void
        let completed: () -> Void
        
        var reportedStatus: RangeSet<Int64>?
        
        init(
            next: @escaping (RangeSet<Int64>) -> Void,
            completed: @escaping () -> Void
        ) {
            self.next = next
            self.completed = completed
        }
    }
    
    private struct MaterializedRangeRequest: Equatable {
        let range: Range<Int64>
        let priority: MediaBoxFetchPriority
        
        init(
            range: Range<Int64>,
            priority: MediaBoxFetchPriority
        ) {
            self.range = range
            self.priority = priority
        }
    }
    
    private final class PendingFetch {
        let initialFilterRanges: RangeSet<Int64>
        let ranges = Promise<[(Range<Int64>, MediaBoxFetchPriority)]>()
        let disposable: Disposable
        
        init(initialFilterRanges: RangeSet<Int64>, disposable: Disposable) {
            self.initialFilterRanges = initialFilterRanges
            self.disposable = disposable
        }
    }
    
    private final class PartialState {
        private let queue: Queue
        private let manager: MediaBoxFileManager
        private let storageBox: StorageBox?
        private let resourceId: Data
        private let partialPath: String
        private let fullPath: String
        private let metaPath: String
        
        private let destinationFile: MediaBoxFileManager.Item?
        private enum PartialStorage {
            case undecided
            case plain
            case encrypted(MediaBoxFileKeystream)
            case locked
        }
        
        private let encryption: MediaBoxEncryption
        private var partialStorage: PartialStorage
        
        private let fileMap: MediaBoxFileMap
        private var rangeRequests = Bag<RangeRequest>()
        private var statusRequests = Bag<StatusRequest>()
        private var rangeStatusRequests = Bag<RangeStatusRequest>()
        private var partialDataRequests = Bag<PartialDataRequest>()
        
        private var fetchImpl: ((Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError>) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>)?
        
        private var materializedRangeRequests: [MaterializedRangeRequest] = []
        private var pendingFetch: PendingFetch?
        private var hasPerformedAnyFetch: Bool = false
        
        private var isComplete: Bool = false
        
        init(
            queue: Queue,
            manager: MediaBoxFileManager,
            storageBox: StorageBox?,
            resourceId: Data,
            partialPath: String,
            fullPath: String,
            metaPath: String,
            encryption: MediaBoxEncryption
        ) {
            self.queue = queue
            self.manager = manager
            self.storageBox = storageBox
            self.resourceId = resourceId
            self.partialPath = partialPath
            self.fullPath = fullPath
            self.metaPath = metaPath
            self.encryption = encryption
            
            var partialDataOffset: Int64 = 0
            if !encryption.isConfigured {
                self.partialStorage = .plain
            } else if let partialSize = fileSize(self.partialPath), partialSize > 0 {
                switch encryption.format(path: self.partialPath) ?? .plain {
                case .plain:
                    self.partialStorage = .plain
                case let .encrypted(keystream):
                    self.partialStorage = .encrypted(keystream)
                    partialDataOffset = MediaBoxFileCipher.headerLength
                case .unverifiable:
                    encryption.reportUnverifiableFile(self.partialPath)
                    self.partialStorage = .locked
                    partialDataOffset = MediaBoxFileCipher.headerLength
                case .noKey:
                    self.partialStorage = .locked
                    partialDataOffset = MediaBoxFileCipher.headerLength
                }
            } else {
                self.partialStorage = .undecided
            }
            
            var discardedMap = false
            if !FileManager.default.fileExists(atPath: self.partialPath) {
                let _ = try? FileManager.default.removeItem(atPath: self.metaPath)
                self.fileMap = MediaBoxFileMap()
                self.fileMap.serialize(manager: self.manager, to: self.metaPath)
            } else {
                do {
                    let storedMap = try MediaBoxFileMap.read(manager: self.manager, path: self.metaPath)
                    // The map is only trustworthy if the partial file actually extends as
                    // far as the map says. A crash between a write and the map update, or
                    // a truncated partial, would otherwise let the map vouch for bytes that
                    // are not on disk.
                    if let lastRange = storedMap.ranges.ranges.last, lastRange.upperBound > max(0, (fileSize(self.partialPath) ?? 0) - partialDataOffset) {
                        postboxLog("MediaBoxFileContextV2Impl: discarding file map for \(self.partialPath): claims up to \(lastRange.upperBound) bytes but the partial file is shorter")
                        let _ = try? FileManager.default.removeItem(atPath: self.metaPath)
                        self.fileMap = MediaBoxFileMap()
                        self.fileMap.serialize(manager: self.manager, to: self.metaPath)
                        discardedMap = true
                    } else {
                        self.fileMap = storedMap
                    }
                } catch {
                    let _ = try? FileManager.default.removeItem(atPath: self.metaPath)
                    self.fileMap = MediaBoxFileMap()
                    discardedMap = true
                }
            }
            
            if discardedMap, case .encrypted = self.partialStorage {
                truncate(self.partialPath, 0)
                self.partialStorage = .undecided
            }
            
            self.destinationFile = self.manager.open(path: self.partialPath, mode: .readwrite)
            
            if FileManager.default.fileExists(atPath: self.fullPath) {
                self.isComplete = true
            }
        }
        
        deinit {
            self.pendingFetch?.disposable.dispose()
        }
        
        func request(
            range: Range<Int64>,
            isFullRange: Bool,
            priority: MediaBoxFetchPriority,
            fetch: @escaping (Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError>) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>,
            error: @escaping (MediaResourceDataFetchError) -> Void,
            completed: @escaping () -> Void
        ) -> Disposable {
            assert(self.queue.isCurrent())
            
            self.fetchImpl = fetch
            
            let request = RangeRequest(
                value: range,
                priority: priority,
                isFullRange: isFullRange,
                error: error,
                completed: completed
            )
            if self.updateRangeRequest(request: request) {
                self.linkCompleteFileIfFullyWritten()
                
                self.updateRequests()
                
                return EmptyDisposable
            } else {
                let index = self.rangeRequests.add(request)
                
                self.updateRequests()
                
                let queue = self.queue
                return ActionDisposable { [weak self] in
                    queue.async {
                        guard let `self` = self else {
                            return
                        }
                        self.rangeRequests.remove(index)
                        self.updateRequests()
                    }
                }
            }
        }
        
        func cancelFullRangeFetches() {
            for (index, rangeRequest) in self.rangeRequests.copyItemsWithIndices() {
                if rangeRequest.isFullRange {
                    self.rangeRequests.remove(index)
                }
            }
            self.updateRequests()
        }
        
        func status(next: @escaping (MediaResourceStatus) -> Void, completed: @escaping () -> Void, size: Int64?) -> Disposable {
            assert(self.queue.isCurrent())
            
            let request = StatusRequest(
                size: size,
                next: next,
                completed: completed
            )
            if self.updateStatusRequest(request: request) {
                return EmptyDisposable
            } else {
                let index = self.statusRequests.add(request)
                
                let queue = self.queue
                return ActionDisposable { [weak self] in
                    queue.async {
                        guard let `self` = self else {
                            return
                        }
                        self.statusRequests.remove(index)
                    }
                }
            }
        }
        
        func partialData(range: Range<Int64>, incremental: Bool, waitUntilAfterInitialFetch: Bool, next: @escaping (MediaResourceData) -> Void) -> Disposable {
            let request = PartialDataRequest(
                range: range,
                incremental: incremental,
                waitUntilAfterInitialFetch: waitUntilAfterInitialFetch && !self.hasPerformedAnyFetch,
                next: next
            )
            if self.updatePartialDataRequest(request: request) {
                return EmptyDisposable
            } else {
                let index = self.partialDataRequests.add(request)
                
                let queue = self.queue
                return ActionDisposable { [weak self] in
                    queue.async {
                        guard let `self` = self else {
                            return
                        }
                        self.partialDataRequests.remove(index)
                    }
                }
            }
        }
        
        func rangeStatus(
            next: @escaping (RangeSet<Int64>) -> Void,
            completed: @escaping () -> Void
        ) -> Disposable {
            assert(self.queue.isCurrent())
            
            let request = RangeStatusRequest(
                next: next,
                completed: completed
            )
            if self.updateRangeStatusRequest(request: request) {
                return EmptyDisposable
            } else {
                let index = self.rangeStatusRequests.add(request)
                
                let queue = self.queue
                return ActionDisposable { [weak self] in
                    queue.async {
                        guard let `self` = self else {
                            return
                        }
                        self.rangeStatusRequests.remove(index)
                    }
                }
            }
        }
        
        func internalStore(data: Data, range: Range<Int64>) {
            assert(self.queue.isCurrent())
            
            if data.count == Int(range.upperBound - range.lowerBound) {
                self.processFetchResult(result: .dataPart(resourceOffset: range.lowerBound, data: data, range: 0 ..< Int64(data.count), complete: false), from: nil)
            } else {
                assertionFailure()
            }
        }
        
        private var isUpdatingRequests = false
        private var needsRequestsUpdate = false

        private func updateRequests() {
            if self.isUpdatingRequests {
                self.needsRequestsUpdate = true
                return
            }
            self.isUpdatingRequests = true
            repeat {
                self.needsRequestsUpdate = false
                self.performUpdateRequests()
            } while self.needsRequestsUpdate
            self.isUpdatingRequests = false
        }

        private func performUpdateRequests() {
            var rangesByPriority: [MediaBoxFetchPriority: RangeSet<Int64>] = [:]
            for (index, rangeRequest) in self.rangeRequests.copyItemsWithIndices() {
                if self.updateRangeRequest(request: rangeRequest) {
                    self.rangeRequests.remove(index)
                    continue
                }
                
                if rangesByPriority[rangeRequest.priority] == nil {
                    rangesByPriority[rangeRequest.priority] = RangeSet()
                }
                rangesByPriority[rangeRequest.priority]?.formUnion(RangeSet<Int64>(rangeRequest.value))
            }
            
            let initialFilterRanges: RangeSet<Int64>
            if let current = self.pendingFetch {
                initialFilterRanges = current.initialFilterRanges
            } else {
                initialFilterRanges = self.fileMap.ranges
            }
            
            var materializedRangeRequests: [MaterializedRangeRequest] = []
            for (priority, ranges) in rangesByPriority.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                let filteredRanges = ranges.subtracting(initialFilterRanges)
                for range in filteredRanges.ranges {
                    materializedRangeRequests.append(MaterializedRangeRequest(range: range, priority: priority))
                }
            }
            
            if self.materializedRangeRequests != materializedRangeRequests {
                self.materializedRangeRequests = materializedRangeRequests
                
                if !materializedRangeRequests.isEmpty {
                    if let fetchImpl = self.fetchImpl {
                        let pendingFetch: PendingFetch
                        if let current = self.pendingFetch {
                            pendingFetch = current
                        } else {
                            let disposable = MetaDisposable()
                            pendingFetch = PendingFetch(initialFilterRanges: initialFilterRanges, disposable: disposable)
                            self.pendingFetch = pendingFetch
                            self.hasPerformedAnyFetch = true
                            
                            let queue = self.queue
                            disposable.set(fetchImpl(pendingFetch.ranges.get()).startStrict(next: { [weak self, pendingFetch] result in
                                queue.async {
                                    guard let `self` = self else {
                                        return
                                    }
                                    self.processFetchResult(result: result, from: pendingFetch)
                                }
                            }, error: { [weak self, pendingFetch] error in
                                queue.async {
                                    guard let `self` = self else {
                                        return
                                    }
                                    self.processFetchError(error: error, from: pendingFetch)
                                }
                            }))
                        }
                        pendingFetch.ranges.set(.single(materializedRangeRequests.map { request -> (Range<Int64>, MediaBoxFetchPriority) in
                            return (request.range, request.priority)
                        }))
                    }
                } else {
                    if let pendingFetch = self.pendingFetch {
                        self.pendingFetch = nil
                        pendingFetch.disposable.dispose()
                    }
                }
            }
            
            self.updateStatusRequests()
        }
        
        /// `fetch` is the fetch this result came from, or nil for a local write
        /// (`internalStore`). A result from a fetch that is no longer the pending one
        /// is dropped: its error closure may already have been queued from another
        /// thread when `updateRequests` replaced it, and acting on it would tear down
        /// the replacement.
        private func processFetchResult(result: MediaResourceDataFetchResult, from fetch: PendingFetch?) {
            assert(self.queue.isCurrent())
            
            if let fetch = fetch, self.pendingFetch !== fetch {
                return
            }
            
            // Once the complete file exists nothing here can improve on it, and a
            // trailing size update would rewrite a map for a partial file that has
            // already been removed.
            if self.isComplete {
                self.updateRequests()
                return
            }
            
            switch result {
            case let .dataPart(resourceOffset, data, dataRange, complete):
                if !self.processWrite(resourceOffset: resourceOffset, data: data, dataRange: dataRange) {
                    self.handleWriteFailure(from: fetch)
                    return
                }
                
                if complete {
                    if let maxOffset = self.fileMap.ranges.ranges.reversed().first?.upperBound {
                        let maxValue = max(resourceOffset + Int64(dataRange.count), Int64(maxOffset))
                        if self.fileMap.truncationSize != maxValue {
                            self.fileMap.truncate(maxValue)
                            self.fileMap.serialize(manager: self.manager, to: self.metaPath)
                        }
                    }
                }
            case let .resourceSizeUpdated(size):
                if self.fileMap.truncationSize != size {
                    self.fileMap.truncate(size)
                    self.fileMap.serialize(manager: self.manager, to: self.metaPath)
                }
            case let .progressUpdated(progress):
                self.fileMap.progressUpdated(progress)
                self.updateStatusRequests()
            case let .replaceHeader(data, range):
                if !self.processWrite(resourceOffset: 0, data: data, dataRange: range) {
                    self.handleWriteFailure(from: fetch)
                    return
                }
            case let .moveLocalFile(path):
                if let cipher = self.encryption.writeCipher() {
                    if self.encryption.encryptFile(from: path, to: self.fullPath, cipher: cipher) {
                        unlink(path)
                        self.processMovedFile()
                    } else {
                        postboxLog("MediaBoxFileContextV2Impl: error encrypting local file to \(self.fullPath)")
                        self.processFetchError(error: .generic, from: nil)
                    }
                } else {
                    do {
                        try FileManager.default.moveItem(atPath: path, toPath: self.fullPath)
                        self.processMovedFile()
                    } catch let e {
                        postboxLog("MediaBoxFileContextV2Impl: error moving temp file at \(self.fullPath): \(e)")
                        self.processFetchError(error: .generic, from: nil)
                    }
                }
            case let .moveTempFile(file):
                if let cipher = self.encryption.writeCipher() {
                    if self.encryption.encryptFile(from: file.path, to: self.fullPath, cipher: cipher) {
                        self.processMovedFile()
                    } else {
                        postboxLog("MediaBoxFileContextV2Impl: error encrypting temp file to \(self.fullPath)")
                        self.processFetchError(error: .generic, from: nil)
                    }
                } else {
                    do {
                        try FileManager.default.moveItem(atPath: file.path, toPath: self.fullPath)
                        self.processMovedFile()
                    } catch let e {
                        postboxLog("MediaBoxFileContextV2Impl: error moving temp file at \(self.fullPath): \(e)")
                        self.processFetchError(error: .generic, from: nil)
                    }
                }
                TempBox.shared.dispose(file)
            case let .copyLocalItem(localItem):
                if let cipher = self.encryption.writeCipher() {
                    let plainCopyPath = self.fullPath + ".mbcopy"
                    unlink(plainCopyPath)
                    if localItem.copyTo(url: URL(fileURLWithPath: plainCopyPath)), self.encryption.encryptFile(from: plainCopyPath, to: self.fullPath, cipher: cipher) {
                        unlink(plainCopyPath)
                        self.processMovedFile()
                    } else {
                        unlink(plainCopyPath)
                        postboxLog("MediaBoxFileContextV2Impl: error copying local item to \(self.fullPath)")
                        self.processFetchError(error: .generic, from: nil)
                    }
                } else if localItem.copyTo(url: URL(fileURLWithPath: self.fullPath)) {
                    self.processMovedFile()
                } else {
                    postboxLog("MediaBoxFileContextV2Impl: error copying local item to \(self.fullPath)")
                    self.processFetchError(error: .generic, from: nil)
                }
            case .reset:
                if !self.fileMap.ranges.isEmpty {
                    self.fileMap.reset()
                    self.fileMap.serialize(manager: self.manager, to: self.metaPath)
                }
                if case .encrypted = self.partialStorage {
                    self.destinationFile?.closeFile()
                    truncate(self.partialPath, 0)
                    self.partialStorage = .undecided
                }
                
            }
            
            self.linkCompleteFileIfFullyWritten()
            
            self.updateRequests()
        }
        
        /// When the map shows every byte up to the truncation size present, the
        /// partial file becomes the complete file. Once linked, the complete path is
        /// served as-is with no map behind it, so the bytes the map vouches for are
        /// flushed to disk first.
        private func linkCompleteFileIfFullyWritten() {
            if !self.isComplete, let truncationSize = self.fileMap.truncationSize, truncationSize == self.fileMap.sum {
                self.isComplete = true
                
                self.destinationFile?.sync()
                let linkResult = link(self.partialPath, self.fullPath)
                if linkResult != 0 {
                    postboxLog("MediaBoxFileContextV2Impl: error while linking \(self.partialPath): \(linkResult)")
                }
            }
        }
        
        /// Writes `dataRange` of `data` at `resourceOffset` and records it in the map.
        /// Returns false when the bytes are not known to be on disk; the caller decides
        /// what that means (a fetch fails, a local store is merely logged).
        private func processWrite(resourceOffset: Int64, data: Data, dataRange: Range<Int64>) -> Bool {
            guard let destinationFile = self.destinationFile else {
                postboxLog("MediaBoxFileContextV2Impl: no destination file for \(self.partialPath)")
                return false
            }
            
            switch self.partialStorage {
            case .locked:
                postboxLog("MediaBoxFileContextV2Impl: no key for the encrypted partial file \(self.partialPath)")
                return false
            case .undecided:
                if let cipher = self.encryption.writeCipher() {
                    let (header, keystream) = cipher.makeHeader()
                    var headerWritten = false
                    do {
                        try destinationFile.access { fd in
                            if fd.seek(position: 0) {
                                let written = header.withUnsafeBytes { rawBytes -> Int in
                                    return fd.write(rawBytes.baseAddress!, count: rawBytes.count)
                                }
                                headerWritten = written == header.count
                            }
                        }
                    } catch {
                    }
                    if !headerWritten {
                        postboxLog("MediaBoxFileContextV2Impl: error writing the encryption header at \(self.partialPath)")
                        return false
                    }
                    self.partialStorage = .encrypted(keystream)
                } else {
                    self.partialStorage = .plain
                }
            case .plain, .encrypted:
                break
            }
            if case let .encrypted(keystream) = self.partialStorage {
                return self.processEncryptedWrite(destinationFile: destinationFile, keystream: keystream, resourceOffset: resourceOffset, data: data, dataRange: dataRange)
            }
            
            var failure: String?
            do {
                try destinationFile.access { fd in
                    if fd.seek(position: resourceOffset) {
                        let written = data.withUnsafeBytes { rawBytes -> Int in
                            let bytes = rawBytes.baseAddress!.assumingMemoryBound(to: UInt8.self)
                            
                            return fd.write(bytes.advanced(by: Int(dataRange.lowerBound)), count: dataRange.count)
                        }
                        // `write(2)` may return short (disk full, file-size limit) or -1.
                        // Only a full write may be recorded in the map: the map is the
                        // authority for what is on disk, and once `sum == truncationSize`
                        // the partial is linked as the complete file with no way back.
                        if written != dataRange.count {
                            failure = "short write: \(written) of \(dataRange.count) bytes at \(resourceOffset)"
                        }
                    } else {
                        failure = "error seeking to \(resourceOffset)"
                    }
                }
            } catch let e {
                failure = "error accessing file: \(e)"
            }
            
            if let failure = failure {
                postboxLog("MediaBoxFileContextV2Impl: \(failure) at \(self.partialPath)")
                return false
            } else {
                let range: Range<Int64> = resourceOffset ..< (resourceOffset + Int64(dataRange.count))
                self.fileMap.fill(range)
                self.fileMap.serialize(manager: self.manager, to: self.metaPath)
                
                self.storageBox?.update(id: self.resourceId, size: self.fileMap.sum)
                return true
            }
        }
        
        private func processEncryptedWrite(destinationFile: MediaBoxFileManager.Item, keystream: MediaBoxFileKeystream, resourceOffset: Int64, data: Data, dataRange: Range<Int64>) -> Bool {
            let range: Range<Int64> = resourceOffset ..< (resourceOffset + Int64(dataRange.count))
            if range.isEmpty {
                return true
            }
            let content = data.subdata(in: (data.startIndex + Int(dataRange.lowerBound)) ..< (data.startIndex + Int(dataRange.upperBound)))
            var currentKeystream = keystream
            var rangesToWrite = RangeSet<Int64>(range).subtracting(self.fileMap.ranges)
            let overlap = RangeSet<Int64>(range).subtracting(rangesToWrite)
            if !overlap.isEmpty {
                var matches = true
                for overlapRange in overlap.ranges {
                    let existing = self.readEncryptedPartial(keystream: keystream, range: overlapRange)
                    let lower = Int(overlapRange.lowerBound - resourceOffset)
                    let upper = Int(overlapRange.upperBound - resourceOffset)
                    if existing == nil || existing != content.subdata(in: lower ..< upper) {
                        matches = false
                        break
                    }
                }
                if !matches {
                    guard let rotated = self.rotateEncryptedPartial(from: keystream) else {
                        postboxLog("MediaBoxFileContextV2Impl: could not move \(self.partialPath) to a new key stream before rewriting it")
                        return false
                    }
                    currentKeystream = rotated
                    self.partialStorage = .encrypted(rotated)
                    rangesToWrite = RangeSet<Int64>(range)
                }
            }
            
            var failure: String?
            do {
                try destinationFile.access { fd in
                    for writeRange in rangesToWrite.ranges {
                        let lower = Int(writeRange.lowerBound - resourceOffset)
                        let upper = Int(writeRange.upperBound - resourceOffset)
                        var encrypted = content.subdata(in: lower ..< upper)
                        if !currentKeystream.apply(&encrypted, at: writeRange.lowerBound) {
                            failure = "error encrypting \(writeRange)"
                            return
                        }
                        if !fd.seek(position: MediaBoxFileCipher.headerLength + writeRange.lowerBound) {
                            failure = "error seeking to \(writeRange.lowerBound)"
                            return
                        }
                        let written = encrypted.withUnsafeBytes { rawBytes -> Int in
                            return fd.write(rawBytes.baseAddress!, count: rawBytes.count)
                        }
                        if written != encrypted.count {
                            failure = "short write: \(written) of \(encrypted.count) bytes at \(writeRange.lowerBound)"
                            return
                        }
                    }
                }
            } catch let e {
                failure = "error accessing file: \(e)"
            }
            
            if let failure = failure {
                postboxLog("MediaBoxFileContextV2Impl: \(failure) at \(self.partialPath)")
                return false
            } else {
                self.fileMap.fill(range)
                self.fileMap.serialize(manager: self.manager, to: self.metaPath)
                
                self.storageBox?.update(id: self.resourceId, size: self.fileMap.sum)
                return true
            }
        }
        
        private func readEncryptedPartial(keystream: MediaBoxFileKeystream, range: Range<Int64>) -> Data? {
            let fd = open(self.partialPath, O_RDONLY)
            if fd < 0 {
                return nil
            }
            defer {
                close(fd)
            }
            let count = Int(range.upperBound - range.lowerBound)
            var result = Data(count: count)
            let readCount = result.withUnsafeMutableBytes { bytes -> Int in
                return mediaBoxReadFully(fd, bytes.baseAddress!, count, MediaBoxFileCipher.headerLength + range.lowerBound)
            }
            if readCount != count || !keystream.apply(&result, at: range.lowerBound) {
                return nil
            }
            return result
        }
        
        private func rotateEncryptedPartial(from keystream: MediaBoxFileKeystream) -> MediaBoxFileKeystream? {
            guard let cipher = self.encryption.cipher() else {
                return nil
            }
            self.destinationFile?.sync()
            let (header, rotated) = cipher.makeHeader()
            let temporaryPath = self.partialPath + ".mbrotate"
            unlink(temporaryPath)
            let source = open(self.partialPath, O_RDONLY)
            if source < 0 {
                return nil
            }
            let destination = open(temporaryPath, O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
            if destination < 0 {
                close(source)
                return nil
            }
            var success = header.withUnsafeBytes { bytes -> Bool in
                return mediaBoxWriteFully(destination, bytes.baseAddress!, bytes.count)
            }
            let chunkSize = 1024 * 1024
            let buffer = malloc(chunkSize)!
            outer: for range in self.fileMap.ranges.ranges {
                if !success {
                    break
                }
                var offset = range.lowerBound
                while offset < range.upperBound {
                    let count = Int(min(Int64(chunkSize), range.upperBound - offset))
                    if mediaBoxReadFully(source, buffer, count, MediaBoxFileCipher.headerLength + offset) != count || !keystream.apply(buffer, count: count, at: offset) || !rotated.apply(buffer, count: count, at: offset) || !mediaBoxPWriteFully(destination, buffer, count, MediaBoxFileCipher.headerLength + offset) {
                        success = false
                        break outer
                    }
                    offset += Int64(count)
                }
            }
            free(buffer)
            close(source)
            if success && fsync(destination) != 0 {
                success = false
            }
            close(destination)
            if success && rename(temporaryPath, self.partialPath) != 0 {
                success = false
            }
            if !success {
                unlink(temporaryPath)
                return nil
            }
            self.destinationFile?.closeFile()
            return rotated
        }
        
        /// A write that could not be completed. Coming from a fetch, the fetch has
        /// failed; coming from a local store there is no fetch to fail, and an
        /// unrelated in-flight fetch must not be torn down for it.
        private func handleWriteFailure(from fetch: PendingFetch?) {
            if fetch != nil {
                self.processFetchError(error: .generic, from: nil)
            } else {
                self.updateRequests()
            }
        }
        
        private func processMovedFile() {
            if let size = fileSize(self.fullPath) {
                self.isComplete = true
                self.storageBox?.update(id: self.resourceId, size: size)
                
                // The bytes live at `fullPath` now; a leftover partial file and its map
                // would describe storage that no longer holds anything.
                unlink(self.partialPath)
                unlink(self.metaPath)
            } else {
                // The fetcher claimed to have delivered the file but nothing is there.
                // Fail the waiting requests rather than leaving them pending forever.
                self.processFetchError(error: .generic, from: nil)
            }
        }
        
        /// `fetch` is the fetch the error came from, or nil when the failure was
        /// detected locally for the current fetch. See `processFetchResult`.
        private func processFetchError(error: MediaResourceDataFetchError, from fetch: PendingFetch?) {
            assert(self.queue.isCurrent())
            
            if let fetch = fetch, self.pendingFetch !== fetch {
                return
            }
            
            // The fetch signal has terminated. Forget it, and forget the ranges it was
            // believed to be serving: `updateRequests` deduplicates new requests against
            // `materializedRangeRequests`, so leaving either in place would make an
            // identical retry a no-op and leave the status on Fetching forever.
            // This may run re-entrantly from inside `updateRequests` when the fetch
            // signal fails synchronously; everything below is safe in that ordering.
            if let pendingFetch = self.pendingFetch {
                self.pendingFetch = nil
                pendingFetch.disposable.dispose()
            }
            self.materializedRangeRequests = []
            
            let rangeRequests = self.rangeRequests.copyItems()
            self.rangeRequests.removeAll()
            
            for rangeRequest in rangeRequests {
                rangeRequest.error(error)
            }
            
            // Status subscribers stay registered and are told the resource is Remote
            // again, so a retry from the UI is possible.
            self.updateStatusRequests()
        }
        
        private func updateRangeRequest(request: RangeRequest) -> Bool {
            assert(self.queue.isCurrent())
            
            // A whole-file result (`.moveLocalFile`, `.moveTempFile`, `.copyLocalItem`)
            // completes the context without touching the file map, so `isComplete`
            // must be consulted first, exactly as the data and status paths do.
            if self.isComplete {
                request.completed()
                return true
            } else if self.fileMap.contains(request.value) != nil {
                request.completed()
                return true
            } else {
                return false
            }
        }
        
        private func updateStatusRequests() {
            for (index, partialDataRequest) in self.partialDataRequests.copyItemsWithIndices() {
                if self.updatePartialDataRequest(request: partialDataRequest) {
                    self.partialDataRequests.remove(index)
                }
            }
            for (index, statusRequest) in self.statusRequests.copyItemsWithIndices() {
                if self.updateStatusRequest(request: statusRequest) {
                    self.statusRequests.remove(index)
                }
            }
            for (index, rangeStatusRequest) in self.rangeStatusRequests.copyItemsWithIndices() {
                if self.updateRangeStatusRequest(request: rangeStatusRequest) {
                    self.rangeStatusRequests.remove(index)
                }
            }
        }
        
        private func updatePartialDataRequest(request: PartialDataRequest) -> Bool {
            assert(self.queue.isCurrent())
            
            if self.isComplete, let size = self.encryption.contentSize(self.fullPath) {
                var clampedLowerBound = request.range.lowerBound
                var clampedUpperBound = request.range.upperBound
                if clampedUpperBound > size {
                    clampedUpperBound = size
                }
                if clampedLowerBound > clampedUpperBound {
                    clampedLowerBound = clampedUpperBound
                }
                
                let updatedStatus = MediaResourceData(path: self.fullPath, offset: clampedLowerBound, size: clampedUpperBound - clampedLowerBound, complete: true)
                if request.reportedStatus != updatedStatus {
                    request.reportedStatus = updatedStatus
                    request.next(updatedStatus)
                }
                return true
            } else if self.fileMap.contains(request.range) != nil {
                let updatedStatus = MediaResourceData(path: self.partialPath, offset: request.range.lowerBound, size: request.range.upperBound - request.range.lowerBound, complete: true)
                if request.reportedStatus != updatedStatus {
                    request.reportedStatus = updatedStatus
                    request.next(updatedStatus)
                }
                return true
            } else {
                var size: Int64 = 0
                if request.incremental, let availableRange = self.fileMap.ranges.ranges.first(where: { $0.contains(request.range.lowerBound) }) {
                    size = min(request.range.upperBound, availableRange.upperBound) - request.range.lowerBound
                }
                let updatedStatus = MediaResourceData(path: self.partialPath, offset: request.range.lowerBound, size: size, complete: false)
                if request.reportedStatus != updatedStatus {
                    if request.waitingUntilAfterInitialFetch {
                        if self.hasPerformedAnyFetch {
                            request.waitingUntilAfterInitialFetch = false
                            request.reportedStatus = updatedStatus
                            request.next(updatedStatus)
                        }
                    } else {
                        request.reportedStatus = updatedStatus
                        request.next(updatedStatus)
                    }
                }
                return false
            }
        }
        
        private func updateStatusRequest(request: StatusRequest) -> Bool {
            assert(self.queue.isCurrent())
            
            let updatedStatus: MediaResourceStatus
            if self.isComplete {
                updatedStatus = .Local
            } else if let totalSize = self.fileMap.truncationSize ?? request.size {
                let progress = Float(self.fileMap.sum) / Float(totalSize)
                if self.pendingFetch != nil {
                    updatedStatus = .Fetching(isActive: true, progress: progress)
                } else {
                    updatedStatus = .Remote(progress: progress)
                }
            } else if self.pendingFetch != nil {
                if let progress = self.fileMap.progress {
                    updatedStatus = .Fetching(isActive: true, progress: progress)
                } else {
                    updatedStatus = .Fetching(isActive: true, progress: 0.0)
                }
            } else {
                updatedStatus = .Remote(progress: 0.0)
            }
            
            if request.reportedStatus != updatedStatus {
                request.reportedStatus = updatedStatus
                request.next(updatedStatus)
            }
            
            return false
        }
        
        private func updateRangeStatusRequest(request: RangeStatusRequest) -> Bool {
            assert(self.queue.isCurrent())
            
            let status: RangeSet<Int64>
            if self.isComplete, let size = self.encryption.contentSize(self.fullPath) {
                status = RangeSet(0 ..< size)
            } else {
                status = self.fileMap.ranges
            }
            if request.reportedStatus != status {
                request.reportedStatus = status
                request.next(status)
                
                if self.isComplete {
                    request.completed()
                    return true
                } else if let truncationSize = self.fileMap.truncationSize, self.fileMap.sum == truncationSize {
                    request.completed()
                    return true
                }
            }
            
            return false
        }
    }
    
    private let queue: Queue
    private let manager: MediaBoxFileManager
    private let storageBox: StorageBox?
    private let resourceId: Data
    private let path: String
    private let partialPath: String
    private let metaPath: String
    private let encryption: MediaBoxEncryption
    
    private let references = Bag<Void>()
    
    private var partialState: PartialState?
    
    var isEmpty: Bool {
        return self.references.isEmpty
    }
    
    public init?(
        queue: Queue,
        manager: MediaBoxFileManager,
        storageBox: StorageBox?,
        resourceId: Data,
        path: String,
        partialPath: String,
        metaPath: String,
        encryption: MediaBoxEncryption = MediaBoxEncryption()
    ) {
        self.queue = queue
        self.manager = manager
        self.storageBox = storageBox
        self.resourceId = resourceId
        self.path = path
        self.partialPath = partialPath
        self.metaPath = metaPath
        self.encryption = encryption
    }
    
    func addReference() -> Int {
        assert(self.queue.isCurrent())
        return self.references.add(Void())
    }
    
    func removeReference(_ index: Int) {
        assert(self.queue.isCurrent())
        return self.references.remove(index)
    }
    
    private func withPartialState<T>(_ f: (PartialState) -> T) -> T {
        if let partialState = self.partialState {
            return f(partialState)
        } else {
            let partialState = PartialState(
                queue: self.queue,
                manager: self.manager,
                storageBox: self.storageBox,
                resourceId: self.resourceId,
                partialPath: self.partialPath,
                fullPath: self.path,
                metaPath: self.metaPath,
                encryption: self.encryption
            )
            self.partialState = partialState
            return f(partialState)
        }
    }
    
    public func data(range: Range<Int64>, incremental: Bool = false, waitUntilAfterInitialFetch: Bool, next: @escaping (MediaResourceData) -> Void) -> Disposable {
        assert(self.queue.isCurrent())
        
        if let size = self.encryption.contentSize(self.path) {
            var clampedLowerBound = range.lowerBound
            var clampedUpperBound = range.upperBound
            if clampedUpperBound > size {
                clampedUpperBound = size
            }
            if clampedLowerBound > clampedUpperBound {
                clampedLowerBound = clampedUpperBound
            }
            next(MediaResourceData(path: self.path, offset: clampedLowerBound, size: clampedUpperBound - clampedLowerBound, complete: true))
            return EmptyDisposable
        } else {
            return self.withPartialState { partialState in
                return partialState.partialData(
                    range: range,
                    incremental: incremental,
                    waitUntilAfterInitialFetch: waitUntilAfterInitialFetch,
                    next: next
                )
            }
        }
    }
    
    public func fetched(
        range: Range<Int64>,
        priority: MediaBoxFetchPriority,
        fetch: @escaping (Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError>) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>,
        error: @escaping (MediaResourceDataFetchError) -> Void,
        completed: @escaping () -> Void
    ) -> Disposable {
        assert(self.queue.isCurrent())
        
        if FileManager.default.fileExists(atPath: self.path) {
            completed()
            return EmptyDisposable
        } else {
            return self.withPartialState { partialState in
                return partialState.request(
                    range: range,
                    isFullRange: false,
                    priority: priority,
                    fetch: fetch,
                    error: error,
                    completed: completed
                )
            }
        }
    }
    
    public func fetchedFullRange(
        fetch: @escaping (Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError>) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>,
        error: @escaping (MediaResourceDataFetchError) -> Void,
        completed: @escaping () -> Void
    ) -> Disposable {
        assert(self.queue.isCurrent())
        
        if FileManager.default.fileExists(atPath: self.path) {
            completed()
            return EmptyDisposable
        } else {
            return self.withPartialState { partialState in
                return partialState.request(
                    range: 0 ..< Int64.max,
                    isFullRange: true,
                    priority: .default,
                    fetch: fetch,
                    error: error,
                    completed: completed
                )
            }
        }
    }
    
    public func cancelFullRangeFetches() {
        assert(self.queue.isCurrent())
        
        if let partialState = self.partialState {
            partialState.cancelFullRangeFetches()
        }
    }
    
    public func rangeStatus(next: @escaping (RangeSet<Int64>) -> Void, completed: @escaping () -> Void) -> Disposable {
        assert(self.queue.isCurrent())
        
        if let size = self.encryption.contentSize(self.path) {
            next(RangeSet<Int64>([0 ..< Int64(size) as Range<Int64>]))
            completed()
            
            return EmptyDisposable
        } else {
            return self.withPartialState { partialState in
                return partialState.rangeStatus(next: next, completed: completed)
            }
        }
    }
    
    public func status(next: @escaping (MediaResourceStatus) -> Void, completed: @escaping () -> Void, size: Int64?) -> Disposable {
        assert(self.queue.isCurrent())
        
        if let _ = fileSize(self.path) {
            next(.Local)
            completed()
            
            return EmptyDisposable
        } else {
            return self.withPartialState { partialState in
                return partialState.status(next: next, completed: completed, size: size)
            }
        }
    }
    
    public func internalStore(data: Data, range: Range<Int64>) {
        if let _ = fileSize(self.path) {
        } else {
            self.withPartialState { partialState in
                partialState.internalStore(data: data, range: range)
            }
        }
    }
}
