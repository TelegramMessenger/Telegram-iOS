import Foundation
import SwiftSignalKit
import Postbox

public protocol AccountManagerTypes {
    associatedtype Attribute: AccountRecordAttribute
}

public typealias SharedPreferencesEntry = PreferencesEntry

private enum AccountManagerPasscodeMigrationTestError: LocalizedError {
    case unsupportedAccountManager
    case invalidAccessChallenge

    var errorDescription: String? {
        switch self {
        case .unsupportedAccountManager:
            return "Passcode migration tests require a writable, persistent account manager."
        case .invalidAccessChallenge:
            return "Passcode migration tests require a legacy passcode."
        }
    }
}

public struct AccountManagerAccessChallenge {
    public let prepare: (Bool) throws -> Void
    public let resolve: (PostboxAccessChallengeData?, Bool) throws -> PostboxAccessChallengeData?
    public let finishInitialization: () throws -> Void

    public init(
        prepare: @escaping (Bool) throws -> Void,
        resolve: @escaping (PostboxAccessChallengeData?, Bool) throws -> PostboxAccessChallengeData?,
        finishInitialization: @escaping () throws -> Void
    ) {
        self.prepare = prepare
        self.resolve = resolve
        self.finishInitialization = finishInitialization
    }
}

public struct AccountManagerModifier<Types: AccountManagerTypes> {
    public let getRecords: () -> [AccountRecord<Types.Attribute>]
    public let updateRecord: (AccountRecordId, (AccountRecord<Types.Attribute>?) -> (AccountRecord<Types.Attribute>?)) -> Void
    public let getCurrent: () -> (AccountRecordId, [Types.Attribute])?
    public let setCurrentId: (AccountRecordId) -> Void
    public let getCurrentAuth: () -> AuthAccountRecord<Types.Attribute>?
    public let createAuth: ([Types.Attribute]) -> AuthAccountRecord<Types.Attribute>?
    public let removeAuth: () -> Void
    public let createRecord: ([Types.Attribute]) -> AccountRecordId
    public let getSharedData: (ValueBoxKey) -> PreferencesEntry?
    public let updateSharedData: (ValueBoxKey, (PreferencesEntry?) -> PreferencesEntry?) -> Void
    public let getAccessChallengeData: () -> PostboxAccessChallengeData
    public let setAccessChallengeData: (PostboxAccessChallengeData) -> Void
    public let getVersion: () -> Int32?
    public let setVersion: (Int32) -> Void
    public let getNotice: (NoticeEntryKey) -> CodableEntry?
    public let setNotice: (NoticeEntryKey, CodableEntry?) -> Void
    public let clearNotices: () -> Void
    public let getStoredLoginTokens: () -> [Data]
    public let setStoredLoginTokens: ([Data]) -> Void
}

/// What `AccountManager.setLoginKeysSealed` rewrote.
public struct LoginKeysRewrite: Equatable {
    /// The records' backup copies rewritten into the requested form.
    public let records: Int
    /// The backup copies kept as they are because this manager cannot open them (sealed with a key it does not hold, or
    /// unreadable bytes).
    public let keptUnopened: Int
    /// Whether `login-tokens` was rewritten.
    public let loginTokens: Bool

    public init(records: Int, keptUnopened: Int, loginTokens: Bool) {
        self.records = records
        self.keptUnopened = keptUnopened
        self.loginTokens = loginTokens
    }
}

/// The `login-tokens` file as it is on disk.
private enum LoginTokensFile {
    /// No file, or it cannot be read now.
    case missing
    case plain([Data])
    case sealed([Data])
    /// Bytes that neither open with the cipher nor parse: kept, never written over by a form change.
    case unopened
}

