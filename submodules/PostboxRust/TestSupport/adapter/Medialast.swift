import Foundation
@testable import Postbox
import SwiftSignalKit

private func lastMediaKey(_ root: String) -> MediaBoxEncryption {
    let key = MediaBoxEncryption()
    key.keyProvider = { MediaBoxEncryptionKey(id: 77, key: Data(repeating: 9, count: 32)) }
    key.encryptsWrites = true
    MediaBoxEncryptionRegistry.register(basePath: root, encryption: key)
    return key
}

private func lastMediaScan(_ root: String, _ data: Data, descriptors: Bool) -> [Any] {
    let fm = FileManager.default
    let path = root + "/first/probe.bin"
    for name in ["first", "second"] {
        try! fm.createDirectory(atPath: root + "/" + name, withIntermediateDirectories: true)
    }
    try! data.write(to: URL(fileURLWithPath: path))
    if descriptors {
        let handle = FileHandle(forReadingAtPath: path)!
        let seen = Atomic<Bool>(value: false)
        setPostboxLogger({ message in
            if message.hasSuffix("/medialast/first/probe.bin") { _ = seen.swap(true) }
        }, sync: {})
        printOpenFiles()
        let before = seen.swap(false)
        handle.closeFile()
        printOpenFiles()
        let after = seen.swap(false)
        setPostboxLogger({ _ in }, sync: {})
        return [before, after]
    }
    try! fm.linkItem(atPath: path, toPath: root + "/second/alias")
    var reads: [Any] = []
    let queue = Queue(name: "fixture.media.scan")
    queue.sync {
        let db = TempScanDatabase(queue: queue, basePath: root + "/db")!
        defer { db.dispose() }
        var remaining = 100
        var identities = Set<FileIdentity>()
        db.begin()
        for name in ["first", "second"] {
            let result = scanFiles(at: root + "/" + name, olderThan: 0, includeSubdirectories: false,
                performSizeMapping: name == "second", tempDatabase: db, reportMemoryUsageInterval: 100,
                reportMemoryUsageRemaining: &remaining, seenLinkedInodes: &identities)
            reads.append(result.totalSize)
        }
        db.commit()
        var sizes: [Int64] = []
        db.topByAccessTime { size, _ in sizes.append(size); return true }
        reads.append(sizes)
    }
    return reads
}

private func lastMediaPartial(_ root: String, _ data: Data, _ mode: String) -> [Any] {
    let media = box.mediaBox
    let queue = media.dataQueue
    let path = root + "/part", meta = path + ".meta", full = path + ".full"
    var reads: [Any] = []
    queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        func openFile() -> MediaBoxPartialFile {
            MediaBoxPartialFile(queue: queue, manager: manager, storageBox: media.storageBox,
                resourceId: Data("last.partial".utf8), path: path, metaPath: meta, completePath: full,
                completed: { _ in reads.append("done") })!
        }
        let size = Int64(data.count)
        if mode == "reopen" {
            func raw() -> Data? {
                MediaBoxPartialFile.extractPartialData(manager: manager, path: path, metaPath: meta, range: 0..<size)
            }
            reads.append(raw() == nil)
            let map = MediaBoxFileMap()
            map.fill(0..<size)
            map.serialize(manager: manager, to: meta)
            reads.append(openFile().storedSize)
            try! data.write(to: URL(fileURLWithPath: path))
            let current = openFile()
            reads.append(current.storedSize)
            reads.append(current.read(range: 0..<size).map(hex) as Any)
            let handle = FileHandle(forWritingAtPath: path)!
            handle.truncateFile(atOffset: 1)
            handle.closeFile()
            reads.append(current.read(range: 0..<size) == nil)
            reads.append(openFile().storedSize)
            MediaBoxFileMap().serialize(manager: manager, to: meta)
            reads.append(openFile().storedSize)
            try! FileManager.default.removeItem(atPath: meta)
            reads.append(raw() == nil)
            return
        }
        let file = openFile()
        let pipe = ValuePipe<MediaResourceDataFetchResult>()
        let request = file.fetched(range: 0..<(size + 1), priority: .default, fetch: { _ in
            pipe.signal() |> castError(MediaResourceDataFetchError.self)
        }, error: { _ in reads.append("error") }, completed: { reads.append("fetched") })
        defer { request.dispose() }
        if mode == "move" {
            TempBox.initializeShared(basePath: root + "/temp", processType: "test", launchSpecificId: 1)
            let temp = TempBox.shared.tempFile(fileName: "payload")
            try! data.write(to: URL(fileURLWithPath: temp.path))
            pipe.putNext(.moveTempFile(file: temp))
            reads.append(FileManager.default.fileExists(atPath: temp.path))
        } else {
            let ranges = file.rangeStatus(next: { set in
                reads.append(set.ranges.map { [$0.lowerBound, $0.upperBound] })
            }, completed: { reads.append("closed") })
            defer { ranges.dispose() }
            pipe.putNext(.dataPart(resourceOffset: 0, data: data, range: 0..<2, complete: false))
            let status = file.status(next: {
                if case let .Fetching(_, progress) = $0 { reads.append(progress) }
            }, completed: {}, size: size)
            status.dispose()
            pipe.putNext(.reset)
            pipe.putNext(.dataPart(resourceOffset: 0, data: data, range: 0..<size, complete: true))
        }
        reads.append(FileManager.default.contents(atPath: full).map(hex) as Any)
    }
    return reads
}

