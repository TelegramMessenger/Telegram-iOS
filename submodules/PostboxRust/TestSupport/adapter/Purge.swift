import Foundation
@testable import Postbox
import SwiftSignalKit

private let probePurgeCutoff = 1_000_000_000

private func purgeFixturePath(_ base: String, _ relative: String) -> String {
    let components = relative.split(separator: "/", omittingEmptySubsequences: false)
    precondition(components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." })
    return base + "/" + relative
}

private func purgeSeed(_ base: String, _ item: [Any]) {
    let path = purgeFixturePath(base, item[0] as! String)
    let fm = FileManager.default
    try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    if let contents = item[1] as? String {
        try! bytes(contents).write(to: URL(fileURLWithPath: path))
    } else {
        try! fm.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
    let time = probePurgeCutoff + (item[2] as! Int)
    try! fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(time))], ofItemAtPath: path)
}

private func purgeScan(_ actions: [[Any]]) -> [Any] {
    let root = directory + "/scan"
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    let encryption = MediaBoxEncryption()
    MediaBoxEncryptionRegistry.register(basePath: root, encryption: encryption)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.ignoresUnreadableScanWatermark = { false }
    MediaBox.migrationEnvironment.renameUpdatesChangeTime = { _ in true }
    MediaBox.migrationEnvironment.isLocalVolume = { _ in true }
    let marker = root + "/" + MediaBoxEncryption.unreadableScanMarkerName
    var output: [Any] = []
    var cleanup: [() -> Void] = []
    defer { for action in cleanup.reversed() { action() } }
    for a in actions {
        func path() -> String { purgeFixturePath(root, a[1] as! String) }
        switch a[0] as! String {
        case "key":
            let number = (a[1] as! NSNumber).uint32Value
            encryption.keyProvider = { MediaBoxEncryptionKey(id: number, key: Data(repeating: UInt8(truncatingIfNeeded: number), count: 32)) }
            encryption.encryptsWrites = true
        case "write": output.append(MediaBoxContent.write(bytes(a[2] as! String), to: path()))
        case "read": output.append(MediaBoxContent.read(path: path()).map(hex) as Any)
        case "exists": output.append(FileManager.default.fileExists(atPath: path()))
        case "plain": purgeSeed(root, Array(a.dropFirst()))
        case "publish":
            try! FileManager.default.moveItem(atPath: path(), toPath: purgeFixturePath(root, a[2] as! String))
        case "damage-marker":
            var data = FileManager.default.contents(atPath: marker)!
            data[20] ^= 1
            try! data.write(to: URL(fileURLWithPath: marker))
        case "marker-present":
            output.append(FileManager.default.fileExists(atPath: marker))
        case "marker-at-change":
            var info = stat()
            precondition(lstat(path(), &info) == 0)
            let value = FileManager.default.contents(atPath: marker).flatMap { encryption.cipher()?.unreadableScanWatermark(marker: $0) }
            output.append(value == Int64(info.st_ctimespec.tv_sec))
        case "temporary-count":
            output.append(try! FileManager.default.contentsOfDirectory(atPath: root).filter { $0.hasSuffix(".mbtmp") }.count)
        case "block-open":
            let file = path()
            precondition(chmod(file, 0) == 0)
            cleanup.append { precondition(chmod(file, 0o600) == 0) }
        case "block-remove":
            let file = path()
            precondition(chflags(file, UInt32(UF_IMMUTABLE)) == 0)
            cleanup.append { precondition(chflags(file, 0) == 0) }
        case "unblock":
            cleanup.removeLast()()
        case "rename-updates":
            let updates = a[1] as! Bool
            MediaBox.migrationEnvironment.renameUpdatesChangeTime = { _ in updates }
        case "drift-limit":
            MediaBox.migrationEnvironment.maxClockDrift = (a[1] as! NSNumber).int64Value
        case "scan-fault":
            let kind = a[1] as! String
            let previous = MediaBox.migrationEnvironment
            let provider = encryption.keyProvider
            let candidate = root + "/candidate"
            var changed = false
            var blocked = false
            var failedSizes: [Int64] = []
            defer {
                MediaBox.migrationEnvironment = previous
                if blocked { precondition(chmod(root, 0o700) == 0) }
            }
            MediaBox.migrationEnvironment.clock = { (4_000_000_000_000_000_000, 0) }
            MediaBox.migrationEnvironment.isLocalVolume = { _ in true }
            if kind == "header" {
                MediaBox.migrationEnvironment.readSignature = { descriptor, _, _ in
                    var info = stat()
                    precondition(fstat(descriptor, &info) == 0)
                    failedSizes.append(info.st_size)
                    errno = EIO
                    return -1
                }
            }
            MediaBox.migrationEnvironment.readDirectoryEntry = { handle in
                if blocked {
                    precondition(chmod(root, 0o700) == 0)
                    blocked = false
                }
                if !changed && (kind == "replace" || kind == "reinstall") {
                    if kind == "replace" {
                        encryption.keyProvider = { MediaBoxEncryptionKey(id: 2, key: Data(repeating: 2, count: 32)) }
                    } else {
                        encryption.keyProvider = provider
                    }
                    changed = true
                }
                let entry = previous.readDirectoryEntry(handle)
                if entry == nil {
                    if kind == "replace" { encryption.keyProvider = provider }
                    if kind == "directory" { errno = EIO }
                } else if entry?.pointee.d_namlen == UInt16("candidate".utf8.count) {
                    if kind == "vanish" {
                        changed = unlink(candidate) == 0
                    } else if kind == "lookup" {
                        precondition(chmod(root, 0o600) == 0)
                        blocked = true
                        changed = true
                    }
                }
                return entry
            }
            output.append(MediaBoxContent.removeUnreadableFiles(inDirectory: root))
            output.append(changed)
            output.append(failedSizes)
        case "scan":
            let seconds = (a[1] as! NSNumber).int64Value
            let local = a[2] as! Bool
            let rescan = a[3] as! Bool
            MediaBox.migrationEnvironment.clock = { (seconds * 1_000_000_000, 0) }
            MediaBox.migrationEnvironment.isLocalVolume = { _ in local }
            MediaBox.migrationEnvironment.ignoresUnreadableScanWatermark = { rescan }
            output.append(MediaBoxContent.removeUnreadableFiles(inDirectory: root))
        case "marker":
            let mark = FileManager.default.contents(atPath: marker).flatMap { encryption.cipher()?.unreadableScanWatermark(marker: $0) }
            output.append(mark as Any)
        default: fatalError("unknown cleanup scan action")
        }
    }
    return output
}

