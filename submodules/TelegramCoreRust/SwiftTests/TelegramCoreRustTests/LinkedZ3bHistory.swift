#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z3bHistPeerId(_ raw: [Int64]) -> PeerId {
    PeerId(namespace: ._internalFromInt32Value(Int32(raw[0])), id: ._internalFromInt64Value(raw[1]))
}

private func z3bHistChannel(_ id: PeerId, member: Bool) -> TelegramChannel {
    TelegramChannel(
        id: id,
        accessHash: .personal(id.id._internalGetInt64Value() + 2000),
        title: "Ch",
        username: nil,
        photo: [],
        creationDate: 1,
        version: 1,
        participationStatus: member ? .member : .left,
        info: .broadcast(.init(flags: [])),
        flags: [],
        restrictionInfo: nil,
        adminRights: nil,
        bannedRights: nil,
        defaultBannedRights: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        emojiStatus: nil,
        approximateBoostLevel: nil,
        subscriptionUntilDate: nil,
        verificationIconFileId: nil,
        sendPaidMessageStars: nil,
        linkedMonoforumId: nil,
        linkedCommunityId: nil
    )
}

private func z3bHistAnchorString(_ anchor: MessageHistoryAnchor?) -> Any {
    switch anchor {
    case nil: return NSNull()
    case .none?: return "none"
    case let .id(id)?: return Int(id)
    }
}

private func z3bHistReadState(_ state: PeerReadState?) -> Any {
    switch state {
    case nil: return NSNull()
    case let .idBased(inId, outId, knownId, count, marked)?:
        return ["id", Int(inId), Int(outId), Int(knownId), Int(count), marked] as [Any]
    case let .indexBased(inIdx, outIdx, count, marked)?:
        return ["index", Int(inIdx.id.id), Int(outIdx.id.id), Int(count), marked] as [Any]
    }
}

private func z3bHistDecision(_ decision: ProvedFillDecision) -> String {
    switch decision {
    case .guarded: return "guarded"
    case .raced: return "raced"
    case .stale: return "stale"
    case .applied: return "applied"
    }
}

private func z3bHistStoreMessage(peerId: PeerId, id: Int32, timestamp: Int32, text: String, media: [Media] = []) -> StoreMessage {
    StoreMessage(
        id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id),
        customStableId: nil,
        globallyUniqueId: nil,
        groupingKey: nil,
        threadId: nil,
        timestamp: timestamp,
        flags: [],
        tags: [],
        globalTags: [],
        localTags: [],
        forwardInfo: nil,
        authorId: peerId,
        text: text,
        attributes: [],
        media: media
    )
}

private func z3bHistStickerFile(id: Int64, packId: Int64, packHash: Int64) -> TelegramMediaFile {
    TelegramMediaFile(
        fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id),
        partialReference: nil,
        resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 100, size: 64, fileReference: Data([1, 2]), fileName: "s.webp"),
        previewRepresentations: [],
        videoThumbnails: [],
        immediateThumbnailData: nil,
        mimeType: "image/webp",
        size: 64,
        attributes: [.Sticker(displayText: "x", packReference: .id(id: packId, accessHash: packHash), maskData: nil)],
        alternativeRepresentations: []
    )
}

