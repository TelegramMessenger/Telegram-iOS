#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

func observeLinkedMsgTags(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let parsed = (input["bytes"] as? [UInt8]).flatMap { Api.parse(Buffer(data: Data($0))) }
    if input["op"] as! String == "tags" {
        let message = StoreMessage(apiMessage: parsed as! Api.Message, accountPeerId: PeerId(1000), peerIsForum: false)!
        return [message.tags.rawValue, message.globalTags.rawValue]
    }
    let peer = (parsed as? Api.Chat).flatMap { parseTelegramGroupOrChannel(chat: $0) }
    let messagePeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(30))
    let area = MediaArea.channelMessage(coordinates: MediaArea.Coordinates(x: 1.0, y: 2.0, width: 3.0, height: 4.0, rotation: 5.0, cornerRadius: nil), messageId: MessageId(peerId: messagePeerId, namespace: Namespaces.Message.Cloud, id: 9))
    var observed: [String] = []
    try host.withAccount { account, _ in
        observed = try host.first(account.postbox.transaction { transaction -> [String] in
            if let peer {
                updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
            }
            return apiMediaAreasFromMediaAreas([area], transaction: (input["transaction"] as! Bool) ? transaction : nil).map { item in
                let buffer = Buffer()
                Api.serializeObject(item, buffer: buffer, boxed: true)
                return buffer.makeData().map { String(format: "%02x", $0) }.joined()
            }
        })
    }
    return observed
}
#endif
