#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedBackupState {
    private let condition = NSCondition()
    private var events: [Any] = []
    private var taken = 0
    private var replies: [String] = []
    private var values: [[UInt8]] = []
    var requests: [NetworkEngineRequest] = []
    var engines = 0

    func add(_ value: [Any]) {
        condition.lock()
        events.append(value)
        condition.broadcast()
        condition.unlock()
    }

    func take() -> [Any] {
        condition.lock()
        defer { condition.unlock() }
        let result = Array(events[taken...])
        taken = events.count
        return result
    }

    func wait(_ count: Int) throws {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(30)
        while events.count - taken < count {
            guard condition.wait(until: deadline) else {
                throw CocoaError(.userCancelled, userInfo: ["events": "\(events[taken...])"])
            }
        }
    }

    func push(reply: String) {
        condition.lock()
        replies.append(reply)
        condition.unlock()
    }

    func push(value: [UInt8]) {
        condition.lock()
        values.append(value)
        condition.unlock()
    }

    func reply() -> String {
        condition.lock()
        defer { condition.unlock() }
        return replies.isEmpty ? "error" : replies.removeFirst()
    }

    func value() -> [UInt8] {
        condition.lock()
        defer { condition.unlock() }
        return values.isEmpty ? [] : values.removeFirst()
    }
}

private final class LinkedBackupProtocol: URLProtocol {
    static let state = Atomic<LinkedBackupState?>(value: nil)
    private var finished = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let state = LinkedBackupProtocol.state.with({ $0 }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let items = components.queryItems ?? []
        let item = { (name: String) -> String in items.first(where: { $0.name == name })?.value ?? "" }
        let reply = state.reply()
        state.add(["dns", components.scheme ?? "", components.host ?? "", components.path, item("name"), item("type"), item("random_padding").count, items.count])
        switch reply {
        case "hold":
            return
        case "error":
            finished = true
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        default:
            finished = true
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        if !finished {
            LinkedBackupProtocol.state.with({ $0 })?.add(["stopped"])
        }
    }
}

private final class LinkedBackupNumber: NSObject, MTBignum {
    var value: [UInt8] = []
}

private final class LinkedBackupKey: NSObject, MTRsaPublicKey {}

private final class LinkedBackupBignums: NSObject, MTBignumContext {
    let state: LinkedBackupState

    init(state: LinkedBackupState) {
        self.state = state
    }

    func create() -> MTBignum { LinkedBackupNumber() }
    func clone(_ other: MTBignum) -> MTBignum { preconditionFailure("unused") }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) { preconditionFailure("unused") }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure("unused") }
    func assignBin(to bignum: MTBignum, value: Data) { (bignum as! LinkedBackupNumber).value = [UInt8](value) }
    func assignOne(to bignum: MTBignum) { preconditionFailure("unused") }
    func assignZero(to bignum: MTBignum) { preconditionFailure("unused") }
    func isOne(_ bignum: MTBignum) -> Bool { preconditionFailure("unused") }
    func isZero(_ bignum: MTBignum) -> Bool { preconditionFailure("unused") }
    func getBin(_ bignum: MTBignum) -> Data { Data((bignum as! LinkedBackupNumber).value) }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { preconditionFailure("unused") }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 { preconditionFailure("unused") }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure("unused") }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure("unused") }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure("unused") }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        state.add(["x", (a as! LinkedBackupNumber).value.map { String(format: "%02x", $0) }.joined()])
        (result as! LinkedBackupNumber).value = state.value()
        return true
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure("unused") }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure("unused") }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure("unused") }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure("unused") }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { preconditionFailure("unused") }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt { preconditionFailure("unused") }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { preconditionFailure("unused") }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { LinkedBackupNumber() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { LinkedBackupNumber() }
}

private final class LinkedBackupCrypto: NSObject, EncryptionProvider {
    let state: LinkedBackupState

    init(state: LinkedBackupState) {
        self.state = state
    }

    func createBignumContext() -> MTBignumContext { LinkedBackupBignums(state: state) }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure("unused") }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure("unused") }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { LinkedBackupKey() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure("unused") }
}

private final class LinkedBackupSession: NetworkEngineSession, NetworkEngineRequestService {
    let datacenterId: Int
    let index: Int
    let state: LinkedBackupState?

    init(datacenterId: Int, index: Int, state: LinkedBackupState?) {
        self.datacenterId = datacenterId
        self.index = index
        self.state = state
    }

    var requestService: NetworkEngineRequestService { self }
    func setPaused(_ paused: Bool) { state?.add(["paused", index, paused]) }
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() { state?.add(["stop", index]) }