private func purgeJournalProbe(_ actions: [[Any]]) -> [Any] {
    let root = directory + "/journal"
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    let path = root + "/pending"
    let journal = MediaBoxPurgeJournal(directory: root)
    var owner: MediaBoxPurgeJournal?
    var output: [Any] = []
    for a in actions {
        switch a[0] as! String {
        case "fixture": try! bytes(a[1] as! String).write(to: URL(fileURLWithPath: path))
        case "add":
            if owner == nil { owner = MediaBoxPurgeJournal(directory: root) }
            owner?.add(Set(a[1] as! [String]))
        case "close": owner = nil
        case "abandoned": output.append(journal.abandoned().sorted())
        case "remove": journal.remove(Set(a[1] as! [String]), includingAbandoned: a[2] as! Bool, where: { _ in true })
        case "exists": output.append(FileManager.default.fileExists(atPath: path))
        default: fatalError("unknown purge journal action")
        }
    }
    withExtendedLifetime(owner) {}
    return output
}

private func purgeBlockedWrites(_ actions: [[Any]]) -> [Any] {
    let media = box.mediaBox
    let ready = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    media.dataQueue.justDispatch {
        ready.signal()
        guard release.wait(timeout: .now() + 10) == .success else { fatalError("write gate timeout") }
    }
    guard ready.wait(timeout: .now() + 10) == .success else { fatalError("write queue timeout") }
    let log = Atomic<[Bool]>(value: [])
    for a in actions {
        let id = MediaResourceId("queued-" + String(a[1] as! Int))
        switch a[0] as! String {
        case "write": media.storeResourceData(id, data: bytes(a[2] as! String), synchronous: a[3] as! Bool)
        case "cache":
            media.storeCachedResourceRepresentation(id.stringRepresentation, representationId: "p", keepDuration: .general, data: bytes(a[2] as! String)) { path in
                _ = log.modify { $0 + [!path.isEmpty] }
            }
        case "suspend": media.suspendResourceStorage([id])
        case "resume": media.resumeResourceStorage(id)
        case "purge": media.purgeResourceStorage([id])
        default: fatalError("unknown queued write operation")
        }
    }
    release.signal()
    media.dataQueue.sync {}
    return [log.swap([])]
}

