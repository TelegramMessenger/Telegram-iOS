import Darwin
import Foundation
@testable import Postbox
import sqlcipher
import SwiftSignalKit

private let p1StorageQueue = Queue(name: "PostboxConformance.Phase1Storage")

private func p1Credentials(_ current: UInt8, previous: UInt8? = nil, force: Bool = true) -> ValueBoxEncryptionParameters {
    func material(_ seed: UInt8) -> ValueBoxEncryptionParameters.Previous {
        .init(
            key: .init(data: Data(repeating: seed, count: 32))!,
            salt: .init(data: Data(repeating: seed &+ 1, count: 16))!
        )
    }
    let cur = material(current)
    return .init(forceEncryptionIfNoSet: force, key: cur.key, salt: cur.salt, previous: previous.map(material))
}

private func p1Open(
    _ path: String,
    parameters: ValueBoxEncryptionParameters?,
    owner: Bool,
    readOnly: Bool = false,
    inMemory: Bool = false
) -> SqliteValueBox? {
    SqliteValueBox(
        basePath: path,
        queue: p1StorageQueue,
        isTemporary: !owner,
        isReadOnly: readOnly,
        useCaches: false,
        removeDatabaseOnError: owner,
        encryptionParameters: parameters,
        upgradeProgress: { _ in },
        inMemory: inMemory
    )
}

private func p1SeedPlain(_ dbPath: String, wal: Bool = false, extraTables: Int = 0) {
    let db = Database(dbPath, readOnly: false)!
    precondition(db.execute(wal ? "PRAGMA journal_mode=WAL" : "PRAGMA journal_mode=DELETE"))
    precondition(db.execute("CREATE TABLE fixture (id INTEGER PRIMARY KEY, val BLOB)"))
    precondition(db.execute("INSERT INTO fixture VALUES (1, x'aabb')"))
    for i in 0 ..< extraTables {
        let padding = String(repeating: "a", count: 200)
        precondition(db.execute("CREATE TABLE extra_\(i)_\(padding) (id INTEGER PRIMARY KEY)"))
    }
    precondition(SqliteValueBox.closeConnection(db))
}

private func p1SeedEncrypted(_ basePath: String, parameters: ValueBoxEncryptionParameters, wal: Bool = true) {
    let store = p1Open(basePath, parameters: parameters, owner: true)!
    let table = ValueBoxTable(id: 911, keyType: .binary, compactValuesOnCreation: false)
    store.begin()
    store.set(table, key: key("01"), value: MemoryBuffer(data: bytes("deadbeef")))
    store.commit()
    store.internalClose()
    if !wal {
        let hexKey = SqliteValueBox.cipherHexKey(key: parameters.key, salt: parameters.salt)
        guard case let .success(db) = SqliteValueBox.openCipherConnection(path: basePath + "/db_sqlite", readOnly: false, hexKey: hexKey) else {
            fatalError("open seeded encrypted db failed")
        }
        precondition(db.execute("PRAGMA journal_mode=DELETE"))
        precondition(SqliteValueBox.closeConnection(db))
    }
}

private func p1ExecRaw(_ db: OpaquePointer?, _ bytes: [UInt8]) -> Int32 {
    var terminated = bytes
    if terminated.last != 0 {
        terminated.append(0)
    }
    return terminated.withUnsafeBufferPointer { buf in
        buf.baseAddress!.withMemoryRebound(to: CChar.self, capacity: terminated.count) { ptr in
            sqlite3_exec(db, ptr, nil, nil, nil)
        }
    }
}

private final class P1HookState {
    var mode: String = ""
    var targetPathSuffix: String = ""
    var active: Bool = false
    var slowSemaphore: DispatchSemaphore?
    var slowFired: Bool = false
    var leakedStmt: OpaquePointer?
    var extraPath: String = ""
    var immutableSet: Bool = false
    var didInterrupt: Bool = false
    var dbHandle: OpaquePointer?
    var sqlCount: Int = 0
}

private let p1HookState = P1HookState()

private let p1Authorizer: @convention(c) (
    UnsafeMutableRawPointer?,
    Int32,
    UnsafePointer<CChar>?,
    UnsafePointer<CChar>?,
    UnsafePointer<CChar>?,
    UnsafePointer<CChar>?
) -> Int32 = { _, action, arg1, arg2, _, _ in
    let s1 = arg1.map { String(cString: $0).lowercased() } ?? ""
    let s2 = arg2.map { String(cString: $0).lowercased() } ?? ""
    switch p1HookState.mode {
    case "deny-test-wal":
        if action == SQLITE_PRAGMA && s1 == "journal_mode" {
            return SQLITE_DENY
        }
    case "deny-test-version":
        if action == SQLITE_PRAGMA && s1 == "user_version" {
            return SQLITE_DENY
        }
    case "slow-probe":
        if action == SQLITE_SELECT && !p1HookState.slowFired {
            p1HookState.slowFired = true
            _ = p1HookState.slowSemaphore?.wait(timeout: .now() + 20.0)
        }
    case "ignore-key":
        if action == SQLITE_PRAGMA && s1 == "key" {
            return SQLITE_IGNORE
        }
    case "deny-fullfsync":
        if action == SQLITE_PRAGMA && s1 == "fullfsync" {
            return SQLITE_DENY
        }
    case "deny-memory-journal":
        if action == SQLITE_PRAGMA && s1 == "journal_mode" && s2 == "memory" {
            return SQLITE_DENY
        }
    case "deny-exclusive-lock":
        if action == SQLITE_PRAGMA && s1 == "locking_mode" && s2 == "exclusive" {
            return SQLITE_DENY
        }
    case "deny-schema-after-exclusive":
        if p1HookState.active && action == SQLITE_READ && s1 == "sqlite_master" {
            p1HookState.sqlCount += 1
            if p1HookState.sqlCount >= 2 {
                return SQLITE_DENY
            }
        }
    case "deny-table-count-after-exclusive":
        if p1HookState.active && action == SQLITE_READ && s1 == "fixture" {
            return SQLITE_DENY
        }
    default:
        break
    }
    return SQLITE_OK
}

