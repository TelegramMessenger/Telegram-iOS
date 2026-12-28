#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias TapFields = [String: Any]

private func tapRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func tapField<T>(_ input: TapFields, _ key: String) throws -> T {
    try tapRequire(input[key] as? T)
}

private func tapNull<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func tapId(_ input: TapFields) throws -> MessageId {
    MessageId(peerId: PeerId(try tapField(input, "peer") as Int64),
        namespace: input["local"] as? Bool == true ? Namespaces.Message.Local : Namespaces.Message.Cloud,
        id: try tapField(input, "id"))
}

private func tapValue(_ raw: Any) throws -> MessageReaction.Reaction {
    if let text = raw as? String {
        return text == "stars" ? .stars : .builtin(text)
    }
    return .custom(try tapRequire(raw as? Int64))
}

private func tapName(_ value: MessageReaction.Reaction) -> Any {
    switch value {
    case let .builtin(text): return text
    case let .custom(fileId): return fileId
    case .stars: return "stars"
    }
}

private func tapFile(_ id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
        resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 1, size: 32, fileReference: nil, fileName: nil),
        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
        mimeType: "image/png", size: 32, attributes: [], alternativeRepresentations: [])
}

private func tapUpdate(_ raw: TapFields) throws -> UpdateMessageReaction {
    switch try tapValue(try tapRequire(raw["v"])) {
    case let .builtin(text): return .builtin(text)
    case let .custom(fileId): return .custom(fileId: fileId, file: raw["file"] as? Bool == true ? tapFile(fileId) : nil)
    case .stars: return .stars
    }
}

private func tapPrivacy(_ raw: Any?) throws -> TelegramPaidReactionPrivacy? {
    guard let raw else { return nil }
    if let peer = raw as? Int64 { return .peer(PeerId(peer)) }
    switch raw as? String {
    case "default": return .default
    case "anonymous": return .anonymous
    default: throw CocoaError(.featureUnsupported)
    }
}

private func tapPrivacyName(_ value: TelegramPaidReactionPrivacy) -> Any {
    switch value {
    case .default: return "default"
    case .anonymous: return "anonymous"
    case let .peer(peerId): return peerId.toInt64()
    }
}

private func tapAttributes(_ input: TapFields) throws -> [MessageAttribute] {
    var result: [MessageAttribute] = []
    if let values = input["reactions"] as? [[Any]] {
        let reactions = try values.map { fields in
            MessageReaction(value: try tapValue(fields[0]), count: try tapRequire(fields[1] as? Int32), chosenOrder: fields[2] as? Int)
        }
        let recent = try (input["recent"] as? [[Any]] ?? []).map { fields in
            ReactionsMessageAttribute.RecentPeer(value: try tapValue(fields[1]), isLarge: false, isUnseen: false, isMy: false,
                peerId: PeerId(try tapRequire(fields[0] as? Int64)), timestamp: fields[2] as? Int32)
        }
        result.append(ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: reactions, recentPeers: recent, topPeers: []))
    }
    return result
}

private func tapStored(_ message: Message) -> Any {
    let pending = message.attributes.compactMap { $0 as? PendingReactionsMessageAttribute }.map { attribute -> Any in
        ["values": attribute.reactions.map { [tapName($0.value), tapNull($0.sendAsPeerId?.toInt64())] as [Any] },
            "large": attribute.isLarge, "recent": attribute.storeAsRecentlyUsed, "tags": attribute.isTags] as TapFields
    }
    let stars = message.attributes.compactMap { $0 as? PendingStarsReactionsMessageAttribute }.map { attribute -> Any in
        [tapNull(attribute.accountPeerId?.toInt64()), attribute.count, tapPrivacyName(attribute.privacy)] as [Any]
    }
    let reactions = message.reactionsAttribute.map { attribute -> Any in
        attribute.reactions.map { [tapName($0.value), $0.count, tapNull($0.chosenOrder)] as [Any] }
    }
    return ["pending": pending, "stars": stars, "reactions": tapNull(reactions)] as TapFields
}

