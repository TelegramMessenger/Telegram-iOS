import Foundation
@testable import Postbox
import SwiftSignalKit

func storeedgeProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "parameters":
        return op.dropFirst(2).map { n -> [Bool] in
            let data = Data(repeating: 1, count: n as! Int)
            return [ValueBoxEncryptionParameters.Key(data:data) != nil, ValueBoxEncryptionParameters.Salt(data:data) != nil]
        }
    case "strings":
        return op.dropFirst(2).map { key($0 as! String).stringValue }
    case "errors":
        let missing = Database(directory + "/absent/readonly", readOnly: true)
        let db = Database(":memory:",readOnly: false)!
        let failed = db.execute("SELECT * FROM missing_fixture")
        let message = db.currentError()
        let ok = db.execute("SELECT 1")
        return [missing == nil,failed,message as Any,ok,db.currentError() as Any]
    case "notify":
        let path = directory + "/notify"
        let url = URL(fileURLWithPath: path + ".ipc")
        let value = Int64(op[2] as! String)!
        let writableFlags = O_WRONLY | O_NONBLOCK | O_FSYNC
        var held: [Int32] = []
        defer { held.forEach { close($0) } }
        while true {
            let fd = open("/dev/null", O_RDONLY)
            precondition(fd >= 0 && fd <= writableFlags)
            if fd == writableFlags {
                close(fd)
                break
            }
            held.append(fd)
        }
        ipcNotify(basePath: path, data: value)
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while ProcessInfo.processInfo.systemUptime < deadline {
            var info = stat()
            if lstat(url.path, &info) == 0, info.st_size == 8, let payload = try? Data(contentsOf: url) {
                return [hex(payload)]
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return []
    case "ipc":
        let path = directory + "/event"
        let url = URL(fileURLWithPath:path + ".ipc")
        let event = DispatchSemaphore(value:0)
        let firstEvent = Atomic<String?>(value:nil)
        let subscription = ipcNotifications(basePath:path).start(next: { value in
            _ = firstEvent.modify { $0 ?? String(value) }
            event.signal()
        },error: { _ in
            _ = firstEvent.swap("error")
            event.signal()
        })
        defer { subscription.dispose() }
        for _ in 0..<150 {
            if event.wait(timeout:.now() + 0.02) == .success { break }
            if FileManager.default.fileExists(atPath:url.path) {
                try! Data([42]).write(to:url)
            }
        }
        return [firstEvent.swap(nil) as Any]
    default: fatalError()
    }
}
