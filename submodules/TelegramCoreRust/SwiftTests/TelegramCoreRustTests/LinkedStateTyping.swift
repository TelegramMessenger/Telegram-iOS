#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class TypingLog {
    private let lock = NSLock()
    private var values: [Any] = []
    private var taken = 0

    func add(_ value: Any) {
        self.lock.lock()
        self.values.append(value)
        self.lock.unlock()
    }

    func pending() -> Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.values.count - self.taken
    }

    func take() -> [Any] {
        self.lock.lock()
        defer { self.lock.unlock() }
        let result = Array(self.values[self.taken...])
        self.taken = self.values.count
        return result
    }
}

private func typingPeer(_ value: Any) -> PeerId {
    return PeerId((value as! NSNumber).int64Value)
}

private func typingSpace(_ value: Any) -> PeerActivitySpace {
    let parts = value as! [Any]
    let category: PeerActivitySpace.Category
    if let thread = parts[1] as? NSNumber {
        category = .thread(thread.int64Value)
    } else if parts[1] as! String == "voice" {
        category = .voiceChat
    } else {
        category = .global
    }
    return PeerActivitySpace(peerId: typingPeer(parts[0]), category: category)
}

private func typingActivity(_ value: Any) -> PeerInputActivity {
    let parts = value as! [Any]
    let number: () -> Int32 = { (parts[1] as! NSNumber).int32Value }
    switch parts[0] as! String {
    case "typing": return .typingText
    case "file": return .uploadingFile(progress: number())
    case "voice": return .recordingVoice
    case "photo": return .uploadingPhoto(progress: number())
    case "video": return .uploadingVideo(progress: number())
    case "game": return .playingGame
    case "round": return .recordingInstantVideo
    case "uploadRound": return .uploadingInstantVideo(progress: number())
    case "speaking": return .speakingInGroupCall(timestamp: number())
    case "sticker": return .choosingSticker
    case "emoji":
        return .interactingWithEmoji(emoticon: parts[1] as! String,
            messageId: MessageId(peerId: typingPeer(parts[2]), namespace: Namespaces.Message.Cloud, id: (parts[3] as! NSNumber).int32Value),
            interaction: nil)
    default: return .seeingEmojiInteraction(emoticon: parts[1] as! String)
    }
}

private func typingAnimations(_ interaction: EmojiInteraction?) -> Any {
    guard let interaction else { return NSNull() }
    return interaction.animations.map { [$0.index, Double($0.timeOffset)] as [Any] }
}

private func typingDescribe(_ activity: PeerInputActivity) -> [Any] {
    switch activity {
    case .typingText: return ["typing"]
    case let .uploadingFile(progress): return ["file", progress]
    case .recordingVoice: return ["voice"]
    case let .uploadingPhoto(progress): return ["photo", progress]
    case let .uploadingVideo(progress): return ["video", progress]
    case .playingGame: return ["game"]
    case .recordingInstantVideo: return ["round"]
    case let .uploadingInstantVideo(progress): return ["uploadRound", progress]
    case let .speakingInGroupCall(timestamp): return ["speaking", timestamp]
    case .choosingSticker: return ["sticker"]
    case let .interactingWithEmoji(emoticon, messageId, interaction):
        return ["emoji", emoticon, messageId.peerId.toInt64(), messageId.id, typingAnimations(interaction)]
    case let .seeingEmojiInteraction(emoticon): return ["seeing", emoticon]
    }
}

private func typingRows(_ rows: [(PeerId, PeerInputActivityRecord)]) -> [Any] {
    return rows.map { [$0.0.toInt64(), typingDescribe($0.1.activity), $0.1.updateId] as [Any] }
}

private func typingSpaces(_ spaces: [PeerActivitySpace: [(PeerId, PeerInputActivityRecord)]]) -> [Any] {
    func name(_ category: PeerActivitySpace.Category) -> (Int64, Any) {
        switch category {
        case .global: return (-2, "global")
        case .voiceChat: return (-1, "voice")
        case let .thread(id): return (id, id)
        }
    }
    let keys = spaces.keys.sorted { lhs, rhs in
        if lhs.peerId != rhs.peerId {
            return lhs.peerId.toInt64() < rhs.peerId.toInt64()
        }
        return name(lhs.category).0 < name(rhs.category).0
    }
    return keys.map { [$0.peerId.toInt64(), name($0.category).1, typingRows(spaces[$0]!)] as [Any] }
}

