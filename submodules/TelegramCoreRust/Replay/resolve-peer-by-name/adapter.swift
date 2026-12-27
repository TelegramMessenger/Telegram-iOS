public struct PeerId: Hashable {
    let id: Int64

    init(_ token: String) {
        id = Int64(token)!
    }
}

func peerValue(_ peerId: PeerId?) -> Any {
    if let peerId {
        return String(peerId.id)
    }
    return NSNull()
}

enum NoError {}

enum SignalEvent<Value, Failure> {
    case value(Value)
    case failure(Failure)
}

struct Signal<Value, Failure> {
    let evaluate: () -> [SignalEvent<Value, Failure>]

    static func single(_ value: Value) -> Signal<Value, Failure> {
        Signal { [.value(value)] }
    }
}

infix operator |> : AdditionPrecedence

func |> <Input, Output>(input: Input, apply: (Input) -> Output) -> Output {
    apply(input)
}

func mapToSignal<Input, Output, Failure>(_ transform: @escaping (Input) -> Signal<Output, Failure>) -> (Signal<Input, Failure>) -> Signal<Output, Failure> {
    { source in
        Signal {
            source.evaluate().flatMap { event in
                switch event {
                case let .value(value):
                    return transform(value).evaluate()
                case let .failure(error):
                    return [.failure(error)]
                }
            }
        }
    }
}

func then<Value, Failure>(_ next: Signal<Value, Failure>) -> (Signal<Value, Failure>) -> Signal<Value, Failure> {
    { source in
        Signal {
            let events = source.evaluate()
            if events.contains(where: {
                if case .failure = $0 { return true }
                return false
            }) {
                return events
            }
            return events + next.evaluate()
        }
    }
}

func mapError<Value, From, To>(_ transform: @escaping (From) -> To) -> (Signal<Value, From>) -> Signal<Value, To> {
    { source in
        Signal {
            source.evaluate().map { event in
                switch event {
                case let .value(value):
                    return .value(value)
                case let .failure(error):
                    return .failure(transform(error))
                }
            }
        }
    }
}

func castError<Value, Failure>(_ type: Failure.Type) -> (Signal<Value, NoError>) -> Signal<Value, Failure> {
    mapError { error in
        switch error {}
    }
}

func `catch`<Value, From, To>(_ recover: @escaping (From) -> Signal<Value, To>) -> (Signal<Value, From>) -> Signal<Value, To> {
    { source in
        Signal {
            source.evaluate().flatMap { event in
                switch event {
                case let .value(value):
                    return [SignalEvent<Value, To>.value(value)]
                case let .failure(error):
                    return recover(error).evaluate()
                }
            }
        }
    }
}

let NSTimeIntervalSince1970: Double = 978_307_200

func CFAbsoluteTimeGetCurrent() -> Double {
    200_000 - NSTimeIntervalSince1970
}

enum Namespaces {
    enum CachedItemCollection {
        static let resolvedByNamePeers: Int8 = 0
    }
}

struct ItemCacheEntryId: Hashable {
    let collectionId: Int8
    let key: Data
}

struct CachedResolvedByNamePeer {
    let peerId: PeerId?
    let timestamp: Int32

    static func key(name: String) -> Data {
        Data(name.utf8)
    }
}

struct CodableEntry {
    let value: Any

    init?(_ value: Any) {
        self.value = value
    }

    func get<T>(_ type: T.Type) -> T? {
        value as? T
    }
}

final class Transaction {
    var cache: [ItemCacheEntryId: CodableEntry] = [:]
    var cacheReads: [String] = []
    var cacheWrites: [String] = []
    var peerUpdates: [[String]] = []

    func retrieveItemCacheEntry(id: ItemCacheEntryId) -> CodableEntry? {
        cacheReads.append(String(decoding: id.key, as: UTF8.self))
        return cache[id]
    }

    func putItemCacheEntry(id: ItemCacheEntryId, entry: CodableEntry) {
        cacheWrites.append(String(decoding: id.key, as: UTF8.self))
        cache[id] = entry
    }
}

struct Postbox {
    let context: Transaction

    func transaction<Value>(_ body: @escaping (Transaction) -> Value) -> Signal<Value, NoError> {
        Signal { [.value(body(context))] }
    }
}

struct ApiPeer {
    let peerId: PeerId
}

