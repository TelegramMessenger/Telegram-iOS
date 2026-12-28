#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private final class TwostepNumber: NSObject, MTBignum {
    var limbs: [UInt32] = []
}

private func twostepLimbs(_ value: MTBignum) -> [UInt32] {
    (value as! TwostepNumber).limbs
}

private func twostepAssign(_ value: MTBignum, _ limbs: [UInt32]) -> Bool {
    (value as! TwostepNumber).limbs = limbs
    return true
}

private func twostepTrimmed(_ value: [UInt32]) -> [UInt32] {
    var result = value
    while result.last == 0 {
        result.removeLast()
    }
    return result
}

private func twostepOrder(_ a: [UInt32], _ b: [UInt32]) -> Int32 {
    if a.count != b.count {
        return a.count < b.count ? -1 : 1
    }
    for index in stride(from: a.count - 1, through: 0, by: -1) where a[index] != b[index] {
        return a[index] < b[index] ? -1 : 1
    }
    return 0
}

private func twostepSum(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result: [UInt32] = []
    var carry: UInt64 = 0
    for index in 0 ..< max(a.count, b.count) {
        let value = UInt64(index < a.count ? a[index] : 0) + UInt64(index < b.count ? b[index] : 0) + carry
        result.append(UInt32(truncatingIfNeeded: value))
        carry = value >> 32
    }
    result.append(UInt32(carry))
    return twostepTrimmed(result)
}

private func twostepDifference(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result = a
    var borrow: UInt32 = 0
    for index in 0 ..< result.count {
        let (first, firstBorrow) = result[index].subtractingReportingOverflow(index < b.count ? b[index] : 0)
        let (second, secondBorrow) = first.subtractingReportingOverflow(borrow)
        result[index] = second
        borrow = firstBorrow || secondBorrow ? 1 : 0
    }
    return twostepTrimmed(result)
}

private func twostepProduct(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result = [UInt32](repeating: 0, count: a.count + b.count)
    result.withUnsafeMutableBufferPointer { result in
        a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                var i = 0
                while i < a.count {
                    var carry: UInt64 = 0
                    var j = 0
                    while j < b.count {
                        let value = UInt64(a[i]) &* UInt64(b[j]) &+ UInt64(result[i &+ j]) &+ carry
                        result[i &+ j] = UInt32(truncatingIfNeeded: value)
                        carry = value >> 32
                        j &+= 1
                    }
                    result[i &+ b.count] = UInt32(truncatingIfNeeded: carry)
                    i &+= 1
                }
            }
        }
    }
    return twostepTrimmed(result)
}

private func twostepRemainder(_ value: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
    var result: [UInt32] = []
    for index in stride(from: value.count * 32 - 1, through: 0, by: -1) {
        var carry = (value[index / 32] >> UInt32(index % 32)) & 1
        var i = 0
        while i < result.count {
            let next = result[i] >> 31
            result[i] = (result[i] << 1) | carry
            carry = next
            i += 1
        }
        if carry != 0 {
            result.append(carry)
        }
        if twostepOrder(result, modulus) >= 0 {
            result = twostepDifference(result, modulus)
        }
    }
    return result
}

private func twostepMontgomery(_ value: [UInt32], _ modulus: [UInt32], _ factor: UInt32) -> [UInt32] {
    let width = modulus.count
    var total = value + [UInt32](repeating: 0, count: 2 * width + 1 - value.count)
    total.withUnsafeMutableBufferPointer { total in
        modulus.withUnsafeBufferPointer { modulus in
            var i = 0
            while i < width {
                let multiplier = UInt64(total[i] &* factor)
                var carry: UInt64 = 0
                var j = 0
                while j < width {
                    let value = UInt64(total[i &+ j]) &+ multiplier &* UInt64(modulus[j]) &+ carry
                    total[i &+ j] = UInt32(truncatingIfNeeded: value)
                    carry = value >> 32
                    j &+= 1
                }
                var k = i &+ width
                while carry != 0 {
                    let value = UInt64(total[k]) &+ carry
                    total[k] = UInt32(truncatingIfNeeded: value)
                    carry = value >> 32
                    k &+= 1
                }
                i &+= 1
            }
        }
    }
    let result = twostepTrimmed(Array(total[width...]))
    return twostepOrder(result, modulus) >= 0 ? twostepDifference(result, modulus) : result
}

