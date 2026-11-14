import Foundation
import XCTest
import SwiftSignalKit
import sqlcipher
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
}