func observeLinkedZ3bHistory(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let op = input["op"] as! String
    switch op {
    case "accumulated_peers":
        let userId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(11))
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(22))
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(33))
        var older = AccumulatedPeers()
        older.users[userId] = .userEmpty(.init(id: 11))
        older.chats[groupId] = .chat(.init(flags: 0, id: 22, title: "FullGroup", photo: .chatPhotoEmpty, participantsCount: 2, date: 1, version: 1, migratedTo: nil, adminRights: nil, defaultBannedRights: nil))
        older.chats[channelId] = .chatEmpty(.init(id: 33))
        var newer = AccumulatedPeers()
        newer.users[userId] = .user(.init(flags: 1 << 20, flags2: 0, id: 11, accessHash: 1, firstName: "MinU", lastName: nil, username: nil, phone: nil, photo: nil, status: nil, botInfoVersion: nil, restrictionReason: nil, botInlinePlaceholder: nil, langCode: nil, emojiStatus: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, botActiveUsers: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedCommunityId: nil))
        newer.chats[groupId] = .channel(.init(flags: 1 << 12, flags2: 0, id: 22, accessHash: 2, title: "MinOverGroup", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
        newer.chats[channelId] = .channel(.init(flags: 1 << 12, flags2: 0, id: 33, accessHash: 3, title: "MinOverEmpty", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
        let merged = older.unionKeepingFullCopies(with: newer)
        let userKept: String
        if case let .user(u) = merged.users[userId] { userKept = u.firstName ?? "" } else { userKept = "empty" }
        let groupKept: String
        if case let .chat(c) = merged.chats[groupId] { groupKept = c.title } else { groupKept = "other" }
        let channelKept: String
        if case let .channel(c) = merged.chats[channelId] { channelKept = c.title } else { channelKept = "other" }
        return ["user": userKept, "group": groupKept, "channel": channelKept]

    case "around_hole_empty":
        let range = aroundHoleFillRange(anchorId: 10, ids: [], totalCount: nil, offsetIdOffset: nil, inexact: false)
        return range == nil

    case "forum_channel_state":
        var deletedMediaCount = 0
        var remainingExists = true
        try host.withAccount { account, _ in
            let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(44))
            let msgId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 5)
            _ = try host.first(account.postbox.transaction { tx -> Void in
                _ = InternalAccountState.addMessages(transaction: tx, messages: [z3bHistStoreMessage(peerId: peerId, id: 5, timestamp: 100, text: "hi")], location: .Random)
                InternalAccountState.deleteMessages(transaction: tx, ids: [msgId], forEachMedia: { _ in deletedMediaCount += 1 })
                remainingExists = tx.getMessage(msgId) != nil
            })
            InternalAccountState.invalidateChannelState(peerId: peerId)
        }
        return ["remaining": remainingExists, "media": deletedMediaCount]

    case "history_anchors":
        var out: [String: Any] = [:]
        try host.withAccount { account, _ in
            let ch1 = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(101))
            let ch2 = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(102))
            let ch3 = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(103))
            let ch4 = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(104))
            _ = try host.first(account.postbox.transaction { tx -> Void in
                tx.setPeerChatState(ch1, state: ChannelState(pts: 5, invalidatedPts: nil, synchronizedUntilMessageId: 10))
                setHistoryAnchor(transaction: tx, peerId: ch1, anchor: .id(50))
                setHistoryAnchorFromDialogTop(transaction: tx, peerId: ch1, topMessageId: 20)
                out["fromDialogTopKept"] = z3bHistAnchorString(historyAnchor(transaction: tx, peerId: ch1))
                out["fromDialogTopMirror"] = Int((tx.getPeerChatState(ch1) as? ChannelState)?.synchronizedUntilMessageId ?? -1)

                setHistoryAnchor(transaction: tx, peerId: ch2, anchor: .id(60))
                setNewChannelStateFromDialogTop(transaction: tx, peerId: ch2, pts: 9, topMessageId: 25)
                out["newStateKept"] = z3bHistAnchorString(historyAnchor(transaction: tx, peerId: ch2))
                out["newStateMirror"] = Int((tx.getPeerChatState(ch2) as? ChannelState)?.synchronizedUntilMessageId ?? -1)

                tx.setPeerChatState(ch3, state: ChannelState(pts: 3, invalidatedPts: nil, synchronizedUntilMessageId: 42))
                out["initialFromState"] = z3bHistAnchorString(initialMessageHistoryAnchor(transaction: tx, peerId: ch3, namespace: Namespaces.Message.Cloud))
                out["storedHigherMirror"] = z3bHistAnchorString(storedMessageHistoryAnchor(transaction: tx, peerId: ch3, anchor: .id(10)))

                _ = tx.addMessages([z3bHistStoreMessage(peerId: ch4, id: 30, timestamp: 100, text: "a")], location: .Random)
                tx.addHole(peerId: ch4, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 30 ... 35)
                out["initialHoledAtTop"] = z3bHistAnchorString(initialMessageHistoryAnchor(transaction: tx, peerId: ch4, namespace: Namespaces.Message.Cloud))
                tx.closeHistoryRange(peerId: ch4, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 20 ... (Int32.max - 1))
                tx.addHole(peerId: ch4, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 10)
                out["initialHoleBelowTop"] = z3bHistAnchorString(initialMessageHistoryAnchor(transaction: tx, peerId: ch4, namespace: Namespaces.Message.Cloud))
            })
        }
        return out

    case "foreign_feed_mark":
        var movedBefore = false
        var movedAfter = false
        try host.withAccount { account, _ in
            let mark = try host.first(account.postbox.transaction { tx -> ForeignFeedMark in
                ForeignFeedMark(transaction: tx, peerId: nil)
            })
            movedBefore = try host.first(account.postbox.transaction { tx -> Bool in
                mark.moved(transaction: tx, peerId: nil)
            })
            let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!)
            let second = try host.first(openPostbox(
                basePath: account.basePath + "/postbox",
                seedConfiguration: telegramPostboxSeedConfiguration,
                encryptionParameters: encryption,
                timestampForAbsoluteTimeBasedOperations: 7200,
                isMainProcess: false,
                isTemporary: false,
                isReadOnly: false,
                useCopy: false,
                useCaches: false,
                removeDatabaseOnError: false
            ) |> mapToSignal { result -> Signal<Postbox, NoError> in
                if case let .postbox(pb) = result { return .single(pb) }
                return .complete()
            })
            _ = try host.first(second.transaction { tx -> Void in
                tx.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: nil, hash: 1)))
            })
            movedAfter = try host.first(account.postbox.transaction { tx -> Bool in
                mark.moved(transaction: tx, peerId: nil)
            })
            _ = try? host.first(second.transaction { _ in true })
        }
        return ["before": movedBefore, "after": movedAfter]

    case "read_states_and_merge":
        let ch = z3bHistChannel(PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(55)), member: true)
        let openState = channelReadStateOnOpenOutsideChatList(peer: ch)
        let localState: PeerReadState = .idBased(maxIncomingReadId: 10, maxOutgoingReadId: 5, maxKnownId: 10, count: 0, markedUnread: false)
        let idx = MessageIndex(id: MessageId(peerId: ch.id, namespace: Namespaces.Message.Cloud, id: 5), timestamp: 100)
        let nonIdServer = readStateKeepingLocalMark(local: localState, server: .indexBased(maxIncomingReadIndex: idx, maxOutgoingReadIndex: idx, count: 1, markedUnread: false))

        let fullImg = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 7), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let paidFull = TelegramMediaPaidContent(amount: 50, extendedMedia: [.full(media: fullImg)])
        let paidPreview = TelegramMediaPaidContent(amount: 50, extendedMedia: [.preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)])
        let msgId = MessageId(peerId: ch.id, namespace: Namespaces.Message.Cloud, id: 8)
        let prevMsg = Message(stableId: 1, stableVersion: 0, id: msgId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "t", attributes: [], media: [paidFull], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let updatedStore = z3bHistStoreMessage(peerId: ch.id, id: 8, timestamp: 100, text: "t", media: [paidPreview])
        let merged = mergedServerMessageUpdate(previous: prevMsg, updated: updatedStore)
        var keptFull = false
        if let pc = merged.media.first as? TelegramMediaPaidContent, case .full = pc.extendedMedia.first {
            keptFull = true
        }

        let author = host.fixtureUser(99)
        let oldWidget = TelegramMediaWidget(width: 100, height: 100, payload: Data([1]), publicData: nil, publicDataHash: nil, widgetId: 77)
        let newWidget = TelegramMediaWidget(width: 100, height: 100, payload: Data([1]), publicData: Data([2]), publicDataHash: 9, widgetId: 77)
        let fwd = MessageForwardInfo(author: author, source: nil, sourceMessageId: nil, date: 500, authorSignature: "sig", psaType: nil, flags: [])
        let widgetMsg = Message(stableId: 2, stableVersion: 0, id: msgId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: fwd, author: nil, text: "", attributes: [], media: [oldWidget], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let replaced = storeMessageReplacingWidget(widgetMsg, widget: newWidget)

        let killswitchNil = provedHistoryWritesKillswitchSet(appConfiguration: AppConfiguration(data: nil, hash: 0))
        return [
            "openState": z3bHistReadState(openState),
            "nonIdServer": z3bHistReadState(nonIdServer),
            "keptPaidFull": keptFull,
            "replacedFwdDate": Int(replaced.forwardInfo?.date ?? -1),
            "replacedFwdSig": replaced.forwardInfo?.authorSignature ?? "",
            "killswitchNil": killswitchNil
        ]

    case "proved_writes":
        var topCount = -1
        var resetCount = -1
        try host.withAccount { account, _ in
            let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(7))
            let userId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(8))
            _ = try host.first(account.postbox.transaction { tx -> Void in
                let tops = provedDialogTopsRead(transaction: tx, tops: [secretId: 5], newStates: [])
                topCount = tops.count
                let view = SyncCoreWritesResetView(anchor: nil, newest: nil, above: [])
                let reset = ProvedResetChats(views: [userId: view], args: [:])
                resetCount = reset.chats.count
            })
        }
        return [
            "guarded": z3bHistDecision(provedFillDecision(.guarded)),
            "stale": z3bHistDecision(provedFillDecision(.stale(steps: []))),
            "topCount": topCount,
            "resetCount": resetCount
        ]

    case "reset_state_testing":
        var rootHolesAfter = -1
        var archiveHolesAfter = -1
        try host.withAccount { account, _ in
            let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(12))
            _ = try host.first(account.postbox.transaction { tx -> Void in
                let holeIdx = MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: ._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: 500)
                tx.addChatListHole(groupId: .root, hole: ChatListHole(index: holeIdx))
                tx.addChatListHole(groupId: .group(1), hole: ChatListHole(index: holeIdx))
            })
            let chats = FetchedChatList(
                chatPeerIds: [],
                peers: AccumulatedPeers(),
                notificationSettings: [:],
                ttlPeriods: [secretId: .known(nil)],
                viewForumAsMessages: [:],
                readStates: [:],
                mentionTagSummaries: [:],
                reactionTagSummaries: [:],
                pollVoteTagSummaries: [:],
                channelStates: [:],
                storeMessages: [],
                topMessageIds: [:],
                lowerNonPinnedIndex: nil,
                pinnedItemIds: [],
                folderSummaries: [:],
                peerGroupIds: [:],
                threadInfos: [:],
                inputStates: []
            )
            let followUps = DisposableSet()
            _ = try host.terminal(_internal_writeAccountResetForTesting(
                postbox: account.postbox,
                network: account.network,
                accountPeerId: account.peerId,
                pts: 10,
                keepsHigherStoredPts: false,
                chats: chats,
                pinnedWriteMark: 0,
                followUps: followUps
            ))
            followUps.dispose()
            _ = try host.first(account.postbox.transaction { tx -> Void in
                rootHolesAfter = tx.allChatListHoles(groupId: .root).count
                archiveHolesAfter = tx.allChatListHoles(groupId: .group(1)).count
            })
        }
        return ["rootHoles": rootHolesAfter, "archiveHoles": archiveHolesAfter]

    case "reindex_and_autosave_and_sticker":
        var autosaveZero = false
        var stickerResult = ""
        try host.withAccount { account, engine in
            _ = try host.first(account.postbox.transaction { tx -> Void in
                reindexUnreadCountersIfNeeded(transaction: tx)
            })
            _ = try host.first(account.postbox.transaction { tx -> Void in
                reindexUnreadCountersIfNeeded(transaction: tx)
            })
            let emptyDecoded = SynchronizeAutosaveItemOperation(decoder: PostboxDecoder(buffer: MemoryBuffer()))
            autosaveZero = emptyDecoded.messageId.id == 0 && emptyDecoded.mediaId.id == 0

            let packId: Int64 = 700
            let packHash: Int64 = 701
            let otherFile = z3bHistStickerFile(id: 100, packId: packId, packHash: packHash)
            let targetFile = z3bHistStickerFile(id: 200, packId: packId, packHash: packHash)
            _ = try host.first(account.postbox.transaction { tx -> Void in
                let info = StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: packId), flags: [], accessHash: packHash, title: "P", shortName: "p", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 1, count: 1)
                let item = StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 100), file: otherFile, indexKeys: [])
                tx.replaceItemCollectionItems(collectionId: info.id, items: [item])
            })
            engine.enqueue("messages.getStickerSet", [.value(wireWords(0xd3f924eb))])
            let done = host.expectation(description: "sticker")
            let sub = addSavedStickerWithResult(postbox: account.postbox, network: account.network, file: targetFile).start(error: { err in
                stickerResult = err == .notFound ? "notFound" : "generic"
                done.fulfill()
            }, completed: {
                stickerResult = "completed"
                done.fulfill()
            })
            defer { sub.dispose() }
            host.wait(for: [done], timeout: 20)
        }
        return ["autosaveZero": autosaveZero, "sticker": stickerResult]

    case "difference_chain_log":
        var lines: [String] = []
        let prevTags = Logger.shared.tapTags
        let prevTap = Logger.shared.tap
        Logger.shared.tapTags = ["State"]
        Logger.shared.tap = { _, msg in lines.append(msg) }
        defer {
            Logger.shared.tapTags = prevTags
            Logger.shared.tap = prevTap
        }
        var log = DifferenceChainLog(startPts: 10, startTime: CFAbsoluteTimeGetCurrent())
        log.noteRequest(pts: 10)
        log.noteTooLong(replyPts: 50)
        log.logEnd(endPts: nil)
        let prefix = lines.first.flatMap { line -> String? in
            if let range = line.range(of: ", ", options: .backwards) {
                return String(line[..<range.lowerBound])
            }
            return line
        } ?? ""
        let hasSecondsSuffix = lines.first?.hasSuffix(" s") ?? false
        return [
            "tooLongCount": log.tooLongCount,
            "tooLongGapPts": Int(log.tooLongGapPts),
            "prefix": prefix,
            "hasSecondsSuffix": hasSecondsSuffix
        ]

    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
