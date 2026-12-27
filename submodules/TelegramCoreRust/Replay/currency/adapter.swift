enum NoError: Error {}

struct Signal<Value, Failure: Error> {
    let resolve: () -> Result<Value, Failure>

    static func single(_ value: Value) -> Self {
        Self { .success(value) }
    }
}

precedencegroup CurrencyReplayPipe {
    associativity: left
    higherThan: AssignmentPrecedence
}

infix operator |> : CurrencyReplayPipe

func |> <Input, Output>(input: Input, transform: (Input) -> Output) -> Output {
    transform(input)
}

func map<Input, Output, Failure: Error>(_ transform: @escaping (Input) -> Output) -> (Signal<Input, Failure>) -> Signal<Output, Failure> {
    { signal in Signal { signal.resolve().map(transform) } }
}

func mapToSignal<Input, Output, Failure: Error>(_ transform: @escaping (Input) -> Signal<Output, Failure>) -> (Signal<Input, Failure>) -> Signal<Output, Failure> {
    { signal in Signal { signal.resolve().flatMap { transform($0).resolve() } } }
}

func `catch`<Value, Failure: Error, RecoveryFailure: Error>(_ recover: @escaping (Failure) -> Signal<Value, RecoveryFailure>) -> (Signal<Value, Failure>) -> Signal<Value, RecoveryFailure> {
    { signal in
        Signal {
            switch signal.resolve() {
            case let .success(value):
                return .success(value)
            case let .failure(error):
                return recover(error).resolve()
            }
        }
    }
}

enum Api {
    enum CurrencyRate {
        struct Fields {
            let currency: String
            let rate: Double
        }

        case currencyRate(Fields)
    }

    enum payments {
        enum CurrencyRates {
            struct Fields {
                let rates: [Api.CurrencyRate]
            }

            case currencyRates(Fields)
        }
    }

    enum functions {
        enum payments {
            static func getCurrencyRates() -> CurrencyReplayRequest {
                CurrencyReplayRequest(method: "payments.getCurrencyRates")
            }
        }
    }
}

enum Namespaces {
    enum CachedItemCollection {
        static let cachedCurrencyRates: Int8 = 56
    }
}

struct ValueBoxKey: Hashable {
    let length: Int
}

struct ItemCacheEntryId: Hashable {
    let collectionId: Int8
    let key: ValueBoxKey
}

struct CodableEntry {
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init?<Value: Encodable>(_ value: Value) {
        guard let data = try? PropertyListEncoder().encode(value) else { return nil }
        self.data = data
    }

    func get<Value: Decodable>(_ type: Value.Type) -> Value? {
        try? PropertyListDecoder().decode(type, from: data)
    }
}

struct CurrencyReplayCacheRecord: Codable {
    let rates: [CurrencyRate]
    let timestamp: Int32
}

struct CurrencyReplayRequest {
    let method: String
}

struct CurrencyReplayRPCError: Error {
    let code: String
}

final class CurrencyReplayScript {
    var events: [[String: Any]] = []
    var clock: ArraySlice<Double>
    var response: Result<Api.payments.CurrencyRates, CurrencyReplayRPCError>?

    init(clock: [Double], response: Result<Api.payments.CurrencyRates, CurrencyReplayRPCError>?) {
        self.clock = clock[...]
        self.response = response
    }
}

struct Date {
    static let scriptKey = "currencyReplayScript"
    let timeIntervalSince1970: Double

    init() {
        let script = Thread.current.threadDictionary[Self.scriptKey] as! CurrencyReplayScript
        script.events.append(["kind": "clockRead"])
        timeIntervalSince1970 = script.clock.popFirst()!
    }
}

final class CurrencyReplayTransaction {
    let script: CurrencyReplayScript
    var entries: [ItemCacheEntryId: CodableEntry] = [:]

    init(script: CurrencyReplayScript) {
        self.script = script
    }

    func retrieveItemCacheEntry(id: ItemCacheEntryId) -> CodableEntry? {
        script.events.append(["kind": "cacheRead", "collectionId": id.collectionId, "keyLength": id.key.length])
        return entries[id]
    }