private let p1TraceCallback: @convention(c) (
    UInt32,
    UnsafeMutableRawPointer?,
    UnsafeMutableRawPointer?,
    UnsafeMutableRawPointer?
) -> Int32 = { event, _, pPtr, xPtr in
    if event == UInt32(SQLITE_TRACE_STMT) {
        if p1HookState.mode == "interrupt-table-rows" && p1HookState.active && !p1HookState.didInterrupt {
            let sql = xPtr.map { String(cString: $0.assumingMemoryBound(to: CChar.self)) } ?? ""
            if sql.contains("rootpage>0"), let db = p1HookState.dbHandle {
                p1HookState.didInterrupt = true
                sqlite3_interrupt(db)
            }
        }
    } else if event == UInt32(SQLITE_TRACE_CLOSE) {
        switch p1HookState.mode {
        case "export-unlink":
            if !p1HookState.extraPath.isEmpty {
                let _ = Darwin.unlink(p1HookState.extraPath)
                p1HookState.extraPath = ""
            }
        case "export-devnull":
            if !p1HookState.extraPath.isEmpty {
                let target = p1HookState.extraPath
                p1HookState.extraPath = ""
                let _ = Darwin.unlink(target)
                let _ = Darwin.symlink("/dev/null", target)
            }
        case "export-keep-wal":
            if !p1HookState.extraPath.isEmpty {
                let walPath = p1HookState.extraPath + "-wal"
                p1HookState.extraPath = ""
                try? Data(repeating: 0x5a, count: 32).write(to: URL(fileURLWithPath: walPath))
                if chflags(walPath, UInt32(UF_IMMUTABLE)) == 0 {
                    p1HookState.immutableSet = true
                }
            }
        case "swap-after-pageone":
            if !p1HookState.extraPath.isEmpty {
                let target = p1HookState.extraPath
                p1HookState.extraPath = ""
                try? Data(repeating: 0x42, count: 4096).write(to: URL(fileURLWithPath: target))
            }
        default:
            break
        }
    }
    return 0
}

private struct P1BadVtab {
    var base: sqlite3_vtab
}

private let p1BadVtabModulePtr: UnsafeMutablePointer<sqlite3_module> = {
    let ptr = UnsafeMutablePointer<sqlite3_module>.allocate(capacity: 1)
    var m = sqlite3_module()
    m.iVersion = 1
    m.xCreate = { db, _, _, _, ppVtab, _ in
        let rc = sqlite3_declare_vtab(db, "CREATE TABLE x(a INT)")
        guard rc == SQLITE_OK else { return rc }
        let raw = sqlite3_malloc(Int32(MemoryLayout<P1BadVtab>.size))
        memset(raw, 0, MemoryLayout<P1BadVtab>.size)
        ppVtab?.pointee = raw?.assumingMemoryBound(to: sqlite3_vtab.self)
        return SQLITE_OK
    }
    m.xConnect = m.xCreate
    m.xBestIndex = { _, _ in SQLITE_OK }
    m.xDisconnect = { pVtab in
        sqlite3_free(pVtab)
        return SQLITE_OK
    }
    m.xDestroy = m.xDisconnect
    m.xOpen = { _, ppCursor in
        let raw = sqlite3_malloc(Int32(MemoryLayout<sqlite3_vtab_cursor>.size))
        memset(raw, 0, MemoryLayout<sqlite3_vtab_cursor>.size)
        ppCursor?.pointee = raw?.assumingMemoryBound(to: sqlite3_vtab_cursor.self)
        return SQLITE_OK
    }
    m.xClose = { pCursor in
        sqlite3_free(pCursor)
        return SQLITE_OK
    }
    m.xFilter = { _, _, _, _, _ in SQLITE_OK }
    m.xNext = { _ in SQLITE_OK }
    m.xEof = { _ in 1 }
    m.xColumn = { _, _, _ in SQLITE_OK }
    m.xRowid = { _, _ in SQLITE_OK }
    m.xUpdate = { _, _, _, _ in SQLITE_OK }
    m.xBegin = { _ in SQLITE_OK }
    m.xSync = { pVtab in
        if !p1HookState.active {
            return SQLITE_OK
        }
        if let vtab = pVtab {
            if let buf = sqlite3_malloc(2)?.assumingMemoryBound(to: UInt8.self) {
                buf[0] = 0xff
                buf[1] = 0x00
                buf.withMemoryRebound(to: CChar.self, capacity: 2) { cptr in
                    vtab.pointee.zErrMsg = cptr
                }
            }
        }
        return SQLITE_ERROR
    }
    m.xCommit = { _ in SQLITE_OK }
    m.xRollback = { _ in SQLITE_OK }
    ptr.initialize(to: m)
    return ptr
}()

private let p1AutoExtension: @convention(c) (
    OpaquePointer?,
    UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
    OpaquePointer?
) -> Int32 = { db, _, _ in
    guard let db = db else { return SQLITE_OK }
    let filename = sqlite3_db_filename(db, "main").map { String(cString: $0) } ?? ""
    if !p1HookState.targetPathSuffix.isEmpty && !filename.hasSuffix(p1HookState.targetPathSuffix) {
        return SQLITE_OK
    }
    switch p1HookState.mode {
    case "deny-test-wal", "deny-test-version", "slow-probe", "ignore-key",
         "deny-fullfsync", "deny-memory-journal", "deny-exclusive-lock",
         "deny-schema-after-exclusive", "deny-table-count-after-exclusive":
        sqlite3_set_authorizer(db, p1Authorizer, nil)
    case "interrupt-table-rows":
        p1HookState.dbHandle = db
        sqlite3_trace_v2(db, UInt32(SQLITE_TRACE_STMT), p1TraceCallback, nil)
    case "export-unlink", "export-devnull", "export-keep-wal", "swap-after-pageone":
        sqlite3_trace_v2(db, UInt32(SQLITE_TRACE_CLOSE), p1TraceCallback, nil)
    case "leak-stmt-on-open":
        if p1HookState.leakedStmt == nil {
            var stmt: OpaquePointer? = nil
            if sqlite3_prepare_v2(db, "SELECT 1", -1, &stmt, nil) == SQLITE_OK {
                p1HookState.leakedStmt = stmt
            }
        }
    case "bad-utf8-vtab":
        p1HookState.dbHandle = db
        sqlite3_create_module(db, "p1badutf8", p1BadVtabModulePtr, nil)
    default:
        break
    }
    return SQLITE_OK
}

