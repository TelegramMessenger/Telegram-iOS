import Foundation

final class MutableMessageView {
    let messageId: MessageId
    var stableId: UInt32?
    var message: Message?
    
    init(messageId: MessageId, message: Message?) {
        self.messageId = messageId
        self.message = message
        self.stableId = message?.stableId
    }
    
    func replay(postbox: PostboxImpl, operations: [MessageHistoryOperation], updatedMedia: [MediaId: Media?]) -> Bool {
        var updated = false
        var reloadMessage = false
        for operation in operations {
            switch operation {
                case let .Remove(indices):
                    if let message = self.message {
                        let messageIndex = message.index
                        for (index, _, _) in indices {
                            if index == messageIndex {
                                self.message = nil
                                updated = true
                                reloadMessage = false
                                break
                            }
                        }
                    }
                case let .InsertMessage(message):
                    if message.id == self.messageId || message.stableId == self.stableId {
                        self.message = postbox.renderIntermediateMessage(message)
                        self.stableId = message.stableId
                        updated = true
                        reloadMessage = false
                    }
                case let .UpdateEmbeddedMedia(index, _), let .UpdateTimestamp(index, _):
                    // Several timestamp moves can refer to different indices of the same message.
                    if let message = self.message, message.id == index.id {
                        reloadMessage = true
                    }
                default:
                    break
            }
        }
        // Follow the current id after confirmation. A removal after a timestamp
        // move can have a newer index than the one the view still holds.
        if let current = self.message, reloadMessage || current.referencesAnyMedia(in: updatedMedia) {
            self.message = postbox.getMessage(current.id)
            updated = true
        }
        return updated
    }
}

public final class MessageView {
    public let messageId: MessageId
    public let message: Message?
    
    init(_ view: MutableMessageView) {
        self.messageId = view.messageId
        self.message = view.message
    }
}
