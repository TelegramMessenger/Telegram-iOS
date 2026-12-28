import Foundation
import SwiftSignalKit
@testable import Postbox

private func p1mediaTempDir(_ suffix: String) -> String {
    let path = directory + "/p1media-\(suffix)-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    return path
}

private func p1mediaFileMapEinval() -> [Any] {
    let root = p1mediaTempDir("filemap")
    let path = root + "/sparse.meta"
    let fd = open(path, O_RDWR | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
    precondition(fd >= 0)
    var magic: UInt32 = 0x7bac1487
    var crc: UInt32 = 0
    var count: Int32 = 0x0800_0000
    _ = withUnsafeBytes(of: &magic) { write(fd, $0.baseAddress!, 4) }
    _ = withUnsafeBytes(of: &crc) { write(fd, $0.baseAddress!, 4) }
    _ = withUnsafeBytes(of: &count) { write(fd, $0.baseAddress!, 4) }
    let payloadLength: Int64 = 8 + Int64(count) * 2 * 8
    precondition(ftruncate(fd, 12 + payloadLength) == 0)
    close(fd)
    let manager = MediaBoxFileManager(queue: nil)
    let outcome: String
    do {
        _ = try withExtendedLifetime(manager) {
            try MediaBoxFileMap.read(manager: manager, path: path)
        }
        outcome = "ok"
    } catch {
        outcome = "generic"
    }
    return [outcome]
}

private func p1mediaCipherKeystream() -> [Any] {
    let bad = MediaBoxFileKeystream(key: [1, 2, 3], iv: [UInt8](repeating: 0, count: 16))
    var sample = Data([1, 2, 3, 4])
    let badResult = bad.apply(&sample, at: 0)

    let good = MediaBoxFileKeystream(key: [UInt8](repeating: 7, count: 32), iv: [UInt8](repeating: 9, count: 16))
    var buf = [UInt8](repeating: 0x55, count: 8)
    let zeroResult = buf.withUnsafeMutableBytes { bytes -> Bool in
        return good.apply(bytes.baseAddress!, count: 0, at: 0)
    }
    return [badResult, zeroResult]
}

private func p1mediaCipherIO() -> [Any] {
    let sample = [UInt8]([1, 2, 3, 4])
    let pwriteBad = sample.withUnsafeBytes { bytes -> Bool in
        return mediaBoxPWriteFully(-1, bytes.baseAddress!, bytes.count, 0)
    }

    var fds: [Int32] = [0, 0]
    precondition(pipe(&fds) == 0)
    defer {
        close(fds[0])
        close(fds[1])
    }
    let origFlags = fcntl(fds[1], F_GETFL, 0)
    _ = fcntl(fds[1], F_SETFL, origFlags | O_NONBLOCK)
    let chunk = [UInt8](repeating: 0x41, count: 4096)
    while true {
        let written = chunk.withUnsafeBytes { write(fds[1], $0.baseAddress!, $0.count) }
        if written <= 0 {
            break
        }
    }
    _ = fcntl(fds[1], F_SETFL, origFlags)

    var newAction = sigaction()
    newAction.__sigaction_u.__sa_handler = { _ in }
    newAction.sa_flags = 0
    sigemptyset(&newAction.sa_mask)
    var oldAction = sigaction()
    precondition(sigaction(SIGUSR1, &newAction, &oldAction) == 0)
    defer {
        _ = sigaction(SIGUSR1, &oldAction, nil)
    }

    let callerThread = pthread_self()
    let readFd = fds[0]
    let helperDone = DispatchSemaphore(value: 0)
    DispatchQueue.global(qos: .userInteractive).async {
        usleep(20_000)
        pthread_kill(callerThread, SIGUSR1)
        usleep(20_000)
        var drain = [UInt8](repeating: 0, count: 65536)
        _ = drain.withUnsafeMutableBytes { read(readFd, $0.baseAddress!, $0.count) }
        helperDone.signal()
    }
    let writeEintrOk = sample.withUnsafeBytes { bytes -> Bool in
        return mediaBoxWriteFully(fds[1], bytes.baseAddress!, bytes.count)
    }
    helperDone.wait()

    let root = p1mediaTempDir("cipherio")
    let srcPath = root + "/src"
    let roDir = root + "/ro"
    try! Data([10, 20, 30, 40]).write(to: URL(fileURLWithPath: srcPath))
    try! FileManager.default.createDirectory(atPath: roDir, withIntermediateDirectories: true)
    var pipeFds: [Int32] = [0, 0]
    precondition(pipe(&pipeFds) == 0)
    defer {
        close(pipeFds[0])
        close(pipeFds[1])
    }
    let dstPath = roDir + "/dst"
    precondition(symlink("/dev/fd/\(pipeFds[1])", dstPath + ".mbtmp") == 0)
    precondition(chmod(roDir, 0o555) == 0)
    defer {
        _ = chmod(roDir, 0o755)
    }
    let enc = MediaBoxEncryption()
    let key = MediaBoxEncryptionKey(id: 71, key: Data(repeating: 71, count: 32))!
    let cipher = MediaBoxFileCipher(key: key)
    let fsyncFail = enc.encryptFile(from: srcPath, to: dstPath, cipher: cipher)

    return [pwriteBad, writeEintrOk, fsyncFail]
}

private func p1mediaCopyPlainFallback() -> [Any] {
    let root = p1mediaTempDir("copyplain")
    let sysSrc = "/System/Library/CoreServices/SystemVersion.plist"
    let dst1 = root + "/sys.plist"
    try! MediaBoxContent.copyItem(atPath: sysSrc, toPath: dst1)
    let copied = hex(try! Data(contentsOf: URL(fileURLWithPath: dst1)))

    let dst2 = root + "/nullcopy"
    var nullFailed = false
    do {
        try MediaBoxContent.copyItem(atPath: "/dev/null", toPath: dst2)
    } catch {
        nullFailed = true
    }
    let dst2Exists = FileManager.default.fileExists(atPath: dst2)

    let fifoPath = root + "/source.fifo"
    let dst3 = root + "/race.dst"
    precondition(mkfifo(fifoPath, 0o600) == 0)
    let copyDone = DispatchSemaphore(value: 0)
    var copyError: Int?
    DispatchQueue.global(qos: .userInteractive).async {
        do {
            try MediaBoxContent.copyItem(atPath: fifoPath, toPath: dst3)
        } catch let error as CocoaError {
            copyError = error.code.rawValue
        } catch {
        }
        copyDone.signal()
    }
    usleep(30_000)
    try! Data([1]).write(to: URL(fileURLWithPath: dst3))
    let wfd = open(fifoPath, O_WRONLY)
    if wfd >= 0 {
        close(wfd)
    }
    copyDone.wait()

    return [copied, nullFailed, dst2Exists, copyError as Any, hex(try! Data(contentsOf: URL(fileURLWithPath: dst3)))]
}

private func p1mediaV2EncryptedErrors() -> [Any] {
    let root = p1mediaTempDir("v2enc")
    let queue = Queue(name: "p1media.v2enc")
    var reads: [Any] = []

    queue.sync {
        let enc = MediaBoxEncryption()
        enc.keyProvider = { MediaBoxEncryptionKey(id: 72, key: Data(repeating: 72, count: 32)) }
        enc.encryptsWrites = true

        let managerA = MediaBoxFileManager(queue: queue)
        let dirA = root + "/a"
        try! FileManager.default.createDirectory(atPath: dirA, withIntermediateDirectories: true)
        let fileA = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: managerA,
            storageBox: nil,
            resourceId: Data("v2a".utf8),
            path: dirA + "/full",
            partialPath: dirA + "/part",
            metaPath: dirA + "/meta",
            encryption: enc
        )!
        fileA.internalStore(data: Data([1, 2, 3, 4]), range: (-4)..<0)
        let sumA = (try? MediaBoxFileMap.read(manager: managerA, path: dirA + "/meta").sum) ?? 0
        reads.append(sumA)

        let managerB = MediaBoxFileManager(queue: queue)
        let dirB = root + "/b"
        try! FileManager.default.createDirectory(atPath: dirB, withIntermediateDirectories: true)
        let partB = dirB + "/part"
        let metaB = dirB + "/meta"
        let fileB = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: managerB,
            storageBox: nil,
            resourceId: Data("v2b".utf8),
            path: dirB + "/full",
            partialPath: partB,
            metaPath: metaB,
            encryption: enc
        )!
        fileB.internalStore(data: Data([1, 2, 3, 4]), range: 0..<4)
        var fillers: [MediaBoxFileManager.Item] = []
        for i in 0 ..< 18 {
            let fillerPath = dirB + "/filler-\(i)"
            let item = managerB.open(path: fillerPath, mode: .readwrite)!
            try! item.access { _ in }
            fillers.append(item)
        }
        withExtendedLifetime(fillers) {
            unlink(partB)
            precondition(mkfifo(partB, 0o600) == 0)
            fileB.internalStore(data: Data([5, 6, 7, 8]), range: 4..<8)
        }
        let sumB = (try? MediaBoxFileMap.read(manager: managerB, path: metaB).sum) ?? -1
        reads.append(sumB)

        let managerC = MediaBoxFileManager(queue: queue)
        let dirC = root + "/c"
        try! FileManager.default.createDirectory(atPath: dirC, withIntermediateDirectories: true)
        let partC = dirC + "/part"
        let fileC = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: managerC,
            storageBox: nil,
            resourceId: Data("v2c".utf8),
            path: dirC + "/full",
            partialPath: partC,
            metaPath: dirC + "/meta",
            encryption: enc
        )!
        fileC.internalStore(data: Data([1, 2, 3, 4]), range: 0..<4)
        let beforeC = try! Data(contentsOf: URL(fileURLWithPath: partC))
        let prevSig = signal(SIGXFSZ, SIG_IGN)
        var oldLimit = rlimit()
        precondition(getrlimit(RLIMIT_FSIZE, &oldLimit) == 0)
        var zeroLimit = rlimit(rlim_cur: 0, rlim_max: oldLimit.rlim_max)
        precondition(setrlimit(RLIMIT_FSIZE, &zeroLimit) == 0)
        defer {
            _ = setrlimit(RLIMIT_FSIZE, &oldLimit)
            _ = signal(SIGXFSZ, prevSig)
        }
        fileC.internalStore(data: Data([9, 9, 9, 9]), range: 0..<4)
        let afterC = try! Data(contentsOf: URL(fileURLWithPath: partC))
        reads.append([hex(beforeC), hex(afterC)])

        _ = setrlimit(RLIMIT_FSIZE, &oldLimit)
        _ = signal(SIGXFSZ, prevSig)

        let managerD = MediaBoxFileManager(queue: queue)
        let dirD = root + "/d"
        try! FileManager.default.createDirectory(atPath: dirD, withIntermediateDirectories: true)
        let partD = dirD + "/part"
        let fileD = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: managerD,
            storageBox: nil,
            resourceId: Data("v2d".utf8),
            path: dirD + "/full",
            partialPath: partD,
            metaPath: dirD + "/meta",
            encryption: enc
        )!
        fileD.internalStore(data: Data([1, 2, 3, 4]), range: 0..<4)
        let beforeD = try! Data(contentsOf: URL(fileURLWithPath: partD))
        precondition(chflags(partD, UInt32(UF_IMMUTABLE)) == 0)
        defer {
            _ = chflags(partD, 0)
        }
        fileD.internalStore(data: Data([8, 8, 8, 8]), range: 0..<4)
        let afterD = try! Data(contentsOf: URL(fileURLWithPath: partD))
        reads.append([hex(beforeD), hex(afterD)])
    }

    return reads
}

