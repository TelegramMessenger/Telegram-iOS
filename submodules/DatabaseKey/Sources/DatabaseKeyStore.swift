import Foundation
import Security

/// The key file `<rootPath>/.tempkey` and the lock `<rootPath>/.tempkey.lock` beside it.
public final class DatabaseKeyFiles {
    /// The directory of the key file, and of the account databases a new key would lose.
    let rootPath: String
    private let keyPath: String
    private let lockPath: String

    public init(rootPath: String) {
        self.rootPath = rootPath
        self.keyPath = (rootPath as NSString).appendingPathComponent(".tempkey")
        self.lockPath = (rootPath as NSString).appendingPathComponent(".tempkey.lock")
    }

    /// ENOENT is `.absent`; any other failure is `.unreadable`.
    public func read() -> DatabaseKeyFileContents {
        let fd = open(self.keyPath, O_RDONLY | O_CLOEXEC)
        if fd < 0 {
            let code = errno
            return code == ENOENT ? .absent : .unreadable(errno: code)
        }
        defer { close(fd) }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count < 0 {
                let code = errno
                if code == EINTR {
                    continue
                }
                return .unreadable(errno: code)
            } else if count == 0 {
                break
            }
            result.append(contentsOf: buffer[0 ..< count])
            if result.count > 1 << 20 {
                break
            }
        }
        return .bytes(result)
    }

    /// Replaces the file whole, then reads it back and compares.
    public func writeAtomically(_ bytes: Data) -> Bool {
        do {
            try bytes.write(to: URL(fileURLWithPath: self.keyPath), options: .atomic)
        } catch {
            return false
        }
        return self.read() == .bytes(bytes)
    }

    /// True when the file is gone, absent included.
    public func delete() -> Bool {
        if unlink(self.keyPath) == 0 || errno == ENOENT {
            return true
        }
        return false
    }

    /// Runs `body` under an exclusive advisory lock: 100 tries 20 ms apart, then it proceeds unlocked (a holder may be
    /// suspended by iOS, and a blocked waiter would stall a launch or burn an extension's budget).
    public func withLock<T>(log: (String) -> Void, _ body: () -> T) -> T {
        let fd = open(self.lockPath, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        var locked = false
        if fd >= 0 {
            for _ in 0 ..< 100 {
                if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                    locked = true
                    break
                }
                if errno != EWOULDBLOCK {
                    break
                }
                usleep(20 * 1000)
            }
            if !locked {
                log("DatabaseKey: proceeding without the key lock")
            }
        } else {
            log("DatabaseKey: the key lock cannot be opened (errno \(errno)); proceeding without it")
        }
        defer {
            if fd >= 0 {
                if locked {
                    flock(fd, LOCK_UN)
                }
                close(fd)
            }
        }
        return body()
    }
}

public struct ResolvedDatabaseKey: Equatable {
    public let key: Data
    public let salt: Data
    public let source: DatabaseKeySource

    public init(key: Data, salt: Data, source: DatabaseKeySource) {
        self.key = key
        self.salt = salt
        self.source = source
    }
}

/// No type is named `DatabaseKey`: it would shadow the module.
public enum DatabaseKeyResult: Equatable {
    case key(ResolvedDatabaseKey)
    case unavailable(String)
}

public func databaseKeyRandomBytes(_ count: Int) -> Data? {
    var data = Data(count: count)
    let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
    return status == errSecSuccess ? data : nil
}

private func resolved(_ bytes: Data, _ source: DatabaseKeySource, _ log: (String) -> Void) -> DatabaseKeyResult {
    log("DatabaseKey: source \(source.rawValue)")
    return .key(ResolvedDatabaseKey(key: bytes.subdata(in: 0 ..< 32), salt: bytes.subdata(in: 32 ..< 48), source: source))
}

private func unavailable(_ reason: String, _ log: (String) -> Void) -> DatabaseKeyResult {
    log("DatabaseKey: unavailable: \(reason)")
    return .unavailable(reason)
}