    func putItemCacheEntry(id: ItemCacheEntryId, entry: CodableEntry) {
        entries[id] = entry
        script.events.append(["kind": "cacheWrite", "collectionId": id.collectionId, "keyLength": id.key.length, "entry": renderCurrencyCache(entry)])
    }
}

struct CurrencyReplayPostbox {
    let store: CurrencyReplayTransaction

    func transaction<Value>(_ action: @escaping (CurrencyReplayTransaction) -> Value) -> Signal<Value, NoError> {
        Signal { .success(action(store)) }
    }
}

struct CurrencyReplayNetwork {
    let script: CurrencyReplayScript

    func request(_ request: CurrencyReplayRequest) -> Signal<Api.payments.CurrencyRates, CurrencyReplayRPCError> {
        Signal {
            script.events.append(["kind": "request", "method": request.method])
            guard let response = script.response else { fatalError("Unexpected currency rates request") }
            script.response = nil
            return response
        }
    }
}

struct Account {
    let postbox: CurrencyReplayPostbox
    let network: CurrencyReplayNetwork
}

func decodeCurrencyRates(_ rows: [[String: String]]) -> [CurrencyRate] {
    rows.map { CurrencyRate(currency: $0["currency"]!, rate: Double(bitPattern: UInt64($0["rateBits"]!)!)) }
}

func encodeCurrencyRates(_ rates: [CurrencyRate]) -> [[String: String]] {
    rates.map { ["currency": $0.currency, "rateBits": String($0.rate.bitPattern)] }
}

func renderCurrencyCache(_ entry: CodableEntry?) -> Any {
    guard let entry else { return NSNull() }
    guard let record = entry.get(CurrencyReplayCacheRecord.self) else { return ["invalid": true] }
    return ["timestamp": record.timestamp, "rates": encodeCurrencyRates(record.rates)] as [String: Any]
}

func run(_ x: [String: Any]) -> Any {
    let response: Result<Api.payments.CurrencyRates, CurrencyReplayRPCError>?
    if let rpc = x["rpc"] as? [String: Any] {
        if let code = rpc["error"] as? String {
            response = .failure(CurrencyReplayRPCError(code: code))
        } else {
            let rates = decodeCurrencyRates(rpc["rates"] as! [[String: String]])
            response = .success(.currencyRates(.init(rates: rates.map {
                .currencyRate(.init(currency: $0.currency, rate: $0.rate))
            })))
        }
    } else {
        response = nil
    }

    let script = CurrencyReplayScript(clock: x["clock"] as! [Double], response: response)
    let store = CurrencyReplayTransaction(script: script)
    let cacheId = ItemCacheEntryId(collectionId: 56, key: ValueBoxKey(length: 0))
    if let cache = x["cache"] as? [String: Any] {
        if cache["invalid"] as? Bool == true {
            store.entries[cacheId] = CodableEntry(data: Data([0]))
        } else {
            let record = CurrencyReplayCacheRecord(rates: decodeCurrencyRates(cache["rates"] as! [[String: String]]), timestamp: cache["timestamp"] as! Int32)
            store.entries[cacheId] = CodableEntry(record)!
        }
    }

    let threadState = Thread.current.threadDictionary
    threadState[Date.scriptKey] = script
    defer { threadState.removeObject(forKey: Date.scriptKey) }

    let account = Account(postbox: CurrencyReplayPostbox(store: store), network: CurrencyReplayNetwork(script: script))
    guard case let .success(rates) = _internal_currencyRates(account: account).resolve() else {
        fatalError("Currency rates failed outside the scripted RPC")
    }
    let emission: Any
    if let rates {
        emission = encodeCurrencyRates(rates)
    } else {
        emission = NSNull()
    }
    script.events.append(["kind": "next", "rates": emission])
    script.events.append(["kind": "completed"])
    return ["events": script.events, "cache": renderCurrencyCache(store.entries[cacheId])] as [String: Any]
}
