#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func secretInRekeyUpdate(_ postbox: Postbox, host: OfflineAccountCase, _ update: @escaping (Transaction, SecretChatState) -> SecretChatState) throws {
    _ = try host.first(postbox.transaction { transaction in
        let state = transaction.getPeerChatState(secretInPeer) as! SecretChatState
        transaction.setPeerChatState(secretInPeer, state: update(transaction, state))
    })
}

func observeLinkedSecretInRekey(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    try secretInWithPostbox(host) { postbox in
        try secretInSetup(input, postbox: postbox, host: host)
        for step in input["steps"] as! [[String: Any]] {
            switch step["do"] as! String {
            case "resolve":
                let resolution = secretChatConcurrentRekeyResolution(ownExchangeId: (step["own"] as! NSNumber).int64Value, receivedExchangeId: (step["received"] as! NSNumber).int64Value)
                results.append(String(describing: resolution))
            case "initiate":
                try secretInRekeyUpdate(postbox, host: host) { transaction, state in
                    secretChatInitiateRekeySessionIfNeeded(transaction: transaction, peerId: secretInPeer, state: state)
                }
            case "outgoing":
                try secretInRekeyUpdate(postbox, host: host) { transaction, state in
                    addSecretChatOutgoingOperation(transaction: transaction, peerId: secretInPeer, operation: .noop(layer: .layer144, actionGloballyUniqueId: 0), state: state)
                }
            case "abort":
                let session = (step["session"] as! NSNumber).int64Value
                try secretInRekeyUpdate(postbox, host: host) { transaction, state in
                    secretChatAdvanceRekeySessionIfNeeded(encryptionProvider: SecretInProvider(), transaction: transaction, peerId: secretInPeer, state: state, action: .pfsAbortSession(rekeySessionId: session))
                }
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
