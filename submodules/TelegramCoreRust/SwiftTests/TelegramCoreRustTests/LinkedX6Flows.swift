#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func x6FlowsBytes(_ value: TypeConstructorDescription) -> Data {
    let buffer = Buffer()
    Api.serializeObject(value, buffer: buffer, boxed: true)
    return buffer.makeData()
}

func observeLinkedX6Flows(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    var out: [String: Any] = [:]
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("x6-\(UUID().uuidString)")
    let root = directory.appendingPathComponent("root").path
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    let login = ScriptedEngine()
    let sent = Api.auth.SentCode.sentCode(.init(flags: 0, type: .sentCodeTypeSms(.init(length: 4)), phoneCodeHash: "h", nextType: nil, timeout: nil))
    login.enqueue("auth.sendCode", [.value(x6FlowsBytes(sent))])
    login.enqueue("auth.signIn", [.value(x6FlowsBytes(Api.auth.Authorization.authorizationSignUpRequired(.init(flags: 0, termsOfService: nil))))])
    let parameters = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)
    out["outcome"] = flowsOutcome(test_loginAndDeleteAccount(rootPath: root, accountManager: manager, networkArguments: flowsArguments(login), encryptionParameters: parameters, phoneNumber: "+9996621234", phoneCode: "1234"), 30)
    out["requests"] = ["auth.sendCode", "auth.signIn", "account.deleteAccount"].map { login.payloads($0).count }
    host.drainManager(manager)
    return out
}
#endif
