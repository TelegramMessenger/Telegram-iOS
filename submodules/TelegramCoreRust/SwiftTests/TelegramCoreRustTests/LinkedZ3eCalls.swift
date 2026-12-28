#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias Z3eFields = [String: Any]

private final class Z3eBignum: NSObject, MTBignum {
    var value: [UInt8] = []
}

private func z3eNorm(_ bytes: [UInt8]) -> [UInt8] {
    Array(bytes.drop(while: { $0 == 0 }))
}

private final class Z3eBignumContext: NSObject, MTBignumContext {
    let power: ([UInt8]) -> [UInt8]

    init(power: @escaping ([UInt8]) -> [UInt8]) {
        self.power = power
    }

    private func read(_ number: MTBignum) -> [UInt8] {
        (number as! Z3eBignum).value
    }

    private func write(_ number: MTBignum, _ bytes: [UInt8]) {
        (number as! Z3eBignum).value = z3eNorm(bytes)
    }

    func create() -> MTBignum { Z3eBignum() }
    func clone(_ other: MTBignum) -> MTBignum {
        let r = Z3eBignum()
        r.value = self.read(other)
        return r
    }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {
        self.write(bignum, (0 ..< 8).reversed().map { UInt8(truncatingIfNeeded: value >> (UInt($0) * 8)) })
    }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure() }
    func assignBin(to bignum: MTBignum, value: Data) {
        (bignum as! Z3eBignum).value = [UInt8](value)
    }
    func assignOne(to bignum: MTBignum) { self.write(bignum, [1]) }
    func assignZero(to bignum: MTBignum) { self.write(bignum, []) }
    func isOne(_ bignum: MTBignum) -> Bool { z3eNorm(self.read(bignum)) == [1] }
    func isZero(_ bignum: MTBignum) -> Bool { z3eNorm(self.read(bignum)).isEmpty }
    func getBin(_ bignum: MTBignum) -> Data { Data(self.read(bignum)) }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { 1 }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 {
        let lhs = z3eNorm(self.read(a))
        let rhs = z3eNorm(self.read(b))
        if lhs.count != rhs.count { return lhs.count < rhs.count ? -1 : 1 }
        if lhs == rhs { return 0 }
        return lhs.lexicographicallyPrecedes(rhs) ? -1 : 1
    }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { false }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { false }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { false }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        (result as! Z3eBignum).value = self.power(self.read(a))
        return true
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { false }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        let lhs = z3eNorm(self.read(a))
        let rhs = z3eNorm(self.read(b))
        var output = lhs
        var borrow = 0
        for offset in 0 ..< output.count {
            var digit = Int(output[output.count - 1 - offset]) - borrow - (offset < rhs.count ? Int(rhs[rhs.count - 1 - offset]) : 0)
            borrow = digit < 0 ? 1 : 0
            if digit < 0 { digit += 256 }
            output[output.count - 1 - offset] = UInt8(digit)
        }
        self.write(result, output)
        return true
    }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { false }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        let bits = z3eNorm(self.read(b)).reduce(0) { $0 * 256 + Int($1) }
        var output = [UInt8](repeating: 0, count: bits / 8 + 1)
        output[0] = 1 << (bits % 8)
        self.write(result, output)
        return true
    }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { false }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        self.read(a).reduce(UInt(0)) { ($0 * 256 + UInt($1)) % mod }
    }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool {
        let bytes = z3eNorm(self.read(a))
        var out: [UInt8] = []
        var carry: UInt8 = 0
        for b in bytes {
            out.append((b >> 1) | carry)
            carry = (b & 1) << 7
        }
        self.write(result, out)
        return true
    }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
}

private final class Z3eCallKeychain: NSObject, MTKeychain {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {
        lock.lock()
        defer { lock.unlock() }
        values[group + "/" + aKey] = object
    }

    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! {
        lock.lock()
        defer { lock.unlock() }
        return values[group + "/" + aKey] as? [AnyHashable: Any]
    }

