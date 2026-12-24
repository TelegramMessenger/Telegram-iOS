import Foundation
import SwiftSignalKit

public struct MediaBoxEncryptionMigrationResult: Equatable {
    public var encrypted: Int = 0
    public var alreadyEncrypted: Int = 0
    public var deferred: Int = 0
    public var failed: Int = 0
    public var removedStalePartials: Int = 0
    public var removedUnreadable: Int = 0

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

    init(directory: String, names: [String], device: dev_t, inode: ino_t, size: off_t, modified: timespec) {
        self.directory = directory
        self.names = names
        self.device = device
        self.inode = inode
        self.size = size
        self.modified = modified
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
            var id = isRepresentation ? MediaBoxCacheFileName.decoded(name) : name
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

extension MediaBox {
    static let migrationStagingSuffix = ".mbcopy"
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

    static func migrationGroups(directory: String, listDirectory: (String) -> [String]? = { try? FileManager.default.contentsOfDirectory(atPath: $0) }) -> [MediaBoxEncryptionMigrationGroup] {
        guard let names = listDirectory(directory) else {
            return []
        }
        var groups: [String: (names: [String], info: stat)] = [:]
        var order: [String] = []
        for name in names where MediaBox.isMigrationCandidateName(name) {
            var info = stat()
            if lstat(directory + "/" + name, &info) != 0 || (info.st_mode & S_IFMT) != S_IFREG {
                continue
            }
            let key = "\(info.st_dev):\(info.st_ino)"
            if groups[key] == nil {
                groups[key] = ([name], info)
                order.append(key)
            } else {
                groups[key]?.names.append(name)
            }
        }
        return order.compactMap { key in
            guard let value = groups[key] else {
                return nil
            }
            return MediaBoxEncryptionMigrationGroup(directory: directory, names: value.names.sorted(), device: value.info.st_dev, inode: value.info.st_ino, size: value.info.st_size, modified: value.info.st_mtimespec)
        }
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
            var unreadable: [MediaResourceId] = []
            let directories: [(String, Bool)] = [(basePath, false), (basePath + "/cache", true), (basePath + "/short-cache", true)]
            for (directory, isRepresentation) in directories {
                for group in MediaBox.migrationGroups(directory: directory) {
                    guard let self else {
                        completion(result)
                        return
                    }
                    self.migrate(group, isRepresentation: isRepresentation, cipher: cipher, now: now, willCommit: willCommit, unreadable: &unreadable, result: &result)
                }
            }
            guard let self, !unreadable.isEmpty else {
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

    private func migrate(_ group: MediaBoxEncryptionMigrationGroup, isRepresentation: Bool, cipher: MediaBoxFileCipher, now: Int, willCommit: ((String) -> Void)?, unreadable: inout [MediaResourceId], result: inout MediaBoxEncryptionMigrationResult) {
        let primaryPath = group.directory + "/" + group.primaryName
        guard let format = self.encryption.format(path: primaryPath) else {
            return
        }
        switch format {
        case .encrypted:
            result.alreadyEncrypted += 1
            return
        case .noKey:
            result.failed += 1
            return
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
            } else {
                unreadable.append(contentsOf: group.resourceIds(isRepresentation: false).sorted().map(MediaResourceId.init))
                result.removedUnreadable += 1
            }
            return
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
            return
        }
        let stagingPath = primaryPath + MediaBox.migrationStagingSuffix
        unlink(stagingPath)
        if isStandalonePartial {
            let metaPath = primaryPath + ".meta"
            guard group.names.count == 1, Int(group.modified.tv_sec) < now - MediaBox.quietPlaintextPartialAge, FileManager.default.fileExists(atPath: metaPath) else {
                result.deferred += 1
                return
            }
            guard MediaBox.encryptPartialFile(from: primaryPath, metaPath: metaPath, to: stagingPath, cipher: cipher) else {
                unlink(stagingPath)
                result.failed += 1
                return
            }
        } else if !self.encryption.encryptFile(from: primaryPath, to: stagingPath, cipher: cipher) {
            unlink(stagingPath)
            result.failed += 1
            return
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
