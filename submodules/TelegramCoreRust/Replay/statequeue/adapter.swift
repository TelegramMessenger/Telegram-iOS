typealias MessageId = Int32
typealias UpdateGroup = Int32
typealias AccountFinalState = Int32
typealias AccountFinalStateEvents = Int32
enum NoError {}
struct Signal<T,E> {}

func operation(_ args: [Any]) -> StateOperation {
    switch args[1] as! String {
    case "fetch": return .fetchDifference(args[2] as! Int32, args[3] as! Int32)
    case "batch": return .batchUpdates(args[2] as! [Int32])
    case "gap": return .gapWait
    case "process": return .processBatch(args[2] as! [Int32])
    case "custom": return .custom(args[2] as! Int32, Signal())
    case "barrier": return .stateBarrier(args[2] as! Int32, args[3] as! [Int32], (args[4] as! [Int32]).map { ($0, { _ in }) })
    case "events": return .dispatchEvents(args[2] as! Int32, args[3] as! Int32)
    case "replay": return .replayPrebuilt(args[2] as! Int32, {})
    default: fatalError()
    }
}

func snapshot(_ entry: StateOperationQueue.Entry) -> [Any] {
    let running = entry.isRunning
    switch entry.content {
    case let .fetchDifference(id, events): return [running, "fetch", id, events]
    case let .batchUpdates(groups): return [running, "batch", groups]
    case .gapWait: return [running, "gap"]
    case let .processBatch(groups): return [running, "process", groups]
    case let .custom(id, _): return [running, "custom", id]
    case let .stateBarrier(id, ids, subs): return [running, "barrier", id, ids, subs.map { $0.0 }]
    case let .dispatchEvents(id, events): return [running, "events", id, events]
    case let .replayPrebuilt(state, _): return [running, "replay", state]
    }
}

func run(_ x: [String: Any]) -> Any {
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
        case "absorb": results.append(queue.absorbUpdateGroups(args[1] as! [Int32]))
        case "replace":
            var calls = 0
            queue.replace(with: .fetchDifference(args[1] as! Int32, args[2] as! Int32)) {
                calls += 1
                return args[3] as! Int32
            }
            results.append(calls)
        case "insertEvents": queue.insertEvents(id: args[1] as! Int32, events: args[2] as! Int32)
        case "stepAside": results.append(queue.barrierStepsAside())
        case "assertLast": queue.assertBarrierIsLast()
        case "subscribe": results.append(queue.addBarrierSubscriber(id: args[1] as! Int32) { _ in })
        case "cancel": queue.removeBarrierSubscriber(id: args[1] as! Int32)
        case "incoming": queue.addIncomingMessageIdsToBarriers(args[1] as! [Int32])
        case "popFetch": results.append(queue.popFetchDifference())
        case "popBatch": results.append(queue.popBatchUpdates() as Any? ?? NSNull())
        case "popGap": results.append(queue.popGapWait())
        case "popProcess": results.append(queue.popProcessBatch())
        case "popCustom": results.append(queue.popCustom(id: args[1] as! Int32))
        case "popEvents": results.append(queue.popDispatchEvents(id: args[1] as! Int32))
        case "popBarrier":
            if let (ids, subs) = queue.popStateBarrier(id: args[1] as! Int32) {
                results.append([ids, subs.map { $0.0 }])
            } else {
                results.append(NSNull())
            }
        case "popReplay": results.append(queue.popReplayPrebuilt())
        default: fatalError()
        }
    }
    return ["results": results, "entries": queue.entries.map(snapshot)] as [String: Any]
}
