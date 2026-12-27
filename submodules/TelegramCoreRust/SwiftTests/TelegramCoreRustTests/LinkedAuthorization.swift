#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedAuthorizationFields = [String: Any]
private typealias LinkedAuthorizationManager = AccountManager<TelegramAccountManagerTypes>

private func linkedAuthorizationRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedAuthorizationField<T>(_ input: LinkedAuthorizationFields, _ key: String) throws -> T {
    try linkedAuthorizationRequire(input[key] as? T)
}

private func linkedAuthorizationOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedAuthorizationReply(_ value: Any) throws -> ScriptedEngine.Reply {
    if let error = value as? String {
        let pieces = error.split(separator: ":", maxSplits: 1)
        if pieces.count == 2, let code = Int32(pieces[0]) {
            return .rpcError(code, String(pieces[1]))
        }
        return .error(error)
    }
    return .value(Data(try linkedAuthorizationRequire(value as? [UInt8])))
}

private func linkedAuthorizationError<E>(_ error: E) -> Any {
    if let error = error as? AuthorizationCodeRequestError, case let .generic(info) = error {
        return ["kind": "generic", "info": linkedAuthorizationOptional(info.map { [$0.0, $0.1] as [Any] })] as LinkedAuthorizationFields
    }
    return String(describing: error)
}

private func linkedAuthorizationSignal<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase, encode: (T) throws -> Any = { _ in NSNull() }) throws -> LinkedAuthorizationFields {
    let values = Atomic<[T]>(value: [])
    let error = Atomic<E?>(value: nil)
    let completed = try host.terminal(signal
    |> beforeNext { value in _ = values.modify { $0 + [value] } }
    |> mapError { failure -> E in
        _ = error.swap(failure)
        return failure
    })
    return ["completed": completed, "values": try values.with { $0 }.map(encode),
            "error": linkedAuthorizationOptional(error.with { $0 }.map(linkedAuthorizationError))]
}

