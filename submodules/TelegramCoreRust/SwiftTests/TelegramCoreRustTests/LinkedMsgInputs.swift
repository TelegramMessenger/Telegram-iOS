#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func msgInputsWire(_ value: TypeConstructorDescription?) -> Any {
    guard let value else { return NSNull() }
    let buffer = Buffer()
    Api.serializeObject(value, buffer: buffer, boxed: true)
    return buffer.makeData().map { String(format: "%02x", $0) }.joined()
}

private func msgInputsPeer(_ value: Any?) -> Peer {
    let spec = value as! [String: Any]
    if let bytes = spec["user"] as? [UInt8] {
        return TelegramUser(user: Api.parse(Buffer(data: Data(bytes))) as! Api.User)
    }
    if let bytes = spec["chat"] as? [UInt8] {
        return parseTelegramGroupOrChannel(chat: Api.parse(Buffer(data: Data(bytes))) as! Api.Chat)!
    }
    let id = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(Int64(spec["secret"] as! Int)))
    return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(2), accessHash: Int64(spec["hash"] as! Int), role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
}

private func msgInputsReference(_ peer: Peer) -> Any {
    guard let reference = PeerReference(EnginePeer(peer)) else { return NSNull() }
    return [msgStorePeer(reference.id), msgInputsWire(reference.inputPeer), msgInputsWire(reference.inputUser), msgInputsWire(reference.inputChannel)] as [Any]
}

func observeLinkedMsgInputs(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    if let community = input["community"] as? Int {
        return msgStorePeer(peerIdFromApiCommunityId(Int64(community)))
    }
    let peer = msgInputsPeer(input["peer"])
    let source = input["source"].map(msgInputsPeer)
    let message = source.flatMap { source in
        (input["message"] as? Int).map { MessageId(peerId: source.id, namespace: Namespaces.Message.Cloud, id: Int32($0)) }
    }
    let account = (input["account"] as? Int).map { PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(Int64($0))) } ?? PeerId(1000)
    var observed: [String: Any] = [:]
    try host.withAccount { postboxAccount, _ in
        observed = try host.first(postboxAccount.postbox.transaction { transaction -> [String: Any] in
            if let source, input["missing"] == nil {
                updatePeersCustom(transaction: transaction, peers: [source], update: { _, updated in updated })
            }
            if let message {
                return [
                    "peer": msgInputsWire(apiInputPeer(peer, sourceMessageId: message, transaction: transaction)),
                    "channel": msgInputsWire(apiInputChannel(peer, sourceMessageId: message, transaction: transaction)),
                    "user": msgInputsWire(apiInputUser(peer, sourceMessageId: message, transaction: transaction))
                ]
            }
            return [
                "forced": msgInputsWire(forceApiInputPeer(peer)),
                "peer": msgInputsWire(apiInputPeer(peer)),
                "selfOr": msgInputsWire(apiInputPeerOrSelf(peer, accountPeerId: account)),
                "channel": msgInputsWire(apiInputChannel(peer)),
                "user": msgInputsWire(apiInputUser(peer)),
                "dialog": msgInputsWire(apiInputDialogPeer(peer)),
                "secret": msgInputsWire(apiInputSecretChat(peer)),
                "bare": [
                    msgInputsWire(apiInputPeer(peer, sourceMessageId: nil, transaction: transaction)),
                    msgInputsWire(apiInputChannel(peer, sourceMessageId: nil, transaction: transaction)),
                    msgInputsWire(apiInputUser(peer, sourceMessageId: nil, transaction: transaction))
                ],
                "reference": msgInputsReference(peer)
            ]
        })
    }
    return observed
}
#endif