func medialastProbe(_ op: [Any]) -> [Any] {
    let root = directory + "/medialast"
    let fm = FileManager.default
    try! fm.createDirectory(atPath: root, withIntermediateDirectories: true)
    let path = root + "/source", dest = root + "/dest"
    let data = bytes(op[2] as! String)
    let mode = op[1] as! String
    let store = MediaBoxPlaintextLeaseStore(rootPath: root + "/leases")
    var reads: [Any] = []
    switch mode {
    case "scan": return lastMediaScan(root, data, descriptors: false)
    case "descriptors": return lastMediaScan(root, data, descriptors: true)
    case "move", "reopen", "reset": return lastMediaPartial(root, data, mode)
    case "lease":
        try! data.write(to: URL(fileURLWithPath: path))
        let blocked = MediaBoxPlaintextLeaseStore(rootPath: path)
        reads.append(blocked.lease(sourcePath: path, fileName: "file") == nil)
        reads.append(store.removeAbandonedProcessDirectories())
        reads.append(store.lease(sourcePath: dest, fileName: "file") == nil)
        let longName = "item." + String(repeating: "x", count: 300)
        reads.append(store.lease(sourcePath: path, fileName: longName) == nil)
        let key = lastMediaKey(root)
        defer { withExtendedLifetime(key) {} }
        reads.append(MediaBoxContent.write(data, to: dest))
        reads.append(store.lease(sourcePath: dest, fileName: longName) == nil)
        let live = root + "/leases/0" + (store.processDirectory as NSString).lastPathComponent
        for dir in [live, root + "/leases/0-0"] {
            try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        reads.append(store.removeAbandonedProcessDirectories())
        reads.append(fm.fileExists(atPath: live))
        let signal = DispatchSemaphore(value: 0)
        let lease = MediaBoxPlaintextLease(path: dest, isDecryptedCopy: false, onRelease: { signal.signal() })
        store.retain(lease, for: 0)
        reads.append(signal.wait(timeout: .now() + 5) == .success)
        lease.release()
        reads.append(signal.wait(timeout: .now()) == .success)
    case "truncate":
        let key = lastMediaKey(root)
        defer { withExtendedLifetime(key) {} }
        reads.append(MediaBoxContent.write(data, to: path))
        let reader = MediaBoxContent.reader(path: path)!
        let writer = MediaBoxAppendWriter.open(path: path)!
        try! Data([42]).write(to: URL(fileURLWithPath: dest))
        let handle = FileHandle(forWritingAtPath: path)!
        handle.truncateFile(atOffset: 0)
        handle.closeFile()
        reads.append(writer.append(data) == nil)
        reads.append(MediaBoxContent.read(reader, offset: 1, count: 2) == nil)
        reads.append(MediaBoxContent.write(reader, to: dest))
        reads.append(fm.contents(atPath: dest).map(hex) as Any)
        reads.append(try! fm.contentsOfDirectory(atPath: root).filter { $0.hasSuffix(".tgexport") }.count)
    case "expired":
        withExtendedLifetime(lastMediaKey(root)) {
            reads.append(MediaBoxContent.write(data, to: path))
            reads.append(MediaBoxContent.encryptPlainFiles(inDirectory: dest))
            reads.append(MediaBoxContent.removeUnreadableFiles(inDirectory: dest))
        }
        reads.append(MediaBoxContent.read(path: path) == nil)
        reads.append(MediaBoxAppendWriter.open(path: path) == nil)
        reads.append(store.lease(sourcePath: path, fileName: "file") == nil)
    case "append-rollback":
        let key = lastMediaKey(dest)
        defer { withExtendedLifetime(key) {} }
        try! fm.createDirectory(atPath: dest, withIntermediateDirectories: true)
        let encrypted = dest + "/new"
        try! data.prefix(2).write(to: URL(fileURLWithPath: path))
        let writer = MediaBoxAppendWriter.open(path: path)!
        let suffix = Data(data.dropFirst(2))
        var saved = rlimit()
        precondition(getrlimit(RLIMIT_FSIZE, &saved) == 0)
        do {
            let handler = signal(SIGXFSZ, SIG_IGN)
            defer { _ = signal(SIGXFSZ, handler) }
            var limit = saved
            limit.rlim_cur = 3
            precondition(setrlimit(RLIMIT_FSIZE, &limit) == 0)
            defer { precondition(setrlimit(RLIMIT_FSIZE, &saved) == 0) }
            reads.append(writer.append(suffix) == nil)
            reads.append(MediaBoxAppendWriter.open(path: encrypted) == nil)
        }
        reads.append(fm.contents(atPath: path).map(hex) as Any)
        reads.append(fm.contents(atPath: encrypted)?.count as Any)
        reads.append(writer.append(suffix) as Any)
        reads.append(fm.contents(atPath: path).map(hex) as Any)
        let retry = MediaBoxAppendWriter.open(path: encrypted)!
        reads.append(retry.append(data) as Any)
        reads.append(MediaBoxContent.read(path: encrypted).map(hex) as Any)
        reads.append(fm.contents(atPath: encrypted) != data)
    case "scan-retry":
        let key = lastMediaKey(root)
        let saved = MediaBox.migrationEnvironment
        defer { MediaBox.migrationEnvironment = saved }
        MediaBox.migrationEnvironment.isLocalVolume = { _ in true }
        MediaBox.migrationEnvironment.renameUpdatesChangeTime = { _ in true }
        MediaBox.migrationEnvironment.clock = { (4_000_000_000_000_000_000, 0) }
        let marker = root + "/" + MediaBoxEncryption.unreadableScanMarkerName
        try! data.write(to: URL(fileURLWithPath: path))
        precondition(MediaBoxContent.write(data, to: dest))
        key.keyProvider = { MediaBoxEncryptionKey(id: 78, key: Data(repeating: 12, count: 32)) }
        do {
            precondition(chmod(path, 0) == 0)
            defer { precondition(chmod(path, 0o600) == 0) }
            precondition(chflags(dest, UInt32(UF_IMMUTABLE)) == 0)
            defer { precondition(chflags(dest, 0) == 0) }
            var plain = stat(), locked = stat()
            precondition(lstat(path, &plain) == 0 && lstat(dest, &locked) == 0)
            reads.append(MediaBoxContent.removeUnreadableFiles(inDirectory: root))
            let value = fm.contents(atPath: marker).flatMap { key.cipher()?.unreadableScanWatermark(marker: $0) }
            reads.append(value == Int64(min(plain.st_ctimespec.tv_sec, locked.st_ctimespec.tv_sec)))
            reads.append(fm.fileExists(atPath: dest))
        }
        reads.append(MediaBoxContent.removeUnreadableFiles(inDirectory: root))
        reads.append(fm.fileExists(atPath: dest))
        reads.append(fm.contents(atPath: path).map(hex) as Any)
        reads.append(MediaBoxContent.removeUnreadableFiles(inDirectory: root))
    case "interrupted":
        let key = lastMediaKey(root)
        let saved = MediaBox.migrationEnvironment
        defer { MediaBox.migrationEnvironment = saved }
        let marker = root + "/" + MediaBoxEncryption.unreadableScanMarkerName
        try! data.write(to: URL(fileURLWithPath: path))
        MediaBox.migrationEnvironment.isLocalVolume = { _ in true }
        MediaBox.migrationEnvironment.renameUpdatesChangeTime = { _ in true }
        MediaBox.migrationEnvironment.clock = { (4_000_000_000_000_000_000, 0) }
        MediaBox.migrationEnvironment.readDirectoryEntry = { _ in errno = EIO; return nil }
        reads.append(MediaBoxContent.removeUnreadableFiles(inDirectory: root))
        reads.append(fm.fileExists(atPath: marker))
        MediaBox.migrationEnvironment.readDirectoryEntry = saved.readDirectoryEntry
        MediaBox.migrationEnvironment.readSignature = { _, _, _ in -1 }
        reads.append(MediaBoxContent.removeUnreadableFiles(inDirectory: root))
        let value = fm.contents(atPath: marker).flatMap { key.cipher()?.unreadableScanWatermark(marker: $0) }
        reads.append(value.map { $0 > 0 && $0 < 3_000_000_000 } as Any)
        reads.append(fm.contents(atPath: path).map(hex) as Any)
    default: fatalError("unknown medialast operation")
    }
    return reads
}
