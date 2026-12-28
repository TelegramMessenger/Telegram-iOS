#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private final class X6LoginForeignState: AccountState, CustomStringConvertible {
    init() {}
    init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) {}
    func equalsTo(_ other: AccountState) -> Bool { false }
    var description: String { "x6" }
}

private func x6LoginBytes(_ value: TypeConstructorDescription) -> Data {
    let buffer = Buffer()
    Api.serializeObject(value, buffer: buffer, boxed: true)
    return buffer.makeData()
}

private func x6LoginSpin(_ finished: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 30)
    while !finished() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    }
}

private func x6LoginValue<T>(_ signal: Signal<T, NoError>) -> T? {
    let result = Atomic<T?>(value: nil)
    let subscription = (signal |> take(1)).start(next: { value in
        _ = result.swap(value)
    })
    x6LoginSpin { result.with { $0 != nil } }
    subscription.dispose()
    return result.with { $0 }
}

private let x6LoginAuxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })

private func x6LoginParameters(_ force: Bool = false, key: UInt8 = 0, previous: ValueBoxEncryptionParameters.Previous? = nil) -> ValueBoxEncryptionParameters {
    ValueBoxEncryptionParameters(forceEncryptionIfNoSet: force, key: .init(data: Data(repeating: key, count: 32))!, salt: .init(data: Data(count: 16))!, previous: previous)
}

private func x6LoginSeed(_ accountPath: String, _ state: AccountState, encrypted: Bool = false) throws {
    let opened: Signal<Postbox, NoError> = openPostbox(basePath: accountPath + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: x6LoginParameters(encrypted), timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: encrypted)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    }
    var postbox: Postbox? = try XCTUnwrap(x6LoginValue(opened))
    _ = x6LoginValue(postbox!.transaction { transaction -> Bool in
        transaction.setState(state)
        return true
    })
    postbox = nil
    Postbox.sharedQueue.sync {}
}

func observeLinkedX6LoginTraps(_ input: [String: Any]) throws -> Any {
    let item = try XCTUnwrap(input["case"] as? String)
    _ = contractLogger
    initializeAccountManagement()
    declareEncodable(X6LoginForeignState.self, f: { X6LoginForeignState(decoder: $0) })
    let temporary = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["TMPDIR"]), isDirectory: true)
    let directory = temporary.appendingPathComponent("x6-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let root = directory.appendingPathComponent("root").path
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    let engine = ScriptedEngine()
    let arguments = flowsArguments(engine)
    let id = AccountRecordId(rawValue: 77)
    switch item {
    case "stored_state":
        try x6LoginSeed("\(root)/\(accountRecordIdPathName(id))", X6LoginForeignState())
        let subscription = accountWithId(accountManager: manager, networkArguments: arguments, id: id, encryptionParameters: x6LoginParameters(), supplementary: false, isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true, backupData: nil, auxiliaryMethods: x6LoginAuxiliary).start()
        x6LoginSpin { false }
        subscription.dispose()
    case "standalone_state":
        try x6LoginSeed("\(root)/\(accountRecordIdPathName(id))", X6LoginForeignState())
        let subscription = standaloneStateManager(accountManager: manager, networkArguments: arguments, id: id, encryptionParameters: x6LoginParameters(), rootPath: root, auxiliaryMethods: x6LoginAuxiliary).start()
        x6LoginSpin { false }
        subscription.dispose()
    default:
        let template = directory.appendingPathComponent("template").path
        let release = DispatchSemaphore(value: 0)
        var parameters = x6LoginParameters()
        let prepared = item == "authorized" || item == "upgrading"
        if prepared {
            try x6LoginSeed(template, AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 1, peerId: PeerId(1000), state: nil, invalidatedChannels: []), encrypted: item == "upgrading")
            Postbox.sharedQueue.async { release.wait() }
        }
        if item == "upgrading" {
            let zero = x6LoginParameters()
            parameters = x6LoginParameters(true, key: 1, previous: .init(key: zero.key, salt: zero.salt))
        }
        let sms = Api.auth.SentCode.sentCode(.init(flags: 0, type: .sentCodeTypeSms(.init(length: 5)), phoneCodeHash: "h", nextType: nil, timeout: nil))
        switch item {
        case "logged_in":
            let user = Api.User.user(.init(flags: 0, flags2: 0, id: 1000, accessHash: 1, firstName: "x6", lastName: nil, username: nil, phone: nil, photo: nil, status: nil, botInfoVersion: nil, restrictionReason: nil, botInlinePlaceholder: nil, langCode: nil, emojiStatus: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, botActiveUsers: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedCommunityId: nil))
            let authorization = Api.auth.Authorization.authorization(.init(flags: 0, otherwiseReloginDays: nil, tmpSessions: nil, futureAuthToken: nil, user: user))
            engine.enqueue("auth.sendCode", [.value(x6LoginBytes(Api.auth.SentCode.sentCodeSuccess(.init(authorization: authorization))))])
        case "code_length":
            engine.enqueue("auth.sendCode", [.value(x6LoginBytes(sms))])
        case "code_type":
            let flash = Api.auth.SentCode.sentCode(.init(flags: 0, type: .sentCodeTypeFlashCall(.init(pattern: "x6")), phoneCodeHash: "h", nextType: nil, timeout: nil))
            engine.enqueue("auth.sendCode", [.value(x6LoginBytes(flash))])
        case "password":
            engine.enqueue("auth.sendCode", [.rpcError(401, "SESSION_PASSWORD_NEEDED")])
            let password = Api.account.Password.password(.init(flags: 0, currentAlgo: nil, srpB: nil, srpId: nil, hint: "x6", emailUnconfirmedPattern: nil, newAlgo: .passwordKdfAlgoUnknown, newSecureAlgo: .securePasswordKdfAlgoUnknown, secureRandom: Buffer(data: Data([2])), pendingResetDate: nil, loginEmailPattern: nil))
            engine.enqueue("account.getPassword", [.value(x6LoginBytes(password))])
        default:
            break
        }
        let subscription = test_loginAndDeleteAccount(rootPath: root, accountManager: manager, networkArguments: arguments, encryptionParameters: parameters, phoneNumber: "+9996621234", phoneCode: "1234").start()
        if prepared {
            let current = try XCTUnwrap(x6LoginValue(manager.transaction { transaction in transaction.getCurrentAuth()?.id }) ?? nil)
            let target = "\(root)/\(accountRecordIdPathName(current))"
            try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)
            try FileManager.default.copyItem(atPath: template + "/postbox", toPath: target + "/postbox")
            release.signal()
        }
        x6LoginSpin { false }
        subscription.dispose()
    }
    return "no trap: \(item)"
}
#endif