/// On Windows another program, a virus scanner or a backup, can hold a file for a moment, and then it can be neither read
/// nor replaced: waits for it there, up to 2 seconds.
private func waitingForHeldFile<T>(_ body: () throws -> T) throws -> T {
    #if os(Windows)
    for _ in 1 ..< 40 {
        do {
            return try body()
        } catch let error as CocoaError where [.fileReadNoPermission, .fileReadUnknown, .fileWriteNoPermission].contains(error.code) {
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
    #endif
    return try body()
}

final class AccountManagerImpl<Types: AccountManagerTypes> {
    private let queue: Queue
    private let basePath: String
    private let atomicStatePath: String
    private let loginTokensPath: String
    private let temporarySessionId: Int64
    private let guardValueBox: ValueBox?
    private let valueBox: ValueBox
    private let canCleanPasscodeMetadata: Bool
    private let resolveAccessChallenge: (PostboxAccessChallengeData?, Bool) throws -> PostboxAccessChallengeData?
    /// Opens (and seals) the copies of the login keys in `atomic-state` and `login-tokens`; nil reads a sealed copy as
    /// absent and writes it back as it was.
    private let loginKeyCipher: LoginKeyCipher?
    /// The form of the copies this manager writes anew; `setLoginKeysSealed` changes it. Copies decoded from the file
    /// are written back in their own form.
    private var sealsLoginKeys: Bool
    
    private var tables: [Table] = []
    
    private var currentAtomicState: AccountManagerAtomicState<Types>
    private var currentAtomicStateUpdated = false
    
    private let legacyMetadataTable: AccountManagerMetadataTable<Types.Attribute>
    private let legacyRecordTable: AccountManagerRecordTable<Types.Attribute>
    
    let sharedDataTable: AccountManagerSharedDataTable
    let noticeTable: NoticeTable
    
    private var currentRecordOperations: [AccountManagerRecordOperation<Types.Attribute>] = []
    private var currentMetadataOperations: [AccountManagerMetadataOperation<Types.Attribute>] = []
    
    private var currentUpdatedSharedDataKeys = Set<ValueBoxKey>()
    private var currentUpdatedNoticeEntryKeys = Set<NoticeEntryKey>()
    private var currentUpdatedAccessChallengeData: PostboxAccessChallengeData?
    
    private var recordsViews = Bag<(MutableAccountRecordsView<Types>, ValuePipe<AccountRecordsView<Types>>)>()
    
    private var sharedDataViews = Bag<(MutableAccountSharedDataView<Types>, ValuePipe<AccountSharedDataView<Types>>)>()
    private var noticeEntryViews = Bag<(MutableNoticeEntryView<Types>, ValuePipe<NoticeEntryView<Types>>)>()
    private var accessChallengeDataViews = Bag<(MutableAccessChallengeDataView, ValuePipe<AccessChallengeDataView>)>()
    
    /// The records as the app last wrote them, read without opening the database; nil when the
    /// file cannot be read or decoded. That is an ordinary state for the extensions that call
    /// this: no account was ever added, or the device was not unlocked since it started (the
    /// file is protected until then). It used to trap, which crashed the intents extension.
    static func getCurrentRecords(basePath: String) -> (records: [AccountRecord<Types.Attribute>], currentId: AccountRecordId?)? {
        let atomicStatePath = "\(basePath)/atomic-state"
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: atomicStatePath))
            let atomicState = try JSONDecoder().decode(AccountManagerAtomicState<Types>.self, from: data)
            return (atomicState.records.sorted(by: { $0.key.int64 < $1.key.int64 }).map({ $1 }), atomicState.currentRecordId)
        } catch let e {
            postboxLog("load atomic state error: \(e)")
            return nil
        }
    }
    
    /// The coders of `atomic-state`: its records' backup copies are sealed or opened with the cipher.
    private static func atomicStateEncoder(cipher: LoginKeyCipher?, seals: Bool) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.userInfo[.loginKeyCoding] = LoginKeyCoding(cipher: cipher, seals: seals)
        return encoder
    }

    private static func atomicStateDecoder(cipher: LoginKeyCipher?) -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.userInfo[.loginKeyCoding] = LoginKeyCoding(cipher: cipher, seals: false)
        return decoder
    }

    static func databaseOpenParameters(isTemporary: Bool, isReadOnly: Bool, removeDatabaseOnError: Bool, encryptionParameters: ValueBoxEncryptionParameters?) -> (database: ValueBoxEncryptionParameters?, guardDatabase: ValueBoxEncryptionParameters?, guardRemoveDatabaseOnError: Bool) {
        guard let encryptionParameters = encryptionParameters else {
            return (nil, nil, removeDatabaseOnError && !isReadOnly)
        }
        let ownsDatabases = !isReadOnly && !isTemporary
        let parameters = encryptionParameters.withForceEncryptionIfNoSet(encryptionParameters.forceEncryptionIfNoSet && ownsDatabases)
        return (parameters, parameters, removeDatabaseOnError && ownsDatabases)
    }
    
    func mediaEncryptionKey(canCreate: Bool) -> MediaBoxEncryptionKey? {
        if let key = self.legacyMetadataTable.getMediaEncryptionKey() {
            return key
        }
        if !canCreate || !MediaBox.encryptsNewMediaByDefault {
            return nil
        }
        var keyBytes = Data(count: 32)
        keyBytes.withUnsafeMutableBytes { bytes -> Void in
            arc4random_buf(bytes.baseAddress!, 32)
        }
        guard let key = MediaBoxEncryptionKey(id: max(1, arc4random()), key: keyBytes) else {
            return nil
        }
        self.valueBox.begin()
        self.legacyMetadataTable.setMediaEncryptionKey(key)
        self.valueBox.commit()
        guard let stored = self.legacyMetadataTable.getMediaEncryptionKey(), stored == key else {
            postboxLog("AccountManager: the media encryption key did not persist")
            return nil
        }
        return stored
    }

    fileprivate init?(queue: Queue, basePath: String, isTemporary: Bool, isReadOnly: Bool, useCaches: Bool, removeDatabaseOnError: Bool, temporarySessionId: Int64, accessChallenge: AccountManagerAccessChallenge, encryptionParameters: ValueBoxEncryptionParameters? = nil, failGracefully: Bool = false, loginKeyCipher: LoginKeyCipher? = nil, sealsLoginKeys: Bool = false) {
        let startTime = CFAbsoluteTimeGetCurrent()
        
        self.queue = queue
        self.loginKeyCipher = loginKeyCipher
        self.sealsLoginKeys = sealsLoginKeys
        self.basePath = basePath
        self.atomicStatePath = "\(basePath)/atomic-state"
        self.loginTokensPath = "\(basePath)/login-tokens"
        self.temporarySessionId = temporarySessionId
        self.canCleanPasscodeMetadata = !isReadOnly && !isTemporary
        self.resolveAccessChallenge = accessChallenge.resolve
        let _ = try? FileManager.default.createDirectory(atPath: basePath, withIntermediateDirectories: true, attributes: nil)
        let openParameters = AccountManagerImpl<Types>.databaseOpenParameters(isTemporary: isTemporary, isReadOnly: isReadOnly, removeDatabaseOnError: removeDatabaseOnError, encryptionParameters: encryptionParameters)
        guard let guardValueBox = SqliteValueBox(basePath: basePath + "/guard_db", queue: queue, isTemporary: isTemporary, isReadOnly: false, useCaches: useCaches, removeDatabaseOnError: openParameters.guardRemoveDatabaseOnError, encryptionParameters: openParameters.guardDatabase, upgradeProgress: { _ in }) else {
            postboxLog("Could not open guard value box at \(basePath + "/guard_db")")
            postboxLogSync()
            if !failGracefully {
                preconditionFailure()
            }
            return nil
        }
        self.guardValueBox = guardValueBox
        
        var valueBox: SqliteValueBox?
        for i in 0 ..< 3 {
            if let valueBoxValue = SqliteValueBox(basePath: basePath + "/db", queue: queue, isTemporary: isTemporary, isReadOnly: isReadOnly, useCaches: useCaches, removeDatabaseOnError: removeDatabaseOnError, encryptionParameters: openParameters.database, upgradeProgress: { _ in }) {
                valueBox = valueBoxValue
                break
            } else {
                postboxLog("Could not open value box at \(basePath + "/db") (try \(i))")
                postboxLogSync()
                
                Thread.sleep(forTimeInterval: 0.1 + 0.5 * Double(i))
            }
        }
        guard let valueBox = valueBox else {
            postboxLog("Giving up on opening value box at \(basePath + "/db")")
            postboxLogSync()
            if !failGracefully {
                preconditionFailure()
            }
            return nil
        }
        self.valueBox = valueBox
        
        self.legacyMetadataTable = AccountManagerMetadataTable<Types.Attribute>(valueBox: self.valueBox, table: AccountManagerMetadataTable<Types.Attribute>.tableSpec(0), useCaches: useCaches)
        self.legacyRecordTable = AccountManagerRecordTable<Types.Attribute>(valueBox: self.valueBox, table: AccountManagerRecordTable<Types.Attribute>.tableSpec(1), useCaches: useCaches)
        self.sharedDataTable = AccountManagerSharedDataTable(valueBox: self.valueBox, table: AccountManagerSharedDataTable.tableSpec(2), useCaches: useCaches)
        self.noticeTable = NoticeTable(valueBox: self.valueBox, table: NoticeTable.tableSpec(3), useCaches: useCaches)

        let atomicStateUrl = URL(fileURLWithPath: self.atomicStatePath)
        #if os(Windows)
        // `fileExists` is false there for a file that another program holds.
        let atomicStateExists: Bool
        do {
            let _ = try Data(contentsOf: atomicStateUrl)
            atomicStateExists = true
        } catch {
            atomicStateExists = (error as? CocoaError)?.code != .fileReadNoSuchFile
        }
        #else
        let atomicStateExists = FileManager.default.fileExists(atPath: self.atomicStatePath)
        #endif
        let isFreshInstallation = !atomicStateExists
            && self.legacyRecordTable.getRecords().isEmpty
            && self.legacyMetadataTable.getAccessChallengeData() == .none
        do {
            try accessChallenge.prepare(isFreshInstallation)
        } catch {
            postboxLog("Access challenge installation initialization deferred")
        }
        
        do {
            let data = try waitingForHeldFile { try Data(contentsOf: atomicStateUrl) }
            do {
                let atomicState = try AccountManagerImpl<Types>.atomicStateDecoder(cipher: loginKeyCipher).decode(AccountManagerAtomicState<Types>.self, from: data)
                self.currentAtomicState = atomicState
            } catch let e {
                postboxLog("decode atomic state error: \(e)")
                postboxLogSync()
                
                if failGracefully {
                    return nil
                }
                if removeDatabaseOnError && !isReadOnly {
                    let _ = try? FileManager.default.removeItem(atPath: self.atomicStatePath)
                }
                preconditionFailure()
            }
        } catch let e {
            postboxLog("load atomic state error: \(e)")
            postboxLogSync()
            
            if failGracefully {
                return nil
            }
            #if os(Windows)
            // The file is there, only held for too long: an empty state in its place would lose all accounts.
            if atomicStateExists {
                preconditionFailure()
            }
            #endif
            if removeDatabaseOnError {
                var legacyRecordDict: [AccountRecordId: AccountRecord<Types.Attribute>] = [:]
                for record in self.legacyRecordTable.getRecords() {
                    legacyRecordDict[record.id] = record
                }
                self.currentAtomicState = AccountManagerAtomicState(records: legacyRecordDict, currentRecordId: self.legacyMetadataTable.getCurrentAccountId(), currentAuthRecord: self.legacyMetadataTable.getCurrentAuthAccount(), accessChallengeData: self.legacyMetadataTable.getAccessChallengeData())
                self.syncAtomicStateToFile()
            } else {
                preconditionFailure()
            }
        }
        
        let tableAccessChallengeData = self.legacyMetadataTable.getAccessChallengeData()
        if self.currentAtomicState.accessChallengeData != .none {
            if tableAccessChallengeData == .none {
                self.legacyMetadataTable.setAccessChallengeData(self.currentAtomicState.accessChallengeData)
            }
        } else if tableAccessChallengeData != .none {
            self.currentAtomicState.accessChallengeData = tableAccessChallengeData
            if !isReadOnly {
                self.syncAtomicStateToFile()
            }
        }
        
        do {
            let allowMigration = !isReadOnly && !isTemporary
            let migrated = try self.resolveAccessChallenge(self.currentAtomicState.accessChallengeData, allowMigration)
            if allowMigration {
                if let migrated, migrated != self.currentAtomicState.accessChallengeData || migrated != self.legacyMetadataTable.getAccessChallengeData() {
                    self.valueBox.begin()
                    self.legacyMetadataTable.setAccessChallengeData(migrated)
                    self.valueBox.commit()
                    self.currentAtomicState.accessChallengeData = migrated
                    self.syncAtomicStateToFile()
                }
                self.cleanPasscodeMetadataIfNeeded()
                try accessChallenge.finishInitialization()
            }
        } catch {
            // An unavailable credential must not remove the existing lock.
            postboxLog("AccountManager: access challenge credential migration deferred")
        }

        postboxLog("AccountManager: currentAccountId = \(String(describing: currentAtomicState.currentRecordId))")
        
        self.tables.append(self.legacyMetadataTable)
        self.tables.append(self.legacyRecordTable)
        self.tables.append(self.sharedDataTable)
        self.tables.append(self.noticeTable)
        
        postboxLog("AccountManager initialization took \((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0) ms")
    }
    
    deinit {
        assert(self.queue.isCurrent())
    }

    fileprivate func releaseMemory() {
        (self.valueBox as? SqliteValueBox)?.releaseMemory()
        (self.guardValueBox as? SqliteValueBox)?.releaseMemory()
    }

    fileprivate func transactionSync<T>(ignoreDisabled: Bool, _ f: (AccountManagerModifier<Types>) -> T) -> T {
        self.valueBox.begin()

        let transaction = AccountManagerModifier<Types>(getRecords: {
            return self.currentAtomicState.records.map { $0.1 }
        }, updateRecord: { id, update in
            let current = self.currentAtomicState.records[id]
            let updated = update(current)
            if updated != current {
                if let updated = updated {
                    self.currentAtomicState.records[id] = updated
                } else {
                    self.currentAtomicState.records.removeValue(forKey: id)
                }
                self.currentAtomicStateUpdated = true
                self.currentRecordOperations.append(.set(id: id, record: updated))
            }
        }, getCurrent: {
            if let id = self.currentAtomicState.currentRecordId, let record = self.currentAtomicState.records[id] {
                return (record.id, record.attributes)
            } else {
                return nil
            }
        }, setCurrentId: { id in
            self.currentAtomicState.currentRecordId = id
            self.currentMetadataOperations.append(.updateCurrentAccountId(id))
            self.currentAtomicStateUpdated = true
        }, getCurrentAuth: {
            if let record = self.currentAtomicState.currentAuthRecord {
                return record
            } else {
                return nil
            }
        }, createAuth: { attributes in
            let record = AuthAccountRecord<Types.Attribute>(id: generateAccountRecordId(), attributes: attributes)
            self.currentAtomicState.currentAuthRecord = record
            self.currentAtomicStateUpdated = true
            self.currentMetadataOperations.append(.updateCurrentAuthAccountRecord(record))
            return record
        }, removeAuth: {
            self.currentAtomicState.currentAuthRecord = nil
            self.currentMetadataOperations.append(.updateCurrentAuthAccountRecord(nil))
            self.currentAtomicStateUpdated = true
        }, createRecord: { attributes in
            let id = generateAccountRecordId()
            let record = AccountRecord<Types.Attribute>(id: id, attributes: attributes, temporarySessionId: nil)
            self.currentAtomicState.records[id] = record
            self.currentRecordOperations.append(.set(id: id, record: record))
            self.currentAtomicStateUpdated = true
            return id
        }, getSharedData: { key in
            return self.sharedDataTable.get(key: key)
        }, updateSharedData: { key, f in
            let updated = f(self.sharedDataTable.get(key: key))
            self.sharedDataTable.set(key: key, value: updated, updatedKeys: &self.currentUpdatedSharedDataKeys)
        }, getAccessChallengeData: {
            let current = self.legacyMetadataTable.getAccessChallengeData()
            if let migrated = try? self.resolveAccessChallenge(current, true), migrated != current {
                self.legacyMetadataTable.setAccessChallengeData(migrated)
                self.currentAtomicState.accessChallengeData = migrated
                self.currentAtomicStateUpdated = true
                self.currentUpdatedAccessChallengeData = migrated
                return migrated
            }
            return current
        }, setAccessChallengeData: { proposed in
            guard let data = try? self.resolveAccessChallenge(nil, false) else {
                return
            }
            guard data == proposed else {
                return
            }
            self.currentUpdatedAccessChallengeData = data
            self.currentAtomicStateUpdated = true
            self.legacyMetadataTable.setAccessChallengeData(data)
            self.currentAtomicState.accessChallengeData = data
        }, getVersion: {
            return self.legacyMetadataTable.getVersion()
        }, setVersion: { version in
            self.legacyMetadataTable.setVersion(version)
        }, getNotice: { key in
            self.noticeTable.get(key: key)
        }, setNotice: { key, value in
            self.noticeTable.set(key: key, value: value)
            self.currentUpdatedNoticeEntryKeys.insert(key)
        }, clearNotices: {
            self.noticeTable.clear()
        }, getStoredLoginTokens: {
            return self.getLoginTokens()
        }, setStoredLoginTokens: { list in
            self.setLoginTokens(list: list)
        })

        let result = f(transaction)

        self.beforeCommit()

        self.valueBox.commit()

        return result
    }
    
    fileprivate func transaction<T>(ignoreDisabled: Bool, _ f: @escaping (AccountManagerModifier<Types>) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            self.queue.justDispatch {
                let result = self.transactionSync(ignoreDisabled: ignoreDisabled, f)
                
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    fileprivate func testPasscodeMigration(
        _ legacy: PostboxAccessChallengeData,
        prepare: (_ commitAndCrash: () throws -> Never) throws -> Never,
        crash: @escaping () throws -> Never
    ) throws -> Never {
        assert(self.queue.isCurrent())
        guard self.canCleanPasscodeMetadata else {
            throw AccountManagerPasscodeMigrationTestError.unsupportedAccountManager
        }
        switch legacy {
        case .numericalPassword, .plaintextPassword:
            break
        case .none, .secured:
            throw AccountManagerPasscodeMigrationTestError.invalidAccessChallenge
        }

        let atomicState = AccountManagerAtomicState<Types>(
            records: self.currentAtomicState.records,
            currentRecordId: self.currentAtomicState.currentRecordId,
            currentAuthRecord: self.currentAtomicState.currentAuthRecord,
            accessChallengeData: legacy
        )
        let atomicStateData = try AccountManagerImpl<Types>.atomicStateEncoder(cipher: self.loginKeyCipher, seals: self.sealsLoginKeys).encode(atomicState)

        self.valueBox.begin()
        var transactionOpen = true
        defer {
            if transactionOpen {
                self.valueBox.commit()
            }
        }

        return try prepare {
            precondition(transactionOpen)
            do {
                try FileManager.default.removeItem(atPath: self.basePath + "/passcode-v1-metadata-clean")
            } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
            }

            try atomicStateData.write(to: URL(fileURLWithPath: self.atomicStatePath), options: .atomic)
            self.legacyMetadataTable.setAccessChallengeData(legacy)
            self.currentAtomicState = atomicState
            self.valueBox.commit()
            transactionOpen = false

            return try crash()
        }
    }
    
    private func cleanPasscodeMetadataIfNeeded() {
        guard self.canCleanPasscodeMetadata else { return }
        let marker = self.basePath + "/passcode-v1-metadata-clean"
        guard !FileManager.default.fileExists(atPath: marker) else {
            return
        }
        switch self.currentAtomicState.accessChallengeData {
        case .numericalPassword, .plaintextPassword:
            return
        case .none, .secured:
            break
        }
        guard let _ = try? self.resolveAccessChallenge(nil, false) else {
            return
        }

        (self.valueBox as? SqliteValueBox)?.vacuum()
        try? Data([1]).write(to: URL(fileURLWithPath: marker), options: .atomic)
    }

    private func syncAtomicStateToFile() {
        if let data = try? AccountManagerImpl<Types>.atomicStateEncoder(cipher: self.loginKeyCipher, seals: self.sealsLoginKeys).encode(self.currentAtomicState) {
            if let _ = try? waitingForHeldFile({ try data.write(to: URL(fileURLWithPath: self.atomicStatePath), options: [.atomic]) }) {
            } else {
                postboxLogSync()
                preconditionFailure()
            }
        } else {
            postboxLogSync()
            preconditionFailure()
        }
    }
    
    /// Sealed: the cipher's output over the JSON, as the whole file. Plain: the JSON, as older builds write it.
    private func readLoginTokensFile() -> LoginTokensFile {
        guard let data = try? waitingForHeldFile({ try Data(contentsOf: URL(fileURLWithPath: self.loginTokensPath)) }) else {
            return .missing
        }
        if let cipher = self.loginKeyCipher, let opened = cipher.open(data), let list = try? JSONDecoder().decode([Data].self, from: opened) {
            return .sealed(list)
        }
        if let list = try? JSONDecoder().decode([Data].self, from: data) {
            return .plain(list)
        }
        return .unopened
    }

    private func getLoginTokens() -> [Data] {
        switch self.readLoginTokensFile() {
        case let .plain(list), let .sealed(list):
            return list
        case .missing, .unopened:
            return []
        }
    }

    /// The list's JSON, sealed when `sealed` and the cipher seals it so that it opens again; nil when it cannot be
    /// encoded, or sealing was asked for and did not work.
    private func loginTokensBytes(_ list: [Data], sealed: Bool) -> Data? {
        guard let json = try? JSONEncoder().encode(list) else {
            return nil
        }
        if !sealed {
            return json
        }
        guard let cipher = self.loginKeyCipher, let sealedJson = cipher.seal(json), cipher.open(sealedJson) == json else {
            return nil
        }
        return sealedJson
    }
    
    private func setLoginTokens(list: [Data]) {
        var data = self.loginTokensBytes(list, sealed: self.sealsLoginKeys)
        if data == nil && self.sealsLoginKeys {
            Logger.shared.log("LoginKeys", "sealing the login tokens failed, written in plaintext")
            data = self.loginTokensBytes(list, sealed: false)
        }
        if let data = data {
            if let _ = try? waitingForHeldFile({ try data.write(to: URL(fileURLWithPath: self.loginTokensPath), options: [.atomic]) }) {
            }
        }
    }
    
    private func beforeCommit() {
        if self.currentAtomicStateUpdated {
            self.syncAtomicStateToFile()
        }
        
        if !self.currentRecordOperations.isEmpty || !self.currentMetadataOperations.isEmpty {
            for (view, pipe) in self.recordsViews.copyItems() {
                if view.replay(operations: self.currentRecordOperations, metadataOperations: self.currentMetadataOperations) {
                    pipe.putNext(AccountRecordsView<Types>(view))
                }
            }
        }
        
        if !self.currentUpdatedSharedDataKeys.isEmpty {
            for (view, pipe) in self.sharedDataViews.copyItems() {
                if view.replay(accountManagerImpl: self, updatedKeys: self.currentUpdatedSharedDataKeys) {
                    pipe.putNext(AccountSharedDataView<Types>(view))
                }
            }
        }
        
        if !self.currentUpdatedNoticeEntryKeys.isEmpty {
            for (view, pipe) in self.noticeEntryViews.copyItems() {
                if view.replay(accountManagerImpl: self, updatedKeys: self.currentUpdatedNoticeEntryKeys) {
                    pipe.putNext(NoticeEntryView(view))
                }
            }
        }
        
        if let data = self.currentUpdatedAccessChallengeData {
            for (view, pipe) in self.accessChallengeDataViews.copyItems() {
                if view.replay(updatedData: data) {
                    pipe.putNext(AccessChallengeDataView(view))
                }
            }
        }
        
        self.currentRecordOperations.removeAll()
        self.currentMetadataOperations.removeAll()
        self.currentUpdatedSharedDataKeys.removeAll()
        self.currentUpdatedNoticeEntryKeys.removeAll()
        self.currentUpdatedAccessChallengeData = nil
        self.currentAtomicStateUpdated = false
        
        for table in self.tables {
            table.beforeCommit()
        }
    }
    
    fileprivate func accountRecords() -> Signal<AccountRecordsView<Types>, NoError> {
        return self.transaction(ignoreDisabled: false, { transaction -> Signal<AccountRecordsView<Types>, NoError> in
            return self.accountRecordsInternal(transaction: transaction)
        })
        |> switchToLatest
    }

    fileprivate func _internalAccountRecordsSync() -> AccountRecordsView<Types> {
        let mutableView = MutableAccountRecordsView<Types>(getRecords: {
            return self.currentAtomicState.records.map { $0.1 }
        }, currentId: self.currentAtomicState.currentRecordId, currentAuth: self.currentAtomicState.currentAuthRecord)
        return AccountRecordsView<Types>(mutableView)
    }
    
    fileprivate func sharedData(keys: Set<ValueBoxKey>) -> Signal<AccountSharedDataView<Types>, NoError> {
        return self.transaction(ignoreDisabled: false, { transaction -> Signal<AccountSharedDataView<Types>, NoError> in
            return self.sharedDataInternal(transaction: transaction, keys: keys)
        })
        |> switchToLatest
    }
    
    fileprivate func noticeEntry(key: NoticeEntryKey) -> Signal<NoticeEntryView<Types>, NoError> {
        return self.transaction(ignoreDisabled: false, { transaction -> Signal<NoticeEntryView<Types>, NoError> in
            return self.noticeEntryInternal(transaction: transaction, key: key)
        })
        |> switchToLatest
    }
    
    fileprivate func accessChallengeData() -> Signal<AccessChallengeDataView, NoError> {
        return self.transaction(ignoreDisabled: false, { transaction -> Signal<AccessChallengeDataView, NoError> in
            return self.accessChallengeDataInternal(transaction: transaction)
        })
        |> switchToLatest
    }
    
    private func accountRecordsInternal(transaction: AccountManagerModifier<Types>) -> Signal<AccountRecordsView<Types>, NoError> {
        assert(self.queue.isCurrent())
        let mutableView = MutableAccountRecordsView<Types>(getRecords: {
            return self.currentAtomicState.records.map { $0.1 }
        }, currentId: self.currentAtomicState.currentRecordId, currentAuth: self.currentAtomicState.currentAuthRecord)
        
        let queue = self.queue
        return Signal { [weak self] subscriber in
            guard let strongSelf = self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let pipe = ValuePipe<AccountRecordsView<Types>>()
            let index = strongSelf.recordsViews.add((mutableView, pipe))
            
            subscriber.putNext(AccountRecordsView<Types>(mutableView))
            let pipeDisposable = pipe.signal().start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable {
                pipeDisposable.dispose()
                queue.async {
                    if let strongSelf = self {
                        strongSelf.recordsViews.remove(index)
                    }
                }
            }
        }
    }
    
    private func sharedDataInternal(transaction: AccountManagerModifier<Types>, keys: Set<ValueBoxKey>) -> Signal<AccountSharedDataView<Types>, NoError> {
        let mutableView = MutableAccountSharedDataView<Types>(accountManagerImpl: self, keys: keys)

        let queue = self.queue
        return Signal { [weak self] subscriber in
            guard let strongSelf = self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let pipe = ValuePipe<AccountSharedDataView<Types>>()
            let index = strongSelf.sharedDataViews.add((mutableView, pipe))

            subscriber.putNext(AccountSharedDataView<Types>(mutableView))
            let pipeDisposable = pipe.signal().start(next: { next in
                subscriber.putNext(next)
            })

            return ActionDisposable {
                pipeDisposable.dispose()
                queue.async {
                    if let strongSelf = self {
                        strongSelf.sharedDataViews.remove(index)
                    }
                }
            }
        }
    }
    
    private func noticeEntryInternal(transaction: AccountManagerModifier<Types>, key: NoticeEntryKey) -> Signal<NoticeEntryView<Types>, NoError> {
        let mutableView = MutableNoticeEntryView<Types>(accountManagerImpl: self, key: key)
        
        let queue = self.queue
        return Signal { [weak self] subscriber in
            guard let strongSelf = self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let pipe = ValuePipe<NoticeEntryView<Types>>()
            let index = strongSelf.noticeEntryViews.add((mutableView, pipe))
            
            subscriber.putNext(NoticeEntryView(mutableView))
            let pipeDisposable = pipe.signal().start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable {
                pipeDisposable.dispose()
                queue.async {
                    if let strongSelf = self {
                        strongSelf.noticeEntryViews.remove(index)
                    }
                }
            }
        }
    }
    
    private func accessChallengeDataInternal(transaction: AccountManagerModifier<Types>) -> Signal<AccessChallengeDataView, NoError> {
        let mutableView = MutableAccessChallengeDataView(data: transaction.getAccessChallengeData())
        
        let queue = self.queue
        return Signal { [weak self] subscriber in
            guard let strongSelf = self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let pipe = ValuePipe<AccessChallengeDataView>()
            let index = strongSelf.accessChallengeDataViews.add((mutableView, pipe))
            
            subscriber.putNext(AccessChallengeDataView(mutableView))
            let pipeDisposable = pipe.signal().start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable {
                pipeDisposable.dispose()
                queue.async {
                    if let strongSelf = self {
                        strongSelf.accessChallengeDataViews.remove(index)
                    }
                }
            }
        }
    }
    
    fileprivate func currentAccountRecord(allocateIfNotExists: Bool) -> Signal<(AccountRecordId, [Types.Attribute])?, NoError> {
        return self.transaction(ignoreDisabled: false, { transaction -> Signal<(AccountRecordId, [Types.Attribute])?, NoError> in
            let current = transaction.getCurrent()
            if let _ = current {
            } else if allocateIfNotExists {
                let id = generateAccountRecordId()
                transaction.setCurrentId(id)
                transaction.updateRecord(id, { _ in
                    return AccountRecord(id: id, attributes: [], temporarySessionId: nil)
                })
            } else {
                return .single(nil)
            }
            
            let signal = self.accountRecordsInternal(transaction: transaction)
            |> map { view -> (AccountRecordId, [Types.Attribute])? in
                if let currentRecord = view.currentRecord {
                    return (currentRecord.id, currentRecord.attributes)
                } else {
                    return nil
                }
            }
            
            return signal
        })
        |> switchToLatest
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            if let lhs = lhs, let rhs = rhs {
                if lhs.0 != rhs.0 {
                    return false
                }
                if lhs.1.count != rhs.1.count {
                    return false
                }
                for i in 0 ..< lhs.1.count {
                    if !lhs.1[i].isEqual(to: rhs.1[i]) {
                        return false
                    }
                }
                return true
            } else if (lhs != nil) != (rhs != nil) {
                return false
            } else {
                return true
            }
        })
    }
    
    func allocatedTemporaryAccountId() -> Signal<AccountRecordId, NoError> {
        let temporarySessionId = self.temporarySessionId
        return self.transaction(ignoreDisabled: false, { transaction -> Signal<AccountRecordId, NoError> in
            
            let id = generateAccountRecordId()
            transaction.updateRecord(id, { _ in
                return AccountRecord(id: id, attributes: [], temporarySessionId: temporarySessionId)
            })
            
            return .single(id)
        })
        |> switchToLatest
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs == rhs
        })
    }
}

