#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias KeysFields = [String: Any]

private struct KeysError: Error {
    let message: String
}

private func field<T>(_ value: KeysFields, _ key: String) throws -> T {
    guard let result = value[key] as? T else { throw KeysError(message: "missing \(key)") }
    return result
}

private func number(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func bytes(_ value: Any?) -> Data {
    Data((value as? [NSNumber] ?? []).map(\.uint8Value))
}

private func list(_ data: Data?) -> Any {
    data.map { [UInt8]($0) as Any } ?? NSNull()
}

private func orNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func trimmed(_ value: [UInt8]) -> [UInt8] {
    Array(value.drop(while: { $0 == 0 }))
}

private func ordered(_ a: [UInt8], _ b: [UInt8]) -> Int32 {
    let lhs = trimmed(a)
    let rhs = trimmed(b)
    if lhs.count != rhs.count { return lhs.count < rhs.count ? -1 : 1 }
    if lhs == rhs { return 0 }
    return lhs.lexicographicallyPrecedes(rhs) ? -1 : 1
}

private func sum(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
    let count = max(a.count, b.count) + 1
    var result = [UInt8](repeating: 0, count: count)
    var carry = 0
    for offset in 0 ..< count {
        var digit = carry
        if offset < a.count { digit += Int(a[a.count - 1 - offset]) }
        if offset < b.count { digit += Int(b[b.count - 1 - offset]) }
        result[count - 1 - offset] = UInt8(digit & 0xff)
        carry = digit >> 8
    }
    return trimmed(result)
}

private func difference(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
    var result = a
    var borrow = 0
    for offset in 0 ..< result.count {
        var digit = Int(result[result.count - 1 - offset]) - borrow - (offset < b.count ? Int(b[b.count - 1 - offset]) : 0)
        borrow = digit < 0 ? 1 : 0
        if digit < 0 { digit += 256 }
        result[result.count - 1 - offset] = UInt8(digit)
    }
    return trimmed(result)
}

private func product(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
    var result = [Int](repeating: 0, count: a.count + b.count + 1)
    for (i, x) in a.reversed().enumerated() {
        var carry = 0
        for (j, y) in b.reversed().enumerated() {
            let digit = result[i + j] + Int(x) * Int(y) + carry
            result[i + j] = digit & 0xff
            carry = digit >> 8
        }
        var position = i + b.count
        while carry != 0 {
            let digit = result[position] + carry
            result[position] = digit & 0xff
            carry = digit >> 8
            position += 1
        }
    }
    return trimmed(result.reversed().map { UInt8($0) })
}

private func remainder(_ value: [UInt8], _ modulus: [UInt8]) -> [UInt8] {
    var result: [UInt8] = []
    for byte in value {
        for bit in (0 ..< 8).reversed() {
            result = sum(result, result)
            if (byte >> bit) & 1 == 1 { result = sum(result, [1]) }
            if ordered(result, modulus) >= 0 { result = difference(result, trimmed(modulus)) }
        }
    }
    return result
}

private final class KeysBignum: NSObject, MTBignum {
    var value: [UInt8] = []
}

private final class KeysBignumContext: NSObject, MTBignumContext {
    let power: ([UInt8], [UInt8], [UInt8]) -> [UInt8]

    init(power: @escaping ([UInt8], [UInt8], [UInt8]) -> [UInt8]) {
        self.power = power
    }

    private func read(_ number: MTBignum) -> [UInt8] {
        (number as! KeysBignum).value
    }

    private func write(_ number: MTBignum, _ value: [UInt8]) {
        (number as! KeysBignum).value = value
    }

    func create() -> MTBignum { KeysBignum() }
    func clone(_ other: MTBignum) -> MTBignum {
        let result = KeysBignum()
        result.value = read(other)
        return result
    }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {
        write(bignum, trimmed((0 ..< 8).reversed().map { UInt8(truncatingIfNeeded: value >> (UInt($0) * 8)) }))
    }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure("unused") }
    func assignBin(to bignum: MTBignum, value: Data) { write(bignum, [UInt8](value)) }
    func assignOne(to bignum: MTBignum) { write(bignum, [1]) }
    func assignZero(to bignum: MTBignum) { write(bignum, []) }
    func isOne(_ bignum: MTBignum) -> Bool { trimmed(read(bignum)) == [1] }
    func isZero(_ bignum: MTBignum) -> Bool { trimmed(read(bignum)).isEmpty }
    func getBin(_ bignum: MTBignum) -> Data { Data(read(bignum)) }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { preconditionFailure("unused") }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 { ordered(read(a), read(b)) }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure("unused") }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        let modulus = trimmed(read(mod))
        let lhs = remainder(read(a), modulus)
        let rhs = remainder(read(b), modulus)
        write(result, ordered(lhs, rhs) >= 0 ? difference(lhs, rhs) : difference(modulus, difference(rhs, lhs)))
        return true
    }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        write(result, remainder(product(read(a), read(b)), read(mod)))
        return true
    }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        write(result, power(read(a), read(b), read(mod)))
        return true
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        write(result, sum(read(a), read(b)))
        return true
    }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        write(result, difference(trimmed(read(a)), trimmed(read(b))))
        return true
    }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        write(result, product(read(a), read(b)))
        return true
    }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        precondition(trimmed(read(a)) == [2])
        let bits = trimmed(read(b)).reduce(0) { $0 * 256 + Int($1) }
        var output = [UInt8](repeating: 0, count: bits / 8 + 1)
        output[0] = 1 << (bits % 8)
        write(result, output)
        return true
    }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { preconditionFailure("unused") }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        read(a).reduce(UInt(0)) { ($0 * 256 + UInt($1)) % mod }
    }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { preconditionFailure("unused") }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure("unused") }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure("unused") }
}

