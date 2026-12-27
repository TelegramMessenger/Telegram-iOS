import Foundation
@testable import Postbox
import sqlcipher

func sqlnextPrepare(_ database: Database, _ query: String) -> SqlitePreparedStatement {
    var statement: OpaquePointer?
    let result = sqlite3_prepare_v2(database.handle, query, -1, &statement, nil)
    precondition(result == SQLITE_OK && statement != nil)
    return SqlitePreparedStatement(statement: statement)
}

private func sqlnextColumns(_ database: Database, int32: Int32, int64: Int64) -> [Any] {
    let statement = sqlnextPrepare(database, "SELECT ?1, ?2, ?3, x'c3a90078', x'', x'ff'")
    defer { statement.destroy() }

    statement.bind(1, number: int32)
    statement.bind(2, number: int64)
    statement.bindNull(3)
    precondition(statement.step(handle: database.handle, pathToRemoveOnError: nil))
    let numbers: [Any] = [
        statement.int32At(0),
        String(statement.int64At(1)),
        String(statement.int64KeyAt(1).getInt64(0)),
        String(statement.int64KeyValueAt(1))
    ]
    let strings = (2...5).map { column in
        statement.stringAt(column).map { $0 as Any } ?? NSNull()
    }
    let copies = [hex(statement.valueAt(3).makeData()), statement.keyAt(3).description]
    let ended = !statement.step(handle: database.handle, pathToRemoveOnError: nil)
    statement.reset()
    precondition(statement.step(handle: database.handle, pathToRemoveOnError: nil))
    let clearedBindings = (0...2).map { statement.stringAt($0) == nil }
    return [numbers, strings, copies, ended, clearedBindings]
}

private func sqlnextStepCode(_ result: Result<Void, SqlitePreparedStatement.SqlError>) -> Int32 {
    switch result {
    case .success: return SQLITE_OK
    case let .failure(error): return error.code
    }
}

private func sqlnextConstraint(_ database: Database, value: Int64, recoveryValue: Int64) -> [Any] {
    precondition(database.execute("CREATE TABLE fixture (value INTEGER PRIMARY KEY)"))
    let insert = sqlnextPrepare(database, "INSERT INTO fixture VALUES (?1)")
    defer { insert.destroy() }

    insert.bind(1, number: value)
    let inserted = sqlnextStepCode(insert.tryStep(handle: database.handle, pathToRemoveOnError: nil))
    insert.reset()
    insert.bind(1, number: value)
    let duplicate = sqlnextStepCode(insert.tryStep(handle: database.handle, pathToRemoveOnError: nil))
    insert.reset()
    insert.bind(1, number: value)
    let duplicateProducedRow = insert.step(handle: database.handle, pathToRemoveOnError: nil)
    insert.reset()
    insert.bind(1, number: recoveryValue)
    let recovered = sqlnextStepCode(insert.tryStep(handle: database.handle, pathToRemoveOnError: nil))

    let select = sqlnextPrepare(database, "SELECT value FROM fixture ORDER BY value")
    defer { select.destroy() }
    var values: [String] = []
    while select.step(handle: database.handle, pathToRemoveOnError: nil) {
        values.append(String(select.int64At(0)))
    }
    return [inserted, duplicate, duplicateProducedRow, recovered, values]
}

func sqlnextProbe(_ op: [Any]) -> [Any] {
    let database = Database(":memory:", readOnly: false)!
    switch op[1] as! String {
    case "columns":
        return sqlnextColumns(database, int32: op[2] as! Int32, int64: Int64(op[3] as! String)!)
    case "constraint":
        return sqlnextConstraint(database, value: Int64(op[2] as! String)!, recoveryValue: Int64(op[3] as! String)!)
    default:
        fatalError("unknown SQLite statement fixture")
    }
}
