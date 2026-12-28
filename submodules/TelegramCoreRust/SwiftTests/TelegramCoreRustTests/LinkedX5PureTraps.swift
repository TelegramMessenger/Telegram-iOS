#if RUST_REFERENCE
import Foundation
import Postbox
import RangeSet
import SwiftSignalKit
@testable import TelegramCore

private func x5QueueTrap(_ item: String) -> Any {
    var queue = StateOperationQueue()
    switch item {
    case "barrier_not_last":
        let _ = queue.add(.stateBarrier(1, [], []), at: .last)
        let _ = queue.add(.gapWait, at: .last)
        queue.assertBarrierIsLast()
        return queue.entries.count
    case "pop_batch":
        let _ = queue.add(.gapWait, at: .last)
        return queue.popBatchUpdates()?.count ?? -1
    case "pop_gap":
        let _ = queue.add(.processBatch([]), at: .last)
        return queue.popGapWait()
    case "pop_process":
        let _ = queue.add(.gapWait, at: .last)
        return queue.popProcessBatch()
    case "pop_custom":
        let _ = queue.add(.custom(1, .complete()), at: .last)
        return queue.popCustom(id: 2)
    case "pop_events":
        let _ = queue.add(.dispatchEvents(1, AccountFinalStateEvents()), at: .last)
        return queue.popDispatchEvents(id: 2)
    case "pop_barrier":
        let _ = queue.add(.gapWait, at: .last)
        return queue.popStateBarrier(id: 1)?.0.count ?? -1
    default:
        let _ = queue.add(.gapWait, at: .last)
        return queue.popReplayPrebuilt()
    }
}

private func x5Keychain() -> Keychain {
    Keychain(get: { _ in try! NSKeyedArchiver.archivedData(withRootObject: "text" as NSString, requiringSecureCoding: false) }, set: { _, _ in }, remove: { _ in })
}

private func x5Feed(_ input: SyncCoreInput, single: Bool) {
    let queue = Queue(name: "x5.pure")
    queue.sync {
        if single {
            let host = SyncCoreHost2(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            host.feed(input)
            Thread.sleep(forTimeInterval: 0.5)
        } else {
            let host = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            host.feed(input)
            Thread.sleep(forTimeInterval: 0.5)
        }
    }
}

func observeLinkedX5PureTraps(_ input: [String: Any]) throws -> Any {
    let item = input["item"] as! String
    let single = input["single"] as? Bool ?? false
    _ = contractLogger
    switch item {
    case "fetch_no_part":
        var ranges = [RangeSet<Int64>(0 ..< 4096)]
        return String(describing: fetchV2TakeNextPart(ranges: &ranges, partSize: 4096, minPartSize: 4, maxPartSize: 1024, alignment: 4, boundaryLimit: 1048576))
    case "keychain_dictionary":
        return String(describing: x5Keychain().dictionary(forKey: "key", group: "group"))
    case "keychain_number":
        return String(describing: x5Keychain().number(forKey: "key", group: "group"))
    case "page_committed":
        let queue = Queue(name: "x5.pure.page")
        queue.sync {
            let host = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            host.pageCommitted(.account(input: .launched), positions: [])
        }
        return "returned"
    case "prebuilt":
        x5Feed(.prebuiltAdded(finalState: NSString(string: "x")), single: single)
        return "returned"
    case "custom":
        x5Feed(.customAdded(id: 41), single: single)
        return "returned"
    case "ephemeral_filter":
        let attribute = EphemeralOutgoingMessageAttribute(botPeerId: PeerId(7), randomId: 1, state: EphemeralOutgoingMessageAttribute.State(rawValue: 0)!)
        return outgoingMessageAttributes(requestedAttributes: [attribute], isSecretChat: false, peerAutoremoveTimeout: nil).count
    default:
        return x5QueueTrap(item)
    }
}
#endif
