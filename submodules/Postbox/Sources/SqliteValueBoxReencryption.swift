import Foundation
import sqlcipher

enum SqliteValueBoxReencryptionStep: String, CaseIterable {
    case sourceOpened
    case checkpointed
    case exclusive
    case exportPrepared
    case exported
    case verified
    case sourceSidecarsRemoved
    case renamed
    case sourceClosed
    case cleanedUp
}

enum SqliteValueBoxReencryptionOutcome: Equatable {
    case reencrypted
    case failed(step: SqliteValueBoxReencryptionStep?, reason: String)
}

enum SqliteValueBoxStandaloneProbe: Equatable {
    case readable
    case unreadable
    case unavailable(Int32)
}

private let reencryptionObserversLock = NSLock()
private var reencryptionObservers: [String: (SqliteValueBoxReencryptionStep) -> Bool] = [:]
private var reencryptionFreeSpaceProviders: [String: () -> Int64?] = [:]

final class SqliteValueBoxOwnerLock {
    private var fd: Int32

    private init(fd: Int32) {
        self.fd = fd
    }

    static func lockPath(databasePath: String) -> String {
        return databasePath + "-lock"
    }

    static func acquire(databasePath: String, timeout: Double) -> SqliteValueBoxOwnerLock? {
        let fd = Darwin.open(self.lockPath(databasePath: databasePath), O_RDWR | O_CREAT, S_IRUSR | S_IWUSR)
        if fd < 0 {
            postboxLog("SqliteValueBox: the owner lock for \(databasePath) could not be opened (errno \(errno)), continuing without it")
            return SqliteValueBoxOwnerLock(fd: -1)
        }
        let start = CFAbsoluteTimeGetCurrent()
        var lastReport = start
        while true {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                if CFAbsoluteTimeGetCurrent() - start > 0.1 {
                    postboxLog("SqliteValueBox: acquired the owner lock for \(databasePath) after \(Int((CFAbsoluteTimeGetCurrent() - start) * 1000.0)) ms")
                }
                return SqliteValueBoxOwnerLock(fd: fd)
            }
            let error = errno
            if error != EWOULDBLOCK && error != EINTR {
                postboxLog("SqliteValueBox: the owner lock for \(databasePath) failed (errno \(error)), continuing without it")
                Darwin.close(fd)
                return SqliteValueBoxOwnerLock(fd: -1)
            }
            let now = CFAbsoluteTimeGetCurrent()
            if now - start >= timeout {
                postboxLog("SqliteValueBox: gave up waiting for the owner lock for \(databasePath) after \(Int(now - start)) s")
                Darwin.close(fd)
                return nil
            }
            if now - lastReport >= 5.0 {
                lastReport = now
                postboxLog("SqliteValueBox: waiting for a reencryption of \(databasePath) to finish (\(Int(now - start)) s)")
            }
            usleep(20 * 1000)
        }
    }

    func release() {
        if self.fd >= 0 {
            flock(self.fd, LOCK_UN)
            Darwin.close(self.fd)
            self.fd = -1
        }
    }

    deinit {
        self.release()
    }
}

extension SqliteValueBox {
    static let ownerLockTimeout: Double = 300.0
    static let reencryptionFreeSpaceMargin: Int64 = 64 * 1024 * 1024
    public static let lowDiskSpaceFailureReason = "lowDiskSpace"

    static func setReencryptionFreeSpaceProvider(databasePath: String, _ provider: (() -> Int64?)?) {
        reencryptionObserversLock.lock()
        reencryptionFreeSpaceProviders[databasePath] = provider
        reencryptionObserversLock.unlock()
    }

    private static func availableSpace(databasePath: String) -> Int64? {
        reencryptionObserversLock.lock()
        let provider = reencryptionFreeSpaceProviders[databasePath]
        reencryptionObserversLock.unlock()
        if let provider = provider {
            return provider()
        }
        var stats = statfs()
        if statfs((databasePath as NSString).deletingLastPathComponent, &stats) != 0 {
            return nil
        }
        return Int64(stats.f_bavail) * Int64(stats.f_bsize)
    }

