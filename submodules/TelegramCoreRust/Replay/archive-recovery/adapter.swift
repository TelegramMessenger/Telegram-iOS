public struct PeerId: Hashable {
    public struct Namespace: Hashable {
        static let max = Self(rawValue: 7)
        let rawValue: Int32
        static func _internalFromInt32Value(_ value: Int32) -> Self { Self(rawValue: value) }
    }

    typealias Id = Int64
    let namespace: Namespace
    let id: Id
}

extension Int64 {
    static func _internalFromInt64Value(_ value: Int64) -> Int64 { value }
}

public struct PeerGroupId: Hashable {
    let rawValue: Int32
    static let root = Self(rawValue: 0)
    static func group(_ value: Int32) -> Self { Self(rawValue: value) }
}

struct MessageId: Hashable {
    let peerId: PeerId
    let namespace: Int32
    let id: Int32
}

struct MessageIndex: Hashable {
    let id: MessageId
    let timestamp: Int32
}

struct ChatListHole: Hashable {
    let index: MessageIndex
}

struct ChatListHolesEntry: Hashable {
    let groupId: PeerGroupId
    let hole: ChatListHole
}

private struct ParsedDialogs { let itemIds: [Int] }

struct FetchedChats {
    var archiveWasLeftOut: Bool
    let peerGroupIds: [Int: PeerGroupId]
    var lowerNonPinnedIndex: MessageIndex? = nil
    var archivedDialogs: Api.messages.Dialogs? = nil
}

public final class ValueBoxKey {
    let length: Int
    var prefix: Int32 = 0
    init(length: Int) { self.length = length }
    func setInt32(_ offset: Int, value: Int32) { prefix = value }
}

struct PreferencesEntry {
    init<T: Codable & Equatable>(_ value: T) {}
}

final class Transaction {
    var preferences: [Int32: PreferencesEntry] = [:]
    var holes: [PeerGroupId: Set<ChatListHole>] = [:]
    var writes: [[String: Any]] = []
    func getPreferencesEntry(key: ValueBoxKey) -> PreferencesEntry? { preferences[key.prefix] }
    func setPreferencesEntry(key: ValueBoxKey, value: PreferencesEntry?) {
        preferences[key.prefix] = value
        writes.append(["key": key.prefix, "bytes": key.length, "present": value != nil])
    }
    func addChatListHole(groupId: PeerGroupId, hole: ChatListHole) { holes[groupId, default: []].insert(hole) }
    func allChatListHoles(groupId: PeerGroupId) -> Set<ChatListHole> { holes[groupId] ?? [] }
    func replaceChatListHole(groupId: PeerGroupId, index: MessageIndex, hole: ChatListHole?) {
        holes[groupId, default: []].remove(ChatListHole(index: index))
        if let hole { addChatListHole(groupId: groupId, hole: hole) }
    }
}

struct PostboxViewKey: Hashable {
    let keys: Set<Int32>
    static func preferences(keys: Set<ValueBoxKey>) -> Self { Self(keys: Set(keys.map(\.prefix))) }
}

extension ValueBoxKey: Hashable {
    public static func ==(lhs: ValueBoxKey, rhs: ValueBoxKey) -> Bool { lhs.prefix == rhs.prefix && lhs.length == rhs.length }
    public func hash(into hasher: inout Hasher) { hasher.combine(prefix); hasher.combine(length) }
}

struct PreferencesView { let values: [ValueBoxKey: PreferencesEntry] }
struct CombinedView { let views: [PostboxViewKey: Any] }
struct Postbox {
    let preferences: [ValueBoxKey: PreferencesEntry]
    func combinedView(keys: [PostboxViewKey]) -> Signal<CombinedView, NoError> {
        .single(CombinedView(views: Dictionary(uniqueKeysWithValues: keys.map { key in
            (key, PreferencesView(values: preferences.filter { key.keys.contains($0.key.prefix) }))
        })))
    }
}

