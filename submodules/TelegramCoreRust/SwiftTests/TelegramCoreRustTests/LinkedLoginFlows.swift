#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private final class FlowsNumber: NSObject, MTBignum, MTRsaPublicKey {}

private final class FlowsArithmetic: NSObject, MTBignumContext {
    func create() -> MTBignum { FlowsNumber() }
    func clone(_ other: MTBignum) -> MTBignum { FlowsNumber() }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {}
    func assignHex(to bignum: MTBignum, value: String) {}
    func assignBin(to bignum: MTBignum, value: Data) {}
    func assignOne(to bignum: MTBignum) {}
    func assignZero(to bignum: MTBignum) {}
    func isOne(_ bignum: MTBignum) -> Bool { false }
    func isZero(_ bignum: MTBignum) -> Bool { true }
    func getBin(_ bignum: MTBignum) -> Data { Data() }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { 0 }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 { 0 }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { false }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { false }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { false }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { false }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { false }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { false }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { false }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { false }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { false }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt { 0 }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { false }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { FlowsNumber() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { FlowsNumber() }
}

private final class FlowsCrypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { FlowsArithmetic() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { FlowsNumber() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

func flowsArguments(_ engine: ScriptedEngine) -> NetworkInitializationArguments {
    _ = FlowsOfflineProtocol.registered
    return NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil),
        externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil),
        encryptionProvider: FlowsCrypto(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
}

func flowsOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func flowsError<E>(_ error: E) -> Any {
    if let error = error as? AuthorizationCodeRequestError, case let .generic(info) = error {
        return ["generic", flowsOptional(info.map { [$0.0, $0.1] as [Any] })] as [Any]
    }
    return String(describing: error).replacingOccurrences(of: "TelegramCore.", with: "")
}

func flowsOutcome<T, E>(_ signal: Signal<T, E>, _ wait: Double = 10, _ value: @escaping (T) -> Any = { _ in "value" }) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", flowsError(error)] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: wait) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

func flowsContents(_ contents: UnauthorizedAccountStateContents) -> Any {
    switch contents {
    case .empty:
        return ["empty"]
    case let .phoneEntry(country, number):
        return ["phone", country, number] as [Any]
    case let .confirmationCodeEntry(number, type, hash, timeout, nextType, sync, previous, usePrevious):
        return ["code", number, String(describing: type), hash, flowsOptional(timeout), flowsOptional(nextType?.rawValue), sync,
                flowsOptional(previous.map(flowsContents)), usePrevious] as [Any]
    case let .passwordEntry(hint, number, code, suggestReset, sync):
        return ["password", hint, flowsOptional(number), code == nil, suggestReset, sync] as [Any]
    case let .payment(number, hash, product, days, email, subject, sync):
        return ["payment", number, hash, product, days, email, subject, sync] as [Any]
    case .signUp:
        return ["signup"]
    default:
        return ["other"]
    }
}

private func flowsNotice(_ value: Any) -> (NoticeEntryKey, CodableEntry)? {
    guard let fields = value as? [Any] else { return nil }
    let key = NoticeEntryKey(namespace: ValueBoxKey(fields[0] as! String), key: ValueBoxKey(fields[1] as! String))
    return (key, CodableEntry(data: Data(fields[2] as! [UInt8])))
}

func flowsSecrets(_ value: Any, _ completes: Bool) -> Signal<[String: String], NoError> {
    guard let secrets = value as? [String: String] else { return .never() }
    let first: Signal<[String: String], NoError> = .single(secrets)
    return completes ? first : first |> then(.never())
}

private final class FlowsOfflineProtocol: URLProtocol {
    static let registered: Bool = URLProtocol.registerClass(FlowsOfflineProtocol.self)

