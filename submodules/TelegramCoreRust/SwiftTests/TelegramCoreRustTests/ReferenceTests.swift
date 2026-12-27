import XCTest
import Postbox
@testable import TelegramCore

final class ReferenceTests: XCTestCase {
    func testPeerReferencePostbox() throws {
        try replay("reference", where: { ($0["op"] as? String ?? "postbox") == "postbox" }, evaluate: observePeerReferencePostbox)
    }

    func observePeerReferencePostbox(_ input: [String: Any]) throws -> Any {
        let reference = PeerReference(decoder: try self.fixtureDecoder(input["fields"]))
        let encoder = PostboxEncoder()
        reference.encode(encoder)
        return [
            "decoded": self.describe(reference),
            "encoded": try self.readFields(encoder, keys: ["_r", "i", "h"])
        ] as [String: Any]
    }

    func testPeerReferenceEqualityAfterDecoding() throws {
        try replay("reference", where: { $0["op"] as? String == "equality" }, evaluate: observePeerReferenceEqualityAfterDecoding)
    }

    func observePeerReferenceEqualityAfterDecoding(_ input: [String: Any]) throws -> Any {
        let left = PeerReference(decoder: try self.fixtureDecoder(input["left"]))
        let right = PeerReference(decoder: try self.fixtureDecoder(input["right"]))
        return ["equal": left == right, "setCount": Set([left, right]).count] as [String: Any]
    }

    func testRemoveChatPostbox() throws {
        try replay("removechat", evaluate: observeRemoveChatPostbox)
    }

    func observeRemoveChatPostbox(_ input: [String: Any]) throws -> Any {
        let values = input["values"] as? [String: Any]
        let operation: CloudChatRemoveChatOperation
        if let values {
            operation = try self.constructRemoval(values)
        } else {
            operation = CloudChatRemoveChatOperation(decoder: try self.fixtureDecoder(input["fields"]))
        }

        let encoder = PostboxEncoder()
        operation.encode(encoder)
        let fields = try self.readFields(encoder, keys: ["p", "r", "deleteGloballyIfPossible", "m.p", "m.n", "m.i"])
        if values != nil {
            let decoder = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
            let roundTrip = CloudChatRemoveChatOperation(decoder: decoder)
            return [
                "constructed": self.describe(operation),
                "decoded": self.describe(roundTrip),
                "encoded": fields
            ] as [String: Any]
        }
        return ["decoded": self.describe(operation), "encoded": fields] as [String: Any]
    }

    private func fixtureDecoder(_ input: Any?) throws -> PostboxDecoder {
        let fields = try XCTUnwrap(input as? [String: Any])
        let orderedFields = fields.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        let encoder = try encodeFields(orderedFields)
        return PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    }

    private func encodeFields(_ fields: [(String, Any)]) throws -> PostboxEncoder {
        let encoder = PostboxEncoder()
        for (key, value) in fields {
            if let decimal = value as? String {
                encoder.encodeInt64(try XCTUnwrap(Int64(decimal)), forKey: key)
            } else if let number = value as? Int32 {
                encoder.encodeInt32(number, forKey: key)
            } else {
                _ = try XCTUnwrap(value as? NSNull, "Unsupported fixture type for \(key)")
                encoder.encodeNil(forKey: key)
            }
        }
        return encoder
    }

    private func readFields(_ encoder: PostboxEncoder, keys: [String]) throws -> [[String: Any]] {
        let data = encoder.makeData()
        let buffer = MemoryBuffer(data: data)
        let fields: [(String, Any)] = keys.compactMap { key in
            let decoder = PostboxDecoder(buffer: buffer)
            if let number = decoder.decodeOptionalInt32ForKey(key) {
                return (key, number)
            }
            if let number = decoder.decodeOptionalInt64ForKey(key) {
                return (key, String(number))
            }
            return decoder.decodeNilForKey(key) ? (key, NSNull()) : nil
        }
        XCTAssertEqual(data, try encodeFields(fields).makeData())
        return fields.map { key, value in [key: value] }
    }

    private func describe(_ reference: PeerReference) -> [String: String] {
        switch reference {
        case let .user(id, accessHash):
            return ["kind": "user", "id": String(id), "accessHash": String(accessHash)]
        case let .group(id):
            return ["kind": "group", "id": String(id)]
        case let .channel(id, accessHash):
            return ["kind": "channel", "id": String(id), "accessHash": String(accessHash)]
        }
    }

    private func constructRemoval(_ values: [String: Any]) throws -> CloudChatRemoveChatOperation {
        let message = try (values["topMessageId"] as? [String: Any]).map { message in
            MessageId(
                peerId: try self.peerId(message["peerId"]),
                namespace: try XCTUnwrap(message["namespace"] as? Int32),
                id: try XCTUnwrap(message["id"] as? Int32)
            )
        }
        return CloudChatRemoveChatOperation(
            peerId: try peerId(values["peerId"]),
            reportChatSpam: try XCTUnwrap(values["reportChatSpam"] as? Bool),
            deleteGloballyIfPossible: try XCTUnwrap(values["deleteGloballyIfPossible"] as? Bool),
            topMessageId: message
        )
    }

    private func peerId(_ value: Any?) throws -> PeerId {
        PeerId(try XCTUnwrap(Int64(try XCTUnwrap(value as? String))))
    }

    private func describe(_ operation: CloudChatRemoveChatOperation) -> [String: Any] {
        let topMessage = operation.topMessageId.map { message -> Any in
            ["peerId": String(message.peerId.toInt64()), "namespace": message.namespace, "id": message.id] as [String: Any]
        } ?? NSNull()
        return [
            "peerId": String(operation.peerId.toInt64()),
            "reportChatSpam": operation.reportChatSpam,
            "deleteGloballyIfPossible": operation.deleteGloballyIfPossible,
            "topMessageId": topMessage
        ]
    }
}
