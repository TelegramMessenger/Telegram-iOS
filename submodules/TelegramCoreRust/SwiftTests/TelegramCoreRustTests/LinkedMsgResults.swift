#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func msgResultsParse(_ value: Any?) -> Any? {
    (value as? [UInt8]).flatMap { Api.parse(Buffer(data: Data($0))) }
}

private func msgResultsStored(_ value: PostboxCoding) -> String {
    let encoder = PostboxEncoder()
    value.encode(encoder)
    return encoder.makeData().map { String(format: "%02x", $0) }.joined()
}

private func msgResultsDecoder(_ value: PostboxCoding) -> PostboxDecoder {
    let encoder = PostboxEncoder()
    value.encode(encoder)
    return PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
}

private func msgResultsMessage(_ value: Any?) -> ChatContextResultMessage? {
    (msgResultsParse(value) as? Api.BotInlineMessage).map(ChatContextResultMessage.init(apiMessage:))
}

private func msgResultsRoundTrip<T: Codable & Equatable>(_ value: T) -> Bool {
    (try? JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))) == value
}

private func msgResultsCollection(_ input: [String: Any]) -> ChatContextResultCollection? {
    guard let api = msgResultsParse(input["bytes"]) as? Api.messages.BotResults else { return nil }
    let geo = (input["geo"] as? [Double]).map { ($0[0], $0[1]) }
    return ChatContextResultCollection(apiResults: api, botId: PeerId(input["bot"] as! Int64), peerId: PeerId(input["peer"] as! Int64), query: input["query"] as! String, geoPoint: geo)
}

private func msgResultsOutgoing(_ input: [String: Any], result: ChatContextResult) -> EnqueueMessage? {
    let peerId = PeerId(input["peer"] as! Int64)
    let reply = (input["reply"] as? Int).map { EngineMessageReplySubject(messageId: MessageId(peerId: peerId, namespace: 0, id: Int32($0)), quote: nil, innerSubject: nil) }
    return _internal_outgoingMessageWithChatContextResult(to: peerId, threadId: (input["thread"] as? Int64), botId: PeerId(input["bot"] as! Int64), result: result, replyToMessageId: reply, replyToStoryId: nil, hideVia: input["hideVia"] as? Bool ?? false, silentPosting: input["silent"] as? Bool ?? false, scheduleTime: (input["schedule"] as? Int).map(Int32.init), sendPaidMessageStars: (input["stars"] as? Int64).map { StarsAmount(value: $0, nanos: 0) }, postpone: input["postpone"] as? Bool ?? false, correlationId: input["correlation"] as? Int64)
}

func observeLinkedMsgResults(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    initializeAccountManagement()
    switch input["op"] as! String {
    case "markup":
        guard let api = msgResultsParse(input["bytes"]) as? Api.ReplyMarkup else { return "unparsed" }
        let value = ReplyMarkupMessageAttribute(apiMarkup: api)
        let restored = ReplyMarkupMessageAttribute(decoder: msgResultsDecoder(value))
        return [msgStoreDump(value) ?? "-", msgResultsStored(value), restored == value] as [Any]
    case "message":
        guard let value = msgResultsMessage(input["bytes"]) else { return "unparsed" }
        let restored = ChatContextResultMessage(decoder: msgResultsDecoder(value))
        return [msgStoreDump(value) ?? "-", msgResultsStored(value), restored == value, msgResultsRoundTrip(value)] as [Any]
    case "decode":
        let value = ChatContextResultMessage(decoder: PostboxDecoder(buffer: MemoryBuffer(data: Data(input["bytes"] as! [UInt8]))))
        return msgStoreDump(value) ?? "-"
    case "recode":
        return msgResultsStored(ChatContextResultMessage(decoder: PostboxDecoder(buffer: MemoryBuffer(data: Data(input["bytes"] as! [UInt8])))))
    case "equals":
        let values = (input["list"] as! [Any]).map { msgResultsMessage($0)! }
        return values.map { lhs in values.map { lhs == $0 ? "1" : "0" }.joined() }
    case "collection":
        guard let value = msgResultsCollection(input) else { return "unparsed" }
        let results = value.results.map { result in
            "\(result.queryId) \(result.id) \(result.type) \(result.title ?? "-") \(result.description ?? "-") \(msgStoreDump(result.message) ?? "-") \(msgResultsRoundTrip(result))"
        }
        return [msgStoreDump(value) ?? "-", results, msgResultsRoundTrip(value)] as [Any]
    case "collectionEquals":
        let values = (input["list"] as! [[String: Any]]).map { msgResultsCollection($0)! }
        return values.map { lhs in values.map { lhs == $0 ? "1" : "0" }.joined() }
    case "badResult":
        do {
            _ = try JSONDecoder().decode(ChatContextResult.self, from: Data((input["json"] as! String).utf8))
            return "decoded"
        } catch {
            return "\(error)"
        }
    case "outgoing":
        guard let api = msgResultsParse(input["bytes"]) as? Api.BotInlineResult else { return "unparsed" }
        let result = ChatContextResult(apiResult: api, queryId: 77)
        guard let message = msgResultsOutgoing(input, result: result) else { return "-" }
        return msgStoreDump(message) ?? "-"
    case "enqueue":
        guard let api = msgResultsParse(input["bytes"]) as? Api.BotInlineResult else { return "unparsed" }
        let result = ChatContextResult(apiResult: api, queryId: 77)
        var observed: [Any] = []
        try host.withAccount { account, _ in
            try host.seedUsers([1000, (input["peer"] as! Int64) & 0xffffffff], in: account)
            let peerId = PeerId(input["peer"] as! Int64)
            let sent = _internal_enqueueOutgoingMessageWithChatContextResult(account: account, to: peerId, threadId: nil, botId: PeerId(input["bot"] as! Int64), result: result, replyToMessageId: nil, replyToStoryId: nil, hideVia: false, silentPosting: false, scheduleTime: nil, sendPaidMessageStars: nil, postpone: false, correlationId: nil)
            let stored = try host.first(account.postbox.transaction { transaction -> [String] in
                var texts: [String] = []
                transaction.scanTopMessages(peerId: peerId, namespace: Namespaces.Message.Local, limit: 5) { message in
                    texts.append(message.text)
                    return true
                }
                return texts
            })
            observed = [sent, stored]
        }
        return observed
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
