import Foundation
@testable import Postbox

func walnextProbe(_ op: [Any]) -> [Any] {
    let mode = op[1] as! String
    let root = directory + "/wal-" + UUID().uuidString
    let path = root + "/db_sqlite"
    let files = FileManager.default
    try! files.createDirectory(atPath: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(atPath: root) }

    if mode == "directory" {
        try! files.createDirectory(atPath: path, withIntermediateDirectories: false)
        let result = SqliteValueBox.probeDatabaseKeyCodes(basePath: root, encryptionParameters: encryption)
        guard case let .unavailable(code) = result.state else { return [String(describing: result.state)] }
        return ["unavailable", code, result.plaintextCode as Any, result.currentKeyCode as Any, result.previousKeyCode as Any]
    }

    let source = root + "/source"
    let writer = Database(source, readOnly: false)!
    withExtendedLifetime(writer) {
        precondition(writer.execute("PRAGMA page_size=1024; PRAGMA journal_mode=WAL; CREATE TABLE sample(id INTEGER); INSERT INTO sample VALUES(5)"))
        var main = try! Data(contentsOf: URL(fileURLWithPath: source))
        precondition(main.count == 1024)
        main[100] = 0
        try! main.write(to: URL(fileURLWithPath: path))
        try! files.copyItem(atPath: source + "-wal", toPath: path + "-wal")
    }

    let locker: Database?
    switch mode {
    case "locked":
        locker = Database(path, readOnly: false)!
        precondition(locker!.execute("PRAGMA locking_mode=EXCLUSIVE; BEGIN EXCLUSIVE; SELECT * FROM sample"))
    case "recover":
        locker = nil
    default:
        fatalError()
    }
    return withExtendedLifetime(locker) {
        let mainCode = SqliteValueBox.probeMainFileCode(databasePath: path, hexKey: nil)
        let result = SqliteValueBox.probeDatabaseKeyCodes(basePath: root, encryptionParameters: encryption)
        return [mainCode, result.state == .plaintext, result.state == .unavailable(5), result.plaintextCode as Any]
    }
}
