#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func limbs(_ data: Data) -> [UInt32] {
    var result = [UInt32](repeating: 0, count: (data.count + 3) / 4)
    for (index, byte) in data.reversed().enumerated() {
        result[index / 4] |= UInt32(byte) << UInt32(8 * (index % 4))
    }
    return trimmed(result)
}

private func bytes(_ value: [UInt32]) -> Data {
    var result: [UInt8] = []
    for limb in value.reversed() {
        for shift in [24, 16, 8, 0] {
            result.append(UInt8(truncatingIfNeeded: limb >> UInt32(shift)))
        }
    }
    return Data(result.drop(while: { $0 == 0 }))
}

private func trimmed(_ value: [UInt32]) -> [UInt32] {
    var result = value
    while result.last == 0 {
        result.removeLast()
    }
    return result
}

private func ordered(_ a: [UInt32], _ b: [UInt32]) -> Int {
    if a.count != b.count {
        return a.count < b.count ? -1 : 1
    }
    var index = a.count - 1
    while index >= 0 {
        if a[index] != b[index] {
            return a[index] < b[index] ? -1 : 1
        }
        index -= 1
    }
    return 0
}

private func sum(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result: [UInt32] = []
    var carry: UInt64 = 0
    for index in 0 ..< max(a.count, b.count) {
        let value = UInt64(index < a.count ? a[index] : 0) + UInt64(index < b.count ? b[index] : 0) + carry
        result.append(UInt32(truncatingIfNeeded: value))
        carry = value >> 32
    }
    if carry != 0 {
        result.append(UInt32(carry))
    }
    return result
}

private func difference(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result = a
    var borrow: Int64 = 0
    for index in 0 ..< a.count {
        var value = Int64(a[index]) - Int64(index < b.count ? b[index] : 0) - borrow
        borrow = value < 0 ? 1 : 0
        if value < 0 {
            value += 1 << 32
        }
        result[index] = UInt32(value)
    }
    return trimmed(result)
}

private func product(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    if a.isEmpty || b.isEmpty {
        return []
    }
    var result = [UInt32](repeating: 0, count: a.count + b.count)
    for i in 0 ..< a.count {
        var carry: UInt64 = 0
        for j in 0 ..< b.count {
            let value = UInt64(a[i]) * UInt64(b[j]) + UInt64(result[i + j]) + carry
            result[i + j] = UInt32(truncatingIfNeeded: value)
            carry = value >> 32
        }
        result[i + b.count] = UInt32(carry)
    }
    return trimmed(result)
}

private func remainder(_ a: [UInt32], _ m: [UInt32]) -> [UInt32] {
    var result: [UInt32] = []
    for index in stride(from: a.count * 32 - 1, through: 0, by: -1) {
        result = sum(result, result)
        if (a[index / 32] >> UInt32(index % 32)) & 1 != 0 {
            result = sum(result, [1])
        }
        if ordered(result, m) >= 0 {
            result = difference(result, m)
        }
    }
    return result
}

private final class WithdrawArithmetic: NSObject, MTBignumContext {
    private let inner = SecretInProvider().createBignumContext()

    private func read(_ number: MTBignum) -> [UInt32] {
        limbs(inner.getBin(number))
    }

    private func write(_ number: MTBignum, _ value: [UInt32]) -> Bool {
        inner.assignBin(to: number, value: bytes(value))
        return true
    }