    func number(forKey aKey: String!, group: String!) -> NSNumber! {
        lock.lock()
        defer { lock.unlock() }
        return values[group + "/" + aKey] as? NSNumber
    }

    func removeObject(forKey aKey: String!, group: String!) {
        lock.lock()
        defer { lock.unlock() }
        values.removeValue(forKey: group + "/" + aKey)
    }
}

private final class Z3eCrypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext {
        Z3eBignumContext { base in
            z3eNorm(base) == [3] ? [UInt8](repeating: 0x41, count: 256) : [UInt8](repeating: 9, count: 256)
        }
    }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private func z3eData(_ value: Any?) throws -> Data {
    let numbers = try XCTUnwrap(value as? [NSNumber])
    return Data(numbers.map(\.uint8Value))
}

private func z3eString(_ value: Any?) throws -> String {
    try XCTUnwrap(value as? String)
}

private final class Z3eEngine: NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let scripted: ScriptedEngine
    let held: Set<String>
    private let lock = NSLock()
    private var parked: [String: [NetworkEngineRequest]] = [:]
    private var counts: [String: Int] = [:]

    init(scripted: ScriptedEngine, held: [String]) {
        self.scripted = scripted
        self.held = Set(held)
    }

    var kind: NetworkEngineKind { self.scripted.kind }
    var datacenterId: Int { self.scripted.datacenterId }
    var requestService: NetworkEngineRequestService { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func count(_ method: String) -> Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.counts[method] ?? 0
    }

    func add(_ request: NetworkEngineRequest) -> Disposable {
        let method = request.shortMetadata.functionName ?? ""
        self.lock.lock()
        self.counts[method, default: 0] += 1
        if self.held.contains(method) {
            self.parked[method, default: []].append(request)
            self.lock.unlock()
            return ActionDisposable {}
        }
        self.lock.unlock()
        return self.scripted.add(request)
    }

    func finish(_ method: String, error: String?, data: Data?) throws {
        self.lock.lock()
        let request = self.parked[method]?.isEmpty == false ? self.parked[method]?.removeFirst() : nil
        self.lock.unlock()
        let parked = try XCTUnwrap(request)
        let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
        if let data {
            parked.completed(.success(.init(result: try XCTUnwrap(parked.parse(data)), info: info)))
        } else {
            parked.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: error ?? ""), info: info)))
        }
    }
}

private func z3eReason(_ reason: CallSessionTerminationReason) -> String {
    switch reason {
    case let .ended(type):
        switch type {
        case .hungUp: return "hungUp"
        case .busy: return "busy"
        case .missed: return "missed"
        case let .switchedToConference(slug): return "switched " + slug
        }
    case let .error(error):
        if case .disconnected = error {
            return "disconnected"
        }
        return "error"
    }
}

private func z3eState(_ state: CallSessionState) -> [Any] {
    switch state {
    case .ringing: return ["ringing"]
    case .accepting: return ["accepting"]
    case .requesting: return ["requesting"]
    case .active: return ["active"]
    case let .switchedToConference(slug): return ["switched", slug]
    case let .dropping(reason): return ["dropping", z3eReason(reason)]
    case let .terminated(id, reason, _): return ["terminated", z3eReason(reason), id.map { $0.id as Any } ?? NSNull()]
    }
}

private func z3eWait(_ condition: @escaping () -> Bool) throws {
    let deadline = Date(timeIntervalSinceNow: 30)
    while !condition() {
        guard Date() < deadline else { throw CocoaError(.userCancelled) }
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
        Thread.sleep(forTimeInterval: 0.002)
    }
}

