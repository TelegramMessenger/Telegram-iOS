#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func linkedEncodedAttribute(_ value: PostboxCoding) -> String {
    linkedHex(linkedRecord { value.encode($0) })
}

private func linkedAttributeCodec<T: MessageAttribute>(
    _ type: T.Type,
    _ extra: @escaping (T, [String: Any]) -> [String: Any] = { _, _ in [:] }
) -> LinkedCodec {
    var codec = linkedPostbox(T.self)
    codec.probe = { value, input in
        let attribute = value as! T
        var result: [String: Any] = [
            "peers": linkedDump(attribute.associatedPeerIds),
            "messages": linkedDump(attribute.associatedMessageIds),
            "media": linkedDump(attribute.associatedMediaIds)
        ]
        result.merge(extra(attribute, input)) { $1 }
        return result
    }
    return codec
}

private func linkedActionCodec<T: PendingMessageActionData>(_ type: T.Type) -> LinkedCodec {
    var codec = linkedPostbox(T.self)
    codec.probe = { value, input in
        let value = value as! T
        let others: [PendingMessageActionData] = [
            UpdateMessageReactionsAction(),
            SendStarsReactionsAction(randomId: (input["other"] as? NSNumber)?.int64Value ?? 0)
        ]
        return ["equal": others.map { value.isEqual(to: $0) }]
    }
    return codec
}

private func linkedAudioAttribute(_ value: AudioTranscriptionMessageAttribute, _ input: [String: Any]) -> [String: Any] {
    let previous = (input["previous"] as? String).map { AudioTranscriptionMessageAttribute(decoder: linkedDecoder(linkedData($0))) }
    return [
        "rated": linkedEncodedAttribute(value.withDidRate()),
        "merged": previous.map { linkedEncodedAttribute(value.merge(withPrevious: $0)) as Any } ?? NSNull()
    ]
}

private func linkedAttributeCodecs() -> [String: LinkedCodec] {
    [
        "derived": linkedAttributeCodec(DerivedDataMessageAttribute.self) { value, _ in
            ["data": value.data.keys.sorted().map { [$0, linkedHex(value.data[$0]!.data)] }]
        },
        "guest": linkedAttributeCodec(GuestChatMessageAttribute.self),
        "paidStars": linkedAttributeCodec(PaidStarsMessageAttribute.self),
        "rank": linkedAttributeCodec(ParticipantRankMessageAttribute.self),
        "quickReply": linkedAttributeCodec(OutgoingQuickReplyMessageAttribute.self),
        "reportDelivery": linkedAttributeCodec(ReportDeliveryMessageAttribute.self),
        "scheduledRepeat": linkedAttributeCodec(ScheduledRepeatAttribute.self),
        "boost": linkedAttributeCodec(BoostCountMessageAttribute.self),
        "channelVersion": linkedAttributeCodec(ChannelMessageStateVersionAttribute.self),
        "groupVersion": linkedAttributeCodec(PeerGroupMessageStateVersionAttribute.self),
        "requiresValidation": linkedAttributeCodec(ContentRequiresValidationMessageAttribute.self),
        "validation": linkedAttributeCodec(ValidationMessageAttribute.self),
        "nonPremium": linkedAttributeCodec(NonPremiumMessageAttribute.self),
        "deferredId": linkedAttributeCodec(DeferredCloudIdMessageAttribute.self),
        "embeddedStickers": linkedAttributeCodec(EmbeddedMediaStickersMessageAttribute.self),
        "emojiQuery": linkedAttributeCodec(EmojiSearchQueryMessageAttribute.self),
        "ephemeral": linkedAttributeCodec(EphemeralMessageAttribute.self),
        "ephemeralReplacement": linkedAttributeCodec(EphemeralReplacementMessageAttribute.self),
        "ephemeralOutgoing": linkedAttributeCodec(EphemeralOutgoingMessageAttribute.self) { value, _ in
            ["failed": linkedEncodedAttribute(value.withUpdatedState(.failed))]
        },
        "chatContext": linkedAttributeCodec(OutgoingChatContextResultMessageAttribute.self),
        "contentInfo": linkedAttributeCodec(OutgoingContentInfoMessageAttribute.self) { value, _ in
            [
                "disabled": value.flags.contains(.disableLinkPreviews),
                "cleared": linkedEncodedAttribute(value.withUpdatedFlags(OutgoingContentInfoFlags()))
            ]
        },
        "messageInfo": linkedAttributeCodec(OutgoingMessageInfoAttribute.self) { value, _ in
            [
                "transformed": value.flags.contains(.transformedMedia),
                "updated": [
                    linkedEncodedAttribute(value.withUpdatedFlags(OutgoingMessageInfoFlags())),
                    linkedEncodedAttribute(value.withSendErrorCode("E")),
                    linkedEncodedAttribute(value.withUpdatedAcknowledged(true))
                ]
            ]
        },
        "schedule": linkedAttributeCodec(OutgoingScheduleInfoMessageAttribute.self) { value, _ in
            [
                "updated": [
                    linkedEncodedAttribute(value.withUpdatedScheduleTime(scheduleWhenOnlineTimestamp)),
                    linkedEncodedAttribute(value.withUpdatedRepeatPeriod(nil))
                ]
            ]
        },
        "processing": linkedAttributeCodec(PendingProcessingMessageAttribute.self),
        "restricted": linkedAttributeCodec(RestrictedContentMessageAttribute.self),
        "session": linkedAttributeCodec(AuthSessionInfoAttribute.self),
        "audio": linkedAttributeCodec(AudioTranscriptionMessageAttribute.self, linkedAudioAttribute),
        "textEntities": linkedAttributeCodec(TextEntitiesMessageAttribute.self),
        "inlineBot": linkedAttributeCodec(InlineBotMessageAttribute.self),
        "businessBot": linkedAttributeCodec(InlineBusinessBotMessageAttribute.self),
        "sourceReference": linkedAttributeCodec(SourceReferenceMessageAttribute.self),
        "sourceAuthor": linkedAttributeCodec(SourceAuthorInfoMessageAttribute.self),
        "quotedReply": linkedAttributeCodec(QuotedReplyMessageAttribute.self),
        "updateReactions": linkedActionCodec(UpdateMessageReactionsAction.self),
        "sendStars": linkedActionCodec(SendStarsReactionsAction.self),
        "loggedOut": linkedCodable(LoggedOutAccountAttribute.self),
        "environment": linkedCodable(AccountEnvironmentAttribute.self)
    ]
}

private func linkedQuotedHeader(_ hex: String, _ isQuote: Bool) -> Any {
    guard let header = Api.parse(Buffer(data: linkedData(hex))) as? Api.MessageFwdHeader else {
        return NSNull()
    }
    return linkedEncodedAttribute(QuotedReplyMessageAttribute(apiHeader: header, quote: nil, isQuote: isQuote))
}

func observeLinkedCodecAttributes(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    if let header = input["header"] as? String {
        return linkedQuotedHeader(header, input["isQuote"] as! Bool)
    }
    return try linkedCodecRun(input, linkedAttributeCodecs())
}
#endif
