import Foundation
import SwiftSignalKit

public struct MediaBoxEncryptionMigrationResult: Equatable {
    public var encrypted: Int = 0
    public var alreadyEncrypted: Int = 0
    public var deferred: Int = 0
    public var failed: Int = 0
    public var removedStalePartials: Int = 0
    public var removedUnreadable: Int = 0
    public var unchanged: Int = 0
    public var watermarkLag: Int?

    public init() {
    }
}

final class MediaBoxEncryptionMigrationGroup {
    let directory: String
    let names: [String]
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modified: timespec
    let changed: Int

    init(directory: String, names: [String], device: dev_t, inode: ino_t, size: off_t, modified: timespec, changed: Int = 0) {
        self.directory = directory
        self.names = names
        self.device = device
        self.inode = inode
        self.size = size
        self.modified = modified
        self.changed = changed
    }

    var primaryName: String {
        if let complete = self.names.first(where: { !$0.hasSuffix("_partial") && !$0.contains(".") }) {
            return complete
        }
        return self.names[0]
    }

    func resourceIds(isRepresentation: Bool) -> Set<String> {
        var result = Set<String>()
        for name in self.names {
            var id = name
            if isRepresentation, let separator = id.firstIndex(of: ":") {
                id = String(id[id.startIndex ..< separator])
            }
            if id.hasSuffix("_partial") {
                id = String(id.dropLast(8))
            }
            result.insert(id)
            if let dot = id.firstIndex(of: ".") {
                result.insert(String(id[id.startIndex ..< dot]))
            }
        }
        return result
    }
}

enum MediaBoxEncryptionMigrationScan {
    case finished
    case incomplete
    case stopped
}

struct MediaBoxEncryptionMigrationEnvironment {
    var watermarkSlack: Int = 2
    var maxClockDrift: Int64 = 1_000_000_000
    var isLocalVolume: (String) -> Bool = { MediaBox.isLocalVolume($0) }
    var renameUpdatesChangeTime: (String) -> Bool = { MediaBox.renameUpdatesChangeTime(directory: $0) }
    var readDirectoryEntry: (UnsafeMutablePointer<DIR>) -> UnsafeMutablePointer<dirent>? = { readdir($0) }
    var readSignature: (Int32, UnsafeMutableRawPointer, Int) -> Int = { mediaBoxReadFully($0, $1, $2, 0) }
    var ignoresUnreadableScanWatermark: () -> Bool = { arc4random_uniform(16) == 0 }
    var clock: () -> (wall: Int64, monotonic: Int64) = {
        return (Int64(bitPattern: clock_gettime_nsec_np(CLOCK_REALTIME)), Int64(bitPattern: clock_gettime_nsec_np(CLOCK_MONOTONIC)))
    }
}

private struct MediaBoxEncryptionMigrationInode: Hashable {
    let device: dev_t
    let inode: ino_t
}

private final class MediaBoxEncryptionMigrationLinkedNames {
    var names: [String]
    let info: stat

    init(name: String, info: stat) {
        self.names = [name]
        self.info = info
    }
}

extension MediaBox {
    static let migrationStagingSuffix = ".mbcopy"
    static let migrationScanBatchSize: Int = 256
    static var migrationEnvironment = MediaBoxEncryptionMigrationEnvironment()
    static let stalePlaintextPartialAge: Int = 7 * 24 * 60 * 60
    static let quietPlaintextPartialAge: Int = 60 * 60

    private static func isMigrationCandidateName(_ name: String) -> Bool {
        if name.hasPrefix(".") || MediaBoxEncryption.isInternalFileName(name) || name.hasSuffix(".meta") {
            return false
        }
        if name == "storage" || name == "cache-storage" || name == "cache" || name == "short-cache" || name == "animation-cache" {
            return false
        }
        return true
    }

    static func migrationGroups(directory: String, changedSince: Int? = nil, batchSize: Int = MediaBox.migrationScanBatchSize) -> [MediaBoxEncryptionMigrationGroup] {
        var result: [MediaBoxEncryptionMigrationGroup] = []
        var unchanged = 0
        MediaBox.scanMigrationGroups(directory: directory, changedSince: changedSince, unchanged: &unchanged, environment: MediaBox.migrationEnvironment, batchSize: batchSize, { batch in
            result.append(contentsOf: batch)
            return true
        })
        return result
    }

