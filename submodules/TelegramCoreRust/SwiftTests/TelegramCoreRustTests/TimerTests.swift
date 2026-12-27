import Postbox
import XCTest
@testable import TelegramCore

final class TimerTests: XCTestCase {
    func testOutgoingAndResentMessageAttributes() throws {
        let kinds: [String: MessageAttribute] = [
            "richText": RichTextMessageAttribute(
                instantPage: InstantPage(blocks: [], media: [:], isComplete: true, rtl: false, url: "", views: nil),
                fullInstantPage: nil
            ),
            "inlineBot": InlineBotMessageAttribute(peerId: nil, title: "Bot"),
            "outgoingInfo": OutgoingMessageInfoAttribute(
                uniqueId: 1, flags: [], acknowledged: false, correlationId: nil,
                bubbleUpEmojiOrStickersets: [], partialReference: nil
            ),
            "outgoingContentInfo": OutgoingContentInfoMessageAttribute(flags: []),
            "replyMarkup": ReplyMarkupMessageAttribute(rows: [], flags: [], placeholder: nil),
            "outgoingChatContextResult": OutgoingChatContextResultMessageAttribute(queryId: 1, id: "item", hideVia: false, webpageUrl: nil),
            "notificationInfo": NotificationInfoMessageAttribute(flags: []),
            "outgoingSchedule": OutgoingScheduleInfoMessageAttribute(scheduleTime: 1, repeatPeriod: nil),
            "outgoingQuickReply": OutgoingQuickReplyMessageAttribute(shortcut: "shortcut"),
            "embeddedMediaStickers": EmbeddedMediaStickersMessageAttribute(files: []),
            "emojiSearchQuery": EmojiSearchQueryMessageAttribute(query: "query"),
            "forwardOptions": ForwardOptionsMessageAttribute(hideNames: false, hideCaptions: false),
            "sendAs": SendAsMessageAttribute(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))),
            "mediaSpoiler": MediaSpoilerMessageAttribute(),
            "webpagePreview": WebpagePreviewMessageAttribute(leadingPreview: false, forceLargeMedia: nil, isManuallyAdded: false, isSafe: true),
            "invertMedia": InvertMediaMessageAttribute(),
            "effect": EffectMessageAttribute(id: 1),
            "forwardVideoTimestamp": ForwardVideoTimestampAttribute(timestamp: 1),
            "paidStars": PaidStarsMessageAttribute(stars: StarsAmount(value: 1, nanos: 0), postponeSending: false),
            "suggestedPost": SuggestedPostMessageAttribute(amount: nil, timestamp: nil, state: nil)
        ]
        let kindNames = Dictionary(uniqueKeysWithValues: kinds.map { (ObjectIdentifier(type(of: $0.value)), $0.key) })

        func decode(_ record: [String: Any]) throws -> MessageAttribute {
            let kind = try XCTUnwrap(record["kind"] as? String)
            switch kind {
            case "autoremove":
                return AutoremoveTimeoutMessageAttribute(timeout: try XCTUnwrap(record["timeout"] as? Int32), countdownBeginTime: record["countdown"] as? Int32)
            case "autoclear":
                return AutoclearTimeoutMessageAttribute(timeout: try XCTUnwrap(record["timeout"] as? Int32), countdownBeginTime: record["countdown"] as? Int32)
            case "entities":
                let value = try XCTUnwrap(record["value"] as? String)
                return TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0..<1, type: .Pre(language: value))])
            case "derived":
                let data = try XCTUnwrap(record["data"] as? [String: String])
                return DerivedDataMessageAttribute(data: data.mapValues { CodableEntry(data: Data($0.utf8)) })
            default:
                return try XCTUnwrap(kinds[kind], kind)
            }
        }

        func timer(_ kind: String, timeout: Int32, countdown: Int32?) -> [String: Any] {
            return ["kind": kind, "timeout": timeout, "countdown": countdown.map { $0 as Any } ?? NSNull()]
        }

        func encode(_ attribute: MessageAttribute?) throws -> Any {
            guard let attribute else { return NSNull() }
            switch attribute {
            case let value as AutoremoveTimeoutMessageAttribute:
                return timer("autoremove", timeout: value.timeout, countdown: value.countdownBeginTime)
            case let value as AutoclearTimeoutMessageAttribute:
                return timer("autoclear", timeout: value.timeout, countdown: value.countdownBeginTime)
            case let value as TextEntitiesMessageAttribute:
                XCTAssertEqual(value.entities.count, 1)
                let entity = try XCTUnwrap(value.entities.first)
                guard case let .Pre(language) = entity.type else {
                    XCTFail("Expected a preformatted fixture entity")
                    return NSNull()
                }
                XCTAssertEqual(entity.range, 0..<1)
                return ["kind": "entities", "value": try XCTUnwrap(language)]
            case let value as DerivedDataMessageAttribute:
                let data = try value.data.mapValues { try XCTUnwrap(String(data: $0.data, encoding: .utf8)) }
                return ["kind": "derived", "data": data] as [String: Any]
            default:
                return ["kind": try XCTUnwrap(kindNames[ObjectIdentifier(type(of: attribute))])]
            }
        }

        try replay("timers") { input in
            let attributes = try (input["attributes"] as! [[String: Any]]).map(decode)
            let isSecretChat = input["secret"] as! Bool
            let peerTimeout = input["peerTimeout"] as? Int32
            func outgoing(_ requested: [MessageAttribute], peerTimeout: Int32?) -> [MessageAttribute] {
                return outgoingMessageAttributes(requestedAttributes: requested, isSecretChat: isSecretChat, peerAutoremoveTimeout: peerTimeout)
            }
            func resend(_ stored: [MessageAttribute]) -> [MessageAttribute?] {
                return stored.map { resentMessageRequestedAttribute($0, isSecretChat: isSecretChat) }
            }

            switch input["operation"] as! String {
            case "outgoing":
                return try outgoing(attributes, peerTimeout: peerTimeout).map { try encode($0) }
            case "resend":
                return try resend(attributes).map(encode)
            case "roundTrip":
                let stored = outgoing(attributes, peerTimeout: peerTimeout)
                let requested = resend(stored)
                let requeued = outgoing(requested.compactMap { $0 }, peerTimeout: input["currentPeerTimeout"] as? Int32)
                return [
                    "stored": try stored.map { try encode($0) },
                    "resend": try requested.map(encode),
                    "requeued": try requeued.map { try encode($0) }
                ]
            default:
                preconditionFailure("Unexpected timer fixture operation")
            }
        }
    }
}
