import Foundation

/// A step's name for the log: never its bytes.
private func stepName(_ step: DatabaseKeyMoveStep) -> String {
    switch step {
    case .sealLoginKeys:
        return "seal the login keys"
    case .unsealLoginKeys:
        return "unseal the login keys"
    case .deleteFile:
        return "delete the file"
    case .storeInKeychain:
        return "store in the keychain"
    case .writeFile:
        return "write the file"
    }
}

private func describe(_ file: DatabaseKeyFileContents) -> String {
    switch file {
    case .absent:
        return "absent"
    case let .bytes(data):
        return "\(data.count) bytes"
    case let .unreadable(code):
        return "unreadable (errno \(code))"
    }
}

private func describe(_ keychain: DatabaseKeychainRead, file: DatabaseKeyFileContents) -> String {
    switch keychain {
    case let .found(data):
        if case let .bytes(fileBytes) = file {
            return "\(data.count) bytes, \(data == fileBytes ? "the file's" : "not the file's")"
        }
        return "\(data.count) bytes"
    case .notFound:
        return "not found"
    case let .failed(status):
        return "failed (status \(status))"
    }
}

/// Adds or updates the item, then reads it back: true only when the read gives these bytes.
private func storeVerified(_ bytes: Data, in keychain: DatabaseKeychain, log: (String) -> Void) -> Bool {
    switch keychain.add(bytes) {
    case .added:
        break
    case .duplicate:
        let status = keychain.update(bytes)
        if status != 0 {
            log("DatabaseKey: move: keychain update status \(status)")
            return false
        }
    case let .failed(status):
        log("DatabaseKey: move: keychain add status \(status)")
        return false
    }
    switch keychain.read() {
    case let .found(data):
        if data == bytes {
            return true
        }
        log("DatabaseKey: move: the keychain read back \(data.count) other bytes")
        return false
    case .notFound:
        log("DatabaseKey: move: the keychain read back no item")
        return false
    case let .failed(status):
        log("DatabaseKey: move: the keychain read back status \(status)")
        return false
    }
}

/// Why the key the move finds is not `resolvedKey`, or nil when it is or there is none: the file's bytes when it has 48,
/// else the keychain's when it has 48. Every process reads the file first, so that is the key they would all use now.
private func keyNotResolvedThisLaunch(file: DatabaseKeyFileContents, keychain: DatabaseKeychainRead, resolvedKey: Data) -> String? {
    if case let .bytes(fileBytes) = file, fileBytes.count == databaseKeyByteCount {
        return fileBytes == resolvedKey ? nil : "the file's bytes are not the key this launch resolved"
    }
    if case let .found(keychainBytes) = keychain, keychainBytes.count == databaseKeyByteCount {
        return keychainBytes == resolvedKey ? nil : "the keychain's bytes are not the key this launch resolved"
    }
    return nil
}

/// Moves the key between `.tempkey` and the keychain as `databaseKeyMove` decides, under the key's lock: the steps run
/// in order and the move stops at the first one that fails. `resolvedKey` is the 48 bytes this process resolved at
/// launch, which its databases and login keys use: when the key found now differs (a 32-byte upgrade raced past the
/// lock), nothing moves, so nothing is sealed or stored under a key the databases do not use. `loginKeys(sealed)`
/// rewrites the login keys outside the databases in that form, true when done. Returns the steps done.
public func performDatabaseKeyMove(files: DatabaseKeyFiles, keychain: DatabaseKeychain, killSwitch: Bool, resolvedKey: Data, loginKeys: (_ sealed: Bool) -> Bool, log: (String) -> Void) -> [DatabaseKeyMoveStep] {
    return performDatabaseKeyMove(files: files, keychain: keychain, killSwitch: killSwitch, resolvedKey: resolvedKey, loginKeys: loginKeys, log: log, stoppingAfter: Int.max)
}

/// `stoppingAfter` ends the move after that many steps, as a crash would (tests).
func performDatabaseKeyMove(files: DatabaseKeyFiles, keychain: DatabaseKeychain, killSwitch: Bool, resolvedKey: Data, loginKeys: (_ sealed: Bool) -> Bool, log: (String) -> Void, stoppingAfter limit: Int) -> [DatabaseKeyMoveStep] {
    return files.withLock(log: log) { () -> [DatabaseKeyMoveStep] in
        let file = files.read()
        let keychainRead = keychain.read()
        let steps: [DatabaseKeyMoveStep]
        let plan: String
        if let mismatch = keyNotResolvedThisLaunch(file: file, keychain: keychainRead, resolvedKey: resolvedKey) {
            steps = []
            plan = "\(mismatch); nothing moves"
        } else {
            steps = databaseKeyMove(file: file, keychain: keychainRead, killSwitch: killSwitch)
            plan = steps.isEmpty ? "nothing to do" : steps.map(stepName).joined(separator: ", ")
        }
        log("DatabaseKey: move with the switch \(killSwitch ? "on" : "off"): file \(describe(file)), keychain \(describe(keychainRead, file: file)); \(plan)")

        var done: [DatabaseKeyMoveStep] = []
        // The bytes this move stored in the keychain and read back. The file goes only when they are its bytes.
        var verifiedInKeychain: Data?
        for step in steps {
            if done.count >= limit {
                break
            }
            let succeeded: Bool
            switch step {
            case .sealLoginKeys:
                succeeded = loginKeys(true)
            case .unsealLoginKeys:
                succeeded = loginKeys(false)
            case let .storeInKeychain(bytes):
                succeeded = storeVerified(bytes, in: keychain, log: log)
                if succeeded {
                    verifiedInKeychain = bytes
                }
            case let .writeFile(bytes):
                succeeded = files.writeAtomically(bytes)
            case .deleteFile:
                if case let .bytes(fileBytes) = file, let verified = verifiedInKeychain, verified == fileBytes {
                    succeeded = files.delete()
                } else {
                    log("DatabaseKey: move: the file's bytes were not read back from the keychain; it stays")
                    succeeded = false
                }
            }
            if !succeeded {
                log("DatabaseKey: move: \(stepName(step)) failed; the move stops")
                break
            }
            log("DatabaseKey: move: \(stepName(step)) done")
            done.append(step)
        }
        return done
    }
}

/// The kill switch is on when any account that is not on the test servers has a value for it (any value), or with the
/// debug override.
public func databaseKeyKillSwitchIsOn(accounts: [(isTestingEnvironment: Bool, value: Any?)], debugOverride: Bool) -> Bool {
    if debugOverride {
        return true
    }
    return accounts.contains(where: { !$0.isTestingEnvironment && $0.value != nil })
}
