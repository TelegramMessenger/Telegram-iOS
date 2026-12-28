#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private struct X2Refused: Error {
}

private struct X2Attribute: AccountRecordAttribute {
    init() {
    }

    init(from decoder: Decoder) throws {
    }

    func encode(to encoder: Encoder) throws {
        throw X2Refused()
    }

    func isEqual(to: AccountRecordAttribute) -> Bool {
        false
    }
}

private struct X2Types: AccountManagerTypes {
    typealias Attribute = X2Attribute
}

private final class X2Provider: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext {
        fatalError()
    }

    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? {
        nil
    }

    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? {
        nil
    }

    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey {
        fatalError()
    }

    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data {
        data
    }
}

private func x2Manager<Types: AccountManagerTypes>(_ types: Types.Type, _ path: String, removeDatabaseOnError: Bool) -> AccountManager<Types> {
    let manager = AccountManager<Types>(basePath: path, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: removeDatabaseOnError, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    AccountManager<Types>.sharedQueue.sync {}
    return manager
}

private func x2Garbage(_ path: String) throws {
    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(repeating: 0x5a, count: 8192).write(to: URL(fileURLWithPath: path))
}

private func x2Rekey(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: Any = NSNull()
    try host.withAccount { account, _ in
        let peerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(77))
        let negotiation = SecretChatLayerNegotiationState(activeLayer: .layer73, locallyRequestedLayer: nil, remotelyRequestedLayer: nil)
        let data: SecretChatRekeySessionData
        switch input["session"] as! String {
        case "accepted": data = .accepted(key: MemoryBuffer(data: Data(count: 256)), keyFingerprint: 11)
        default: data = .requesting
        }
        let rekey = SecretChatRekeySessionState(id: 7, data: data)
        let state = SecretChatState(role: .creator, embeddedState: .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: negotiation, rekeyState: rekey, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: nil)), keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: nil)
        let session = (input["id"] as! NSNumber).int64Value
        let action: SecretChatRekeyServiceAction
        if input["action"] as! String == "accept" {
            action = .pfsAcceptKey(rekeySessionId: session, gB: MemoryBuffer(data: Data([2])), keyFingerprint: 12)
        } else {
            action = .pfsCommitKey(rekeySessionId: session, keyFingerprint: 12)
        }
        result = try host.first(account.postbox.transaction { transaction -> String in
            String(describing: secretChatAdvanceRekeySessionIfNeeded(encryptionProvider: X2Provider(), transaction: transaction, peerId: peerId, state: state, action: action))
        })
    }
    return result
}

func observeLinkedX2StoresTraps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    let item = input["item"] as! String
    if item == "rekey" {
        return try x2Rekey(input, host: host)
    }
    if item == "dhConfig" {
        var result: Any = NSNull()
        try host.withAccount { account, engine in
            engine.enqueue("messages.getDhConfig", [.value(wireWords(0xc0e24635, 0))])
            result = String(describing: try host.first(validatedEncryptionConfig(postbox: account.postbox, network: account.network)))
        }
        return result
    }
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("x2-\(UUID().uuidString)").path
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    switch item {
    case "guardDatabase":
        try x2Garbage(root + "/guard_db/db_sqlite")
        _ = x2Manager(TelegramAccountManagerTypes.self, root, removeDatabaseOnError: false)
    case "database":
        try x2Garbage(root + "/db/db_sqlite")
        _ = x2Manager(TelegramAccountManagerTypes.self, root, removeDatabaseOnError: false)
    case "stateCorrupt":
        try Data("x2".utf8).write(to: URL(fileURLWithPath: root + "/atomic-state"))
        _ = x2Manager(TelegramAccountManagerTypes.self, root, removeDatabaseOnError: true)
    case "stateMissing":
        _ = x2Manager(TelegramAccountManagerTypes.self, root, removeDatabaseOnError: false)
    case "stateUnencodable":
        let manager = x2Manager(X2Types.self, root, removeDatabaseOnError: true)
        _ = try host.first(manager.transaction { modifier in
            modifier.createRecord([X2Attribute()]).int64
        })
    default:
        throw CocoaError(.featureUnsupported)
    }
    return NSNull()
}
#endif
