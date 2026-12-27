import XCTest
import Postbox
@testable import TelegramCore

final class GiveawayTests: XCTestCase {
    func testGiveawayResultsReplay() throws {
        try replay("giveaway") { input in
            let operation = input["op"] as? String ?? "postbox"
            switch operation {
            case "postbox":
                let value = try self.decode(input["fields"])
                let encoder = PostboxEncoder()
                value.encode(encoder)
                return ["decoded": self.describe(value), "encoded": try self.readFields(encoder)] as [String: Any]
            case "metadata":
                let value = try self.decode(input["fields"])
                return [
                    "peerIds": value.peerIds.map { String($0.toInt64()) },
                    "hasMediaId": value.id != nil,
                    "isLikelyToBeUpdated": value.isLikelyToBeUpdated()
                ] as [String: Any]
            case "compare":
                let left = try self.decode(input["left"])
                let right = try self.decode(input["right"])
                return ["equal": left == right, "mediaEqual": left.isEqual(to: right), "semanticEqual": left.isSemanticallyEqual(to: right)]
            case "otherMedia":
                let value = try self.decode(input["fields"])
                let other = TelegramMediaUnsupported()
                return ["mediaEqual": value.isEqual(to: other), "semanticEqual": value.isSemanticallyEqual(to: other)]
            case "namespaceRoundTrip":
                return try self.roundTrip(input)
            default:
                XCTFail("Unknown giveaway replay operation \(operation)")
                return NSNull()
            }
        }
    }

    private func decode(_ input: Any?) throws -> TelegramMediaGiveawayResults {
        let fields = try XCTUnwrap(input as? [String: Any])
        let orderedFields = fields.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        let encoder = try encodeFields(orderedFields)
        return TelegramMediaGiveawayResults(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
    }

    private func encodeFields(_ fields: [(String, Any)]) throws -> PostboxEncoder {
        let encoder = PostboxEncoder()
        for (key, value) in fields {
            switch value {
            case let text as [String: String]:
                encoder.encodeString(try XCTUnwrap(text["string"]), forKey: key)
            case let decimal as String:
                encoder.encodeInt64(try XCTUnwrap(Int64(decimal)), forKey: key)
            case let number as Int32:
                encoder.encodeInt32(number, forKey: key)
            case let decimals as [String]:
                encoder.encodeInt64Array(try decimals.map { try XCTUnwrap(Int64($0)) }, forKey: key)
            case let numbers as [Int32]:
                encoder.encodeInt32Array(numbers, forKey: key)
            default:
                _ = try XCTUnwrap(value as? NSNull, "Unsupported fixture type for \(key)")
                encoder.encodeNil(forKey: key)
            }
        }
        return encoder
    }

    private func readFields(_ encoder: PostboxEncoder) throws -> [[String: Any]] {
        let data = encoder.makeData()
        let buffer = MemoryBuffer(data: data)
        let keys = ["flg", "msgp", "msgi", "chn", "wnr", "wnc", "unc", "mts", "str", "unt", "des"]
        let fields: [(String, Any)] = keys.compactMap { key in
            let decoder = PostboxDecoder(buffer: buffer)
            if key == "wnr", decoder.containsKey(key) {
                return (key, decoder.decodeInt64ArrayForKey(key).map { String($0) })
            }
            if let number = decoder.decodeOptionalInt32ForKey(key) {
                return (key, number)
            }
            if let number = decoder.decodeOptionalInt64ForKey(key) {
                return (key, String(number))
            }
            if let string = decoder.decodeOptionalStringForKey(key) {
                return (key, ["string": string])
            }
            return decoder.decodeNilForKey(key) ? (key, NSNull()) : nil
        }
        XCTAssertEqual(data, try encodeFields(fields).makeData())
        return fields.map { key, value in [key: value] }
    }

    private func describe(_ value: TelegramMediaGiveawayResults) -> [String: Any] {
        let prize: [String: Any]
        switch value.prize {
        case let .premium(months): prize = ["kind": "premium", "months": months]
        case let .stars(amount): prize = ["kind": "stars", "amount": String(amount)]
        }
        return [
            "flags": value.flags.rawValue,
            "refunded": value.flags.contains(.refunded),
            "onlyNewSubscribers": value.flags.contains(.onlyNewSubscribers),
            "launch": [
                "peerId": String(value.launchMessageId.peerId.toInt64()),
                "namespace": value.launchMessageId.namespace,
                "id": value.launchMessageId.id
            ] as [String: Any],
            "additionalChannelsCount": value.additionalChannelsCount,
            "winnersPeerIds": value.winnersPeerIds.map { String($0.toInt64()) },
            "winnersCount": value.winnersCount,
            "unclaimedCount": value.unclaimedCount,
            "prize": prize,
            "untilDate": value.untilDate,
            "description": value.prizeDescription.map { $0 as Any } ?? NSNull()
        ]
    }

    private func roundTrip(_ input: [String: Any]) throws -> [String: Any] {
        let value = try decode(input["fields"])
        let launch = MessageId(
            peerId: value.launchMessageId.peerId,
            namespace: try XCTUnwrap(input["namespace"] as? Int32),
            id: value.launchMessageId.id
        )
        let original = TelegramMediaGiveawayResults(
            flags: value.flags,
            launchMessageId: launch,
            additionalChannelsCount: value.additionalChannelsCount,
            winnersPeerIds: value.winnersPeerIds,
            winnersCount: value.winnersCount,
            unclaimedCount: value.unclaimedCount,
            prize: value.prize,
            untilDate: value.untilDate,
            prizeDescription: value.prizeDescription
        )
        let encoder = PostboxEncoder()
        original.encode(encoder)
        let decoded = TelegramMediaGiveawayResults(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        return [
            "originalNamespace": original.launchMessageId.namespace,
            "decodedNamespace": decoded.launchMessageId.namespace,
            "equal": original == decoded,
            "encoded": try readFields(encoder)
        ]
    }
}