private func typingOnQueue(_ manager: PeerInputActivityManager, _ f: @escaping (PeerInputActivityManager) -> Void) {
    let done = DispatchSemaphore(value: 0)
    manager.transaction { manager in
        f(manager)
        done.signal()
    }
    done.wait()
}

private func typingManager(_ steps: [[Any]]) throws -> [Any] {
    let manager = PeerInputActivityManager()
    let log = TypingLog()
    var disposables: [String: Disposable] = [:]
    var trace: [Any] = []
    for step in steps {
        let op = step[0] as! String
        switch op {
        case "until":
            let count = (step[1] as! NSNumber).intValue
            let deadline = Date().addingTimeInterval(30)
            while log.pending() < count && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
        case "sleep":
            Thread.sleep(forTimeInterval: (step[1] as! NSNumber).doubleValue)
        default:
            typingOnQueue(manager) { manager in
                switch op {
                case "watch":
                    let name = step[1] as! String
                    disposables[name] = manager.activities(peerId: typingSpace(step[2])).start(next: { rows in
                        log.add([name, typingRows(rows)] as [Any])
                    })
                case "watchAll":
                    let name = step[1] as! String
                    disposables[name] = manager.allActivities().start(next: { spaces in
                        log.add([name, typingSpaces(spaces)] as [Any])
                    })
                case "add":
                    manager.addActivity(chatPeerId: typingSpace(step[1]), peerId: typingPeer(step[2]), activity: typingActivity(step[3]),
                        episodeId: step.count > 4 ? (step[4] as! NSNumber).int32Value : nil)
                case "remove":
                    manager.removeActivity(chatPeerId: typingSpace(step[1]), peerId: typingPeer(step[2]), activity: typingActivity(step[3]),
                        episodeId: step.count > 4 ? (step[4] as! NSNumber).int32Value : nil)
                case "removeAll":
                    manager.removeAllActivities(chatPeerId: typingSpace(step[1]), peerId: typingPeer(step[2]))
                case "acquire":
                    disposables[step[1] as! String] = manager.acquireActivity(chatPeerId: typingSpace(step[2]), peerId: typingPeer(step[3]),
                        activity: typingActivity(step[4]))
                default:
                    disposables.removeValue(forKey: step[1] as! String)!.dispose()
                }
            }
        }
        typingOnQueue(manager) { _ in }
        trace.append(log.take())
    }
    typingOnQueue(manager) { _ in
        for disposable in disposables.values {
            disposable.dispose()
        }
    }
    return trace
}

private func typingDraftRow(_ transaction: Transaction, _ location: PeerAndThreadId) -> Any {
    guard let draft = transaction.getCurrentTypingDraft(location: location) else {
        return NSNull()
    }
    let attributes: [Any] = draft.attributes.map { attribute in
        if let attribute = attribute as? TypingDraftMessageAttribute {
            return ["draft", attribute.randomId, attribute.canStop, attribute.keepOnStop, attribute.isStopped,
                attribute.blockGroups.map { [$0.id ?? "", $0.noAnimate, $0.blockRange.lowerBound, $0.blockRange.upperBound] as [Any] }] as [Any]
        }
        if let attribute = attribute as? TextEntitiesMessageAttribute {
            return ["entities", attribute.entities.map { [$0.range.lowerBound, $0.range.upperBound] }] as [Any]
        }
        return "other"
    }
    return [draft.id, draft.authorId.toInt64(), draft.timestamp, draft.text, attributes, draft.isStopped] as [Any]
}

