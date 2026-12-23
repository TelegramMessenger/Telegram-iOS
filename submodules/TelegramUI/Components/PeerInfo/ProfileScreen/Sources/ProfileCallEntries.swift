import Foundation
import TelegramCore
import ProfileModel

/// The calls card's entries from the messages a Recent Calls open passes (`.calls`), with today's
/// `stringForCallType` rules (`ItemListCallListItem`): a call ended by a dropped connection is cancelled only if it never
/// connected; missed and busy are missed when incoming and cancelled when outgoing; a group call declined is cancelled,
/// one never joined after 30 s is missed.
func profileCallEntries(_ messages: [EngineMessage], now: Int32 = Int32(Date().timeIntervalSince1970)) -> [ProfileCallEntry] {
    var result: [ProfileCallEntry] = []
    for message in messages {
        let incoming = message.flags.contains(.Incoming)
        for media in message.media {
            guard let action = media as? TelegramMediaAction else {
                continue
            }
            switch action.action {
            case let .phoneCall(_, discardReason, duration, isVideo):
                let connected = (duration ?? 0) > 0
                var kind: ProfileCallKind?
                if let discardReason {
                    switch discardReason {
                    case .disconnect:
                        if !connected {
                            kind = .cancelled
                        }
                    case .missed, .busy:
                        kind = incoming ? .missed : .cancelled
                    case .hangup:
                        break
                    }
                }
                result.append(ProfileCallEntry(timestamp: message.timestamp, kind: kind ?? (incoming ? .incoming : .outgoing), isVideo: isVideo, isConference: false))
            case let .conferenceCall(conferenceCall):
                let kind: ProfileCallKind
                if conferenceCall.flags.contains(.isMissed) {
                    kind = .cancelled
                } else if conferenceCall.duration == nil && message.timestamp < now - 30 {
                    kind = .missed
                } else {
                    kind = incoming ? .incoming : .outgoing
                }
                result.append(ProfileCallEntry(timestamp: message.timestamp, kind: kind, isVideo: false, isConference: true))
            default:
                break
            }
        }
    }
    return result
}
