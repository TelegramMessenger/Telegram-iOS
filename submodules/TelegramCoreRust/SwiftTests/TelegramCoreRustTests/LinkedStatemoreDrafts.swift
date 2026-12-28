#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func int(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func draft(_ value: Any?) throws -> Api.DraftMessage? {
    guard let bytes = value as? [NSNumber] else {
        return nil
    }
    return try XCTUnwrapped(Api.parse(TelegramApi.Buffer(data: Data(bytes.map(\.uint8Value)))) as? Api.DraftMessage)
}

private func XCTUnwrapped<T>(_ value: T?) throws -> T {
    guard let value else {
        throw CocoaError(.coderValueNotFound)
    }
    return value
}

private func optional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func describe(_ state: SynchronizeableChatInputState?) -> Any {
    guard let state else {
        return NSNull()
    }
    var reply: Any = NSNull()
    if let subject = state.replySubject {
        var quote: Any = NSNull()
        if let value = subject.quote {
            quote = [value.text, optional(value.offset), value.entities.count] as [Any]
        }
        var inner: Any = NSNull()
        if let value = subject.innerSubject {
            switch value {
            case let .todoItem(id):
                inner = ["todo", id] as [Any]
            case let .pollOption(data):
                inner = ["poll", Array(data)] as [Any]
            }
        }
        reply = [subject.messageId.peerId.toInt64(), subject.messageId.id, quote, inner] as [Any]
    }
    let content: [Any]
    switch state.content {
    case let .textEntities(text, entities):
        content = ["text", text, entities.map { [$0.range.lowerBound, $0.range.upperBound] }]
    case let .instantPage(page):
        content = ["page", page.blocks.map { block -> String in
            if case let .paragraph(value) = block, case let .plain(text) = value {
                return text
            }
            return "other"
        }]
    }
    var suggested: Any = NSNull()
    if let value = state.suggestedPost {
        suggested = [value.price.map { [$0.currency == .ton ? "ton" : "stars", $0.amount.value, $0.amount.nanos] as [Any] as Any } ?? NSNull(), optional(value.timestamp)] as [Any]
    }
    return [reply, content, state.timestamp, optional(state.messageEffectId), suggested] as [Any]
}

private func interfaceState(_ transaction: Transaction, _ peerId: PeerId, _ threadId: Int64?) -> StoredPeerChatInterfaceState? {
    if let threadId {
        return transaction.getPeerChatThreadInterfaceState(peerId, threadId: threadId)
    }
    return transaction.getPeerChatInterfaceState(peerId)
}

private func stored(_ transaction: Transaction, _ peerId: PeerId, _ threadId: Int64?) throws -> Any {
    let state = interfaceState(transaction, peerId, threadId)
    let style = transaction.getPreferencesEntry(key: PreferencesKeys.aiComposeChatStyle(peerId: peerId))?.get(AiComposeChatStyle.self)
    let styleValue: Any = style.map { [optional($0.toLanguage), $0.emojify, $0.proofread] as [Any] as Any } ?? NSNull()
    guard let state, let data = state.data else {
        return [NSNull(), styleValue] as [Any]
    }
    let decoded = try AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data)
    return [[describe(decoded.synchronizeableInputState), optional(decoded.clearedAt), optional(state.overrideChatTimestamp)] as [Any], styleValue] as [Any]
}

private func scrollFields(_ index: MessageIndex) -> [Int64] {
    [index.id.peerId.toInt64(), Int64(index.id.namespace), Int64(index.id.id), Int64(index.timestamp)]
}

private func interfaceObservation(_ transaction: Transaction, _ peerId: PeerId, _ threadId: Int64?) -> (Fields, Int32?) {
    var uploads: [Int32] = []
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.SynchronizeChatInputStates) { entry in
        uploads.append(entry.tagLocalIndex)
        return true
    }
    guard let state = interfaceState(transaction, peerId, threadId), let data = state.data,
          let decoded = try? AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data) else {
        return (["uploads": uploads], nil)
    }
    return ([
        "draft": describe(decoded.synchronizeableInputState),
        "clearedAt": optional(decoded.clearedAt),
        "overrideTimestamp": optional(state.overrideChatTimestamp),
        "opaque": optional(decoded.opaqueData.map { Array($0) }),
        "scroll": optional(decoded.historyScrollMessageIndex.map(scrollFields)),
        "storedScroll": optional(state.historyScrollMessageIndex.map(scrollFields)),
        "media": optional(decoded.mediaDraftState.map { [$0.contentType.rawValue, $0.timestamp] }),
        "uploads": uploads,
    ], decoded.clearedAt)
}

