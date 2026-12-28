import Darwin
import Foundation
@testable import Postbox

func databaseChecks(_ op: [Any], _ directory: String) -> [Any] {
    let scenario = op[1] as! String
    if scenario == "busy-close" {
        let database = Database(":memory:", readOnly: false)!
        let statement = sqlnextPrepare(database, "SELECT 73")
        let closed = SqliteValueBox.closeConnection(database)
        let row = statement.step(handle: database.handle, pathToRemoveOnError: nil)
        let value = statement.int32At(0)
        statement.destroy()
        let retried = SqliteValueBox.closeConnection(database)
        return [closed, row, value, retried, database.handle == nil, SqliteValueBox.closeConnection(database)]
    }

    let files = FileManager.default
    let root = directory + "/database-checks-" + UUID().uuidString
    try! files.createDirectory(atPath: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(atPath: root) }
    let path = root + "/source"
    let export = SqliteValueBox.reencryptionDirectoryPath(databasePath: path)
    let schema = "CREATE TABLE fixture (value INTEGER PRIMARY KEY)"
    let sidecar = path + "-shm"
    var reader: Database?
    var protected = false
    if scenario == "open" {
        try! files.createDirectory(atPath: path, withIntermediateDirectories: false)
    } else {
        let database = Database(path, readOnly: false)!
        precondition(database.execute("PRAGMA journal_mode=DELETE"))
        precondition(database.execute(schema))
        precondition(database.execute("INSERT INTO fixture VALUES (73)"))
        precondition(SqliteValueBox.closeConnection(database))
    }
    let targetKey = SqliteValueBox.cipherHexKey(key: encryption.key, salt: encryption.salt)
    SqliteValueBox.setReencryptionStepObserver(databasePath: path) { step in
        switch (scenario, step) {
        case ("reader", .checkpointed):
            reader = Database(path, readOnly: true)
            return reader?.execute("BEGIN; SELECT value FROM fixture") == true
        case ("collision", .exportPrepared):
            guard case let .success(other) = SqliteValueBox.openCipherConnection(path: export + "/source", readOnly: false, hexKey: targetKey) else { return false }
            let created = other.execute(schema)
            return SqliteValueBox.closeConnection(other) && created
        case ("sidecar", .verified):
            try! Data([1]).write(to: URL(fileURLWithPath: sidecar))
            protected = chflags(sidecar, UInt32(UF_IMMUTABLE)) == 0
            return protected
        default:
            return true
        }
    }
    let outcome = SqliteValueBox.reencryptDatabaseFile(databasePath: path, sourceHexKey: scenario == "schema" ? targetKey : nil, target: encryption)
    SqliteValueBox.setReencryptionStepObserver(databasePath: path, nil)
    if protected { precondition(chflags(sidecar, 0) == 0) }
    if let reader = reader { precondition(SqliteValueBox.closeConnection(reader)) }
    guard case let .failed(step, reason) = outcome else { return ["unexpected success"] }
    var result: [Any] = [step?.rawValue ?? "", reason, files.fileExists(atPath: export)]
    if scenario == "open" {
        result.append((try? files.contentsOfDirectory(atPath: path)) as Any)
    } else {
        let source = Database(path, readOnly: true)!
        let statement = sqlnextPrepare(source, "SELECT value FROM fixture ORDER BY value")
        defer { statement.destroy() }
        var values: [Int32] = []
        while statement.step(handle: source.handle, pathToRemoveOnError: nil) {
            values.append(statement.int32At(0))
        }
        result.append(values)
    }
    return result
}