    override class func canInit(with request: URLRequest) -> Bool {
        ["http", "https"].contains(request.url?.scheme ?? "")
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

func observeLinkedLoginFlows(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = FlowsOfflineProtocol.registered
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String {
                    let pieces = error.split(separator: ":", maxSplits: 1)
                    if pieces.count == 2, let code = Int32(pieces[0]) {
                        return .rpcError(code, String(pieces[1]))
                    }
                    return .error(error)
                }
                return .value(Data(value as! [UInt8]))
            })
        }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/linked-flows", isTemporary: true, isReadOnly: false, useCaches: false,
            removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let record = try host.first(manager.transaction { $0.createAuth([]) })!
        let arguments = flowsArguments(engine)
        let login = UnauthorizedAccount(accountManager: manager, networkArguments: arguments, id: record.id,
            rootPath: account.basePath, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox,
            network: account.network, shouldKeepAutoConnection: false)
        var updated: UnauthorizedAccount = login
        let describe: (UnauthorizedAccount) -> [Any] = { value in
            updated = value
            return [value.masterDatacenterId, value === login]
        }
        let sendResult: (SendAuthorizationCodeResult) -> Any = { result in
            switch result {
            case let .sentCode(value): return ["sent"] + describe(value)
            case .loggedIn: return ["loggedIn"]
            }
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "send":
                let options = a[1] as! [String: Any]
                let push = (options["push"] as? [Any]).map { AuthorizationCodePushNotificationConfiguration(token: $0[0] as! String, isSandbox: $0[1] as! Bool) }
                let signal = sendAuthorizationCode(accountManager: manager, account: login, phoneNumber: options["phone"] as! String,
                    apiId: (options["apiId"] as! NSNumber).int32Value, apiHash: options["apiHash"] as! String, pushNotificationConfiguration: push,
                    firebaseSecretStream: flowsSecrets(options["secrets"] as Any, options["complete"] as? Bool ?? false),
                    syncContacts: options["sync"] as! Bool, disableAuthTokens: options["disable"] as? Bool ?? false,
                    forcedPasswordSetupNotice: { days in
                        trace.append(["noticeDays", days] as [Any])
                        return flowsNotice(options["notice"] as Any)
                    })
                let outcome = flowsOutcome(signal, (options["wait"] as? NSNumber)?.doubleValue ?? 10, sendResult)
                trace.append(outcome)
            case "resend":
                let signal = resendAuthorizationCode(accountManager: manager, account: login, apiId: 7, apiHash: "hash",
                    firebaseSecretStream: flowsSecrets(a[1], false))
                trace.append(flowsOutcome(signal))
            case "passkey":
                let options = a[1] as! [String: Any]
                let passkey = AuthorizationPasskeyData(id: options["id"] as! String, clientData: options["client"] as! String,
                    authenticatorData: Data(options["authenticator"] as! [UInt8]), signature: Data(options["signature"] as! [UInt8]),
                    userHandle: options["handle"] as! String)
                let foreign = (options["foreign"] as? [NSNumber]).map { (id: $0[0].intValue, authKeyId: $0[1].int64Value) }
                let signal = authorizeWithPasskey(accountManager: manager, account: login, passkey: passkey, foreignDatacenter: foreign,
                    forcedPasswordSetupNotice: { days in
                        trace.append(["noticeDays", days] as [Any])
                        return flowsNotice(options["notice"] as Any)
                    }, syncContacts: options["sync"] as! Bool)
                let outcome = flowsOutcome(signal) { describe($0.updatedAccount) }
                trace.append(outcome)
            case "seedSignUp":
                let state = UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2,
                    contents: .signUp(number: a[1] as! String, codeHash: a[2] as! String, firstName: "", lastName: "", termsOfService: nil, syncContacts: false, simCheckRequired: false))
                trace.append(flowsOutcome(account.postbox.transaction { $0.setState(state) }))
            case "signUp":
                let video: Signal<UploadedPeerPhotoData?, NoError>? = nil
                let signal = signUpWithName(accountManager: manager, account: login, firstName: a[1] as! String, lastName: a[2] as! String,
                    avatarData: (a[3] as? [UInt8]).map { Data($0) }, avatarVideo: video, videoStartTimestamp: nil,
                    forcedPasswordSetupNotice: { _ in nil }, simCheckRequiredNotice: { nil })
                trace.append(flowsOutcome(signal))
            case "state":
                let state = try host.first(account.postbox.transaction { $0.getState() })
                if let state = state as? AuthorizedAccountState {
                    trace.append(["authorized", state.peerId.id._internalGetInt64Value(), state.masterDatacenterId, updated === login] as [Any])
                } else if let state = state as? UnauthorizedAccountState {
                    trace.append([state.masterDatacenterId, flowsContents(state.contents)] as [Any])
                } else {
                    trace.append(NSNull())
                }
            case "records":
                trace.append(try host.first(manager.transaction { transaction -> [Any] in
                    let current = transaction.getCurrent()
                    let support = current?.1.contains(where: { if case .supportUserInfo = $0 { return true } else { return false } }) ?? false
                    return [current?.0 == login.id, transaction.getCurrentAuth() != nil, support]
                }))
            case "notice":
                let key = NoticeEntryKey(namespace: ValueBoxKey(a[1] as! String), key: ValueBoxKey(a[2] as! String))
                trace.append(try host.first(account.postbox.transaction { flowsOptional($0.getNoticeEntry(key: key).map { Array($0.data) }) }))
            case "codable":
                let value = a[1] as! String
                let codes: [AuthorizationCode] = [.phoneCode(value), .emailVerification(.emailCode(value)),
                    .emailVerification(.appleToken(value)), .emailVerification(.googleToken(value))]
                trace.append(codes.map { code -> [Any] in
                    let encoder = PostboxEncoder()
                    code.encode(encoder)
                    let data = encoder.makeData()
                    return [Array(data), AuthorizationCode(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data))) == code]
                })
            case "testDelete":
                let root = account.basePath + "/linked-flows-test-\(trace.count)"
                let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)
                let signal = test_loginAndDeleteAccount(rootPath: root, accountManager: manager, networkArguments: arguments,
                    encryptionParameters: encryption, phoneNumber: a[1] as! String, phoneCode: a[2] as! String)
                trace.append(flowsOutcome(signal, 30))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