private func linkedAuthorizationCode(_ input: LinkedAuthorizationFields) throws -> AuthorizationCode {
    let kind: String = try linkedAuthorizationField(input, "kind")
    let value: String = try linkedAuthorizationField(input, "value")
    switch kind {
    case "phone": return .phoneCode(value)
    case "email": return .emailVerification(.emailCode(value))
    case "apple": return .emailVerification(.appleToken(value))
    case "google": return .emailVerification(.googleToken(value))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedAuthorizationEmail(_ input: LinkedAuthorizationFields) throws -> AuthorizationCode.EmailVerification {
    let fields: LinkedAuthorizationFields = try linkedAuthorizationField(input, "code")
    if case let .emailVerification(value) = try linkedAuthorizationCode(fields) { return value }
    throw CocoaError(.fileReadCorruptFile)
}

private func linkedAuthorizationCodeValue(_ code: AuthorizationCode) -> LinkedAuthorizationFields {
    switch code {
    case let .phoneCode(value): return ["kind": "phone", "value": value]
    case let .emailVerification(.emailCode(value)): return ["kind": "email", "value": value]
    case let .emailVerification(.appleToken(value)): return ["kind": "apple", "value": value]
    case let .emailVerification(.googleToken(value)): return ["kind": "google", "value": value]
    }
}

private func linkedAuthorizationTerms(_ input: LinkedAuthorizationFields) throws -> UnauthorizedAccountTermsOfService {
    let encoded = try JSONSerialization.data(withJSONObject: linkedAuthorizationField(input, "entities") as [LinkedAuthorizationFields])
    let entities = try JSONDecoder().decode([MessageTextEntity].self, from: encoded)
    return UnauthorizedAccountTermsOfService(id: try linkedAuthorizationField(input, "id"), text: try linkedAuthorizationField(input, "text"),
                                             entities: entities, ageConfirmation: input["age"] as? Int32)
}

private func linkedAuthorizationTermsValue(_ terms: UnauthorizedAccountTermsOfService) throws -> LinkedAuthorizationFields {
    let entities = try JSONSerialization.jsonObject(with: JSONEncoder().encode(terms.entities))
    return ["id": terms.id, "text": terms.text, "entities": entities, "age": linkedAuthorizationOptional(terms.ageConfirmation)]
}

private func linkedAuthorizationType(_ input: LinkedAuthorizationFields) throws -> SentAuthorizationCodeType {
    switch input["kind"] as? String {
    case "sms": return .sms(length: try linkedAuthorizationField(input, "length"))
    case "phrase": return .phrase(startsWith: input["startsWith"] as? String)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedAuthorizationTypeValue(_ type: SentAuthorizationCodeType) -> LinkedAuthorizationFields {
    switch type {
    case let .otherSession(length): return ["kind": "otherSession", "length": length]
    case let .sms(length): return ["kind": "sms", "length": length]
    case let .call(length): return ["kind": "call", "length": length]
    case let .flashCall(pattern): return ["kind": "flashCall", "pattern": pattern]
    case let .missedCall(prefix, length): return ["kind": "missedCall", "prefix": prefix, "length": length]
    case let .email(pattern, length, resetPeriod, resetDate, apple, setup):
        return ["kind": "email", "pattern": pattern, "length": length, "resetPeriod": linkedAuthorizationOptional(resetPeriod),
                "resetDate": linkedAuthorizationOptional(resetDate), "apple": apple, "setup": setup]
    case let .emailSetupRequired(apple): return ["kind": "emailSetupRequired", "apple": apple]
    case let .fragment(url, length): return ["kind": "fragment", "url": url, "length": length]
    case let .firebase(pushTimeout, length): return ["kind": "firebase", "pushTimeout": linkedAuthorizationOptional(pushTimeout), "length": length]
    case let .word(start): return ["kind": "word", "startsWith": linkedAuthorizationOptional(start)]
    case let .phrase(start): return ["kind": "phrase", "startsWith": linkedAuthorizationOptional(start)]
    }
}

private func linkedAuthorizationContents(_ input: LinkedAuthorizationFields) throws -> UnauthorizedAccountStateContents {
    switch input["kind"] as? String {
    case "phone":
        return .phoneEntry(countryCode: try linkedAuthorizationField(input, "country"), number: try linkedAuthorizationField(input, "number"))
    case "confirmation":
        let fields: LinkedAuthorizationFields = try linkedAuthorizationField(input, "type")
        return .confirmationCodeEntry(number: try linkedAuthorizationField(input, "number"), type: try linkedAuthorizationType(fields),
                                      hash: try linkedAuthorizationField(input, "hash"), timeout: input["timeout"] as? Int32,
                                      nextType: (input["next"] as? Int32).flatMap(AuthorizationCodeNextType.init(rawValue:)),
                                      syncContacts: try linkedAuthorizationField(input, "sync"),
                                      previousCodeEntry: try (input["previous"] as? LinkedAuthorizationFields).map(linkedAuthorizationContents),
                                      usePrevious: try linkedAuthorizationField(input, "usePrevious"))
    case "password":
        return .passwordEntry(hint: try linkedAuthorizationField(input, "hint"), number: input["number"] as? String,
                              code: try (input["code"] as? LinkedAuthorizationFields).map(linkedAuthorizationCode),
                              suggestReset: try linkedAuthorizationField(input, "suggestReset"), syncContacts: try linkedAuthorizationField(input, "sync"))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedAuthorizationContentsValue(_ contents: UnauthorizedAccountStateContents) throws -> LinkedAuthorizationFields {
    switch contents {
    case .empty: return ["kind": "empty"]
    case let .phoneEntry(country, number): return ["kind": "phone", "country": country, "number": number]
    case let .confirmationCodeEntry(number, type, hash, timeout, next, sync, prior, usePrior):
        return ["kind": "confirmation", "number": number, "type": linkedAuthorizationTypeValue(type), "hash": hash,
                "timeout": linkedAuthorizationOptional(timeout), "next": linkedAuthorizationOptional(next?.rawValue),
                "sync": sync, "previous": try linkedAuthorizationOptional(prior.map(linkedAuthorizationContentsValue)), "usePrevious": usePrior]
    case let .passwordEntry(hint, number, code, suggestReset, sync):
        return ["kind": "password", "hint": hint, "number": linkedAuthorizationOptional(number),
                "code": linkedAuthorizationOptional(code.map(linkedAuthorizationCodeValue)), "suggestReset": suggestReset, "sync": sync]
    case let .passwordRecovery(hint, number, code, email, sync):
        return ["kind": "passwordRecovery", "hint": hint, "number": linkedAuthorizationOptional(number),
                "code": linkedAuthorizationOptional(code.map(linkedAuthorizationCodeValue)), "email": email, "sync": sync]
    case let .awaitingAccountReset(until, number, sync):
        return ["kind": "resetWait", "until": until, "number": linkedAuthorizationOptional(number), "sync": sync]
    case let .signUp(number, hash, first, last, terms, sync, sim):
        return ["kind": "signup", "number": number, "hash": hash, "first": first, "last": last,
                "terms": try linkedAuthorizationOptional(terms.map(linkedAuthorizationTermsValue)), "sync": sync, "sim": sim]
    case let .payment(number, hash, product, days, email, subject, sync):
        return ["kind": "payment", "number": number, "hash": hash, "product": product, "days": days,
                "email": email, "subject": subject, "sync": sync]
    }
}

private func linkedAuthorizationState(_ state: PostboxCoding?) throws -> Any {
    if let state = state as? UnauthorizedAccountState {
        return ["testing": state.isTestingEnvironment, "dc": state.masterDatacenterId,
                "contents": try linkedAuthorizationContentsValue(state.contents)] as LinkedAuthorizationFields
    }
    if let state = state as? AuthorizedAccountState {
        return ["testing": state.isTestingEnvironment, "dc": state.masterDatacenterId, "peer": state.peerId.toInt64()] as LinkedAuthorizationFields
    }
    return NSNull()
}

private func linkedAuthorizationKey(_ input: LinkedAuthorizationFields) throws -> NoticeEntryKey {
    NoticeEntryKey(namespace: ValueBoxKey(try linkedAuthorizationField(input, "namespace") as String),
                   key: ValueBoxKey(try linkedAuthorizationField(input, "key") as String))
}

private func linkedAuthorizationNotice(_ input: LinkedAuthorizationFields) throws -> (NoticeEntryKey, CodableEntry) {
    let bytes: [UInt8] = try linkedAuthorizationField(input, "bytes")
    return (try linkedAuthorizationKey(input), CodableEntry(data: Data(bytes)))
}

private func linkedAuthorizationRecord(_ record: AccountRecord<TelegramAccountRecordAttribute>) -> LinkedAuthorizationFields {
    ["id": record.id.int64, "attributes": record.attributes.map { attribute -> LinkedAuthorizationFields in
        switch attribute {
        case let .environment(value): return ["kind": "environment", "value": value.environment.rawValue]
        case let .sortOrder(value): return ["kind": "sortOrder", "value": value.order]
        case .supportUserInfo: return ["kind": "support"]
        case .backupData: return ["kind": "backup"]
        case .loggedOut: return ["kind": "loggedOut"]
        }
    }]
}

private func linkedAuthorizationAuthorized(_ action: LinkedAuthorizationFields, account: Account, host: OfflineAccountCase) throws -> Any {
    switch action["op"] as? String {
    case "sendEmailChange":
        return try linkedAuthorizationSignal(sendLoginEmailChangeCode(account: account, email: linkedAuthorizationField(action, "email")), host: host) {
            ["email": $0.email, "length": $0.length] as LinkedAuthorizationFields
        }
    case "verifyEmailChange":
        return try linkedAuthorizationSignal(verifyLoginEmailChange(account: account, code: linkedAuthorizationEmail(action)), host: host)
    case "checkRecovery":
        return try linkedAuthorizationSignal(_internal_checkPasswordRecoveryCode(network: account.network, code: linkedAuthorizationField(action, "code")), host: host)
    case "reportMissing":
        return try linkedAuthorizationSignal(_internal_reportMissingCode(network: account.network, phoneNumber: linkedAuthorizationField(action, "number"),
                    phoneCodeHash: linkedAuthorizationField(action, "hash"), mnc: linkedAuthorizationField(action, "mnc")), host: host)
    case "invalidate":
        return try linkedAuthorizationSignal(_internal_invalidateLoginCodes(network: account.network, codes: linkedAuthorizationField(action, "codes")), host: host)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedAuthorizationUnauthorized(_ actions: [LinkedAuthorizationFields], account: Account, host: OfflineAccountCase) throws -> [Any] {
    let manager = LinkedAuthorizationManager(basePath: account.basePath + "/linked-authorization", isTemporary: true, isReadOnly: false, useCaches: false,
        removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    let record = try linkedAuthorizationRequire(host.first(manager.transaction { $0.createAuth([]) }))
    let auth = UnauthorizedAccount(accountManager: manager, networkArguments: account.networkArguments, id: record.id,
        rootPath: account.basePath, basePath: account.basePath, testingEnvironment: account.testingEnvironment, postbox: account.postbox,
        network: account.network, shouldKeepAutoConnection: false)
    defer { host.drainManager(manager) }
    var saved: [String: AuthorizationSignUpData] = [:]
    return try actions.map { action -> Any in
        let operation: String = try linkedAuthorizationField(action, "op")
        switch operation {
        case "seed":
            let contents = try linkedAuthorizationContents(linkedAuthorizationField(action, "contents"))
            let state = UnauthorizedAccountState(isTestingEnvironment: try linkedAuthorizationField(action, "testing"),
                                                masterDatacenterId: try linkedAuthorizationField(action, "dc"), contents: contents)
            return try host.terminal(auth.postbox.transaction { $0.setState(state) })
        case "state":
            return try linkedAuthorizationState(host.first(auth.postbox.transaction { $0.getState() }))
        case "clock":
            return Int64(Date().timeIntervalSince1970)
        case "sendEmailSetup":
            return try linkedAuthorizationSignal(sendLoginEmailCode(account: auth, email: linkedAuthorizationField(action, "email")), host: host)
        case "verifyEmailSetup":
            return try linkedAuthorizationSignal(verifyLoginEmailSetup(account: auth, code: linkedAuthorizationEmail(action)), host: host)
        case "resetEmail":
            return try linkedAuthorizationSignal(resetLoginEmail(account: auth, phoneNumber: linkedAuthorizationField(action, "number"),
                            phoneCodeHash: linkedAuthorizationField(action, "hash")), host: host)
        case "toggle":
            return try linkedAuthorizationSignal(togglePreviousCodeEntry(account: auth), host: host)
        case "resend":
            let secrets: [String: String] = try linkedAuthorizationField(action, "secrets")
            return try linkedAuthorizationSignal(resendAuthorizationCode(accountManager: manager, account: auth, apiId: linkedAuthorizationField(action, "apiId"),
                            apiHash: linkedAuthorizationField(action, "apiHash"), firebaseSecretStream: .single(secrets)), host: host)
        case "signIn":
            let code = try linkedAuthorizationCode(linkedAuthorizationField(action, "code"))
            let terms = try (action["terms"] as? LinkedAuthorizationFields).map(linkedAuthorizationTerms)
            let forced = try (action["forced"] as? LinkedAuthorizationFields).map(linkedAuthorizationNotice)
            let days = Atomic<[Int32]>(value: [])
            var observed = try linkedAuthorizationSignal(authorizeWithCode(accountManager: manager, account: auth, code: code, termsOfService: terms,
                forcedPasswordSetupNotice: { value in
                    _ = days.modify { $0 + [value] }
                    return forced
                }), host: host) { value -> LinkedAuthorizationFields in
                    switch value {
                    case .loggedIn: return ["kind": "loggedIn"]
                    case let .signUp(data):
                        if let name = action["save"] as? String { saved[name] = data }
                        return ["kind": "signup", "number": data.number, "hash": data.codeHash, "code": linkedAuthorizationCodeValue(data.code),
                                "terms": try linkedAuthorizationOptional(data.termsOfService.map(linkedAuthorizationTermsValue)),
                                "sync": data.syncContacts, "sim": data.simCheckRequired]
                    }
                }
            observed["noticeDays"] = days.with { $0 }
            return observed
        case "begin":
            let name: String = try linkedAuthorizationField(action, "save")
            return try linkedAuthorizationSignal(beginSignUp(account: auth, data: linkedAuthorizationRequire(saved[name])), host: host)
        case "signUp":
            let forced = try (action["forced"] as? LinkedAuthorizationFields).map(linkedAuthorizationNotice)
            let sim = try (action["sim"] as? LinkedAuthorizationFields).map(linkedAuthorizationNotice)
            let days = Atomic<[Int32]>(value: [])
            var observed = try linkedAuthorizationSignal(signUpWithName(accountManager: manager, account: auth, firstName: linkedAuthorizationField(action, "first"),
                lastName: linkedAuthorizationField(action, "last"), avatarData: nil, avatarVideo: nil, videoStartTimestamp: nil,
                disableJoinNotifications: linkedAuthorizationField(action, "silent"), forcedPasswordSetupNotice: { value in
                    _ = days.modify { $0 + [value] }
                    return forced
                }, simCheckRequiredNotice: { sim }), host: host)
            observed["noticeDays"] = days.with { $0 }
            return observed
        case "resetAccount":
            return try linkedAuthorizationSignal(performAccountReset(account: auth), host: host)
        case "otherRecord":
            let order: Int32 = try linkedAuthorizationField(action, "sort")
            return try host.first(manager.transaction { transaction -> Int64 in
                let id = transaction.createRecord([.sortOrder(AccountSortOrderAttribute(order: order))])
                transaction.setCurrentId(id)
                return id.int64
            })
        case "records":
            return try host.first(manager.transaction { transaction -> LinkedAuthorizationFields in
                ["login": auth.id.int64, "current": linkedAuthorizationOptional(transaction.getCurrent()?.0.int64),
                 "auth": linkedAuthorizationOptional(transaction.getCurrentAuth()?.id.int64),
                 "records": transaction.getRecords().sorted { $0.id < $1.id }.map(linkedAuthorizationRecord)]
            })
        case "notices":
            let inputKeys: [LinkedAuthorizationFields] = try linkedAuthorizationField(action, "keys")
            let keys = try inputKeys.map(linkedAuthorizationKey)
            return try host.first(auth.postbox.transaction { transaction in
                keys.map { linkedAuthorizationOptional(transaction.getNoticeEntry(key: $0).map { Array($0.data) }) }
            })
        case "contacts":
            return try host.first(auth.postbox.transaction {
                linkedAuthorizationOptional($0.getPreferencesEntry(key: PreferencesKeys.contactsSettings)?.get(ContactsSettings.self)?.synchronizeContacts)
            })
        default: throw CocoaError(.featureUnsupported)
        }
    }
}

func observeLinkedAuthorization(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let mode: String = try linkedAuthorizationField(input, "mode")
    let replies: [String: [Any]] = try linkedAuthorizationField(input, "replies")
    let methods: [String] = try linkedAuthorizationField(input, "methods")
    let actions: [LinkedAuthorizationFields] = try linkedAuthorizationField(input, "actions")
    var result: LinkedAuthorizationFields = [:]
    try host.withAccount { account, engine in
        for (method, values) in replies { engine.enqueue(method, try values.map(linkedAuthorizationReply)) }
        switch mode {
        case "authorized": result["trace"] = try actions.map { try linkedAuthorizationAuthorized($0, account: account, host: host) }
        case "unauthorized": result["trace"] = try linkedAuthorizationUnauthorized(actions, account: account, host: host)
        default: throw CocoaError(.featureUnsupported)
        }
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { method in (method, engine.payloads(method).map { Array($0) }) })
    }
    return result
}
#endif
