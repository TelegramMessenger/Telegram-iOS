#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias DialFields = [String: Any]

private func dialRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func dialField<T>(_ input: DialFields, _ key: String) throws -> T {
    try dialRequire(input[key] as? T)
}

private func dialIndex(_ input: Any?, peer: PeerId) -> MessageIndex? {
    guard let value = input as? DialFields, let id = value["id"] as? Int32, let timestamp = value["time"] as? Int32 else { return nil }
    return MessageIndex(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp)
}

private func dialMessage(_ input: DialFields) throws -> StoreMessage {
    let peer = PeerId(try dialField(input, "peer") as Int64)
    let id = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: try dialField(input, "id"))
    let incoming = input["incoming"] as? Bool ?? false
    let action: TelegramMediaActionType
    if let conference = input["conference"] as? Int64 {
        action = .conferenceCall(.init(callId: conference, duration: nil, flags: [], otherParticipants: []))
    } else {
        let missed = input["missed"] as? Bool ?? false
        action = .phoneCall(callId: Int64(id.id), discardReason: missed ? .missed : nil, duration: nil,
            isVideo: input["video"] as? Bool ?? false)
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
        timestamp: try dialField(input, "time"), flags: incoming ? [.Incoming] : [], tags: [], globalTags: [.Calls],
        localTags: [], forwardInfo: nil, authorId: peer, text: "", attributes: [], media: [TelegramMediaAction(action: action)])
}

func observeLinkedViewmoreCalls(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [DialFields] = try dialField(input, "steps")
    var result: [Any] = []
    try host.withAccount { account, _ in
        let tracker = try dialRequire(account.viewTracker)
        result = try steps.map { step -> Any in
            let operation: String = try dialField(step, "op")
            switch operation {
            case "users":
                let users: [Int64] = try dialField(step, "ids")
                try host.seedUsers(users, in: account)
                return NSNull()
            case "replace":
                let rows: [DialFields] = try dialField(step, "messages")
                let messages = try rows.map(dialMessage)
                let holePeer = PeerId(try dialField(step, "peer") as Int64)
                return try host.first(account.postbox.transaction { transaction -> Any in
                    transaction.replaceGlobalMessageTagsHole(globalTags: [.Calls],
                        index: dialIndex(step["index"], peer: holePeer) ?? MessageIndex.absoluteUpperBound(),
                        with: dialIndex(step["with"], peer: holePeer), messages: messages)
                    return NSNull()
                })
            case "calls":
                let view = try host.first(tracker.callListView(type: .all, index: MessageIndex.absoluteUpperBound(), count: 20))
                return view.entries.map { entry -> Any in
                    switch entry {
                    case let .message(last, messages): return [last.id.id, messages.map { $0.id.id }] as [Any]
                    case .hole: return "hole"
                    }
                }
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return result
}
#endif