private func p1WithAutoExtension<T>(
    mode: String,
    suffix: String,
    extraPath: String = "",
    body: () -> T
) -> T {
    p1HookState.mode = mode
    p1HookState.targetPathSuffix = suffix
    p1HookState.active = false
    p1HookState.slowSemaphore = nil
    p1HookState.slowFired = false
    p1HookState.leakedStmt = nil
    p1HookState.extraPath = extraPath
    p1HookState.immutableSet = false
    p1HookState.didInterrupt = false
    p1HookState.dbHandle = nil
    p1HookState.sqlCount = 0
    let entry = unsafeBitCast(p1AutoExtension, to: (@convention(c) () -> Void).self)
    precondition(sqlite3_auto_extension(entry) == SQLITE_OK)
    defer {
        _ = sqlite3_cancel_auto_extension(entry)
        if let stmt = p1HookState.leakedStmt {
            sqlite3_finalize(stmt)
            p1HookState.leakedStmt = nil
        }
        p1HookState.mode = ""
        p1HookState.targetPathSuffix = ""
        p1HookState.active = false
        p1HookState.slowSemaphore = nil
        p1HookState.extraPath = ""
    }
    return body()
}

private func p1MappedFile(_ root: String) -> [Any] {
    let filePath = root + "/mapped.bin"
    let mapped = MappedFile(path: filePath)
    mapped.size = 32
    let payload: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]
    payload.withUnsafeBytes { raw in
        mapped.write(at: 4 ..< 12, from: raw.baseAddress!)
    }
    mapped.synchronize()
    var readBack = [UInt8](repeating: 0, count: 8)
    readBack.withUnsafeMutableBytes { raw in
        mapped.read(at: 4 ..< 12, to: raw.baseAddress!)
    }
    var window = [UInt8](repeating: 0, count: 16)
    window.withUnsafeMutableBytes { raw in
        mapped.read(at: 0 ..< 16, to: raw.baseAddress!)
    }
    mapped.clear()
    var afterClear = [UInt8](repeating: 0xff, count: 8)
    afterClear.withUnsafeMutableBytes { raw in
        mapped.read(at: 4 ..< 12, to: raw.baseAddress!)
    }
    return [mapped.size, hex(Data(readBack)), hex(Data(window)), hex(Data(afterClear))]
}

private func p1CodingEmptyRaw() -> [Any] {
    let emptyResult = PostboxDecoder.parseDataRaw(data: Data())
    let nsEmptyResult = PostboxDecoder.parseDataRaw(data: NSData() as Data)
    let mutEmptyResult = PostboxDecoder.parseDataRaw(data: NSMutableData() as Data)
    let sliceEmptyResult = PostboxDecoder.parseDataRaw(data: Data([1, 2])[1 ..< 1])
    let zeroLen = PostboxDecoder.parseDataRaw(data: Data([0, 0, 0, 0]))
    let twoBytes = PostboxDecoder.parseDataRaw(data: Data([2, 0, 0, 0, 0xab, 0xcd]))
    return [
        emptyResult == nil && nsEmptyResult == nil && mutEmptyResult == nil && sliceEmptyResult == nil,
        zeroLen.map(hex) ?? "nil",
        twoBytes.map(hex) ?? "nil"
    ]
}

private func p1NonUtf8Errors() -> [Any] {
    let db = Database(":memory:", readOnly: false)!
    let badSelect: [UInt8] = Array("SELECT * FROM \"".utf8) + [0xff] + Array("\";".utf8)
    let selectRc = p1ExecRaw(db.handle, badSelect)
    let currentError = db.currentError()

    precondition(db.execute("CREATE TABLE t (x INTEGER)"))
    let badTrigger: [UInt8] =
        Array("CREATE TRIGGER tr BEFORE INSERT ON t BEGIN SELECT RAISE(ABORT, '".utf8)
        + [0xff]
        + Array("'); END;".utf8)
    precondition(p1ExecRaw(db.handle, badTrigger) == SQLITE_OK)

    let stmt = sqlnextPrepare(db, "INSERT INTO t VALUES (1)")
    defer { stmt.destroy() }
    let stepRow = stmt.step(handle: db.handle, pathToRemoveOnError: nil)
    stmt.reset()
    let tryCode: Int32
    switch stmt.tryStep(handle: db.handle, pathToRemoveOnError: nil) {
    case .success: tryCode = SQLITE_OK
    case let .failure(err): tryCode = err.code
    }
    return [selectRc, currentError as Any, stepRow, tryCode]
}

private func p1BlobReadWrite(_ root: String) -> [Any] {
    let table = ValueBoxTable(id: 910, keyType: .binary, compactValuesOnCreation: false)
    let k = key("aa")
    var result: [Any] = []
    p1StorageQueue.sync {
        let store = p1Open(root + "/blob", parameters: nil, owner: true)!
        defer { store.internalClose() }
        store.begin()
        store.set(table, key: k, value: MemoryBuffer(data: bytes("0102030405060708")))
        store.commit()

        var readLen = -1
        var readSlice = [UInt8](repeating: 0, count: 4)
        store.begin()
        store.read(table, key: k) { length, reader in
            readLen = length
            readSlice.withUnsafeMutableBytes { buf in
                reader(buf.baseAddress!, 2, 4)
            }
        }
        store.commit()

        var rwLen = -1
        var rwReadSlice = [UInt8](repeating: 0, count: 4)
        let patch: [UInt8] = [0xff, 0xee, 0xdd]
        store.begin()
        store.readWrite(table, key: k) { length, reader, writer in
            rwLen = length
            rwReadSlice.withUnsafeMutableBytes { buf in
                reader(buf.baseAddress!, 4, 4)
            }
            patch.withUnsafeBytes { buf in
                writer(buf.baseAddress!, 1, 3)
            }
        }
        store.commit()

        store.begin()
        let finalData = store.get(table, key: k)!.makeData()
        store.commit()
        result = [readLen, hex(Data(readSlice)), rwLen, hex(Data(rwReadSlice)), hex(finalData)]
    }
    return result
}

