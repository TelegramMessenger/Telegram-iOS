#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedCoded<T: Encodable>(_ value: T) throws -> String {
    linkedHex(try AdaptedPostboxEncoder().encode(value))
}

private func linkedStored(_ value: PostboxCoding) -> String {
    linkedHex(linkedRecord { value.encode($0) })
}

private func linkedSound(_ item: [Any]) -> PeerMessageSound {
    let number = (item.count > 1 ? item[1] as? NSNumber : nil) ?? 0
    switch item[0] as! String {
    case "none":
        return .none
    case "modern":
        return .bundledModern(id: number.int32Value)
    case "classic":
        return .bundledClassic(id: number.int32Value)
    case "cloud":
        return .cloud(fileId: number.int64Value)
    default:
        return .default
    }
}

private func linkedMute(_ value: Any) -> PeerMuteState {
    if let until = value as? NSNumber {
        return .muted(until: until.int32Value)
    }
    return value as? String == "unmuted" ? .unmuted : .default
}

private func linkedPeerSettings(_ value: TelegramPeerNotificationSettings) -> [String: Any] {
    var behavior: Any = NSNull()
    if case let .reset(timestamp, next) = value.behavior {
        behavior = [timestamp, linkedStored(next)] as [Any]
    }
    return [
        "behavior": behavior,
        "removed": [value.isRemovedFromTotalUnreadCount(default: false), value.isRemovedFromTotalUnreadCount(default: true)]
    ]
}

private func linkedPeer(_ item: [String]) -> Peer {
    let decoder = linkedDecoder(linkedData(item[1]))
    switch item[0] {
    case "user":
        return TelegramUser(decoder: decoder)
    case "group":
        return TelegramGroup(decoder: decoder)
    case "channel":
        return TelegramChannel(decoder: decoder)
    case "secret":
        return TelegramSecretChat(decoder: decoder)
    default:
        return TelegramCommunity(decoder: decoder)
    }
}

private func linkedSettingsCodecs() -> [String: LinkedCodec] {
    var peer = linkedPostbox(TelegramPeerNotificationSettings.self)
    peer.probe = { value, _ in linkedPeerSettings(value as! TelegramPeerNotificationSettings) }
    var global = linkedCodable(GlobalNotificationSettings.self)
    global.probe = { value, input in
        let value = value as! GlobalNotificationSettings
        let accessor = value.postboxAccessor
        return [
            "effective": try linkedCoded(value.effective),
            "included": (input["peers"] as? [[String]] ?? []).map { accessor.defaultIncludePeer(linkedPeer($0)) }
        ] as [String: Any]
    }
    var logging = linkedCodable(LoggingSettings.self)
    logging.probe = { value, _ in
        let value = value as! LoggingSettings
        return try [
            value.withUpdatedLogToFile(!value.logToFile),
            value.withUpdatedLogToConsole(!value.logToConsole),
            value.withUpdatedRedactSensitiveData(!value.redactSensitiveData)
        ].map { try linkedCoded($0) }
    }
    return [
        "peer": peer,
        "coded": linkedCodable(TelegramPeerNotificationSettings.self),
        "sound": linkedCodable(PeerMessageSound.self).probing { (value: PeerMessageSound) in linkedDump(value.id) },
        "mute": linkedCodable(PeerMuteState.self),
        "previews": linkedCodable(PeerNotificationDisplayPreviews.self),
        "story": linkedCodable(PeerStoryNotificationSettings.self),
        "reactions": linkedCodable(PeerReactionNotificationSettings.self),
        "message": linkedCodable(MessageNotificationSettings.self),
        "set": linkedCodable(GlobalNotificationSettingsSet.self),
        "global": global,
        "limits": linkedCodable(LimitsConfiguration.self),
        "logging": logging
    ]
}

private func linkedBuilt(_ item: [Any]) throws -> [String] {
    let settings = TelegramPeerNotificationSettings.defaultSettings.withUpdatedMessageSound(linkedSound(item))
    return [linkedStored(settings), try linkedCoded(settings)]
}

private func linkedDefaults() throws -> [String: Any] {
    [
        "peer": linkedStored(TelegramPeerNotificationSettings.defaultSettings),
        "message": try linkedCoded(MessageNotificationSettings.defaultSettings),
        "set": try linkedCoded(GlobalNotificationSettingsSet.defaultSettings),
        "global": try linkedCoded(GlobalNotificationSettings.defaultSettings),
        "limits": try linkedCoded(LimitsConfiguration.defaultValue),
        "logging": try linkedCoded(LoggingSettings.defaultSettings),
        "story": try linkedCoded(PeerStoryNotificationSettings.default),
        "reactions": try linkedCoded(PeerReactionNotificationSettings.default),
        "sound": try linkedCoded(defaultCloudPeerNotificationSound),
        "forever": LimitsConfiguration.timeIntervalForever
    ]
}

func observeLinkedCodecSettings(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    if let sounds = input["built"] as? [[Any]] {
        return try sounds.map(linkedBuilt)
    }
    if let ids = input["legacySounds"] as? [NSNumber] {
        return ids.map { id -> Any in
            [
                getCloudLegacySound(id: id.int64Value).map { [Int($0.id), "\($0.category)"] as [Any] } as Any? ?? NSNull(),
                CloudSoundBuiltinCategory(id: id.int64Value).map { "\($0)" } as Any? ?? NSNull()
            ]
        }
    }
    if let updates = input["updates"] as? [String: Any] {
        let value = TelegramPeerNotificationSettings(decoder: linkedDecoder(linkedData(updates["record"] as! String)))
        let previews: PeerNotificationDisplayPreviews = updates["show"] as! Bool ? .show : .hide
        let story = PeerStoryNotificationSettings(mute: .muted, hideSender: .hide, sound: .none)
        return [
            linkedStored(value.withUpdatedMuteState(linkedMute(updates["mute"]!))),
            linkedStored(value.withUpdatedDisplayPreviews(previews)),
            linkedStored(value.withUpdatedStorySettings(story))
        ]
    }
    if input["defaults"] != nil {
        return try linkedDefaults()
    }
    return try linkedCodecRun(input, linkedSettingsCodecs())
}
#endif