func purgeProbe(_ op: [Any]) -> [Any] {
    let actions = Array(op.dropFirst(2)) as! [[Any]]
    let mode = op[1] as! String
    if mode == "scan" { return purgeScan(actions) }
    if mode == "journal" { return purgeJournalProbe(actions) }
    if mode == "queue" { return purgeBlockedWrites(actions) }
    let media = box.mediaBox
    if mode == "scheduled" {
        let fm = FileManager.default
        let empty = media.basePath + "/empty_partial"
        let full = media.basePath + "/full_partial"
        purgeSeed(media.basePath, ["empty_partial", "", -1])
        purgeSeed(media.basePath, ["full_partial", "fe", -1])
        let start = ProcessInfo.processInfo.systemUptime
        while fm.fileExists(atPath: empty) && ProcessInfo.processInfo.systemUptime - start < 48 {
            Thread.sleep(forTimeInterval: 0.1)
        }
        return [!fm.fileExists(atPath: empty), hex(try! Data(contentsOf: URL(fileURLWithPath: full)))]
    }
    let base = mode == "scratch" ? directory + "/scratch" : media.basePath
    let fm = FileManager.default
    var output: [Any] = []
    var held: [String: Disposable] = [:]
    defer { for handle in held.values { handle.dispose() } }
    for a in actions {
        func path(_ i: Int) -> String { purgeFixturePath(base, a[i] as! String) }
        func name() -> String { a[1] as! String }
        switch a[0] as! String {
        case "seed": for item in a[1] as! [[Any]] { purgeSeed(base, item) }
        case "link": try! fm.linkItem(atPath: path(1), toPath: path(2))
        case "exist":
            output.append((a[1] as! [String]).filter { fm.fileExists(atPath: purgeFixturePath(base, $0)) })
        case "read": output.append(MediaBoxContent.read(path: path(1)).map(hex) as Any)
        case "keep": held[name()] = media.keepResource(id: MediaResourceId(name())).start()
        case "open":
            held[name()] = media.resourceData(id: MediaResourceId(name()), option: .incremental(waitUntilFetchStatus: false), attemptSynchronously: true).start()
        case "release": held.removeValue(forKey: name())?.dispose()
        case "clean":
            media.dataQueue.sync {}
            output.append(first(Signal<Int,NoError> { subscriber in
                media.removeStaleEmptyPartialFiles(olderThan: probePurgeCutoff) { count in
                    subscriber.putNext(count)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }))
        case "scratch":
            output.append(MediaBox.removeEncryptionScratchFilesIfConfiguredBefore(basePath: base, olderThan: probePurgeCutoff))
        case "remove":
            let ids = (a[1] as! [String]).map(MediaResourceId.init)
            var progress: [Float] = []
            media.dataQueue.sync {
                let disposable = media.removeCachedResources(ids, force: a[2] as! Bool, notify: true).start(next: { progress.append($0) })
                disposable.dispose()
            }
            output.append(progress)
        case "track": media.trackResourceStorage(MediaResourceId(name()))
        case "startup":
            let journal = MediaBoxPurgeJournal(directory: base + "/.purge-journal")
            let done = DispatchSemaphore(value: 0)
            let subscription = media.didRemoveResources.start(next: { done.signal() })
            guard done.wait(timeout: .now() + 10) == .success else { fatalError("startup observation timeout") }
            if !journal.abandoned().isEmpty {
                guard done.wait(timeout: .now() + 10) == .success else { fatalError("startup purge timeout") }
            }
            subscription.dispose()
            output.append(journal.abandoned().sorted())
        default: fatalError("unknown purge action")
        }
    }
    return output
}