private func p1mediaPartialDeinitError() -> [Any] {
    let root = p1mediaTempDir("partialerr")
    let queue = Queue(name: "p1media.partialerr")
    let storageBox = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root + "/sb", isMainProcess: true)
    var fired = false
    queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        var partial: MediaBoxPartialFile? = MediaBoxPartialFile(
            queue: queue,
            manager: manager,
            storageBox: storageBox,
            resourceId: Data("perr".utf8),
            path: root + "/part",
            metaPath: root + "/part.meta",
            completePath: root + "/full",
            completed: { _ in }
        )
        let req = partial!.fetched(range: 0..<4, priority: .default, fetch: { _ in
            return Signal { subscriber in
                return ActionDisposable {
                    fired = true
                    subscriber.putError(.generic)
                }
            }
        }, error: { _ in }, completed: {})
        partial = nil
        req.dispose()
    }
    return [fired]
}

private func p1mediaMigrationEdgeCases(_ op: [Any]) -> [Any] {
    let root = p1mediaTempDir("migration")
    let shareDiff = MediaBox.migrationDirectoriesShareDevice([root, "/dev"])

    let appendDir = root + "/append"
    try! FileManager.default.createDirectory(atPath: appendDir, withIntermediateDirectories: true)
    precondition(chflags(appendDir, UInt32(UF_APPEND)) == 0)
    let renameBlocked = MediaBox.renameUpdatesChangeTime(directory: appendDir)
    precondition(chflags(appendDir, 0) == 0)
    if let names = try? FileManager.default.contentsOfDirectory(atPath: appendDir) {
        for name in names {
            unlink(appendDir + "/" + name)
        }
    }

    let key = MediaBoxEncryptionKey(id: 73, key: Data(repeating: 73, count: 32))!
    let payload = bytes(op[2] as! String)
    let representations = op[3] as! Int
    let aliases = op[4] as! Int
    let blocked = op[5] as! Int
    let media1 = MediaBox(basePath: root + "/mb1", isMainProcess: true)
    media1.encryptionKeyProvider = { key }
    media1.encryptWrites = true
    let baseRep = media1.basePath + "/cache/res:0"
    try! Data(payload).write(to: URL(fileURLWithPath: baseRep))
    for i in 1 ..< representations {
        precondition(link(baseRep, media1.basePath + "/cache/res:\(i)") == 0)
    }
    var events: [String] = []
    func migrate(_ media: MediaBox, _ label: String, _ beforeCommit: @escaping () -> Void) -> MediaBoxEncryptionMigrationResult {
        let done = DispatchSemaphore(value: 0)
        var result = MediaBoxEncryptionMigrationResult()
        phaseTrace("P1M07 \(label) submit")
        media.migrateExistingFilesToEncryption(willCommit: { path in
            let name = (path as NSString).lastPathComponent
            phaseTrace("P1M07 \(label) willCommit start \(name)")
            events.append(name)
            beforeCommit()
            phaseTrace("P1M07 \(label) willCommit end")
        }, completion: { value in
            result = value
            phaseTrace("P1M07 \(label) signal encrypted=\(value.encrypted) deferred=\(value.deferred) failed=\(value.failed)")
            done.signal()
        })
        let deadline = DispatchTime.now() + 15
        phaseTrace("P1M07 \(label) wait entry")
        guard done.wait(timeout: deadline) == .success else {
            phaseTrace("P1M07 \(label) wait timeout")
            fatalError("\(label) timeout")
        }
        phaseTrace("P1M07 \(label) wait success")
        return result
    }
    phaseTrace("P1M07 setup representations=\(representations)")
    let res1 = migrate(media1, "migration1") { _ = media1.resourceStorageAccess.invalidate(["res"]) }
    let prior = try! Data(contentsOf: URL(fileURLWithPath: baseRep))
    let media2 = MediaBox(basePath: root + "/mb2", isMainProcess: true)
    media2.encryptionKeyProvider = { key }
    media2.encryptWrites = true
    let primary = media2.basePath + "/res"
    try! payload.write(to: URL(fileURLWithPath: primary))
    let names = (0 ..< aliases).map { primary + String(format: "_%04d", $0) }
    for name in names { precondition(link(primary, name) == 0) }
    let blocker = names[blocked] + MediaBox.migrationStagingSuffix
    phaseTrace("P1M07 setup aliases=\(aliases) blockedIndex=\(blocked)")
    let res2 = migrate(media2, "migration2") { precondition(mkdir(blocker, 0o700) == 0) }
    let missing = names.indices.filter { !FileManager.default.fileExists(atPath: names[$0]) }
    var info = stat()
    precondition(lstat(primary, &info) == 0)
    let removed = rmdir(blocker)
    let staged = try! FileManager.default.contentsOfDirectory(atPath: media2.basePath).filter { $0.hasSuffix(MediaBox.migrationStagingSuffix) }
    guard case let .reader(reader) = media2.encryption.openReader(path: primary) else { return [events] }
    return [shareDiff, renameBlocked, res1.deferred, res1.encrypted, res2.encrypted, events, hex(prior), missing, Int(info.st_nlink), removed, staged, hex(reader.readData(offset: 0, count: payload.count))] as [Any]
}