    func create() -> MTBignum { inner.create() }
    func clone(_ other: MTBignum) -> MTBignum { inner.clone(other) }
    func setConstantTime(_ other: MTBignum) { inner.setConstantTime(other) }
    func assignWord(to bignum: MTBignum, value word: UInt) { inner.assignWord(to: bignum, value: word) }
    func assignHex(to bignum: MTBignum, value: String) { inner.assignHex(to: bignum, value: value) }
    func assignBin(to bignum: MTBignum, value data: Data) { inner.assignBin(to: bignum, value: data) }
    func assignOne(to bignum: MTBignum) { inner.assignOne(to: bignum) }
    func assignZero(to bignum: MTBignum) { inner.assignZero(to: bignum) }
    func isOne(_ bignum: MTBignum) -> Bool { inner.isOne(bignum) }
    func isZero(_ bignum: MTBignum) -> Bool { inner.isZero(bignum) }
    func getBin(_ bignum: MTBignum) -> Data { inner.getBin(bignum) }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { inner.isPrime(bignum, numberOfChecks: numberOfChecks) }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 { inner.compare(a, with: b) }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        write(result, remainder(sum(read(a), read(b)), read(mod)))
    }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        let modulus = read(mod)
        let first = remainder(read(a), modulus)
        let second = remainder(read(b), modulus)
        return write(result, ordered(first, second) >= 0 ? difference(first, second) : difference(sum(first, modulus), second))
    }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        write(result, remainder(product(read(a), read(b)), read(mod)))
    }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { inner.modExp(into: result, a: a, b: b, mod: mod) }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { write(result, sum(read(a), read(b))) }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { inner.sub(into: result, a: a, b: b) }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { write(result, product(read(a), read(b))) }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { inner.exp(into: result, a: a, b: b) }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { inner.modInverse(into: result, a: a, mod: mod) }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt { inner.modWord(a, mod: mod) }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { inner.rightShift1Bit(result, a: a) }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { inner.rsaGetE(publicKey) }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { inner.rsaGetN(publicKey) }
}

private final class WithdrawCrypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { WithdrawArithmetic() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private final class WithdrawKeychain: NSObject, MTKeychain {
    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {}
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! { nil }
    func number(forKey aKey: String!, group: String!) -> NSNumber! { nil }
    func removeObject(forKey aKey: String!, group: String!) {}
}

private func withCryptoAccount(host: OfflineAccountCase, _ body: (Account, ScriptedEngine) throws -> Void) throws {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stars-withdraw-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    let engine = ScriptedEngine()
    let crypto = WithdrawCrypto()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: crypto)
    network.context.keychain = WithdrawKeychain()
    let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: crypto, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
    let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
    defer {
        account = nil
        host.drainManager(manager)
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    try body(account!, engine)
}

func observeLinkedStarsWithdraw(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try withCryptoAccount(host: host) { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let text = reply as? String {
                    let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
                    return .rpcError(Int32(parts[0])!, parts[1])
                }
                return .value(Data((reply as! [NSNumber]).map(\.uint8Value)))
            })
        }
        for action in input["actions"] as! [Fields] {
            let amount = (action["amount"] as? NSNumber)?.int64Value
            switch action["op"] as! String {
            case "user":
                try host.seedUsers([(action["peer"] as! NSNumber).int64Value], in: account)
            case "url":
                let signal = _internal_requestStarsRevenueWithdrawalUrl(account: account, ton: action["ton"] as! Bool,
                    peerId: PeerId((action["peer"] as! NSNumber).int64Value), amount: amount, password: action["password"] as! String)
                trace.append(try host.first(signal |> map { ["ok", $0] } |> `catch` { error -> Signal<[String], NoError> in
                    .single(["error", String(describing: error)])
                }))
            case "wallet":
                let signal = _internal_withdrawTonRevenueToWallet(account: account, password: action["password"] as! String, amount: amount)
                trace.append(try host.first(signal |> map { ["ok"] } |> `catch` { error -> Signal<[String], NoError> in
                    .single(["error", String(describing: error)])
                }))
            case "mapping":
                trace.append((action["cases"] as! [[Any]]).map { row in
                    String(describing: WithdrawTonRevenueToWalletError(rpcError: MTRpcError(errorCode: (row[0] as! NSNumber).int32Value,
                        errorDescription: row[1] as! String), afterWithdrawalRequest: row[2] as! Bool))
                })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            rpc[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": rpc]
}
#endif
