#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias ReactionFields = [String: Any]

private let reactionFileKeys = ["static", "appear", "select", "activate", "effect", "around", "center"]

private func reactionData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func reactionID(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func reactionResource(_ id: Int64) -> CloudDocumentMediaResource {
    CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2, size: 1, fileReference: Data(), fileName: nil)
}

private func reactionFile(_ id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: reactionResource(id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 1, attributes: [], alternativeRepresentations: [])
}

private func reactionValue(_ value: Any) -> MessageReaction.Reaction {
    if let id = value as? NSNumber {
        return .custom(id.int64Value)
    }
    let text = value as! String
    return text == "stars" ? .stars : .builtin(text)
}

private func reactionValueRow(_ value: MessageReaction.Reaction) -> Any {
    switch value {
    case let .builtin(emoji):
        return emoji
    case let .custom(id):
        return id
    case .stars:
        return "stars"
    }
}

private func reactionFileRow(_ file: TelegramMediaFile.Accessor?) -> Any {
    guard let file = file?._parse() else {
        return NSNull()
    }
    return [file.fileId.id, file.mimeType, file.fileName as Any] as [Any]
}

private func reactionRow(_ reaction: AvailableReactions.Reaction) -> Any {
    let files: [TelegramMediaFile.Accessor?] = [reaction.staticIcon, reaction.appearAnimation, reaction.selectAnimation, reaction.activateAnimation, reaction.effectAnimation, reaction.aroundAnimation, reaction.centerAnimation]
    return [reactionValueRow(reaction.value), reaction.title, reaction.isEnabled, reaction.isPremium, files.map(reactionFileRow)] as [Any]
}

private func reactionSpec(_ spec: ReactionFields, file: (Int64) -> TelegramMediaFile) -> AvailableReactions.Reaction {
    let files = reactionFileKeys.map { key in
        (spec[key] as? NSNumber).map { file($0.int64Value) }
    }
    return AvailableReactions.Reaction(isEnabled: spec["enabled"] as! Bool, isPremium: spec["premium"] as! Bool, value: reactionValue(spec["value"]!), title: spec["title"] as! String, staticIcon: files[0]!, appearAnimation: files[1]!, selectAnimation: files[2]!, activateAnimation: files[3]!, effectAnimation: files[4]!, aroundAnimation: files[5], centerAnimation: files[6])
}

private struct LegacyReaction: Encodable {
    let isEnabled: Bool
    let isPremium: Bool?
    let value: String?
    let isStars: Bool?
    let title: String
    let staticIcon: AdaptedPostboxEncoder.RawObjectData
    let appearAnimation: AdaptedPostboxEncoder.RawObjectData
    let selectAnimation: AdaptedPostboxEncoder.RawObjectData
    let activateAnimation: AdaptedPostboxEncoder.RawObjectData
    let effectAnimation: AdaptedPostboxEncoder.RawObjectData
    let aroundAnimation: AdaptedPostboxEncoder.RawObjectData?
    let centerAnimation: AdaptedPostboxEncoder.RawObjectData?
}

private struct LegacyReactions: Encodable {
    let newHash: Int32?
    let reactions: [LegacyReaction]
}

private func legacyReaction(_ spec: ReactionFields) -> LegacyReaction {
    let files = reactionFileKeys.map { key in
        (spec[key] as? NSNumber).map { PostboxEncoder().encodeObjectToRawData(reactionFile($0.int64Value)) }
    }
    return LegacyReaction(isEnabled: spec["enabled"] as! Bool, isPremium: spec["premium"] as? Bool, value: spec["value"] as? String, isStars: spec["stars"] as? Bool, title: spec["title"] as! String, staticIcon: files[0]!, appearAnimation: files[1]!, selectAnimation: files[2]!, activateAnimation: files[3]!, effectAnimation: files[4]!, aroundAnimation: files[5], centerAnimation: files[6])
}

private func reactionCacheId() -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: 0)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.availableReactions, key: key)
}

func observeLinkedPacksReactions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply -> ScriptedEngine.Reply in
                if let error = reply as? ReactionFields {
                    return .rpcError((error["code"] as! NSNumber).int32Value, error["text"] as! String)
                }
                return .value(reactionData(reply))
            })
        }
        let stickers = TelegramEngine(account: account).stickers

        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }

        for step in input["steps"] as! [ReactionFields] {
            switch step["op"] as! String {
            case "store":
                for id in step["documents"] as? [Any] ?? [] {
                    account.postbox.mediaBox.storeResourceData(reactionResource(reactionID(id)).id, data: Data([1]), synchronous: true)
                }
                for id in step["local"] as? [Any] ?? [] {
                    account.postbox.mediaBox.storeResourceData(LocalFileMediaResource(fileId: reactionID(id)).id, data: Data([1]), synchronous: true)
                }
            case "sync":
                let signal = synchronizeAvailableReactionsOnce(postbox: account.postbox, network: account.network, sendsHash: step["hash"] as! Bool)
                if step["complete"] as! Bool {
                    observations.append(try host.first(signal |> map { [String(describing: $0)] } |> reduceLeft(value: [String](), f: +)))
                } else {
                    observations.append(try host.first(signal |> map { String(describing: $0) }))
                }
            case "managed":
                let before = engine.payloads("messages.getAvailableReactions").count
                let subscription = managedSynchronizeAvailableReactions(postbox: account.postbox, network: account.network).start()
                let deadline = Date(timeIntervalSinceNow: 5)
                while engine.payloads("messages.getAvailableReactions").count == before && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.01)
                }
                subscription.dispose()
            case "cached":
                let value = try host.first(stickers.availableReactions())
                observations.append(value.map { [$0.hash, $0.reactions.map(reactionRow)] as [Any] } as Any)
            case "seed":
                let reactions = AvailableReactions(hash: (step["hash"] as! NSNumber).int32Value, reactions: (step["reactions"] as! [ReactionFields]).map { reactionSpec($0, file: reactionFile) })
                observations.append(reactions.reactions.map { reactionValueRow($0.value) })
                try transaction { transaction in
                    _internal_setCachedAvailableReactions(transaction: transaction, availableReactions: reactions)
                }
            case "legacy":
                let legacy = LegacyReactions(newHash: (step["hash"] as? NSNumber)?.int32Value, reactions: (step["reactions"] as! [ReactionFields]).map(legacyReaction))
                try transaction { transaction in
                    transaction.putItemCacheEntry(id: reactionCacheId(), entry: CodableEntry(legacy)!)
                }
            case "rewrite":
                try transaction { transaction in
                    if let current = _internal_cachedAvailableReactions(transaction: transaction) {
                        _internal_setCachedAvailableReactions(transaction: transaction, availableReactions: current)
                    }
                }
            case "compare":
                var files: [Int64: TelegramMediaFile] = [:]
                func shared(_ id: Int64) -> TelegramMediaFile {
                    if let file = files[id] {
                        return file
                    }
                    let file = reactionFile(id)
                    files[id] = file
                    return file
                }
                let values = (step["values"] as! [ReactionFields]).map { value in
                    AvailableReactions(hash: (value["hash"] as! NSNumber).int32Value, reactions: (value["reactions"] as! [ReactionFields]).map { reactionSpec($0, file: shared) })
                }
                observations.append(values.map { $0 == values[0] })
            case "requests":
                observations.append(engine.payloads(step["method"] as! String).map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return observations
}
#endif
