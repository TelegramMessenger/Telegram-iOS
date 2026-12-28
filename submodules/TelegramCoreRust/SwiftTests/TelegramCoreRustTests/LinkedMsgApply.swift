#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func msgApplyParse(_ value: Any?) -> Any? {
    (value as? [UInt8]).flatMap { Api.parse(Buffer(data: Data($0))) }
}

private func msgApplyInt(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func msgApplyMedia(_ value: Any?, peerId: PeerId) -> [Media] {
    guard let api = msgApplyParse(value) as? Api.MessageMedia else { return [] }
    return textMediaAndExpirationTimerFromApiMedia(api, peerId).media.map { [$0] } ?? []
}

private func msgApplyMessage(_ spec: [String: Any], peerId: PeerId) -> StoreMessage {
    let namespace = Int32(msgApplyInt(spec["ns"]) ?? Int64(Namespaces.Message.Local))
    var attributes: [MessageAttribute] = []
    if let unique = msgApplyInt(spec["unique"]) {
        let bubble = ((spec["bubble"] as? [Int]) ?? []).map { ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: Int64($0)) }
        attributes.append(OutgoingMessageInfoAttribute(uniqueId: unique, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: bubble, partialReference: nil))
    }
    if spec["entities"] != nil {
        attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 1, type: .Italic)]))
    }
    if let schedule = msgApplyInt(spec["schedule"]) {
        attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(schedule), repeatPeriod: nil))
    }
    if let shortcut = spec["quick"] as? String {
        attributes.append(OutgoingQuickReplyMessageAttribute(shortcut: shortcut))
    }
    if spec["processing"] != nil {
        attributes.append(PendingProcessingMessageAttribute(approximateCompletionTime: 9))
    }
    if spec["stale"] != nil {
        attributes.append(AutoremoveTimeoutMessageAttribute(timeout: 1, countdownBeginTime: nil))
        attributes.append(ChannelMessageStateVersionAttribute(pts: 1))
    }
    if spec["rich"] != nil {
        attributes.append(RichTextMessageAttribute(instantPage: InstantPage(blocks: [.paragraph(.plain("draft"))], rawMedia: [:], isComplete: true, rtl: false, url: "", views: nil), fullInstantPage: nil))
    }
    var media = msgApplyMedia(spec["media"], peerId: peerId)
    if let local = msgApplyInt(spec["localFile"]) {
        media = [TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: local), partialReference: nil, resource: LocalFileMediaResource(fileId: local), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "a/b", size: nil, attributes: [], alternativeRepresentations: [])]
    }
    let id = MessageId(peerId: peerId, namespace: namespace, id: Int32(msgApplyInt(spec["id"])!))
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: msgApplyInt(spec["unique"]), groupingKey: msgApplyInt(spec["group"]), threadId: msgApplyInt(spec["thread"]), timestamp: Int32(msgApplyInt(spec["ts"]) ?? 50), flags: spec["incoming"] == nil ? [.Sending] : [.Incoming], tags: spec["pinned"] == nil ? [] : [.pinned], globalTags: [], localTags: [], forwardInfo: spec["forwarded"] == nil ? nil : StoreMessageForwardInfo(authorId: nil, sourceId: nil, sourceMessageId: nil, date: 3, authorSignature: "sig", psaType: nil, flags: []), authorId: PeerId(1000), text: spec["text"] as? String ?? "local", attributes: attributes, media: media)
}

private func msgApplyRow(_ message: Message) -> [Any] {
    var head = "\(message.id.namespace):\(message.id.id) ts=\(message.timestamp) flags=\(message.flags.rawValue) tags=\(message.tags.rawValue)"
    if let groupingKey = message.groupingKey {
        head += " group=\(groupingKey)"
    }
    if let threadId = message.threadId {
        head += " thread=\(threadId)"
    }
    if let forward = message.forwardInfo {
        head += " forward=\(forward.date):\(forward.authorSignature ?? "-")"
    }
    head += " \(message.text)"
    let media = message.media.map { media -> String in
        if let id = media.id {
            return "\(String(describing: type(of: media))) \(msgStoreDump(id) ?? "-")"
        }
        return String(describing: type(of: media))
    }
    return [head] + message.attributes.map { msgStoreDump($0) ?? "-" } + media
}

private func msgApplyRecent(_ transaction: Transaction, _ collection: Int32) -> String {
    transaction.getOrderedListItems(collectionId: collection).compactMap { entry in
        entry.contents.get(RecentMediaItem.self).map { msgStoreDump($0.media.fileId) ?? "-" }
    }.joined(separator: " ")
}

