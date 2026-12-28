#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func secretInCryptoParameters(_ mode: String) -> SecretChatEncryptionParameters {
    let key = SecretChatKey(fingerprint: 777, key: MemoryBuffer(data: Data((0 ... 255).map { UInt8($0) })), validity: .indefinite, useCount: 0)
    switch mode {
    case "v1": return SecretChatEncryptionParameters(key: key, mode: .v1)
    case "creator": return SecretChatEncryptionParameters(key: key, mode: .v2(role: .creator))
    default: return SecretChatEncryptionParameters(key: key, mode: .v2(role: .participant))
    }
}

private func secretInCryptoDecrypt(_ mode: String, _ data: Data) -> Any {
    secretInNull(withDecryptedMessageContents(parameters: secretInCryptoParameters(mode), data: MemoryBuffer(data: data)).map { secretInHex($0.makeData()) })
}

func observeLinkedSecretInCrypto(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    try secretInWithPostbox(host) { postbox in
        try secretInSetup(input, postbox: postbox, host: host)
        for step in input["steps"] as! [[String: Any]] {
            switch step["do"] as! String {
            case "decrypt":
                results.append(secretInCryptoDecrypt(step["mode"] as! String, secretInBytes(step["data"] as! String)))
            case "encrypt":
                let mode = step["mode"] as! String
                let encrypted = encryptedMessageContents(parameters: secretInCryptoParameters(mode), data: MemoryBuffer(data: secretInBytes(step["data"] as! String)))
                var row: [String: Any] = ["prefix": secretInHex(encrypted.prefix(8)), "padding": encrypted.count - 24]
                if step["literal"] as? Bool == true {
                    row["data"] = secretInHex(encrypted)
                }
                for reader in ["v1", "creator", "participant"] {
                    row[reader] = secretInCryptoDecrypt(reader, encrypted)
                }
                results.append(row)
            case "addEncrypted":
                _ = try host.first(postbox.transaction { transaction in
                    for row in step["ops"] as! [[String: Any]] {
                        let file = (row["file"] as? [NSNumber]).map { SecretChatFileReference(id: $0[0].int64Value, accessHash: $0[1].int64Value, size: $0[2].int64Value, datacenterId: $0[3].int32Value, keyFingerprint: $0[4].int32Value) }
                        let operation = SecretChatIncomingEncryptedOperation(peerId: secretInPeer, globallyUniqueId: (row["guid"] as! NSNumber).int64Value, timestamp: (row["date"] as! NSNumber).int32Value, type: SecretChatIncomingEncryptedOperationType((row["type"] as! NSNumber).int32Value), keyFingerprint: (row["fp"] as! NSNumber).int64Value, contents: MemoryBuffer(data: secretInBytes(row["body"] as! String)), mediaFileReference: file)
                        transaction.operationLogAddEntry(peerId: secretInPeer, tag: OperationLogTags.SecretIncomingEncrypted, tagLocalIndex: .automatic, tagMergedIndex: .none, contents: operation)
                    }
                })
            case "processEncrypted":
                results.append(try host.first(postbox.transaction { transaction in
                    processSecretChatIncomingEncryptedOperations(transaction: transaction, peerId: secretInPeer)
                }))
            case "fromApi":
                let message = Api.parse(Buffer(data: secretInBytes(step["bytes"] as! String))) as! Api.EncryptedMessage
                let operation = SecretChatIncomingEncryptedOperation(message: message)
                let file: Any = operation.mediaFileReference.map { [$0.id, $0.accessHash, $0.size, $0.datacenterId, $0.keyFingerprint] as [Any] } ?? NSNull()
                results.append([operation.peerId.namespace._internalGetInt32Value(), operation.peerId.id._internalGetInt64Value(), operation.globallyUniqueId, operation.timestamp, operation.type.value, operation.keyFingerprint, secretInHex(operation.contents.makeData()), file] as [Any])
            default:
                if let result = try secretInStep(step, postbox: postbox, host: host, provider: SecretInProvider()) {
                    results.append(result)
                }
            }
        }
    }
    return results
}
#endif
