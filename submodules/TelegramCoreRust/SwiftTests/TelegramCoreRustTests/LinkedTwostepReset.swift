#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func resetOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func resetFailure<E>(_ error: E) -> Any {
    if let error = error as? MTRpcError {
        return [Int(error.errorCode), error.errorDescription ?? ""] as [Any]
    }
    return String(describing: error).replacingOccurrences(of: "TelegramCore.", with: "")
}

private func resetOutcome<T, E>(_ signal: Signal<T, E>, _ value: @escaping (T) -> Any = { _ in NSNull() }) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", resetFailure(error)] as [Any]] }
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

private func resetToken(_ token: TemporaryTwoStepPasswordToken?) -> Any {
    resetOptional(token.map { [Array($0.token), $0.validUntilDate, $0.requiresBiometrics] as [Any] })
}

private func resetResult(_ result: RequestTwoStepPasswordResetResult) -> Any {
    switch result {
    case .done: return ["done"]
    case let .waitingForReset(timestamp): return ["waiting", timestamp] as [Any]
    case .declined: return ["declined"]
    case let .error(reason):
        switch reason {
        case .generic: return ["generic"]
        case let .limitExceeded(timestamp): return ["limitExceeded", resetOptional(timestamp)] as [Any]
        }
    }
}

func observeLinkedTwostepReset(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let auth = TelegramEngine(account: account).auth
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "authData":
                trace.append(resetOutcome(auth.twoStepAuthData()) { data -> Any in
                    [data.hasRecovery, data.hasSecretValues, resetOptional(data.currentHint), resetOptional(data.unconfirmedEmailPattern),
                     Array(data.secretRandom), resetOptional(data.pendingResetTimestamp), resetOptional(data.loginEmailPattern),
                     resetOptional(data.srpSessionData.map { [$0.id, Array($0.B)] as [Any] }),
                     data.currentPasswordDerivation != nil] as [Any]
                })
            case "recoveryCode": trace.append(resetOutcome(auth.requestTwoStepVerificationPasswordRecoveryCode()) { $0 })
            case "checkRecovery": trace.append(resetOutcome(auth.checkPasswordRecoveryCode(code: a[1] as! String)))
            case "confirm": trace.append(resetOutcome(auth.confirmTwoStepRecoveryEmail(code: a[1] as! String)))
            case "resend": trace.append(resetOutcome(auth.resendTwoStepRecoveryEmail()))
            case "cancelEmail": trace.append(resetOutcome(auth.cancelTwoStepRecoveryEmail()))
            case "reset":
                let before = Int32(account.network.globalTime)
                let outcome = resetOutcome(auth.requestTwoStepPasswordReset(), resetResult)
                trace.append([before, outcome, Int32(account.network.globalTime)] as [Any])
            case "decline": trace.append(resetOutcome(auth.declineTwoStepPasswordReset()))
            case "cached": trace.append(resetOutcome(auth.cachedTwoStepPasswordToken(), resetToken))
            case "cache":
                let token = (a[1] as? [Any]).map {
                    TemporaryTwoStepPasswordToken(token: Data($0[0] as! [UInt8]), validUntilDate: ($0[1] as! NSNumber).int32Value, requiresBiometrics: $0[2] as! Bool)
                }
                trace.append(resetOutcome(auth.cacheTwoStepPasswordToken(token: token)))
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