private func typingDrafts(_ input: [String: Any], host: OfflineAccountCase) throws -> [String: Any] {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let error = reply as? String { return .error(error) }
                return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        func perform<T>(_ f: @escaping (Transaction) -> T) throws -> T {
            return try host.first(account.postbox.transaction { f($0) })
        }
        let users = (input["users"] as! [NSNumber]).map { $0.int64Value }
        try perform { transaction in
            let peers: [Peer] = users.map { id in
                TelegramUser(id: PeerId(id), accessHash: .personal(id + 1000), firstName: "User", lastName: nil, username: nil, phone: nil,
                    photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                    nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil,
                    verificationIconFileId: nil)
            }
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, new in new })
        }
        var trace: [Any] = []
        for step in input["steps"] as! [[Any]] {
            let op = step[0] as! String
            let peerId = typingPeer(step[1])
            let threadId = (step[2] as? NSNumber)?.int64Value
            let location = PeerAndThreadId(peerId: peerId, threadId: threadId)
            let now = Int32(account.network.globalTime)
            switch op {
            case "seed":
                let spec = step[3] as! [String: Any]
                let randomId = (spec["id"] as! NSNumber).int64Value
                var attributes: [MessageAttribute] = []
                if (spec["entities"] as? Bool) == true {
                    attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 2, type: .Bold)]))
                }
                if let flags = spec["flags"] as? [Bool] {
                    attributes.append(TypingDraftMessageAttribute(randomId: randomId, canStop: flags[0], keepOnStop: flags[1], isStopped: false,
                        blockGroups: [TypingDraftBlockGroup(id: "g", noAnimate: true, blockRange: 1 ..< 3)]))
                }
                var locations: Set<PeerAndThreadId> = [location]
                if (spec["peerWide"] as? Bool) == true {
                    locations.insert(PeerAndThreadId(peerId: peerId, threadId: nil))
                }
                try perform { transaction in
                    transaction.combineTypingDrafts(locations: locations, update: { _, _ in
                        (randomId, Namespaces.Message.Cloud, threadId, peerId, 100, spec["text"] as! String, attributes, false)
                    })
                }
            case "stop":
                _ = try host.terminal(_internal_stopIncomingTypingDraft(postbox: account.postbox, network: account.network, peerId: peerId,
                    threadId: threadId))
            case "apply", "confirm":
                let randomId = (step[3] as! NSNumber).int64Value
                try perform { transaction in
                    if op == "apply" {
                        applyTypingDraftStop(transaction: transaction, peerAndThreadId: location, randomId: randomId, stoppedAt: now)
                    } else {
                        applyConfirmedTypingDraftStop(transaction: transaction, peerAndThreadId: location, randomId: randomId, stoppedAt: now)
                    }
                }
            default:
                throw CocoaError(.featureUnsupported)
            }
            let ids = (input["ids"] as! [NSNumber]).map { $0.int64Value }
            trace.append(try perform { transaction -> [Any] in
                let locations = [PeerAndThreadId(peerId: peerId, threadId: threadId), PeerAndThreadId(peerId: peerId, threadId: nil)]
                return locations.map { location -> Any in
                    let finished = ids.map { id in
                        [transaction.isTypingDraftFinished(location: location, id: id, timestamp: now),
                            transaction.isTypingDraftFinished(location: location, id: id, timestamp: now + 30)]
                    }
                    return [typingDraftRow(transaction, location), finished] as [Any]
                }
            })
        }
        result["trace"] = trace
        result["payloads"] = engine.payloads("messages.setTyping").map { Array($0) }
    }
    return result
}

func observeLinkedStateTyping(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    switch input["mode"] as! String {
    case "manager":
        return try typingManager(input["steps"] as! [[Any]])
    case "actions":
        let peerId = (input["peer"] as? NSNumber).map { PeerId($0.int64Value) }
        let activities = (input["actions"] as! [[NSNumber]]).map { bytes -> PeerInputActivity? in
            let action = Api.parse(Buffer(data: Data(bytes.map { $0.uint8Value }))) as! Api.SendMessageAction
            return PeerInputActivity(apiType: action, peerId: peerId, timestamp: 77)
        }
        let mapped = activities.map { activity -> Any in
            guard let activity else { return NSNull() }
            return [typingDescribe(activity), activity.key] as [Any]
        }
        return ["mapped": mapped, "sorted": activities.compactMap { $0 }.sorted().map { $0.key }] as [String: Any]
    case "json":
        return (input["strings"] as! [String]).map { string -> Any in
            guard let interaction = EmojiInteraction(apiDataJson: .dataJSON(.init(data: string))) else {
                return NSNull()
            }
            guard case let .dataJSON(encoded) = interaction.apiDataJson else {
                return NSNull()
            }
            return [typingAnimations(interaction), try! JSONSerialization.jsonObject(with: Data(encoded.data.utf8))] as [Any]
        }
    case "taps":
        let animations = (input["taps"] as! [[NSNumber]]).map { EmojiInteraction.Animation(index: $0[0].intValue, timeOffset: $0[1].floatValue) }
        guard case let .dataJSON(encoded) = EmojiInteraction(animations: animations).apiDataJson else {
            return NSNull()
        }
        return try JSONSerialization.jsonObject(with: Data(encoded.data.utf8))
    case "drafts":
        return try typingDrafts(input, host: host)
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
