import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let edgePeer = PeerId(41)
private let edgeUser = wireWords(0xf21158c6) + wireLong(41) + wireLong(1041)
private let edgeInput = wireWords(0xdde8a54c) + wireLong(41) + wireLong(1041)
private let edgeSubscriptions = "stories.getAllStories"
private let edgePoll = "stories.getPeerStories"
private let edgePreview = "bots.getPreviewInfo"
private let edgeReorder = "bots.reorderPreviewMedias"

private func edgeText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func edgePhoto(_ id: Int64) -> Data {
    var media = wireWords(0xe216eb63, 1, 0xfb197a65, 0) + wireLong(id) + wireLong(412)
    media += wireWords(0, 123) + wireVector([wireWords(0x75c78e60) + edgeText("x") + wireWords(640, 480, 7000)])
    return media + wireWords(2)
}

private func edgeStory(_ id: UInt32, _ text: String) -> Data {
    let header = wireWords(0x53a1f8f1, 0x80129, id, 100 + id, 2100000000) + edgeText(text)
    let views = wireWords(0x1f68f201, 3, 7) + wireVector([wireLong(41)]) + wireVector([])
    return header + edgePhoto(Int64(id)) + views
}

private func edgeSet(_ id: Int64, _ stories: [Data], read: UInt32? = nil) -> Data {
    var value = wireWords(0x9a35e999, read == nil ? 0 : 1, 0x59511722) + wireLong(id)
    if let read { value += wireWords(read) }
    return value + wireVector(stories)
}

private func edgePage(_ state: String, _ sets: [Data], more: Bool, active: UInt32) -> Data {
    var value = wireWords(0x6efc5e81, more ? 1 : 0, UInt32(sets.count)) + edgeText(state)
    value += wireVector(sets) + wireVector([]) + wireVector([])
    return value + wireWords(0x712e27fd, 3, active, active + 60)
}

