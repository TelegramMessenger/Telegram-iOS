import Foundation
#if !STANDALONE_REPLAY
import Postbox
@testable import TelegramCore
#endif

func observeSuggestedPost(_ input: [String: Any]) -> Any {
    func amount(_ fields: [String: Any]) -> CurrencyAmount? {
        guard let value = fields["value"] as? String else { return nil }
        let units = StarsAmount(value: Int64(value)!, nanos: fields["nanos"] as? Int32 ?? 0)
        return CurrencyAmount(amount: units, currency: fields["ton"] as? Bool == true ? .ton : .stars)
    }
    func price(_ value: CurrencyAmount?) -> Any {
        guard let value else { return NSNull() }
        return [value.currency.rawValue, String(value.amount.value), value.amount.nanos] as [Any]
    }
    func record(_ fields: [String: Any]) -> SuggestedPostMessageAttribute {
        let timestamp = fields["ts"] as? Int32
        let value = amount(fields)
        if let flags = fields["flags"] as? Int32 {
            return SuggestedPostMessageAttribute(apiSuggestedPost: .suggestedPost(.init(flags: flags, price: value?.apiAmount, scheduleDate: timestamp)))
        }
        let encoder = PostboxEncoder()
        if let value { encoder.encodeCodable(value, forKey: "amt") }
        if let timestamp { encoder.encodeInt32(timestamp, forKey: "ts") }
        if let state = fields["st"] as? Int32 { encoder.encodeInt32(state, forKey: "st") }
        return SuggestedPostMessageAttribute(decoder: PostboxDecoder(buffer: encoder.memoryBuffer()))
    }
    if let rows = input["compare"] as? [[String: Any]] {
        let records = rows.map(record)
        return records.map { lhs in records.map { lhs == $0 } }
    }
    if let codes = input["published"] as? [Any] {
        let records = codes.map { code -> PublishedSuggestedPostMessageAttribute in
            let encoder = PostboxEncoder()
            if let code = code as? Int32 { encoder.encodeInt32(code, forKey: "c") }
            return PublishedSuggestedPostMessageAttribute(decoder: PostboxDecoder(buffer: encoder.memoryBuffer()))
        }
        return records.map { record -> [Any] in
            let encoder = PostboxEncoder()
            record.encode(encoder)
            let stored = PostboxDecoder(buffer: encoder.memoryBuffer()).decodeInt32ForKey("c", orElse: -1)
            return [stored, record == PublishedSuggestedPostMessageAttribute(currency: .stars)]
        }
    }
    let post = record(input)
    let encoder = PostboxEncoder()
    post.encode(encoder)
    let decoder = PostboxDecoder(buffer: encoder.memoryBuffer())
    let copy = SuggestedPostMessageAttribute(decoder: decoder)
    let empty = ["amt", "ts", "st"].filter { PostboxDecoder(buffer: encoder.memoryBuffer()).decodeNilForKey($0) }
    let stored: [Any] = [price(copy.amount), copy.timestamp as Any? ?? NSNull(), copy.state?.rawValue as Any? ?? NSNull()]
    guard case let .suggestedPost(data) = post.apiSuggestedPost(fixMinTime: input["minimum"] as? Int32) else { fatalError() }
    let wire: [Any] = [data.flags, price(data.price.map { CurrencyAmount(apiAmount: $0) }), data.scheduleDate as Any? ?? NSNull()]
    return ["stored": stored, "nilKeys": empty, "wire": wire, "same": post == copy] as [String: Any]
}