private func twostepPower(_ base: [UInt32], _ exponent: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
    var inverse: UInt32 = 1
    for _ in 0 ..< 5 {
        inverse = inverse &* (2 &- modulus[0] &* inverse)
    }
    let factor = 0 &- inverse
    var radix = [UInt32](repeating: 0, count: 2 * modulus.count)
    radix.append(1)
    var square = twostepMontgomery(twostepProduct(twostepRemainder(base, modulus), twostepRemainder(radix, modulus)), modulus, factor)
    var result = twostepMontgomery(twostepRemainder(radix, modulus), modulus, factor)
    for index in 0 ..< exponent.count * 32 {
        if (exponent[index / 32] >> UInt32(index % 32)) & 1 != 0 {
            result = twostepMontgomery(twostepProduct(result, square), modulus, factor)
        }
        square = twostepMontgomery(twostepProduct(square, square), modulus, factor)
    }
    return twostepMontgomery(result, modulus, factor)
}

private final class TwostepArithmetic: NSObject, MTBignumContext {
    func create() -> MTBignum { TwostepNumber() }
    func clone(_ other: MTBignum) -> MTBignum { preconditionFailure() }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {
        _ = twostepAssign(bignum, twostepTrimmed([UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)]))
    }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure() }
    func assignBin(to bignum: MTBignum, value: Data) {
        var result = [UInt32](repeating: 0, count: (value.count + 3) / 4)
        for (index, byte) in value.reversed().enumerated() {
            result[index / 4] |= UInt32(byte) << UInt32(8 * (index % 4))
        }
        _ = twostepAssign(bignum, twostepTrimmed(result))
    }
    func assignOne(to bignum: MTBignum) { self.assignWord(to: bignum, value: 1) }
    func assignZero(to bignum: MTBignum) { self.assignWord(to: bignum, value: 0) }
    func isOne(_ bignum: MTBignum) -> Bool { twostepLimbs(bignum) == [1] }
    func isZero(_ bignum: MTBignum) -> Bool { twostepLimbs(bignum).isEmpty }
    func getBin(_ bignum: MTBignum) -> Data {
        var result = Data()
        for limb in twostepLimbs(bignum).reversed() {
            for shift in [24, 16, 8, 0] {
                let byte = UInt8(truncatingIfNeeded: limb >> UInt32(shift))
                if byte != 0 || !result.isEmpty {
                    result.append(byte)
                }
            }
        }
        return result
    }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { preconditionFailure() }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 { twostepOrder(twostepLimbs(a), twostepLimbs(b)) }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        twostepAssign(result, twostepRemainder(twostepSum(twostepLimbs(a), twostepLimbs(b)), twostepLimbs(mod)))
    }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        let first = twostepRemainder(twostepLimbs(a), twostepLimbs(mod))
        let second = twostepRemainder(twostepLimbs(b), twostepLimbs(mod))
        return twostepAssign(result, twostepOrder(first, second) >= 0 ? twostepDifference(first, second) : twostepDifference(twostepSum(first, twostepLimbs(mod)), second))
    }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        twostepAssign(result, twostepRemainder(twostepProduct(twostepLimbs(a), twostepLimbs(b)), twostepLimbs(mod)))
    }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        twostepAssign(result, twostepPower(twostepLimbs(a), twostepLimbs(b), twostepLimbs(mod)))
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        twostepAssign(result, twostepSum(twostepLimbs(a), twostepLimbs(b)))
    }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        precondition(twostepOrder(twostepLimbs(a), twostepLimbs(b)) >= 0)
        return twostepAssign(result, twostepDifference(twostepLimbs(a), twostepLimbs(b)))
    }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        twostepAssign(result, twostepProduct(twostepLimbs(a), twostepLimbs(b)))
    }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        var square = twostepLimbs(a)
        var value: [UInt32] = [1]
        var remaining = twostepLimbs(b).first ?? 0
        while remaining != 0 {
            if remaining & 1 != 0 {
                value = twostepProduct(value, square)
            }
            remaining >>= 1
            if remaining != 0 {
                square = twostepProduct(square, square)
            }
        }
        return twostepAssign(result, value)
    }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        var remainder: UInt64 = 0
        for limb in twostepLimbs(a).reversed() {
            remainder = (remainder << 32 | UInt64(limb)) % UInt64(mod)
        }
        return UInt(remainder)
    }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { preconditionFailure() }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
}

