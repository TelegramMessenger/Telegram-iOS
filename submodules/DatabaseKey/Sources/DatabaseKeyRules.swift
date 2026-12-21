import Foundation

/// The length of the database key: a 32-byte key and a 16-byte salt.
public let databaseKeyByteCount = 48

private let legacyDatabaseKeyByteCount = 32

/// What reading the key file gave.
public enum DatabaseKeyFileContents: Equatable {
    case absent
    case bytes(Data)
    case unreadable(errno: Int32)
}

/// What reading the keychain item gave.
public enum DatabaseKeychainRead: Equatable {
    case found(Data)
    case notFound
    case failed(status: Int32)
}

/// Where the key came from.
public enum DatabaseKeySource: String, Equatable {
    case file, upgradedFile, keychain, created
}

/// What to do with the key file.
public enum DatabaseKeyFileDecision: Equatable {
    /// A 48-byte file is the key.
    case use(Data)
    /// A 32-byte file is a legacy key: add a 16-byte salt, write, read back.
    case upgrade(legacyKey: Data)
    /// The file is absent or of any other length: the keychain decides.
    case askKeychain
    /// The file exists but cannot be read: no key, and nothing may be created.
    case unavailable(String)
}

/// Decides what the key file's contents mean. An unreadable file never falls through to the keychain.
public func databaseKeyFileDecision(_ contents: DatabaseKeyFileContents) -> DatabaseKeyFileDecision {
    switch contents {
    case .absent:
        return .askKeychain
    case let .bytes(data):
        if data.count == databaseKeyByteCount {
            return .use(data)
        } else if data.count == legacyDatabaseKeyByteCount {
            return .upgrade(legacyKey: data)
        } else {
            return .askKeychain
        }
    case let .unreadable(code):
        return .unavailable("the key file cannot be read (errno \(code))")
    }
}

/// What to do after reading the keychain.
public enum DatabaseKeychainDecision: Equatable {
    case use(Data)
    case create
    case unavailable(String)
}

/// Decides what the keychain read means: only a 48-byte item is a key, only a missing item allows creating one.
public func databaseKeychainDecision(_ read: DatabaseKeychainRead) -> DatabaseKeychainDecision {
    switch read {
    case let .found(data):
        if data.count == databaseKeyByteCount {
            return .use(data)
        } else {
            return .unavailable("the keychain item is \(data.count) bytes")
        }
    case .notFound:
        return .create
    case let .failed(status):
        return .unavailable("the keychain read failed (status \(status))")
    }
}

/// The read after `SecItemAdd` answered `errSecDuplicateItem`: only a 48-byte item is a key; anything else, notFound included, is unavailable.
public func databaseKeychainDecisionAfterLostRace(_ read: DatabaseKeychainRead) -> DatabaseKeychainDecision {
    switch databaseKeychainDecision(read) {
    case let .use(data):
        return .use(data)
    case .create:
        return .unavailable("the keychain item vanished after a duplicate")
    case let .unavailable(reason):
        return .unavailable(reason)
    }
}

/// One step of moving the key between the file and the keychain.
public enum DatabaseKeyMoveStep: Equatable {
    case sealLoginKeys
    case unsealLoginKeys
    case deleteFile
    /// Add or update, read back, compare.
    case storeInKeychain(Data)
    /// Atomic, read back, compare.
    case writeFile(Data)
}

/// Decides the steps that move the key to the keychain (kill switch off) or back to the file (on). A file of another
/// length counts as absent; an unreadable file, a failed or malformed keychain item, or no key at all gives no steps.
public func databaseKeyMove(file: DatabaseKeyFileContents, keychain: DatabaseKeychainRead, killSwitch: Bool) -> [DatabaseKeyMoveStep] {
    let fileKey: Data?
    switch file {
    case .unreadable:
        return []
    case .absent:
        fileKey = nil
    case let .bytes(data):
        fileKey = data.count == databaseKeyByteCount ? data : nil
    }

    let keychainKey: Data?
    switch keychain {
    case .failed:
        return []
    case .notFound:
        keychainKey = nil
    case let .found(data):
        if data.count != databaseKeyByteCount {
            return []
        }
        keychainKey = data
    }

    if let fileKey = fileKey {
        if keychainKey == fileKey {
            return killSwitch ? [.unsealLoginKeys] : []
        } else if killSwitch {
            return [.storeInKeychain(fileKey), .unsealLoginKeys]
        } else {
            return [.sealLoginKeys, .storeInKeychain(fileKey), .deleteFile]
        }
    } else if let keychainKey = keychainKey {
        return killSwitch ? [.writeFile(keychainKey), .unsealLoginKeys] : [.sealLoginKeys]
    } else {
        return []
    }
}