private let accountManagerQueue = Queue()

public final class AccountManager<Types: AccountManagerTypes> {
    public let basePath: String
    public let mediaBox: MediaBox
    private let queue: Queue
    private let impl: QueueLocalObject<AccountManagerImpl<Types>>
    public let temporarySessionId: Int64

    public static var sharedQueue: Queue {
        return accountManagerQueue
    }
    
    /// The app's account records, or nil when they cannot be read (see the implementation).
    public static func getCurrentRecords(basePath: String) -> (records: [AccountRecord<Types.Attribute>], currentId: AccountRecordId?)? {
        return AccountManagerImpl<Types>.getCurrentRecords(basePath: basePath)
    }
    
    /// `loginKeyCipher` opens the sealed copies of the login keys in `atomic-state` and `login-tokens`; without it a sealed
    /// copy reads as absent and is written back as it was. `sealsLoginKeys` seals the copies this manager writes anew
    /// (`setLoginKeysSealed` changes it and rewrites the others).
    public init(basePath: String, isTemporary: Bool, isReadOnly: Bool, useCaches: Bool, removeDatabaseOnError: Bool, accessChallenge: AccountManagerAccessChallenge, encryptionParameters: ValueBoxEncryptionParameters? = nil, loginKeyCipher: LoginKeyCipher? = nil, sealsLoginKeys: Bool = false) {
        self.queue = accountManagerQueue
        self.basePath = basePath
        var temporarySessionId: Int64 = 0
        arc4random_buf(&temporarySessionId, 8)
        self.temporarySessionId = temporarySessionId
        let queue = self.queue
        let mediaBox = MediaBox(basePath: basePath + "/media", isMainProcess: removeDatabaseOnError)
        self.mediaBox = mediaBox
        let canCreateMediaKey = !isReadOnly && !isTemporary && encryptionParameters != nil
        self.impl = QueueLocalObject(queue: queue, generate: {
            if let value = AccountManagerImpl<Types>(queue: queue, basePath: basePath, isTemporary: isTemporary, isReadOnly: isReadOnly, useCaches: useCaches, removeDatabaseOnError: removeDatabaseOnError, temporarySessionId: temporarySessionId, accessChallenge: accessChallenge, encryptionParameters: encryptionParameters, loginKeyCipher: loginKeyCipher, sealsLoginKeys: sealsLoginKeys) {
                if let key = value.mediaEncryptionKey(canCreate: canCreateMediaKey) {
                    mediaBox.configureEncryption(key: key)
                }
                return value
            } else {
                postboxLogSync()
                preconditionFailure()
            }
        })
        if MediaBox.encryptsNewMediaByDefault {
            queue.sync {
            }
        }
    }
    
