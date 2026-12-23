import Foundation
import TelegramCore

/// The reply count `message` shows beside its time from its `attribute`, 0 for none: only a group's messages show
/// one, and never a non-regular one (scheduled, quick reply, ...), which has no replies whatever reply info it carries
/// (Scheduled Messages showed a group's first scheduled message with "229K").
public func chatMessageDateReplyCount(message: EngineRawMessage, attribute: ReplyThreadMessageAttribute) -> Int {
    if Namespaces.Message.allNonRegular.contains(message.id.namespace) {
        return 0
    }
    guard let channel = message.peers[message.id.peerId] as? TelegramChannel, case .group = channel.info else {
        return 0
    }
    return Int(attribute.count)
}
