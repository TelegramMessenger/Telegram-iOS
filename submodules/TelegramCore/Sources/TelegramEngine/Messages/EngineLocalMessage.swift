import Postbox
import SwiftSignalKit

public typealias EngineLocalMessageForwardInfo = StoreMessageForwardInfo

public struct EngineLocalMessage {
    let message: StoreMessage

    public init(peerId: EnginePeer.Id, threadId: Int64? = nil, id: EngineMessage.Id.Id? = nil, timestamp: Int32, authorId: EnginePeer.Id, flags: EngineMessage.Flags = [], groupingKey: Int64? = nil, tags: EngineMessage.Tags = [], globalTags: EngineMessage.GlobalTags = [], localTags: EngineMessage.LocalTags = [], forwardInfo: EngineLocalMessageForwardInfo? = nil, text: String = "", attributes: [EngineMessage.Attribute] = [], media: [EngineMedia] = []) {
        let storeId = id.map { StoreMessageId.Id(MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: $0)) } ?? .Partial(peerId, Namespaces.Message.Local)
        self.message = StoreMessage(id: storeId, customStableId: nil, globallyUniqueId: nil, groupingKey: groupingKey, threadId: threadId, timestamp: timestamp, flags: StoreMessageFlags(flags), tags: tags, globalTags: globalTags, localTags: localTags, forwardInfo: forwardInfo, authorId: authorId, text: text, attributes: attributes, media: media.map { $0._asMedia() })
    }
}

extension TelegramEngine.Messages {
    public func insertLocalMessages(_ messages: [EngineLocalMessage]) -> Signal<Never, NoError> {
        return self.insertLocalMessageBatches([messages])
    }

    public func insertLocalMessages(updatingPreference key: EngineRawValueBoxKey, _ update: @escaping (EnginePreferencesEntry?) -> (messages: [EngineLocalMessage], preference: EnginePreferencesEntry?)?) -> Signal<Never, NoError> {
        return self.account.postbox.transaction { transaction in
            guard let result = update(transaction.getPreferencesEntry(key: key)) else { return }
            if !result.messages.isEmpty {
                _ = transaction.addMessages(result.messages.map { $0.message }, location: .UpperHistoryBlock)
            }
            transaction.setPreferencesEntry(key: key, value: result.preference)
        } |> ignoreValues
    }

    public func debugInsertLocalMessages(batches: [[EngineLocalMessage]]) -> Signal<Never, NoError> {
        return self.insertLocalMessageBatches(batches)
    }

    private func insertLocalMessageBatches(_ batches: [[EngineLocalMessage]]) -> Signal<Never, NoError> {
        return self.account.postbox.transaction { transaction in
            for batch in batches {
                _ = transaction.addMessages(batch.map { $0.message }, location: .UpperHistoryBlock)
            }
        } |> ignoreValues
    }
}
