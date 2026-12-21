import Foundation
import XCTest
import SwiftSignalKit
import sqlcipher
import CommonCrypto
@testable import Postbox

final class SqliteValueBoxKeyRotationTests: XCTestCase {
    private var queue: Queue!
    private var rootPath: String!
    private var openedBoxes: [SqliteValueBox] = []
    private var observedPaths: [String] = []

    private func observe(_ basePath: String, _ observer: ((SqliteValueBoxReencryptionStep) -> Bool)?) {
        let databasePath = basePath + "/db_sqlite"
        self.observedPaths.append(databasePath)
        SqliteValueBox.setReencryptionStepObserver(databasePath: databasePath, observer)
    }

    private let table = ValueBoxTable(id: 1000, keyType: .int64, compactValuesOnCreation: false)
    private let fullTextTable = ValueBoxFullTextTable(id: 2000)
    private let rowCount: Int64 = 300

    override func setUp() {
        super.setUp()
        self.queue = Queue(name: "SqliteValueBoxKeyRotationTests")
        self.rootPath = NSTemporaryDirectory() + "SqliteValueBoxKeyRotationTests-" + UUID().uuidString
        try! FileManager.default.createDirectory(atPath: self.rootPath, withIntermediateDirectories: true)
        if ProcessInfo.processInfo.environment["POSTBOX_TEST_LOG"] != nil {
            setPostboxLogger({ print("postbox: \($0)") }, sync: {})
        }
    }