    static func reencryptionSpaceShortfall(databasePath: String) -> (required: Int64, available: Int64)? {
        let required = (self.fileLength(databasePath) ?? 0) + (self.fileLength(databasePath + "-wal") ?? 0) + self.reencryptionFreeSpaceMargin
        guard let available = self.availableSpace(databasePath: databasePath) else {
            return nil
        }
        if available < required {
            return (required, available)
        }
        return nil
    }

    static func setReencryptionStepObserver(databasePath: String, _ observer: ((SqliteValueBoxReencryptionStep) -> Bool)?) {
        reencryptionObserversLock.lock()
        reencryptionObservers[databasePath] = observer
        reencryptionObserversLock.unlock()
    }

    static func hasMoved(_ database: Database) -> Bool {
        var moved: Int32 = 0
        let result = sqlite3_file_control(database.handle, "main", SQLITE_FCNTL_HAS_MOVED, &moved)
        return result == SQLITE_OK && moved != 0
    }

    static func cipherHexKey(key: ValueBoxEncryptionParameters.Key, salt: ValueBoxEncryptionParameters.Salt) -> String {
        precondition(key.data.count == 32)
        precondition(salt.data.count == 16)
        return (key.data + salt.data).map { String(format: "%02x", $0) }.joined()
    }

    static func isEmptyDatabaseFile(databasePath: String) -> Bool {
        guard let length = self.fileLength(databasePath), length == 0 else {
            return false
        }
        if let walLength = self.fileLength(databasePath + "-wal"), walLength > 0 {
            return false
        }
        return true
    }

    static func reencryptionDirectoryPath(databasePath: String) -> String {
        return databasePath + "-reencrypt"
    }

    static func removeStaleReencryptionDirectory(databasePath: String) {
        let directory = self.reencryptionDirectoryPath(databasePath: databasePath)
        if FileManager.default.fileExists(atPath: directory) {
            postboxLog("SqliteValueBox: removing an interrupted reencryption at \(directory)")
            let _ = try? FileManager.default.removeItem(atPath: directory)
        }
    }

    static func openCipherConnection(path: String, readOnly: Bool, hexKey: String?) -> Result<Database, Database.OpenError> {
        switch Database.open(path, readOnly: readOnly) {
        case let .success(database):
            sqlite3_busy_timeout(database.handle, 5 * 1000)
            var setUp = database.execute("PRAGMA cipher_plaintext_header_size=32")
            setUp = setUp && database.execute("PRAGMA cipher_default_plaintext_header_size=32")
            if let hexKey = hexKey {
                setUp = setUp && database.execute("PRAGMA key=\"x'\(hexKey)'\"")
            }
            if !setUp {
                let code = sqlite3_extended_errcode(database.handle)
                let _ = self.closeConnection(database)
                return .failure(Database.OpenError(code: code == SQLITE_OK ? SQLITE_ERROR : code, systemErrno: 0))
            }
            return .success(database)
        case let .failure(error):
            return .failure(error)
        }
    }

    static func closeConnection(_ database: Database) -> Bool {
        guard let handle = database.handle else {
            return true
        }
        let result = sqlite3_close(handle)
        if result == SQLITE_OK {
            database.handle = nil
            return true
        }
        postboxLog("SqliteValueBox: closing a connection failed with \(result)")
        return false
    }

    static func probeSchemaCode(_ database: Database) -> Int32 {
        var code: Int32 = SQLITE_ERROR
        for attempt in 0 ..< 2 {
            var statement: OpaquePointer? = nil
            code = sqlite3_prepare_v2(database.handle, "SELECT * FROM sqlite_master LIMIT 1", -1, &statement, nil)
            if code == SQLITE_OK, let statement = statement {
                code = sqlite3_step(statement)
                sqlite3_finalize(statement)
                if code == SQLITE_ROW || code == SQLITE_DONE {
                    return SQLITE_OK
                }
            } else if let statement = statement {
                sqlite3_finalize(statement)
            }
            if attempt == 0 && isLockContentionSqliteResultCode(code) {
                continue
            }
            return code
        }
        return code
    }

    static func probeSchema(_ database: Database) -> SqliteValueBoxStandaloneProbe {
        let code = self.probeSchemaCode(database)
        if code == SQLITE_OK {
            return .readable
        }
        if isTransientSqliteResultCode(code) {
            return .unavailable(code)
        }
        return .unreadable
    }