enum FetchChatListLocation { case general, group(PeerGroupId) }
struct MTRpcError: Error {
    let errorCode: Int32
    var errorDescription: String? = nil
}
enum NoError: Error {}

protocol Disposable {}
final class MetaDisposable: Disposable {}
final class DisposableSet: Disposable { func add(_ disposable: Disposable) {} }
struct Subscriber<Value, Failure: Error> {}

struct Signal<Value, Failure: Error> {
    var values: [Value] = []
    var error: Failure? = nil
    var events: [[String: Any]] = []
    var subscribe: ((Subscriber<Value, Failure>) -> Disposable)? = nil

    init(values: [Value] = [], error: Failure? = nil, events: [[String: Any]] = []) {
        self.values = values
        self.error = error
        self.events = events
    }

    init(_ subscribe: @escaping (Subscriber<Value, Failure>) -> Disposable) { self.subscribe = subscribe }
    static func single(_ value: Value) -> Self { Self(values: [value]) }
    static func fail(_ error: Failure) -> Self { Self(error: error) }
    static func complete() -> Self { Self() }
}

infix operator |>: AdditionPrecedence
func |> <Value, Output>(value: Value, transform: (Value) -> Output) -> Output { transform(value) }

func map<Input, Output, Failure>(_ transform: @escaping (Input) -> Output) -> (Signal<Input, Failure>) -> Signal<Output, Failure> {
    { signal in Signal(values: signal.values.map(transform), error: signal.error, events: signal.events) }
}

func mapToSignal<Input, Output, Failure>(_ transform: @escaping (Input) -> Signal<Output, Failure>) -> (Signal<Input, Failure>) -> Signal<Output, Failure> {
    { signal in
        let results = signal.values.map(transform)
        return Signal(values: results.flatMap(\.values), error: signal.error ?? results.compactMap(\.error).first, events: signal.events + results.flatMap(\.events))
    }
}

func distinctUntilChanged<Value: Equatable, Failure>(_ signal: Signal<Value, Failure>) -> Signal<Value, Failure> {
    var result = signal
    result.values = signal.values.reduce(into: []) { values, value in
        if values.last != value { values.append(value) }
    }
    return result
}

func `catch`<Value, Failure, OutputFailure>(_ recover: @escaping (Failure) -> Signal<Value, OutputFailure>) -> (Signal<Value, Failure>) -> Signal<Value, OutputFailure> {
    { signal in
        let recovered = signal.error.map(recover)
        return Signal(values: signal.values + (recovered?.values ?? []), error: recovered?.error, events: signal.events + (recovered?.events ?? []))
    }
}

struct Queue { static func concurrentDefaultQueue() -> Self { Self() } }

func retry<Value, Failure>(retryOnError: @escaping (Failure) -> Bool, delayIncrement: Double, maxDelay: Double, maxRetries: Int?, onQueue: Queue) -> (Signal<Value, Failure>) -> Signal<Value, Failure> {
    { signal in
        var result = signal
        result.events.append(["retry": signal.error.map(retryOnError) as Any? ?? NSNull(), "delayIncrement": delayIncrement, "maxDelay": maxDelay, "maxRetries": maxRetries as Any? ?? NSNull()])
        return result
    }
}

func delay<Value, Failure>(_ interval: Double, queue: Queue) -> (Signal<Value, Failure>) -> Signal<Value, Failure> {
    { signal in
        var result = signal
        result.events.append(["delay": interval])
        return result
    }
}

func then<Value, Failure>(_ next: Signal<Value, Failure>) -> (Signal<Value, Failure>) -> Signal<Value, Failure> {
    { first in Signal(values: first.values + next.values, error: first.error ?? next.error, events: first.events + next.events) }
}

