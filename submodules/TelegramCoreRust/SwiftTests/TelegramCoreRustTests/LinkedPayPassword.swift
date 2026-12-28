#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private final class PayPasswordNumber: NSObject, MTBignum {
    var limbs: [UInt32] = []
}

private func payPasswordLimbs(_ value: MTBignum) -> [UInt32] {
    (value as! PayPasswordNumber).limbs
}

private func payPasswordAssign(_ value: MTBignum, _ limbs: [UInt32]) -> Bool {
    (value as! PayPasswordNumber).limbs = limbs
    return true
}

private func payPasswordTrimmed(_ value: [UInt32]) -> [UInt32] {
    var result = value
    while result.last == 0 {
        result.removeLast()
    }
    return result
}

private func payPasswordOrder(_ a: [UInt32], _ b: [UInt32]) -> Int32 {
    if a.count != b.count {
        return a.count < b.count ? -1 : 1
    }
    for index in stride(from: a.count - 1, through: 0, by: -1) where a[index] != b[index] {
        return a[index] < b[index] ? -1 : 1
    }
    return 0
}

private func payPasswordSum(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result: [UInt32] = []
    var carry: UInt64 = 0
    for index in 0 ..< max(a.count, b.count) {
        let value = UInt64(index < a.count ? a[index] : 0) + UInt64(index < b.count ? b[index] : 0) + carry
        result.append(UInt32(truncatingIfNeeded: value))
        carry = value >> 32
    }
    result.append(UInt32(carry))
    return payPasswordTrimmed(result)
}

private func payPasswordDifference(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result = a
    var borrow: UInt32 = 0
    for index in 0 ..< result.count {
        let (first, firstBorrow) = result[index].subtractingReportingOverflow(index < b.count ? b[index] : 0)
        let (second, secondBorrow) = first.subtractingReportingOverflow(borrow)
        result[index] = second
        borrow = firstBorrow || secondBorrow ? 1 : 0
    }
    return payPasswordTrimmed(result)
}

private func payPasswordProduct(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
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
    return payPasswordTrimmed(result)
}

private func payPasswordRemainder(_ value: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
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
        if payPasswordOrder(result, modulus) >= 0 {
            result = payPasswordDifference(result, modulus)
        }
    }
    return result
}

private func payPasswordMontgomery(_ value: [UInt32], _ modulus: [UInt32], _ factor: UInt32) -> [UInt32] {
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
    let result = payPasswordTrimmed(Array(total[width...]))
    return payPasswordOrder(result, modulus) >= 0 ? payPasswordDifference(result, modulus) : result
}

private func payPasswordPower(_ base: [UInt32], _ exponent: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
    var inverse: UInt32 = 1
    for _ in 0 ..< 5 {
        inverse = inverse &* (2 &- modulus[0] &* inverse)
    }
    let factor = 0 &- inverse
    var radix = [UInt32](repeating: 0, count: 2 * modulus.count)
    radix.append(1)
    var square = payPasswordMontgomery(payPasswordProduct(payPasswordRemainder(base, modulus), payPasswordRemainder(radix, modulus)), modulus, factor)
    var result = payPasswordMontgomery(payPasswordRemainder(radix, modulus), modulus, factor)
    for index in 0 ..< exponent.count * 32 {
        if (exponent[index / 32] >> UInt32(index % 32)) & 1 != 0 {
            result = payPasswordMontgomery(payPasswordProduct(result, square), modulus, factor)
        }
        square = payPasswordMontgomery(payPasswordProduct(square, square), modulus, factor)
    }
    return payPasswordMontgomery(result, modulus, factor)
}