private final class KeysCrypto: NSObject, EncryptionProvider {
    let results = Atomic<[[UInt8]]>(value: [])
    let calls = Atomic<[([UInt8], [UInt8], [UInt8])]>(value: [])

    func createBignumContext() -> MTBignumContext {
        KeysBignumContext(power: { [unowned self] base, exponent, modulus in
            _ = self.calls.modify { $0 + [(base, exponent, modulus)] }
            var next: [UInt8] = []
            _ = self.results.modify { values in
                next = values.first ?? []
                return Array(values.dropFirst())
            }
            return next
        })
    }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure("unused") }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { data }
}

private final class KeysKeychain: NSObject, MTKeychain {
    private let values = Atomic<[String: Any]>(value: [:])

    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {
        let value: Any = object!
        _ = values.modify { current in
            var next = current
            next[group + "/" + aKey] = value
            return next
        }
    }

    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! {
        values.with { $0[group + "/" + aKey] as? [AnyHashable: Any] }
    }

    func number(forKey aKey: String!, group: String!) -> NSNumber! {
        values.with { $0[group + "/" + aKey] as? NSNumber }
    }

    func removeObject(forKey aKey: String!, group: String!) {
        _ = values.modify { current in
            var next = current
            next[group + "/" + aKey] = nil
            return next
        }
    }
}

private func derivationBytes(_ value: Api.PasswordKdfAlgo) -> [UInt8] {
    let buffer = TelegramApi.Buffer()
    value.serialize(buffer, true)
    return [UInt8](buffer.makeData())
}

private func secureBytes(_ value: Api.SecurePasswordKdfAlgo) -> [UInt8] {
    let buffer = TelegramApi.Buffer()
    value.serialize(buffer, true)
    return [UInt8](buffer.makeData())
}

private func describe(_ passkey: TelegramPasskey) -> [Any] {
    [passkey.id, passkey.name, passkey.date, orNull(passkey.emojiId), orNull(passkey.lastUsageDate)]
}

private func derivation(_ value: KeysFields) throws -> TwoStepPasswordDerivation {
    if value["unknown"] as? Bool == true {
        return .unknown
    }
    return .sha256_sha256_PBKDF2_HMAC_sha512_sha256_srp(salt1: bytes(value["salt1"]), salt2: bytes(value["salt2"]), iterations: 100000, g: Int32(try XCTUnwrap(number(value["g"]))), p: bytes(value["p"]))
}

private func secureDerivation(_ value: KeysFields) -> TwoStepSecurePasswordDerivation {
    switch value["kind"] as? String {
    case "sha512": return .sha512(salt: bytes(value["salt"]))
    case "pbkdf2": return .PBKDF2_HMAC_sha512(salt: bytes(value["salt"]), iterations: 100000)
    default: return .unknown
    }
}

private final class KeysContext {
    let host: OfflineAccountCase
    let account: Account
    let engine: ScriptedEngine
    let crypto = KeysCrypto()
    let network: Network
    var reopened: Account?

    var current: Account {
        reopened ?? account
    }

