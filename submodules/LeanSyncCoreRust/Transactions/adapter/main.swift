@testable import TelegramCore
import Foundation
@testable import Postbox
import SwiftSignalKit

let stream = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
precondition(dup2(STDERR_FILENO, STDOUT_FILENO) >= 0)
let path = CommandLine.arguments[1]
let existed = FileManager.default.fileExists(atPath: path + "/db")
precondition(CommandLine.arguments[2] == (existed ? "reopen" : "create"))
TelegramCore.Logger.setSharedLogger(TelegramCore.Logger(rootPath: path, basePath: path + "/logs"))
setValueBoxStrictErrorHandling(true)
let queue = Queue(name: "tx-postbox")
let decisions = Atomic<[String]>(value: [])
var storage: SqliteValueBox?
queue.sync {
    storage = SqliteValueBox(basePath: path + "/db", queue: queue, isTemporary: false, isReadOnly: false,
        useCaches: true, removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in })
}
var db: Postbox? = Postbox(queue: queue, basePath: path, seedConfiguration: indexSeed,
    valueBox: storage!, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true,
    tempDir: nil, useCaches: true, indexRules: .lean, indexDecisionObserver: { decision in
        _ = decisions.modify { $0 + [String(describing: decision.rule)] }
    })
_ = first(combineLatest(db!.mediaBox.storageBox.totalSize(), db!.mediaBox.cacheStorageBox.totalSize()))
let groups = try JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile()) as! [[[Any]]]
var receipts: [[String: Any]] = []
var versions: [MessageId: UInt32] = [:]
let events = Atomic<[[Any]]>(value: [])
func record(_ ordinal: Int, _ event: String) {
    _ = events.modify { $0 + [[ordinal, event]] }
}
for (ordinal, group) in groups.enumerated() {
    let reads = first(db!.transaction { tx -> [[Any]] in
        record(ordinal, "begin")
        tx.afterCommit { record(ordinal, "first") }
        var reset: ProvedResetChats?
        let values = group.compactMap { command -> [Any]? in
            let channel = command[0] as! String == "channel"
            let move = channel ? command[1] as! [Any] : command
            let peer = PeerId(namespace: channel ? Namespaces.Peer.CloudChannel : Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(17))
            let values = indexMove(tx, move, peer: peer, db: db!, reset: &reset, versions: &versions)
            return values.isEmpty ? nil : values
        }
        tx.afterCommit { record(ordinal, "second") }
        record(ordinal, "end")
        return values
    } |> map { values in
        record(ordinal, "result")
        return values
    })
    receipts.append(["reads": reads, "rules": decisions.swap([]), "events": events.swap([])])
}
db = nil
queue.sync { storage = nil }
stream.write(try JSONSerialization.data(withJSONObject: receipts, options: [.sortedKeys]))
