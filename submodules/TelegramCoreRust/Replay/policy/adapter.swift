func run(_ x: [String: Any]) -> Any {
    let replay: ReplayPolicy
    var result: [String: Any] = [:]
    let poller: DifferencePolicy?
    switch x["policy"] as! String {
    case "mainApp": poller = .mainApp
    case "notificationExtension": poller = .notificationExtension
    case "unverifiedChannelReset": poller = nil
    default: preconditionFailure("Unknown policy")
    }
    if let poller = poller {
        result["requestDate"] = poller.requestDate(storedDate: (x["storedDate"] as! NSNumber).int32Value)
        replay = poller.replayPolicy
    } else {
        replay = .unverifiedChannelReset
    }
    result["replayPolicy"] = String(describing: replay)
    result["verifiesTransaction"] = replay.verifiesTransaction
    result["keepsStoredDate"] = replay.keepsStoredDate
    return result
}
