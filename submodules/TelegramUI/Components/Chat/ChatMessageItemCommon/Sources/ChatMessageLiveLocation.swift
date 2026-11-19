import Foundation
import TelegramCore

/// The period of `message`'s live location while it is still being shared at `timestamp`, nil for a
/// static location, an ended one or one scheduled until the recipient is online. This is what the
/// map bubble shows as "live".
public func activeLiveLocationBroadcastingTimeout(message: EngineRawMessage, timestamp: Int32) -> Int32? {
    if message.timestamp == scheduleWhenOnlineTimestamp {
        return nil
    }
    for media in message.media {
        if let map = media as? TelegramMediaMap, let liveBroadcastingTimeout = map.liveBroadcastingTimeout {
            if liveBroadcastingTimeout == liveLocationIndefinitePeriod || message.timestamp + liveBroadcastingTimeout > timestamp {
                return liveBroadcastingTimeout
            }
        }
    }
    return nil
}

/// Whether `message` is a live location this device is still sharing, the rule behind the context
/// menu's "Stop Sharing Location". Only these are the messages `LiveLocationManager` broadcasts and
/// stops: the account's own, sent from this device (`.OutgoingLiveLocation`) and delivered.
public func canStopOwnLiveLocation(message: EngineRawMessage, timestamp: Int32) -> Bool {
    if message.flags.contains(.Incoming) || !message.flags.intersection([.Failed, .Unsent]).isEmpty {
        return false
    }
    if !message.localTags.contains(.OutgoingLiveLocation) {
        return false
    }
    return activeLiveLocationBroadcastingTimeout(message: message, timestamp: timestamp) != nil
}