    @discardableResult
    static func scanMigrationGroups(directory: String, changedSince: Int?, unchanged: inout Int, environment: MediaBoxEncryptionMigrationEnvironment, batchSize: Int = MediaBox.migrationScanBatchSize, _ process: ([MediaBoxEncryptionMigrationGroup]) -> Bool) -> MediaBoxEncryptionMigrationScan {
        guard let handle = opendir(directory) else {
            return errno == ENOENT ? .finished : .incomplete
        }
        defer {
            closedir(handle)
        }
        let readDirectoryEntry = environment.readDirectoryEntry
        let descriptor = dirfd(handle)
        let batchLimit = max(1, batchSize)
        var incomplete = false
        var batch: [MediaBoxEncryptionMigrationGroup] = []
        batch.reserveCapacity(batchLimit)
        var linked: [MediaBoxEncryptionMigrationInode: MediaBoxEncryptionMigrationLinkedNames] = [:]
        var linkedOrder: [MediaBoxEncryptionMigrationInode] = []
        var unchangedLinked = Set<MediaBoxEncryptionMigrationInode>()

        func makeGroup(names: [String], info: stat) -> MediaBoxEncryptionMigrationGroup {
            return MediaBoxEncryptionMigrationGroup(directory: directory, names: names.sorted(), device: info.st_dev, inode: info.st_ino, size: info.st_size, modified: info.st_mtimespec, changed: Int(info.st_ctimespec.tv_sec))
        }

        while true {
            errno = 0
            guard let entry = readDirectoryEntry(handle) else {
                if errno != 0 {
                    incomplete = true
                }
                break
            }
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                return pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." || !MediaBox.isMigrationCandidateName(name) {
                continue
            }
            var info = stat()
            if fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
                if errno != ENOENT {
                    incomplete = true
                }
                continue
            }
            if (info.st_mode & S_IFMT) != S_IFREG {
                continue
            }
            if let changedSince = changedSince, Int(info.st_ctimespec.tv_sec) < changedSince {
                if info.st_nlink > 1 {
                    if unchangedLinked.insert(MediaBoxEncryptionMigrationInode(device: info.st_dev, inode: info.st_ino)).inserted {
                        unchanged += 1
                    }
                } else {
                    unchanged += 1
                }
                continue
            }
            if info.st_nlink > 1 {
                let key = MediaBoxEncryptionMigrationInode(device: info.st_dev, inode: info.st_ino)
                guard let existing = linked[key] else {
                    linked[key] = MediaBoxEncryptionMigrationLinkedNames(name: name, info: info)
                    linkedOrder.append(key)
                    continue
                }
                existing.names.append(name)
                if existing.names.count < Int(existing.info.st_nlink) {
                    continue
                }
                linked.removeValue(forKey: key)
                batch.append(makeGroup(names: existing.names, info: existing.info))
            } else {
                batch.append(makeGroup(names: [name], info: info))
            }
            if batch.count >= batchLimit {
                if !process(batch) {
                    return .stopped
                }
                batch.removeAll(keepingCapacity: true)
            }
        }
        for key in linkedOrder {
            guard let remaining = linked.removeValue(forKey: key) else {
                continue
            }
            batch.append(makeGroup(names: remaining.names, info: remaining.info))
            if batch.count >= batchLimit {
                if !process(batch) {
                    return .stopped
                }
                batch.removeAll(keepingCapacity: true)
            }
        }
        if !batch.isEmpty && !process(batch) {
            return .stopped
        }
        return incomplete ? .incomplete : .finished
    }

    static func migrationDirectoriesShareDevice(_ directories: [String]) -> Bool {
        var device: dev_t?
        for directory in directories {
            var info = stat()
            if stat(directory, &info) != 0 {
                if errno == ENOENT {
                    continue
                }
                return false
            }
            if let device = device, device != info.st_dev {
                return false
            }
            device = info.st_dev
        }
        return true
    }

    static func isLocalVolume(_ path: String) -> Bool {
        var info = statfs()
        if statfs(path, &info) != 0 {
            return false
        }
        return (info.f_flags & UInt32(MNT_LOCAL)) != 0
    }

    static func renameUpdatesChangeTime(directory: String, afterWait: (String) -> Void = { _ in }) -> Bool {
        let name = ".encryption-probe-\(getpid())-\(arc4random())"
        let paths = [directory + "/" + name + "-a.mbtmp", directory + "/" + name + "-b.mbtmp"]
        defer {
            for path in paths {
                unlink(path)
            }
        }
        let descriptor = open(paths[0], O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        if descriptor < 0 {
            return false
        }
        close(descriptor)
        var created = stat()
        if lstat(paths[0], &created) != 0 {
            return false
        }
        for attempt in 0 ..< 2 {
            let source = paths[attempt % 2]
            let destination = paths[(attempt + 1) % 2]
            if attempt == 1 {
                let target = (Int64(created.st_ctimespec.tv_sec) + 1) * 1_000_000_000 + 10_000_000
                let now = Int64(bitPattern: clock_gettime_nsec_np(CLOCK_REALTIME))
                if now < target {
                    usleep(useconds_t(min(target - now, 1_100_000_000) / 1000))
                }
                afterWait(source)
            }
            var before = stat()
            var renamed = stat()
            if lstat(source, &before) != 0 || rename(source, destination) != 0 || lstat(destination, &renamed) != 0 {
                return false
            }
            if renamed.st_ino != created.st_ino || renamed.st_dev != created.st_dev || before.st_ino != created.st_ino || before.st_dev != created.st_dev {
                return false
            }
            if renamed.st_ctimespec.tv_sec > before.st_ctimespec.tv_sec || (renamed.st_ctimespec.tv_sec == before.st_ctimespec.tv_sec && renamed.st_ctimespec.tv_nsec > before.st_ctimespec.tv_nsec) {
                return true
            }
        }
        return false
    }

    static func migrationWatermark(basePath: String, cipher: MediaBoxFileCipher, now: Int) -> Int? {
        guard let data = FileManager.default.contents(atPath: basePath + "/" + MediaBoxEncryption.migrationMarkerName), let watermark = cipher.migrationWatermark(marker: data), watermark <= Int64(now) else {
            return nil
        }
        return Int(watermark)
    }

    @discardableResult
    static func writeMigrationWatermark(basePath: String, cipher: MediaBoxFileCipher, watermark: Int) -> Bool {
        return MediaBox.writeMarker(cipher.migrationMarker(watermark: Int64(watermark)), to: basePath + "/" + MediaBoxEncryption.migrationMarkerName)
    }

    @discardableResult
    static func writeMarker(_ marker: Data, to path: String) -> Bool {
        let temporaryPath = path + ".mbtmp"
        unlink(temporaryPath)
        let descriptor = open(temporaryPath, O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
        if descriptor < 0 {
            return false
        }
        let written = marker.withUnsafeBytes { bytes -> Bool in
            return mediaBoxWriteFully(descriptor, bytes.baseAddress!, bytes.count)
        }
        close(descriptor)
        if !written || rename(temporaryPath, path) != 0 {
            unlink(temporaryPath)
            return false
        }
        return true
    }

    public func migrateExistingFilesToEncryption(now: Int = Int(Date().timeIntervalSince1970), willCommit: ((String) -> Void)? = nil, completion: @escaping (MediaBoxEncryptionMigrationResult) -> Void) {
        let queue = Queue(name: "org.telegram.Postbox.MediaBoxEncryptionMigration", qos: .background)
        let basePath = self.basePath
        queue.async { [weak self] in
            setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_THROTTLE)
            var result = MediaBoxEncryptionMigrationResult()
            guard let cipher = self?.encryption.writeCipher() else {
                completion(result)
                return
            }
            let environment = MediaBox.migrationEnvironment
            let started = environment.clock()
            let scanStarted = Int(started.wall / 1_000_000_000)
            let markerPath = basePath + "/" + MediaBoxEncryption.migrationMarkerName
            let directories: [(String, Bool)] = [(basePath, false), (basePath + "/cache", true), (basePath + "/short-cache", true)]
            let usesWatermark = environment.isLocalVolume(basePath) && MediaBox.migrationDirectoriesShareDevice(directories.map { $0.0 }) && environment.renameUpdatesChangeTime(basePath)
            var changedSince: Int?
            if usesWatermark {
                changedSince = MediaBox.migrationWatermark(basePath: basePath, cipher: cipher, now: scanStarted)
            } else {
                unlink(markerPath)
            }
            var watermark = scanStarted - environment.watermarkSlack
            var complete = true
            var unreadable: [MediaResourceId] = []
            for (directory, isRepresentation) in directories {
                var unchanged = 0
                let scan = MediaBox.scanMigrationGroups(directory: directory, changedSince: changedSince, unchanged: &unchanged, environment: environment, { batch in
                    return autoreleasepool {
                        for group in batch {
                            guard let self else {
                                return false
                            }
                            if !self.migrate(group, isRepresentation: isRepresentation, cipher: cipher, now: now, willCommit: willCommit, unreadable: &unreadable, result: &result) {
                                watermark = min(watermark, group.changed)
                            }
                        }
                        return true
                    }
                })
                result.unchanged += unchanged
                switch scan {
                case .finished:
                    break
                case .incomplete:
                    complete = false
                case .stopped:
                    completion(result)
                    return
                }
            }
            guard let self else {
                completion(result)
                return
            }
            let finished = environment.clock()
            let drift = (finished.wall - started.wall) - (finished.monotonic - started.monotonic)
            if usesWatermark && complete && abs(drift) <= environment.maxClockDrift {
                if MediaBox.writeMigrationWatermark(basePath: basePath, cipher: cipher, watermark: watermark) {
                    result.watermarkLag = scanStarted - watermark
                }
            }
            if unreadable.isEmpty {
                completion(result)
                return
            }
            self.purgeResourceStorage(unreadable, scanDirectories: true, completion: { [weak self] in
                for id in unreadable {
                    self?.resumeResourceStorage(id)
                }
                completion(result)
            })
        }
    }

    private func migrate(_ group: MediaBoxEncryptionMigrationGroup, isRepresentation: Bool, cipher: MediaBoxFileCipher, now: Int, willCommit: ((String) -> Void)?, unreadable: inout [MediaResourceId], result: inout MediaBoxEncryptionMigrationResult) -> Bool {
        let primaryPath = group.directory + "/" + group.primaryName
        guard let format = self.encryption.format(path: primaryPath) else {
            return false
        }
        switch format {
        case .encrypted:
            result.alreadyEncrypted += 1
            return true
        case .noKey:
            result.failed += 1
            return false
        case .unverifiable:
            if isRepresentation {
                var removed = false
                self.dataQueue.sync {
                    if self.groupIsIdle(group, isRepresentation: true) && self.groupIsUnchanged(group) {
                        for name in group.names {
                            unlink(group.directory + "/" + name)
                            unlink(group.directory + "/" + name + ".meta")
                        }
                        removed = true
                    }
                }
                if removed {
                    result.removedUnreadable += 1
                } else {
                    result.deferred += 1
                }
                return removed
            } else {
                unreadable.append(contentsOf: group.resourceIds(isRepresentation: false).sorted().map(MediaResourceId.init))
                result.removedUnreadable += 1
                return false
            }
        case .plain:
            break
        }
        let isStandalonePartial = group.names.allSatisfy { $0.hasSuffix("_partial") }
        if isStandalonePartial && Int(group.modified.tv_sec) < now - MediaBox.stalePlaintextPartialAge {
            var removed = false
            self.dataQueue.sync {
                if self.groupIsIdle(group, isRepresentation: isRepresentation) && self.groupIsUnchanged(group) {
                    for name in group.names {
                        unlink(group.directory + "/" + name)
                        unlink(group.directory + "/" + name + ".meta")
                    }
                    removed = true
                }
            }
            if removed {
                result.removedStalePartials += 1
            } else {
                result.deferred += 1
            }
            return removed
        }
        let stagingPath = primaryPath + MediaBox.migrationStagingSuffix
        unlink(stagingPath)
        if isStandalonePartial {
            let metaPath = primaryPath + ".meta"
            guard group.names.count == 1, Int(group.modified.tv_sec) < now - MediaBox.quietPlaintextPartialAge, FileManager.default.fileExists(atPath: metaPath) else {
                result.deferred += 1
                return false
            }
            guard MediaBox.encryptPartialFile(from: primaryPath, metaPath: metaPath, to: stagingPath, cipher: cipher) else {
                unlink(stagingPath)
                result.failed += 1
                return false
            }
        } else if !self.encryption.encryptFile(from: primaryPath, to: stagingPath, cipher: cipher) {
            unlink(stagingPath)
            result.failed += 1
            return false
        }
        willCommit?(primaryPath)
        var committed = false
        var deferred = false
        self.dataQueue.sync {
            guard self.groupIsIdle(group, isRepresentation: isRepresentation), self.groupIsUnchanged(group) else {
                deferred = true
                return
            }
            let resourceIds = group.resourceIds(isRepresentation: isRepresentation)
            var admitted = true
            for id in resourceIds {
                if !self.resourceStorageAccess.performNow(id, {}) {
                    admitted = false
                }
            }
            if !admitted {
                deferred = true
                return
            }
            if rename(stagingPath, primaryPath) != 0 {
                return
            }
            committed = true
            for name in group.names where name != group.primaryName {
                let path = group.directory + "/" + name
                let linkPath = path + MediaBox.migrationStagingSuffix
                unlink(linkPath)
                if link(primaryPath, linkPath) == 0 {
                    if rename(linkPath, path) != 0 {
                        unlink(linkPath)
                        unlink(path)
                    }
                } else {
                    unlink(path)
                }
            }
        }
        unlink(stagingPath)
        if committed {
            result.encrypted += 1
        } else if deferred {
            result.deferred += 1
        } else {
            result.failed += 1
        }
        return committed
    }

    static func encryptPartialFile(from sourcePath: String, metaPath: String, to destinationPath: String, cipher: MediaBoxFileCipher) -> Bool {
        // The file item the map is read through holds its manager weakly: keep the manager alive over the read (a
        // temporary in the call is an error on older Swift, "weak reference will always be nil").
        let manager = MediaBoxFileManager(queue: nil)
        guard let map = withExtendedLifetime(manager, { try? MediaBoxFileMap.read(manager: manager, path: metaPath) }), let sourceSize = fileSize(sourcePath) else {
            return false
        }
        let source = open(sourcePath, O_RDONLY)
        if source < 0 {
            return false
        }
        defer {
            close(source)
        }
        unlink(destinationPath)
        let destination = open(destinationPath, O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
        if destination < 0 {
            return false
        }
        defer {
            close(destination)
        }
        let (header, keystream) = cipher.makeHeader()
        var success = header.withUnsafeBytes { bytes -> Bool in
            return mediaBoxWriteFully(destination, bytes.baseAddress!, bytes.count)
        }
        let chunkSize = 1024 * 1024
        let buffer = malloc(chunkSize)!
        defer {
            free(buffer)
        }
        outer: for range in map.ranges.ranges {
            var offset = range.lowerBound
            let upperBound = min(range.upperBound, sourceSize)
            while success && offset < upperBound {
                let count = Int(min(Int64(chunkSize), upperBound - offset))
                if mediaBoxReadFully(source, buffer, count, offset) != count || !keystream.apply(buffer, count: count, at: offset) || !mediaBoxPWriteFully(destination, buffer, count, MediaBoxFileCipher.headerLength + offset) {
                    success = false
                    break outer
                }
                offset += Int64(count)
            }
        }
        if success && ftruncate(destination, MediaBoxFileCipher.headerLength + sourceSize) != 0 {
            success = false
        }
        if success && fsync(destination) != 0 {
            success = false
        }
        return success
    }

    private func groupIsIdle(_ group: MediaBoxEncryptionMigrationGroup, isRepresentation: Bool) -> Bool {
        for id in group.resourceIds(isRepresentation: isRepresentation) {
            let resourceId = MediaResourceId(id)
            if self.fileContexts[resourceId] != nil || self.hasKeepResourceContext(resourceId) || self.hasOpenRepresentationContext(resourceId: id) {
                return false
            }
            if self.isResourceStorageSuspended(resourceId) {
                return false
            }
        }
        return true
    }

    private func groupIsUnchanged(_ group: MediaBoxEncryptionMigrationGroup) -> Bool {
        for name in group.names {
            var info = stat()
            guard lstat(group.directory + "/" + name, &info) == 0 else {
                return false
            }
            if info.st_dev != group.device || info.st_ino != group.inode || Int(info.st_nlink) != group.names.count || info.st_size != group.size || info.st_mtimespec.tv_sec != group.modified.tv_sec || info.st_mtimespec.tv_nsec != group.modified.tv_nsec {
                return false
            }
        }
        return true
    }
}
