struct MemoryBuffer: Hashable {
    let bytes: [UInt8]

    func makeData() -> Data {
        Data(bytes)
    }
}

final class WriteBuffer {
    private var bytes: [UInt8] = []

    func write(_ value: inout Int64, length: Int) {
        let bits = UInt64(bitPattern: value)
        bytes.append(contentsOf: (0..<length).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) })
    }

    func makeReadBufferAndReset() -> MemoryBuffer {
        let result = MemoryBuffer(bytes: bytes)
        bytes = []
        return result
    }
}

public enum NoError {}

public struct Signal<Value, Failure> {
    let values: [Value]
    let failure: Failure?

    static func single(_ value: Value) -> Self {
        Self(values: [value], failure: nil)
    }
}

infix operator |> : AdditionPrecedence

func |> <Value, Result>(_ value: Value, _ transform: (Value) -> Result) -> Result {
    transform(value)
}

func ignoreValues<Value, Failure>(_ source: Signal<Value, Failure>) -> Signal<Never, Failure> {
    Signal(values: [], failure: source.failure)
}

func mapToSignal<Input, Output, Failure>(_ transform: @escaping (Input) -> Signal<Output, Failure>) -> (Signal<Input, Failure>) -> Signal<Output, Failure> {
    { source in
        if let value = source.values.first { return transform(value) }
        return Signal(values: [], failure: source.failure)
    }
}

func `catch`<Value, From, To>(_ recover: @escaping (From) -> Signal<Value, To>) -> (Signal<Value, From>) -> Signal<Value, To> {
    { source in
        if let error = source.failure { return recover(error) }
        return Signal(values: source.values, failure: nil)
    }
}

enum Namespaces {
    enum OrderedItemList {
        static let NewSessionReviews: Int32 = 25
    }
}

var fixtureTimestamp: Double = 0

struct Date {
    var timeIntervalSince1970: Double { fixtureTimestamp }
}

struct AppConfiguration {
    let data: [String: Any]?
}

func currentAppConfiguration(transaction: Transaction) -> AppConfiguration {
    transaction.configuration
}

struct CodableEntry {
    let data: Data

    func get<T: Decodable>(_ type: T.Type) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}

struct OrderedItemListEntry {
    let id: MemoryBuffer
    let contents: CodableEntry
}

struct OrderedItemListView {
    let items: [OrderedItemListEntry]
}

enum PostboxViewKey: Hashable {
    case orderedItemList(id: Int32)
}

struct Views {
    let views: [PostboxViewKey: Any]
}

final class Transaction {
    let configuration: AppConfiguration
    let items: [OrderedItemListEntry]
    var reads: [Int32] = []
    var removed: [(Int32, MemoryBuffer)] = []

    init(configuration: AppConfiguration, items: [OrderedItemListEntry]) {
        self.configuration = configuration
        self.items = items
    }

    func getOrderedListItems(collectionId: Int32) -> [OrderedItemListEntry] {
        reads.append(collectionId)
        return items
    }

    func removeOrderedItemListItem(collectionId: Int32, itemId: MemoryBuffer) {
        removed.append((collectionId, itemId))
    }
}

public final class Postbox {
    let storage: Transaction
    let hasView: Bool
    var subscribed: [Int32] = []

    init(storage: Transaction, hasView: Bool) {
        self.storage = storage
        self.hasView = hasView
    }

    func transaction<Value>(_ body: (Transaction) -> Value) -> Signal<Value, NoError> {
        .single(body(storage))
    }

    func combinedView(keys: [PostboxViewKey]) -> Signal<Views, NoError> {
        var views: [PostboxViewKey: Any] = [:]
        for key in keys {
            switch key {
            case let .orderedItemList(id):
                subscribed.append(id)
                if hasView { views[key] = OrderedItemListView(items: storage.items) }
            }
        }
        return .single(Views(views: views))
    }
}

struct AuthorizationRequest {
    let flags: Int32
    let hash: Int64
    let encryptedRequestsDisabled: Swift.Bool?
    let callRequestsDisabled: Swift.Bool?
}

enum Api {
    enum Bool {
        case boolTrue
        case boolFalse
    }

    enum functions {
        enum account {
            static func changeAuthorizationSettings(flags: Int32, hash: Int64, encryptedRequestsDisabled: Swift.Bool?, callRequestsDisabled: Swift.Bool?) -> AuthorizationRequest {
                AuthorizationRequest(flags: flags, hash: hash, encryptedRequestsDisabled: encryptedRequestsDisabled,
                                     callRequestsDisabled: callRequestsDisabled)
            }
        }
    }
}