private func p1mediaMediaBoxLifecycle() -> [Any] {
    let root = p1mediaTempDir("mblife")
    let media = MediaBox(basePath: root + "/mb", isMainProcess: true)
    var stalePaths: [String] = []
    var times = utimbuf(actime: 1_000_000, modtime: 1_000_000)
    for i in 0 ..< 200 {
        let p = root + String(format: "/mb/stale%03d_partial", i)
        let fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
        precondition(fd >= 0)
        close(fd)
        precondition(utime(p, &times) == 0)
        stalePaths.append(p)
    }

    let staleDone = DispatchSemaphore(value: 0)
    var staleRemoved = -1
    media.removeStaleEmptyPartialFiles(olderThan: 2_000_000) { count in
        staleRemoved = count
        staleDone.signal()
    }
    let scanDeadline = CFAbsoluteTimeGetCurrent() + 10.0
    while CFAbsoluteTimeGetCurrent() < scanDeadline {
        if stalePaths.contains(where: { access($0, F_OK) != 0 }) {
            break
        }
        usleep(200)
    }
    for p in stalePaths {
        unlink(p)
    }
    guard staleDone.wait(timeout: .now() + 10) == .success else { fatalError("stale timeout") }

    try! Data([1, 2, 3, 4]).write(to: URL(fileURLWithPath: root + "/mb/item1"))
    let lowDisp = media.updateResourceIndex(otherResourceContentType: 0, lowImpact: true, completion: {})
    usleep(120_000)
    lowDisp.dispose()
    usleep(450_000)

    for i in 0 ..< 160 {
        let d = media.updateResourceIndex(otherResourceContentType: 0, lowImpact: false, completion: {})
        if i % 40 != 0 {
            usleep(UInt32(i % 40))
        }
        d.dispose()
    }
    usleep(50_000)

    return [staleRemoved, hex(try! Data(contentsOf: URL(fileURLWithPath: root + "/mb/item1")))]
}

