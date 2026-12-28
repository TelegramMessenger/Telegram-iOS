#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func screenKeys(_ values: [NSNumber]) -> Set<MessageCounterKey> {
    Set(values.map { MessageCounterKey(peerId: PeerId($0.int64Value), threadId: nil, kind: .mention) })
}

private func screenApply(_ screens: MessageCounterScreens, _ op: [Any]) throws {
    switch op[0] as! String {
    case "keys":
        screens.update(context: (op[1] as! NSNumber).intValue, keys: screenKeys(op[2] as! [NSNumber]))
    case "shown":
        screens.setShown(context: (op[1] as! NSNumber).intValue, isShown: (op[2] as! NSNumber).boolValue)
    case "foreground":
        screens.setInForeground((op[1] as! NSNumber).boolValue)
    case "online":
        screens.setOnline((op[1] as! NSNumber).boolValue)
    case "updating":
        screens.setUpdating((op[1] as! NSNumber).boolValue)
    case "end":
        screens.end(context: (op[1] as! NSNumber).intValue)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedStateCounterScreens(_ input: [String: Any]) throws -> Any {
    let queue = Queue()
    let routes = Atomic<[[Any]]>(value: [])
    var screens: MessageCounterScreens? = MessageCounterScreens(queue: queue, hideDelay: (input["hide"] as! NSNumber).doubleValue,
        showDelay: (input["show"] as! NSNumber).doubleValue, recentlyAsked: (input["recent"] as! NSNumber).doubleValue) { context, keys in
        _ = routes.modify { $0 + [[context, keys.map { $0.peerId.toInt64() }.sorted()] as [Any]] }
    }
    var taken = 0
    var trace: [Any] = []
    for step in input["steps"] as! [[Any]] {
        let ops = step[0] as! [[Any]]
        let expected = (step[1] as! NSNumber).intValue
        var failure: Error?
        queue.sync {
            for op in ops {
                do { try screenApply(screens!, op) } catch { failure = error }
            }
        }
        if let failure { throw failure }
        let deadline = Date().addingTimeInterval(30)
        while routes.with({ $0.count }) < taken + expected && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.002)
        }
        if (step[2] as! NSNumber).boolValue {
            Thread.sleep(forTimeInterval: (input["hide"] as! NSNumber).doubleValue * 3)
        }
        queue.sync {}
        let all = routes.with { $0 }
        trace.append(Array(all[taken...]))
        taken = all.count
    }
    queue.sync { screens = nil }
    Thread.sleep(forTimeInterval: (input["hide"] as! NSNumber).doubleValue * 3)
    queue.sync {}
    return ["trace": trace, "afterRelease": routes.with { $0.count } - taken]
}
#endif
