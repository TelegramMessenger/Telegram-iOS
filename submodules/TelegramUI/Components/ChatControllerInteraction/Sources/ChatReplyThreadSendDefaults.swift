import Foundation
import TelegramCore
import AccountContext

// What a message sent in a reply thread falls back to when it names no thread of its own (`threadId`) or no reply.
public struct ChatReplyThreadSendDefaults: Equatable {
    public var threadId: Int64?
    public var replyToMessageId: EngineMessage.Id?

    public init(threadId: Int64?, replyToMessageId: EngineMessage.Id?) {
        self.threadId = threadId
        self.replyToMessageId = replyToMessageId
    }
}

//
// A forum topic or a comment thread is a root message: a message replies to it unless it replies to something else,
// which places it in the thread. A Saved Messages sub-chat and a channel's Direct Messages sub-chat (a monoforum's) are
// keyed by a peer id instead, so a message names the thread and replies to nothing: `effectiveMessageId` would clamp
// the peer id into a message id that is no message. In a monoforum a message without the thread reaches the channel
// with no sub-chat peer, which is how media sent without a reply failed in a sub-chat (#264): the text panel passes
// the location's thread itself, the media picker does not. `isMonoforum` is the chat's peer, since not every location
// that opens a monoforum sub-chat sets `isMonoforumPost`.
public func chatReplyThreadSendDefaults(replyThreadMessage: ChatReplyThreadMessage, isMonoforum: Bool, accountPeerId: EnginePeer.Id) -> ChatReplyThreadSendDefaults {
    if isMonoforum || replyThreadMessage.isMonoforumPost {
        return ChatReplyThreadSendDefaults(threadId: replyThreadMessage.threadId, replyToMessageId: nil)
    }
    return ChatReplyThreadSendDefaults(
        threadId: replyThreadMessage.peerId == accountPeerId ? replyThreadMessage.threadId : nil,
        replyToMessageId: replyThreadMessage.effectiveMessageId
    )
}
