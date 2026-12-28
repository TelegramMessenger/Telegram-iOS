#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias EffectFields = [String: Any]

private func effectData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func effectFile(_ id: Int64) -> TelegramMediaFile {
    let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2, size: 1, fileReference: Data(), fileName: nil)
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 1, attributes: [], alternativeRepresentations: [])
}

private func effectFileRow(_ file: TelegramMediaFile.Accessor?) -> Any {
    guard let file = file?._parse() else {
        return NSNull()
    }
    return [file.fileId.id, file.mimeType] as [Any]
}

private func effectRow(_ effect: AvailableMessageEffects.MessageEffect) -> Any {
    [effect.id, effect.emoticon, effect.isPremium, effectFileRow(effect.staticIcon), effectFileRow(effect.effectSticker), effectFileRow(effect.effectAnimation)] as [Any]
}

private func effectSpec(_ spec: EffectFields, file: (Int64) -> TelegramMediaFile) -> AvailableMessageEffects.MessageEffect {
    let files = ["static", "sticker", "animation"].map { key in
        (spec[key] as? NSNumber).map { TelegramMediaFile.Accessor(file($0.int64Value)) }
    }
    return AvailableMessageEffects.MessageEffect(id: (spec["id"] as! NSNumber).int64Value, isPremium: spec["premium"] as! Bool, emoticon: spec["emoticon"] as! String, staticIcon: files[0], effectSticker: files[1]!, effectAnimation: files[2])
}

private struct LegacyEffect: Encodable {
    let id: Int64
    let isPremium: Bool?
    let emoticon: String
    let staticIcon: AdaptedPostboxEncoder.RawObjectData?
    let effectSticker: AdaptedPostboxEncoder.RawObjectData
    let effectAnimation: AdaptedPostboxEncoder.RawObjectData?
}

private struct LegacyEffects: Encodable {
    let newHash: Int32?
    let messageEffects: [LegacyEffect]
}

private func legacyEffect(_ spec: EffectFields) -> LegacyEffect {
    let files = ["static", "sticker", "animation"].map { key in
        (spec[key] as? NSNumber).map { PostboxEncoder().encodeObjectToRawData(effectFile($0.int64Value)) }
    }
    return LegacyEffect(id: (spec["id"] as! NSNumber).int64Value, isPremium: spec["premium"] as? Bool, emoticon: spec["emoticon"] as! String, staticIcon: files[0], effectSticker: files[1]!, effectAnimation: files[2])
}

private func effectCacheId() -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: 0)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.availableMessageEffects, key: key)
}

func observeLinkedPacksEffects(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply -> ScriptedEngine.Reply in
                if let error = reply as? EffectFields {
                    return .rpcError((error["code"] as! NSNumber).int32Value, error["text"] as! String)
                }
                return .value(effectData(reply))
            })
        }
        let stickers = TelegramEngine(account: account).stickers

        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }

        for step in input["steps"] as! [EffectFields] {
            switch step["op"] as! String {
            case "sync":
                let signal = synchronizeMessageEffectsOnce(postbox: account.postbox, network: account.network, sendsHash: step["hash"] as! Bool)
                observations.append(try host.first(signal |> map { [String(describing: $0)] } |> reduceLeft(value: [String](), f: +)))
            case "managed":
                let before = engine.payloads("messages.getAvailableEffects").count
                let subscription = managedSynchronizeAvailableMessageEffects(postbox: account.postbox, network: account.network).start()
                let deadline = Date(timeIntervalSinceNow: 5)
                while engine.payloads("messages.getAvailableEffects").count == before && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.01)
                }
                subscription.dispose()
            case "cached":
                let value = try host.first(stickers.availableMessageEffects())
                observations.append(value.map { [$0.hash, $0.messageEffects.map(effectRow)] as [Any] } as Any)
            case "legacy":
                let legacy = LegacyEffects(newHash: (step["hash"] as? NSNumber)?.int32Value, messageEffects: (step["effects"] as! [EffectFields]).map(legacyEffect))
                try transaction { transaction in
                    transaction.putItemCacheEntry(id: effectCacheId(), entry: CodableEntry(legacy)!)
                }
            case "rewrite":
                try transaction { transaction in
                    if let current = _internal_cachedAvailableMessageEffects(transaction: transaction) {
                        _internal_setCachedAvailableMessageEffects(transaction: transaction, availableMessageEffects: current)
                    }
                }
            case "compare":
                var files: [Int64: TelegramMediaFile] = [:]
                func shared(_ id: Int64) -> TelegramMediaFile {
                    if let file = files[id] {
                        return file
                    }
                    let file = effectFile(id)
                    files[id] = file
                    return file
                }
                let values = (step["values"] as! [EffectFields]).map { value in
                    AvailableMessageEffects(hash: (value["hash"] as! NSNumber).int32Value, messageEffects: (value["effects"] as! [EffectFields]).map { effectSpec($0, file: shared) })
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