func observeLinkedZ3eCalls(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Z3eFields = [:]
    try host.withAccount { account, scripted in
        try host.seedUsers([42], in: account)
        let engine = Z3eEngine(scripted: scripted, held: try XCTUnwrap(input["held"] as? [String]))
        let network = Network.makeForTesting(engine: engine, basePath: account.basePath + "/z3e-calls", encryptionProvider: Z3eCrypto())
        network.context.keychain = Z3eCallKeychain()
        for (method, replies) in try XCTUnwrap(input["replies"] as? [String: [Any]]) {
            scripted.enqueue(method, try replies.map { value -> ScriptedEngine.Reply in
                if let error = value as? String { return .error(error) }
                return .value(try z3eData(value))
            })
        }
        var manager: CallSessionManager? = CallSessionManager(postbox: account.postbox, network: network, accountPeerId: account.peerId, maxLayer: 92, versions: [CallSessionManagerImplementationVersion(version: "5.0.0", supportsVideo: false)], addUpdates: { _ in })
        var listeners: [String: Disposable] = [:]
        let watched = Atomic<[String: [[Any]]]>(value: [:])
        let entered = Atomic<Bool>(value: false)
        let gate = DispatchSemaphore(value: 0)
        defer {
            gate.signal()
            listeners.values.forEach { $0.dispose() }
            manager = nil
        }
        func callId(_ action: Z3eFields) throws -> UUID {
            CallSessionManager.getStableIncomingUUID(stableId: try XCTUnwrap(action["id"] as? NSNumber).int64Value)
        }
        func drain() throws {
            for _ in 0 ..< 5 {
                for _ in 0 ..< 2 {
                    scripted.enqueue("help.getNearestDc", [.error("PROBE")])
                    _ = try host.terminal(network.request(Api.functions.help.getNearestDc()))
                }
                _ = try host.first(account.postbox.transaction { _ in true })
            }
        }
        for action in try XCTUnwrap(input["actions"] as? [Z3eFields]) {
            switch try z3eString(action["op"]) {
            case "update":
                let parsed = Api.parse(TelegramApi.Buffer(data: try z3eData(action["call"])))
                manager?.updateSession(try XCTUnwrap(parsed as? Api.PhoneCall), completion: { _ in })
            case "watch":
                let name = String(try XCTUnwrap(action["id"] as? NSNumber).int64Value)
                let block = action["block"] as? String
                listeners[name] = try XCTUnwrap(manager).callState(internalId: try callId(action)).start(next: { session in
                    let value = z3eState(session.state)
                    _ = watched.modify { current in
                        var current = current
                        current[name, default: []].append(value)
                        return current
                    }
                    if let block, value.first as? String == block, !entered.swap(true) {
                        _ = gate.wait(timeout: .now() + 30)
                    }
                })
            case "unwatch":
                let name = String(try XCTUnwrap(action["id"] as? NSNumber).int64Value)
                listeners.removeValue(forKey: name)?.dispose()
            case "flush":
                _ = try host.first(try XCTUnwrap(manager).ringingStates())
            case "accept":
                manager?.accept(internalId: try callId(action))
            case "conference":
                manager?.createConferenceIfNecessary(internalId: try callId(action))
            case "drop":
                manager?.drop(internalId: try callId(action), reason: .hangUp, debugLog: .single(nil))
            case "release":
                manager = nil
            case "entered":
                try z3eWait { entered.with { $0 } }
            case "unblock":
                gate.signal()
            case "fail":
                try engine.finish(try z3eString(action["method"]), error: try z3eString(action["error"]), data: nil)
            case "answer":
                try engine.finish(try z3eString(action["method"]), error: nil, data: try z3eData(action["data"]))
            case "requests":
                let method = try z3eString(action["method"])
                let count = try XCTUnwrap(action["count"] as? NSNumber).intValue
                try z3eWait { engine.count(method) >= count }
            case "watched":
                let name = String(try XCTUnwrap(action["id"] as? NSNumber).int64Value)
                let count = try XCTUnwrap(action["count"] as? NSNumber).intValue
                try z3eWait { (watched.with { $0[name] }?.count ?? 0) >= count }
            case "drain":
                try drain()
            case "settle":
                Thread.sleep(forTimeInterval: try XCTUnwrap(action["ms"] as? NSNumber).doubleValue / 1000.0)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        try drain()
        var counts: Z3eFields = [:]
        for method in try XCTUnwrap(input["methods"] as? [String]) {
            counts[method] = engine.count(method)
        }
        output = ["watched": watched.with { $0 }, "requests": counts]
    }
    return output
}
#endif