private func edgeImage(_ id: Int64) -> TelegramMediaImage {
    TelegramMediaImage(imageId: .init(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func edgePending(_ id: Int32, _ language: String?) -> Stories.PendingItem {
    Stories.PendingItem(target: .botPreview(id: edgePeer, language: language), stableId: id, timestamp: 200,
        media: edgeImage(Int64(id)), mediaAreas: [], text: "", entities: [], embeddedStickers: [], pin: false,
        privacy: .init(base: .contacts, additionallyIncludePeers: []), isForwardingDisabled: false, period: 86400,
        randomId: Int64(id), forwardInfo: nil, folders: [], music: nil, uploadInfo: nil)
}

final class StoryContextEdgesContracts: OfflineAccountCase {
    private func subscription(_ account: Account, key: PostboxStorySubscriptionsKey, cursor: String) throws -> Stories.SubscriptionsState {
        let view = PostboxViewKey.storiesState(key: .subscriptions(key))
        return try first(account.postbox.combinedView(keys: [view]) |> mapToSignal { views -> Signal<Stories.SubscriptionsState, NoError> in
            guard let state = (views.views[view] as? StoryStatesView)?.value?.get(Stories.SubscriptionsState.self), state.opaqueState == cursor else {
                return .complete()
            }
            return .single(state)
        })
    }

    private func preview(_ context: BotPreviewStoryListContext, ids: [Int64]) throws -> StoryListContextState {
        try first(context.state |> filter { state in
            state.hasCache && !state.isLoading && state.items.compactMap { $0.storyItem.media.id?.id } == ids
        })
    }

    private func waitForReorder(_ network: ScriptedEngine, request: Data) {
        let end = Date().addingTimeInterval(3)
        while network.payloads(edgeReorder).isEmpty && Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        let expected: [Data] = [request]
        XCTAssertEqual(network.payloads(edgeReorder), expected)
    }

    @MainActor
    func testSubscriptionRefreshAndPaginationPreserveDetailedSkippedStoriesAndEarlierPeers() throws {
        try withAccount { account, network in
            try seedUsers([41, 42, 43, 1000], in: account)
            let head = edgePage("cursor-a", [edgeSet(41, [edgeStory(7, "Original")], read: 6), edgeSet(42, [])], more: true, active: 500)
            let skipped = wireWords(0xffadc913, 0, 7, 888, 2100000000)
            let tail = edgePage("cursor-b", [edgeSet(41, [skipped, edgeStory(8, "Added")], read: 7), edgeSet(43, [skipped])], more: false, active: 900)
            network.enqueue(edgeSubscriptions, [.value(head), .value(tail)])
            let context = StorySubscriptionsContext(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, isHidden: false)
            let firstPage = try subscription(account, key: .filtered, cursor: "cursor-a")
            XCTAssertTrue(firstPage.hasMore)
            context.loadMore()
            let lastPage = try subscription(account, key: .filtered, cursor: "cursor-b")
            XCTAssertFalse(lastPage.hasMore)
            let saved = try first(account.postbox.transaction { tx in
                let peers = tx.getAllStorySubscriptions(key: .filtered).peerIds
                let rows = tx.getStoryItems(peerId: edgePeer)
                let mode = _internal_getStoryConfigurationState(transaction: tx).stealthModeState
                return (peers, rows, mode, tx.getPeerStoryState(peerId: edgePeer)?.maxSeenId, tx.getPeerStoryState(peerId: PeerId(43))?.maxSeenId)
            })
            XCTAssertEqual(Set(saved.0), Set([PeerId(41), PeerId(42), PeerId(43)]))
            XCTAssertEqual(saved.1.map { $0.id }.sorted(), [7, 8])
            guard case let .item(kept)? = saved.1.first(where: { $0.id == 7 })?.value.get(Stories.StoredItem.self) else {
                return XCTFail("Skipped story lost its cached details")
            }
            XCTAssertEqual(kept.text, "Original")
            XCTAssertEqual(kept.timestamp, 107)
            XCTAssertEqual(saved.2, .init(activeUntilTimestamp: 500, cooldownUntilTimestamp: 560))
            XCTAssertEqual(saved.3, 7)
            XCTAssertEqual(saved.4, 0)
            context.loadMore()
            let expected: [Data] = [wireWords(0xeeb0d625, 0), wireWords(0xeeb0d625, 3) + edgeText("cursor-a")]
            XCTAssertEqual(network.payloads(edgeSubscriptions), expected)
        }
    }

    @MainActor
    func testHiddenSubscriptionNotModifiedKeepsRefreshIdPeersAndGlobalStealthMode() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            let original = Stories.StealthModeState(activeUntilTimestamp: 123, cooldownUntilTimestamp: 456)
            _ = try first(account.postbox.transaction { tx in
                _internal_setStoryConfigurationState(transaction: tx, state: .init(stealthModeState: original))
            })
            let head = edgePage("hidden-a", [edgeSet(41, [edgeStory(9, "Hidden")])], more: true, active: 777)
            let unchanged = wireWords(0x1158fe3e, 0) + edgeText("hidden-b") + wireWords(0x712e27fd, 0)
            network.enqueue(edgeSubscriptions, [.value(head), .value(unchanged)])
            let context = StorySubscriptionsContext(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, isHidden: true)
            let before = try subscription(account, key: .hidden, cursor: "hidden-a")
            context.loadMore()
            let after = try subscription(account, key: .hidden, cursor: "hidden-b")
            XCTAssertEqual(after.refreshId, before.refreshId)
            XCTAssertTrue(after.hasMore)
            let saved = try first(account.postbox.transaction { tx in
                (tx.getAllStorySubscriptions(key: .hidden).peerIds, tx.getAllStorySubscriptions(key: .filtered).peerIds, _internal_getStoryConfigurationState(transaction: tx).stealthModeState)
            })
            XCTAssertEqual(saved.0, [edgePeer])
            XCTAssertTrue(saved.1.isEmpty)
            XCTAssertEqual(saved.2, original)
            context.loadMore()
            let expected: [Data] = [wireWords(0xeeb0d625, 4), wireWords(0xeeb0d625, 7) + edgeText("hidden-a")]
            XCTAssertEqual(network.payloads(edgeSubscriptions), expected)
        }
    }

    @MainActor
    func testExpiringPollMapsViewsAndPlaceholdersThenTracksReadState() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            let skip = wireWords(0xffadc913, 0, 9, 109, 2100000000)
            let set = edgeSet(41, [edgeStory(8, "Friends"), skip], read: 7)
            network.enqueue(edgePoll, [.value(wireWords(0xcae68768) + set + wireVector([]) + wireVector([]))])
            let context = PeerExpiringStoryListContext(account: account, peerId: edgePeer)
            let state = try first(context.state |> filter { !$0.isLoading && $0.items.count == 2 })
            XCTAssertFalse(state.isCached)
            XCTAssertEqual(state.maxReadId, 7)
            XCTAssertTrue(state.hasUnseenCloseFriends)
            XCTAssertEqual(state.unseenCount, 2)
            XCTAssertFalse(state.hasLiveItems)
            XCTAssertTrue(state.items.contains(.placeholder(id: 9, timestamp: 109, expirationTimestamp: 2100000000)))
            guard case let .item(story)? = state.items.first(where: { $0.id == 8 }) else { return XCTFail("Missing full story") }
            XCTAssertEqual(story.text, "Friends")
            XCTAssertEqual(story.views?.seenCount, 7)
            XCTAssertEqual(story.views?.seenPeers.map { $0.id }, [edgePeer])
            XCTAssertTrue(story.isPinned)
            XCTAssertTrue(story.isCloseFriends)
            _ = try first(account.postbox.transaction { tx in
                tx.setPeerStoryState(peerId: edgePeer, state: Stories.PeerState(maxReadId: 8).postboxRepresentation)
            })
            let changed = try first(context.state |> filter { $0.maxReadId == 8 })
            XCTAssertEqual(changed.items, state.items)
            XCTAssertEqual(changed.unseenCount, 1)
            XCTAssertTrue(changed.hasUnseen)
            XCTAssertFalse(changed.hasUnseenCloseFriends)
            let expected: [Data] = [wireWords(0x2c4ada50) + edgeInput]
            XCTAssertEqual(network.payloads(edgePoll), expected)
        }
    }

    @MainActor
    func testFailedAndUnresolvedExpiringPollSettleWithoutItems() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            network.enqueue(edgePoll, [.error("PEER_ID_INVALID")])
            for peer in [edgePeer, PeerId(99)] {
                let context = PeerExpiringStoryListContext(account: account, peerId: peer)
                let state = try first(context.state |> filter { !$0.isLoading })
                XCTAssertEqual(state.items, [])
                XCTAssertEqual(state.maxReadId, 0)
                XCTAssertFalse(state.isCached)
            }
            let expected: [Data] = [wireWords(0x2c4ada50) + edgeInput]
            XCTAssertEqual(network.payloads(edgePoll), expected)
        }
    }

    @MainActor
    func testDefaultPreviewFiltersPendingLanguagesAndPersistsPartialReordersWithStableIds() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            let official = LocalizationInfo(languageCode: "es", baseLanguageCode: nil, customPluralizationCode: "es", title: "Spanish",
                localizedTitle: "Español", isOfficial: true, totalStringCount: 250, translatedStringCount: 240, platformUrl: "https://example.test/es")
            let locales = LocalizationListState(availableOfficialLocalizations: [official], availableSavedLocalizations: [])
            let cache = CachedUserData.BotPreview(items: [
                .init(media: edgeImage(81), timestamp: 123), .init(media: edgeImage(82), timestamp: 456)
            ], alternativeLanguageCodes: ["xx", "es"])
            let local = Stories.LocalState(items: [edgePending(90, nil), edgePending(91, "es"), edgePending(92, nil)])
            _ = try first(account.postbox.transaction { tx in
                tx.setPreferencesEntry(key: PreferencesKeys.localizationListState, value: PreferencesEntry(locales))
                tx.updatePeerCachedData(peerIds: [edgePeer]) { _, _ in CachedUserData().withUpdatedBotPreview(cache) }
                tx.setLocalStoryState(state: CodableEntry(local))
            })
            network.enqueue(edgeReorder, [.value(wireWords(0x997275b5))])
            let context = BotPreviewStoryListContext(account: account, engine: TelegramEngine(account: account), peerId: edgePeer, language: nil, assumeEmpty: false)
            let initial = try preview(context, ids: [92, 90, 81, 82])
            XCTAssertNil(context.language)
            XCTAssertTrue(initial.isCached)
            XCTAssertEqual(initial.totalCount, 4)
            XCTAssertEqual(initial.items.map { $0.storyItem.timestamp }, [0, 0, 123, 456])
            XCTAssertEqual(initial.items.map { $0.storyItem.isPending }, [true, true, false, false])
            XCTAssertEqual(initial.items.map { $0.id.id }, [1, 3, 4, 5])
            XCTAssertEqual(initial.availableLanguages, [.init(id: "es", name: "Spanish")])
            XCTAssertNil(initial.loadMoreToken)
            context.reorderItems(media: [edgeImage(82), edgeImage(999), TelegramMediaUnsupported()])
            let reordered = try preview(context, ids: [92, 90, 82, 81])
            XCTAssertEqual(reordered.items.map { $0.id.id }, [1, 3, 5, 4])
            let persisted = try XCTUnwrap(try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: edgePeer) as? CachedUserData)?.botPreview }))
            XCTAssertEqual(persisted.items.compactMap { $0.media.id?.id }, [82, 81])
            XCTAssertEqual(persisted.alternativeLanguageCodes, ["xx", "es"])
            _ = try first(account.postbox.transaction { $0.setLocalStoryState(state: CodableEntry(Stories.LocalState(items: []))) })
            let settled = try preview(context, ids: [82, 81])
            XCTAssertEqual(settled.items.map { $0.id.id }, [5, 4])
            XCTAssertEqual(settled.totalCount, 2)
            XCTAssertTrue(network.payloads(edgePreview).isEmpty)
            waitForReorder(network, request: wireWords(0xb627f3aa) + edgeUser + edgeText("") + wireVector([]))
        }
    }

    @MainActor
    func testLocalizedPreviewMapsMediaReordersAndMergesLiveEventsByPeerAndLanguage() throws {
        try withAccount { account, network in
            try seedUsers([41, 42], in: account)
            let records = [
                wireWords(0x23e91ba3, 100) + edgePhoto(51),
                wireWords(0x23e91ba3, 110, 0x3ded6320),
                wireWords(0x23e91ba3, 120) + edgePhoto(52)
            ]
            network.enqueue(edgePreview, [.value(wireWords(0x0ca71d64) + wireVector(records) + wireVector([edgeText("fr")]))])
            network.enqueue(edgeReorder, [.value(wireWords(0x997275b5))])
            let context = BotPreviewStoryListContext(account: account, engine: TelegramEngine(account: account), peerId: edgePeer, language: "es", assumeEmpty: false)
            let initial = try preview(context, ids: [51, 52])
            XCTAssertEqual(context.language, "es")
            XCTAssertEqual(initial.items.map { $0.id.id }, [1, 2])
            XCTAssertEqual(initial.items.map { $0.storyItem.timestamp }, [100, 120])
            XCTAssertTrue(initial.items.allSatisfy { $0.storyItem.expirationTimestamp == Int32.max && !$0.storyItem.isPending })
            XCTAssertTrue(initial.availableLanguages.isEmpty)
            XCTAssertEqual(initial.peerReference, .user(id: 41, accessHash: 1041))
            let expected: [Data] = [wireWords(0x423ab3ad) + edgeUser + edgeText("es")]
            XCTAssertEqual(network.payloads(edgePreview), expected)
            context.reorderItems(media: [initial.items[1].storyItem.media._asMedia()])
            let reordered = try preview(context, ids: [52, 51])
            XCTAssertEqual(reordered.items.map { $0.id.id }, [2, 1])
            let photo = wireWords(0xe3af4434, 0, 0x3bb3b94a) + wireLong(52) + wireLong(412) + wireWords(0)
            waitForReorder(network, request: wireWords(0xb627f3aa) + edgeUser + edgeText("es") + wireVector([photo, photo]))
            let pending = Stories.LocalState(items: [edgePending(60, "es"), edgePending(61, nil)])
            _ = try first(account.postbox.transaction { $0.setLocalStoryState(state: CodableEntry(pending)) })
            let staged = try preview(context, ids: [60, 52, 51])
            XCTAssertEqual(staged.items.map { $0.id.id }, [4, 2, 1])
            XCTAssertEqual(staged.items.map { $0.storyItem.isPending }, [true, false, false])
            let extra = CachedUserData.BotPreview.Item(media: edgeImage(53), timestamp: 150)
            let edited = CachedUserData.BotPreview.Item(media: edgeImage(52), timestamp: 140)
            let wrong = CachedUserData.BotPreview.Item(media: edgeImage(54), timestamp: 160)
            account.stateManager.injectBotPreviewUpdates(updates: [
                .added(peerId: PeerId(42), language: "es", item: wrong),
                .added(peerId: edgePeer, language: "fr", item: wrong),
                .added(peerId: edgePeer, language: "es", item: edited),
                .added(peerId: edgePeer, language: "es", item: extra)
            ])
            let updated = try preview(context, ids: [60, 53, 52, 51])
            XCTAssertEqual(updated.items.map { $0.id.id }, [4, 5, 2, 1])
            XCTAssertEqual(updated.items.map { $0.storyItem.timestamp }, [0, 150, 140, 100])
            let remove = try XCTUnwrap(edgeImage(52).id)
            account.stateManager.injectBotPreviewUpdates(updates: [
                .deleted(peerId: edgePeer, language: "fr", ids: [try XCTUnwrap(edgeImage(51).id)]),
                .deleted(peerId: edgePeer, language: "es", ids: [remove])
            ])
            let remaining = try preview(context, ids: [60, 53, 51])
            XCTAssertEqual(remaining.totalCount, 3)
            XCTAssertEqual(remaining.items.map { $0.id.id }, [4, 5, 1])
            XCTAssertNil(try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: edgePeer) as? CachedUserData)?.botPreview }))
        }
    }

    @MainActor
    func testLocalizedPreviewFailureClearsAssumedEmptyTokenAndLeavesLoadingState() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            network.enqueue(edgePreview, [.error("BOT_INVALID")])
            let context = BotPreviewStoryListContext(account: account, engine: TelegramEngine(account: account), peerId: edgePeer, language: "pt-BR", assumeEmpty: true)
            let result = try first(context.state |> filter { $0.loadMoreToken == nil && $0.peerReference != nil })
            XCTAssertTrue(result.isLoading)
            XCTAssertFalse(result.hasCache)
            XCTAssertFalse(result.isCached)
            XCTAssertEqual(result.totalCount, 0)
            XCTAssertTrue(result.items.isEmpty)
            let expected: [Data] = [wireWords(0x423ab3ad) + edgeUser + edgeText("pt-BR")]
            XCTAssertEqual(network.payloads(edgePreview), expected)
        }
    }

    @MainActor
    func testPeerPollRejectsWrongPeerAndMergesConflictingDuplicatesWithoutRewindingReadMarker() throws {
        try withAccount { account, network in
            let user = fixtureUser(41).withUpdatedStoriesHidden(true)
            _ = try first(account.postbox.transaction { tx in
                updatePeersCustom(transaction: tx, peers: [user], update: { _, updated in updated })
                tx.replaceContactPeerIds([edgePeer])
            })
            func response(_ group: Data) -> Data {
                wireWords(0xcae68768) + group + wireVector([]) + wireVector([])
            }
            func poll() throws {
                let operation = _internal_pollPeerStories(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: edgePeer, stateManager: account.stateManager)
                XCTAssertTrue(try terminal(operation))
            }
            let mixed = [
                edgeStory(7, "Duplicate"), wireWords(0x51e6ee4f, 7),
                wireWords(0xffadc913, 0, 8, 999, 2100000000), wireWords(0x51e6ee4f, 9),
                edgeStory(10, "New"), wireWords(0x51e6ee4f, 0)
            ]
            network.enqueue(edgePoll, [
                .value(response(edgeSet(42, [edgeStory(12, "Unrelated")], read: 98))),
                .value(response(edgeSet(41, [edgeStory(7, "Seven"), edgeStory(8, "Eight"), edgeStory(9, "Nine")], read: 9))),
                .value(response(edgeSet(41, mixed, read: 5))), .error("DENIED")
            ])
            try poll()
            let ignored = try first(account.postbox.transaction { $0.getStoryItems(peerId: edgePeer).map { $0.id } })
            XCTAssertTrue(ignored.isEmpty)
            try poll()
            let snapshot = try first(account.postbox.transaction { tx in
                (tx.getAllStorySubscriptions(key: .hidden).peerIds, tx.getAllStorySubscriptions(key: .filtered).peerIds, tx.getStoryItems(peerId: edgePeer).map { $0.id })
            })
            XCTAssertEqual(snapshot.0, [edgePeer])
            XCTAssertTrue(snapshot.1.isEmpty)
            XCTAssertEqual(snapshot.2.sorted(), [7, 8, 9])
            for _ in 0..<2 {
                try poll()
                let stored = try first(account.postbox.transaction { tx -> (Int32?, [Int32: String]) in
                    var texts: [Int32: String] = [:]
                    for row in tx.getStoryItems(peerId: edgePeer) {
                        if case let .item(item)? = row.value.get(Stories.StoredItem.self) { texts[row.id] = item.text }
                    }
                    return (tx.getPeerStoryState(peerId: edgePeer)?.maxSeenId, texts)
                })
                XCTAssertEqual(stored.0, 9)
                XCTAssertEqual(stored.1, [7: "Seven", 8: "Eight", 10: "New"])
            }
            let expected: [Data] = Array(repeating: wireWords(0x2c4ada50) + edgeInput, count: 4)
            XCTAssertEqual(network.payloads(edgePoll), expected)
        }
    }

    @MainActor
    func testExternalFolderCreationCachesCanonicalFolderAndRejectsUnresolvedPeer() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            func create(_ peer: PeerId) throws -> Int64? {
                let done = expectation(description: "Folder creation settled")
                let result = Atomic<Int64?>(value: nil)
                let disposable = PeerStoryListContext.addFolderExternal(account: account, peerId: peer, title: "Local") { id in
                    _ = result.swap(id)
                    done.fulfill()
                }
                defer { disposable.dispose() }
                wait(for: [done], timeout: 5)
                return result.with { $0 }
            }
            network.enqueue("stories.createAlbum", [.error("ALBUM_INVALID"), .value(wireWords(0x9325705a, 0, 3) + edgeText("Server"))])
            let unknown = PeerId(90)
            XCTAssertNil(try create(unknown))
            let missing = try first(PeerStoryListContext.folderPreviews(peerId: unknown, account: account))
            XCTAssertEqual(missing.peer, .user(id: 90, accessHash: 0))
            XCTAssertTrue(missing.1.isEmpty)
            XCTAssertNil(try create(edgePeer))
            XCTAssertNil(try first(PeerStoryListContext.cachedFolderState(peerId: edgePeer, account: account, folderId: 3)))
            XCTAssertEqual(try create(edgePeer), 3)
            let previews = try first(PeerStoryListContext.folderPreviews(peerId: edgePeer, account: account))
            XCTAssertEqual(previews.peer, .user(id: 41, accessHash: 1041))
            XCTAssertEqual(previews.1.map { $0.folder }, [.init(id: 3, title: "Server")])
            XCTAssertNil(try XCTUnwrap(previews.1.first).item)
            let cached = try XCTUnwrap(try first(PeerStoryListContext.cachedFolderState(peerId: edgePeer, account: account, folderId: 3)))
            XCTAssertEqual(cached.count, 0)
            XCTAssertTrue(cached.ids.isEmpty)
            let request = wireWords(0xa36396e5) + edgeInput + edgeText("Local") + wireVector([])
            let expected: [Data] = [request, request]
            XCTAssertEqual(network.payloads("stories.createAlbum"), expected)
        }
    }

    @MainActor
    func testStoryViewsAndRemovalReachEveryLoadedCacheWithoutDeletingStoredStory() throws {
        try withAccount { account, network in
            try seedUsers([41], in: account)
            let album = wireWords(0x9325705a, 0, 3) + edgeText("Album")
            let albums = wireWords(0xc3987a3a) + wireLong(19) + wireVector([album])
            let page = wireWords(0x63c3dd0a, 0, 2) + wireVector([edgeStory(9, "Nine"), edgeStory(8, "Eight")]) + wireVector([]) + wireVector([])
            network.enqueue("stories.getAlbums", [.value(albums)])
            for method in ["stories.getPinnedStories", "stories.getStoriesArchive", "stories.getAlbumStories"] {
                network.enqueue(method, [.value(page)])
            }
            func load(archived: Bool, folder: Int64?) throws -> StoryListContextState {
                let context = PeerStoryListContext(account: account, peerId: edgePeer, isArchived: archived, folderId: folder)
                return try first(context.state |> filter { !$0.isLoading && $0.hasCache && !$0.isCached })
            }
            let pinned = try load(archived: false, folder: nil)
            XCTAssertEqual(pinned.availableFolders.map { $0.id }, [3])
            XCTAssertEqual(try load(archived: true, folder: nil).totalCount, 2)
            XCTAssertEqual(try load(archived: false, folder: 3).totalCount, 2)
            let item = try XCTUnwrap(pinned.items.first(where: { $0.id.id == 9 })).storyItem.asStoryItem()
            let value = try XCTUnwrap(CodableEntry(Stories.StoredItem.item(item)))
            let row = StoryItemsTableEntry(value: value, id: 9, expirationTimestamp: 2100000000, isCloseFriends: true, isLiveStream: false)
            let storyId = StoryId(peerId: edgePeer, id: 9)
            let views = Stories.Item.Views(seenCount: 35, reactedCount: 3, forwardCount: 2, seenPeerIds: [edgePeer, PeerId(99)], reactions: [], hasList: true)
            let cacheCounts = try first(account.postbox.transaction { tx -> [Int] in
                tx.setStoryItems(peerId: edgePeer, items: [row])
                tx.setStory(id: storyId, value: value)
                _internal_applyStoryViews(transaction: tx, peerId: edgePeer, views: [9: views])
                _internal_applyStoryViews(transaction: tx, peerId: edgePeer, views: [9: views])
                let snapshot = _internal_storyListCacheSnapshot(transaction: tx, peerId: edgePeer, id: 9)
                return snapshot.values.flatMap { $0 }.compactMap { stored in
                    guard case let .item(item) = stored else { return nil }
                    return item.views?.seenCount
                }
            })
            XCTAssertEqual(cacheCounts, [35, 35, 35])
            let previews = try first(PeerStoryListContext.folderPreviews(peerId: edgePeer, account: account))
            let preview = try XCTUnwrap(previews.1.first?.item)
            XCTAssertEqual(preview.id, 9)
            XCTAssertEqual(preview.text, "Nine")
            XCTAssertEqual(preview.views?.seenCount, 35)
            XCTAssertEqual(preview.views?.seenPeers.map { $0.id }, [edgePeer])
            XCTAssertEqual(preview.views?.reactedCount, 3)
            XCTAssertEqual(preview.views?.forwardCount, 2)
            let removed = try first(account.postbox.transaction { tx -> (Bool, Bool, Int, [Int]) in
                let known = _internal_cachedStoryReactionValue(transaction: tx, peerId: edgePeer, id: 9)
                _internal_removeStoryFromListCaches(transaction: tx, peerId: edgePeer, id: 9)
                let missing = _internal_cachedStoryReactionValue(transaction: tx, peerId: edgePeer, id: 9)
                let remaining = _internal_storyListCacheSnapshot(transaction: tx, peerId: edgePeer, id: 8)
                let copies = [tx.getStory(id: storyId), tx.getStoryItems(peerId: edgePeer).first?.value]
                let counts = copies.compactMap { copy -> Int? in
                    guard case let .item(item)? = copy?.get(Stories.StoredItem.self) else { return nil }
                    return item.views?.seenCount
                }
                return (known == .some(nil), missing == nil, remaining.count, counts)
            })
            XCTAssertTrue(removed.0)
            XCTAssertTrue(removed.1)
            XCTAssertEqual(removed.2, 3)
            XCTAssertEqual(removed.3, [35, 35])
            let folder = try XCTUnwrap(try first(PeerStoryListContext.cachedFolderState(peerId: edgePeer, account: account, folderId: 3)))
            XCTAssertEqual(folder.count, 1)
            XCTAssertEqual(folder.ids, [8])
            let expected: [Data] = [wireWords(0xac806d61) + edgeInput + wireWords(3, 0, 100)]
            XCTAssertEqual(network.payloads("stories.getAlbumStories"), expected)
        }
    }
}