private final class TwostepCrypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { TwostepArithmetic() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private final class TwostepKeychain: NSObject, MTKeychain {
    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {}
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! { nil }
    func number(forKey aKey: String!, group: String!) -> NSNumber! { nil }
    func removeObject(forKey aKey: String!, group: String!) {}
}

private func twostepData(_ value: Any) -> Data {
    Data(value as! [UInt8])
}

private func twostepOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func twostepName<E>(_ error: E) -> Any {
    if let error = error as? MTRpcError {
        return [Int(error.errorCode), error.errorDescription ?? ""] as [Any]
    }
    return String(describing: error).replacingOccurrences(of: "TelegramCore.", with: "")
}

private func twostepOutcome<T, E>(_ signal: Signal<T, E>, _ value: @escaping (T) -> Any = { _ in NSNull() }) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", twostepName(error)] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: 30) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func twostepPending(_ pending: TwoStepVerificationPendingEmail?) -> Any {
    twostepOptional(pending.map { [$0.pattern, twostepOptional($0.codeLength)] as [Any] })
}

private func twostepDerivation(_ derivation: TwoStepSecurePasswordDerivation) -> [Any] {
    switch derivation {
    case .unknown: return ["unknown"]
    case let .sha512(salt): return ["sha512", Array(salt)]
    case let .PBKDF2_HMAC_sha512(salt, iterations): return ["pbkdf2", Array(salt), iterations]
    }
}

private func twostepUpdated(_ result: UpdateTwoStepVerificationPasswordResult) -> Any {
    switch result {
    case .none: return "none"
    case let .password(password, pendingEmail): return [password, twostepPending(pendingEmail)] as [Any]
    }
}

private func twostepNewPassword(_ value: Any) -> UpdatedTwoStepVerificationPassword {
    guard let fields = value as? [Any] else { return .none }
    return .password(password: fields[0] as! String, hint: fields[1] as! String, email: fields[2] as? String)
}

private struct TwostepEnvironment {
    let account: Account
    let manager: AccountManager<TelegramAccountManagerTypes>
    let engine: ScriptedEngine
}

private func twostepWithAccount(host: OfflineAccountCase, _ body: (TwostepEnvironment) throws -> Void) throws {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("twostep-\(UUID().uuidString)")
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
    let crypto = TwostepCrypto()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: crypto)
    network.context.keychain = TwostepKeychain()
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
    try body(TwostepEnvironment(account: account!, manager: manager, engine: engine))
}

private func twostepState(_ account: UnauthorizedAccount, host: OfflineAccountCase) throws -> Any {
    let state = try host.first(account.postbox.transaction { $0.getState() })
    if let state = state as? AuthorizedAccountState {
        return ["authorized", state.peerId.id._internalGetInt64Value(), state.masterDatacenterId] as [Any]
    }
    if let state = state as? UnauthorizedAccountState {
        if case let .passwordEntry(hint, number, _, suggestReset, sync) = state.contents {
            return ["password", hint, twostepOptional(number), suggestReset, sync] as [Any]
        }
        return ["unauthorized", String(describing: state.contents)] as [Any]
    }
    return NSNull()
}

private func twostepRecords(_ manager: AccountManager<TelegramAccountManagerTypes>, login: AccountRecordId, host: OfflineAccountCase) throws -> Any {
    try host.first(manager.transaction { transaction -> [Any] in
        let current = transaction.getCurrent()?.0
        let records = transaction.getRecords().map { record -> [String] in
            record.attributes.map { attribute -> String in
                switch attribute {
                case let .environment(value): return "environment:\(value.environment.rawValue)"
                case let .sortOrder(value): return "sortOrder:\(value.order)"
                case .supportUserInfo: return "support"
                case .backupData: return "backup"
                case .loggedOut: return "loggedOut"
                }
            }
        }
        return [current == login, transaction.getCurrentAuth() != nil, records] as [Any]
    })
}