private func p1WriteUnreadableHotJournal(_ journalPath: String) {
    var header: [UInt8] = [0xd9, 0xd5, 0x05, 0xf9, 0x20, 0xa1, 0x63, 0xd7]
    header.append(contentsOf: repeatElement(UInt8(0), count: 504))
    try! Data(header).write(to: URL(fileURLWithPath: journalPath))
    precondition(chmod(journalPath, 0) == 0)
}

private func p1RestoreMode(_ path: String) {
    _ = chmod(path, S_IRUSR | S_IWUSR)
}

private func p1OpenProbeUnavailable(_ root: String) -> [Any] {
    let oldCreds = p1Credentials(11)
    let newCredsWithPrev = p1Credentials(22, previous: 11)
    let newCredsOnly = p1Credentials(22, previous: nil)
    var results: [Any] = []

    p1StorageQueue.sync {
        // 1. DELETE-mode DB with chmod 0 hot journal -> SQLITE_CANTOPEN (14) in probeEncryption (lines 852-853)
        let d1 = root + "/cantopen"
        p1SeedEncrypted(d1, parameters: oldCreds, wal: false)
        let j1 = d1 + "/db_sqlite-journal"
        p1WriteUnreadableHotJournal(j1)
        var sawCantOpen1: [String] = []
        setPostboxLogger({ line in
            if line.hasPrefix("Database unavailable") {
                sawCantOpen1.append(line.components(separatedBy: " [")[0])
            }
        }, sync: {})
        let opened1 = p1Open(d1, parameters: oldCreds, owner: false, readOnly: false)
        setPostboxLogger({ _ in }, sync: {})
        p1RestoreMode(j1)
        results.append([opened1 != nil, sawCantOpen1] as [Any])

        // 2. keyedProbe unavailable (line 520): encrypted DELETE-mode DB, lock on "Setting encryption key"
        let d2 = root + "/keyed-unavail"
        p1SeedEncrypted(d2, parameters: oldCreds, wal: false)
        var blocker2: Database?
        var sawKeyedUnavail: [String] = []
        setPostboxLogger({ line in
            if line == "Setting encryption key" && blocker2 == nil {
                let db = Database(d2 + "/db_sqlite", readOnly: false)!
                precondition(db.execute("BEGIN EXCLUSIVE"))
                blocker2 = db
            }
            if line.hasPrefix("Database unavailable") {
                sawKeyedUnavail.append(line.components(separatedBy: " [")[0])
            }
        }, sync: {})
        let opened2 = p1Open(d2, parameters: oldCreds, owner: false, readOnly: true)
        setPostboxLogger({ _ in }, sync: {})
        if let b = blocker2 {
            _ = SqliteValueBox.closeConnection(b)
        }
        results.append([opened2 != nil, blocker2 != nil, sawKeyedUnavail] as [Any])

        // 3. previousDatabase probeSchema unavailable (lines 544-545)
        let d3 = root + "/prev-unavail"
        p1SeedEncrypted(d3, parameters: oldCreds, wal: false)
        let j3 = d3 + "/db_sqlite-journal"
        var sabotaged3 = false
        var sawUnavail3: [String] = []
        setPostboxLogger({ line in
            if line == "Encryption key is invalid" && !sabotaged3 {
                sabotaged3 = true
                p1WriteUnreadableHotJournal(j3)
            }
            if line.hasPrefix("Database unavailable") {
                sawUnavail3.append(line.components(separatedBy: " [")[0])
            }
        }, sync: {})
        let opened3 = p1Open(d3, parameters: newCredsWithPrev, owner: false, readOnly: false)
        setPostboxLogger({ _ in }, sync: {})
        p1RestoreMode(j3)
        results.append([opened3 != nil, sabotaged3, sawUnavail3] as [Any])

        // 4. currentDatabase reopen probeSchema unavailable (lines 565-566)
        let d4 = root + "/curr-unavail"
        p1SeedEncrypted(d4, parameters: oldCreds, wal: false)
        let j4 = d4 + "/db_sqlite-journal"
        var sabotaged4 = false
        var sawUnavail4: [String] = []
        setPostboxLogger({ line in
            if line == "Encryption key is invalid" && !sabotaged4 {
                sabotaged4 = true
                p1WriteUnreadableHotJournal(j4)
            }
            if line.hasPrefix("Database unavailable") {
                sawUnavail4.append(line.components(separatedBy: " [")[0])
            }
        }, sync: {})
        let opened4 = p1Open(d4, parameters: newCredsOnly, owner: false, readOnly: false)
        setPostboxLogger({ _ in }, sync: {})
        p1RestoreMode(j4)
        results.append([opened4 != nil, sabotaged4, sawUnavail4] as [Any])
    }
    return results
}