struct Api {
    enum InputPeer { case inputPeerEmpty }
    enum messages { enum Dialogs { case dialogs, dialogsNotModified } }
    enum functions {
        enum updates {
            static func getState() -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Int>) { makeRequest(["method": "getState"]) }
        }
        enum messages {
            static func getDialogs(flags: Int32, folderId: Int32, offsetDate: Int32, offsetId: Int32, offsetPeer: InputPeer, limit: Int32, hash: Int64) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Api.messages.Dialogs>) {
                makeRequest(["method": "getDialogs", "flags": flags, "folderId": folderId, "offsetDate": offsetDate, "offsetId": offsetId, "offsetPeer": String(describing: offsetPeer), "limit": limit, "hash": hash])
            }
            static func getDialogFilters() -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Int>) { makeRequest(["method": "getDialogFilters"]) }
        }
    }
}

func makeRequest<T>(_ fields: [String: Any]) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<T>) { (FunctionDescription(fields: fields), Buffer(data: Data()), DeserializeFunctionResponse()) }
struct FunctionDescription { let fields: [String: Any] }
struct Buffer {
    let data: Data
    func makeData() -> Data { data }
}
struct DeserializeFunctionResponse<T> { func parse(_ buffer: Buffer) -> T? { nil } }
struct BoxedMessage {
    let body: Any
    init(_ body: Any) { self.body = body }
}

protocol NetworkRequestDependencyTag {
    func shouldDependOn(other: NetworkRequestDependencyTag) -> Bool
}
func networkRequestDependency(tag: NetworkRequestDependencyTag) -> (NetworkRequestDependencyTag) -> Bool { tag.shouldDependOn }
struct WrappedFunctionDescription { let value: FunctionDescription; init(_ value: FunctionDescription) { self.value = value } }
struct WrappedShortFunctionDescription { init(_ value: FunctionDescription) {} }
struct WrappedRequestMetadata { let metadata: WrappedFunctionDescription; let tag: NetworkRequestDependencyTag }
struct WrappedRequestShortMetadata { let shortMetadata: WrappedShortFunctionDescription }
struct NetworkEngineRequestOptions { let isLaunchLead: Bool }
struct NetworkEngineResponseInfo {}
struct NetworkEngineResponse { let result: Any; let info: NetworkEngineResponseInfo }
struct NetworkEngineFailure: Error { let error: MTRpcError }
struct NetworkEngineErrorContext {
    let floodWaitSeconds: Int
    let floodWaitErrorText: String?
    let internalServerErrorCount: Int
}
struct NetworkEngineRequest {
    let payload: Data
    let metadata: WrappedRequestMetadata
    let shortMetadata: WrappedRequestShortMetadata
    let parse: (Data) -> Any?
    let options: NetworkEngineRequestOptions
    let shouldContinueAfterError: (NetworkEngineErrorContext) -> Bool
    let dependsOn: (NetworkRequestDependencyTag) -> Bool
    let acknowledged: (() -> Void)?
    let progress: (() -> Void)?
    let completed: (Result<NetworkEngineResponse, NetworkEngineFailure>) -> Void
}
struct NetworkFirstLaunchBatch {}
private struct FirstLaunchBatchCollector {
    let subscriber: Subscriber<NetworkFirstLaunchBatch, MTRpcError>
    func stateAnswered(_ result: FirstLaunchBatchAnswer<Int>) {}
    func pageAnswered(root: Bool, _ result: FirstLaunchBatchAnswer<Api.messages.Dialogs>) {}
    func foldersAnswered(_ result: FirstLaunchBatchAnswer<Int>) {}
}

final class RequestGate {
    var requests: [NetworkEngineRequest] = []
    func add(_ request: NetworkEngineRequest, to service: Int) -> Disposable {
        requests.append(request)
        return MetaDisposable()
    }
}

final class LaunchLead {
    var available = true
    func swap(_ value: Bool) -> Bool {
        let previous = available
        available = value
        return previous
    }
}

