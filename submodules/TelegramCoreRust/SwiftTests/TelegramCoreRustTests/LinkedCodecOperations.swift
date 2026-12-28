#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedOperationCodecs() -> [String: LinkedCodec] {
    var secure = linkedPostbox(SecureFileMediaResource.self)
    secure.probe = { value, _ in
        let value = value as! SecureFileMediaResource
        let id = SecureFileMediaResourceId(fileId: value.file.id)
        return [value.id.stringRepresentation, value.datacenterId, value.size.map { $0 as Any } ?? NSNull(), id.uniqueId, id.hashValue == value.file.id.hashValue, value.isEqual(to: EmptyMediaResource())] as [Any]
    }
    var channel = linkedPostbox(ChannelState.self)
    channel.probe = { value, _ in
        let value = value as! ChannelState
        let changed = [value.withUpdatedPts(100), value.withUpdatedInvalidatedPts(101), value.withUpdatedSynchronizedUntilMessageId(102), value.withUpdatedInvalidatedPts(nil), value.withUpdatedSynchronizedUntilMessageId(nil)]
        return [
            value.description,
            changed.map { linkedHex(linkedRecord($0.encode)) },
            changed.map { value.equals($0) },
            value.equals(value),
            value.equals(RegularChatState(invalidatedPts: value.invalidatedPts))
        ] as [Any]
    }
    return [
        "secure": secure,
        "channel": channel,
        "keywords": linkedPostbox(EmojiKeywordCollectionInfo.self),
        "mentions": linkedPostbox(SynchronizeMarkAllUnseenPersonalMessagesOperation.self),
        "reactions": linkedPostbox(SynchronizeMarkAllUnseenReactionsOperation.self),
        "recent": linkedPostbox(SynchronizeRecentlyUsedMediaOperation.self),
        "stickers": linkedPostbox(SynchronizeSavedStickersOperation.self),
        "gifs": linkedPostbox(SynchronizeSavedGifsOperation.self),
        "preset": linkedCodable(AutodownloadPresetSettings.self),
        "autodownload": linkedCodable(AutodownloadSettings.self)
    ]
}

private func linkedOptional64(_ value: Any) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func linkedFileReference(_ value: Any) -> FileMediaReference? {
    (value as? String).flatMap { FileMediaReference(decoder: linkedDecoder(linkedData($0))) }
}

private func linkedMadeOperation(_ spec: [Any]) throws -> Any {
    let kind = spec[0] as! String
    let number = { (index: Int) -> Int64 in (spec[index] as! NSNumber).int64Value }
    switch kind {
    case "mentions":
        return linkedHex(linkedRecord(SynchronizeMarkAllUnseenPersonalMessagesOperation(threadId: linkedOptional64(spec[1]), maxId: Int32(number(2)), counterVersion: linkedOptional64(spec[3]).map { Int32($0) }).encode))
    case "reactions":
        if spec.count == 3 {
            return linkedHex(linkedRecord(SynchronizeMarkAllUnseenReactionsOperation(threadId: linkedOptional64(spec[1]), maxId: Int32(number(2))).encode))
        }
        return linkedHex(linkedRecord(SynchronizeMarkAllUnseenReactionsOperation(threadId: linkedOptional64(spec[1]), maxId: Int32(number(2)), counterVersion: linkedOptional64(spec[3]).map { Int32($0) }).encode))
    case "recent":
        let content: SynchronizeRecentlyUsedMediaOperationContent
        switch spec[1] as! String {
        case "add": content = .add(id: number(2), accessHash: number(3), fileReference: linkedFileReference(spec[4]))
        case "remove": content = .remove(id: number(2), accessHash: number(3))
        case "clear": content = .clear
        default: content = .sync
        }
        return linkedHex(linkedRecord(SynchronizeRecentlyUsedMediaOperation(content: content).encode))
    case "stickers":
        let content: SynchronizeSavedStickersOperationContent
        switch spec[1] as! String {
        case "add": content = .add(id: number(2), accessHash: number(3), fileReference: linkedFileReference(spec[4]))
        case "remove": content = .remove(id: number(2), accessHash: number(3))
        default: content = .sync
        }
        return linkedHex(linkedRecord(SynchronizeSavedStickersOperation(content: content).encode))
    case "gifs":
        let content: SynchronizeSavedGifsOperationContent
        switch spec[1] as! String {
        case "add": content = .add(id: number(2), accessHash: number(3), fileReference: linkedFileReference(spec[4]))
        case "remove": content = .remove(id: number(2), accessHash: number(3))
        default: content = .sync
        }
        return linkedHex(linkedRecord(SynchronizeSavedGifsOperation(content: content).encode))
    case "keywords":
        let code = spec[2] as! String
        let id = emojiKeywordColletionIdForCode(code)
        let info = EmojiKeywordCollectionInfo(languageCode: spec[1] as! String, inputLanguageCode: code, version: Int32(number(3)), timestamp: Int32(number(4)))
        return [linkedDump(id.namespace), linkedDump(id.id), linkedHex(linkedRecord(info.encode))] as [Any]
    default:
        return linkedHex(try AdaptedPostboxEncoder().encode(AutodownloadSettings.defaultSettings))
    }
}

func observeLinkedCodecOperations(_ input: [String: Any]) throws -> Any {
    if let made = input["made"] as? [[Any]] {
        _ = contractLogger
        initializeAccountManagement()
        return try made.map(linkedMadeOperation)
    }
    return try linkedCodecRun(input, linkedOperationCodecs())
}
#endif
