import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func facadeImageId(_ id: Int64) -> MediaId {
    MediaId(namespace: Namespaces.Media.CloudImage, id: id)
}

private func facadeImage(_ id: Int64) -> TelegramMediaImage {
    TelegramMediaImage(imageId: facadeImageId(id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func facadeStory(_ id: Int32, _ time: Int32, _ mediaId: Int64, mine: Bool = false, close: Bool = false, live: Bool = false, reactions: [MessageReaction.Reaction] = []) throws -> StoryItemsTableEntry {
    let media: EngineMedia = live ? .liveStream(TelegramMediaLiveStream(call: .init(id: mediaId, accessHash: 111), kind: .rtc)) : .image(facadeImage(mediaId))
    let frame = MediaArea.Coordinates(x: 20, y: 40, width: 10, height: 5, rotation: 0, cornerRadius: nil)
    let areas = reactions.map { MediaArea.reaction(coordinates: frame, reaction: $0, flags: []) }
    let story = EngineStoryItem(id: id, timestamp: time, expirationTimestamp: 2100000000, media: media,
        alternativeMediaList: [.image(facadeImage(mediaId + 10000))], mediaAreas: areas, text: "Story", entities: [], views: nil,
        privacy: nil, isPinned: true, isExpired: false, isPublic: false, isPending: false, isCloseFriends: close, isContacts: false,
        isSelectedContacts: false, isForwardingDisabled: true, isEdited: false, isMy: mine, myReaction: nil,
        forwardInfo: nil, music: nil, author: nil, folderIds: [7])
    let entry = try XCTUnwrap(CodableEntry(Stories.StoredItem.item(story.asStoryItem())))
    return StoryItemsTableEntry(value: entry, id: id, expirationTimestamp: 2100000000, isCloseFriends: close, isLiveStream: live)
}

private func facadePlaceholder(_ id: Int32, _ time: Int32) throws -> StoryItemsTableEntry {
    let placeholder = Stories.Placeholder(id: id, timestamp: time, expirationTimestamp: 2100000000, isCloseFriends: true, isLiveItem: false)
    let entry = try XCTUnwrap(CodableEntry(Stories.StoredItem.placeholder(placeholder)))
    return StoryItemsTableEntry(value: entry, id: id, expirationTimestamp: 2100000000, isCloseFriends: true, isLiveStream: false)
}

private func facadePending(_ id: Int32, _ target: Stories.PendingTarget, _ time: Int32, upload: StoryUploadInfo? = nil) -> Stories.PendingItem {
    Stories.PendingItem(target: target, stableId: id, timestamp: time, media: facadeImage(Int64(id)), mediaAreas: [], text: "Local",
        entities: [], embeddedStickers: [], pin: false, privacy: .init(base: .contacts, additionallyIncludePeers: []),
        isForwardingDisabled: false, period: 86400, randomId: Int64(id), forwardInfo: nil, folders: [], music: nil, uploadInfo: upload)
}

private func facadeText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func facadeId(_ peer: Int64, _ id: Int32, namespace: Int32 = Namespaces.Message.Cloud) -> MessageId {
    MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
}

final class MessageFacadeEdgesContracts: OfflineAccountCase {
    private func installFeed(_ account: Account, rows: [PeerId: [StoryItemsTableEntry]], read: [PeerId: Int32], pending: [Stories.PendingItem] = [], hidden: [Int64] = [], premium: [Int64] = [], additional: [Int64] = []) throws {
        let peers = Set(rows.keys.map { $0.toInt64() } + additional + [1000]).map { id in
            fixtureUser(id).withUpdatedStoriesHidden(hidden.contains(id)).withUpdatedFlags(premium.contains(id) ? [.isPremium] : [])
        }
        let visible = Stories.SubscriptionsState(opaqueState: "next", refreshId: 27, hasMore: true)
        let archived = Stories.SubscriptionsState(opaqueState: "last", refreshId: 28, hasMore: false)
        _ = try first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated })
            for (id, items) in rows { tx.setStoryItems(peerId: id, items: items) }
            for (id, max) in read { tx.setPeerStoryState(peerId: id, state: Stories.PeerState(maxReadId: max).postboxRepresentation) }
            tx.setLocalStoryState(state: CodableEntry(Stories.LocalState(items: pending)))
            let ids = Array(rows.keys) + [PeerId(9999)]
            tx.replaceAllStorySubscriptions(key: .filtered, state: CodableEntry(visible), peerIds: ids)
            tx.replaceAllStorySubscriptions(key: .hidden, state: CodableEntry(archived), peerIds: ids)
        })
    }

    @MainActor
    func testSubscriptionBootstrapDistinguishesMissingAccountAndUninitializedCursor() throws {
        try withAccount { account, _ in
            let messages = TelegramEngine(account: account).messages
            let missing = try first(messages.storySubscriptions(isHidden: false))
            XCTAssertNil(missing.accountItem)
            XCTAssertNil(missing.hasMoreToken)
            XCTAssertTrue(missing.items.isEmpty)
            XCTAssertTrue(try first(messages.preloadStorySubscriptions(isHidden: false, preferHighQuality: .single(true))).isEmpty)
            try seedUsers([1000], in: account)
            let empty = try first(messages.storySubscriptions(isHidden: false))
            XCTAssertEqual(empty.hasMoreToken, "")
            let owner = try XCTUnwrap(empty.accountItem)
            XCTAssertEqual(owner.peer.id, account.peerId)
            XCTAssertFalse(owner.hasUnseen)
            XCTAssertFalse(owner.hasPending)
            XCTAssertEqual(owner.storyCount, 0)
            XCTAssertEqual(owner.lastTimestamp, 0)
            XCTAssertFalse(try first(messages.peerStoriesAreReady(id: account.peerId, minId: 0)))
        }
    }

    @MainActor
    func testSubscriptionsCountOwnerPlaceholdersAndPendingUploadsAndFilterHiddenAndUnresolvedPeers() throws {
        try withAccount { account, _ in
            let messages = TelegramEngine(account: account).messages
            let rows: [PeerId: [StoryItemsTableEntry]] = [
                account.peerId: [try facadeStory(8, 108, 708, mine: true, close: true, live: true), try facadePlaceholder(9, 109)],
                PeerId(41): [try facadeStory(5, 205, 405), try facadeStory(6, 206, 406, close: true), try facadePlaceholder(7, 207)],
                PeerId(42): [try facadeStory(10, 210, 410, live: true)],
                PeerId(43): [try facadeStory(12, 212, 412, close: true)],
                PeerId(44): []
            ]
            let pending = [
                facadePending(1, .myStories, 400), facadePending(2, .myStories, 401),
                facadePending(3, .peer(PeerId(41)), 501), facadePending(4, .peer(PeerId(41)), 450),
                facadePending(5, .peer(PeerId(45)), 600), facadePending(6, .peer(PeerId(46)), 601),
                facadePending(7, .peer(PeerId(47)), 602), facadePending(8, .botPreview(id: PeerId(44), language: nil), 603)
            ]
            try installFeed(account, rows: rows, read: [account.peerId: 7, PeerId(41): 5, PeerId(42): 10],
                pending: pending, hidden: [42, 46], additional: [45, 46])
            let feed = try first(messages.storySubscriptions(isHidden: false))
            XCTAssertEqual(feed.hasMoreToken, "next_27")
            let owner = try XCTUnwrap(feed.accountItem)
            XCTAssertEqual(owner.peer.id, account.peerId)
            XCTAssertTrue(owner.hasUnseen && owner.hasUnseenCloseFriends && owner.hasPending && owner.hasLiveItems)
            XCTAssertEqual(owner.storyCount, 4)
            XCTAssertEqual(owner.unseenCount, 2)
            XCTAssertEqual(owner.lastTimestamp, 109)
            XCTAssertEqual(feed.items.map { $0.peer.id }, [PeerId(41), PeerId(45), PeerId(43)])
            let firstPeer = try XCTUnwrap(feed.items.first)
            XCTAssertEqual(firstPeer.storyCount, 3)
            XCTAssertEqual(firstPeer.unseenCount, 1)
            XCTAssertTrue(firstPeer.hasUnseen && firstPeer.hasUnseenCloseFriends && firstPeer.hasPending)
            XCTAssertEqual(firstPeer.lastTimestamp, 501)
            let local = try XCTUnwrap(feed.items.first { $0.peer.id == PeerId(45) })
            XCTAssertTrue(local.hasPending)
            XCTAssertEqual(local.storyCount, 0)
            XCTAssertEqual(local.lastTimestamp, 0)
            XCTAssertEqual(feed.items.last?.hasUnseen, false)
            let hidden = try first(messages.storySubscriptions(isHidden: true))
            XCTAssertNil(hidden.hasMoreToken)
            XCTAssertEqual(hidden.items.map { $0.peer.id }, [PeerId(42), PeerId(46)])
            XCTAssertEqual(hidden.items.first?.hasLiveItems, true)
            XCTAssertEqual(hidden.items.first?.unseenCount, 0)
            XCTAssertEqual(hidden.items.last?.hasPending, true)
            XCTAssertTrue(try first(messages.peerStoriesAreReady(id: PeerId(41), minId: 7)))
            XCTAssertFalse(try first(messages.peerStoriesAreReady(id: PeerId(41), minId: 8)))
        }
    }

    @MainActor
    func testFeedAndPreloadOrderServicePremiumTimestampAndPeerIdWithinUnreadBucket() throws {
        try withAccount { account, _ in
            let messages = TelegramEngine(account: account).messages
            let peers: [Int64] = [41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 777000]
            let dates: [Int32] = [100, 300, 300, 50, 900, 200, 190, 180, 170, 160, 150, 10]
            var rows: [PeerId: [StoryItemsTableEntry]] = [:]
            var read: [PeerId: Int32] = [:]
            for (id, time) in zip(peers, dates) {
                rows[PeerId(id)] = [try facadeStory(11, time, id)]
                read[PeerId(id)] = id == 45 ? 11 : 10
            }
            try installFeed(account, rows: rows, read: read, premium: [44, 45])
            let feed = try first(messages.storySubscriptions(isHidden: false))
            let expected: [Int64] = [777000, 44, 42, 43, 46, 47, 48, 49, 50, 51, 41, 45]
            XCTAssertEqual(feed.items.map { $0.peer.id.toInt64() }, expected)
            XCTAssertTrue(feed.items.dropLast().allSatisfy { $0.hasUnseen })
            XCTAssertEqual(feed.items.last?.hasUnseen, false)
            let preload = try first(messages.preloadStorySubscriptions(isHidden: false, preferHighQuality: .single(true)))
            XCTAssertEqual(preload.count, 10)
            for (position, id) in expected.prefix(10).enumerated() {
                let record = try XCTUnwrap(preload[facadeImageId(id)])
                XCTAssertEqual(record.priority, .top(position: position))
                XCTAssertEqual(record.storyId, 11)
                XCTAssertEqual(record.peer, .user(id: id, accessHash: id + 1000))
                XCTAssertEqual(record.media.id, facadeImageId(id))
            }
            XCTAssertNil(preload[facadeImageId(41)])
            XCTAssertNil(preload[facadeImageId(45)])
        }
    }

    @MainActor
    func testPreloadUsesFirstUnreadStoryOriginalCacheKeyAndOrderedUniqueReactions() throws {
        try withAccount { account, _ in
            let messages = TelegramEngine(account: account).messages
            let reactions: [MessageReaction.Reaction] = [.builtin("🔥"), .custom(99), .builtin("🔥"), .stars]
            let rows: [PeerId: [StoryItemsTableEntry]] = [
                PeerId(41): [try facadeStory(1, 101, 401), try facadeStory(2, 102, 402, reactions: reactions), try facadeStory(3, 103, 403)],
                PeerId(42): [try facadeStory(4, 204, 504), try facadeStory(5, 205, 505)],
                PeerId(43): [try facadePlaceholder(6, 306), try facadeStory(7, 307, 607)],
                account.peerId: [try facadeStory(8, 408, 708, mine: true)]
            ]
            try installFeed(account, rows: rows, read: [PeerId(41): 1, PeerId(42): 5, PeerId(43): 5, account.peerId: 8])
            let low = try first(messages.preloadStorySubscriptions(isHidden: false, preferHighQuality: .single(false)))
            XCTAssertEqual(Set(low.keys), Set([facadeImageId(402), facadeImageId(504), facadeImageId(708)]))
            let next = try XCTUnwrap(low[facadeImageId(402)])
            XCTAssertEqual(next.storyId, 2)
            XCTAssertEqual(next.priority, .top(position: 0))
            XCTAssertEqual(next.media.id, facadeImageId(10402))
            XCTAssertEqual(next.reactions, [.builtin("🔥"), .custom(99), .stars])
            XCTAssertEqual(low[facadeImageId(504)]?.media.id, facadeImageId(10504))
            XCTAssertEqual(low[facadeImageId(708)]?.media.id, facadeImageId(708))
            let high = try first(messages.preloadStorySubscriptions(isHidden: false, preferHighQuality: .single(true)))
            XCTAssertEqual(high[facadeImageId(402)]?.media.id, facadeImageId(402))
            XCTAssertEqual(high[facadeImageId(504)]?.storyId, 4)
            XCTAssertEqual(high[facadeImageId(708)]?.priority, .top(position: 1))
        }
    }

    @MainActor
    func testSupplementaryAccountCancellationRenumbersOnlyTheAffectedUploadGroup() throws {
        try withAccount { account, _ in
            let messages = TelegramEngine(account: account).messages
            var items = (0..<3).map { index in
                facadePending(Int32(index + 1), .myStories, 300, upload: .init(groupingId: 9, index: Int32(index), total: 3))
            }
            items.append(facadePending(4, .myStories, 400, upload: .init(groupingId: 10, index: 0, total: 1)))
            try installFeed(account, rows: [:], read: [:], pending: items)
            XCTAssertTrue(try terminal(messages.allStoriesUploadEvents()))
            XCTAssertNil(messages.lookUpPendingStoryIdMapping(peerId: account.peerId, stableId: 2))
            XCTAssertTrue(try first(messages.allStoriesUploadProgress()).isEmpty)
            XCTAssertTrue(try first(messages.pendingStoryUploads()).isEmpty)
            XCTAssertTrue(try first(messages.pendingStoryUploadStatuses()).isEmpty)
            XCTAssertEqual(try first(messages.storyUploadProgress(stableId: 2)), 0)
            messages.cancelStoryUpload(stableId: 2)
            let feed = try first(messages.storySubscriptions(isHidden: false) |> filter { $0.accountItem?.storyCount == 3 })
            XCTAssertEqual(feed.accountItem?.hasPending, true)
            let remaining = try XCTUnwrap(try first(account.postbox.transaction { $0.getLocalStoryState()?.get(Stories.LocalState.self)?.items }))
            XCTAssertEqual(remaining.map { $0.stableId }, [1, 3, 4])
            XCTAssertEqual(remaining.compactMap { $0.uploadInfo }, [
                .init(groupingId: 9, index: 0, total: 2), .init(groupingId: 9, index: 1, total: 2), .init(groupingId: 10, index: 0, total: 1)
            ])
        }
    }

    @MainActor
    func testRefreshStoryViewsFiltersNonOwnersAndInvalidIdsAndCommitsInRequestOrder() throws {
        try withAccount { account, network in
            let messages = TelegramEngine(account: account).messages
            try installFeed(account, rows: [account.peerId: [try facadeStory(4, 104, 404, mine: true), try facadeStory(7, 107, 407, mine: true)]], read: [:], additional: [41])
            let method = "stories.getStoriesViews"
            let a = wireWords(0x1f68f201, 0, 33)
            let b = wireWords(0x1f68f201, 0, 44)
            network.enqueue(method, [.value(wireWords(0xde9eed1d) + wireVector([a, b]) + wireVector([])), .error("DENIED")])
            XCTAssertTrue(try terminal(messages.refreshStoryViews(peerId: PeerId(41), ids: [7])))
            XCTAssertTrue(try terminal(messages.refreshStoryViews(peerId: account.peerId, ids: [0, -2])))
            XCTAssertTrue(network.payloads(method).isEmpty)
            for _ in 0..<2 {
                XCTAssertTrue(try terminal(messages.refreshStoryViews(peerId: account.peerId, ids: [0, 7, -2, 4, 7])))
                let counts = try first(account.postbox.transaction { tx -> [Int] in
                    let rows = tx.getStoryItems(peerId: account.peerId).sorted { $0.id < $1.id }
                    let entries = rows.map { Optional($0.value) } + rows.map { tx.getStory(id: StoryId(peerId: account.peerId, id: $0.id)) }
                    return entries.compactMap { entry in
                        guard case let .item(item)? = entry?.get(Stories.StoredItem.self) else { return nil }
                        return item.views?.seenCount
                    }
                })
                XCTAssertEqual(counts, [44, 33, 44, 33])
            }
            let request = wireWords(0x28e16cc8, 0xdde8a54c) + wireLong(1000) + wireLong(2000) + wireVector([wireWords(7), wireWords(4)])
            let expected: [Data] = [request, request]
            XCTAssertEqual(network.payloads(method), expected)
        }
    }

    private func row(_ id: MessageId, attributes: [MessageAttribute], voice: Bool = false) -> StoreMessage {
        StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 700,
            flags: [.Incoming], tags: voice ? [.voiceOrInstantVideo] : [], globalTags: [], localTags: [], forwardInfo: nil,
            authorId: id.peerId, text: "Body", attributes: attributes, media: [])
    }

    private func stored(_ account: Account, _ id: MessageId) throws -> Message {
        try XCTUnwrap(try first(account.postbox.transaction { $0.getMessage(id) }))
    }

    @MainActor
    func testDerivedDataKeyUpdatesReplacementAndLocalTranscriptionPreserveOtherFields() throws {
        try withAccount { account, _ in
            try seedUsers([41], in: account)
            let messages = TelegramEngine(account: account).messages
            let id = facadeId(41, 7)
            let old = AudioTranscriptionMessageAttribute(id: 17, text: "Prior", isPending: false, didRate: true, error: nil)
            let record = row(id, attributes: [old, InvertMediaMessageAttribute()], voice: true)
            _ = try first(account.postbox.transaction { tx in _ = tx.addMessages([record], location: .UpperHistoryBlock) })
            let a = CodableEntry(data: Data([1]))
            let b = CodableEntry(data: Data([2, 3]))
            XCTAssertTrue(try terminal(messages.updateLocallyDerivedData(messageId: id, update: { data in
                XCTAssertTrue(data.isEmpty)
                return ["x": a]
            })))
            XCTAssertTrue(try terminal(messages.storeLocallyDerivedData(messageId: id, key: "y", value: b)))
            XCTAssertEqual(try stored(account, id).derivedDataAttribute?.data, ["x": a, "y": b])
            XCTAssertTrue(try terminal(messages.storeLocallyDerivedData(messageId: id, data: ["z": b])))
            XCTAssertTrue(try terminal(messages.updateLocallyDerivedData(messageId: id, update: { data in
                XCTAssertEqual(data, ["z": b])
                return ["z": a]
            })))
            XCTAssertEqual(try stored(account, id).derivedDataAttribute?.data, ["z": a])
            XCTAssertTrue(try terminal(messages.storeLocallyDerivedData(messageId: id, key: "z", value: nil)))
            XCTAssertEqual(try stored(account, id).derivedDataAttribute?.data, [:])
            XCTAssertTrue(try terminal(messages.storeLocallyTranscribedAudio(messageId: id, text: "Draft", isFinal: false, error: nil)))
            let draft = try stored(account, id).attributes.compactMap { $0 as? AudioTranscriptionMessageAttribute }
            XCTAssertEqual(draft.count, 1)
            XCTAssertEqual(draft.first?.id, 0)
            XCTAssertEqual(draft.first?.text, "Draft")
            XCTAssertEqual(draft.first?.isPending, true)
            XCTAssertEqual(draft.first?.didRate, true)
            XCTAssertTrue(try terminal(messages.storeLocallyTranscribedAudio(messageId: id, text: "Final", isFinal: true, error: .tooLong)))
            let updated = try stored(account, id)
            let final = try XCTUnwrap(updated.attributes.compactMap { $0 as? AudioTranscriptionMessageAttribute }.first)
            XCTAssertEqual(final.text, "Final")
            XCTAssertEqual(final.error, .tooLong)
            XCTAssertFalse(final.isPending)
            XCTAssertEqual(updated.text, "Body")
            XCTAssertTrue(updated.invertMedia)
            XCTAssertTrue(updated.tags.contains(.voiceOrInstantVideo))
            XCTAssertEqual(updated.timestamp, 700)
        }
    }

    @MainActor
    func testDeviceCleanupScansRootAndArchiveAndKeepsServerTranscriptionAndUnrelatedData() throws {
        try withAccount { account, _ in
            try seedUsers([41, 42, 43], in: account)
            let messages = TelegramEngine(account: account).messages
            let entry = CodableEntry(data: Data([7]))
            let data = DerivedDataMessageAttribute(data: ["device": entry, "other": entry])
            let local = AudioTranscriptionMessageAttribute(id: 0, text: "Device", isPending: false, didRate: false, error: nil)
            let server = AudioTranscriptionMessageAttribute(id: 81, text: "Server", isPending: false, didRate: false, error: nil)
            let rows = [
                row(facadeId(41, 1), attributes: [local, data], voice: true),
                row(facadeId(41, 2), attributes: [local, data]),
                row(facadeId(42, 3), attributes: [server, data], voice: true),
                row(facadeId(43, 4), attributes: [local, data], voice: true)
            ]
            _ = try first(account.postbox.transaction { tx in
                _ = tx.addMessages(rows, location: .UpperHistoryBlock)
                tx.updatePeerChatListInclusion(PeerId(41), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                tx.updatePeerChatListInclusion(PeerId(42), inclusion: .ifHasMessagesOrOneOf(groupId: .group(1), pinningIndex: nil, minTimestamp: nil))
                tx.updatePeerChatListInclusion(PeerId(43), inclusion: .notIncluded)
            })
            XCTAssertEqual(try first(messages.deleteLocallyMadeTranscriptions(derivedKeys: ["device", "device"])), 2)
            XCTAssertEqual(try first(messages.deleteLocallyMadeTranscriptions(derivedKeys: ["device"])), 0)
            let root = try stored(account, facadeId(41, 1))
            let archive = try stored(account, facadeId(42, 3))
            XCTAssertEqual(root.derivedDataAttribute?.data, ["other": entry])
            XCTAssertEqual(archive.derivedDataAttribute?.data, ["other": entry])
            XCTAssertEqual(archive.attributes.compactMap { $0 as? AudioTranscriptionMessageAttribute }.first?.id, 81)
            XCTAssertEqual(root.attributes.compactMap { $0 as? AudioTranscriptionMessageAttribute }.first?.id, 0)
            for id in [facadeId(41, 2), facadeId(43, 4)] {
                XCTAssertEqual(try stored(account, id).derivedDataAttribute?.data, ["other": entry, "device": entry])
            }
        }
    }

    @MainActor
    func testReadMetricsSplitAtOneHundredAndContinueAfterRejectedBatch() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            let messages = TelegramEngine(account: account).messages
            let method = "messages.reportReadMetrics"
            network.enqueue(method, [.error("DENIED"), .value(wireWords(0xbc799737)), .value(wireWords(0x997275b5))])
            let metrics = (1...201).map { id in
                TelegramMessageReadMetric(id: Int64(id + 9000), messageId: facadeId(41, Int32(id)), timeInViewMs: 900,
                    activeTimeInViewMs: 700, heightToViewportRatio: 1.25, seenRangeRatio: 0.8127, eventTime: nil)
            }
            XCTAssertTrue(try terminal(messages.reportPeerReadMetrics(peerId: PeerId(99), metrics: metrics)))
            XCTAssertTrue(try terminal(messages.reportPeerReadMetrics(peerId: PeerId(41), metrics: [])))
            XCTAssertTrue(try terminal(messages.reportPeerReadMetrics(peerId: PeerId(41), metrics: metrics)))
            let prefix = wireWords(0x4067c5e6, 0xdde8a54c) + wireLong(41) + wireLong(1041)
            let expected: [Data] = [1...100, 101...200, 201...201].map { range in
                prefix + wireVector(range.map { id in
                    wireWords(0xea8fc40d, UInt32(id)) + wireLong(Int64(id + 9000)) + wireWords(900, 700, 1250, 813, 0)
                })
            }
            XCTAssertEqual(network.payloads(method), expected)
        }
    }

    @MainActor
    func testSuggestedPostFlagsAndMiniAppButtonResolution() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            let messages = TelegramEngine(account: account).messages
            let method = "messages.toggleSuggestedPostApproval"
            let updates = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(10, 0)
            network.enqueue(method, [.value(updates), .error("DENIED"), .value(updates), .error("DENIED")])
            let actions: [TelegramEngine.Messages.MonoforumSuggestedPostAction] = [.approve(timestamp: nil), .approve(timestamp: 800), .reject(comment: nil), .reject(comment: "Fix")]
            for action in actions {
                XCTAssertTrue(try terminal(messages.monoforumPerformSuggestedPostAction(id: facadeId(41, 5), action: action)))
            }
            for id in [facadeId(99, 5), facadeId(41, 5, namespace: Namespaces.Message.Local)] {
                XCTAssertTrue(try terminal(messages.monoforumPerformSuggestedPostAction(id: id, action: .approve(timestamp: nil))))
            }
            let peer = wireWords(0xdde8a54c) + wireLong(41) + wireLong(1041)
            let expected: [Data] = [
                wireWords(0x8107455c, 0) + peer + wireWords(5), wireWords(0x8107455c, 1) + peer + wireWords(5, 800),
                wireWords(0x8107455c, 2) + peer + wireWords(5), wireWords(0x8107455c, 6) + peer + wireWords(5) + facadeText("Fix")
            ]
            XCTAssertEqual(network.payloads(method), expected)
            let button = wireWords(0x2f67a72f, 0) + facadeText("Open") + wireWords(0xc01a597a) + facadeText("https://example.test")
            let botMethod = "bots.getRequestedWebViewButton"
            network.enqueue(botMethod, [.value(button), .error("DENIED")])
            let result = try XCTUnwrap(try first(messages.requestMiniAppButton(peerId: PeerId(41), requestId: "req")))
            XCTAssertEqual(result.title, "Open")
            XCTAssertEqual(result.action, .openWebView(url: "https://example.test", simple: true))
            XCTAssertNil(try first(messages.requestMiniAppButton(peerId: PeerId(41), requestId: "bad")))
            XCTAssertNil(try first(messages.requestMiniAppButton(peerId: PeerId(99), requestId: "missing")))
            let input = wireWords(0xbf25b7f3, 0xf21158c6) + wireLong(41) + wireLong(1041)
            let botRequests: [Data] = [input + facadeText("req"), input + facadeText("bad")]
            XCTAssertEqual(network.payloads(botMethod), botRequests)
        }
    }

    private func richRecord(_ id: UInt32, date: UInt32 = 700, partial: Bool = false) -> Data {
        let header = wireWords(0xf901a47e, 0, 8192, id, 0x59511722) + wireLong(41) + wireWords(date)
        let block = wireWords(0x467a0766, 0x744694e0) + facadeText("Full")
        return header + facadeText("Remote") + wireWords(0xbaf39d8b, partial ? 2 : 0) + wireVector([block]) + wireVector([]) + wireVector([])
    }

    private func previewAttribute() -> RichTextMessageAttribute {
        let page = InstantPage(blocks: [.paragraph(.plain("Preview"))], media: [:], isComplete: false, rtl: false, url: "", views: nil)
        return RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)
    }

    @MainActor
    func testFullRichTextUpdatesOnlyTheFullPageAndSkipsWrongNamespacesAndMissingPeers() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            let messages = TelegramEngine(account: account).messages
            let id = facadeId(41, 18)
            let record = row(id, attributes: [previewAttribute(), InvertMediaMessageAttribute()])
            _ = try first(account.postbox.transaction { tx in _ = tx.addMessages([record], location: .Random) })
            let method = "messages.getRichMessage"
            let payload = wireVector([richRecord(18)]) + wireVector([]) + wireVector([]) + wireVector([])
            network.enqueue(method, [
                .error("DENIED"), .value(wireWords(0x74535f21, 1)), .value(wireWords(0x1d73e7ea) + payload),
                .value(wireWords(0xc776ba4e, 0, 4, 1) + payload)
            ])
            XCTAssertNil(try first(messages.requestFullRichText(id: facadeId(99, 18))))
            XCTAssertNil(try first(messages.requestFullRichText(id: facadeId(41, 18, namespace: Namespaces.Message.ScheduledCloud))))
            XCTAssertNil(try first(messages.requestFullRichText(id: id)))
            XCTAssertNil(try first(messages.requestFullRichText(id: id)))
            for _ in 0..<2 {
                let result = try XCTUnwrap(try first(messages.requestFullRichText(id: id)))
                XCTAssertEqual(result.instantPage.blocks, [.paragraph(.plain("Preview"))])
                XCTAssertFalse(result.instantPage.isComplete)
                XCTAssertEqual(result.fullInstantPage?.blocks, [.paragraph(.plain("Full"))])
                XCTAssertEqual(result.fullInstantPage?.isComplete, true)
            }
            let updated = try stored(account, id)
            XCTAssertTrue(updated.invertMedia)
            XCTAssertEqual(updated.text, "Body")
            XCTAssertEqual(updated.timestamp, 700)
            let request = wireWords(0x501569cf, 0xdde8a54c) + wireLong(41) + wireLong(1041) + wireWords(18)
            let expected: [Data] = Array(repeating: request, count: 4)
            XCTAssertEqual(network.payloads(method), expected)
        }
    }

    @MainActor
    func testScheduledRichTextRequiresCurrentStableVersionAndCompleteTimestampMatch() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            let messages = TelegramEngine(account: account).messages
            let id = facadeId(41, 19, namespace: Namespaces.Message.ScheduledCloud)
            let record = row(id, attributes: [previewAttribute()])
            _ = try first(account.postbox.transaction { tx in _ = tx.addMessages([record], location: .Random) })
            let stale = try stored(account, id)
            let replacement = row(id, attributes: [previewAttribute(), InvertMediaMessageAttribute()])
            _ = try first(account.postbox.transaction { tx in tx.updateMessage(id, update: { _ in .update(replacement) }) })
            let current = try stored(account, id)
            XCTAssertNotEqual(current.stableVersion, stale.stableVersion)
            let records = [richRecord(20), richRecord(19, date: 699), richRecord(19, partial: true), richRecord(19)]
            let response = wireWords(0x5f206716, 0, 4) + wireVector(records) + wireVector([]) + wireVector([]) + wireVector([])
            let method = "messages.getRichMessage"
            network.enqueue(method, [.value(response), .value(response)])
            try first(messages.prepareScheduledRichText([stale]))
            XCTAssertEqual(try stored(account, id).stableVersion, current.stableVersion)
            try first(messages.prepareScheduledRichText([current]))
            let full = try stored(account, id)
            let rich = try XCTUnwrap(full.attributes.compactMap { $0 as? RichTextMessageAttribute }.first)
            XCTAssertTrue(full.invertMedia)
            XCTAssertEqual(rich.instantPage.blocks, [.paragraph(.plain("Preview"))])
            XCTAssertEqual(rich.fullInstantPage?.isComplete, true)
            XCTAssertEqual(rich.fullInstantPage?.blocks, [.paragraph(.plain("Full"))])
            try first(messages.prepareScheduledRichText([full]))
            let request = wireWords(0x501569cf, 0xdde8a54c) + wireLong(41) + wireLong(1041) + wireWords(19)
            let expected: [Data] = [request, request]
            XCTAssertEqual(network.payloads(method), expected)
        }
    }
}