private func tapState(_ state: EngineMessageReactionListContext.State) -> Any {
    ["own": state.hasOutgoingReaction, "total": state.totalCount, "more": state.canLoadMore,
        "items": state.items.map { item -> [Any] in
            [item.peer.id.toInt64(), tapNull(item.reaction.map(tapName)), tapNull(item.timestamp), item.timestampIsReaction]
        }] as TapFields
}

private func tapWait(_ ready: () throws -> Bool, each: () -> Void = {}) throws -> Bool {
    let deadline = Date().addingTimeInterval(25)
    while true {
        if try ready() { return true }
        if Date() >= deadline { return false }
        each()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
}

private func tapAction(_ input: TapFields) throws -> PendingMessageActionType {
    switch try tapField(input, "type") as String {
    case "update": return .updateReaction
    case "stars": return .sendStarsReaction
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedViewingReactions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [TapFields] = try tapField(input, "steps")
    let replies: [String: [Any]] = try tapField(input, "replies")
    let methods: [String] = try tapField(input, "methods")
    var result: TapFields = [:]
    try host.withAccount { account, engine in
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try tapRequire(value as? [UInt8])))
            })
        }
        var workers: [String: Disposable] = [:]
        var contexts: [EngineMessageReactionListContext] = []
        defer {
            for worker in workers.values {
                worker.dispose()
            }
        }
        let transaction: (@escaping (Transaction) throws -> Any) throws -> Any = { body in
            let wrapped: Signal<Result<Any, Error>, NoError> = account.postbox.transaction { transaction in
                Result { try body(transaction) }
            }
            return try host.first(wrapped).get()
        }
        let actionExists: (TapFields) throws -> Bool = { step in
            let id = try tapId(step)
            let type = try tapAction(step)
            return try tapRequire(transaction { $0.getPendingMessageAction(type: type, id: id) != nil } as? Bool)
        }
        let force: (TapFields) throws -> Void = { step in
            let _ = _internal_forceSendPendingSendStarsReaction(account: account, messageId: try tapId(step)).start()
        }
        let trace: [Any] = try steps.map { step -> Any in
            let operation: String = try tapField(step, "op")
            switch operation {
            case "peers":
                let premium: Bool = try tapField(step, "premium")
                let users: [Int64] = try tapField(step, "users")
                let hidden: [Int64] = step["noHash"] as? [Int64] ?? []
                let me = TelegramUser(id: account.peerId, accessHash: .personal(1), firstName: "Me", lastName: nil, username: nil, phone: nil,
                    photo: [], botInfo: nil, restrictionInfo: nil, flags: premium ? [.isPremium] : [], emojiStatus: nil, usernames: [],
                    storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                    subscriberCount: nil, verificationIconFileId: nil)
                let others = users.map { host.fixtureUser($0) as Peer }
                let bare = hidden.map { id -> Peer in
                    TelegramUser(id: PeerId(id), accessHash: nil, firstName: "Hidden", lastName: nil, username: nil, phone: nil,
                        photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                        storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                        subscriberCount: nil, verificationIconFileId: nil)
                }
                return try transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [me] + others + bare, update: { _, updated in updated })
                    return NSNull()
                }
            case "limit":
                let data = try tapRequire(JSON(dictionary: ["reactions_user_max_premium": try tapField(step, "premium") as Int]))
                return try transaction { transaction in
                    transaction.updatePreferencesEntry(key: PreferencesKeys.appConfiguration) { _ in
                        PreferencesEntry(AppConfiguration(data: data, hash: 1))
                    }
                    return NSNull()
                }
            case "message":
                let id = try tapId(step)
                let attributes = try tapAttributes(step)
                let forward = (step["forwardedFrom"] as? Int64).map { author in
                    StoreMessageForwardInfo(authorId: PeerId(author), sourceId: nil, sourceMessageId: nil, date: 55, authorSignature: nil, psaType: nil, flags: [])
                }
                return try transaction { transaction in
                    let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                        timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: nil,
                        text: "Tap", attributes: attributes, media: [])
                    _ = transaction.addMessages([message], location: .UpperHistoryBlock)
                    return NSNull()
                }
            case "react":
                let id = try tapId(step)
                let values: [TapFields] = try tapField(step, "values")
                let signal = updateMessageReactionsInteractively(account: account, messageIds: [id], reactions: try values.map(tapUpdate),
                    isLarge: try tapField(step, "large"), storeAsRecentlyUsed: try tapField(step, "recent"), add: try tapField(step, "add"))
                return try host.terminal(signal)
            case "row":
                let id = try tapId(step)
                return try transaction { transaction in
                    tapNull(transaction.getMessage(id).map(tapStored))
                }
            case "forward":
                let id = try tapId(step)
                return try transaction { transaction in
                    let info = transaction.getMessage(id)?.forwardInfo
                    return tapNull(info.map { [tapNull($0.author?.id.toInt64()), $0.date] as [Any] })
                }
            case "recentList":
                return try transaction { transaction in
                    try transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentReactions).map { item -> Any in
                        let recent = try tapRequire(item.contents.get(RecentReactionItem.self))
                        switch recent.content {
                        case let .builtin(text): return text
                        case let .custom(file): return file.fileId.id
                        case .stars: return "stars"
                        }
                    }
                }
            case "media":
                let file = MediaId(namespace: Namespaces.Media.CloudFile, id: try tapField(step, "file"))
                return try transaction { transaction in
                    transaction.getMedia(file) != nil
                }
            case "queue":
                let signal = _internal_sendStarsReactionsInteractively(account: account, messageId: try tapId(step),
                    count: try tapField(step, "count"), privacy: try tapPrivacy(step["privacy"]))
                return tapPrivacyName(try host.first(signal))
            case "foreign":
                let id = try tapId(step)
                let type = try tapAction(step)
                return try transaction { transaction in
                    transaction.setPendingMessageAction(type: type, id: id, action: ConsumePersonalMessageAction())
                    return NSNull()
                }
            case "pend":
                let id = try tapId(step)
                return try transaction { transaction in
                    transaction.setPendingMessageAction(type: .updateReaction, id: id, action: UpdateMessageReactionsAction())
                    return NSNull()
                }
            case "forgetPeer":
                let id = try tapId(step)
                return try transaction { transaction in
                    transaction.setPendingMessageAction(type: .updateReaction, id: id, action: UpdateMessageReactionsAction())
                    return transaction.getPeer(id.peerId) == nil
                }
            case "start":
                let kind: String = try tapField(step, "type")
                let worker = kind == "stars"
                    ? managedApplyPendingMessageStarsReactionsActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager)
                    : managedApplyPendingMessageReactionsActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager)
                workers[kind] = worker.start()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                return try transaction { _ in NSNull() }
            case "stop":
                let kind: String = try tapField(step, "type")
                workers.removeValue(forKey: kind)?.dispose()
                return NSNull()
            case "force":
                try force(step)
                return NSNull()
            case "forceUntil":
                let method: String = try tapField(step, "method")
                let count: Int = try tapField(step, "count")
                var failure: Error?
                let reached = try tapWait({ engine.payloads(method).count >= count }, each: {
                    do { try force(step) } catch { failure = error }
                })
                if let failure { throw failure }
                return reached
            case "forceCleared":
                var failure: Error?
                let reached = try tapWait({ try !actionExists(step) }, each: {
                    do { try force(step) } catch { failure = error }
                })
                if let failure { throw failure }
                return reached
            case "awaitCount":
                let method: String = try tapField(step, "method")
                let count: Int = try tapField(step, "count")
                return try tapWait({ engine.payloads(method).count >= count })
            case "awaitCleared":
                return try tapWait({ try !actionExists(step) })
            case "settle":
                let method: String = try tapField(step, "method")
                let count: Int = try tapField(step, "count")
                _ = try tapWait({ engine.payloads(method).count >= count })
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                return engine.payloads(method).count
            case "pendThenDelete":
                let id = try tapId(step)
                let key = PostboxViewKey.pendingMessageActions(type: .updateReaction)
                let deleted = Atomic<Bool>(value: false)
                let observer = account.postbox.combinedView(keys: [key]).start(next: { view in
                    let entries = (view.views[key] as? PendingMessageActionsView)?.entries ?? []
                    guard entries.contains(where: { $0.id == id }), !deleted.swap(true) else { return }
                    let _ = account.postbox.transaction { $0.deleteMessages([id], forEachMedia: { _ in }) }.start()
                })
                defer { observer.dispose() }
                _ = try transaction { transaction in
                    transaction.setPendingMessageAction(type: .updateReaction, id: id, action: UpdateMessageReactionsAction())
                    return NSNull()
                }
                _ = try tapWait({ try tapRequire(transaction { $0.getMessage(id) == nil } as? Bool) })
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                let method: String = try tapField(step, "method")
                return engine.payloads(method).count
            case "forceThenDelete":
                let id = try tapId(step)
                _ = try transaction { transaction in
                    account.stateManager.forceSendPendingStarsReaction(messageId: id)
                    Thread.sleep(forTimeInterval: 0.5)
                    transaction.deleteMessages([id], forEachMedia: { _ in })
                    return NSNull()
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                let method: String = try tapField(step, "method")
                return engine.payloads(method).count
            case "action":
                return try actionExists(step)
            case "list":
                let id = try tapId(step)
                let reaction = try step["reaction"].map(tapValue)
                let stamps = try (step["read"] as? [[Any]]).map { rows -> MessageReadStats in
                    var timestamps: [PeerId: Int32] = [:]
                    var peers: [EnginePeer] = []
                    for row in rows {
                        let peerId = PeerId(try tapRequire(row[0] as? Int64))
                        timestamps[peerId] = try tapRequire(row[1] as? Int32)
                        peers.append(EnginePeer(host.fixtureUser(try tapRequire(row[0] as? Int64))))
                    }
                    return MessageReadStats(reactionCount: 0, peers: peers, readTimestamps: timestamps)
                }
                let message = try tapRequire(transaction { transaction in
                    tapNull(transaction.getMessage(id).map(EngineMessage.init))
                } as? EngineMessage)
                let initial = EngineMessageReactionListContext.State(message: message, readStats: stamps, reaction: reaction)
                let again = EngineMessageReactionListContext.State(message: message, readStats: stamps, reaction: reaction)
                let bare = EngineMessageReactionListContext.State(message: message, readStats: nil, reaction: reaction)
                return ["state": tapState(initial), "same": initial == again, "sameWithoutRead": initial == bare] as TapFields
            case "items":
                let rows: [[Any]] = try tapField(step, "items")
                let items = try rows.map { row in
                    EngineMessageReactionListContext.Item(peer: EnginePeer(host.fixtureUser(try tapRequire(row[0] as? Int64))),
                        reaction: try tapValue(row[1]), timestamp: row[2] as? Int32, timestampIsReaction: try tapRequire(row[3] as? Bool))
                }
                return items.map { $0 == items[0] }
            case "pages":
                let id = try tapId(step)
                let message = try tapRequire(transaction { transaction in
                    tapNull(transaction.getMessage(id).map(EngineMessage.init))
                } as? EngineMessage)
                let context = EngineMessageReactionListContext(account: account, message: message, readStats: nil, reaction: nil)
                contexts.append(context)
                context.loadMore()
                context.loadMore()
                let method: String = try tapField(step, "method")
                let requested = try tapWait({ !engine.payloads(method).isEmpty })
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                return [requested, engine.payloads(method).count] as [Any]
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { [UInt8]($0) } as Any) })
    }
    return result
}
#endif
