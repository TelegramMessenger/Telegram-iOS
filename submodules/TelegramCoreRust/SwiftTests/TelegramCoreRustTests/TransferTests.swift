import XCTest
import Postbox
@testable import TelegramCore

final class TransferTests: XCTestCase {
    func testGramTransferMatching() throws {
        try replay("gram-transfer", where: { $0["operation"] == nil }) { input in
            let peerValue = try XCTUnwrap(Int64(input["peerId"] as? String ?? "42"))
            let messagePeerValue = try XCTUnwrap(Int64(input["messagePeerId"] as? String ?? String(peerValue)))
            let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(peerValue))
            let messagePeer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(messagePeerValue))
            let namespace = input["namespace"] as? Int32 ?? Namespaces.Message.Cloud
            let messageId = EngineMessage.Id(peerId: messagePeer, namespace: namespace, id: input["messageId"] as? Int32 ?? 7)
            var pendingInput = input["pending"] as? [String: Any] ?? [:]
            if let transactionId = input["transactionId"] as? String {
                pendingInput["transactionId"] = transactionId
            }
            let pending = self.attribute(pendingInput)
            let entries = try XCTUnwrap(input["media"] as? [[String: String]])
            return try walletTransferMessageMatches(
                .init(
                    id: input["partial"] as? Bool == true ? .Partial(messagePeer, namespace) : .Id(messageId),
                    customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 0,
                    flags: input["incoming"] as? Bool == true ? [.Incoming] : [], tags: [], globalTags: [], localTags: [],
                    forwardInfo: input["forwarded"] as? Bool == true ? .init(authorId: nil, sourceId: nil, sourceMessageId: nil, date: 0, authorSignature: nil, psaType: nil, flags: []) : nil,
                    authorId: nil, text: "", attributes: [], media: entries.map { entry in
                        switch try XCTUnwrap(entry["kind"]) {
                        case "transfer":
                            let transactionId = try XCTUnwrap(entry["transactionId"])
                            return try XCTUnwrap(telegramMediaActionFromApiAction(.messageActionGramTransfer(.init(
                                flags: 0, amount: 5, peerAddress: "recipient", transactionId: transactionId, comment: nil, onrampProviderName: nil
                            ))))
                        case "otherAction":
                            return TelegramMediaAction(action: .historyScreenshot)
                        case "otherMedia":
                            return TelegramMediaUnsupported()
                        default:
                            XCTFail("Unknown transfer replay media")
                            return TelegramMediaUnsupported()
                        }
                    }
                ),
                peerId: peer, pending: pending
            )
        }
    }

    func testPendingTransferAttribute() throws {
        try replay("gram-transfer", where: { $0["operation"] != nil }) { input in
            let original = self.attribute(input["value"] as? [String: Any] ?? [:])
            let updated: PendingWalletTransferMessageAttribute
            switch try XCTUnwrap(input["operation"] as? String) {
            case "codec":
                return try self.codec(XCTUnwrap(input["fields"] as? [[String: Any]]))
            case "accept":
                updated = try original.accepting(msgHash: XCTUnwrap(input["msgHash"] as? String), receivedAt: XCTUnwrap(input["receivedAt"] as? Int32))
            case "renew":
                updated = try original.renewingPreparation(expiresAt: XCTUnwrap(input["expiresAt"] as? Int32))
            case "resolveTransaction":
                updated = try original.resolving(transactionId: XCTUnwrap(input["transactionId"] as? String))
            case "resolveTrace":
                updated = try original.resolving(chainTraceId: XCTUnwrap(input["chainTraceId"] as? String))
            case "resolveServer":
                updated = try original.resolving(serverMessageId: XCTUnwrap(input["serverMessageId"] as? Int32))
            case "equal":
                return try original.isEqual(to: self.attribute(XCTUnwrap(input["other"] as? [String: Any])))
            case "otherAction":
                return original.isEqual(to: ConsumePersonalMessageAction())
            default:
                XCTFail("Unknown pending transfer replay operation")
                return NSNull()
            }
            return ["value": self.snapshot(updated), "sameInstance": original === updated] as [String: Any]
        }
    }

    private func attribute(_ fields: [String: Any]) -> PendingWalletTransferMessageAttribute {
        PendingWalletTransferMessageAttribute(
            operationId: fields["operationId"] as? String ?? "transfer-replay",
            expiresAt: fields["expiresAt"] as? Int32 ?? 90,
            previousMessageId: fields["previousMessageId"] as? Int32 ?? 0,
            msgHash: fields["msgHash"] as? String,
            transactionId: fields["transactionId"] as? String,
            chainTraceId: fields["chainTraceId"] as? String,
            serverMessageId: fields["serverMessageId"] as? Int32
        )
    }

    private func snapshot(_ value: PendingWalletTransferMessageAttribute) -> [String: Any] {
        var fields: [String: Any] = ["operationId": value.operationId, "expiresAt": value.expiresAt, "previousMessageId": value.previousMessageId]
        fields["msgHash"] = value.msgHash.map { $0 as Any }
        fields["transactionId"] = value.transactionId.map { $0 as Any }
        fields["chainTraceId"] = value.chainTraceId.map { $0 as Any }
        fields["serverMessageId"] = value.serverMessageId.map { $0 as Any }
        fields["resolvedMessageId"] = value.resolvedMessageId.map { $0 as Any }
        return fields
    }

    private func encodeCodecFields(_ fields: [[String: Any]]) throws -> Data {
        let encoder = PostboxEncoder()
        for field in fields {
            XCTAssertEqual(field.count, 1)
            let (key, value) = try XCTUnwrap(field.first)
            if let text = value as? String {
                encoder.encodeString(text, forKey: key)
            } else if let number = value as? Int32 {
                encoder.encodeInt32(number, forKey: key)
            } else {
                _ = try XCTUnwrap(value as? NSNull, "Unexpected Postbox fixture field \(key)")
                encoder.encodeNil(forKey: key)
            }
        }
        return encoder.makeData()
    }

    private func codec(_ fields: [[String: Any]]) throws -> [String: Any] {
        let input = try encodeCodecFields(fields)
        let decoded = PendingWalletTransferMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: input)))
        let encoder = PostboxEncoder()
        decoded.encode(encoder)
        let data = encoder.makeData()
        let buffer = MemoryBuffer(data: data)
        let encoded: [[String: Any]] = ["sid", "ct", "o", "e", "p", "h", "t"].map { key in
            if let number = PostboxDecoder(buffer: buffer).decodeOptionalInt32ForKey(key) {
                return [key: number]
            }
            if let text = PostboxDecoder(buffer: buffer).decodeOptionalStringForKey(key) {
                return [key: text]
            }
            XCTAssertTrue(PostboxDecoder(buffer: buffer).decodeNilForKey(key), key)
            return [key: NSNull()]
        }
        XCTAssertEqual(data, try encodeCodecFields(encoded))
        let roundTrip = PendingWalletTransferMessageAttribute(decoder: PostboxDecoder(buffer: buffer))
        XCTAssertTrue(decoded.isEqual(to: roundTrip))
        return ["decoded": snapshot(decoded), "encoded": encoded]
    }
}