func observeLinkedMsgApply(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let peerId = PeerId(msgApplyInt(input["peer"])!)
    var observed: [String: Any] = [:]
    try host.withAccount { account, _ in
        try host.seedUsers([1000], in: account)
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            for value in (input["chats"] as? [Any]) ?? [] {
                if let chat = parseTelegramGroupOrChannel(chat: msgApplyParse(value) as! Api.Chat) {
                    updatePeersCustom(transaction: transaction, peers: [chat], update: { _, updated in updated })
                }
            }
            for value in (input["users"] as? [Any]) ?? [] {
                updatePeersCustom(transaction: transaction, peers: [TelegramUser(user: msgApplyParse(value) as! Api.User)], update: { _, updated in updated })
            }
            if input["filled"] != nil {
                transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
            }
            for id in (input["history"] as? [Int]) ?? [] {
                let _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(id)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 10, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(1000), text: "old \(id)", attributes: [], media: [])], location: .UpperHistoryBlock)
            }
            if let pts = msgApplyInt(input["statePts"]) {
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: PeerId(1000), state: AuthorizedAccountState.State(pts: Int32(pts), qts: 0, date: 1, seq: 1), invalidatedChannels: []))
            }
            if let pts = msgApplyInt(input["channelPts"]) {
                transaction.setPeerChatState(peerId, state: ChannelState(pts: Int32(pts), invalidatedPts: nil, synchronizedUntilMessageId: nil))
            }
            if let timeout = msgApplyInt(input["slowMode"]) {
                transaction.updatePeerCachedData(peerIds: [peerId], update: { _, _ in CachedChannelData().withUpdatedSlowModeTimeout(timeout < 0 ? nil : Int32(timeout)) })
            }
            if let packs = input["packs"] as? [Int] {
                transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: packs.map { id in
                    let collection = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: Int64(id))
                    return (collection, StickerPackCollectionInfo(id: collection, flags: [], accessHash: 0, title: "p", shortName: "p", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 0))
                })
            }
            for value in input["messages"] as! [[String: Any]] {
                let _ = transaction.addMessages([msgApplyMessage(value, peerId: peerId)], location: .Random)
            }
            return true
        })
        let specs = input["messages"] as! [[String: Any]]
        let messages = try host.first(account.postbox.transaction { transaction -> [Message] in
            specs.compactMap { spec in
                transaction.getMessage(MessageId(peerId: peerId, namespace: Int32(msgApplyInt(spec["ns"]) ?? Int64(Namespaces.Message.Local)), id: Int32(msgApplyInt(spec["id"])!)))
            }
        })
        guard messages.count == specs.count, let result = msgApplyParse(input["updates"]) as? Api.Updates else {
            observed = ["missing": messages.map { $0.id.id }, "parsed": msgApplyParse(input["updates"]) != nil]
            return
        }
        let events = Atomic<[String]>(value: [])
        let record: (PeerPendingMessageDelivered) -> Void = { event in
            _ = events.modify { $0 + ["\(event.id.namespace):\(event.id.id) silent=\(event.isSilent) processing=\(event.isPendingProcessing)"] }
        }
        let cacheKey: CachedSentMediaReferenceKey? = (input["cache"] as? String).map { $0 == "image" ? .image(hash: Data([1, 2])) : .file(hash: Data([1, 2])) }
        if input["grouped"] != nil {
            _ = try host.first(applyUpdateGroupMessages(postbox: account.postbox, stateManager: account.stateManager, messages: input["empty"] != nil ? [] : messages, result: result, pendingMessageEvents: { $0.forEach(record) }))
        } else {
            _ = try host.first(applyUpdateMessage(postbox: account.postbox, stateManager: account.stateManager, message: messages[0], cacheReferenceKey: cacheKey, result: result, accountPeerId: account.peerId, pendingMessageEvent: record))
        }
        observed = try host.first(account.postbox.transaction { transaction -> [String: Any] in
            var rows: [Any] = []
            transaction.withAllMessages(peerId: peerId) { message in
                if !message.text.hasPrefix("old ") {
                    rows.append(msgApplyRow(message))
                }
                return true
            }
            var value: [String: Any] = ["messages": rows, "events": events.with { $0 }]
            let stickers = msgApplyRecent(transaction, Namespaces.OrderedItemList.CloudRecentStickers)
            let gifs = msgApplyRecent(transaction, Namespaces.OrderedItemList.CloudRecentGifs)
            if !stickers.isEmpty {
                value["stickers"] = stickers
            }
            if !gifs.isEmpty {
                value["gifs"] = gifs
            }
            if input["packs"] != nil {
                value["packs"] = transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks).map { "\($0.0.id)" }.joined(separator: " ")
            }
            if input["slowMode"] != nil {
                value["slowModeUntil"] = (transaction.getPeerCachedData(peerId: peerId) as? CachedChannelData)?.slowModeValidUntilTimestamp.map { "\($0)" } ?? "-"
            }
            return value
        })
        if let cacheKey {
            let cached = try host.first(cachedSentMediaReference(postbox: account.postbox, key: cacheKey))
            observed["cached"] = cached.flatMap { $0.id.flatMap { msgStoreDump($0) } } ?? "-"
        }
    }
    return observed
}
#endif