    init(host: OfflineAccountCase, account: Account, engine: ScriptedEngine) {
        self.host = host
        self.account = account
        self.engine = engine
        network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: crypto)
        network.context.keychain = KeysKeychain()
    }

    func request<T>(_ signal: Signal<T, MTRpcError>, _ map: (T) throws -> Any) throws -> Any {
        let result = Atomic<Any?>(value: nil)
        let subscription = signal.start(next: { value in
            _ = result.swap(["value": value])
        }, error: { error in
            _ = result.swap(["error": [error.errorCode, error.errorDescription ?? ""] as [Any]])
        })
        defer { subscription.dispose() }
        let deadline = Date().addingTimeInterval(30)
        while result.with({ $0 }) == nil {
            guard Date() < deadline else { throw KeysError(message: "request timed out") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        let outcome = try XCTUnwrap(result.with { $0 } as? KeysFields)
        if let value = outcome["value"] as? T {
            return ["value": try map(value)]
        }
        return outcome
    }

    func transaction<T>(_ f: @escaping (Transaction) -> T) throws -> T {
        try host.first(account.postbox.transaction(f))
    }

    func step(_ step: KeysFields) throws -> Any {
        if let replies = step["replies"] as? [KeysFields] {
            for reply in replies {
                let method: String = try field(reply, "method")
                if let error = reply["error"] as? String {
                    engine.enqueue(method, [.error(error)])
                } else {
                    engine.enqueue(method, [.value(bytes(reply["bytes"]))])
                }
            }
        }
        switch try field(step, "op") as String {
        case "settle":
            try wait { account.postbox.keychainEntryForKey("master-notification-secret") != nil }
        case "reopen":
            reopened = nil
            let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/reopen-\(UUID().uuidString)", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
            let next = Account(accountManager: manager, id: AccountRecordId(rawValue: 3), basePath: account.basePath, testingEnvironment: true, postbox: account.postbox, network: network, networkArguments: account.networkArguments, peerId: account.peerId, auxiliaryMethods: account.auxiliaryMethods, supplementary: true, isSupportUser: false)
            reopened = next
            _ = try host.first(next.postbox.transaction { _ in true })
            host.drainManager(manager)
        case "hex":
            return hexString(bytes(step["bytes"]))
        case "unhex":
            return list(dataWithHexString(try field(step, "value")))
        case "digests":
            let data = bytes(step["bytes"])
            return [hexString(sha1Digest(data)), hexString(sha256Digest(data)), hexString(sha512Digest(data))]
        case "tasks":
            let values: [[Any]] = try field(step, "values")
            let tasks = values.map { value in
                AccountRunningImportantTasks(taskTypes: .init(rawValue: Int32(number(value[0]) ?? 0)), pendingMessageCount: Int(number(value[1]) ?? 0), pendingStoryCount: Int(number(value[2]) ?? 0))
            }
            let combined = tasks.dropFirst().reduce(tasks[0]) { $0.combine(with: $1) }
            return ["combined": [Int(combined.taskTypes.rawValue), combined.pendingMessageCount, combined.pendingStoryCount], "empty": tasks.map(\.isEmpty)] as KeysFields
        case "keyIds":
            let values: [Any] = try field(step, "values")
            return values.map { list(notificationPayloadKeyId(data: bytes($0))) }
        case "decrypt":
            let key = MasterNotificationKey(id: bytes(step["id"]), data: bytes(step["key"]))
            let payloads: [Any] = try field(step, "payloads")
            return payloads.map { list(decryptedNotificationPayload(key: key, data: bytes($0))) }
        case "secret":
            let value = bytes(step["bytes"])
            _ = try transaction { $0.setKeychainEntry(value, forKey: "master-notification-secret") }
        case "existing":
            let key = try host.first(existingMasterNotificationsKey(postbox: account.postbox))
            return orNull(key.map { ["id": [UInt8]($0.id), "data": [UInt8]($0.data)] })
        case "master":
            let key = try host.first(masterNotificationsKey(account: current, ignoreDisabled: step["ignoreDisabled"] as? Bool ?? false))
            let stored = account.postbox.keychainEntryForKey("master-notification-secret")
            return ["length": key.data.count, "idMatches": key.id == sha1Digest(key.data).suffix(8), "stored": stored == key.data, "data": step["reveal"] as? Bool == true ? list(key.data) : NSNull()] as KeysFields
        case "keyFile":
            let path = account.basePath + "/notificationsKey"
            if step["written"] as? Bool == false {
                try wait { account.postbox.keychainEntryForKey("master-notification-secret") != nil }
                return FileManager.default.fileExists(atPath: path) ? "written" as Any : NSNull()
            }
            var stored: MasterNotificationKey?
            try wait {
                stored = (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONDecoder().decode(MasterNotificationKey.self, from: $0) }
                return stored != nil
            }
            let key = try XCTUnwrap(stored)
            return ["id": [UInt8](key.id), "data": [UInt8](key.data)]
        case "accountDecrypt":
            return list(try host.first(decryptedNotificationPayload(account: current, data: bytes(step["bytes"]))))
        case "backup":
            let state: String = try field(step, "state")
            let dc = Int32(number(step["dc"]) ?? 0)
            let entries = (step["auth"] as? [[Any]])?.map { entry -> (NSNumber, Any) in
                let key = NSNumber(value: number(entry[0]) ?? 0)
                if entry.count == 1 {
                    return (key, "not a key" as NSString)
                }
                return (key, MTDatacenterAuthInfo(authKey: Data(repeating: UInt8(number(entry[1]) ?? 0), count: 256), authKeyId: number(entry[2]) ?? 0, validUntilTimestamp: Int32.max, saltSet: [], authKeyAttributes: [:])!)
            }
            let raw = step["raw"].map { bytes($0) }
            let named = step["named"] as? Bool ?? false
            _ = try transaction { transaction in
                if state == "authorized" {
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: dc, peerId: PeerId(1000), state: nil, invalidatedChannels: []))
                } else {
                    transaction.setState(UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: dc, contents: .empty))
                }
                if let entries {
                    let dictionary = NSMutableDictionary()
                    for (key, value) in entries {
                        dictionary[key] = value
                    }
                    if named {
                        dictionary["name" as NSString] = "value" as NSString
                    }
                    if let data = try? NSKeyedArchiver.archivedData(withRootObject: dictionary, requiringSecureCoding: false) {
                        transaction.setKeychainEntry(data, forKey: "persistent:datacenterAuthInfoById")
                    }
                } else if let raw {
                    transaction.setKeychainEntry(raw, forKey: "persistent:datacenterAuthInfoById")
                }
            }
            guard let data = try host.first(accountBackupData(postbox: account.postbox)) else { return NSNull() }
            let extra = data.additionalDatacenterKeys.sorted { $0.key < $1.key }.map { id, key -> [Any] in
                [id, key.id, key.keyId, Int(key.key.first ?? 0), key.key.count]
            }
            return [
                "dc": data.masterDatacenterId, "peer": data.peerId, "keyId": data.masterDatacenterKeyId,
                "key": [Int(data.masterDatacenterKey.first ?? 0), data.masterDatacenterKey.count],
                "notification": [list(data.notificationEncryptionKeyId), list(data.notificationEncryptionKey)], "extra": extra
            ] as KeysFields
        case "test":
            let result = Atomic<Any?>(value: nil)
            let subscription = _internal_test(network).start(next: { value in
                _ = result.swap(["value": value])
            }, error: { error in
                _ = result.swap(["error": error])
            })
            defer { subscription.dispose() }
            try wait { result.with { $0 } != nil }
            return ["result": orNull(result.with { $0 }), "request": [UInt8](engine.payloads("help.test").last ?? Data())] as KeysFields
        case "authData":
            return try request(_internal_twoStepAuthData(network)) { data -> Any in
                [
                    "next": derivationBytes(data.nextPasswordDerivation.apiAlgo),
                    "current": orNull(data.currentPasswordDerivation.map { derivationBytes($0.apiAlgo) }),
                    "srp": orNull(data.srpSessionData.map { [$0.id, [UInt8]($0.B)] as [Any] }),
                    "recovery": data.hasRecovery, "secure": data.hasSecretValues, "hint": orNull(data.currentHint),
                    "unconfirmed": orNull(data.unconfirmedEmailPattern), "random": [UInt8](data.secretRandom),
                    "nextSecure": secureBytes(data.nextSecurePasswordDerivation.apiAlgo), "reset": orNull(data.pendingResetTimestamp),
                    "email": orNull(data.loginEmailPattern)
                ] as KeysFields
            }
        case "passkeys":
            return try host.first(_internal_passkeysData(network: network)).map(describe)
        case "passkeyOptions":
            return orNull(try host.first(_internal_requestPasskeyRegistration(network: network)))
        case "passkeyLoginOptions":
            return orNull(try host.first(_internal_requestPasskeyLoginData(network: network, apiId: Int32(try XCTUnwrap(number(step["apiId"]))), apiHash: try field(step, "apiHash"))))
        case "createPasskey":
            return orNull(try host.first(_internal_requestCreatePasskey(network: network, id: try field(step, "id"), clientData: try field(step, "clientData"), attestationObject: bytes(step["attestation"]))).map(describe))
        case "deletePasskey":
            return try host.first(_internal_deletePasskey(network: network, id: try field(step, "id")))
        case "samePasskeys":
            let values: [[Any]] = try field(step, "values")
            let passkeys = values.map { value in
                TelegramPasskey(id: value[0] as? String ?? "", name: value[1] as? String ?? "", date: Int32(number(value[2]) ?? 0), emojiId: number(value[3]), lastUsageDate: number(value[4]).map { Int32($0) })
            }
            return passkeys.map { passkeys[0] == $0 }
        case "requests":
            return engine.payloads(try field(step, "method")).map { [UInt8]($0) }
        case "verify":
            let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/verify-\(UUID().uuidString)", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
            defer { host.drainManager(manager) }
            let login = UnauthorizedAccount(accountManager: manager, networkArguments: account.networkArguments, id: AccountRecordId(rawValue: 2), rootPath: account.basePath, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox, network: network, shouldKeepAutoConnection: false)
            _ = crypto.results.swap((step["powers"] as? [Any] ?? []).map { [UInt8](bytes($0)) })
            _ = crypto.calls.swap([])
            let prime = bytes(step["p"])
            let reveal = (step["reveal"] as? [NSNumber] ?? []).map(\.intValue)
            let outcome = try request(verifyPassword(login, password: try field(step, "password"))) { value -> Any in
                let buffer = TelegramApi.Buffer()
                value.serialize(buffer, true)
                return [UInt8](buffer.makeData())
            }
            let calls = crypto.calls.with { $0 }.enumerated().map { index, call -> [Any] in
                [[UInt8](call.0), reveal.contains(index) ? [UInt8](call.1) as Any : NSNull(), call.2 == [UInt8](prime)]
            }
            return ["outcome": outcome, "powers": calls, "requests": engine.payloads("auth.checkPassword").map { [UInt8]($0) }] as KeysFields
        case "update":
            _ = crypto.results.swap((step["powers"] as? [Any] ?? []).map { [UInt8](bytes($0)) })
            _ = crypto.calls.swap([])
            let source = try derivation(step["derivation"] as? KeysFields ?? [:])
            guard let (hash, next) = passwordUpdateKDF(encryptionProvider: crypto, keychain: network.context.keychain, password: try field(step, "password"), derivation: source) else { return NSNull() }
            guard case let .sha256_sha256_PBKDF2_HMAC_sha512_sha256_srp(salt1, salt2, iterations, g, p) = next else { return "unknown" }
            let calls = crypto.calls.with { $0 }
            return [
                "hash": [UInt8](hash), "salt1Prefix": [UInt8](salt1.prefix(salt1.count - 32)), "salt1Length": salt1.count, "salt2": [UInt8](salt2),
                "iterations": iterations, "g": g, "p": p == bytes((step["derivation"] as? KeysFields)?["p"]),
                "calls": calls.map { [[UInt8]($0.0), $0.1.count, $0.2 == [UInt8](p)] as [Any] }
            ] as KeysFields
        case "secureDerive":
            return list(securePasswordKDF(password: try field(step, "password"), derivation: secureDerivation(step)))
        case "secureUpdate":
            let password: String = try field(step, "password")
            guard let (hash, next) = securePasswordUpdateKDF(password: password, derivation: secureDerivation(step)) else { return NSNull() }
            let salt: Data
            let kind: String
            switch next {
            case let .sha512(value): (salt, kind) = (value, "sha512")
            case let .PBKDF2_HMAC_sha512(value, _): (salt, kind) = (value, "pbkdf2")
            case .unknown: return "unknown"
            }
            return ["kind": kind, "prefix": [UInt8](salt.prefix(salt.count - 32)), "length": salt.count, "hashLength": hash.count, "derives": securePasswordKDF(password: password, derivation: next) == hash] as KeysFields
        case "algorithms":
            let values: [Any] = try field(step, "values")
            return try values.map { value -> Any in
                let parsed = try XCTUnwrap(Api.parse(TelegramApi.Buffer(data: bytes(value))))
                if let algorithm = parsed as? Api.SecurePasswordKdfAlgo {
                    return secureBytes(TwoStepSecurePasswordDerivation(algorithm).apiAlgo)
                }
                throw KeysError(message: "algorithm")
            }
        default:
            throw KeysError(message: "op")
        }
        return NSNull()
    }

    func wait(_ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        while !condition() {
            guard Date() < deadline else { throw KeysError(message: "timed out") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }
}

func observeLinkedAcctKeys(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, engine in
        let context = KeysContext(host: host, account: account, engine: engine)
        defer { context.reopened = nil }
        let steps: [KeysFields] = try field(input, "steps")
        output = try steps.enumerated().map { index, step -> Any in
            do {
                return try context.step(step)
            } catch {
                throw KeysError(message: "step \(index): \(error)")
            }
        }
    }
    return output
}
#endif