private func p1mediaCleanupCancel() -> [Any] {
    let root = p1mediaTempDir("cleanup")
    TempBox.initializeShared(basePath: root + "/temp", processType: "p1media", launchSpecificId: 1)
    let totalDir = root + "/total"
    let generalDir = root + "/general"
    let shortDir = root + "/short"
    for dir in [totalDir, generalDir, shortDir] {
        try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    var files: [String] = []
    for i in 0 ..< 500 {
        let p = totalDir + String(format: "/f%04d", i)
        try! Data([UInt8(i & 0xff)]).write(to: URL(fileURLWithPath: p))
        var t = utimbuf(actime: time_t(1_700_000_000 + i), modtime: time_t(1_700_000_000 + i))
        _ = utime(p, &t)
        files.append(p)
    }
    let sb = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root + "/sb", isMainProcess: true)
    let csb = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root + "/csb", isMainProcess: true)
    let cleanup = TimeBasedCleanup(
        storageBox: sb,
        cacheStorageBox: csb,
        generalPaths: [generalDir],
        totalSizeBasedPath: totalDir,
        shortLivedPaths: [shortDir],
        scanDelay: 0.0
    )
    cleanup.setMaxStoreTimes(general: 1000, shortLived: 1000, gigabytesLimit: 0)
    let deadline = CFAbsoluteTimeGetCurrent() + 5.0
    while CFAbsoluteTimeGetCurrent() < deadline {
        if access(files[0], F_OK) != 0 {
            break
        }
        usleep(200)
    }
    cleanup.setMaxStoreTimes(general: 1001, shortLived: 1000, gigabytesLimit: 0)
    cleanup.setMaxStoreTimes(general: Int32.max, shortLived: Int32.max, gigabytesLimit: Int32.max)
    usleep(100_000)
    let remaining = try! FileManager.default.contentsOfDirectory(atPath: totalDir).count

    let totalDir2 = root + "/total2"
    try! FileManager.default.createDirectory(atPath: totalDir2, withIntermediateDirectories: true)
    for i in 0 ..< 1500 {
        let p = totalDir2 + String(format: "/g%04d", i)
        let fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
        if fd >= 0 {
            var byte: UInt8 = 1
            _ = write(fd, &byte, 1)
            close(fd)
        }
    }
    let cleanup2 = TimeBasedCleanup(
        storageBox: sb,
        cacheStorageBox: csb,
        generalPaths: [generalDir],
        totalSizeBasedPath: totalDir2,
        shortLivedPaths: [shortDir],
        scanDelay: 0.0
    )
    cleanup2.setMaxStoreTimes(general: 1000, shortLived: 1000, gigabytesLimit: 1)
    usleep(5_000)
    cleanup2.setMaxStoreTimes(general: 1001, shortLived: 1000, gigabytesLimit: 1)
    usleep(5_000)
    cleanup2.setMaxStoreTimes(general: Int32.max, shortLived: Int32.max, gigabytesLimit: Int32.max)
    usleep(200_000)
    return [remaining]
}