final class Network {
    let requestService = 0
    let requestGate = RequestGate()
    let launchLeadAvailable = LaunchLead()
    var error: MTRpcError?
    func request(_ data: (FunctionDescription, Buffer, DeserializeFunctionResponse<Api.messages.Dialogs>), failOnServerErrors: Bool) -> Signal<Api.messages.Dialogs, MTRpcError> {
        let events = [data.0.fields.merging(["failOnServerErrors": failOnServerErrors], uniquingKeysWith: { _, value in value })]
        return Signal(values: error == nil ? [.dialogs] : [], error: error, events: events)
    }
}

final class Logger {
    static let shared = Logger()
    func log(_ tag: String, _ message: String) {}
}

func fetchedFirstLaunchPage(root: Api.messages.Dialogs, archive: Api.messages.Dialogs?, accountPeerId: PeerId) -> FetchedChats {
    FetchedChats(archiveWasLeftOut: false, peerGroupIds: [:], archivedDialogs: archive)
}

private func observedSignal<Value, Failure>(_ signal: Signal<Value, Failure>, values: [Any], error: Any = NSNull()) -> [String: Any] {
    ["values": values, "error": error, "events": signal.events]
}

private func observedHole(_ hole: ChatListHole) -> [Int64] {
    let index = hole.index
    return [Int64(index.id.peerId.namespace.rawValue), index.id.peerId.id, Int64(index.id.namespace), Int64(index.id.id), Int64(index.timestamp)]
}

private func observedTransaction(_ transaction: Transaction) -> [String: Any] {
    ["writes": transaction.writes, "preferences": transaction.preferences.keys.sorted(), "holes": transaction.holes.keys.sorted { $0.rawValue < $1.rawValue }.flatMap { group in
        transaction.allChatListHoles(groupId: group).map { [Int64(group.rawValue)] + observedHole($0) }.sorted(by: { $0.lexicographicallyPrecedes($1) })
    }]
}

private func holeEntry(_ raw: Int32) -> ChatListHolesEntry {
    ChatListHolesEntry(groupId: .group(raw), hole: topChatListHole)
}

