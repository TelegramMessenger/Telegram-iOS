#if RUST_REFERENCE
import Foundation
import SwiftSignalKit
@testable import TelegramCore

func observeLinkedSyncHosts(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    let queue = Queue(name: "LinkedSyncHosts")
    var result: Result<Any, Error>!
    queue.sync {
        result = Result {
            let kind: SyncCorePolicyKind = input["extension"] as! Bool ? .notificationExtension : .mainApp
            let gap = input["gap"] as! Double
            let host: SyncCoreHosting
            if input["single"] as! Bool {
                host = SyncCoreHost2(queue: queue, gapWaitTimeout: gap, kind: kind)
            } else {
                host = SyncCoreHost(queue: queue, gapWaitTimeout: gap, kind: kind)
            }
            defer { host.tearDown() }
            var callbacks: [Int32] = []
            var snapshots: [[Any]] = []
            for action in input["actions"] as! [[String: Any]] {
                func token() -> SyncCoreToken { SyncCoreToken(n: action["token"] as! UInt64) }
                switch action["op"] as! String {
                case "launch": host.launch(foreground: .never(), connected: .never())
                case "poll": host.poll { callbacks.append(action["id"] as! Int32) }
                case "start": host.startOthers()
                case "refresh": host.enableRefresh()
                case "barrier":
                    let id = action["id"] as! Int32
                    host.addBarrierSubscriber(id: id) { _ in callbacks.append(id) }
                case "remove": host.removeBarrierSubscriber(id: action["id"] as! Int32)
                case "read":
                    let stored = (action["state"] as? [UInt64]).map {
                        SyncCoreAccountState(pts: $0[0], qts: $0[1], date: $0[2], seq: $0[3])
                    }
                    host.feed(.pollInputs(token: token(), inputs: SyncCorePollInputs(stored: stored, ptsTotalLimit: action["limit"] as? UInt64)))
                case "answer":
                    host.feed(.answered(token: token(), answer: .differenceEmpty(date: action["date"] as! UInt64, seq: action["seq"] as! UInt64, content: NSObject())))
                case "commit": host.feed(.committed(token: token(), result: .applied(events: nil, forcesPoll: action["force"] as! Bool)))
                case "end": host.feed(.chainEnded(token: token(), taken: action["taken"] as! Bool))
                case "reset": host.resetChannelsNow(action["channels"] as! [Int64])
                case "stop": host.tearDown()
                case "snapshot": snapshots.append([host.recorder.recordedCount, host.priorityHeld, host.chainEndTaken(), callbacks])
                default: throw CocoaError(.featureUnsupported)
                }
            }
            guard let data = host.recorder.json() else { throw CocoaError(.fileReadCorruptFile) }
            return ["trace": try JSONSerialization.jsonObject(with: data), "snapshots": snapshots] as [String: Any]
        }
    }
    return try result.get()
}
#endif