    private init(basePath: String, queue: Queue, temporarySessionId: Int64, removeDatabaseOnError: Bool, impl: AccountManagerImpl<Types>, mediaEncryptionKey: MediaBoxEncryptionKey?) {
        self.queue = queue
        self.basePath = basePath
        self.temporarySessionId = temporarySessionId
        self.impl = QueueLocalObject(queue: queue, generate: {
            return impl
        })
        self.mediaBox = MediaBox(basePath: basePath + "/media", isMainProcess: removeDatabaseOnError)
        if let mediaEncryptionKey = mediaEncryptionKey {
            self.mediaBox.configureEncryption(key: mediaEncryptionKey)
        }
    }
    
    public static func openReadOnly(basePath: String, useCaches: Bool, removeDatabaseOnError: Bool, accessChallenge: AccountManagerAccessChallenge, encryptionParameters: ValueBoxEncryptionParameters? = nil) -> AccountManager<Types>? {
        let queue = accountManagerQueue
        var temporarySessionId: Int64 = 0
        arc4random_buf(&temporarySessionId, 8)
        var impl: AccountManagerImpl<Types>?
        var mediaEncryptionKey: MediaBoxEncryptionKey?
        queue.sync {
            impl = AccountManagerImpl<Types>(queue: queue, basePath: basePath, isTemporary: false, isReadOnly: true, useCaches: useCaches, removeDatabaseOnError: removeDatabaseOnError, temporarySessionId: temporarySessionId, accessChallenge: accessChallenge, encryptionParameters: encryptionParameters, failGracefully: true)
            mediaEncryptionKey = impl?.mediaEncryptionKey(canCreate: false)
        }
        guard let impl = impl else {
            postboxLog("AccountManager: the read-only account manager at \(basePath) is unavailable")
            return nil
        }
        return AccountManager<Types>(basePath: basePath, queue: queue, temporarySessionId: temporarySessionId, removeDatabaseOnError: removeDatabaseOnError, impl: impl, mediaEncryptionKey: mediaEncryptionKey)
    }
    
