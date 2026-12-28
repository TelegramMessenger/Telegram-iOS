import SwiftSignalKit
@testable import Postbox

func reachlifetime(_ op: [Any], _ box: Postbox, _ directory: String) -> [Any] {
    let present = PeerId(op[1] as! Int64), missing = PeerId(op[2] as! Int64)
    var events: [String] = []
    box.queue.sync {
        let signal: Signal<String, NoError> = box.transactionSignal { subscriber, tx in
            tx.updatePeersInternal([FixturePeer(id: present, title: "Known")]) { _, updated in updated }
            tx.setPinnedItemIds(groupId: .root, itemIds: [.peer(present), .peer(missing)])
            subscriber.putNext("next")
            subscriber.putCompletion()
            return ActionDisposable { events.append("disposed") }
        }
        signal.start(next: { events.append($0) }, completed: { events.append("completed") }).dispose()
    }
    return first(box.transaction { tx -> [Any] in
        let predicate = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [],
            messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in true })
        let indexed = tx.chatListGetAllPeerIds(groupId: .root).map { $0.toInt64() }.sorted()
        return [events, indexed, tx.getPeer(missing)?.id.toInt64() as Any, tx.getChatCountMatchingPredicate(predicate)]
    })
}
