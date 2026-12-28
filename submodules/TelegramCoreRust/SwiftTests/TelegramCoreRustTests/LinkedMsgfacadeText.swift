#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func msgfacadeTextNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func msgfacadeTextInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func msgfacadeTextBool(_ value: Any?) -> Bool {
    (value as! NSNumber).boolValue
}

private func msgfacadeTextPeerId(_ value: Any?) -> PeerId {
    PeerId(msgfacadeTextInt(value))
}

private func msgfacadeTextId(_ peer: Any?, _ id: Any?) -> MessageId {
    MessageId(peerId: msgfacadeTextPeerId(peer), namespace: Namespaces.Message.Cloud, id: Int32(msgfacadeTextInt(id)))
}

private func msgfacadeTextPeer(_ id: PeerId, _ kind: String) -> Peer {
    let raw = id.id._internalGetInt64Value()
    if kind == "user" || kind == "bot" {
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: kind == "bot" ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    var flags = TelegramChannelFlags()
    if kind == "monoforum" { flags.insert(.isMonoforum) }
    return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func msgfacadeTextEnd<T, E>(_ signal: Signal<T, E>, wait: TimeInterval = 5.0, _ describe: @escaping (T) -> Any) -> [String: Any] {
    let values = Atomic<[Any]>(value: [])
    let state = Atomic<String>(value: "pending")
    let ended = XCTestExpectation(description: "ended")
    let disposable = signal.start(next: { value in
        _ = values.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = state.swap(String(describing: error))
        ended.fulfill()
    }, completed: {
        _ = state.swap("done")
        ended.fulfill()
    })
    defer { disposable.dispose() }
    _ = XCTWaiter.wait(for: [ended], timeout: wait)
    return ["values": values.with { $0 }, "end": state.with { $0 }]
}

private func msgfacadeTextNone<E>(_ signal: Signal<Never, E>, wait: TimeInterval = 5.0) -> [String: Any] {
    msgfacadeTextEnd(signal, wait: wait) { _ in NSNull() }
}

private func msgfacadeTextEntities(_ entities: [MessageTextEntity]) -> [Any] {
    entities.map { [$0.range.lowerBound, $0.range.upperBound, String(describing: $0.type)] as [Any] }
}

func observeLinkedMsgfacadeText(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, scripted in
        for (method, values) in input["replies"] as! [String: [Any]] {
            scripted.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let engine = TelegramEngine(account: account)
    for step in input["steps"] as! [[Any]] {
        let op = step[0] as! String
        switch op {
        case "peer":
            let id = msgfacadeTextPeerId(step[1])
            let kind = step[2] as! String
            _ = try host.first(account.postbox.transaction { transaction in
                transaction.updatePeersInternal([msgfacadeTextPeer(id, kind)], update: { _, updated in updated })
            })
        case "message":
            let peerId = msgfacadeTextPeerId(step[1])
            let id = msgfacadeTextId(step[1], step[2])
            let text = step[3] as! String
            _ = try host.first(account.postbox.transaction { transaction in
                _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: text, attributes: [], media: [])], location: .Random)
            })
        case "cached":
            let id = msgfacadeTextPeerId(step[1])
            let kind = step[2] as! String
            _ = try host.first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [id], update: { _, _ -> CachedPeerData? in
                    switch kind {
                    case "user":
                        return CachedUserData()
                    case "group":
                        return CachedGroupData()
                    default:
                        return CachedChannelData()
                    }
                })
            })
        case "hidden":
            let id = msgfacadeTextPeerId(step[1])
            trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                let data = transaction.getPeerCachedData(peerId: id)
                if let data = data as? CachedUserData { return data.flags.contains(.translationHidden) }
                if let data = data as? CachedGroupData { return data.flags.contains(.translationHidden) }
                if let data = data as? CachedChannelData { return data.flags.contains(.translationHidden) }
                return NSNull()
            }))
        case "toggleHidden":
            trace.append(msgfacadeTextNone(engine.messages.togglePeerMessagesTranslationHidden(peerId: msgfacadeTextPeerId(step[1]), hidden: msgfacadeTextBool(step[2])), wait: TimeInterval(msgfacadeTextInt(step[3]))))
        case "translateTexts":
            let texts = (step[1] as! [String]).map { ($0, [MessageTextEntity]()) }
            trace.append(msgfacadeTextEnd(engine.messages.translate(texts: texts, toLang: step[2] as! String, tone: TranslationTone(rawValue: step[3] as! String)!)) { value in
                value.map { [$0.0, msgfacadeTextEntities($0.1)] as [Any] }
            })
        case "translateMessages":
            trace.append(msgfacadeTextNone(engine.messages.translateMessages(messageIds: [msgfacadeTextId(step[1], step[2])], fromLang: nil, toLang: step[3] as! String, enableLocalIfPossible: false), wait: TimeInterval(msgfacadeTextInt(step[4]))))
        case "summarize":
            trace.append(msgfacadeTextNone(engine.messages.summarizeMessage(messageId: msgfacadeTextId(step[1], step[2]), translateToLang: step[3] as? String), wait: TimeInterval(msgfacadeTextInt(step[4]))))
        case "summary":
            let id = msgfacadeTextId(step[1], step[2])
            trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                let message = transaction.getMessage(id)!
                guard let value = message.attributes.compactMap({ $0 as? SummarizationMessageAttribute }).first else { return NSNull() }
                return [value.fromLang, msgfacadeTextNull(value.summary?.text), value.translated.sorted { $0.key < $1.key }.map { [$0.key, $0.value.text] }, message.text] as [Any]
            }))
        case "transcribe":
            trace.append(msgfacadeTextEnd(engine.messages.transcribeAudio(messageId: msgfacadeTextId(step[1], step[2]))) { String(describing: $0) })
        case "rate":
            trace.append(msgfacadeTextNone(engine.messages.rateAudioTranscription(messageId: msgfacadeTextId(step[1], step[2]), id: msgfacadeTextInt(step[3]), isGood: msgfacadeTextBool(step[4]))))
        case "transcription":
            let id = msgfacadeTextId(step[1], step[2])
            trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                guard let value = transaction.getMessage(id)!.attributes.compactMap({ $0 as? AudioTranscriptionMessageAttribute }).first else { return NSNull() }
                return [value.id, value.text, value.isPending, value.didRate, msgfacadeTextNull(value.error?.rawValue)] as [Any]
            }))
        case "trial":
            let value = try host.first(engine.data.get(TelegramEngine.EngineData.Item.Configuration.AudioTranscriptionTrial()))
            let cooldown: Any = value.cooldownUntilTime.map { $0 > 1_000_000_000 ? "wallClock" as Any : $0 as Any } ?? NSNull()
            trace.append([cooldown, value.remainingCount] as [Any])
        default:
            fatalError(op)
        }
    }
        for method in input["methods"] as! [String] {
            payloads[method] = scripted.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "payloads": payloads]
}
#endif