    func add(_ request: NetworkEngineRequest) -> Disposable {
        state?.requests.append(request)
        state?.add(["add", index, request.payload.map { String(format: "%02x", $0) }.joined()])
        return ActionDisposable { [state, index] in
            state?.add(["cancel", index])
        }
    }
}

private final class LinkedBackupEngine: NetworkEngine {
    let kind: NetworkEngineKind = .rust
    let index: Int
    let state: LinkedBackupState?

    init(index: Int, state: LinkedBackupState?) {
        self.index = index
        self.state = state
    }

    func activate() { state?.add(["activate", index]) }
    func deactivate() { state?.add(["deactivate", index]) }

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
        var roleValue: Any = "main"
        if case let .worker(masterDatacenterId, isMedia, isCdn) = role {
            roleValue = [masterDatacenterId, isMedia, isCdn] as [Any]
        }
        state?.add(["session", index, datacenterId, roleValue, usageCalculationInfo != nil, delegate != nil])
        return LinkedBackupSession(datacenterId: datacenterId, index: index, state: state)
    }
}

private final class LinkedBackupFactory: NetworkEngineFactory {
    let state: LinkedBackupState

    init(state: LinkedBackupState) {
        self.state = state
    }

    func makeEngine(context: MTContext) -> NetworkEngine {
        let index = state.engines
        state.engines += 1
        let environment = context.apiEnvironment
        var overrides: [[Any]] = []
        for (key, value) in environment.datacenterAddressOverrides ?? [:] {
            let address = value as! MTDatacenterAddress
            overrides.append(["\(key)", address.ip ?? "", Int(address.port), address.secret.map { $0.map { String(format: "%02x", $0) }.joined() } ?? "-", address.preferForMedia, address.restrictToTcp, address.cdn, address.preferForProxy])
        }
        state.add(["engine", index, context.isTestingEnvironment, context.useTempAuthKeys, environment.disableUpdates, overrides])
        return LinkedBackupEngine(index: index, state: state)
    }
}

func observeLinkedNetBackup(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    let state = LinkedBackupState()
    _ = LinkedBackupProtocol.state.swap(state)
    URLProtocol.registerClass(LinkedBackupProtocol.self)
    defer {
        URLProtocol.unregisterClass(LinkedBackupProtocol.self)
        _ = LinkedBackupProtocol.state.swap(nil)
    }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("linked-backup-\(UUID().uuidString)").path
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: directory) }
    let crypto = LinkedBackupCrypto(state: state)
    let network = Network.makeForTesting(engine: LinkedBackupEngine(index: -1, state: nil), basePath: directory, encryptionProvider: crypto)
    let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: crypto, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: LinkedBackupFactory(state: state))
    var disposables: [String: Disposable] = [:]
    var trace: [Any] = []
    for a in input["actions"] as! [[Any]] {
        switch a[0] as! String {
        case "enable":
            network.enableBackupDiscovery(arguments: arguments, phone: a[1] as? String)
        case "discover":
            disposables[a[1] as! String] = network.context.discover!()
        case "serve":
            state.push(reply: a[1] as! String)
        case "value":
            let hex = Array(a[1] as! String)
            state.push(value: stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0 ... $0 + 1]), radix: 16)! })
        case "await":
            try state.wait(a[1] as! Int)
        case "settle":
            Thread.sleep(forTimeInterval: a[1] as! Double)
        case "succeed":
            let request = state.requests[a[1] as! Int]
            let hex = Array(a[2] as! String)
            let bytes = Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0 ... $0 + 1]), radix: 16)! })
            let result = request.parse(bytes)!
            request.completed(.success(NetworkEngineResponse(result: result, info: NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0))))
        case "fail":
            let request = state.requests[a[1] as! Int]
            state.add(["retry", request.shouldContinueAfterError(NetworkEngineErrorContext(floodWaitSeconds: 1, floodWaitErrorText: "FLOOD_WAIT_1", internalServerErrorCount: 0))])
            request.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: 500, errorDescription: "FIXTURE"), info: NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0))))
        case "dispose":
            disposables[a[1] as! String]!.dispose()
        case "addresses":
            let list: [Any] = network.context.addressSetForDatacenter(withId: a[1] as! Int).addressList
            state.add(["addresses", a[1] as! Int, list.map { value -> [Any] in
                let address = value as! MTDatacenterAddress
                return [address.ip ?? "", Int(address.port), address.secret.map { $0.map { String(format: "%02x", $0) }.joined() } ?? "-", address.preferForMedia, address.restrictToTcp, address.cdn, address.preferForProxy]
            }])
        case "take":
            trace.append(state.take())
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return trace
}
#endif