    public func releaseMemory() {
        self.impl.with { impl in
            impl.releaseMemory()
        }
    }

    public func transaction<T>(ignoreDisabled: Bool = false, _ f: @escaping (AccountManagerModifier<Types>) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.transaction(ignoreDisabled: ignoreDisabled, f).start(next: { next in
                    subscriber.putNext(next)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }

    public func _internalTestPasscodeMigration(
        _ legacy: PostboxAccessChallengeData,
        prepare: @escaping (_ commitAndCrash: () throws -> Never) throws -> Never,
        crash: @escaping () throws -> Never
    ) -> Signal<Never, Error> {
        return Signal { subscriber in
            self.impl.with { impl in
                do {
                    try impl.testPasscodeMigration(legacy, prepare: prepare, crash: crash)
                } catch {
                    subscriber.putError(error)
                }
            }
            return EmptyDisposable
        }
    }
    
    public func accountRecords() -> Signal<AccountRecordsView<Types>, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.accountRecords().start(next: { next in
                    subscriber.putNext(next)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }

    public func _internalAccountRecordsSync() -> AccountRecordsView<Types> {
        var result: AccountRecordsView<Types>?
        self.impl.syncWith { impl in
            result = impl._internalAccountRecordsSync()
        }
        return result!
    }
    
    public func sharedData(keys: Set<ValueBoxKey>) -> Signal<AccountSharedDataView<Types>, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.sharedData(keys: keys).start(next: { next in
                    subscriber.putNext(next)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
    
    public func noticeEntry(key: NoticeEntryKey) -> Signal<NoticeEntryView<Types>, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.noticeEntry(key: key).start(next: { next in
                    subscriber.putNext(next)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
    
    public func accessChallengeData() -> Signal<AccessChallengeDataView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.accessChallengeData().start(next: { next in
                    subscriber.putNext(next)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
    
    public func currentAccountRecord(allocateIfNotExists: Bool) -> Signal<(AccountRecordId, [Types.Attribute])?, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.currentAccountRecord(allocateIfNotExists: allocateIfNotExists).start(next: { next in
                    subscriber.putNext(next)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
    
    public func allocatedTemporaryAccountId() -> Signal<AccountRecordId, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.allocatedTemporaryAccountId().start(next: { next in
                    subscriber.putNext(next)
                }, completed: {
                    subscriber.putCompletion()
                }))
            }
            return disposable
        }
    }
}

/// What `setLoginKeysSealed` does with one backup copy.
private enum LoginKeyCopyAction {
    case keep
    case keepUnopened
    case rewrite(AccountBackupData)
}

extension AccountManagerImpl where Types.Attribute == TelegramAccountRecordAttribute {
    /// Judged by the form the copy was decoded in (`stored`). A copy made in memory (`stored` nil) was written in whatever
    /// form held then, so it is rewritten.
    private func loginKeyCopyAction(_ backup: AccountBackupDataAttribute, sealed: Bool) -> LoginKeyCopyAction {
        switch backup.stored {
        case .none:
            if let data = backup.data {
                return .rewrite(data)
            }
            return .keep
        case .plain:
            if sealed, let data = backup.data {
                return .rewrite(data)
            }
            return .keep
        case .sealed:
            guard let data = backup.data else {
                return .keepUnopened
            }
            return sealed ? .keep : .rewrite(data)
        case .unreadable:
            return .keepUnopened
        }
    }

    /// The copy in the requested form, carrying the bytes it is written as: encoded and decoded again with this
    /// manager's cipher, and only if it opens to the same data in that form. nil when it does not (a failed seal, or
    /// no cipher to seal with).
    private func rewrittenLoginKeyCopy(_ data: AccountBackupData, sealed: Bool) -> AccountBackupDataAttribute? {
        let encoder = AccountManagerImpl<Types>.atomicStateEncoder(cipher: self.loginKeyCipher, seals: sealed)
        let decoder = AccountManagerImpl<Types>.atomicStateDecoder(cipher: self.loginKeyCipher)
        guard let encoded = try? encoder.encode(AccountBackupDataAttribute(data: data)), let decoded = try? decoder.decode(AccountBackupDataAttribute.self, from: encoded) else {
            return nil
        }
        guard decoded.data == data, decoded.stored != nil, decoded.isSealed == sealed else {
            return nil
        }
        return decoded
    }

    fileprivate func setLoginKeysSealed(_ sealed: Bool) -> LoginKeysRewrite {
        assert(self.queue.isCurrent())
        self.sealsLoginKeys = sealed

        let previousRecords = self.currentAtomicState.records
        var rewrittenCopies = 0
        var keptUnopened = 0
        var failedCopies = 0
        for (id, record) in self.currentAtomicState.records {
            var attributes = record.attributes
            var changed = false
            for i in 0 ..< attributes.count {
                guard case let .backupData(backup) = attributes[i] else {
                    continue
                }
                switch self.loginKeyCopyAction(backup, sealed: sealed) {
                case .keep:
                    break
                case .keepUnopened:
                    keptUnopened += 1
                case let .rewrite(data):
                    if let rewritten = self.rewrittenLoginKeyCopy(data, sealed: sealed) {
                        attributes[i] = .backupData(rewritten)
                        changed = true
                        rewrittenCopies += 1
                    } else {
                        failedCopies += 1
                    }
                }
            }
            if changed {
                // In place: the records' equality cannot see a change of form, so this is not an `updateRecord`.
                self.currentAtomicState.records[id] = AccountRecord(id: record.id, attributes: attributes, temporarySessionId: record.temporarySessionId)
            }
        }
        if rewrittenCopies != 0 {
            // Not `syncAtomicStateToFile`, which traps on a failed write: this rewrite is optional and runs at launch, so
            // a full disk must not become a crash at every launch. The copies stay as they were, in memory as on disk.
            let encoded = try? AccountManagerImpl<Types>.atomicStateEncoder(cipher: self.loginKeyCipher, seals: self.sealsLoginKeys).encode(self.currentAtomicState)
            let written = encoded.flatMap { try? $0.write(to: URL(fileURLWithPath: self.atomicStatePath), options: [.atomic]) } != nil
            if !written {
                self.currentAtomicState.records = previousRecords
                Logger.shared.log("LoginKeys", "\(sealed ? "sealed" : "plain"): \(encoded == nil ? "encoding" : "writing") atomic-state failed, \(rewrittenCopies) copies kept as they were")
                rewrittenCopies = 0
            }
        }

        var loginTokens = false
        var tokensState: String
        switch self.readLoginTokensFile() {
        case .missing:
            tokensState = "missing"
        case .unopened:
            tokensState = "kept unopened"
        case let .plain(list):
            tokensState = "plain"
            if sealed {
                if let data = self.loginTokensBytes(list, sealed: true) {
                    loginTokens = (try? data.write(to: URL(fileURLWithPath: self.loginTokensPath), options: [.atomic])) != nil
                    tokensState = loginTokens ? "sealed" : "plain, the write failed"
                } else {
                    tokensState = "plain, sealing failed"
                }
            }
        case let .sealed(list):
            tokensState = "sealed"
            if !sealed {
                if let data = self.loginTokensBytes(list, sealed: false) {
                    loginTokens = (try? data.write(to: URL(fileURLWithPath: self.loginTokensPath), options: [.atomic])) != nil
                    tokensState = loginTokens ? "unsealed" : "sealed, the write failed"
                } else {
                    tokensState = "sealed, encoding failed"
                }
            }
        }

        Logger.shared.log("LoginKeys", "\(sealed ? "sealed" : "plain"): \(rewrittenCopies) copies rewritten, \(keptUnopened) kept unopened, \(failedCopies) not rewritten (no cipher or a failed seal); login tokens \(tokensState)")
        return LoginKeysRewrite(records: rewrittenCopies, keptUnopened: keptUnopened, loginTokens: loginTokens)
    }
}

extension AccountManager where Types.Attribute == TelegramAccountRecordAttribute {
    /// Sets the form for later writes and rewrites, in one atomic write each, every record copy and the login tokens not
    /// already in it. A copy it cannot open is kept as it is, and so is a `login-tokens` file it cannot read. A write that
    /// fails (a full disk) is logged, never a crash: that file and its copies stay as they were, and count as not rewritten.
    public func setLoginKeysSealed(_ sealed: Bool) -> Signal<LoginKeysRewrite, NoError> {
        return Signal { subscriber in
            self.impl.with { impl in
                subscriber.putNext(impl.setLoginKeysSealed(sealed))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
}
