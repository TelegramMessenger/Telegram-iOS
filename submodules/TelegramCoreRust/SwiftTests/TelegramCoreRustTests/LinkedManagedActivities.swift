#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func activityNumber(_ value: Any?) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func activityPeerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace: PeerId.Namespace
    switch fields[0] as! String {
    case "channel":
        namespace = Namespaces.Peer.CloudChannel
    case "secret":
        namespace = Namespaces.Peer.SecretChat
    default:
        namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(activityNumber(fields[1])))
}

private func activityPeer(_ value: Any) -> Peer {
    let fields = value as! [Any]
    let id = activityPeerId(value)
    let number = activityNumber(fields[1])
    switch fields[0] as! String {
    case "channel":
        let broadcast = fields[2] as! String == "broadcast"
        return TelegramChannel(id: id, accessHash: .personal(number + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5)), accessHash: number + 3000, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default:
        return TelegramUser(id: id, accessHash: .personal(number + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

private func activityPresence(_ value: Any) -> TelegramUserPresence? {
    let fields = value as! [Any]
    guard fields[0] as! String == "user", fields.count > 2 else {
        return nil
    }
    let status: UserPresenceStatus
    switch fields[2] as! String {
    case "online":
        status = .present(until: 2_000_000_000)
    case "stale":
        status = .present(until: 1000)
    case "recently":
        status = .recently(isHidden: false)
    case "lastWeek":
        status = .lastWeek(isHidden: false)
    case "lastMonth":
        status = .lastMonth(isHidden: false)
    case "none":
        status = .none
    default:
        return nil
    }
    return TelegramUserPresence(status: status, lastActivity: 0)
}

private func activityValue(_ step: [String: Any]) -> PeerInputActivity {
    let progress = Int32((step["progress"] as? NSNumber)?.intValue ?? 0)
    switch step["activity"] as! String {
    case "typing":
        return .typingText
    case "recordingVoice":
        return .recordingVoice
    case "playingGame":
        return .playingGame
    case "uploadingFile":
        return .uploadingFile(progress: progress)
    case "uploadingPhoto":
        return .uploadingPhoto(progress: progress)
    case "uploadingVideo":
        return .uploadingVideo(progress: progress)
    case "recordingInstantVideo":
        return .recordingInstantVideo
    case "uploadingInstantVideo":
        return .uploadingInstantVideo(progress: progress)
    case "speaking":
        return .speakingInGroupCall(timestamp: progress)
    case "choosingSticker":
        return .choosingSticker
    case "interacting":
        return .interactingWithEmoji(emoticon: step["emoticon"] as! String, messageId: MessageId(peerId: activityPeerId(step["peer"]!), namespace: Namespaces.Message.Cloud, id: Int32(activityNumber(step["message"]))), interaction: nil)
    default:
        return .seeingEmojiInteraction(emoticon: step["emoticon"] as! String)
    }
}

private func activitySpace(_ step: [String: Any]) -> PeerActivitySpace {
    let category: PeerActivitySpace.Category
    if let thread = step["thread"] as? NSNumber {
        category = .thread(thread.int64Value)
    } else if step["voice"] as? Bool == true {
        category = .voiceChat
    } else {
        category = .global
    }
    return PeerActivitySpace(peerId: activityPeerId(step["peer"]!), category: category)
}

func observeLinkedManagedActivities(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        let group = DispatchGroup()
        var isHeld = false
        for (method, values) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, values.map { value -> ScriptedEngine.Reply in
                if let error = value as? String {
                    return .error(error)
                }
                if let held = value as? [String: Any] {
                    group.enter()
                    isHeld = true
                    return .after(group, delay: .milliseconds(1), Data((held["held"] as! [NSNumber]).map { $0.uint8Value }))
                }
                return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        defer {
            if isHeld {
                group.leave()
            }
        }
        let peers = input["peers"] as? [Any] ?? []
        _ = try host.first(account.postbox.transaction { transaction -> Void in
            updatePeersCustom(transaction: transaction, peers: peers.map(activityPeer), update: { _, updated in updated })
            var presences: [PeerId: PeerPresence] = [:]
            for peer in peers {
                if let presence = activityPresence(peer) {
                    presences[activityPeerId(peer)] = presence
                }
            }
            transaction.updatePeerPresencesInternal(presences: presences, merge: { _, updated in updated })
        })

        let methods = input["methods"] as! [String]
        var steps: [Any] = []
        for step in input["steps"] as! [[String: Any]] {
            if step["activity"] != nil {
                account.updateLocalInputActivity(peerId: activitySpace(step), activity: activityValue(step), isPresent: step["present"] as? Bool ?? true)
            }
            if let value = step["online"] as? Bool {
                account.shouldKeepOnlinePresence.set(.single(value))
            }
            if step["release"] as? Bool == true, isHeld {
                isHeld = false
                group.leave()
            }
            if let counts = step["wait"] as? [String: Any] {
                let deadline = Date().addingTimeInterval(45.0)
                while Date() < deadline && counts.contains(where: { engine.payloads($0.key).count < Int(activityNumber($0.value)) }) {
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
            if let seconds = step["sleep"] as? NSNumber {
                Thread.sleep(forTimeInterval: seconds.doubleValue)
            }
            if step["observe"] as? Bool == true {
                var counts: [String: Int] = [:]
                for method in methods {
                    counts[method] = engine.payloads(method).count
                }
                let tasks = try host.first(account.importantTasksRunning)
                steps.append(["sent": counts, "busy": tasks.taskTypes.contains(.other)] as [String: Any])
            }
        }
        result["steps"] = steps
        var requests: [String: Any] = [:]
        for method in methods {
            requests[method] = engine.payloads(method).map { $0.map { Int($0) } }
        }
        result["requests"] = requests
    }
    return result
}
#endif
