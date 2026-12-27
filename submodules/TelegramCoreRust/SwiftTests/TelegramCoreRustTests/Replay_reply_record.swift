import Foundation
#if !STANDALONE_REPLAY
import Postbox
@testable import TelegramCore
#endif

func observeReplyRecord(_ input: [String: Any]) -> Any {
    let source = PostboxEncoder()
    for key in ["i", "p", "ti", "tp"] {
        if let value = input[key] as? String { source.encodeInt64(Int64(value)!, forKey: key) }
    }
    if let todo = input["tid"] as? Int32 { source.encodeInt32(todo, forKey: "tid") }
    if let poll = input["pid"] as? [UInt8] { source.encodeData(Data(poll), forKey: "pid") }
    if let flag = input["iq"] as? Bool { source.encodeBool(flag, forKey: "iq") }
    if let author = input["a"] as? String { source.encodeString(author, forKey: "a") }
    if let text = input["qu"] as? String {
        source.encodeCodable(EngineMessageReplyQuote(text: text, offset: 2, entities: [], media: nil), forKey: "qu")
    }
    let decoder = PostboxDecoder(buffer: source.memoryBuffer())
    let encoded = PostboxEncoder()
    var result: [String: Any] = [:]
    func id(_ value: MessageId) -> [Any] {
        [String(value.peerId.toInt64()), value.namespace, value.id]
    }
    if input["quoted"] as? Bool == true {
        let record = QuotedReplyMessageAttribute(decoder: decoder)
        result["peers"] = record.associatedPeerIds.map { String($0.toInt64()) }
        result["messages"] = record.associatedMessageIds.map(id)
        QuotedReplyMessageAttribute(peerId: record.peerId, authorName: record.authorName, quote: record.quote, isQuote: record.isQuote).encode(encoded)
    } else {
        let record = ReplyMessageAttribute(decoder: decoder)
        result["messages"] = record.associatedMessageIds.map(id)
        if let thread = record.threadMessageId { result["thread"] = id(thread) }
        ReplyMessageAttribute(messageId: record.messageId, threadMessageId: record.threadMessageId, quote: record.quote, isQuote: record.isQuote, innerSubject: record.innerSubject).encode(encoded)
    }
    let out = PostboxDecoder(buffer: encoded.memoryBuffer())
    var fields: [String: Any] = ["iq": out.decodeBoolForKey("iq", orElse: false)]
    for key in ["i", "p", "ti", "tp"] {
        if let value = out.decodeOptionalInt64ForKey(key) { fields[key] = String(value) }
    }
    if let value = out.decodeOptionalInt32ForKey("tid") { fields["tid"] = value }
    if let value = out.decodeDataForKey("pid") { fields["pid"] = Array(value) }
    if let value = out.decodeOptionalStringForKey("a") { fields["a"] = value }
    if let quote = out.decodeCodable(EngineMessageReplyQuote.self, forKey: "qu") { fields["qu"] = quote.text }
    for key in ["p", "a", "tid", "pid", "qu"] where out.containsKey(key) && out.decodeNilForKey(key) {
        fields[key] = NSNull()
    }
    result["fields"] = fields
    return result
}
