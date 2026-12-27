public struct MessageId {
    let id: Int32
}

func run(_ x: [String: Any]) -> Any {
    let state = NetworkSpeedLimitedEventState()
    if let interval = x["interval"] as? Double {
        state.notifyInterval = interval
    }
    let steps = x["steps"] as! [[String: Any]]
    var results: [Bool] = []
    for step in steps {
        switch step["op"] as! String {
        case "reset":
            state.reset()
        case "setInterval":
            state.notifyInterval = step["interval"] as! Double
        case let operation:
            let event: NetworkSpeedLimitedEvent
            switch step["direction"] as! String {
            case "upload":
                event = .upload
            case "download":
                event = .download(.message(MessageId(id: step["messageId"] as! Int32)))
            default:
                preconditionFailure("Unknown direction")
            }
            let timestamp = step["at"] as! Double
            switch operation {
            case "claim":
                results.append(state.claim(event, at: timestamp))
            case "canNotify":
                results.append(state.canNotify(event, at: timestamp))
            default:
                preconditionFailure("Unknown operation")
            }
        }
    }
    return results
}