func phase1MediaProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "filemap_einval": return p1mediaFileMapEinval()
    case "cipher_keystream": return p1mediaCipherKeystream()
    case "cipher_io": return p1mediaCipherIO()
    case "copy_plain_fallback": return p1mediaCopyPlainFallback()
    case "v2_encrypted_errors": return p1mediaV2EncryptedErrors()
    case "partial_deinit_error": return p1mediaPartialDeinitError()
    case "migration_edge_cases": return p1mediaMigrationEdgeCases(op)
    case "mediabox_lifecycle": return p1mediaMediaBoxLifecycle()
    case "cleanup_cancel": return p1mediaCleanupCancel()
    default: fatalError("unknown phase1MediaProbe op: \(op)")
    }
}

func phase1MediaGuard(_ name: String, _ box: Postbox, _ directory: String) {
    let root = directory + "/p1media-guard-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    switch name {
    case "p1media_storage_box_open_failure":
        let dbDir = root + "/sb/db"
        try! FileManager.default.createDirectory(atPath: dbDir, withIntermediateDirectories: true)
        try! Data(repeating: 0xff, count: 4096).write(to: URL(fileURLWithPath: dbDir + "/db_sqlite"))
        let storage = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root + "/sb", isMainProcess: false)
        _ = first(storage.totalSize())
    case "p1media_file_move_missing_size":
        let queue = Queue(name: "p1media.guard.move")
        let storage = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root + "/sb", isMainProcess: true)
        let currentTarget = Atomic<String>(value: "")
        let stop = Atomic<Bool>(value: false)
        DispatchQueue.global(qos: .userInteractive).async {
            while !stop.with({ $0 }) {
                let target = currentTarget.with({ $0 })
                if !target.isEmpty {
                    unlink(target)
                }
            }
        }
        queue.sync {
            let manager = MediaBoxFileManager(queue: queue)
            for i in 0 ..< 4000 {
                let tmp = root + "/src-\(i)"
                let dst = root + "/full-\(i)"
                try! Data([1, 2, 3]).write(to: URL(fileURLWithPath: tmp))
                let partial = MediaBoxPartialFile(
                    queue: queue,
                    manager: manager,
                    storageBox: storage,
                    resourceId: Data("mv\(i)".utf8),
                    path: root + "/part-\(i)",
                    metaPath: root + "/part-\(i).meta",
                    completePath: dst,
                    completed: { _ in }
                )!
                _ = currentTarget.swap(dst)
                partial.moveLocalFile(tempPath: tmp)
            }
        }
        _ = stop.swap(true)
    case "p1media_file_truncate_past_request":
        let queue = Queue(name: "p1media.guard.trunc")
        let storage = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root + "/sb", isMainProcess: true)
        queue.sync {
            let manager = MediaBoxFileManager(queue: queue)
            let partial = MediaBoxPartialFile(
                queue: queue,
                manager: manager,
                storageBox: storage,
                resourceId: Data("tr".utf8),
                path: root + "/part",
                metaPath: root + "/part.meta",
                completePath: root + "/full",
                completed: { _ in }
            )!
            _ = partial.data(range: 10..<20, waitUntilAfterInitialFetch: false, next: { _ in })
            partial.truncate(5)
        }
    default:
        fatalError("unknown phase1MediaGuard: \(name)")
    }
}
