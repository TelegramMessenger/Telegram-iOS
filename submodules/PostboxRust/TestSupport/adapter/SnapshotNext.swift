import Foundation
@testable import Postbox

func snapshotnextProbe(_ op: [Any]) -> [Any] {
    let mode = op[1] as! String
    let source = directory + "/snapshot-source"
    let path = directory + "/snapshot-copy"
    let credentials = SqliteValueBox.cipherHexKey(key: encryption.key, salt: encryption.salt)
    let writer = try! SqliteValueBox.openCipherConnection(path: source, readOnly: false, hexKey: credentials).get()
    defer { _ = SqliteValueBox.closeConnection(writer) }
    precondition(writer.execute("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; BEGIN"))
    for index in 0..<96 {
        precondition(writer.execute("CREATE TABLE sample_\(index)(id INTEGER PRIMARY KEY, stored_message TEXT)"))
    }
    precondition(writer.execute("INSERT INTO sample_95 VALUES (1,'committed'); COMMIT; PRAGMA wal_checkpoint(TRUNCATE)"))
    let original = try! Data(contentsOf: URL(fileURLWithPath: source))
    precondition(original.count > 4096)
    precondition(writer.execute("VACUUM"))
    let length = mode == "empty" ? 0 : mode == "short" || mode == "short-denied" ? 100 : 4096
    let checkpoint = Data(original.prefix(length))
    try! checkpoint.write(to: URL(fileURLWithPath: path))
    if mode != "partial" {
        try! FileManager.default.copyItem(atPath: source + "-wal", toPath: path + "-wal")
    }
    let denied = mode.hasSuffix("-denied")
    if denied {
        try! FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path + "-wal")
    }
    defer {
        if denied {
            try! FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path + "-wal")
        }
    }
    let main = SqliteValueBox.probeMainFileCode(databasePath: path, hexKey: credentials)
    let status = SqliteValueBox.probeKeyCode(databasePath: path, hexKey: credentials)
    var rows: [[Any]]?
    if status == 0 {
        let reader = try! SqliteValueBox.openCipherConnection(path: path, readOnly: true, hexKey: credentials).get()
        if reader.execute("SELECT stored_message FROM sample_95") {
            let statement = sqlnextPrepare(reader, "SELECT id, stored_message FROM sample_95 ORDER BY id")
            rows = []
            while statement.step(handle: reader.handle, pathToRemoveOnError: nil) {
                rows?.append([statement.int32At(0), statement.stringAt(1) as Any])
            }
            statement.destroy()
        }
        precondition(SqliteValueBox.closeConnection(reader))
    }
    return [main, status, rows as Any]
}