func observeLinkedStatemoreDrafts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        var clearTimestamp: Int32 = 0
        for step in input["steps"] as! [Fields] {
            let threadId = (step["thread"] as? NSNumber)?.int64Value
            let peerId = PeerId((step["peer"] as? NSNumber)?.int64Value ?? 0)
            let operation = step["op"] as! String
            let value: Any
            switch operation {
            case "parse":
                value = describe(_internal_synchronizeableChatInputState(accountPeerId: account.peerId, peerId: peerId, apiDraft: try draft(step["draft"])!))
            case "apply":
                let parsed: Api.DraftMessage?
                if let offset = step["clearOffset"] as? NSNumber {
                    parsed = .draftMessage(.init(flags: 0, replyTo: nil, message: step["text"] as! String, entities: nil, media: nil, date: clearTimestamp + offset.int32Value, effect: nil, suggestedPost: nil, richMessage: nil, aiStyle: nil))
                } else {
                    parsed = try draft(step["draft"])
                }
                _ = try host.first(account.postbox.transaction { transaction in
                    _internal_applyFetchedDialogDraft(transaction: transaction, accountPeerId: account.peerId, peerId: peerId, threadId: threadId, draft: parsed)
                })
                continue
            case "applyList":
                let entries = try (step["entries"] as! [[Any]]).map { entry in
                    (PeerId(int(entry[0])), try draft(entry[1])!)
                }
                _ = try host.first(account.postbox.transaction { transaction in
                    _internal_applyFetchedChatInputStates(transaction: transaction, accountPeerId: account.peerId, inputStates: entries)
                })
                continue
            case "local":
                let text = step["text"] as? String
                let timestamp = (step["timestamp"] as? NSNumber)?.int32Value
                let clearedAt = (step["clearedAt"] as? NSNumber)?.int32Value
                _ = try host.first(account.postbox.transaction { transaction in
                    let state = text.map { SynchronizeableChatInputState(replySubject: nil, content: .textEntities(text: $0, entities: []), timestamp: timestamp!, textSelection: nil, messageEffectId: nil, suggestedPost: nil) }
                    _internal_updateChatInputState(transaction: transaction, peerId: peerId, threadId: threadId, inputState: state, clearedAt: clearedAt)
                })
                continue
            case "state":
                value = try host.first(account.postbox.transaction { transaction -> Any in
                    (try? stored(transaction, peerId, threadId)) ?? "undecodable"
                })
            case "seedDraftChannel":
                let channel = TelegramChannel(id: peerId, accessHash: .personal(int(step["accessHash"])), title: "Fixture", username: nil, photo: [],
                    creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isForum],
                    restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
                    nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                    approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
                    linkedMonoforumId: nil, linkedCommunityId: nil)
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
                })
                engine.enqueue("messages.saveDraft", [.value(wireWords(0x997275b5))])
                continue
            case "setInterface":
                let scroll = step["scroll"] as! [Int32]
                let index = MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: scroll[0]), timestamp: scroll[1])
                let media = step["media"] as! [Int32]
                let mediaDraft = MediaDraftState(contentType: EngineChatList.MediaDraftContentType(rawValue: media[0])!, timestamp: media[1])
                let inputState = (step["text"] as? String).map {
                    SynchronizeableChatInputState(replySubject: nil, text: $0, entities: [], timestamp: Int32(int(step["timestamp"])), textSelection: nil, messageEffectId: nil, suggestedPost: nil)
                }
                let state = OpaqueChatInterfaceState(opaqueData: Data(step["opaque"] as! [UInt8]), historyScrollMessageIndex: index, mediaDraftState: mediaDraft, synchronizeableInputState: inputState)
                value = try host.terminal(TelegramEngine(account: account).peers.setOpaqueChatInterfaceState(peerId: peerId, threadId: threadId, state: state))
            case "drainClearUpload":
                value = try host.first(account.postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeChatInputStates, filterByPeerId: peerId, limit: 10)
                    |> filter { $0.entries.isEmpty && !engine.payloads("messages.saveDraft").isEmpty }
                    |> map { _ in true }
                    |> timeout(10, queue: Queue.concurrentDefaultQueue(), alternate: .single(false)))
            case "captureClear", "interface":
                let (fields, timestamp) = try host.first(account.postbox.transaction { transaction in
                    interfaceObservation(transaction, peerId, threadId)
                })
                if operation == "captureClear" {
                    clearTimestamp = timestamp ?? 0
                }
                value = fields
            case "saveDraftRequests":
                value = engine.payloads("messages.saveDraft").map { Array($0) }
            default:
                preconditionFailure()
            }
            trace.append(value)
        }
    }
    return ["trace": trace]
}
#endif