enum RpcFailure {
    case rejected
}

final class Network {
    let result: Signal<Api.Bool, RpcFailure>
    var requests: [AuthorizationRequest] = []

    init(_ result: Signal<Api.Bool, RpcFailure>) {
        self.result = result
    }

    func request(_ request: AuthorizationRequest) -> Signal<Api.Bool, RpcFailure> {
        requests.append(request)
        return result
    }
}

struct Account {
    let postbox: Postbox
    let network: Network
}

private func makeReview(_ input: [String: Any]) -> NewSessionReview {
    NewSessionReview(id: Int64(input["id"] as! String)!, device: input["device"] as! String,
                     location: input["location"] as! String, timestamp: input["timestamp"] as! Int32)
}

private func reviewSnapshot(_ review: NewSessionReview) -> [String: Any] {
    ["id": String(review.id), "device": review.device, "location": review.location, "timestamp": review.timestamp]
}

private func observeReviewModel(_ input: [String: Any]) throws -> Any {
    switch input["operation"] as! String {
    case "key":
        return (input["ids"] as! [String]).map { Array(NewSessionReview.Id(id: Int64($0)!).rawValue.makeData()) }
    case "codec":
        let decoder = JSONDecoder()
        let raw = Data((input["stored"] as! String).utf8)
        guard let review = try? decoder.decode(NewSessionReview.self, from: raw) else { return ["accepted": false] }
        var encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(review)) as! [String: Any]
        encoded["id"] = (encoded["id"] as? NSNumber).map { $0.stringValue as Any } ?? NSNull()
        return ["accepted": true, "value": reviewSnapshot(review), "encoded": encoded] as [String: Any]
    case "compare":
        let base = input["review"] as! [String: Any]
        let original = makeReview(base)
        return (input["changes"] as! [[String: Any]]).map { change in
            original == makeReview(base.merging(change, uniquingKeysWith: { _, replacement in replacement }))
        }
    default:
        fatalError("Unknown session review model operation")
    }
}

func run(_ input: [String: Any]) -> Any {
    let operation = input["operation"] as! String
    if ["key", "codec", "compare"].contains(operation) { return try! observeReviewModel(input) }

    fixtureTimestamp = input["now"] as? Double ?? 0
    let entries = (input["items"] as? [[String: Any]] ?? []).map { item -> OrderedItemListEntry in
        let bytes = (item["key"] as! [Int]).map { UInt8($0) }
        let data = Data((item["stored"] as! String).utf8)
        return OrderedItemListEntry(id: MemoryBuffer(bytes: bytes), contents: CodableEntry(data: data))
    }
    let transaction = Transaction(configuration: AppConfiguration(data: input["configuration"] as? [String: Any]), items: entries)
    let postbox = Postbox(storage: transaction, hasView: input["hasView"] as? Bool ?? true)
    let rpcResult: Signal<Api.Bool, RpcFailure>
    switch input["reply"] as? String {
    case "error": rpcResult = Signal(values: [], failure: .rejected)
    case "false": rpcResult = .single(.boolFalse)
    default: rpcResult = .single(.boolTrue)
    }
    let network = Network(rpcResult)
    let account = Account(postbox: postbox, network: network)
    if operation == "view" {
        let reviews = newSessionReviews(postbox: postbox).values.first!
        return ["subscriptions": postbox.subscribed, "reviews": reviews.map(reviewSnapshot)] as [String: Any]
    }
    let completion: Signal<Never, NoError>
    switch operation {
    case "cleanup":
        completion = _internal_cleanupSessionReviews(account: account)
    case "remove":
        completion = removeNewSessionReviews(postbox: postbox, ids: (input["ids"] as! [String]).map { Int64($0)! })
    case "confirm":
        completion = _internal_confirmNewSessionReview(account: account, id: Int64(input["id"] as! String)!)
    default:
        fatalError("Unknown session review flow operation")
    }
    if operation == "confirm" {
        let requests = network.requests.map { request in
            ["flags": request.flags, "hash": String(request.hash),
             "encryptedRequestsDisabled": request.encryptedRequestsDisabled.map { $0 as Any } ?? NSNull(),
             "callRequestsDisabled": request.callRequestsDisabled.map { $0 as Any } ?? NSNull()] as [String: Any]
        }
        return ["requests": requests, "emissions": completion.values.count] as [String: Any]
    }
    return ["reads": transaction.reads,
            "removed": transaction.removed.map { ["collection": $0.0, "key": $0.1.bytes] as [String: Any] },
            "emissions": completion.values.count] as [String: Any]
}
