#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedTimerCodec<T: MessageAttribute>(_ type: T.Type) -> LinkedCodec {
    var codec = linkedPostbox(T.self)
    codec.probe = { value, _ in
        let attribute = value as! T
        return linkedDump(attribute.automaticTimestampBasedAttribute.map { [Int($0.0), Int($0.1)] } as Any)
    }
    return codec
}

private func linkedTimerCodecs() -> [String: LinkedCodec] {
    [
        "autoremove": linkedTimerCodec(AutoremoveTimeoutMessageAttribute.self),
        "autoclear": linkedTimerCodec(AutoclearTimeoutMessageAttribute.self),
        "edited": linkedPostbox(EditedMessageAttribute.self)
    ]
}

private func linkedMessageAttribute(_ kind: String, _ decoder: PostboxDecoder) -> MessageAttribute {
    switch kind {
    case "autoremove":
        return AutoremoveTimeoutMessageAttribute(decoder: decoder)
    case "autoclear":
        return AutoclearTimeoutMessageAttribute(decoder: decoder)
    case "edited":
        return EditedMessageAttribute(decoder: decoder)
    case "schedule":
        return OutgoingScheduleInfoMessageAttribute(decoder: decoder)
    default:
        return ScheduledRepeatAttribute(decoder: decoder)
    }
}

private func linkedMedia(_ items: [[String]]) -> [Media] {
    items.map { item -> Media in
        let decoder = linkedDecoder(linkedData(item[1]))
        switch item[0] {
        case "image":
            return TelegramMediaImage(decoder: decoder)
        case "file":
            return TelegramMediaFile(decoder: decoder)
        default:
            return TelegramMediaDice(decoder: decoder)
        }
    }
}

private func linkedMessage(_ input: [String: Any]) -> Message {
    let attributes = (input["attributes"] as! [[String]]).map { linkedMessageAttribute($0[0], linkedDecoder(linkedData($0[1]))) }
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5))
    return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes, media: linkedMedia(input["media"] as! [[String]]), peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
}

private func linkedMessageFacts(_ message: Message) -> [String: Any] {
    [
        "edited": linkedDump(message.editedTime as Any),
        "scheduled": linkedDump(message.scheduleTime as Any),
        "repeat": linkedDump(message.scheduleRepeatPeriod as Any),
        "autoremove": linkedDump(message.autoremoveAttribute?.timeout as Any),
        "autoclear": linkedDump(message.autoclearAttribute?.timeout as Any),
        "shortest": linkedDump(message.minAutoremoveOrClearTimeout as Any),
        "secret": message.containsSecretMedia,
        "viewTimer": message.hasMediaViewTimer,
        "expiring": message.isSelfExpiring
    ]
}

func observeLinkedCodecTimers(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    if let messages = input["messages"] as? [[String: Any]] {
        return messages.map { linkedMessageFacts(linkedMessage($0)) }
    }
    if let openings = input["openings"] as? [[Any]] {
        return openings.map { opening in
            Int(mediaTimerTimeoutOnOpening(timeout: (opening[0] as! NSNumber).int32Value, mediaDuration: (opening[1] as? NSNumber)?.doubleValue))
        }
    }
    if let timers = input["viewTimers"] as? [[String: Any]] {
        return timers.map { timer in
            isMediaViewTimer(timeout: (timer["timeout"] as! NSNumber).int32Value, countdownBeginTime: (timer["countdown"] as? NSNumber)?.int32Value, media: linkedMedia(timer["media"] as! [[String]]))
        }
    }
    return try linkedCodecRun(input, linkedTimerCodecs())
}
#endif
