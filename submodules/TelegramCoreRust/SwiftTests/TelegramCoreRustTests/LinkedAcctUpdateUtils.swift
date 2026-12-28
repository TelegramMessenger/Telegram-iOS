#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func utilsPeer(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func utilsMessageId(_ id: MessageId) -> [Int64] {
    utilsPeer(id.peerId) + [Int64(id.namespace), Int64(id.id)]
}

private func utilsOptional<T>(_ value: T?, _ transform: (T) -> Any) -> Any {
    value.map(transform) ?? NSNull()
}

private func utilsResources(_ values: [(MediaResource, Data)]?) -> Any {
    utilsOptional(values) { values in
        values.map { resource, data -> [String: Any] in
            var fields: [String: Any] = ["id": resource.id.stringRepresentation, "data": Array(data)]
            if let photo = resource as? CloudPhotoSizeMediaResource {
                fields["photo"] = [Int64(photo.datacenterId), photo.photoId, photo.accessHash] as [Int64]
                fields["spec"] = photo.sizeSpec
                fields["reference"] = Array(photo.fileReference ?? Data())
            }
            if let document = resource as? CloudDocumentSizeMediaResource {
                fields["document"] = [Int64(document.datacenterId), document.documentId, document.accessHash] as [Int64]
                fields["spec"] = document.sizeSpec
                fields["reference"] = Array(document.fileReference ?? Data())
            }
            return fields
        }
    }
}

private func utilsStories(_ values: [StoryId: Api.StoryItem]?) -> Any {
    utilsOptional(values) { values in
        values.map { id, item -> [Any] in
            let story: Int32
            switch item {
            case let .storyItem(data): story = data.id
            case let .storyItemDeleted(data): story = data.id
            case let .storyItemSkipped(data): story = data.id
            }
            return [utilsPeer(id.peerId), id.id, story]
        }
    }
}

private func utilsAssociated(_ value: (replyIds: ReferencedReplyMessageIds, generalIds: [MessageId])?) -> Any {
    utilsOptional(value) { value in
        [
            "replies": value.replyIds.targetIdsBySourceId.map { [utilsMessageId($0.key), utilsMessageId($0.value)] },
            "general": value.generalIds.map(utilsMessageId),
        ] as [String: Any]
    }
}

private func utilsMessage(_ message: Api.Message) -> [String: Any] {
    [
        "raw": message.rawId,
        "id": utilsOptional(message.id(), utilsMessageId),
        "local": utilsOptional(message.id(namespace: Namespaces.Message.Local), utilsMessageId),
        "peer": utilsOptional(message.peerId, utilsPeer),
        "date": utilsOptional(message.timestamp) { $0 },
        "resources": utilsResources(message.preCachedResources),
        "stories": utilsStories(message.preCachedStories),
    ]
}

private func utilsUpdate(_ update: Api.Update) -> [String: Any] {
    [
        "raw": utilsOptional(update.rawMessageId) { $0 },
        "sent": utilsOptional(update.updatedRawMessageId) { [$0.0, Int64($0.1)] as [Int64] },
        "id": utilsOptional(update.messageId, utilsMessageId),
        "message": utilsOptional(update.message) { $0.rawId },
        "peers": update.peerIds.map(utilsPeer),
        "associated": utilsAssociated(update.associatedMessageIds),
        "pts": utilsOptional(update.channelPts) { $0 },
    ]
}

private func utilsUpdates(_ updates: Api.Updates) -> [String: Any] {
    [
        "all": updates.allUpdates.map(utilsUpdate),
        "raw": updates.rawMessageIds,
        "ids": updates.messageIds.map(utilsMessageId),
        "sent": updates.updatedRawMessageIds.sorted { $0.key < $1.key }.map { [$0.key, Int64($0.value)] },
        "users": updates.users.map { utilsPeer($0.peerId) },
        "chats": updates.chats.map { utilsPeer($0.peerId) },
        "messages": updates.messages.map { $0.rawId },
        "pts": utilsOptional(updates.channelPts) { $0 },
    ]
}

private func utilsObserve(_ kind: String, _ object: Any, _ fields: [String: Any]) throws -> Any {
    switch kind {
    case "message":
        return utilsMessage(object as! Api.Message)
    case "ephemeral":
        let message = object as! Api.EphemeralMessage
        return [
            "peer": utilsOptional(message.peerId, utilsPeer),
            "id": utilsOptional(message.id, utilsMessageId),
            "resources": utilsResources(message.preCachedResources),
            "stories": utilsStories(message.preCachedStories),
        ] as [String: Any]
    case "media":
        let media = object as! Api.MessageMedia
        return ["resources": utilsResources(media.preCachedResources), "stories": utilsStories(media.preCachedStories)]
    case "update":
        return utilsUpdate(object as! Api.Update)
    case "updates":
        return utilsUpdates(object as! Api.Updates)
    case "chat":
        return utilsPeer((object as! Api.Chat).peerId)
    case "user":
        return utilsPeer((object as! Api.User).peerId)
    case "peer":
        return utilsPeer((object as! Api.Peer).peerId)
    case "dialog":
        return utilsOptional((object as! Api.Dialog).peerId, utilsPeer)
    case "dialogPeer":
        return utilsOptional((object as! Api.DialogPeer).peerId, utilsPeer)
    case "encryptedChat":
        return utilsPeer((object as! Api.EncryptedChat).peerId)
    case "encryptedMessage":
        return utilsPeer((object as! Api.EncryptedMessage).peerId)
    case "inputMedia":
        let stickers = (fields["stickers"] as? [Int64]).map { ids in
            ids.map { Api.InputDocument.inputDocument(.init(id: $0, accessHash: $0 + 1, fileReference: TelegramApi.Buffer(data: Data([7])))) }
        }
        let buffer = TelegramApi.Buffer()
        (object as! Api.InputMedia).withUpdatedStickers(stickers).serialize(buffer, true)
        return Array(buffer.makeData())
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedAcctUpdateUtils(_ input: [String: Any]) throws -> Any {
    let cases = input["cases"] as! [[String: Any]]
    return try cases.map { fields -> Any in
        let bytes = (fields["bytes"] as! [NSNumber]).map(\.uint8Value)
        guard let object = Api.parse(TelegramApi.Buffer(data: Data(bytes))) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try utilsObserve(fields["kind"] as! String, object, fields)
    }
}
#endif