    override func tearDown() {
        for path in self.observedPaths {
            SqliteValueBox.setReencryptionStepObserver(databasePath: path, nil)
            SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: path, nil)
        }
        self.observedPaths.removeAll()
        self.closeAll()
        let _ = try? FileManager.default.removeItem(atPath: self.rootPath)
        super.tearDown()
    }

    private func closeAll() {
        self.queue.sync {
            for box in self.openedBoxes {
                box.internalClose()
            }
            self.openedBoxes.removeAll()
        }
    }

    private func newBasePath(_ name: String = UUID().uuidString) -> String {
        return self.rootPath + "/" + name
    }

    private func parameters(_ seed: UInt8, previous: UInt8? = nil, force: Bool = true) -> ValueBoxEncryptionParameters {
        var previousParameters: ValueBoxEncryptionParameters.Previous?
        if let previous = previous {
            previousParameters = ValueBoxEncryptionParameters.Previous(key: ValueBoxEncryptionParameters.Key(data: Data(repeating: previous, count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: previous &+ 1, count: 16))!)
        }
        return ValueBoxEncryptionParameters(forceEncryptionIfNoSet: force, key: ValueBoxEncryptionParameters.Key(data: Data(repeating: seed, count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: seed &+ 1, count: 16))!, previous: previousParameters)
    }

    private func open(_ basePath: String, isTemporary: Bool = false, isReadOnly: Bool = false, removeDatabaseOnError: Bool = true, encryptionParameters: ValueBoxEncryptionParameters?) -> SqliteValueBox? {
        var result: SqliteValueBox?
        self.queue.sync {
            result = SqliteValueBox(basePath: basePath, queue: self.queue, isTemporary: isTemporary, isReadOnly: isReadOnly, useCaches: false, removeDatabaseOnError: removeDatabaseOnError, encryptionParameters: encryptionParameters, upgradeProgress: { _ in })
            if let result = result {
                self.openedBoxes.append(result)
            }
        }
        return result
    }

    private func close(_ box: SqliteValueBox?) {
        guard let box = box else {
            return
        }
        self.queue.sync {
            box.internalClose()
        }
    }

    private func key(_ value: Int64) -> ValueBoxKey {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: value)
        return key
    }

    private func value(_ index: Int64) -> Data {
        return Data((0 ..< 64).map { UInt8(truncatingIfNeeded: Int64($0) &* 31 &+ index) })
    }

    private func populate(_ box: SqliteValueBox, from: Int64 = 1) {
        self.queue.sync {
            box.begin()
            for index in from ..< from + self.rowCount {
                box.set(self.table, key: self.key(index), value: MemoryBuffer(data: self.value(index)))
            }
            box.fullTextSet(self.fullTextTable, collectionId: "c", itemId: "item\(from)", contents: "rotation keeps search \(from)", tags: "")
            box.commit()
        }
    }

    private func createDatabase(_ basePath: String, encryptionParameters: ValueBoxEncryptionParameters?) {
        let box = self.open(basePath, encryptionParameters: encryptionParameters)
        XCTAssertNotNil(box)
        self.populate(box!)
        self.close(box)
    }

    private func assertIntact(_ box: SqliteValueBox?, from: Int64 = 1, file: StaticString = #filePath, line: UInt = #line) {
        guard let box = box else {
            XCTFail("the database did not open", file: file, line: line)
            return
        }
        var missing = 0
        var matches: [String] = []
        self.queue.sync {
            box.begin()
            for index in from ..< from + self.rowCount {
                if let buffer = box.get(self.table, key: self.key(index)) {
                    if Data(bytes: buffer.memory, count: buffer.length) != self.value(index) {
                        missing += 1
                    }
                } else {
                    missing += 1
                }
            }
            box.fullTextMatch(self.fullTextTable, collectionId: "c", query: "rotation", tags: nil, values: { _, itemId in
                matches.append(itemId)
                return true
            })
            box.commit()
        }
        XCTAssertEqual(missing, 0, "every row survives", file: file, line: line)
        XCTAssertTrue(matches.contains("item\(from)"), "the full-text index survives", file: file, line: line)
    }

    private func state(_ basePath: String, _ parameters: ValueBoxEncryptionParameters) -> ValueBoxDatabaseKeyState {
        return SqliteValueBox.probeDatabaseKeyState(basePath: basePath, encryptionParameters: parameters)
    }

    private func snapshot(_ basePath: String, into target: String) {
        try! FileManager.default.copyItem(atPath: basePath, toPath: target)
    }

    func testOwnerOpensWithThePreviousKeyAndReencryptsToTheCurrentOne() {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: self.parameters(0x11))

        let rotated = self.open(basePath, encryptionParameters: self.parameters(0x22, previous: 0x11))
        self.assertIntact(rotated)
        self.close(rotated)

        XCTAssertEqual(self.state(basePath, self.parameters(0x22, previous: 0x11)), .current)
        XCTAssertEqual(self.state(basePath, self.parameters(0x11)), .unreadable, "the old key no longer opens the file")
        XCTAssertFalse(FileManager.default.fileExists(atPath: SqliteValueBox.reencryptionDirectoryPath(databasePath: basePath + "/db_sqlite")))

        let header = try! FileHandle(forReadingFrom: URL(fileURLWithPath: basePath + "/db_sqlite")).readData(ofLength: 16)
        XCTAssertEqual(header, Data("SQLite format 3\0".utf8), "the file keeps Postbox's 32-byte plaintext header")

        self.assertIntact(self.open(basePath, encryptionParameters: self.parameters(0x22)))
    }

    func testNonOwnersOpenWithThePreviousKeyAndNeverRewrite() {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: self.parameters(0x11))
        let before = try! Data(contentsOf: URL(fileURLWithPath: basePath + "/db_sqlite"))

        let readOnly = self.open(basePath, isTemporary: true, isReadOnly: true, encryptionParameters: self.parameters(0x22, previous: 0x11, force: false))
        self.assertIntact(readOnly)
        self.close(readOnly)

        let temporary = self.open(basePath, isTemporary: true, isReadOnly: false, encryptionParameters: self.parameters(0x22, previous: 0x11))
        self.assertIntact(temporary)
        self.close(temporary)

        let notOwning = self.open(basePath, removeDatabaseOnError: false, encryptionParameters: self.parameters(0x22, previous: 0x11))
        self.assertIntact(notOwning)
        self.close(notOwning)

        XCTAssertEqual(self.state(basePath, self.parameters(0x22, previous: 0x11)), .previous)
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: basePath + "/db_sqlite")).prefix(4096), before.prefix(4096))
    }

    func testNeitherKeyKeepsTodaysBehaviour() {
        let nonOwnerPath = self.newBasePath()
        self.createDatabase(nonOwnerPath, encryptionParameters: self.parameters(0x11))
        XCTAssertNil(self.open(nonOwnerPath, isTemporary: true, isReadOnly: true, encryptionParameters: self.parameters(0x22, previous: 0x33)))
        XCTAssertEqual(self.state(nonOwnerPath, self.parameters(0x11)), .current, "a non-owner never touches the file")

        let ownerPath = self.newBasePath()
        self.createDatabase(ownerPath, encryptionParameters: self.parameters(0x11))
        let owner = self.open(ownerPath, encryptionParameters: self.parameters(0x22, previous: 0x33))
        XCTAssertNotNil(owner)
        var row: ReadBuffer?
        self.queue.sync {
            owner!.begin()
            row = owner!.get(self.table, key: self.key(1))
            owner!.commit()
        }
        XCTAssertNil(row, "with neither key the owner recreates the database, as before")
    }

    private func runCrashSnapshots(source: ValueBoxEncryptionParameters?, sourceState: ValueBoxDatabaseKeyState, uncleanSource: Bool) {
        let basePath = self.newBasePath("crash-db")
        if uncleanSource {
            let writer = self.open(basePath, encryptionParameters: source)
            self.populate(writer!)
            self.snapshot(basePath, into: self.newBasePath("crash-db-unclean"))
            self.close(writer)
            try! FileManager.default.removeItem(atPath: basePath)
            try! FileManager.default.moveItem(atPath: self.newBasePath("crash-db-unclean"), toPath: basePath)
            XCTAssertGreaterThan((try? FileManager.default.attributesOfItem(atPath: basePath + "/db_sqlite-wal")[.size] as? NSNumber)?.intValue ?? 0, 0, "the source carries committed frames only in its WAL")
        } else {
            self.createDatabase(basePath, encryptionParameters: source)
        }

        let target = self.parameters(0x22, previous: 0x11)
        var steps: [SqliteValueBoxReencryptionStep] = []
        self.observe(basePath, { step in
            steps.append(step)
            self.snapshot(basePath, into: self.newBasePath("snapshot-\(step.rawValue)"))
            return true
        })
        let migrated = self.open(basePath, encryptionParameters: target)
        self.observe(basePath, nil)
        self.assertIntact(migrated)
        self.close(migrated)
        XCTAssertEqual(steps, SqliteValueBoxReencryptionStep.allCases)

        for step in SqliteValueBoxReencryptionStep.allCases {
            let snapshotPath = self.newBasePath("snapshot-\(step.rawValue)")
            let state = self.state(snapshotPath, target)
            XCTAssertTrue(state == sourceState || state == .current, "a crash after \(step.rawValue) leaves a database that opens with the old or the new key, found \(state)")
            if step == .renamed || step == .sourceClosed || step == .cleanedUp {
                XCTAssertEqual(state, .current, "after the rename the file is the new one (\(step.rawValue))")
            } else {
                XCTAssertEqual(state, sourceState, "before the rename the file is the old one (\(step.rawValue))")
            }
            let reopened = self.open(snapshotPath, encryptionParameters: target)
            self.assertIntact(reopened)
            self.close(reopened)
            XCTAssertEqual(self.state(snapshotPath, target), .current, "the next launch finishes the migration (\(step.rawValue))")
            XCTAssertFalse(FileManager.default.fileExists(atPath: SqliteValueBox.reencryptionDirectoryPath(databasePath: snapshotPath + "/db_sqlite")), "the interrupted export is cleaned up (\(step.rawValue))")
        }
    }

    func testACrashAtAnyStepOfAKeyRotationLeavesTheOldOrTheNewDatabase() {
        self.runCrashSnapshots(source: self.parameters(0x11), sourceState: .previous, uncleanSource: false)
    }

    func testACrashAtAnyStepOfAKeyRotationWithAnUncheckpointedWalLosesNothing() {
        self.runCrashSnapshots(source: self.parameters(0x11), sourceState: .previous, uncleanSource: true)
    }

    func testACrashAtAnyStepOfEncryptingAPlaintextDatabaseLeavesTheOldOrTheNewDatabase() {
        self.runCrashSnapshots(source: nil, sourceState: .plaintext, uncleanSource: false)
    }

    func testACrashAtAnyStepOfEncryptingAPlaintextDatabaseWithAnUncheckpointedWalLosesNothing() {
        self.runCrashSnapshots(source: nil, sourceState: .plaintext, uncleanSource: true)
    }

    func testAFailureAtAnyStepKeepsTheDatabaseUsableAndTheNextOpenFinishes() {
        for (index, failingStep) in SqliteValueBoxReencryptionStep.allCases.enumerated() {
            for source in [self.parameters(0x11), nil] {
                let basePath = self.newBasePath("failure-\(index)-\(source == nil ? "plaintext" : "keyed")")
                self.createDatabase(basePath, encryptionParameters: source)
                let target = self.parameters(0x22, previous: 0x11)

                self.observe(basePath, { step in
                    return step != failingStep
                })
                let box = self.open(basePath, encryptionParameters: target)
                self.observe(basePath, nil)
                self.assertIntact(box)
                self.populate(box!, from: 1000)
                self.close(box)

                let renamed = SqliteValueBoxReencryptionStep.allCases.firstIndex(of: .renamed)!
                let expected: ValueBoxDatabaseKeyState = index >= renamed ? .current : (source == nil ? .plaintext : .previous)
                XCTAssertEqual(self.state(basePath, target), expected, "a failure at \(failingStep.rawValue) keeps a database the session could use")
                XCTAssertFalse(FileManager.default.fileExists(atPath: SqliteValueBox.reencryptionDirectoryPath(databasePath: basePath + "/db_sqlite")))

                let next = self.open(basePath, encryptionParameters: target)
                self.assertIntact(next)
                self.assertIntact(next, from: 1000)
                self.close(next)
                XCTAssertEqual(self.state(basePath, target), .current)
            }
        }
    }

    func testReencryptionNeverRunsWhileAnotherConnectionHasTheDatabaseOpen() {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: self.parameters(0x11))
        let reader = self.open(basePath, isTemporary: true, isReadOnly: true, encryptionParameters: self.parameters(0x22, previous: 0x11, force: false))
        self.assertIntact(reader)

        let result = SqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: self.parameters(0x22, previous: 0x11))
        guard case .failed(from: .previous, reason: _) = result else {
            XCTFail("expected the migration to wait for the other connection, got \(result)")
            return
        }
        XCTAssertEqual(self.state(basePath, self.parameters(0x22, previous: 0x11)), .previous)
        self.assertIntact(reader)
        self.close(reader)

        XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: self.parameters(0x22, previous: 0x11)), .migrated(from: .previous))
        self.assertIntact(self.open(basePath, encryptionParameters: self.parameters(0x22)))
    }

    func testProbeAndMigrateHelpers() {
        let rotation = self.parameters(0x22, previous: 0x11)

        let missingPath = self.newBasePath()
        XCTAssertEqual(self.state(missingPath, rotation), .missing)
        XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: missingPath, encryptionParameters: rotation), .missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingPath + "/db_sqlite"))

        let plaintextPath = self.newBasePath()
        self.createDatabase(plaintextPath, encryptionParameters: nil)
        XCTAssertEqual(self.state(plaintextPath, rotation), .plaintext)
        XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: plaintextPath, encryptionParameters: self.parameters(0x22, previous: 0x11, force: false)), .plaintextKept)
        XCTAssertEqual(self.state(plaintextPath, rotation), .plaintext)
        XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: plaintextPath, encryptionParameters: rotation), .migrated(from: .plaintext))
        XCTAssertEqual(self.state(plaintextPath, rotation), .current)
        self.assertIntact(self.open(plaintextPath, encryptionParameters: self.parameters(0x22)))
        self.closeAll()

        let previousPath = self.newBasePath()
        self.createDatabase(previousPath, encryptionParameters: self.parameters(0x11))
        XCTAssertEqual(self.state(previousPath, rotation), .previous)
        XCTAssertEqual(self.state(previousPath, self.parameters(0x11)), .current)
        XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: previousPath, encryptionParameters: rotation), .migrated(from: .previous))
        XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: previousPath, encryptionParameters: rotation), .alreadyCurrent)
        self.assertIntact(self.open(previousPath, encryptionParameters: self.parameters(0x22)))
        self.closeAll()

        let foreignPath = self.newBasePath()
        self.createDatabase(foreignPath, encryptionParameters: self.parameters(0x33))
        let before = try! Data(contentsOf: URL(fileURLWithPath: foreignPath + "/db_sqlite"))
        XCTAssertEqual(self.state(foreignPath, rotation), .unreadable)
        XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: foreignPath, encryptionParameters: rotation), .unreadable)
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: foreignPath + "/db_sqlite")), before, "an unreadable database is never touched")
        self.assertIntact(self.open(foreignPath, encryptionParameters: self.parameters(0x33)))
    }

    func testAFailedMigrationLeavesTheDatabaseInWalMode() {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: self.parameters(0x11))
        let walHeader = Data([2, 2])
        func header() -> Data {
            return try! Data(contentsOf: URL(fileURLWithPath: basePath + "/db_sqlite")).subdata(in: 18 ..< 20)
        }
        XCTAssertEqual(header(), walHeader)

        self.observe(basePath, { step in
            return step != .exported
        })
        let result = SqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: self.parameters(0x22, previous: 0x11))
        self.observe(basePath, nil)
        guard case .failed(from: .previous, reason: _) = result else {
            XCTFail("expected the injected failure, got \(result)")
            return
        }
        XCTAssertEqual(header(), walHeader, "read-only openers expect a WAL database, so a failed migration switches it back")
        self.assertIntact(self.open(basePath, isTemporary: true, isReadOnly: true, encryptionParameters: self.parameters(0x22, previous: 0x11, force: false)))
    }

    private func countRows(_ box: SqliteValueBox?, queue: Queue) -> Int {
        guard let box = box else {
            return 0
        }
        var rows = 0
        queue.sync {
            box.begin()
            for index in 1 ... self.rowCount {
                if box.get(self.table, key: self.key(index)) != nil {
                    rows += 1
                }
            }
            box.commit()
            box.internalClose()
        }
        return rows
    }

    private func startOwnerOpen(_ basePath: String, queue: Queue, parameters: ValueBoxEncryptionParameters, done: DispatchSemaphore, result: @escaping (SqliteValueBox?) -> Void) {
        DispatchQueue.global().async {
            queue.sync {
                result(SqliteValueBox(basePath: basePath, queue: queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: parameters, upgradeProgress: { _ in }))
            }
            done.signal()
        }
    }

    private func raceOwnerOpen(againstMigrationHolding holdTime: Double) -> (rows: Int, result: ValueBoxDatabaseMigrationResult) {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: self.parameters(0x11))
        let ownerQueue = Queue(name: "SqliteValueBoxKeyRotationTests.owner")
        var ownerBox: SqliteValueBox?
        let ownerDone = DispatchSemaphore(value: 0)
        var started = false
        self.observe(basePath, { step in
            if step == .exclusive && !started {
                started = true
                self.startOwnerOpen(basePath, queue: ownerQueue, parameters: self.parameters(0x22, previous: 0x11), done: ownerDone, result: { ownerBox = $0 })
                Thread.sleep(forTimeInterval: holdTime)
            }
            return true
        })
        let result = SqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: self.parameters(0x22, previous: 0x11))
        ownerDone.wait()
        let rows = self.countRows(ownerBox, queue: ownerQueue)
        ownerQueue.sync {
            ownerBox = nil
        }
        return (rows, result)
    }

    func testOwnerOpenStraddlingAConcurrentKeyRotation() {
        let (rows, result) = self.raceOwnerOpen(againstMigrationHolding: 0.3)
        XCTAssertEqual(result, .migrated(from: .previous))
        XCTAssertEqual(rows, Int(self.rowCount), "the owner keeps every row")
    }

    func testOwnerOpenWaitsForAReencryptionThatHoldsTheDatabaseLongerThanTheBusyTimeout() {
        let (rows, result) = self.raceOwnerOpen(againstMigrationHolding: 11.0)
        XCTAssertEqual(result, .migrated(from: .previous))
        XCTAssertEqual(rows, Int(self.rowCount), "the owner waits for the reencryption instead of failing on a busy database")
    }

    func testOwnerOpenOfAFileReplacedUnderItsHandleNeverRecreatesTheDatabase() {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: self.parameters(0x11))
        var logLines: [String] = []
        let logLock = NSLock()
        setPostboxLogger({ line in
            logLock.lock()
            logLines.append(line)
            logLock.unlock()
        }, sync: {})
        defer {
            setPostboxLogger({ _ in }, sync: {})
        }
        let ownerQueue = Queue(name: "SqliteValueBoxKeyRotationTests.owner")
        var ownerBox: SqliteValueBox?
        let ownerDone = DispatchSemaphore(value: 0)
        var started = false
        self.observe(basePath, { step in
            if step == .exclusive && !started {
                started = true
                self.startOwnerOpen(basePath, queue: ownerQueue, parameters: self.parameters(0x22, previous: 0x11), done: ownerDone, result: { ownerBox = $0 })
                Thread.sleep(forTimeInterval: 0.3)
            }
            return true
        })
        let target = self.parameters(0x22, previous: 0x11)
        let outcome = SqliteValueBox.reencryptDatabaseFile(databasePath: basePath + "/db_sqlite", sourceHexKey: SqliteValueBox.cipherHexKey(key: self.parameters(0x11).key, salt: self.parameters(0x11).salt), target: target)
        ownerDone.wait()
        XCTAssertEqual(outcome, .reencrypted)
        XCTAssertEqual(self.countRows(ownerBox, queue: ownerQueue), Int(self.rowCount), "an owner that opened the old file before the rename keeps the reencrypted database")
        ownerQueue.sync {
            ownerBox = nil
        }
        logLock.lock()
        let replaced = logLines.contains(where: { $0.contains("replaced while opening") })
        logLock.unlock()
        XCTAssertTrue(replaced, "the owner's first handle was on the file the rename replaced")
        XCTAssertEqual(self.state(basePath, target), .current)
    }

    func testAStaleHandleReportsThatItsFileWasReplaced() {
        let directory = self.newBasePath()
        try! FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = directory + "/db_sqlite"
        let other = directory + "/other"
        let first = Database(path, readOnly: false)!
        XCTAssertTrue(first.execute("CREATE TABLE t (x)"))
        let replacement = Database(other, readOnly: false)!
        XCTAssertTrue(replacement.execute("CREATE TABLE u (y)"))
        XCTAssertTrue(SqliteValueBox.closeConnection(replacement))
        let stale = Database(path, readOnly: false)!
        XCTAssertFalse(SqliteValueBox.hasMoved(stale))
        XCTAssertTrue(SqliteValueBox.closeConnection(first))
        XCTAssertEqual(Darwin.rename(other, path), 0)
        XCTAssertTrue(SqliteValueBox.hasMoved(stale))
        XCTAssertTrue(SqliteValueBox.closeConnection(stale))
    }

    func testBinaryAndWithoutRowidTablesSurviveRotation() {
        let basePath = self.newBasePath()
        let binary = ValueBoxTable(id: 1001, keyType: .binary, compactValuesOnCreation: false)
        let compact = ValueBoxTable(id: 1002, keyType: .binary, compactValuesOnCreation: true)
        func binaryKey(_ index: Int) -> ValueBoxKey {
            let key = ValueBoxKey(length: 12)
            key.setInt64(0, value: Int64(index))
            key.setInt32(8, value: Int32(index))
            return key
        }
        let writer = self.open(basePath, encryptionParameters: self.parameters(0x11))!
        self.queue.sync {
            writer.begin()
            for index in 1 ... 200 {
                writer.set(binary, key: binaryKey(index), value: MemoryBuffer(data: Data(repeating: UInt8(index & 0xff), count: 100)))
                writer.set(compact, key: binaryKey(index), value: MemoryBuffer(data: Data(repeating: UInt8(index & 0xff), count: 100)))
            }
            writer.commit()
        }
        self.close(writer)
        let reader = self.open(basePath, encryptionParameters: self.parameters(0x22, previous: 0x11))!
        var rows = 0
        self.queue.sync {
            reader.begin()
            for index in 1 ... 200 {
                if reader.get(binary, key: binaryKey(index)) != nil {
                    rows += 1
                }
                if reader.get(compact, key: binaryKey(index)) != nil {
                    rows += 1
                }
            }
            reader.commit()
        }
        self.close(reader)
        XCTAssertEqual(rows, 400)
        XCTAssertEqual(self.state(basePath, self.parameters(0x22, previous: 0x11)), .current)
    }

    func testAnEmptyDatabaseIsKeyedDirectlyWithoutAnExport() {
        let basePath = self.newBasePath()
        var steps: [SqliteValueBoxReencryptionStep] = []
        self.observe(basePath, { step in
            steps.append(step)
            return true
        })
        let box = self.open(basePath, encryptionParameters: self.parameters(0x22))
        self.populate(box!)
        self.close(box)
        XCTAssertEqual(steps, [], "a new database needs no export")
        XCTAssertEqual(self.state(basePath, self.parameters(0x22)), .current)
        let header = try! FileHandle(forReadingFrom: URL(fileURLWithPath: basePath + "/db_sqlite")).readData(ofLength: 16)
        XCTAssertEqual(header, Data("SQLite format 3\0".utf8))
        self.assertIntact(self.open(basePath, encryptionParameters: self.parameters(0x22)))
    }

    func testAnExportThatLostRowsIsNeverInstalled() {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: self.parameters(0x11))
        let target = self.parameters(0x22, previous: 0x11)
        let exportPath = SqliteValueBox.reencryptionDirectoryPath(databasePath: basePath + "/db_sqlite") + "/db_sqlite"
        self.observe(basePath, { step in
            if step == .exported, case let .success(export) = SqliteValueBox.openCipherConnection(path: exportPath, readOnly: false, hexKey: SqliteValueBox.cipherHexKey(key: target.key, salt: target.salt)) {
                XCTAssertTrue(export.execute("DELETE FROM t1000 WHERE key = 1"))
                XCTAssertTrue(SqliteValueBox.closeConnection(export))
            }
            return true
        })
        let result = SqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: target)
        self.observe(basePath, nil)
        guard case .failed(from: .previous, reason: _) = result else {
            XCTFail("an export that lost a row must not replace the database, got \(result)")
            return
        }
        XCTAssertEqual(self.state(basePath, target), .previous)
        self.assertIntact(self.open(basePath, encryptionParameters: self.parameters(0x11)))
    }

    func testReadOnlyConnectionsOpenADatabaseLeftInRollbackMode() {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: self.parameters(0x11))
        guard case let .success(database) = SqliteValueBox.openCipherConnection(path: basePath + "/db_sqlite", readOnly: false, hexKey: SqliteValueBox.cipherHexKey(key: self.parameters(0x11).key, salt: self.parameters(0x11).salt)) else {
            XCTFail()
            return
        }
        XCTAssertTrue(database.execute("PRAGMA journal_mode=DELETE"))
        XCTAssertTrue(SqliteValueBox.closeConnection(database))
        self.assertIntact(self.open(basePath, isTemporary: true, isReadOnly: true, encryptionParameters: self.parameters(0x22, previous: 0x11, force: false)))
    }

    func testLowDiskSpaceSkipsTheReencryptionWithoutTouchingTheDatabase() {
        for source in [self.parameters(0x11), nil] {
            let basePath = self.newBasePath()
            self.createDatabase(basePath, encryptionParameters: source)
            let sourceState: ValueBoxDatabaseKeyState = source == nil ? .plaintext : .previous
            let target = self.parameters(0x22, previous: 0x11)
            let databaseSize = try! FileManager.default.attributesOfItem(atPath: basePath + "/db_sqlite")[.size] as! NSNumber
            var steps: [SqliteValueBoxReencryptionStep] = []
            self.observe(basePath, { step in
                steps.append(step)
                return true
            })
            SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: basePath + "/db_sqlite", {
                return databaseSize.int64Value + 32 * 1024 * 1024
            })

            let box = self.open(basePath, encryptionParameters: target)
            self.assertIntact(box)
            self.close(box)
            XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: target), .failed(from: sourceState, reason: SqliteValueBox.lowDiskSpaceFailureReason))
            XCTAssertEqual(steps, [], "nothing is exported without room for the copy")
            XCTAssertEqual(self.state(basePath, target), sourceState)
            XCTAssertFalse(FileManager.default.fileExists(atPath: SqliteValueBox.reencryptionDirectoryPath(databasePath: basePath + "/db_sqlite")))

            SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: basePath + "/db_sqlite", {
                return databaseSize.int64Value + 128 * 1024 * 1024
            })
            XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: target), .migrated(from: sourceState))
            self.assertIntact(self.open(basePath, encryptionParameters: self.parameters(0x22)))
        }
    }

    func testAFileThatIsNotADatabaseIsUnreadableAndKeepsTodaysPolicy() {
        let ownerPath = self.newBasePath()
        try! FileManager.default.createDirectory(atPath: ownerPath, withIntermediateDirectories: true)
        let garbage = Data("not a databas".utf8)
        try! garbage.write(to: URL(fileURLWithPath: ownerPath + "/db_sqlite"))
        let rotation = self.parameters(0x22, previous: 0x11)
        XCTAssertEqual(self.state(ownerPath, rotation), .unreadable)
        XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: ownerPath, encryptionParameters: rotation), .unreadable)
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: ownerPath + "/db_sqlite")), garbage)

        XCTAssertNil(self.open(ownerPath, isTemporary: true, isReadOnly: true, encryptionParameters: self.parameters(0x22, previous: 0x11, force: false)))
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: ownerPath + "/db_sqlite")), garbage, "a non-owner never touches the file")

        let owner = self.open(ownerPath, encryptionParameters: rotation)
        XCTAssertNotNil(owner, "the owner recreates a file that is not a database, as before")
        self.populate(owner!)
        self.close(owner)
        XCTAssertEqual(self.state(ownerPath, rotation), .current)
    }

    private func rawConnection(_ basePath: String, _ parameters: ValueBoxEncryptionParameters) -> Database {
        guard case let .success(database) = SqliteValueBox.openCipherConnection(path: basePath + "/db_sqlite", readOnly: false, hexKey: SqliteValueBox.cipherHexKey(key: parameters.key, salt: parameters.salt)) else {
            preconditionFailure()
        }
        return database
    }

    func testKeyProbeReportsTheResultCodeOfEveryKeyWithoutWriting() {
        let rotation = self.parameters(0x22, previous: 0x11)
        XCTAssertTrue(SqliteValueBox.isKeyMismatchCode(SQLITE_NOTADB))
        for code in [SQLITE_OK, SQLITE_CORRUPT, SQLITE_READONLY, SQLITE_IOERR, SQLITE_IOERR | (2 << 8), SQLITE_BUSY, SQLITE_CANTOPEN, SQLITE_ERROR] {
            XCTAssertFalse(SqliteValueBox.isKeyMismatchCode(code), "\(code) is not a key mismatch")
        }

        let missingPath = self.newBasePath()
        XCTAssertEqual(SqliteValueBox.probeDatabaseKeyCodes(basePath: missingPath, encryptionParameters: rotation), ValueBoxDatabaseKeyProbe(state: .missing, plaintextCode: nil, currentKeyCode: nil, previousKeyCode: nil))

        let garbagePath = self.newBasePath()
        try! FileManager.default.createDirectory(atPath: garbagePath, withIntermediateDirectories: true)
        let garbage = Data("not a databas".utf8)
        try! garbage.write(to: URL(fileURLWithPath: garbagePath + "/db_sqlite"))
        XCTAssertEqual(SqliteValueBox.probeDatabaseKeyCodes(basePath: garbagePath, encryptionParameters: rotation), ValueBoxDatabaseKeyProbe(state: .unreadable, plaintextCode: SQLITE_NOTADB, currentKeyCode: SQLITE_NOTADB, previousKeyCode: SQLITE_NOTADB))
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: garbagePath + "/db_sqlite")), garbage)

        let previousPath = self.newBasePath()
        self.createDatabase(previousPath, encryptionParameters: self.parameters(0x11))
        let previousBefore = try! Data(contentsOf: URL(fileURLWithPath: previousPath + "/db_sqlite"))
        let previous = SqliteValueBox.probeDatabaseKeyCodes(basePath: previousPath, encryptionParameters: rotation)
        XCTAssertEqual(previous.state, .previous)
        XCTAssertNotEqual(previous.plaintextCode, SQLITE_OK)
        XCTAssertEqual(previous.currentKeyCode, SQLITE_NOTADB)
        XCTAssertEqual(previous.previousKeyCode, SQLITE_OK)
        XCTAssertEqual(previous.state, self.state(previousPath, rotation))
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: previousPath + "/db_sqlite")), previousBefore, "probing never writes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: previousPath + "/db_sqlite-wal"), "the probe reads the main file only and creates no WAL")
        XCTAssertFalse(FileManager.default.fileExists(atPath: previousPath + "/db_sqlite-shm"))

        let corruptPath = self.newBasePath()
        self.createDatabase(corruptPath, encryptionParameters: self.parameters(0x11))
        let corrupting = self.rawConnection(corruptPath, self.parameters(0x11))
        for statement in ["PRAGMA writable_schema=ON", "UPDATE sqlite_master SET sql='CREATE TABLE broken(' WHERE type='table'", "PRAGMA writable_schema=OFF"] {
            XCTAssertTrue(corrupting.execute(statement), statement)
        }
        XCTAssertTrue(SqliteValueBox.closeConnection(corrupting))
        let corruptBefore = try! Data(contentsOf: URL(fileURLWithPath: corruptPath + "/db_sqlite"))
        let corrupt = SqliteValueBox.probeDatabaseKeyCodes(basePath: corruptPath, encryptionParameters: rotation)
        XCTAssertEqual(corrupt.state, .unreadable)
        XCTAssertEqual(corrupt.currentKeyCode, SQLITE_NOTADB)
        XCTAssertEqual(corrupt.previousKeyCode.map { $0 & 0xff }, SQLITE_CORRUPT)
        XCTAssertFalse(SqliteValueBox.isKeyMismatchCode(corrupt.previousKeyCode!), "a damaged database is not a key mismatch")
        XCTAssertFalse(SqliteValueBox.isTransientResultCode(corrupt.previousKeyCode!))
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: corruptPath + "/db_sqlite")), corruptBefore)

        let busyPath = self.newBasePath()
        self.createDatabase(busyPath, encryptionParameters: self.parameters(0x11))
        let holder = self.rawConnection(busyPath, self.parameters(0x11))
        XCTAssertTrue(holder.execute("PRAGMA journal_mode=DELETE"))
        XCTAssertTrue(holder.execute("PRAGMA locking_mode=EXCLUSIVE"))
        XCTAssertTrue(holder.execute("BEGIN EXCLUSIVE"))
        let busyStart = CFAbsoluteTimeGetCurrent()
        let busy = SqliteValueBox.probeDatabaseKeyCodes(basePath: busyPath, encryptionParameters: rotation)
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - busyStart, 2.0, "the main file is read without waiting for locks")
        XCTAssertEqual(busy.state, .previous)
        XCTAssertEqual(busy.currentKeyCode, SQLITE_NOTADB)
        XCTAssertEqual(busy.previousKeyCode, SQLITE_OK)
        XCTAssertTrue(SqliteValueBox.isTransientResultCode(SQLITE_BUSY))
        XCTAssertTrue(holder.execute("COMMIT"))
        XCTAssertTrue(SqliteValueBox.closeConnection(holder))
        XCTAssertEqual(SqliteValueBox.probeDatabaseKeyCodes(basePath: busyPath, encryptionParameters: rotation).state, .previous)
    }

    private func walLength(_ basePath: String) -> Int {
        return (try? FileManager.default.attributesOfItem(atPath: basePath + "/db_sqlite-wal")[.size] as? NSNumber)?.intValue ?? 0
    }

    private func assertKeyCodes(_ basePath: String, file: StaticString = #filePath, line: UInt = #line) {
        let wrong = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: self.parameters(0x22, previous: 0x33))
        XCTAssertEqual(wrong.state, .unreadable, file: file, line: line)
        XCTAssertEqual(wrong.currentKeyCode, SQLITE_NOTADB, "a wrong key is a key mismatch whatever the WAL holds", file: file, line: line)
        XCTAssertEqual(wrong.previousKeyCode, SQLITE_NOTADB, file: file, line: line)
        XCTAssertTrue(wrong.currentKeyCode.map { SqliteValueBox.isKeyMismatchCode($0) } ?? false, file: file, line: line)
        let wrongWithoutPrevious = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: self.parameters(0x22))
        XCTAssertEqual(wrongWithoutPrevious, ValueBoxDatabaseKeyProbe(state: .unreadable, plaintextCode: wrongWithoutPrevious.plaintextCode, currentKeyCode: SQLITE_NOTADB, previousKeyCode: nil), file: file, line: line)
        let previous = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: self.parameters(0x22, previous: 0x11))
        XCTAssertEqual(previous.state, .previous, file: file, line: line)
        XCTAssertEqual(previous.currentKeyCode, SQLITE_NOTADB, file: file, line: line)
        XCTAssertEqual(previous.previousKeyCode, SQLITE_OK, file: file, line: line)
        let current = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: self.parameters(0x11))
        XCTAssertEqual(current.state, .current, file: file, line: line)
        XCTAssertEqual(current.currentKeyCode, SQLITE_OK, file: file, line: line)
    }

    func testKeyProbeChecksEveryKeyAgainstTheMainFileWhateverTheWalHolds() {
        for target in [16 * 1024, 1024 * 1024] {
            let basePath = self.newBasePath()
            let owner = self.open(basePath, encryptionParameters: self.parameters(0x11))!
            var next: Int64 = 1
            while self.walLength(basePath) < target {
                self.queue.sync {
                    owner.begin()
                    for _ in 0 ..< 50 {
                        owner.set(self.table, key: self.key(next), value: MemoryBuffer(data: Data(repeating: UInt8(truncatingIfNeeded: next), count: 512)))
                        next += 1
                    }
                    owner.commit()
                }
            }

            self.assertKeyCodes(basePath)

            let crashed = self.newBasePath()
            self.snapshot(basePath, into: crashed)
            self.close(owner)
            let crashedWal = self.walLength(crashed)
            XCTAssertGreaterThanOrEqual(crashedWal, target)
            let crashedMain = try! Data(contentsOf: URL(fileURLWithPath: crashed + "/db_sqlite"))
            self.assertKeyCodes(crashed)
            XCTAssertEqual(self.walLength(crashed), crashedWal, "probing leaves a crash-left WAL as it is")
            XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: crashed + "/db_sqlite")), crashedMain)

            let walOnly = self.newBasePath()
            try! FileManager.default.createDirectory(atPath: walOnly, withIntermediateDirectories: true)
            XCTAssertTrue(FileManager.default.createFile(atPath: walOnly + "/db_sqlite", contents: Data()))
            try! FileManager.default.copyItem(atPath: crashed + "/db_sqlite-wal", toPath: walOnly + "/db_sqlite-wal")
            XCTAssertEqual(SqliteValueBox.probeDatabaseKeyCodes(basePath: walOnly, encryptionParameters: self.parameters(0x22, previous: 0x11)), ValueBoxDatabaseKeyProbe(state: .unavailable(SQLITE_EMPTY), plaintextCode: SQLITE_EMPTY, currentKeyCode: SQLITE_EMPTY, previousKeyCode: SQLITE_EMPTY), "a main file without its first page gives no verdict")

            XCTAssertEqual(self.walLength(basePath), 0)
            self.assertKeyCodes(basePath)

            let reopened = self.open(crashed, encryptionParameters: self.parameters(0x11))
            var rows = 0
            self.queue.sync {
                reopened!.begin()
                for index in 1 ..< next {
                    if reopened!.get(self.table, key: self.key(index)) != nil {
                        rows += 1
                    }
                }
                reopened!.commit()
            }
            XCTAssertEqual(rows, Int(next - 1), "the right key still reads every row the WAL holds")
            self.close(reopened)
        }
    }

    private func fastestProbe(_ basePath: String, _ parameters: ValueBoxEncryptionParameters) -> (ValueBoxDatabaseKeyProbe, Double) {
        var best = Double.greatestFiniteMagnitude
        var result = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: parameters)
        for _ in 0 ..< 5 {
            let start = CFAbsoluteTimeGetCurrent()
            result = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: parameters)
            best = min(best, CFAbsoluteTimeGetCurrent() - start)
        }
        return (result, best)
    }

    func testKeyProbesOfAQuietDatabaseNeverWait() {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: self.parameters(0x11))
        let garbagePath = self.newBasePath()
        try! FileManager.default.createDirectory(atPath: garbagePath, withIntermediateDirectories: true)
        try! Data("not a databas".utf8).write(to: URL(fileURLWithPath: garbagePath + "/db_sqlite"))

        let (current, currentTime) = self.fastestProbe(basePath, self.parameters(0x11))
        let (rotating, rotatingTime) = self.fastestProbe(basePath, self.parameters(0x22, previous: 0x11))
        let (wrong, wrongTime) = self.fastestProbe(basePath, self.parameters(0x22, previous: 0x33))
        let (garbage, garbageTime) = self.fastestProbe(garbagePath, self.parameters(0x22, previous: 0x33))
        print("KEY-PROBE-TIMING current=\(Int(currentTime * 1000000))us rotating=\(Int(rotatingTime * 1000000))us wrong=\(Int(wrongTime * 1000000))us garbage=\(Int(garbageTime * 1000000))us")

        XCTAssertEqual(current.state, .current)
        XCTAssertEqual(rotating.state, .previous)
        XCTAssertEqual(wrong, ValueBoxDatabaseKeyProbe(state: .unreadable, plaintextCode: wrong.plaintextCode, currentKeyCode: SQLITE_NOTADB, previousKeyCode: SQLITE_NOTADB))
        XCTAssertEqual(garbage, ValueBoxDatabaseKeyProbe(state: .unreadable, plaintextCode: garbage.plaintextCode, currentKeyCode: SQLITE_NOTADB, previousKeyCode: SQLITE_NOTADB))
        XCTAssertLessThan(currentTime, 0.030, "a probe that finds the current key does not sleep")
        XCTAssertLessThan(rotatingTime, 0.060, "a rotating probe does not sleep")
        XCTAssertLessThan(wrongTime, 0.060, "identical page 1 bytes failing twice are a verdict, not a retry")
        XCTAssertLessThan(garbageTime, 0.060)
    }

    func testACrashTornMainPageOneIsNotAKeyMismatchWhileTheWalHoldsIt() {
        let basePath = self.newBasePath()
        let owner = self.open(basePath, encryptionParameters: self.parameters(0x11))!
        func write(from: Int64, count: Int64) {
            self.queue.sync {
                owner.begin()
                for index in from ..< from + count {
                    owner.set(self.table, key: self.key(index), value: MemoryBuffer(data: Data(repeating: UInt8(truncatingIfNeeded: index), count: 200)))
                }
                owner.commit()
            }
        }
        write(from: 1, count: 1500)
        self.queue.sync {
            owner.checkpoint()
        }
        write(from: 1501, count: 1500)
        let crashed = self.newBasePath()
        self.snapshot(basePath, into: crashed)
        self.close(owner)
        XCTAssertGreaterThan(self.walLength(crashed), 0)

        let handle = FileHandle(forUpdatingAtPath: crashed + "/db_sqlite")!
        handle.seek(toFileOffset: 2048)
        handle.write(Data(repeating: 0xa5, count: 2048))
        handle.synchronizeFile()
        handle.closeFile()

        let rotating = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: self.parameters(0x22, previous: 0x11))
        XCTAssertEqual(rotating.state, .previous, "the WAL still holds page 1, so the previous key reads the database")
        XCTAssertEqual(rotating.currentKeyCode, SQLITE_NOTADB)
        XCTAssertEqual(rotating.previousKeyCode, SQLITE_OK)
        XCTAssertFalse(SqliteValueBox.isKeyMismatchCode(rotating.previousKeyCode!))
        XCTAssertEqual(SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: self.parameters(0x11)).state, .current)
        let wrong = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: self.parameters(0x22, previous: 0x33))
        XCTAssertEqual(wrong.state, .unreadable)
        XCTAssertEqual(wrong.currentKeyCode, SQLITE_NOTADB, "a wrong key never reads through the WAL")
        XCTAssertEqual(wrong.previousKeyCode, SQLITE_NOTADB)

        let noWal = self.newBasePath()
        try! FileManager.default.createDirectory(atPath: noWal, withIntermediateDirectories: true)
        try! FileManager.default.copyItem(atPath: crashed + "/db_sqlite", toPath: noWal + "/db_sqlite")
        XCTAssertEqual(SqliteValueBox.probeDatabaseKeyCodes(basePath: noWal, encryptionParameters: self.parameters(0x11)).currentKeyCode, SQLITE_NOTADB, "with no copy of page 1 left no key opens the file")

        let reader = self.open(crashed, isTemporary: true, isReadOnly: true, encryptionParameters: self.parameters(0x11, force: false))
        var rows = 0
        self.queue.sync {
            reader?.begin()
            for index in 1 ... 3000 {
                if reader?.get(self.table, key: self.key(Int64(index))) != nil {
                    rows += 1
                }
            }
            reader?.commit()
        }
        XCTAssertEqual(rows, 3000, "the database the probe called readable really is")
    }

    private func lastWalFrame(of page: UInt32, _ basePath: String) -> Data? {
        let wal = try! Data(contentsOf: URL(fileURLWithPath: basePath + "/db_sqlite-wal"))
        var offset = 32
        var found: Data?
        while offset + 24 + 4096 <= wal.count {
            let number = wal.subdata(in: offset ..< offset + 4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            if number == page {
                found = wal.subdata(in: offset + 24 ..< offset + 24 + 4096)
            }
            offset += 24 + 4096
        }
        return found
    }

    private func partiallyCheckpointedDatabase(encryptionParameters: ValueBoxEncryptionParameters?) -> (path: String, rows: Int64) {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: encryptionParameters)
        let owner = self.open(basePath, encryptionParameters: encryptionParameters)!
        var next = self.rowCount + 1
        for table in 0 ..< 40 {
            self.queue.sync {
                owner.begin()
                owner.set(ValueBoxTable(id: Int32(3000 + table), keyType: .int64, compactValuesOnCreation: false), key: self.key(1), value: MemoryBuffer(data: self.value(Int64(table))))
                for _ in 0 ..< 40 {
                    owner.set(self.table, key: self.key(next), value: MemoryBuffer(data: Data(repeating: UInt8(truncatingIfNeeded: next), count: 1000)))
                    next += 1
                }
                owner.commit()
            }
        }
        let crashed = self.newBasePath()
        self.snapshot(basePath, into: crashed)
        self.close(owner)
        XCTAssertGreaterThan(self.walLength(crashed), 0)
        guard let pageOne = self.lastWalFrame(of: 1, crashed) else {
            XCTFail("page 1 is not in the WAL")
            return (crashed, next - 1)
        }
        let handle = FileHandle(forUpdatingAtPath: crashed + "/db_sqlite")!
        handle.seek(toFileOffset: 0)
        handle.write(pageOne)
        handle.synchronizeFile()
        handle.closeFile()
        return (crashed, next - 1)
    }

    private func countRows(_ box: SqliteValueBox?, _ rows: Int64) -> Int {
        var count = 0
        self.queue.sync {
            box?.begin()
            for index in 1 ... rows {
                if box?.get(self.table, key: self.key(index)) != nil {
                    count += 1
                }
            }
            box?.commit()
        }
        return count
    }

    func testAPartialCheckpointLeftByACrashStillReadsWithItsKeyThroughTheWal() {
        let (crashed, rows) = self.partiallyCheckpointedDatabase(encryptionParameters: self.parameters(0x11))
        let databasePath = crashed + "/db_sqlite"
        XCTAssertNotEqual(SqliteValueBox.probeMainFileCode(databasePath: databasePath, hexKey: SqliteValueBox.cipherHexKey(key: self.parameters(0x11).key, salt: self.parameters(0x11).salt)), SQLITE_OK, "the main file alone no longer reads: its page 1 was checkpointed and the pages after it were not")
        XCTAssertEqual(SqliteValueBox.probePageOneCode(databasePath: databasePath, hexKey: SqliteValueBox.cipherHexKey(key: self.parameters(0x11).key, salt: self.parameters(0x11).salt)), SQLITE_OK)
        let mainBefore = try! Data(contentsOf: URL(fileURLWithPath: databasePath))
        let walBefore = try! Data(contentsOf: URL(fileURLWithPath: databasePath + "-wal"))

        let current = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: self.parameters(0x11))
        XCTAssertEqual(current.state, .current)
        XCTAssertEqual(current.currentKeyCode, SQLITE_OK)
        let rotating = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: self.parameters(0x22, previous: 0x11))
        XCTAssertEqual(rotating.state, .previous)
        XCTAssertEqual(rotating.currentKeyCode, SQLITE_NOTADB)
        XCTAssertEqual(rotating.previousKeyCode, SQLITE_OK)
        let wrong = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: self.parameters(0x22, previous: 0x33))
        XCTAssertEqual(wrong, ValueBoxDatabaseKeyProbe(state: .unreadable, plaintextCode: wrong.plaintextCode, currentKeyCode: SQLITE_NOTADB, previousKeyCode: SQLITE_NOTADB), "a wrong key never reads through the WAL")
        XCTAssertNotEqual(wrong.plaintextCode, SQLITE_OK)
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: databasePath)), mainBefore, "probing never writes")
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: databasePath + "-wal")), walBefore)

        let noWal = self.newBasePath()
        try! FileManager.default.createDirectory(atPath: noWal, withIntermediateDirectories: true)
        try! FileManager.default.copyItem(atPath: databasePath, toPath: noWal + "/db_sqlite")
        let damaged = SqliteValueBox.probeDatabaseKeyCodes(basePath: noWal, encryptionParameters: self.parameters(0x11))
        XCTAssertEqual(damaged.state, .unreadable, "with no WAL left the file really is damaged")
        XCTAssertEqual(damaged.currentKeyCode.map { $0 & 0xff }, SQLITE_CORRUPT)
        XCTAssertFalse(SqliteValueBox.isKeyMismatchCode(damaged.currentKeyCode!))

        XCTAssertEqual(SqliteValueBox.migrateDatabaseEncryption(basePath: crashed, encryptionParameters: self.parameters(0x22, previous: 0x11)), .migrated(from: .previous))
        XCTAssertEqual(self.state(crashed, self.parameters(0x22)), .current)
        let reopened = self.open(crashed, encryptionParameters: self.parameters(0x22))
        XCTAssertEqual(self.countRows(reopened, rows), Int(rows), "every row the WAL held survives the migration")
        self.close(reopened)
    }

    func testAPartiallyCheckpointedPlaintextDatabaseIsStillPlaintext() {
        let (crashed, rows) = self.partiallyCheckpointedDatabase(encryptionParameters: nil)
        let databasePath = crashed + "/db_sqlite"
        XCTAssertNotEqual(SqliteValueBox.probeMainFileCode(databasePath: databasePath, hexKey: nil), SQLITE_OK, "the main file alone no longer reads")
        let mainBefore = try! Data(contentsOf: URL(fileURLWithPath: databasePath))
        let walBefore = try! Data(contentsOf: URL(fileURLWithPath: databasePath + "-wal"))

        let probe = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: self.parameters(0x22, previous: 0x11))
        XCTAssertEqual(probe.state, .plaintext)
        XCTAssertEqual(probe.plaintextCode, SQLITE_OK)
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: databasePath)), mainBefore, "probing never writes")
        XCTAssertEqual(try! Data(contentsOf: URL(fileURLWithPath: databasePath + "-wal")), walBefore)

        let noWal = self.newBasePath()
        try! FileManager.default.createDirectory(atPath: noWal, withIntermediateDirectories: true)
        try! FileManager.default.copyItem(atPath: databasePath, toPath: noWal + "/db_sqlite")
        XCTAssertEqual(self.state(noWal, self.parameters(0x22)), .unreadable)

        let encryptedPath = self.newBasePath()
        self.createDatabase(encryptedPath, encryptionParameters: self.parameters(0x11))
        let writer = self.open(encryptedPath, encryptionParameters: self.parameters(0x11))!
        self.populate(writer, from: 1000)
        XCTAssertGreaterThan(self.walLength(encryptedPath), 0)
        XCTAssertEqual(SqliteValueBox.probeDatabaseKeyCodes(basePath: encryptedPath, encryptionParameters: self.parameters(0x22, previous: 0x33)).state, .unreadable, "an encrypted database with a WAL never reads without its key")
        self.close(writer)

        let reopened = self.open(crashed, encryptionParameters: nil)
        XCTAssertEqual(self.countRows(reopened, rows), Int(rows))
        self.close(reopened)
    }

    func testReadOnlyConnectionsOpenPlaintextAndEncryptedDatabasesWhenNotForcing() {
        let plaintextPath = self.newBasePath()
        self.createDatabase(plaintextPath, encryptionParameters: nil)
        self.assertIntact(self.open(plaintextPath, isReadOnly: true, encryptionParameters: self.parameters(0x22, force: false)))
        XCTAssertNil(self.open(plaintextPath, isReadOnly: true, encryptionParameters: self.parameters(0x22, force: true)), "a forcing non-owner still refuses, as before")
        XCTAssertEqual(self.state(plaintextPath, self.parameters(0x22)), .plaintext)

        let encryptedPath = self.newBasePath()
        self.createDatabase(encryptedPath, encryptionParameters: self.parameters(0x22))
        self.assertIntact(self.open(encryptedPath, isReadOnly: true, encryptionParameters: self.parameters(0x22, force: false)))
    }

    private func sha256(_ basePath: String) -> Data {
        let data = try! Data(contentsOf: URL(fileURLWithPath: basePath + "/db_sqlite"))
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { buffer in
            _ = CC_SHA256(buffer.baseAddress, CC_LONG(data.count), &digest)
        }
        return Data(digest)
    }

    func testAReencryptionReportsProgressBeforeItsExport() {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: nil)
        let parameters = self.parameters(0x22)
        XCTAssertEqual(self.state(basePath, parameters), .plaintext)

        var calls: [Float] = []
        var stateAtTheCall: ValueBoxDatabaseKeyState?
        var zeroBytesAtTheCall = false
        var box: SqliteValueBox?
        self.queue.sync {
            box = SqliteValueBox(basePath: basePath, queue: self.queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: parameters, upgradeProgress: { progress in
                if calls.isEmpty {
                    stateAtTheCall = self.state(basePath, parameters)
                    let bytes = try! FileHandle(forReadingFrom: URL(fileURLWithPath: basePath + "/db_sqlite")).readData(ofLength: 92)
                    zeroBytesAtTheCall = bytes.count == 92 && bytes[72 ..< 92].allSatisfy { $0 == 0 }
                }
                calls.append(progress)
            })
            if let box = box {
                self.openedBoxes.append(box)
            }
        }
        self.assertIntact(box)
        self.close(box)

        XCTAssertEqual(calls, [0.0], "one progress call, before the export")
        XCTAssertEqual(stateAtTheCall, .plaintext, "the file was still plaintext at the call")
        XCTAssertTrue(zeroBytesAtTheCall, "bytes 72..<92 are zero only in a plaintext file")
        XCTAssertEqual(self.state(basePath, parameters), .current, "and encrypted after the open")
    }

    private func extensionConfigurations() -> [(isTemporary: Bool, removeDatabaseOnError: Bool)] {
        return [(false, false), (true, true)]
    }

    func testAnExtensionsOpensNeverRewriteAPlaintextDatabase() {
        for configuration in self.extensionConfigurations() {
            let basePath = self.newBasePath()
            self.createDatabase(basePath, encryptionParameters: nil)
            let before = self.sha256(basePath)
            let box = self.open(basePath, isTemporary: configuration.isTemporary, isReadOnly: false, removeDatabaseOnError: configuration.removeDatabaseOnError, encryptionParameters: self.parameters(0x22, force: false))
            self.assertIntact(box)
            self.close(box)
            XCTAssertEqual(self.sha256(basePath), before, "temporary: \(configuration.isTemporary)")
            XCTAssertEqual(self.state(basePath, self.parameters(0x22)), .plaintext)
        }
    }

    func testAnExtensionsOpensWithAWrongKeyNeverDeleteTheDatabase() {
        for configuration in self.extensionConfigurations() {
            let basePath = self.newBasePath()
            self.createDatabase(basePath, encryptionParameters: self.parameters(0x11))
            let before = self.sha256(basePath)
            XCTAssertNil(self.open(basePath, isTemporary: configuration.isTemporary, isReadOnly: false, removeDatabaseOnError: configuration.removeDatabaseOnError, encryptionParameters: self.parameters(0x44, force: false)), "temporary: \(configuration.isTemporary)")
            XCTAssertEqual(self.sha256(basePath), before, "temporary: \(configuration.isTemporary)")
            XCTAssertEqual(self.state(basePath, self.parameters(0x11)), .current)
        }
    }
}