    public static func isKeyMismatchCode(_ code: Int32) -> Bool {
        return code & 0xff == SQLITE_NOTADB
    }

    public static func isTransientResultCode(_ code: Int32) -> Bool {
        return isTransientSqliteResultCode(code)
    }

    private static func firstRow(_ database: Database, _ sql: String) -> [String]? {
        var statement: OpaquePointer? = nil
        guard sqlite3_prepare_v2(database.handle, sql, -1, &statement, nil) == SQLITE_OK, let statement = statement else {
            if let statement = statement {
                sqlite3_finalize(statement)
            }
            return nil
        }
        defer {
            sqlite3_finalize(statement)
        }
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE {
            return []
        }
        guard code == SQLITE_ROW else {
            return nil
        }
        var values: [String] = []
        for index in 0 ..< sqlite3_column_count(statement) {
            if let text = sqlite3_column_text(statement, index) {
                values.append(String(cString: text))
            } else {
                values.append("")
            }
        }
        return values
    }

    static func fileLength(_ path: String) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
            return nil
        }
        return (attributes[.size] as? NSNumber)?.int64Value
    }

    private static func synchronize(path: String) -> Bool {
        let fd = Darwin.open(path, O_RDONLY)
        if fd < 0 {
            return false
        }
        defer {
            Darwin.close(fd)
        }
        if fcntl(fd, F_FULLFSYNC) == 0 {
            return true
        }
        return fsync(fd) == 0
    }

    private static func isColdJournal(path: String) -> Bool {
        let fd = Darwin.open(path, O_RDONLY)
        if fd < 0 {
            return false
        }
        defer {
            Darwin.close(fd)
        }
        var first: UInt8 = 0
        let count = Darwin.read(fd, &first, 1)
        return count == 0 || (count == 1 && first == 0)
    }

    private static func observeReencryption(databasePath: String, _ step: SqliteValueBoxReencryptionStep) -> Bool {
        reencryptionObserversLock.lock()
        let observer = reencryptionObservers[databasePath]
        reencryptionObserversLock.unlock()
        if let observer = observer {
            return observer(step)
        }
        return true
    }

    private static func tableRowCounts(_ database: Database) -> [String: String]? {
        var statement: OpaquePointer? = nil
        guard sqlite3_prepare_v2(database.handle, "SELECT name FROM sqlite_master WHERE type='table' AND rootpage>0", -1, &statement, nil) == SQLITE_OK, let statement = statement else {
            if let statement = statement {
                sqlite3_finalize(statement)
            }
            return nil
        }
        var names: [String] = []
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            if let text = sqlite3_column_text(statement, 0) {
                names.append(String(cString: text))
            }
            code = sqlite3_step(statement)
        }
        sqlite3_finalize(statement)
        guard code == SQLITE_DONE else {
            return nil
        }
        var counts: [String: String] = [:]
        for name in names {
            let quoted = "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            guard let count = self.firstRow(database, "SELECT count(*) FROM \(quoted)")?.first else {
                return nil
            }
            counts[name] = count
        }
        return counts
    }

    static func reencryptDatabaseFile(databasePath: String, sourceHexKey: String?, target: ValueBoxEncryptionParameters) -> SqliteValueBoxReencryptionOutcome {
        let basePath = (databasePath as NSString).deletingLastPathComponent
        let exportDirectory = self.reencryptionDirectoryPath(databasePath: databasePath)
        let exportPath = exportDirectory + "/" + (databasePath as NSString).lastPathComponent
        let targetHexKey = self.cipherHexKey(key: target.key, salt: target.salt)

        let _ = try? FileManager.default.removeItem(atPath: exportDirectory)

        if let shortfall = self.reencryptionSpaceShortfall(databasePath: databasePath) {
            postboxLog("SqliteValueBox: reencryption of \(databasePath) needs \(shortfall.required) bytes free, \(shortfall.available) available; the database keeps its previous encryption")
            return .failed(step: nil, reason: self.lowDiskSpaceFailureReason)
        }

        let source: Database
        switch self.openCipherConnection(path: databasePath, readOnly: false, hexKey: sourceHexKey) {
        case let .success(database):
            source = database
        case let .failure(error):
            postboxLog("SqliteValueBox: reencryption could not open the database: sqlite \(error.code), errno \(error.systemErrno)")
            return .failed(step: nil, reason: "open")
        }

        var sourceIsOpen = true
        var sourceLeftWal = false
        func fail(_ step: SqliteValueBoxReencryptionStep, _ reason: String) -> SqliteValueBoxReencryptionOutcome {
            if sourceIsOpen {
                if sourceLeftWal {
                    let _ = source.execute("PRAGMA locking_mode=NORMAL")
                    let _ = self.firstRow(source, "PRAGMA journal_mode=WAL")
                }
                let _ = self.closeConnection(source)
            }
            let _ = try? FileManager.default.removeItem(atPath: exportDirectory)
            postboxLog("SqliteValueBox: reencryption stopped at \(step.rawValue): \(reason); the database keeps its previous encryption")
            return .failed(step: step, reason: reason)
        }

        guard self.probeSchema(source) == .readable else {
            return fail(.sourceOpened, "the database does not open with the source key")
        }
        guard source.execute("PRAGMA fullfsync=1"), source.execute("PRAGMA checkpoint_fullfsync=1") else {
            return fail(.sourceOpened, "full synchronization is unavailable")
        }
        sqlite3_busy_timeout(source.handle, 0)
        if !self.observeReencryption(databasePath: databasePath, .sourceOpened) {
            return fail(.sourceOpened, "injected")
        }

        guard let checkpoint = self.firstRow(source, "PRAGMA wal_checkpoint(TRUNCATE)"), checkpoint.first == "0" else {
            return fail(.checkpointed, "the WAL could not be checkpointed")
        }
        if !self.observeReencryption(databasePath: databasePath, .checkpointed) {
            return fail(.checkpointed, "injected")
        }

        let initialJournalMode = self.firstRow(source, "PRAGMA journal_mode")?.first?.lowercased()
        guard let journalMode = self.firstRow(source, "PRAGMA journal_mode=DELETE"), journalMode.first?.lowercased() == "delete" else {
            return fail(.exclusive, "another connection has the database open")
        }
        sourceLeftWal = initialJournalMode == "wal"
        guard let memoryJournalMode = self.firstRow(source, "PRAGMA journal_mode=MEMORY"), memoryJournalMode.first?.lowercased() == "memory" else {
            return fail(.exclusive, "the journal could not be kept in memory")
        }
        guard let lockingMode = self.firstRow(source, "PRAGMA locking_mode=EXCLUSIVE"), lockingMode.first?.lowercased() == "exclusive" else {
            return fail(.exclusive, "exclusive locking mode is unavailable")
        }
        guard source.execute("BEGIN EXCLUSIVE"), source.execute("COMMIT") else {
            return fail(.exclusive, "the database could not be locked")
        }
        sqlite3_busy_timeout(source.handle, 5 * 1000)
        if !self.observeReencryption(databasePath: databasePath, .exclusive) {
            return fail(.exclusive, "injected")
        }

        guard let userVersion = self.firstRow(source, "PRAGMA user_version")?.first, let sourceSchemaCount = self.firstRow(source, "SELECT count(*) FROM sqlite_master")?.first, let sourceRowCounts = self.tableRowCounts(source) else {
            return fail(.exportPrepared, "the source schema could not be read")
        }
        do {
            try FileManager.default.createDirectory(atPath: exportDirectory, withIntermediateDirectories: true, attributes: nil)
        } catch {
            return fail(.exportPrepared, "the export directory could not be created")
        }
        if !self.observeReencryption(databasePath: databasePath, .exportPrepared) {
            return fail(.exportPrepared, "injected")
        }

        let quotedExportPath = exportPath.replacingOccurrences(of: "'", with: "''")
        guard source.execute("ATTACH DATABASE '\(quotedExportPath)' AS reencrypted KEY \"x'\(targetHexKey)'\"") else {
            return fail(.exported, "the export could not be attached")
        }
        let exported = source.execute("SELECT sqlcipher_export('reencrypted')") && source.execute("PRAGMA reencrypted.user_version=\(userVersion)")
        let detached = source.execute("DETACH DATABASE reencrypted")
        guard exported, detached else {
            return fail(.exported, "the export failed")
        }
        if !self.observeReencryption(databasePath: databasePath, .exported) {
            return fail(.exported, "injected")
        }

        switch self.openCipherConnection(path: exportPath, readOnly: false, hexKey: targetHexKey) {
        case let .success(export):
            var verified = self.probeSchema(export) == .readable
            verified = verified && export.execute("PRAGMA fullfsync=1") && export.execute("PRAGMA checkpoint_fullfsync=1")
            verified = verified && self.firstRow(export, "PRAGMA user_version")?.first == userVersion
            verified = verified && self.firstRow(export, "SELECT count(*) FROM sqlite_master")?.first == sourceSchemaCount
            verified = verified && self.tableRowCounts(export) == sourceRowCounts
            verified = verified && self.firstRow(export, "PRAGMA journal_mode=WAL")?.first?.lowercased() == "wal"
            verified = verified && self.firstRow(export, "PRAGMA wal_checkpoint(TRUNCATE)")?.first == "0"
            let closed = self.closeConnection(export)
            guard verified, closed else {
                return fail(.verified, "the export does not open with the new key")
            }
        case .failure:
            return fail(.verified, "the export could not be opened")
        }
        if let walLength = self.fileLength(exportPath + "-wal"), walLength > 0 {
            return fail(.verified, "the export kept a WAL")
        }
        guard self.synchronize(path: exportPath) else {
            return fail(.verified, "the export could not be synchronized")
        }
        if !self.observeReencryption(databasePath: databasePath, .verified) {
            return fail(.verified, "injected")
        }

        if FileManager.default.fileExists(atPath: databasePath + "-journal") && !self.isColdJournal(path: databasePath + "-journal") {
            return fail(.sourceSidecarsRemoved, "the database has a rollback journal")
        }
        if let walLength = self.fileLength(databasePath + "-wal"), walLength > 0 {
            return fail(.sourceSidecarsRemoved, "the database has a non-empty WAL")
        }
        for suffix in ["-journal", "-wal", "-shm"] {
            if FileManager.default.fileExists(atPath: databasePath + suffix) {
                do {
                    try FileManager.default.removeItem(atPath: databasePath + suffix)
                } catch {
                    return fail(.sourceSidecarsRemoved, "\(suffix) could not be removed")
                }
            }
        }
        if !self.observeReencryption(databasePath: databasePath, .sourceSidecarsRemoved) {
            return fail(.sourceSidecarsRemoved, "injected")
        }

        if Darwin.rename(exportPath, databasePath) != 0 {
            return fail(.renamed, "rename failed with errno \(errno)")
        }
        let _ = self.synchronize(path: basePath)
        postboxLog("SqliteValueBox: reencrypted \(databasePath) to the current key")
        let _ = self.observeReencryption(databasePath: databasePath, .renamed)

        sourceIsOpen = false
        let _ = self.closeConnection(source)
        let _ = self.observeReencryption(databasePath: databasePath, .sourceClosed)

        let _ = try? FileManager.default.removeItem(atPath: exportDirectory)
        let _ = self.observeReencryption(databasePath: databasePath, .cleanedUp)

        return .reencrypted
    }

    public static func probeDatabaseKeyState(basePath: String, encryptionParameters: ValueBoxEncryptionParameters) -> ValueBoxDatabaseKeyState {
        return self.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: encryptionParameters).state
    }

    static func probeMainFileCode(databasePath: String, hexKey: String?) -> Int32 {
        guard let encodedPath = databasePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return SQLITE_CANTOPEN
        }
        let uri = "file:" + encodedPath + "?immutable=1"
        var lastCode: Int32 = SQLITE_ERROR
        for attempt in 0 ..< 3 {
            if attempt != 0 {
                usleep(50 * 1000)
            }
            var handle: OpaquePointer? = nil
            var code = sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
            if code == SQLITE_OK {
                var setUp = sqlite3_exec(handle, "PRAGMA cipher_plaintext_header_size=32", nil, nil, nil) == SQLITE_OK
                setUp = setUp && sqlite3_exec(handle, "PRAGMA cipher_default_plaintext_header_size=32", nil, nil, nil) == SQLITE_OK
                if let hexKey = hexKey {
                    setUp = setUp && sqlite3_exec(handle, "PRAGMA key=\"x'\(hexKey)'\"", nil, nil, nil) == SQLITE_OK
                }
                if setUp {
                    var statement: OpaquePointer? = nil
                    code = sqlite3_prepare_v2(handle, "SELECT * FROM sqlite_master LIMIT 1", -1, &statement, nil)
                    if code == SQLITE_OK, let statement = statement {
                        code = sqlite3_step(statement)
                        if code == SQLITE_ROW || code == SQLITE_DONE {
                            code = SQLITE_OK
                        }
                    }
                    if let statement = statement {
                        sqlite3_finalize(statement)
                    }
                } else {
                    code = sqlite3_errcode(handle)
                    if code == SQLITE_OK {
                        code = SQLITE_ERROR
                    }
                }
            }
            sqlite3_close(handle)
            if code == SQLITE_OK {
                return SQLITE_OK
            }
            lastCode = code
            if !isTransientSqliteResultCode(code) && code & 0xff != SQLITE_CORRUPT {
                return code
            }
        }
        return lastCode
    }

    private static func readPageOneBytes(databasePath: String) -> Data? {
        let fd = Darwin.open(databasePath, O_RDONLY)
        if fd < 0 {
            return nil
        }
        defer {
            Darwin.close(fd)
        }
        var bytes = Data(count: 4096)
        let count = bytes.withUnsafeMutableBytes { buffer -> Int in
            return Darwin.pread(fd, buffer.baseAddress, 4096, 0)
        }
        if count < 0 {
            return nil
        }
        return bytes.prefix(count)
    }

    private static func isPostboxPageOne(_ bytes: Data) -> Bool {
        guard bytes.count == 4096, bytes.prefix(16) == Data("SQLite format 3\0".utf8) else {
            return false
        }
        return Int(bytes[bytes.startIndex + 16]) << 8 | Int(bytes[bytes.startIndex + 17]) == 4096
    }

    static func probePageOneCode(databasePath: String, hexKey: String) -> Int32 {
        var failedBytes: Data?
        for _ in 0 ..< 4 {
            guard let page = self.readPageOneBytes(databasePath: databasePath) else {
                return SQLITE_CANTOPEN
            }
            if let failedBytes = failedBytes, failedBytes == page {
                return SQLITE_NOTADB
            }
            if !self.isPostboxPageOne(page) {
                if page.count >= 18 && page.prefix(16) == Data("SQLite format 3\0".utf8) && Int(page[page.startIndex + 16]) << 8 | Int(page[page.startIndex + 17]) != 4096 {
                    return SQLITE_CORRUPT
                }
                failedBytes = page
                continue
            }
            let directory = NSTemporaryDirectory() + "postbox-key-probe-" + UUID().uuidString
            defer {
                let _ = try? FileManager.default.removeItem(atPath: directory)
            }
            let copyPath = directory + "/db_sqlite"
            do {
                try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: nil)
                try page.write(to: URL(fileURLWithPath: copyPath))
            } catch {
                return SQLITE_CANTOPEN
            }
            var handle: OpaquePointer? = nil
            var code = sqlite3_open_v2(copyPath, &handle, SQLITE_OPEN_READONLY, nil)
            if code == SQLITE_OK {
                var setUp = sqlite3_exec(handle, "PRAGMA cipher_plaintext_header_size=32", nil, nil, nil) == SQLITE_OK
                setUp = setUp && sqlite3_exec(handle, "PRAGMA cipher_default_plaintext_header_size=32", nil, nil, nil) == SQLITE_OK
                setUp = setUp && sqlite3_exec(handle, "PRAGMA key=\"x'\(hexKey)'\"", nil, nil, nil) == SQLITE_OK
                if setUp {
                    var statement: OpaquePointer? = nil
                    code = sqlite3_prepare_v2(handle, "PRAGMA cipher_integrity_check", -1, &statement, nil)
                    if code == SQLITE_OK, let statement = statement {
                        var failures: [String] = []
                        code = sqlite3_step(statement)
                        while code == SQLITE_ROW {
                            if let text = sqlite3_column_text(statement, 0) {
                                failures.append(String(cString: text))
                            } else {
                                failures.append("")
                            }
                            code = sqlite3_step(statement)
                        }
                        if code == SQLITE_DONE {
                            if failures.isEmpty {
                                code = SQLITE_OK
                            } else if failures == ["HMAC verification failed for page 1"] {
                                code = SQLITE_NOTADB
                            } else {
                                postboxLog("SqliteValueBox: page 1 check reported \(failures)")
                                code = SQLITE_CORRUPT
                            }
                        }
                    } else if code == SQLITE_OK {
                        code = SQLITE_ERROR
                    }
                    if let statement = statement {
                        sqlite3_finalize(statement)
                    }
                } else {
                    code = sqlite3_errcode(handle)
                    if code == SQLITE_OK {
                        code = SQLITE_ERROR
                    }
                }
            }
            sqlite3_close(handle)
            if code & 0xff != SQLITE_NOTADB {
                return code
            }
            failedBytes = page
        }
        return SQLITE_NOTADB
    }

    static func probeWalAwareCode(databasePath: String, hexKey: String?) -> Int32 {
        var handle: OpaquePointer? = nil
        var code = sqlite3_open_v2(databasePath, &handle, SQLITE_OPEN_READONLY, nil)
        if code == SQLITE_OK {
            sqlite3_busy_timeout(handle, 5 * 1000)
            var setUp = sqlite3_exec(handle, "PRAGMA cipher_plaintext_header_size=32", nil, nil, nil) == SQLITE_OK
            setUp = setUp && sqlite3_exec(handle, "PRAGMA cipher_default_plaintext_header_size=32", nil, nil, nil) == SQLITE_OK
            if let hexKey = hexKey {
                setUp = setUp && sqlite3_exec(handle, "PRAGMA key=\"x'\(hexKey)'\"", nil, nil, nil) == SQLITE_OK
            }
            if setUp {
                for attempt in 0 ..< 2 {
                    var statement: OpaquePointer? = nil
                    code = sqlite3_prepare_v2(handle, "SELECT * FROM sqlite_master LIMIT 1", -1, &statement, nil)
                    if code == SQLITE_OK, let statement = statement {
                        code = sqlite3_step(statement)
                        if code == SQLITE_ROW || code == SQLITE_DONE {
                            code = SQLITE_OK
                        }
                    }
                    if let statement = statement {
                        sqlite3_finalize(statement)
                    }
                    if attempt == 0 && isLockContentionSqliteResultCode(code) {
                        continue
                    }
                    break
                }
            } else {
                code = sqlite3_errcode(handle)
                if code == SQLITE_OK {
                    code = SQLITE_ERROR
                }
            }
        }
        sqlite3_close(handle)
        return code
    }

    static func probeKeyCode(databasePath: String, hexKey: String) -> Int32 {
        let pageOne = self.probePageOneCode(databasePath: databasePath, hexKey: hexKey)
        if pageOne & 0xff == SQLITE_NOTADB {
            if let walLength = self.fileLength(databasePath + "-wal"), walLength > 0 {
                let walAware = self.probeWalAwareCode(databasePath: databasePath, hexKey: hexKey)
                if walAware == SQLITE_OK {
                    postboxLog("SqliteValueBox: page 1 of \(databasePath) fails its HMAC but the key reads the database through its WAL")
                    return SQLITE_OK
                }
                if isTransientSqliteResultCode(walAware) {
                    return walAware
                }
            }
            return SQLITE_NOTADB
        }
        if pageOne != SQLITE_OK {
            return pageOne
        }
        let code = self.probeMainFileCode(databasePath: databasePath, hexKey: hexKey)
        if code == SQLITE_OK || isTransientSqliteResultCode(code) {
            return code
        }
        if let walLength = self.fileLength(databasePath + "-wal"), walLength > 0 {
            let walAware = self.probeWalAwareCode(databasePath: databasePath, hexKey: hexKey)
            if walAware == SQLITE_OK {
                postboxLog("SqliteValueBox: the main file of \(databasePath) fails to read (\(code)) but the key reads the database through its WAL")
                return SQLITE_OK
            }
            if isTransientSqliteResultCode(walAware) {
                return walAware
            }
        }
        if code & 0xff == SQLITE_NOTADB {
            return SQLITE_CORRUPT
        }
        return code
    }


    public static func probeDatabaseKeyCodes(basePath: String, encryptionParameters: ValueBoxEncryptionParameters) -> ValueBoxDatabaseKeyProbe {
        let databasePath = basePath + "/db_sqlite"
        if !FileManager.default.fileExists(atPath: databasePath) {
            return ValueBoxDatabaseKeyProbe(state: .missing, plaintextCode: nil, currentKeyCode: nil, previousKeyCode: nil)
        }
        if self.fileLength(databasePath) == 0, let walLength = self.fileLength(databasePath + "-wal"), walLength > 0 {
            return ValueBoxDatabaseKeyProbe(state: .unavailable(SQLITE_EMPTY), plaintextCode: SQLITE_EMPTY, currentKeyCode: SQLITE_EMPTY, previousKeyCode: encryptionParameters.previous == nil ? nil : SQLITE_EMPTY)
        }
        var candidates: [(String?, ValueBoxDatabaseKeyState)] = [
            (nil, .plaintext),
            (self.cipherHexKey(key: encryptionParameters.key, salt: encryptionParameters.salt), .current)
        ]
        if let previous = encryptionParameters.previous {
            candidates.append((self.cipherHexKey(key: previous.key, salt: previous.salt), .previous))
        }
        var codes: [Int32?] = [nil, nil, nil]
        var state: ValueBoxDatabaseKeyState = .unreadable
        for (index, (hexKey, candidateState)) in candidates.enumerated() {
            let code: Int32
            if let hexKey = hexKey {
                code = self.probeKeyCode(databasePath: databasePath, hexKey: hexKey)
            } else {
                code = self.probeMainFileCode(databasePath: databasePath, hexKey: nil)
            }
            codes[index] = code
            if code == SQLITE_OK {
                state = candidateState
                break
            }
            if isTransientSqliteResultCode(code) {
                state = .unavailable(code)
                break
            }
        }
        if state == .unreadable, let walLength = self.fileLength(databasePath + "-wal"), walLength > 0 {
            let walAware = self.probeWalAwareCode(databasePath: databasePath, hexKey: nil)
            if walAware == SQLITE_OK {
                postboxLog("SqliteValueBox: the main file of \(databasePath) fails to read (\(codes[0] ?? SQLITE_ERROR)) but the database reads without a key through its WAL")
                state = .plaintext
                codes[0] = SQLITE_OK
            } else if isTransientSqliteResultCode(walAware) {
                state = .unavailable(walAware)
            }
        }
        return ValueBoxDatabaseKeyProbe(state: state, plaintextCode: codes[0], currentKeyCode: codes[1], previousKeyCode: codes[2])
    }

    public static func migrateDatabaseEncryption(basePath: String, encryptionParameters: ValueBoxEncryptionParameters) -> ValueBoxDatabaseMigrationResult {
        let databasePath = basePath + "/db_sqlite"
        if !FileManager.default.fileExists(atPath: databasePath) {
            return .missing
        }
        guard let ownerLock = SqliteValueBoxOwnerLock.acquire(databasePath: databasePath, timeout: self.ownerLockTimeout) else {
            return .unavailable(SQLITE_BUSY)
        }
        defer {
            ownerLock.release()
        }
        let state = self.probeDatabaseKeyState(basePath: basePath, encryptionParameters: encryptionParameters)
        let sourceHexKey: String?
        switch state {
        case .missing:
            return .missing
        case .current:
            self.removeStaleReencryptionDirectory(databasePath: databasePath)
            return .alreadyCurrent
        case .unreadable:
            postboxLog("SqliteValueBox: \(databasePath) opens with neither the current nor the previous key, left untouched")
            return .unreadable
        case let .unavailable(code):
            return .unavailable(code)
        case .plaintext:
            if !encryptionParameters.forceEncryptionIfNoSet {
                return .plaintextKept
            }
            sourceHexKey = nil
        case .previous:
            guard let previous = encryptionParameters.previous else {
                return .unreadable
            }
            sourceHexKey = self.cipherHexKey(key: previous.key, salt: previous.salt)
        }
        postboxLog("SqliteValueBox: migrating \(databasePath) from \(state) to the current key")
        switch self.reencryptDatabaseFile(databasePath: databasePath, sourceHexKey: sourceHexKey, target: encryptionParameters) {
        case .reencrypted:
            return .migrated(from: state)
        case let .failed(step, reason):
            if step == nil && reason == self.lowDiskSpaceFailureReason {
                return .failed(from: state, reason: reason)
            }
            return .failed(from: state, reason: "\(step?.rawValue ?? "open"): \(reason)")
        }
    }
}