private func p1OpenFreshRecovery(_ root: String) -> [Any] {
    let files = FileManager.default
    let targetCreds = p1Credentials(33)
    let wrongCreds = p1Credentials(44)
    let stagedWrong = root + "/staged-wrong"
    let stagedWal = root + "/staged-wal"

    var results: [Any] = []
    p1StorageQueue.sync {
        p1SeedEncrypted(stagedWrong, parameters: wrongCreds, wal: false)
        p1SeedEncrypted(stagedWal, parameters: targetCreds, wal: false)
        // 1. freshProbe == .unavailable (line 655) on non-owner
        let d1 = root + "/fresh-unavail"
        let j1 = d1 + "/db_sqlite-journal"
        var swapped1 = false
        var sawUnavail1: [String] = []
        setPostboxLogger({ line in
            if line == "Not encrypted" {
                let _ = try? files.removeItem(atPath: d1 + "/db_sqlite")
            } else if line == "Empty database, setting the encryption key" && !swapped1 {
                swapped1 = true
                let _ = try? files.removeItem(atPath: d1 + "/db_sqlite")
                try! files.copyItem(atPath: stagedWal + "/db_sqlite", toPath: d1 + "/db_sqlite")
                p1WriteUnreadableHotJournal(j1)
            } else if line.hasPrefix("Database unavailable") {
                sawUnavail1.append(line.components(separatedBy: " [")[0])
            }
        }, sync: {})
        let opened1 = p1Open(d1, parameters: targetCreds, owner: false, readOnly: false)
        setPostboxLogger({ _ in }, sync: {})
        p1RestoreMode(j1)
        results.append([opened1 != nil, swapped1, sawUnavail1] as [Any])

        // 2. freshProbe == .unreadable on non-owner (lines 658-663)
        let d2 = root + "/fresh-unreadable-nonowner"
        var swapped2 = false
        var sawSetupFailed2: [String] = []
        setPostboxLogger({ line in
            if line == "Not encrypted" {
                let _ = try? files.removeItem(atPath: d2 + "/db_sqlite")
            } else if line == "Empty database, setting the encryption key" && !swapped2 {
                swapped2 = true
                let _ = try? files.removeItem(atPath: d2 + "/db_sqlite")
                try! files.copyItem(atPath: stagedWrong + "/db_sqlite", toPath: d2 + "/db_sqlite")
            } else if line.hasPrefix("Encryption setup") {
                sawSetupFailed2.append(line.components(separatedBy: " [")[0])
            }
        }, sync: {})
        let opened2 = p1Open(d2, parameters: targetCreds, owner: false, readOnly: false)
        setPostboxLogger({ _ in }, sync: {})
        results.append([opened2 != nil, swapped2, sawSetupFailed2] as [Any])

        // 3. freshProbe == .unreadable on owner -> recreates DB (line 665)
        let d3 = root + "/fresh-unreadable-owner"
        var swapped3 = false
        var sawSetupFailed3: [String] = []
        setPostboxLogger({ line in
            if line == "Empty database, setting the encryption key" && !swapped3 {
                swapped3 = true
                let _ = try? files.removeItem(atPath: d3 + "/db_sqlite")
                try! files.copyItem(atPath: stagedWrong + "/db_sqlite", toPath: d3 + "/db_sqlite")
            } else if line.hasPrefix("Encryption setup") {
                sawSetupFailed3.append(line.components(separatedBy: " [")[0])
            }
        }, sync: {})
        let opened3 = p1Open(d3, parameters: targetCreds, owner: true, readOnly: false)
        setPostboxLogger({ _ in }, sync: {})
        let ok3 = opened3 != nil
        opened3?.internalClose()
        results.append([ok3, swapped3, sawSetupFailed3] as [Any])
    }
    return results
}

private func p1OpenTryStepFailures(_ root: String) -> [Any] {
    var results: [Any] = []
    p1StorageQueue.sync {
        // 1. tryStep non-transient failure (SQLITE_CORRUPT -> lines 866-867, 869-870)
        let d1 = root + "/trystep-corrupt"
        try! FileManager.default.createDirectory(atPath: d1, withIntermediateDirectories: true)
        let p1 = d1 + "/db_sqlite"
        p1SeedPlain(p1, wal: false)
        var corrupted = false
        var sawTryStepCorrupt: [String] = []
        setPostboxLogger({ line in
            if line == "probeEncryption prepare done" && !corrupted {
                corrupted = true
                var data = try! Data(contentsOf: URL(fileURLWithPath: p1))
                data[24] = data[24] &+ 1
                data[27] = data[27] &+ 1
                data[100] = 0x00
                try! data.write(to: URL(fileURLWithPath: p1))
            }
            if line.hasPrefix("probeEncryption: tryStep result") || line.hasPrefix("probeEncryption: database locked") {
                sawTryStepCorrupt.append(line.components(separatedBy: " [")[0])
            }
        }, sync: {})
        let opened1 = p1Open(d1, parameters: nil, owner: false, readOnly: true)
        setPostboxLogger({ _ in }, sync: {})
        results.append([opened1 != nil, corrupted, sawTryStepCorrupt] as [Any])

        // 2. tryStep transient failure (SQLITE_BUSY -> lines 866-868)
        let d2 = root + "/trystep-busy"
        try! FileManager.default.createDirectory(atPath: d2, withIntermediateDirectories: true)
        let p2 = d2 + "/db_sqlite"
        p1SeedPlain(p2, wal: false)
        var blocker2: Database?
        var sawTryStepBusy: [String] = []
        setPostboxLogger({ line in
            if line == "probeEncryption prepare done" && blocker2 == nil {
                let db = Database(p2, readOnly: false)!
                precondition(db.execute("BEGIN EXCLUSIVE"))
                blocker2 = db
            }
            if line.hasPrefix("probeEncryption: tryStep result") || line.hasPrefix("probeEncryption: database locked") {
                sawTryStepBusy.append(line.components(separatedBy: " [")[0])
            }
        }, sync: {})
        let opened2 = p1Open(d2, parameters: nil, owner: false, readOnly: true)
        setPostboxLogger({ _ in }, sync: {})
        if let b = blocker2 {
            _ = SqliteValueBox.closeConnection(b)
        }
        results.append([opened2 != nil, blocker2 != nil, sawTryStepBusy] as [Any])
    }
    return results
}

