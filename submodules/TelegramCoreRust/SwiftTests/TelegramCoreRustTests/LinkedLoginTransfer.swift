#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private final class TransferNumber: NSObject, MTBignum, MTRsaPublicKey {}

private final class TransferArithmetic: NSObject, MTBignumContext {
    func create() -> MTBignum { TransferNumber() }
    func clone(_ other: MTBignum) -> MTBignum { TransferNumber() }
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
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { TransferNumber() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { TransferNumber() }
}

private final class TransferCrypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { TransferArithmetic() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { TransferNumber() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private func transferArguments(_ engine: ScriptedEngine) -> NetworkInitializationArguments {
    NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil),
        externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil),
        encryptionProvider: TransferCrypto(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
}

private func transferOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func transferOutcome<T, E>(_ signal: Signal<T, E>, _ value: @escaping (T) -> Any = { _ in NSNull() }) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error).replacingOccurrences(of: "TelegramCore.", with: "")] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: 10) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func transferSession(_ session: RecentAccountSession) -> [Any] {
    [session.hash, session.deviceModel, session.platform, session.systemVersion, session.apiId, session.appName, session.appVersion,
     session.creationDate, session.activityDate, session.ip, session.country, session.region, session.flags.rawValue]
}

private final class TransferOfflineProtocol: URLProtocol {
    static let registered: Bool = URLProtocol.registerClass(TransferOfflineProtocol.self)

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

func observeLinkedLoginTransfer(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = TransferOfflineProtocol.registered
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/linked-transfer", isTemporary: true, isReadOnly: false, useCaches: false,
            removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let record = try host.first(manager.transaction { $0.createAuth([]) })!
        let arguments = transferArguments(engine)
        let login = UnauthorizedAccount(accountManager: manager, networkArguments: arguments, id: record.id,
            rootPath: account.basePath, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox,
            network: account.network, shouldKeepAutoConnection: false)
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "export":
                let ids = (a[1] as! [NSNumber]).map { PeerId.Id._internalFromInt64Value($0.int64Value) }
                let signal = TelegramEngineUnauthorized(account: login).auth.exportAuthTransferToken(accountManager: manager, otherAccountUserIds: ids, syncContacts: a[2] as! Bool)
                trace.append(transferOutcome(signal) { result -> Any in
                    switch result {
                    case let .displayToken(token): return ["token", Array(token.value), token.validUntil] as [Any]
                    case let .changeAccountAndRetry(updated): return ["retry", updated.masterDatacenterId, updated === login] as [Any]
                    case .loggedIn: return ["loggedIn"]
                    case let .passwordRequested(updated): return ["password", updated.masterDatacenterId, updated === login] as [Any]
                    }
                })
            case "state":
                let state = try host.first(account.postbox.transaction { $0.getState() })
                if let state = state as? AuthorizedAccountState {
                    trace.append(["authorized", state.peerId.id._internalGetInt64Value(), state.masterDatacenterId, state.isTestingEnvironment] as [Any])
                } else if let state = state as? UnauthorizedAccountState, case let .passwordEntry(hint, number, code, suggestReset, sync) = state.contents {
                    trace.append(["password", hint, transferOptional(number), code == nil, suggestReset, sync, state.masterDatacenterId] as [Any])
                } else {
                    trace.append(NSNull())
                }
            case "contacts":
                trace.append(try host.first(account.postbox.transaction {
                    transferOptional($0.getPreferencesEntry(key: PreferencesKeys.contactsSettings)?.get(ContactsSettings.self)?.synchronizeContacts)
                }))
            case "current":
                trace.append(try host.first(manager.transaction { transaction -> [Any] in
                    [transaction.getCurrent()?.0 == login.id, transaction.getCurrentAuth() != nil]
                }))
            case "futureToken":
                trace.append(try host.first(manager.transaction { transaction -> Any in
                    transferOptional(transaction.getStoredLoginTokens().first.map { Array($0) })
                }))
            case "approve":
                let context = ActiveSessionsContext(account: account)
                let approved = transferOutcome(approveAuthTransferToken(account: account, token: Data(a[1] as! [UInt8]), activeSessionsContext: context), transferSession)
                let listed = transferOutcome(context.state |> filter { !$0.sessions.isEmpty || approved.count == 1 } |> take(1)) { state -> Any in
                    state.sessions.map(transferSession)
                }
                trace.append([approved, listed] as [Any])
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