enum Api {
    struct ResolvedPeerData {
        let peer: ApiPeer
        let chats: [PeerId]
        let users: [PeerId]
    }

    enum ResolvedPeer {
        case resolvedPeer(ResolvedPeerData)
    }

    struct ResolveUsernameRequest {
        let flags: Int32
        let username: String
        let referer: String?
    }

    enum functions {
        enum contacts {
            static func resolveUsername(flags: Int32, username: String, referer: String?) -> ResolveUsernameRequest {
                ResolveUsernameRequest(flags: flags, username: username, referer: referer)
            }
        }
    }
}

final class Network {
    let response: Api.ResolvedPeer?
    var requests: [[String: Any]] = []

    init(response: Api.ResolvedPeer?) {
        self.response = response
    }

    func request(_ request: Api.ResolveUsernameRequest) -> Signal<Api.ResolvedPeer, Void> {
        Signal {
            let referer: Any = request.referer.map { $0 as Any } ?? NSNull()
            self.requests.append(["flags": request.flags, "username": request.username, "referer": referer])
            if let response = self.response {
                return [.value(response)]
            }
            return [.failure(())]
        }
    }
}

struct ParsedPeer {
    let id: PeerId
}

struct AccumulatedPeers {
    let ids: [PeerId]

    init(transaction: Transaction, chats: [PeerId], users: [PeerId]) {
        ids = chats + users
    }

    func get(_ id: PeerId) -> ParsedPeer? {
        ids.contains(id) ? ParsedPeer(id: id) : nil
    }
}

func updatePeers(transaction: Transaction, accountPeerId: PeerId, peers: AccumulatedPeers) {
    transaction.peerUpdates.append(peers.ids.map { String($0.id) })
}

func run(_ x: [String: Any]) -> Any {
    let transaction = Transaction()
    for entry in x["cache"] as? [[String: Any]] ?? [] {
        let key = CachedResolvedByNamePeer.key(name: entry["name"] as! String)
        let cacheId = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.resolvedByNamePeers, key: key)
        let peerId = (entry["peer"] as? String).map(PeerId.init)
        let timestamp = Int32(entry["timestamp"] as! Int)
        transaction.cache[cacheId] = CodableEntry(CachedResolvedByNamePeer(peerId: peerId, timestamp: timestamp))
    }
    let response = (x["rpc"] as? [String: Any]).map { input in
        let peer = ApiPeer(peerId: PeerId(input["peer"] as! String))
        let chats = (input["chats"] as? [String] ?? []).map(PeerId.init)
        let users = (input["users"] as? [String] ?? []).map(PeerId.init)
        return Api.ResolvedPeer.resolvedPeer(.init(peer: peer, chats: chats, users: users))
    }
    let network = Network(response: response)
    let postbox = Postbox(context: transaction)
    let accountId = PeerId("999")
    let name = x["name"] as! String
    let referrer = x["referrer"] as? String
    let signal: Signal<ResolvePeerIdByNameResult, NoError>
    if let ageLimit = x["ageLimit"] as? Int {
        signal = _internal_resolvePeerByName(postbox: postbox, network: network, accountPeerId: accountId, name: name, referrer: referrer, ageLimit: Int32(ageLimit))
    } else {
        signal = _internal_resolvePeerByName(postbox: postbox, network: network, accountPeerId: accountId, name: name, referrer: referrer)
    }
    let events: [[String: Any]] = signal.evaluate().map { event in
        switch event {
        case .value(.progress):
            return ["kind": "progress"]
        case let .value(.result(peer)):
            return ["kind": "result", "peer": peerValue(peer)]
        case let .failure(error):
            switch error {}
        }
    }
    let cache = transaction.cache.map { entry -> [String: Any] in
        let value = entry.value.get(CachedResolvedByNamePeer.self)!
        return [
            "name": String(decoding: entry.key.key, as: UTF8.self),
            "peer": peerValue(value.peerId),
            "timestamp": value.timestamp
        ]
    }.sorted { ($0["name"] as! String) < ($1["name"] as! String) }
    return [
        "events": events,
        "requests": network.requests,
        "cacheReads": transaction.cacheReads,
        "cacheWrites": transaction.cacheWrites,
        "cache": cache,
        "peerUpdates": transaction.peerUpdates
    ]
}