func observeLinkedTwostepSrp(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try twostepWithAccount(host: host) { environment in
        let account = environment.account
        let network = account.network
        let auth = TelegramEngine(account: account).auth
        for (method, replies) in input["replies"] as! [String: [Any]] {
            environment.engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(twostepData(value))
            })
        }
        let record = try host.first(environment.manager.transaction { $0.createAuth([]) })!
        let login = UnauthorizedAccount(accountManager: environment.manager, networkArguments: account.networkArguments, id: record.id,
            rootPath: account.basePath, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox,
            network: network, shouldKeepAutoConnection: false)
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "config":
                trace.append(twostepOutcome(auth.twoStepVerificationConfiguration()) { configuration -> Any in
                    switch configuration {
                    case let .notSet(pendingEmail): return ["notSet", twostepPending(pendingEmail)] as [Any]
                    case let .set(hint, hasRecoveryEmail, pendingEmail, hasSecureValues, reset):
                        return ["set", hint, hasRecoveryEmail, twostepPending(pendingEmail), hasSecureValues, twostepOptional(reset)] as [Any]
                    }
                })
            case "settings":
                trace.append(twostepOutcome(auth.requestTwoStepVerifiationSettings(password: a[1] as! String)) { settings -> Any in
                    [settings.email, twostepOptional(settings.secureSecret.map { [Array($0.data), twostepDerivation($0.derivation), $0.id] as [Any] })] as [Any]
                })
            case "update":
                trace.append(twostepOutcome(auth.updateTwoStepVerificationPassword(currentPassword: a[1] as? String, updatedPassword: twostepNewPassword(a[2])), twostepUpdated))
            case "email":
                trace.append(twostepOutcome(auth.updateTwoStepVerificationEmail(currentPassword: a[1] as! String, updatedEmail: a[2] as! String), twostepUpdated))
            case "secret":
                trace.append(twostepOutcome(updateTwoStepVerificationSecureSecret(network: network, password: a[1] as! String, secret: twostepData(a[2]))) { String(describing: $0) })
            case "access":
                trace.append(twostepOutcome(TelegramEngine(account: account).secureId.accessSecureId(password: a[1] as! String)) { result -> Any in
                    [Array(result.context.secret), result.context.id, result.settings.email, result.settings.secureSecret != nil] as [Any]
                })
            case "token":
                trace.append(twostepOutcome(auth.requestTemporaryTwoStepPasswordToken(password: a[1] as! String, period: Int32(a[2] as! Int), requiresBiometrics: a[3] as! Bool)) { token -> Any in
                    [Array(token.token), token.validUntilDate, token.requiresBiometrics] as [Any]
                })
            case "tokenRpc":
                trace.append(twostepOutcome(_internal_requestTemporaryTwoStepPasswordTokenWithRpcError(account: account, password: a[1] as! String, period: Int32(a[2] as! Int), requiresBiometrics: false, automaticFloodWait: false)) { token -> Any in
                    [Array(token.token), token.validUntilDate, token.requiresBiometrics] as [Any]
                })
            case "delete":
                trace.append(twostepOutcome(auth.deleteAccount(reason: a[1] as! String, password: a[2] as? String)))
            case "authPassword":
                trace.append(twostepOutcome(authorizeWithPassword(accountManager: environment.manager, account: login, password: a[1] as! String, syncContacts: a[2] as! Bool)))
            case "recover":
                let data = Atomic<RecoveredAccountData?>(value: nil)
                trace.append(twostepOutcome(auth.performPasswordRecovery(code: a[1] as! String, updatedPassword: twostepNewPassword(a[2]))) { value -> Any in
                    _ = data.swap(value)
                    return "recovered"
                })
                if let data = data.with({ $0 }) {
                    trace.append(twostepOutcome(loginWithRecoveredAccountData(accountManager: environment.manager, account: login, recoveredAccountData: data, syncContacts: a[3] as! Bool)))
                }
            case "state": trace.append(try twostepState(login, host: host))
            case "records": trace.append(try twostepRecords(environment.manager, login: login.id, host: host))
            case "decrypt":
                let salt = twostepData(a[3])
                let derivation: TwoStepSecurePasswordDerivation = (a[2] as! String) == "sha512" ? .sha512(salt: salt) : .PBKDF2_HMAC_sha512(salt: salt, iterations: 100000)
                trace.append(twostepOptional(decryptedSecureSecret(encryptedSecretData: twostepData(a[4]), password: a[1] as! String, derivation: derivation, id: (a[5] as! NSNumber).int64Value).map { Array($0) }))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = environment.engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
