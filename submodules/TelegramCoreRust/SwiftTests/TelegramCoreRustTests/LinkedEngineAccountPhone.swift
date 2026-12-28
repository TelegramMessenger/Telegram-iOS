#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func outcome<T, E>(_ signal: Signal<T, E>, seconds: TimeInterval = 5, _ value: @escaping (T) -> Any) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error)] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: seconds) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func code(_ data: ChangeAccountPhoneNumberData) -> Any {
    [String(describing: data.type), data.hash, data.timeout.map { $0 as Any } ?? NSNull(),
     data.nextType.map { String(describing: $0) as Any } ?? NSNull()] as [Any]
}

private func secrets(_ value: Any) -> Signal<[String: String], NoError> {
    guard let values = value as? [String: String] else { return .never() }
    return .single(values)
}

private func tokenType(_ value: String) throws -> NotificationTokenType {
    switch value {
    case "aps": return .aps(encrypt: false)
    case "apsEncrypted": return .aps(encrypt: true)
    case "voip": return .voip
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEngineAccountPhone(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let data = TelegramEngine(account: account).accountData
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "request":
                let push = (a[2] as? [Any]).map { AuthorizationCodePushNotificationConfiguration(token: $0[0] as! String, isSandbox: $0[1] as! Bool) }
                trace.append(outcome(data.requestChangeAccountPhoneNumberVerification(apiId: 1, apiHash: "fixture", phoneNumber: a[1] as! String,
                    pushNotificationConfiguration: push, firebaseSecretStream: secrets(a[3])), seconds: a.count > 4 ? 0.5 : 5, code))
            case "next":
                trace.append(outcome(data.requestNextChangeAccountPhoneNumberVerification(phoneNumber: a[1] as! String, phoneCodeHash: a[2] as! String,
                    apiId: 1, apiHash: "fixture", firebaseSecretStream: secrets(a[3])), seconds: a.count > 4 ? 0.5 : 5, code))
            case "change":
                trace.append(outcome(data.requestChangeAccountPhoneNumber(phoneNumber: a[1] as! String, phoneCodeHash: a[2] as! String, phoneCode: a[3] as! String)) { _ in "value" })
            case "user":
                let id = PeerId(a[1] as! Int64)
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let user = transaction.getPeer(id) as? TelegramUser else { return NSNull() }
                    return [user.firstName ?? "", user.phone ?? ""]
                }))
            case "register":
                trace.append(outcome(data.registerNotificationToken(token: Data(a[1] as! [UInt8]), type: try tokenType(a[2] as! String), sandbox: a[3] as! Bool,
                    otherAccountUserIds: (a[4] as! [Int64]).map { PeerId.Id._internalFromInt64Value($0) }, excludeMutedChats: a[5] as! Bool)) { $0 })
            case "unregister":
                trace.append(outcome(data.unregisterNotificationToken(token: Data(a[1] as! [UInt8]), type: try tokenType(a[2] as! String),
                    otherAccountUserIds: (a[3] as! [Int64]).map { PeerId.Id._internalFromInt64Value($0) })) { _ in "value" })
            case "pendingTerms":
                let update = TermsOfServiceUpdate(id: a[1] as! String, text: "Terms", entities: [], ageConfirmation: nil)
                account.stateManager.modifyTermsOfServiceUpdate { _ in update }
            case "terms":
                trace.append(try host.first(account.stateManager.termsOfServiceUpdate).map { $0.id as Any } ?? NSNull())
            case "accept":
                trace.append(outcome(data.acceptTermsOfService(id: a[1] as! String)) { _ in "value" })
            case "review":
                trace.append(outcome(data.confirmBotConnectionReview(botId: PeerId(a[1] as! Int64))) { _ in "value" })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        let secret = try host.first(account.postbox.transaction { $0.keychainEntryForKey("master-notification-secret") ?? Data() })
        if !secret.isEmpty {
            requests = requests.mapValues { payloads in
                payloads.map { payload -> [UInt8] in
                    var data = Data(payload)
                    if let range = data.range(of: secret) {
                        data.replaceSubrange(range, with: Data(repeating: 0xaa, count: secret.count))
                    }
                    return Array(data)
                }
            }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
