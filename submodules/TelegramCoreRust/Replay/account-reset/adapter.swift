public struct Signal<Value, Failure> {
    enum Outcome {
        case value(Value)
        case failure(Failure)
    }

    let outcome: Outcome

    static func single(_ value: Value) -> Self {
        Self(outcome: .value(value))
    }

    static func fail(_ error: Failure) -> Self {
        Self(outcome: .failure(error))
    }
}

enum NoError {}

infix operator |> : AdditionPrecedence

func |> <Input, Output>(input: Input, transform: (Input) -> Output) -> Output {
    transform(input)
}

func map<Input, Output, Failure>(_ transform: @escaping (Input) -> Output) -> (Signal<Input, Failure>) -> Signal<Output, Failure> {
    mapToSignal { .single(transform($0)) }
}

func mapToSignal<Input, Output, Failure>(_ transform: @escaping (Input) -> Signal<Output, Failure>) -> (Signal<Input, Failure>) -> Signal<Output, Failure> {
    { source in
        switch source.outcome {
        case let .value(value):
            return transform(value)
        case let .failure(error):
            return .fail(error)
        }
    }
}

func `catch`<Value, From, To>(_ recover: @escaping (From) -> Signal<Value, To>) -> (Signal<Value, From>) -> Signal<Value, To> {
    { source in
        switch source.outcome {
        case let .value(value):
            return .single(value)
        case let .failure(error):
            return recover(error)
        }
    }
}

func mapError<Value, From, To>(_ transform: @escaping (From) -> To) -> (Signal<Value, From>) -> Signal<Value, To> {
    `catch` { .fail(transform($0)) }
}

struct DeleteAccountRequest {
    let flags: Int32
    let reason: String
    let password: String?
}

enum Api {
    enum functions {
        enum account {
            static func deleteAccount(flags: Int32, reason: String, password: String?) -> DeleteAccountRequest {
                DeleteAccountRequest(flags: flags, reason: reason, password: password)
            }
        }
    }
}

struct RpcError {
    let errorDescription: String
}

final class Network {
    let reply: Signal<Bool, RpcError>
    var sent: [DeleteAccountRequest] = []

    init(_ reply: Signal<Bool, RpcError>) {
        self.reply = reply
    }

    func request(_ request: DeleteAccountRequest) -> Signal<Bool, RpcError> {
        sent.append(request)
        return reply
    }
}

enum UnauthorizedStateContents {
    case empty
    case passwordEntry(hint: String, number: String?, code: String?, suggestReset: Bool, syncContacts: Bool)
    case awaitingAccountReset(protectedUntil: Int32, number: String?, syncContacts: Bool)
}

struct UnauthorizedAccountState {
    let isTestingEnvironment: Bool
    let masterDatacenterId: Int32
    let contents: UnauthorizedStateContents
}

struct AuthorizedFixtureState {}

final class Transaction {
    var state: Any?
    var writes = 0

    init(_ state: Any?) {
        self.state = state
    }

    func getState() -> Any? {
        state
    }

    func setState(_ state: UnauthorizedAccountState) {
        writes += 1
        self.state = state
    }
}

final class Postbox {
    let storage: Transaction
    var transactions = 0

    init(_ storage: Transaction) {
        self.storage = storage
    }

    func transaction<Value>(_ body: (Transaction) -> Value) -> Signal<Value, NoError> {
        transactions += 1
        return .single(body(storage))
    }
}

public struct UnauthorizedAccount {
    let network: Network
    let postbox: Postbox
}

let NSTimeIntervalSince1970: Double = 978_307_200
var fixtureUnixTime: Double = 0

func CFAbsoluteTimeGetCurrent() -> Double {
    fixtureUnixTime - NSTimeIntervalSince1970
}

private func initialState(_ raw: [String: Any]?) -> Any? {
    guard let raw else { return nil }
    let kind = raw["kind"] as! String
    if kind == "authorized" { return AuthorizedFixtureState() }

    let contents: UnauthorizedStateContents
    switch kind {
    case "password":
        contents = .passwordEntry(hint: raw["hint"] as! String, number: raw["number"] as? String, code: raw["code"] as? String,
                                  suggestReset: raw["suggestReset"] as! Bool, syncContacts: raw["sync"] as! Bool)
    case "waiting":
        contents = .awaitingAccountReset(protectedUntil: raw["until"] as! Int32, number: raw["number"] as? String, syncContacts: raw["sync"] as! Bool)
    case "empty":
        contents = .empty
    default:
        fatalError("Unknown account reset fixture state")
    }
    return UnauthorizedAccountState(isTestingEnvironment: raw["testing"] as! Bool, masterDatacenterId: raw["dc"] as! Int32, contents: contents)
}

private func serializedState(_ raw: Any?) -> Any {
    if raw is AuthorizedFixtureState { return ["kind": "authorized"] }
    guard let state = raw as? UnauthorizedAccountState else { return NSNull() }
    var output: [String: Any] = ["testing": state.isTestingEnvironment, "dc": state.masterDatacenterId]
    switch state.contents {
    case .empty:
        output["kind"] = "empty"
    case let .passwordEntry(hint, number, code, suggestReset, sync):
        output["kind"] = "password"
        output["hint"] = hint
        output["number"] = number.map { $0 as Any } ?? NSNull()
        output["code"] = code.map { $0 as Any } ?? NSNull()
        output["suggestReset"] = suggestReset
        output["sync"] = sync
    case let .awaitingAccountReset(until, number, sync):
        output["kind"] = "waiting"
        output["until"] = until
        output["number"] = number.map { $0 as Any } ?? NSNull()
        output["sync"] = sync
    }
    return output
}

func run(_ x: [String: Any]) -> Any {
    fixtureUnixTime = x["now"] as! Double
    let reply: Signal<Bool, RpcError>
    if let error = x["error"] as? String {
        reply = .fail(RpcError(errorDescription: error))
    } else {
        reply = .single(x["success"] as! Bool)
    }
    let account = UnauthorizedAccount(network: Network(reply), postbox: Postbox(Transaction(initialState(x["state"] as? [String: Any]))))
    let result: String
    switch performAccountReset(account: account).outcome {
    case .value:
        result = "success"
    case .failure(.generic):
        result = "generic"
    case .failure(.limitExceeded):
        result = "limitExceeded"
    }
    let requests = account.network.sent.map { request in
        ["flags": request.flags, "reason": request.reason, "password": request.password.map { $0 as Any } ?? NSNull()] as [String: Any]
    }
    return ["result": result, "requests": requests, "transactions": account.postbox.transactions,
            "writes": account.postbox.storage.writes, "state": serializedState(account.postbox.storage.state)] as [String: Any]
}
