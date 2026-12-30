import Foundation

final class MutableMessageGroupView: MutablePostboxView {
    fileprivate let id: MessageId
    fileprivate var messages: [Message] = []
    
    init(postbox: PostboxImpl, id: MessageId) {
        self.id = id
        self.messages = postbox.getMessageGroup(at: id) ?? []
    }
    
    static func needsUpdate(id: MessageId, messages: [Message], transaction: PostboxTransaction) -> Bool {
        if let operations = transaction.currentOperationsByPeerId[id.peerId] {
            let groupingKey = messages.first?.groupingKey
            func contains(_ messageId: MessageId) -> Bool {
                return messageId == id || messages.contains(where: { $0.id == messageId })
            }

            for operation in operations {
                switch operation {
                case let .InsertMessage(message):
                    if message.id == id || (groupingKey != nil && message.groupingKey == groupingKey) {
                        return true
                    }
                case let .Remove(indices):
                    if indices.contains(where: { contains($0.0.id) }) {
                        return true
                    }
                case let .UpdateEmbeddedMedia(index, _), let .UpdateTimestamp(index, _):
                    if contains(index.id) {
                        return true
                    }
                case let .UpdateGroupInfos(infos):
                    if infos[id] != nil || messages.contains(where: { infos[$0.id] != nil }) {
                        return true
                    }
                    // A join only rewrites the other half, which now shares our group identity.
                    if let groupInfo = messages.first?.groupInfo, infos.values.contains(groupInfo) {
                        return true
                    }
                case .UpdateReadState:
                    break
                }
            }
        }
        // Updating a shared media record does not produce a history operation.
        return !transaction.updatedMedia.isEmpty && messages.contains(where: { $0.referencesAnyMedia(in: transaction.updatedMedia) })
    }

    func replay(postbox: PostboxImpl, transaction: PostboxTransaction) -> Bool {
        if MutableMessageGroupView.needsUpdate(id: self.id, messages: self.messages, transaction: transaction) {
            self.messages = postbox.getMessageGroup(at: self.id) ?? []
            return true
        } else {
            return false
        }
    }

    func refreshDueToExternalTransaction(postbox: PostboxImpl) -> Bool {
        return false
    }
    
    func immutableView() -> PostboxView {
        return MessageGroupView(self)
    }
}

public final class MessageGroupView: PostboxView {
    public let messages: [Message]
    
    init(_ view: MutableMessageGroupView) {
        self.messages = view.messages
    }
}
