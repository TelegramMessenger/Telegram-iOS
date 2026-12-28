#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func secretKeysData(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func secretKeysHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func secretKeysRows(_ state: SecretChatState, transaction: Transaction) -> [String: Any] {
    let keys = state.keychain.keys.map { key -> [Any] in
        let validity: Any
        switch key.validity {
        case .indefinite: validity = "indefinite"
        case let .sequenceBasedIndexRange(fromCanonicalIndex): validity = fromCanonicalIndex
        }
        return [key.fingerprint, secretKeysHex(key.key.makeData()), validity, key.useCount]
    }
    var operations: [String] = []
    transaction.operationLogEnumerateEntries(peerId: secretInPeer, tag: OperationLogTags.SecretOutgoing) { entry in
        if let operation = entry.contents as? SecretChatOutgoingOperation {
            operations.append(Mirror(reflecting: operation.contents).children.first?.label ?? "")
        }
        return true
    }
    var row: [String: Any] = ["keys": keys, "operations": operations]
    if case let .sequenceBasedLayer(sequence) = state.embeddedState {
        row["rekeying"] = sequence.rekeyState != nil
    }
    if let digest = state.keyFingerprint {
        row["sha1"] = secretKeysHex(digest.sha1.data())
        row["sha256"] = secretKeysHex(digest.sha256.data())
    }
    return row
}

func observeLinkedZ8dSecretKeys(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, _ in
        let p = secretKeysData(input["p"])
        let remote = secretKeysData(input["gb"])
        let exponent = secretKeysData(input["a"])
        let fingerprint = (input["fingerprint"] as! NSNumber).int64Value
        let handshake = input["path"] as! String == "handshake"
        let user = host.fixtureUser(4000)
        let embedded: SecretChatEmbeddedState
        if handshake {
            embedded = .handshake(.requested(g: 3, p: MemoryBuffer(data: p), a: MemoryBuffer(data: exponent)))
        } else {
            let negotiation = SecretChatLayerNegotiationState(activeLayer: .layer73, locallyRequestedLayer: nil, remotelyRequestedLayer: nil)
            let config = SecretChatEncryptionConfig(g: 3, p: MemoryBuffer(data: p), version: 1)
            let rekey = SecretChatRekeySessionState(id: 7, data: .requested(a: MemoryBuffer(data: exponent), config: config))
            embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: negotiation, rekeyState: rekey, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: nil))
        }
        let state = SecretChatState(role: .creator, embeddedState: embedded, keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: nil)
        result = try host.first(account.postbox.transaction { transaction -> [String: Any] in
            updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
            let peer = TelegramSecretChat(id: secretInPeer, creationDate: 1700, regularPeerId: user.id, accessHash: 99, role: state.role, embeddedState: state.embeddedState.peerState, messageAutoremoveTimeout: nil)
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
            transaction.setPeerChatState(secretInPeer, state: state)
            if handshake {
                let chat = Api.EncryptedChat.encryptedChat(.init(id: 77, accessHash: 99, date: 1700, adminId: 1000, participantId: 4000, gAOrB: Buffer(data: remote), keyFingerprint: fingerprint))
                updateSecretChat(encryptionProvider: SecretInProvider(), accountPeerId: account.peerId, transaction: transaction, mediaBox: account.postbox.mediaBox, chat: chat, requestData: nil)
            } else {
                let updated = secretChatAdvanceRekeySessionIfNeeded(encryptionProvider: SecretInProvider(), transaction: transaction, peerId: secretInPeer, state: state, action: .pfsAcceptKey(rekeySessionId: 7, gB: MemoryBuffer(data: remote), keyFingerprint: fingerprint))
                transaction.setPeerChatState(secretInPeer, state: updated)
            }
            return secretKeysRows(transaction.getPeerChatState(secretInPeer) as! SecretChatState, transaction: transaction)
        })
    }
    return result
}
#endif