private final class PayPasswordArithmetic: NSObject, MTBignumContext {
    func create() -> MTBignum { PayPasswordNumber() }
    func clone(_ other: MTBignum) -> MTBignum { preconditionFailure() }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {
        _ = payPasswordAssign(bignum, payPasswordTrimmed([UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)]))
    }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure() }
    func assignBin(to bignum: MTBignum, value: Data) {
        var result = [UInt32](repeating: 0, count: (value.count + 3) / 4)
        for (index, byte) in value.reversed().enumerated() {
            result[index / 4] |= UInt32(byte) << UInt32(8 * (index % 4))
        }
        _ = payPasswordAssign(bignum, payPasswordTrimmed(result))
    }
    func assignOne(to bignum: MTBignum) { self.assignWord(to: bignum, value: 1) }
    func assignZero(to bignum: MTBignum) { self.assignWord(to: bignum, value: 0) }
    func isOne(_ bignum: MTBignum) -> Bool { payPasswordLimbs(bignum) == [1] }
    func isZero(_ bignum: MTBignum) -> Bool { payPasswordLimbs(bignum).isEmpty }
    func getBin(_ bignum: MTBignum) -> Data {
        var result = Data()
        for limb in payPasswordLimbs(bignum).reversed() {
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
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 { payPasswordOrder(payPasswordLimbs(a), payPasswordLimbs(b)) }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        payPasswordAssign(result, payPasswordRemainder(payPasswordSum(payPasswordLimbs(a), payPasswordLimbs(b)), payPasswordLimbs(mod)))
    }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        let first = payPasswordRemainder(payPasswordLimbs(a), payPasswordLimbs(mod))
        let second = payPasswordRemainder(payPasswordLimbs(b), payPasswordLimbs(mod))
        return payPasswordAssign(result, payPasswordOrder(first, second) >= 0 ? payPasswordDifference(first, second) : payPasswordDifference(payPasswordSum(first, payPasswordLimbs(mod)), second))
    }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        payPasswordAssign(result, payPasswordRemainder(payPasswordProduct(payPasswordLimbs(a), payPasswordLimbs(b)), payPasswordLimbs(mod)))
    }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        payPasswordAssign(result, payPasswordPower(payPasswordLimbs(a), payPasswordLimbs(b), payPasswordLimbs(mod)))
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        payPasswordAssign(result, payPasswordSum(payPasswordLimbs(a), payPasswordLimbs(b)))
    }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        precondition(payPasswordOrder(payPasswordLimbs(a), payPasswordLimbs(b)) >= 0)
        return payPasswordAssign(result, payPasswordDifference(payPasswordLimbs(a), payPasswordLimbs(b)))
    }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        payPasswordAssign(result, payPasswordProduct(payPasswordLimbs(a), payPasswordLimbs(b)))
    }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        var square = payPasswordLimbs(a)
        var value: [UInt32] = [1]
        var remaining = payPasswordLimbs(b).first ?? 0
        while remaining != 0 {
            if remaining & 1 != 0 {
                value = payPasswordProduct(value, square)
            }
            remaining >>= 1
            if remaining != 0 {
                square = payPasswordProduct(square, square)
            }
        }
        return payPasswordAssign(result, value)
    }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        var remainder: UInt64 = 0
        for limb in payPasswordLimbs(a).reversed() {
            remainder = (remainder << 32 | UInt64(limb)) % UInt64(mod)
        }
        return UInt(remainder)
    }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { preconditionFailure() }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
}

private final class PayPasswordCrypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { PayPasswordArithmetic() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private final class PayPasswordKeychain: NSObject, MTKeychain {
    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {}
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! { nil }
    func number(forKey aKey: String!, group: String!) -> NSNumber! { nil }
    func removeObject(forKey aKey: String!, group: String!) {}
}

private struct PayPasswordEnvironment {
    let account: Account
    let manager: AccountManager<TelegramAccountManagerTypes>
    let engine: ScriptedEngine
}

private func payPasswordWithAccount(host: OfflineAccountCase, _ body: (PayPasswordEnvironment) throws -> Void) throws {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pay-password-\(UUID().uuidString)")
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
    let crypto = PayPasswordCrypto()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: crypto)
    network.context.keychain = PayPasswordKeychain()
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
    try body(PayPasswordEnvironment(account: account!, manager: manager, engine: engine))
}

private func payPasswordError(_ error: RequestStarGiftWithdrawalError) -> String {
    switch error {
    case .generic: return "generic"
    case .limitExceeded: return "limitExceeded"
    case .requestPassword: return "requestPassword"
    case .invalidPassword: return "invalidPassword"
    default: return "other"
    }
}

private func payPasswordWithdrawError(_ error: WithdrawStarGiftError) -> String {
    switch error {
    case .generic: return "generic"
    case .limitExceeded: return "limitExceeded"
    case .requestPassword: return "requestPassword"
    case .invalidPassword: return "invalidPassword"
    default: return "other"
    }
}

private func payPasswordEntry() -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 1)
    key.setUInt8(0, value: 1)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedTwoStepToken, key: key)
}

func observeLinkedPayPassword(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try payPasswordWithAccount(host: host) { environment in
        let account = environment.account
        let engine = environment.engine
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let telegram = TelegramEngine(account: account)
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "url":
                results.append(try host.first(telegram.payments.requestStarGiftWithdrawalUrl(reference: .slug(slug: a[1] as! String), password: a[2] as? String)
                |> map { "url \($0)" }
                |> `catch` { error -> Signal<String, NoError> in .single(payPasswordError(error)) }))
            case "withdraw":
                results.append(try host.first(telegram.payments.withdrawStarGift(reference: .slug(slug: a[1] as! String), keepOnProfile: false, password: a[2] as? String)
                |> map { _ -> String in }
                |> then(Signal<String, WithdrawStarGiftError>.single("ok"))
                |> `catch` { error -> Signal<String, NoError> in .single(payPasswordWithdrawError(error)) }))
            case "cachedToken":
                results.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let token = transaction.retrieveItemCacheEntry(id: payPasswordEntry())?.get(TemporaryTwoStepPasswordToken.self) else {
                        return NSNull()
                    }
                    return [Array(token.token), token.validUntilDate, token.requiresBiometrics] as [Any]
                }))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["results": results, "requests": requests]
}
#endif
