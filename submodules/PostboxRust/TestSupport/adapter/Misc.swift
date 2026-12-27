import Foundation
@testable import Postbox
import SwiftSignalKit

func miscProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "missingIpcParent":
        let signal = DispatchSemaphore(value: 0)
        let events = Atomic<[String]>(value: [])
        let path = directory + "/absent/notifications"
        let subscription = ipcNotifications(basePath: path).start(next: { _ in
            _ = events.modify { $0 + ["next"] }
        }, error: { _ in
            _ = events.modify { $0 + ["error"] }
            signal.signal()
        }, completed: {
            _ = events.modify { $0 + ["complete"] }
            signal.signal()
        })
        let finished = signal.wait(timeout: .now() + 3) == .success
        subscription.dispose()
        return [finished, events.swap([]), FileManager.default.fileExists(atPath: path + ".ipc")]
    case "deleted":
        let peer = PeerId(733)
        let viewKey = PostboxViewKey.deletedMessages(peerId: peer)
        let events = Atomic<[[Int32]]>(value: [])
        let sub = box.combinedView(keys: [viewKey]).start(next: { combined in
            let view = combined.views[viewKey] as! DeletedMessagesView
            _ = events.modify { $0 + [view.currentDeletedMessages.map { $0.id }] }
        })
        barrier()
        for batch in op.dropFirst(2) {
            _ = messagesProbe(["messages",733,0] + (batch as! [Any]))
        }
        sub.dispose()
        barrier()
        return events.swap([])
    case "presence":
        func value(_ raw: Any) -> PeerPresence? { (raw as? Int32).map(ProbePresence.init) }
        return op.dropFirst(2).map { pair in
            let args = pair as! [Any]
            return arePeerPresencesEqual(value(args[0]),value(args[1]))
        }
    case "shared":
        let shared = SharedAccountMediaManager(basePath: directory)
        let resource = MediaResourceId("test-resource")
        var reads: [Any] = []
        for action in op.dropFirst(2) {
            if let data = action as? String { shared.storeResourceData(resourceId: resource, data: bytes(data)) }
            reads.append(shared.resourceData(resourceId: resource).map(hex) as Any)
        }
        return reads
    case "hash":
        return (op.dropFirst(2) as ArraySlice<Any>).map { value in
            let s = value as! String
            return [HashFunctions.murMurHash32(s), HashFunctions.murMurHash32(Data(s.utf8))]
        }
    case "state":
        let snapshots = Atomic<[Any]>(value: [])
        let sub = box.stateView().start(next: { view in
            let title: Any = (view.state as? FixturePeer)?.title as Any
            _ = snapshots.modify { $0 + [title] }
        })
        barrier()
        for batch in op.dropFirst(2) {
            first(box.transaction { tx in
                for name in batch as! [String] {
                    tx.setState(FixturePeer(id: PeerId(91), title: name))
                }
            })
        }
        sub.dispose()
        barrier()
        return snapshots.swap([])
    case "mapped":
        let path = directory + "/scratch.bin"
        let data = bytes(op[2] as! String)
        try! data.write(to: URL(fileURLWithPath: path))
        let file = MappedFile(path: path)
        let size = file.size
        file.size = op[3] as! Int
        file.synchronize()
        let resized = try! Data(contentsOf: URL(fileURLWithPath: path))
        file.clear()
        file.synchronize()
        return [size, file.size, hex(resized), hex(try! Data(contentsOf: URL(fileURLWithPath: path)))]
    case "set":
        var values = SimpleSet<Int32>()
        for v in op[2] as! [Int32] { values.insert(v) }
        return (op[3] as! [Int32]).map { values.contains($0) }
    case "location":
        let peer = PeerId(op[2] as! Int64)
        let thread = op[3] as! Int64
        let locations: [ChatLocationInput] = [.peer(peerId: peer, threadId: nil), .peer(peerId: peer, threadId: thread), .thread(peerId: peer, threadId: thread, data: .never()), .customChatContents]
        return locations.map { [$0.peerId?.toInt64() as Any, $0.threadId as Any] }
    default: fatalError("unknown helper")
    }
}