private func p1AutoExtEdge(_ root: String) -> [Any] {
    var results: [Any] = []
    p1StorageQueue.sync {
        let d1 = root + "/nil-pagesize"
        try! FileManager.default.createDirectory(atPath: d1, withIntermediateDirectories: true)
        p1SeedPlain(d1 + "/db_sqlite", wal: true)
        let dbSize: Int = p1WithNoopPragmaVfs(
            suffix: "/nil-pagesize/db_sqlite",
            pragmaLeft: "page_size",
            pragmaRight: nil
        ) {
            let store = p1Open(d1, parameters: nil, owner: true)!
            defer { store.internalClose() }
            return store.getDatabaseSize()
        }
        results.append(dbSize)

        let d2 = root + "/close-fail-reencrypt"
        try! FileManager.default.createDirectory(atPath: d2, withIntermediateDirectories: true)
        p1SeedPlain(d2 + "/db_sqlite", wal: true)
        var closeSkipMessage: String?
        let creds = p1Credentials(55)
        let reopenedOk: Bool = p1WithAutoExtension(mode: "leak-stmt-on-open", suffix: "/close-fail-reencrypt/db_sqlite") {
            setPostboxLogger({ line in
                if line == "Reencryption skipped: the connection could not be closed" {
                    closeSkipMessage = line
                    if let stmt = p1HookState.leakedStmt {
                        sqlite3_finalize(stmt)
                        p1HookState.leakedStmt = nil
                    }
                }
            }, sync: {})
            defer { setPostboxLogger({ _ in }, sync: {}) }
            let store = p1Open(d2, parameters: creds, owner: true)
            let ok = store != nil
            store?.internalClose()
            return ok
        }
        results.append(contentsOf: [reopenedOk, closeSkipMessage as Any])
    }
    return results
}

private func p1SlowProbeWarning(_ root: String) -> [Any] {
    var slowWarnings: [String] = []
    var openedOk = false
    p1StorageQueue.sync {
        let d = root + "/slow-probe"
        try! FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        p1SeedPlain(d + "/db_sqlite", wal: true)
        let sem = DispatchSemaphore(value: 0)
        openedOk = p1WithAutoExtension(mode: "slow-probe", suffix: "/slow-probe/db_sqlite") {
            p1HookState.slowSemaphore = sem
            setPostboxLogger({ line in
                if line.hasPrefix("probeEncryption: still waiting") {
                    slowWarnings.append(line.components(separatedBy: " [")[0])
                    sem.signal()
                }
            }, sync: {})
            defer { setPostboxLogger({ _ in }, sync: {}) }
            let store = p1Open(d, parameters: nil, owner: true)
            let ok = store != nil
            store?.internalClose()
            return ok
        }
    }
    return [openedOk, slowWarnings]
}

private func p1ReencryptProbes(_ root: String) -> [Any] {
    let files = FileManager.default
    var results: [Any] = []
    let creds = p1Credentials(61)
    let goodHex = SqliteValueBox.cipherHexKey(key: creds.key, salt: creds.salt)

    // 1. OwnerLock flock EOPNOTSUPP via FIFO (lines 60-62)
    let fifoBase = root + "/fifo-lock"
    try! files.createDirectory(atPath: fifoBase, withIntermediateDirectories: true)
    let fifoDb = fifoBase + "/db_sqlite"
    precondition(mkfifo(fifoDb + "-lock", S_IRUSR | S_IWUSR) == 0)
    var sawFlockErr = false
    setPostboxLogger({ line in
        if line.contains("the owner lock for") && line.contains("failed (errno") {
            sawFlockErr = true
        }
    }, sync: {})
    let ownerLock = SqliteValueBoxOwnerLock.acquire(databasePath: fifoDb, timeout: 1.0)
    setPostboxLogger({ _ in }, sync: {})
    ownerLock?.release()
    results.append(ownerLock != nil && sawFlockErr)

    // 2. Invalid hexKey (!setUp) in openCipherConnection (177-179), probeMainFileCode (541-545),
    //    probePageOneCode (648-652), probeWalAwareCode (692-696)
    let encDir = root + "/enc-probe"
    p1StorageQueue.sync {
        p1SeedEncrypted(encDir, parameters: creds, wal: false)
    }
    let encPath = encDir + "/db_sqlite"
    let badHex = "\"bad"
    let openFailCode: Int32
    switch SqliteValueBox.openCipherConnection(path: encPath, readOnly: true, hexKey: badHex) {
    case let .success(db):
        _ = SqliteValueBox.closeConnection(db)
        openFailCode = SQLITE_OK
    case let .failure(err):
        openFailCode = err.code
    }
    let mainBadCode = SqliteValueBox.probeMainFileCode(databasePath: encPath, hexKey: badHex)
    let pageOneBadCode = SqliteValueBox.probePageOneCode(databasePath: encPath, hexKey: badHex)
    let walBadCode = SqliteValueBox.probeWalAwareCode(databasePath: encPath, hexKey: badHex)
    results.append([openFailCode, mainBadCode, pageOneBadCode, walBadCode])

    // 3. probePageOneCode non-HMAC integrity failure (lines 637-639): default HMAC disabled
    let hmacOffCode: Int32 = {
        let ctl = Database(":memory:", readOnly: false)!
        precondition(ctl.execute("PRAGMA cipher_default_use_hmac = OFF"))
        defer {
            _ = ctl.execute("PRAGMA cipher_default_use_hmac = ON")
            _ = SqliteValueBox.closeConnection(ctl)
        }
        return SqliteValueBox.probePageOneCode(databasePath: encPath, hexKey: goodHex)
    }()
    results.append(hmacOffCode)

    // 4. probePageOneCode exhausting 4 attempts (line 660) via /dev/urandom
    let urandomCode = SqliteValueBox.probePageOneCode(databasePath: "/dev/urandom", hexKey: goodHex)
    results.append(urandomCode)

    // 5. probeKeyCode page 1 OK, then file overwritten with non-SQLite bytes -> SQLITE_NOTADB -> SQLITE_CORRUPT (line 735)
    let swapDir = root + "/swap-notadb"
    p1StorageQueue.sync {
        p1SeedEncrypted(swapDir, parameters: creds, wal: false)
    }
    let swapPath = swapDir + "/db_sqlite"
    let keySwapCode: Int32 = p1WithAutoExtension(
        mode: "swap-after-pageone",
        suffix: "/db_sqlite",
        extraPath: swapPath
    ) {
        SqliteValueBox.probeKeyCode(databasePath: swapPath, hexKey: goodHex)
    }
    results.append(keySwapCode)

    // 7. probePageOneCode write failure (line 609) via RLIMIT_FSIZE = 0
    let fsizeCode: Int32 = {
        var oldLimit = rlimit()
        precondition(getrlimit(RLIMIT_FSIZE, &oldLimit) == 0)
        let oldSig = signal(SIGXFSZ, SIG_IGN)
        var zeroLimit = rlimit(rlim_cur: 0, rlim_max: oldLimit.rlim_max)
        precondition(setrlimit(RLIMIT_FSIZE, &zeroLimit) == 0)
        defer {
            _ = setrlimit(RLIMIT_FSIZE, &oldLimit)
            _ = signal(SIGXFSZ, oldSig)
        }
        return SqliteValueBox.probePageOneCode(databasePath: encPath, hexKey: goodHex)
    }()
    results.append(fsizeCode)

    // 8. migrateDatabaseEncryption file deleted while waiting for ownerLock (line 803)
    let vanishDir = root + "/vanish"
    try! files.createDirectory(atPath: vanishDir, withIntermediateDirectories: true)
    let vanishDb = vanishDir + "/db_sqlite"
    try! Data([1, 2, 3]).write(to: URL(fileURLWithPath: vanishDb))
    let held = SqliteValueBoxOwnerLock.acquire(databasePath: vanishDb, timeout: 0)!
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
        let _ = try? FileManager.default.removeItem(atPath: vanishDb)
        held.release()
    }
    let migrateRes = SqliteValueBox.migrateDatabaseEncryption(basePath: vanishDir, encryptionParameters: creds)
    let isMissing: Bool
    if case .missing = migrateRes { isMissing = true } else { isMissing = false }
    results.append(isMissing)

    return results
}