func run(_ input: [String: Any]) -> Any {
    switch input["op"] as! String {
    case "classify-error":
        return (input["codes"] as! [Int32]).map { isServerError(MTRpcError(errorCode: $0)) }
    case "folder-result":
        let source: Signal<Int?, MTRpcError>
        if let code = input["code"] as? Int32 {
            source = .fail(MTRpcError(errorCode: code))
        } else {
            source = .single(input["value"] as? Int)
        }
        let result = folderPageLeftOutAfterServerErrors(source)
        return observedSignal(result, values: result.values.map { $0 as Any? ?? NSNull() }, error: result.error.map(\.errorCode) as Any? ?? NSNull())
    case "dialogs-request":
        let result = observedDialogsRequest(network: Network(), retries: input["retries"] as! Bool,
            requestFolderId: input["group"] as! Int32, timestamp: input["date"] as! Int32,
            id: input["id"] as! Int32, limit: input["limit"] as! Int32, hash: input["hash"] as! Int64)
        return result.events
    case "folder-results":
        let folders = (input["folders"] as! [[String: Any]]).map { folder -> (PeerGroupId, ParsedDialogs?) in
            let chats = (folder["chats"] as? [Int]).map(ParsedDialogs.init)
            return (.group(folder["group"] as! Int32), chats)
        }
        let result = observedFolderResults(folders)
        return ["leftOut": result.archiveWasLeftOut, "groups": result.peerGroupIds.keys.sorted().map { [$0, Int(result.peerGroupIds[$0]!.rawValue)] }] as [String: Any]
    case "poll":
        let key = PreferencesKeys.leftOutArchive
        let network = Network()
        network.error = (input["code"] as? Int32).map { MTRpcError(errorCode: $0) }
        let postbox = Postbox(preferences: input["noted"] as! Bool ? [key: PreferencesEntry(false)] : [:])
        let result: Signal<LeftOutArchive, NoError>
        if let pause = input["pause"] as? Double, let maxPause = input["maxPause"] as? Double {
            result = leftOutArchive(postbox: postbox, network: network, pause: pause, maxPause: maxPause)
        } else {
            result = leftOutArchive(postbox: postbox, network: network)
        }
        return observedSignal(result, values: result.values.map { String(describing: $0) })
    case "write":
        let transaction = Transaction()
        return (input["steps"] as! [[String: Any]]).map { step in
            transaction.writes.removeAll()
            let listed = step["listedGroups"] as? [Int32] ?? []
            var fetched = FetchedChats(archiveWasLeftOut: step["leftOut"] as? Bool ?? false,
                peerGroupIds: Dictionary(uniqueKeysWithValues: listed.enumerated().map { ($0.offset, .group($0.element)) }))
            if step["reset"] as? Bool == true {
                if let rootTimestamp = step["rootTimestamp"] as? Int32 {
                    fetched.lowerNonPinnedIndex = MessageIndex(id: topChatListHole.index.id, timestamp: rootTimestamp)
                }
                observedReset(transaction: transaction, fetchedChats: fetched)
            } else {
                observedPageWrite(transaction: transaction, groupId: .group(step["group"] as! Int32), fetchedChats: fetched)
            }
            return observedTransaction(transaction)
        }
    case "holes":
        let state = ManagedChatListHolesState()
        let archiveEntry = holeEntry(1)
        return (input["steps"] as! [[String: Any]]).map { step -> [String: Any] in
            let archive: LeftOutArchive
            switch step["archive"] as! String {
            case "no": archive = .no
            case "waiting": archive = .waiting
            case "answers": archive = .answers
            default: preconditionFailure("Unknown archive state")
            }
            let entries = observedHoles((step["visible"] as! [Int32]).map(holeEntry), archive)
            let updates = observedHoleUpdates(state: state, entries: entries, archive: archive, archiveEntry: archiveEntry)
            return ["entries": entries.map(\.groupId.rawValue), "added": updates.added.keys.map(\.groupId.rawValue).sorted(), "removed": updates.removed.count]
        }
    case "first-launch-page":
        let archive: NetworkFirstLaunchPage
        if let code = input["code"] as? Int32 {
            archive = .error(MTRpcError(errorCode: code))
        } else {
            archive = .dialogs(input["notModified"] as? Bool == true ? .dialogsNotModified : .dialogs)
        }
        let result = observedFirstLaunchPage(rootDialogs: .dialogs, archive: archive, accountPeerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: 1))
        return ["hasDialogs": result.archivedDialogs != nil, "leftOut": result.archiveWasLeftOut]
    case "first-launch-requests":
        let network = Network()
        let batch = network.requestFirstLaunchBatch(rootLimit: input["rootLimit"] as! Int32, archiveLimit: input["archiveLimit"] as! Int32)
        _ = batch.subscribe!(Subscriber())
        let requests = network.requestGate.requests
        return requests.map { request -> [String: Any] in
            let server = NetworkEngineErrorContext(floodWaitSeconds: 0, floodWaitErrorText: nil, internalServerErrorCount: 1)
            let flood = NetworkEngineErrorContext(floodWaitSeconds: 10, floodWaitErrorText: "FLOOD_WAIT_10", internalServerErrorCount: 0)
            var result = request.metadata.metadata.value.fields
            result["lead"] = request.options.isLaunchLead
            result["continueAfterServerError"] = request.shouldContinueAfterError(server)
            result["continueAfterFloodWait"] = request.shouldContinueAfterError(flood)
            result["dependencies"] = requests.indices.filter { request.dependsOn(requests[$0].metadata.tag) }
            return result
        }
    default:
        preconditionFailure("Unknown operation")
    }
}
