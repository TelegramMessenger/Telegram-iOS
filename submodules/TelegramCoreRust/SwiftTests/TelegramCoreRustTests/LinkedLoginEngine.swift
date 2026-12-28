#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func engineOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func engineOutcome<T, E>(_ signal: Signal<T, E>, _ wait: Double = 10, _ value: @escaping (T) -> Any = { _ in "value" }) -> [Any] {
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
    if XCTWaiter.wait(for: [ended], timeout: wait) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func enginePasskey(_ passkey: TelegramPasskey) -> [Any] {
    [passkey.id, passkey.name, passkey.date, engineOptional(passkey.emojiId), engineOptional(passkey.lastUsageDate)]
}

private func engineData(_ data: TwoStepAuthData) -> Any {
    [engineOptional(data.currentHint), data.hasRecovery, data.hasSecretValues, data.currentPasswordDerivation == nil] as [Any]
}

private func engineReset(_ data: CancelAccountResetData) -> Any {
    [String(describing: data.type), data.hash, engineOptional(data.timeout), engineOptional(data.nextType.map { String(describing: $0) })] as [Any]
}

func observeLinkedLoginEngine(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/linked-engine", isTemporary: true, isReadOnly: false, useCaches: false,
            removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let record = try host.first(manager.transaction { $0.createAuth([]) })!
        let login = UnauthorizedAccount(accountManager: manager, networkArguments: account.networkArguments, id: record.id,
            rootPath: account.basePath, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox,
            network: account.network, shouldKeepAutoConnection: false)
        let unauthorized = TelegramEngineUnauthorized(account: login)
        let authorized = TelegramEngine(account: account)
        for a in input["actions"] as! [[Any]] {
            let name = a[0] as! String
            let some: SomeTelegramEngine = name.hasPrefix("some.a.") ? .authorized(authorized) : .unauthorized(unauthorized)
            switch name {
            case "test":
                trace.append(engineOutcome(unauthorized.auth.test(), 10) { $0 })
            case "data":
                trace.append(engineOutcome(unauthorized.auth.twoStepAuthData(), 10, engineData))
            case "some.a.data", "some.u.data":
                trace.append(engineOutcome(some.auth.twoStepAuthData(), 10, engineData))
            case "removePassword":
                trace.append(engineOutcome(unauthorized.auth.updateTwoStepVerificationPassword(currentPassword: nil, updatedPassword: .none), 10) { result -> Any in
                    if case .none = result { return "none" }
                    return "password"
                })
            case "some.a.removePassword", "some.u.removePassword":
                trace.append(engineOutcome(some.auth.updateTwoStepVerificationPassword(currentPassword: nil, updatedPassword: .none), 10) { result -> Any in
                    if case .none = result { return "none" }
                    return "password"
                })
            case "recoveryCode":
                trace.append(engineOutcome(unauthorized.auth.requestTwoStepVerificationPasswordRecoveryCode(), 10) { $0 })
            case "some.a.recoveryCode", "some.u.recoveryCode":
                trace.append(engineOutcome(some.auth.requestTwoStepVerificationPasswordRecoveryCode(), 10) { $0 })
            case "checkRecovery":
                trace.append(engineOutcome(unauthorized.auth.checkPasswordRecoveryCode(code: a[1] as! String)))
            case "some.a.checkRecovery", "some.u.checkRecovery":
                trace.append(engineOutcome(some.auth.checkPasswordRecoveryCode(code: a[1] as! String)))
            case "recover":
                trace.append(engineOutcome(unauthorized.auth.performPasswordRecovery(code: a[1] as! String, updatedPassword: .none)))
            case "resend":
                trace.append(engineOutcome(unauthorized.auth.resendTwoStepRecoveryEmail()))
            case "upload":
                let resource = LocalFileMediaResource(fileId: (a[1] as! NSNumber).int64Value)
                account.postbox.mediaBox.storeResourceData(resource.id, data: Data(a[2] as! [UInt8]), synchronous: true)
                trace.append(engineOutcome(unauthorized.auth.uploadedPeerVideo(resource: EngineMediaResource(resource)), 10) { $0.isCompleted })
            case "reportMissing":
                trace.append(engineOutcome(unauthorized.auth.reportMissingCode(phoneNumber: a[1] as! String, phoneCodeHash: a[2] as! String, mnc: a[3] as! String)))
            case "reportMissingAuthorized":
                trace.append(engineOutcome(authorized.auth.reportMissingCode(phoneNumber: a[1] as! String, phoneCodeHash: a[2] as! String, mnc: a[3] as! String)))
            case "passkeyLogin":
                trace.append(engineOutcome(unauthorized.auth.requestPasskeyLoginData(apiId: (a[1] as! NSNumber).int32Value, apiHash: a[2] as! String), 10) { engineOptional($0) })
            case "state":
                trace.append(engineOutcome(unauthorized.auth.state() |> take(1), 10) { state -> Any in
                    switch state {
                    case let .unauthorized(value):
                        if case .empty = value.contents {
                            return ["unauthorized", value.masterDatacenterId, value.isTestingEnvironment, "empty"] as [Any]
                        }
                        return "unauthorized"
                    case .authorized: return "authorized"
                    case nil: return NSNull()
                    }
                })
            case "setState":
                let state = UnauthorizedAccountState(isTestingEnvironment: a[2] as! Bool, masterDatacenterId: (a[1] as! NSNumber).int32Value, contents: .empty)
                trace.append(engineOutcome(unauthorized.auth.setState(state: state)))
            case "setAuthorized":
                let signal = account.postbox.transaction { transaction -> Void in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: nil, invalidatedChannels: []))
                }
                trace.append(engineOutcome(signal))
            case "invalidate":
                trace.append(engineOutcome(authorized.auth.invalidateLoginCodes(codes: a[1] as! [String]), (a[2] as! NSNumber).doubleValue))
            case "passkeys":
                trace.append(engineOutcome(authorized.auth.passkeysData(), 10) { $0.map(enginePasskey) })
            case "passkeyRegistration":
                trace.append(engineOutcome(authorized.auth.requestPasskeyRegistration(), 10) { engineOptional($0) })
            case "createPasskey":
                trace.append(engineOutcome(authorized.auth.requestCreatePasskey(id: a[1] as! String, clientData: a[2] as! String, attestationObject: Data(a[3] as! [UInt8])), 10) { engineOptional($0.map(enginePasskey)) })
            case "deletePasskey":
                trace.append(engineOutcome(authorized.auth.deletePasskey(id: a[1] as! String), 10) { $0 })
            case "cancelData":
                trace.append(engineOutcome(authorized.auth.requestCancelAccountResetData(hash: a[1] as! String), (a[2] as! NSNumber).doubleValue, engineReset))
            case "cancelNext":
                trace.append(engineOutcome(authorized.auth.requestNextCancelAccountResetOption(phoneNumber: a[1] as! String, phoneCodeHash: a[2] as! String), (a[3] as! NSNumber).doubleValue, engineReset))
            case "cancelConfirm":
                trace.append(engineOutcome(authorized.auth.requestCancelAccountReset(phoneCodeHash: a[1] as! String, phoneCode: a[2] as! String)))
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