private func p1RunReencryptScenario(
    _ root: String,
    name: String,
    mode: String,
    activateAt: SqliteValueBoxReencryptionStep? = nil,
    failAt: SqliteValueBoxReencryptionStep? = nil,
    exportHook: Bool = false
) -> [Any] {
    let files = FileManager.default
    let dir = root + "/reenc-" + name
    try! files.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let dbPath = dir + "/db_sqlite"
    p1SeedPlain(dbPath, wal: false, extraTables: name == "tableint" ? 4 : 0)
    let exportDir = SqliteValueBox.reencryptionDirectoryPath(databasePath: dbPath)
    let exportPath = exportDir + "/db_sqlite"
    let suffix = exportHook ? ("/reenc-" + name + "/db_sqlite-reencrypt/db_sqlite") : ("/reenc-" + name + "/db_sqlite")
    let target = p1Credentials(71)

    let outcome: SqliteValueBoxReencryptionOutcome = p1WithAutoExtension(
        mode: mode,
        suffix: suffix,
        extraPath: exportHook ? exportPath : ""
    ) {
        SqliteValueBox.setReencryptionStepObserver(databasePath: dbPath) { step in
            if step == activateAt {
                p1HookState.active = true
            }
            if step == failAt {
                return false
            }
            return true
        }
        defer { SqliteValueBox.setReencryptionStepObserver(databasePath: dbPath, nil) }
        return SqliteValueBox.reencryptDatabaseFile(databasePath: dbPath, sourceHexKey: nil, target: target)
    }

    if p1HookState.immutableSet {
        _ = chflags(exportPath + "-wal", 0)
        let _ = try? files.removeItem(atPath: exportDir)
    }
    switch outcome {
    case .reencrypted:
        return ["reencrypted", ""]
    case let .failed(step, reason):
        return [step?.rawValue ?? "", reason]
    }
}

private var p1BaseVfs: UnsafeMutablePointer<sqlite3_vfs>? = nil
private var p1WrappedVfs = sqlite3_vfs()
private var p1WrappedIoMethods = sqlite3_io_methods()
private var p1OrigFileControl: (@convention(c) (UnsafeMutablePointer<sqlite3_file>?, Int32, UnsafeMutableRawPointer?) -> Int32)? = nil
private let p1VfsName: UnsafePointer<CChar> = {
    let s = strdup("p1pragma")!
    return UnsafePointer(s)
}()

private var p1VfsSuffix: String = ""
private var p1VfsPragmaLeft: String = ""
private var p1VfsPragmaRight: String? = nil

private func p1WithNoopPragmaVfs<T>(suffix: String, pragmaLeft: String, pragmaRight: String?, _ body: () -> T) -> T {
    guard let base = sqlite3_vfs_find(nil) else { fatalError("missing default vfs") }
    p1VfsSuffix = suffix
    p1VfsPragmaLeft = pragmaLeft
    p1VfsPragmaRight = pragmaRight
    p1BaseVfs = base
    p1WrappedVfs = base.pointee
    p1WrappedVfs.zName = p1VfsName
    p1WrappedVfs.pNext = nil
    p1WrappedVfs.xOpen = { _, zName, pFile, flags, pOutFlags in
        guard let base = p1BaseVfs, let origOpen = base.pointee.xOpen else { return SQLITE_ERROR }
        let rc = origOpen(base, zName, pFile, flags, pOutFlags)
        if rc == SQLITE_OK, let pFile = pFile, let origMethods = pFile.pointee.pMethods {
            if let name = zName, String(cString: name).hasSuffix(p1VfsSuffix) {
                p1WrappedIoMethods = origMethods.pointee
                p1OrigFileControl = origMethods.pointee.xFileControl
                p1WrappedIoMethods.xFileControl = { file, op, pArg in
                    if op == SQLITE_FCNTL_PRAGMA, let pArg = pArg {
                        let arr = pArg.assumingMemoryBound(to: UnsafeMutablePointer<CChar>?.self)
                        let left = arr[1].map { String(cString: $0).lowercased() } ?? ""
                        let right = arr[2].map { String(cString: $0).lowercased() }
                        if left == p1VfsPragmaLeft && (p1VfsPragmaRight == nil || right == p1VfsPragmaRight) {
                            arr[0] = nil
                            return SQLITE_OK
                        }
                    }
                    return p1OrigFileControl?(file, op, pArg) ?? SQLITE_NOTFOUND
                }
                pFile.pointee.pMethods = withUnsafePointer(to: &p1WrappedIoMethods) { $0 }
            }
        }
        return rc
    }
    precondition(sqlite3_vfs_register(&p1WrappedVfs, 1) == SQLITE_OK)
    defer {
        _ = sqlite3_vfs_unregister(&p1WrappedVfs)
        p1BaseVfs = nil
        p1VfsSuffix = ""
        p1VfsPragmaLeft = ""
        p1VfsPragmaRight = nil
    }
    return body()
}