public func resolveDatabaseKey(files: DatabaseKeyFiles, keychain: DatabaseKeychain, isMainApp: Bool, randomBytes: (Int) -> Data? = databaseKeyRandomBytes, log: (String) -> Void) -> DatabaseKeyResult {
    return files.withLock(log: log) { () -> DatabaseKeyResult in
        switch databaseKeyFileDecision(files.read()) {
        case let .use(bytes):
            return resolved(bytes, .file, log)
        case let .upgrade(legacyKey):
            guard let salt = randomBytes(16), salt.count == 16 else {
                return unavailable("no random bytes for the salt", log)
            }
            let upgraded = legacyKey + salt
            if files.writeAtomically(upgraded) {
                return resolved(upgraded, .upgradedFile, log)
            } else {
                return unavailable("the upgraded key file could not be written and read back", log)
            }
        case let .unavailable(reason):
            return unavailable(reason, log)
        case .askKeychain:
            break
        }

        let read = keychain.read()
        if case let .failed(status) = read {
            log("DatabaseKey: keychain read status \(status)")
        }
        switch databaseKeychainDecision(read) {
        case let .use(bytes):
            return resolved(bytes, .keychain, log)
        case let .unavailable(reason):
            return unavailable(reason, log)
        case .create:
            // Only the main app encrypts an account database, with a key it found, so a fresh install (the race creating
            // exists for) has none. Beside one, a not-found is a wrong answer or a lost key, and a new key would become
            // every process's key: the main app then deletes the database it cannot open, and the login sealed with it.
            let lostDatabases = accountDatabasesANewKeyWouldLose(rootPath: files.rootPath)
            if !lostDatabases.isEmpty {
                if !isMainApp {
                    return unavailable("no keychain item beside an encrypted account database", log)
                }
                log("DatabaseKey: no keychain item beside an encrypted account database; reading the keychain again")
                let reread = keychain.read()
                if case let .failed(status) = reread {
                    log("DatabaseKey: keychain read status \(status)")
                }
                switch databaseKeychainDecision(reread) {
                case let .use(bytes):
                    return resolved(bytes, .keychain, log)
                case let .unavailable(reason):
                    return unavailable(reason, log)
                case .create:
                    break
                }
            }
            guard let bytes = randomBytes(databaseKeyByteCount), bytes.count == databaseKeyByteCount else {
                return unavailable("no random bytes for the key", log)
            }
            switch keychain.add(bytes) {
            case .added:
                for database in lostDatabases {
                    log("DatabaseKey: created a new key while an encrypted account database exists at \(database); its data is lost")
                }
                return resolved(bytes, .created, log)
            case .duplicate:
                log("DatabaseKey: keychain add found an item (duplicate)")
                let reread = keychain.read()
                if case let .failed(status) = reread {
                    log("DatabaseKey: keychain read status \(status)")
                }
                switch databaseKeychainDecisionAfterLostRace(reread) {
                case let .use(winner):
                    return resolved(winner, .keychain, log)
                case let .unavailable(reason):
                    return unavailable(reason, log)
                case .create:
                    return unavailable("the keychain item vanished after a duplicate", log)
                }
            case let .failed(status):
                log("DatabaseKey: keychain add status \(status)")
                return unavailable("the keychain add failed (status \(status))", log)
            }
        }
    }
}

/// The callers' entry: the system keychain and the real files. `isMainApp` is true in the main app only: beside an
/// encrypted account database an extension never creates a key, and the main app reads the keychain once more first.
public func resolveDatabaseKey(rootPath: String, baseAppBundleId: String, isMainApp: Bool, log: (String) -> Void) -> DatabaseKeyResult {
    return resolveDatabaseKey(files: DatabaseKeyFiles(rootPath: rootPath), keychain: SystemDatabaseKeychain(baseAppBundleId: baseAppBundleId), isMainApp: isMainApp, log: log)
}

private enum FilePrefix {
    /// The file, or a directory on its path, does not exist.
    case absent
    case bytes(Data)
    case unreadable(errno: Int32)
}

/// The first `count` bytes of a file with POSIX calls (`FileHandle.readData` raises an uncatchable exception on an I/O
/// error).
private func readPrefix(path: String, count: Int) -> FilePrefix {
    let fd = open(path, O_RDONLY | O_CLOEXEC)
    if fd < 0 {
        let code = errno
        return code == ENOENT || code == ENOTDIR ? .absent : .unreadable(errno: code)
    }
    defer { close(fd) }
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: count)
    while result.count < count {
        let n = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, count - result.count) }
        if n < 0 {
            let code = errno
            if code == EINTR {
                continue
            }
            return .unreadable(errno: code)
        } else if n == 0 {
            break
        }
        result.append(contentsOf: buffer[0 ..< n])
    }
    return .bytes(result)
}

/// The account databases a new key would lose, for the log: each `account-*/postbox/db/db_sqlite` that is encrypted, or
/// that exists but cannot be read, and a root that exists but cannot be listed (either may hold one). A missing root,
/// account directory or file is none: a fresh install.
///
/// An encrypted Postbox database keeps a 32-byte plaintext header, so it starts with "SQLite format 3\0" too; SQLite
/// requires bytes 72..<92 to be zero and SQLCipher encrypts from byte 32 on, so a database is encrypted when those bytes
/// are not all zero.
func accountDatabasesANewKeyWouldLose(rootPath: String) -> [String] {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: rootPath) else {
        return FileManager.default.fileExists(atPath: rootPath) ? ["\(rootPath) (cannot be listed)"] : []
    }
    var result: [String] = []
    for name in names.sorted() where name.hasPrefix("account-") {
        let path = ((rootPath as NSString).appendingPathComponent(name) as NSString).appendingPathComponent("postbox/db/db_sqlite")
        switch readPrefix(path: path, count: 100) {
        case .absent:
            break
        case let .unreadable(code):
            result.append("\(path) (unreadable, errno \(code))")
        case let .bytes(header):
            if header.count >= 92, header[72 ..< 92].contains(where: { $0 != 0 }) {
                result.append(path)
            }
        }
    }
    return result
}
