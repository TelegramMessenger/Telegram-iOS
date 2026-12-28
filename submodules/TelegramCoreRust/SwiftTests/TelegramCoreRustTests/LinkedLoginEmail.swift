#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func emailSeed(_ spec: Any) -> UnauthorizedAccountStateContents {
    if let name = spec as? String {
        return name == "signup" ? .signUp(number: "+100", codeHash: "h", firstName: "", lastName: "", termsOfService: nil, syncContacts: true, simCheckRequired: false) : .empty
    }
    let fields = spec as! [Any]
    func codeType(_ name: String) -> SentAuthorizationCodeType {
        name == "word" ? .word(startsWith: "a") : .sms(length: 5)
    }
    let previous = (fields[3] as? String).map { name -> UnauthorizedAccountStateContents in
        .confirmationCodeEntry(number: "+100", type: codeType(name), hash: "old", timeout: nil, nextType: nil, syncContacts: true, previousCodeEntry: nil, usePrevious: false)
    }
    return .confirmationCodeEntry(number: "+100", type: codeType(fields[0] as! String), hash: fields[1] as! String, timeout: nil,
                                  nextType: (fields[2] as! NSNumber).boolValue ? .sms : nil, syncContacts: true, previousCodeEntry: previous, usePrevious: false)
}

func observeLinkedLoginEmail(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/linked-email", isTemporary: true, isReadOnly: false, useCaches: false,
            removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let record = try host.first(manager.transaction { $0.createAuth([]) })!
        let login = UnauthorizedAccount(accountManager: manager, networkArguments: flowsArguments(engine), id: record.id,
            rootPath: account.basePath, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox,
            network: account.network, shouldKeepAutoConnection: false)
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "seed":
                let contents = emailSeed(a[1])
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    transaction.setState(UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, contents: contents))
                    return true
                })
            case "send":
                let signal = sendAuthorizationCode(accountManager: manager, account: login, phoneNumber: "+100", apiId: 7, apiHash: "hash",
                    pushNotificationConfiguration: nil, firebaseSecretStream: flowsSecrets(a[1], false), syncContacts: true, forcedPasswordSetupNotice: { _ in nil })
                trace.append(flowsOutcome(signal))
            case "resend":
                let signal = resendAuthorizationCode(accountManager: manager, account: login, apiId: 7, apiHash: "hash", firebaseSecretStream: flowsSecrets(a[1], false))
                trace.append(flowsOutcome(signal, (a[2] as! NSNumber).doubleValue))
            case "sendEmail":
                trace.append(flowsOutcome(sendLoginEmailCode(account: login, email: a[1] as! String)))
            case "verifyEmail":
                let value = a[2] as! String
                let code: AuthorizationCode.EmailVerification
                switch a[1] as! String {
                case "apple": code = .appleToken(value)
                case "google": code = .googleToken(value)
                default: code = .emailCode(value)
                }
                trace.append(flowsOutcome(verifyLoginEmailSetup(account: login, code: code)))
            case "resetEmail":
                trace.append(flowsOutcome(resetLoginEmail(account: login, phoneNumber: "+999", phoneCodeHash: "ignored")))
            case "signIn":
                let signal = authorizeWithCode(accountManager: manager, account: login, code: .phoneCode(a[1] as! String), termsOfService: nil, forcedPasswordSetupNotice: { _ in nil })
                trace.append(flowsOutcome(signal) { result -> Any in
                    if case .loggedIn = result { return "loggedIn" }
                    return "signUp"
                })
            case "signUp":
                let video: Signal<UploadedPeerPhotoData?, NoError>? = nil
                let signal = signUpWithName(accountManager: manager, account: login, firstName: "A", lastName: "B", avatarData: nil, avatarVideo: video,
                    videoStartTimestamp: nil, disableJoinNotifications: (a[1] as! NSNumber).boolValue, forcedPasswordSetupNotice: { _ in nil }, simCheckRequiredNotice: { nil })
                trace.append(flowsOutcome(signal))
            case "accountReset":
                trace.append(flowsOutcome(performAccountReset(account: login)))
            case "state":
                let state = try host.first(account.postbox.transaction { $0.getState() })
                if let state = state as? AuthorizedAccountState {
                    trace.append(["authorized", state.peerId.id._internalGetInt64Value(), state.masterDatacenterId] as [Any])
                } else if let state = state as? UnauthorizedAccountState {
                    trace.append(flowsContents(state.contents))
                } else {
                    trace.append(NSNull())
                }
            case "seedRecords":
                let orders = a[1] as! [Any]
                trace.append(try host.first(manager.transaction { transaction -> Int in
                    for order in orders {
                        let attributes: [TelegramAccountManagerTypes.Attribute] = (order as? NSNumber).map { [.sortOrder(AccountSortOrderAttribute(order: $0.int32Value))] } ?? []
                        _ = transaction.createRecord(attributes)
                    }
                    return transaction.getRecords().count
                }))
            case "records":
                trace.append(try host.first(manager.transaction { transaction -> [Any] in
                    let current = transaction.getCurrent()
                    var support = false
                    var order: Int32?
                    for attribute in current?.1 ?? [] {
                        if case .supportUserInfo = attribute { support = true }
                        if case let .sortOrder(value) = attribute { order = value.order }
                    }
                    return [current?.0 == login.id, support, flowsOptional(order)]
                }))
            default:
                preconditionFailure()
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
