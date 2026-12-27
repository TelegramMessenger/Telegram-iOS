import XCTest
import Postbox
@testable import TelegramCore

private func message(_ id: Int32) -> MessageId {
    MessageId(peerId: PeerId(1), namespace: Namespaces.Message.Cloud, id: id)
}

private func event(_ value: Any) -> AccountFinalStateEvents {
    AccountFinalStateEvents(addedIncomingMessageIds: [message(value as! Int32)])
}

private func updates(_ value: Any) -> [UpdateGroup] {
    (value as! [Int32]).map { .updatePts(pts: $0, ptsCount: 1) }
}

private func pts(_ group: UpdateGroup) -> Int32 {
    guard case let .updatePts(value, _) = group else { preconditionFailure() }
    return value
}

private func operation(_ args: [Any]) -> StateOperation {
    switch args[1] as! String {
    case "fetch": return .fetchDifference(args[2] as! Int32, event(args[3]))
    case "batch": return .batchUpdates(updates(args[2]))
    case "gap": return .gapWait
    case "process": return .processBatch(updates(args[2]))
    case "custom": return .custom(args[2] as! Int32, .complete())
    case "barrier": return .stateBarrier(args[2] as! Int32, (args[3] as! [Int32]).map(message), (args[4] as! [Int32]).map { ($0, { _ in }) })
    case "events": return .dispatchEvents(args[2] as! Int32, event(args[3]))
    case "replay":
        let initial = AccountInitialState(state: .init(pts: args[2] as! Int32, qts: 0, date: 1, seq: 0), peerIds: [], peerIdsRequiringLocalChatState: [], channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: [])
        let state = AccountMutableState(initialState: initial, initialPeers: [:], initialReferencedReplyMessageIds: .init(), initialReferencedGeneralMessageIds: [], initialStoredMessages: [], initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: [])
        return .replayPrebuilt(.init(state: state, shouldPoll: false, incomplete: false, discard: false), {})
    default: fatalError()
    }
}

private func snapshot(_ entry: StateOperationQueue.Entry) -> [Any] {
    let running = entry.isRunning
    switch entry.content {
    case let .fetchDifference(id, events): return [running, "fetch", id, events.addedIncomingMessageIds[0].id]
    case let .batchUpdates(groups): return [running, "batch", groups.map(pts)]
    case .gapWait: return [running, "gap"]
    case let .processBatch(groups): return [running, "process", groups.map(pts)]
    case let .custom(id, _): return [running, "custom", id]
    case let .stateBarrier(id, ids, subs): return [running, "barrier", id, ids.map { $0.id }, subs.map { $0.0 }]
    case let .dispatchEvents(id, events): return [running, "events", id, events.addedIncomingMessageIds[0].id]
    case let .replayPrebuilt(state, _): return [running, "replay", state.state.state.pts]
    }
}

final class QueueTests: XCTestCase {
    func testStateQueue() throws {
        try replay("statequeue") { x in
            var queue = StateOperationQueue()
            var results: [Any] = []
            for args in x["steps"] as! [[Any]] {
                let step = args[0] as! String
                switch step {
                case "first", "last": results.append(queue.add(operation(args), at: step == "first" ? .first : .last))
                case "start": results.append(queue.startHead().map(snapshot) as Any? ?? NSNull())
                case "empty": results.append(queue.isEmpty)
                case "head": results.append(queue.first.map(snapshot) as Any? ?? NSNull())
                case "inspect": results.append(queue.entries.map(snapshot))
                case "absorb": results.append(queue.absorbUpdateGroups(updates(args[1])))
                case "replace":
                    var calls = 0
                    queue.replace(with: .fetchDifference(args[1] as! Int32, event(args[2]))) {
                        calls += 1
                        return args[3] as! Int32
                    }
                    results.append(calls)
                case "insertEvents": queue.insertEvents(id: args[1] as! Int32, events: event(args[2]))
                case "stepAside": results.append(queue.barrierStepsAside())
                case "assertLast": queue.assertBarrierIsLast()
                case "subscribe": results.append(queue.addBarrierSubscriber(id: args[1] as! Int32) { _ in })
                case "cancel": queue.removeBarrierSubscriber(id: args[1] as! Int32)
                case "incoming": queue.addIncomingMessageIdsToBarriers((args[1] as! [Int32]).map(message))
                case "popFetch": results.append(queue.popFetchDifference())
                case "popBatch": results.append(queue.popBatchUpdates()?.map(pts) as Any? ?? NSNull())
                case "popGap": results.append(queue.popGapWait())
                case "popProcess": results.append(queue.popProcessBatch())
                case "popCustom": results.append(queue.popCustom(id: args[1] as! Int32))
                case "popEvents": results.append(queue.popDispatchEvents(id: args[1] as! Int32))
                case "popBarrier":
                    if let (ids, subs) = queue.popStateBarrier(id: args[1] as! Int32) {
                        results.append([ids.map { $0.id }, subs.map { $0.0 }])
                    } else {
                        results.append(NSNull())
                    }
                case "popReplay": results.append(queue.popReplayPrebuilt())
                default: fatalError()
                }
            }
            return ["results": results, "entries": queue.entries.map(snapshot)] as [String: Any]
        }
    }
}