private func p1ReencryptFailures(_ root: String) -> [Any] {
    var out: [Any] = [
        p1RunReencryptScenario(root, name: "fullfsync", mode: "deny-fullfsync"),
        p1RunReencryptScenario(root, name: "memjournal", mode: "deny-memory-journal"),
        p1RunReencryptScenario(root, name: "excllock", mode: "deny-exclusive-lock"),
        p1RunReencryptScenario(root, name: "schemaprep", mode: "deny-schema-after-exclusive", activateAt: .exclusive),
        p1RunReencryptScenario(root, name: "tableint", mode: "interrupt-table-rows", activateAt: .exclusive),
        p1RunReencryptScenario(root, name: "tablecount", mode: "deny-table-count-after-exclusive", activateAt: .exclusive),
        p1RunReencryptScenario(root, name: "keepwal", mode: "export-keep-wal", exportHook: true),
        p1RunReencryptScenario(root, name: "syncfail", mode: "export-unlink", exportHook: true),
        p1RunReencryptScenario(root, name: "syncdevnull", mode: "export-devnull", failAt: .verified, exportHook: true)
    ]
    let doneDir = root + "/reenc-donepragma"
    try! FileManager.default.createDirectory(atPath: doneDir, withIntermediateDirectories: true)
    let donePath = doneDir + "/db_sqlite"
    p1SeedPlain(donePath, wal: false)
    let doneOutcome: SqliteValueBoxReencryptionOutcome = p1WithNoopPragmaVfs(
        suffix: "/reenc-donepragma/db_sqlite",
        pragmaLeft: "journal_mode",
        pragmaRight: "memory"
    ) {
        SqliteValueBox.reencryptDatabaseFile(databasePath: donePath, sourceHexKey: nil, target: p1Credentials(71))
    }
    switch doneOutcome {
    case .reencrypted:
        out.append(["reencrypted", ""])
    case let .failed(step, reason):
        out.append([step?.rawValue ?? "", reason])
    }
    return out
}

func phase1StorageProbe(_ op: [Any]) -> [Any] {
    let scenario = op[1] as! String
    let files = FileManager.default
    let root = directory + "/p1storage-" + scenario + "-" + UUID().uuidString
    try! files.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { let _ = try? files.removeItem(atPath: root) }
    switch scenario {
    case "mapped-file":
        return p1MappedFile(root)
    case "coding-empty-raw":
        return p1CodingEmptyRaw()
    case "non-utf8-errors":
        return p1NonUtf8Errors()
    case "blob-rw":
        return p1BlobReadWrite(root)
    case "open-probe-unavailable":
        return p1OpenProbeUnavailable(root)
    case "open-fresh-recovery":
        return p1OpenFreshRecovery(root)
    case "open-trystep-failures":
        return p1OpenTryStepFailures(root)
    case "auto-ext-edge":
        return p1AutoExtEdge(root)
    case "slow-probe-warning":
        return p1SlowProbeWarning(root)
    case "reencrypt-probes":
        return p1ReencryptProbes(root)
    case "reencrypt-failures":
        return p1ReencryptFailures(root)
    default:
        fatalError("unknown phase1StorageProbe: \(op)")
    }
}

func phase1StorageGuard(_ name: String, _ box: Postbox, _ directory: String) {
    let files = FileManager.default
    let root = directory + "/p1storage-guard-" + name
    try! files.createDirectory(atPath: root, withIntermediateDirectories: true)
    p1StorageQueue.sync {
        switch name {
        case "p1storage_open_failure_wipe":
            let dbPath = root + "/db_sqlite"
            try! files.createDirectory(atPath: dbPath, withIntermediateDirectories: false)
            try! Data("2".utf8).write(to: URL(fileURLWithPath: dbPath + "-open-failures"))
            _ = p1Open(root, parameters: nil, owner: true)
        case "p1storage_test_db_wal_fail":
            try! files.createDirectory(atPath: root + "/db_sqlite", withIntermediateDirectories: false)
            p1WithAutoExtension(mode: "deny-test-wal", suffix: "/test_db") {
                _ = p1Open(root, parameters: nil, owner: true)
            }
        case "p1storage_test_db_version_fail":
            try! files.createDirectory(atPath: root + "/db_sqlite", withIntermediateDirectories: false)
            p1WithAutoExtension(mode: "deny-test-version", suffix: "/test_db") {
                _ = p1Open(root, parameters: nil, owner: true)
            }
        case "p1storage_commit_non_utf8_error":
            p1WithAutoExtension(mode: "bad-utf8-vtab", suffix: "/db_sqlite") {
                let store = p1Open(root, parameters: nil, owner: true)!
                guard let handle = p1HookState.dbHandle else { fatalError("missing db handle") }
                precondition(sqlite3_exec(handle, "CREATE VIRTUAL TABLE vt USING p1badutf8", nil, nil, nil) == SQLITE_OK)
                store.begin()
                precondition(sqlite3_exec(handle, "INSERT INTO vt VALUES (1)", nil, nil, nil) == SQLITE_OK)
                p1HookState.active = true
                store.commit()
            }
        default:
            fatalError("unknown phase1StorageGuard: \(name)")
        }
    }
}
