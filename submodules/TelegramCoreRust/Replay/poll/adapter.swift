struct Peer {
    let id: String
}

struct AuthorizedAccountState {
    struct InvalidatedChannel {
        let peerId: String
        let pts: Int32?
        let validityMarker: Int64
    }
    let invalidatedChannels: [InvalidatedChannel]
}

public struct AppConfiguration {
    let data: [String: Any]?
    static var defaultValue: Self { Self(data: nil) }
}

struct StateSyncDebugSettings {
    let ptsTotalLimitOverride: Int32?
}

enum PreferencesKeys {
    case appConfiguration, stateSyncDebugSettings
}

struct Entry {
    let value: Any
    func get<T>(_ type: T.Type) -> T? { value as? T }
}

public struct Transaction {
    let state: AuthorizedAccountState?
    let peers: Set<String>
    let entries: [PreferencesKeys: Entry]
    func getState() -> Any? { state }
    func getPeer(_ id: String) -> Peer? { peers.contains(id) ? Peer(id: id) : nil }
    func getPreferencesEntry(key: PreferencesKeys) -> Entry? { entries[key] }
}

func run(_ x: [String: Any]) -> Any {
    var entries: [PreferencesKeys: Entry] = [:]
    if var data = x["config"] as? [String: Any] {
        if let special = x["nonfinite"] as? String {
            data["pts_total_limit"] = Double(special)!
        }
        entries[.appConfiguration] = Entry(value: AppConfiguration(data: data))
    }
    if let override = x["override"] as? NSNumber {
        entries[.stateSyncDebugSettings] = Entry(value: StateSyncDebugSettings(ptsTotalLimitOverride: override.int32Value))
    }
    let state = (x["records"] as? [[String: Any]]).map { records in
        AuthorizedAccountState(invalidatedChannels: records.map {
            .init(peerId: $0["peer"] as! String, pts: ($0["pts"] as? NSNumber)?.int32Value, validityMarker: Int64($0["marker"] as! String)!)
        })
    }
    let tx = Transaction(state: state, peers: Set(x["peers"] as? [String] ?? []), entries: entries)
    let poll = MainAppPollRead(transaction: tx, currentValidityMarker: Int64(x["current"] as! String)!)
    func channels(_ list: [(peer: Peer, pts: Int32?)]) -> [[String: Any]] {
        list.map { ["peer": $0.peer.id, "pts": $0.pts as Any] }
    }
    return [
        "hasState": poll.state != nil,
        "disabled": poll.disablesParallelChannelReset,
        "limit": poll.ptsTotalLimit as Any,
        "invalidated": channels(poll.invalidatedChannels),
        "recorded": channels(poll.recordedChannels)
    ] as [String: Any]
}
