import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let viewerMethod = "stories.getStoryViewsList"
private let reactionMethod = "stories.getStoryReactionsList"
private let viewerOwner = wireWords(0xdde8a54c) + wireLong(1000) + wireLong(2000)
private let viewerGroup = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(72))
private let viewerChat = wireWords(0x35a95cb9) + wireLong(72)
private let viewerCustom = wireWords(0x8935fc73) + wireLong(987)
private let viewerStars = wireWords(0x523da4eb)
private let viewerHeart = wireWords(0x1b2286b8) + viewerText("❤")

private func viewerText(_ text: String) -> Data {
    let bytes = Data(text.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func viewerUser(_ id: Int64, _ name: String) -> Data {
    wireWords(0xb1b8cc83, 3, 0) + wireLong(id) + wireLong(id + 1000) + viewerText(name)
}

private func viewerPeer(_ id: Int64) -> Data {
    wireWords(0x59511722) + wireLong(id)
}

private let viewerChannelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(41))

private func viewerChannel(_ id: Int64) -> Data {
    wireWords(0xa2a5371e) + wireLong(id)
}

private func viewerBroadcast(_ id: Int64, _ title: String) -> Data {
    let identity = wireWords(0x7ad15240, 0x2020, 0) + wireLong(id) + wireLong(2000 + id)
    return identity + viewerText(title) + wireWords(0x37c1011c, 7200)
}

private func viewerRow(_ id: Int64, _ date: UInt32, _ reaction: Data? = nil, blocked: UInt32 = 0) -> Data {
    let flags = blocked | (reaction == nil ? 0 : 4)
    return wireWords(0xb0bdeac5, flags) + wireLong(id) + wireWords(date) + (reaction ?? Data())
}

private func viewerForward(_ peer: Int64, _ id: UInt32, _ date: UInt32, group: Bool = false) -> Data {
    let header = group ? wireWords(0xbbab2643) : wireWords(0x9083670b, 0)
    let message = wireWords(0xf901a47e, 0x4000, 0, id) + viewerChannel(peer) + wireWords(date)
    return header + message + viewerText("Public forward")
}

private func viewerRepost(_ peer: Int64, _ id: UInt32, _ date: UInt32, group: Bool = false) -> Data {
    let header = group ? wireWords(0xcfcd0f13) : wireWords(0xbd74cf49, 0)
    var story = wireWords(0x53a1f8f1, 0x40089, id, date) + viewerPeer(41)
    story += wireWords(2100000000) + viewerText("Repost")
    story += wireWords(0xe216eb63, 1, 0xfb197a65, 0) + wireLong(Int64(id)) + wireLong(412)
    story += wireWords(0, date) + wireVector([wireWords(0x75c78e60) + viewerText("x") + wireWords(640, 480, 7000)])
    story += wireWords(2, 0x1f68f201, 3, 7) + wireVector([wireLong(42), wireLong(99)])
    return header + (group ? viewerChannel(peer) : viewerPeer(peer)) + story
}

private func viewerPage(_ rows: [Data], count: UInt32 = 20, reacted: UInt32 = 5, next: String? = nil, group: Bool = false) -> Data {
    let users = [viewerUser(41, "Ada"), viewerUser(42, "Ben"), viewerUser(43, "Adele"), viewerUser(44, "Chris")]
    var page = wireWords(group ? 0xaa5f789c : 0x59d78fc5, next == nil ? 0 : 1, count)
    if !group { page += wireWords(16, 4, reacted) }
    let chats = [viewerBroadcast(41, "Ada News"), viewerBroadcast(42, "Ben News")]
    page += wireVector(rows) + wireVector(chats) + wireVector(users)
    if let next { page += viewerText(next) }
    return page
}

private func viewerRequest(_ flags: UInt32, query: String? = nil, offset: String = "") -> Data {
    var request = wireWords(0x7ed23c57, flags) + viewerOwner
    if let query { request += viewerText(query) }
    return request + wireWords(7) + viewerText(offset) + wireWords(50)
}

final class StoryViewerEdgesContracts: OfflineAccountCase {
    private typealias List = EngineStoryViewListContext

    private func list(_ account: Account, mode: List.ListMode = .everyone, sort: List.SortMode = .recentFirst, query: String? = nil, parent: List? = nil, peer: PeerId? = nil) -> List {
        let views = EngineStoryItem.Views(seenCount: 91, reactedCount: 13, forwardCount: 2, seenPeers: [], reactions: [], hasList: true)
        return TelegramEngine(account: account).messages.storyViewList(peerId: peer ?? account.peerId, id: 7, views: views,
            listMode: mode, sortMode: sort, searchQuery: query, parentSource: parent)
    }

    private func loaded(_ context: List, count: Int, offset: String? = nil) throws -> List.State {
        try first(context.state |> filter { $0.items.count == count && $0.loadMoreToken?.value == offset && (count != 0 || $0.totalCount == 0) })
    }

    private func seedOwner(_ account: Account) throws {
        try seedUsers([1000, 41], in: account)
        let views = EngineStoryItem.Views(seenCount: 91, reactedCount: 13, forwardCount: 2, seenPeers: [.user(fixtureUser(41))], reactions: [], hasList: true)
        let story = EngineStoryItem(id: 7, timestamp: 7000, expirationTimestamp: 2100000000, media: .unsupported(TelegramMediaUnsupported()),
            alternativeMediaList: [], mediaAreas: [], text: "Original", entities: [], views: views, privacy: nil, isPinned: true,
            isExpired: false, isPublic: false, isPending: false, isCloseFriends: true, isContacts: false, isSelectedContacts: false,
            isForwardingDisabled: true, isEdited: false, isMy: true, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: [3])
        let entry = try XCTUnwrap(CodableEntry(Stories.StoredItem.item(story.asStoryItem())))
        let row = StoryItemsTableEntry(value: entry, id: 7, expirationTimestamp: 2100000000, isCloseFriends: true, isLiveStream: false)
        _ = try first(account.postbox.transaction { tx in
            tx.setStoryItems(peerId: account.peerId, items: [row])
            tx.setStory(id: StoryId(peerId: account.peerId, id: 7), value: entry)
        })
    }

    private func verifyCopies(_ account: Account, count: Int, reacted: Int, forwards: Int) throws {
        let stories = try first(account.postbox.transaction { tx -> [Stories.Item] in
            let direct = tx.getStory(id: StoryId(peerId: account.peerId, id: 7))
            let listed = tx.getStoryItems(peerId: account.peerId).first?.value
            return [direct, listed].compactMap { entry -> Stories.Item? in
                guard case let .item(item)? = entry?.get(Stories.StoredItem.self) else { return nil }
                return item
            }
        })
        XCTAssertEqual(stories.count, 2)
        for story in stories {
            XCTAssertEqual(story.text, "Original")
            XCTAssertEqual(story.folderIds, [3])
            XCTAssertTrue(story.isForwardingDisabled)
            XCTAssertTrue(story.isPinned)
            XCTAssertEqual(story.views?.seenCount, count)
            XCTAssertEqual(story.views?.reactedCount, reacted)
            XCTAssertEqual(story.views?.forwardCount, forwards)
            XCTAssertEqual(story.views?.seenPeerIds, [PeerId(41)])
            XCTAssertEqual(story.views?.hasList, true)
        }
    }

    private func seedGroup(_ account: Account) throws {
        let group = TelegramGroup(id: viewerGroup, title: "Group", photo: [], participantCount: 6, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
        _ = try first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: [group], update: { _, updated in updated })
        })
    }

    private func seedReactionFile(_ account: Account) throws {
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 987), partialReference: nil,
            resource: LocalFileMediaResource(fileId: 987), previewRepresentations: [], videoThumbnails: [],
            immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 512, attributes: [], alternativeRepresentations: [])
        _ = try first(account.postbox.transaction { $0.storeMediaIfNotPresent(media: file) })
    }

    @MainActor
    func testUserPagesKeepFirstIdentityAndUpdateBothStoryCopiesAndBlockingFlags() throws {
        try withAccount { account, network in
            try seedOwner(account)
            try seedReactionFile(account)
            let head = viewerPage([
                viewerRow(41, 110, viewerCustom, blocked: 3), viewerRow(42, 109, viewerHeart, blocked: 2),
                viewerRow(43, 108), viewerRow(99, 107, viewerStars, blocked: 1)
            ], next: "after-3")
            let tail = viewerPage([
                viewerRow(41, 222, viewerStars), viewerRow(44, 105, viewerStars),
                viewerRow(44, 104), viewerRow(42, 103, blocked: 1)
            ], count: 23, reacted: 7)
            network.enqueue(viewerMethod, [.value(head), .value(tail)])
            let context = list(account, sort: .reactionsFirst)
            let page = try loaded(context, count: 3, offset: "after-3")
            XCTAssertEqual(page.totalCount, 20)
            XCTAssertEqual(page.totalReactedCount, 5)
            XCTAssertEqual(page.items.map { $0.peer.id }, [PeerId(41), PeerId(42), PeerId(43)])
            XCTAssertEqual(page.items.map { $0.reaction }, [.custom(987), .builtin("❤"), nil])
            guard case let .view(firstViewer) = page.items[0] else { return XCTFail("Missing viewer") }
            XCTAssertEqual(firstViewer.reactionFile?.fileId, MediaId(namespace: Namespaces.Media.CloudFile, id: 987))
            try verifyCopies(account, count: 20, reacted: 5, forwards: 4)
            func cached(_ id: Int64) throws -> CachedUserData {
                try XCTUnwrap(try first(account.postbox.transaction { $0.getPeerCachedData(peerId: PeerId(id)) as? CachedUserData }))
            }
            XCTAssertTrue(try cached(41).isBlocked)
            XCTAssertTrue(try cached(41).flags.contains(.isBlockedFromStories))
            XCTAssertFalse(try cached(42).isBlocked)
            XCTAssertTrue(try cached(42).flags.contains(.isBlockedFromStories))
            XCTAssertTrue(try cached(99).isBlocked)
            context.loadMore()
            context.loadMore()
            let end = try loaded(context, count: 4)
            XCTAssertEqual(end.items.map { $0.timestamp }, [110, 109, 108, 105])
            XCTAssertEqual(end.items.map { $0.reaction }, [.custom(987), .builtin("❤"), nil, .stars])
            XCTAssertEqual(end.totalCount, 4)
            XCTAssertEqual(end.totalReactedCount, 2)
            XCTAssertFalse(try cached(41).isBlocked)
            XCTAssertFalse(try cached(41).flags.contains(.isBlockedFromStories))
            XCTAssertTrue(try cached(42).isBlocked)
            XCTAssertFalse(try cached(42).flags.contains(.isBlockedFromStories))
            try verifyCopies(account, count: 23, reacted: 7, forwards: 4)
            context.loadMore()
            let expected: [Data] = [viewerRequest(4), viewerRequest(4, offset: "after-3")]
            XCTAssertEqual(network.payloads(viewerMethod), expected)
        }
    }

    @MainActor
    func testContactsAndSearchEncodeIndependentFlagsWithoutOverwritingOwnerTotals() throws {
        try withAccount { account, network in
            try seedOwner(account)
            let page = viewerPage([viewerRow(41, 77, viewerStars)])
            network.enqueue(viewerMethod, [.value(page), .value(page), .value(page)])
            let contacts = list(account, mode: .contacts, sort: .reactionsFirst, query: "Åda")
            let result = try loaded(contacts, count: 1)
            XCTAssertEqual(result.totalReactedCount, 1)
            XCTAssertEqual(result.items.first?.reaction, .stars)
            let search = list(account, sort: .repostsFirst, query: "")
            XCTAssertEqual(try loaded(search, count: 1).items.first?.timestamp, 77)
            let plain = list(account, mode: .contacts)
            XCTAssertEqual(try loaded(plain, count: 1).totalCount, 1)
            try verifyCopies(account, count: 91, reacted: 13, forwards: 2)
            let expected: [Data] = [viewerRequest(7, query: "Åda"), viewerRequest(2, query: ""), viewerRequest(1)]
            XCTAssertEqual(network.payloads(viewerMethod), expected)
        }
    }

    @MainActor
    func testInitialStateAndRepeatedLoadCallsWhileRequestIsInFlight() throws {
        try withAccount { account, network in
            try seedUsers([1000], in: account)
            let gate = DispatchGroup()
            gate.enter()
            let response = viewerPage([viewerRow(42, 72, viewerStars), viewerRow(43, 73, viewerHeart)], count: 1, reacted: 0, next: "tail")
            network.enqueue(viewerMethod, [.after(gate, delay: .milliseconds(1), response), .error("STORY_ID_INVALID")])
            let context = list(account, mode: .contacts)
            let initial = try first(context.state)
            XCTAssertEqual(initial.totalCount, 100)
            XCTAssertEqual(initial.totalReactedCount, 13)
            XCTAssertTrue(initial.items.isEmpty)
            XCTAssertNil(initial.loadMoreToken)
            context.loadMore()
            gate.leave()
            let page = try loaded(context, count: 2, offset: "tail")
            XCTAssertEqual(page.totalCount, 2)
            XCTAssertEqual(page.totalReactedCount, 2)
            context.loadMore()
            let failed = try loaded(context, count: 2)
            XCTAssertEqual(failed.items, page.items)
            XCTAssertEqual(failed.totalCount, 2)
            XCTAssertEqual(failed.totalReactedCount, 2)
            let expected: [Data] = [viewerRequest(1), viewerRequest(1, offset: "tail")]
            XCTAssertEqual(network.payloads(viewerMethod), expected)
        }
    }

    @MainActor
    func testGroupReactionPagesPreserveForwardAndRepostAlongsideSamePeerReaction() throws {
        try withAccount { account, network in
            try seedGroup(account)
            try seedReactionFile(account)
            func reaction(_ id: Int64, _ date: UInt32, _ data: Data) -> Data {
                wireWords(0x6090d6d5) + (id == 41 ? viewerChannel(id) : viewerPeer(id)) + wireWords(date) + data
            }
            let page = viewerPage([
                reaction(41, 240, viewerCustom), reaction(42, 239, viewerStars), reaction(43, 238, viewerHeart),
                reaction(44, 237, wireWords(0x79f5d419)), reaction(99, 236, viewerHeart),
                viewerForward(41, 12, 235, group: true), viewerRepost(41, 12, 234, group: true)
            ], count: 67, next: "group:B", group: true)
            let last = viewerPage([
                reaction(41, 999, viewerStars), viewerRepost(41, 12, 999, group: true),
                viewerForward(41, 12, 998, group: true), reaction(44, 233, viewerStars)
            ], group: true)
            network.enqueue(reactionMethod, [.value(page), .value(last)])
            let context = list(account, sort: .repostsFirst, peer: viewerGroup)
            let head = try loaded(context, count: 5, offset: "group:B")
            XCTAssertEqual(head.totalCount, 67)
            XCTAssertEqual(head.totalReactedCount, 67)
            XCTAssertEqual(head.items.map { $0.reaction }, [.custom(987), .stars, .builtin("❤"), nil, nil])
            guard case let .view(view) = head.items[0] else { return XCTFail("Expected custom reaction") }
            XCTAssertEqual(view.reactionFile?.fileId.id, 987)
            XCTAssertEqual(head.items[3].message?.text, "Public forward")
            XCTAssertEqual(head.items[3].message?.id, MessageId(peerId: viewerChannelId, namespace: Namespaces.Message.Cloud, id: 12))
            XCTAssertEqual([head.items[0], head.items[3], head.items[4]].map { $0.peer.id }, [viewerChannelId, viewerChannelId, viewerChannelId])
            let story = try XCTUnwrap(head.items[4].story)
            XCTAssertEqual(story.id, 12)
            XCTAssertEqual(story.timestamp, 234)
            XCTAssertEqual(story.text, "Repost")
            XCTAssertEqual(story.author?.id, PeerId(41))
            XCTAssertEqual(story.views?.seenPeers.map { $0.id }, [PeerId(42)])
            XCTAssertEqual(story.views?.seenCount, 7)
            XCTAssertTrue(story.isPublic)
            context.loadMore()
            let end = try loaded(context, count: 6)
            XCTAssertEqual(end.items.map { $0.timestamp }, [240, 239, 238, 235, 234, 233])
            XCTAssertEqual(Set(end.items.map { $0.uniqueId }).count, 6)
            XCTAssertEqual(end.totalCount, 6)
            XCTAssertEqual(end.totalReactedCount, 3)
            let expected: [Data] = [
                wireWords(0xb9b2881f, 4) + viewerChat + wireWords(7, 50),
                wireWords(0xb9b2881f, 6) + viewerChat + wireWords(7) + viewerText("group:B") + wireWords(50)
            ]
            XCTAssertEqual(network.payloads(reactionMethod), expected)
            XCTAssertTrue(network.payloads(viewerMethod).isEmpty)
        }
    }

    @MainActor
    func testUnresolvedPeersRetainInitialCountsWhileBothRpcErrorsSettleAtZero() throws {
        try withAccount { account, network in
            let missing = list(account)
            let absentGroup = list(account, mode: .contacts, peer: viewerGroup)
            XCTAssertEqual(try first(missing.state).totalCount, 91)
            XCTAssertEqual(try first(absentGroup.state).totalCount, 100)
            try seedOwner(account)
            try seedGroup(account)
            network.enqueue(viewerMethod, [.error("STORY_ID_INVALID")])
            network.enqueue(reactionMethod, [.error("CHANNEL_PRIVATE")])
            let user = list(account)
            let group = list(account, sort: .reactionsFirst, peer: viewerGroup)
            for source in [user, group] {
                let state = try loaded(source, count: 0)
                XCTAssertEqual(state.totalCount, 0)
                XCTAssertEqual(state.totalReactedCount, 0)
                XCTAssertNil(state.loadMoreToken)
                source.loadMore()
            }
            try verifyCopies(account, count: 91, reacted: 13, forwards: 2)
            let expectedUsers: [Data] = [viewerRequest(0)]
            let expectedGroups: [Data] = [wireWords(0xb9b2881f, 0) + viewerChat + wireWords(7, 50)]
            XCTAssertEqual(network.payloads(viewerMethod), expectedUsers)
            XCTAssertEqual(network.payloads(reactionMethod), expectedGroups)
        }
    }

    @MainActor
    func testDerivedListsSortByKindReactionTimeAndPeerWithoutAdditionalRequests() throws {
        try withAccount { account, network in
            try seedUsers([1000], in: account)
            let rows = [
                viewerRow(43, 210), viewerForward(42, 31, 230), viewerRepost(42, 32, 220),
                viewerRow(42, 200, viewerHeart), viewerRow(41, 200, viewerStars), viewerRow(44, 240),
                viewerRepost(41, 33, 215), viewerForward(41, 34, 225)
            ]
            network.enqueue(viewerMethod, [.value(viewerPage(rows))])
            let parent = list(account)
            let base = try loaded(parent, count: 8)
            XCTAssertEqual(base.items.map { $0.timestamp }, [210, 230, 220, 200, 200, 240, 215, 225])
            XCTAssertEqual(base.totalReactedCount, 0)
            let repost = try XCTUnwrap(base.items[2].story)
            XCTAssertEqual(repost.author?.id, PeerId(41))
            XCTAssertEqual(repost.views?.seenPeers.map { $0.id }, [PeerId(42)])
            XCTAssertEqual(base.items[1].message?.text, "Public forward")
            let orders: [(List.SortMode, [Int], Int)] = [
                (.recentFirst, [5, 1, 7, 2, 6, 0, 4, 3], 0),
                (.reactionsFirst, [4, 3, 5, 0, 1, 7, 2, 6], 2),
                (.repostsFirst, [2, 6, 1, 7, 5, 0, 4, 3], 0)
            ]
            for (sort, order, reacted) in orders {
                let child = list(account, sort: sort, parent: parent)
                let derived = try loaded(child, count: 8)
                XCTAssertEqual(derived.items.map { $0.uniqueId }, order.map { base.items[$0].uniqueId })
                XCTAssertEqual(derived.totalCount, 8)
                XCTAssertEqual(derived.totalReactedCount, reacted)
            }
            let query = list(account, query: "AD", parent: parent)
            let filtered = try loaded(query, count: 4)
            XCTAssertEqual(filtered.items.map { $0.timestamp }, [225, 215, 210, 200])
            XCTAssertEqual(filtered.items.map { $0.peer.id }, [viewerChannelId, PeerId(41), PeerId(43), PeerId(41)])
            let expected: [Data] = [viewerRequest(0)]
            XCTAssertEqual(network.payloads(viewerMethod), expected)
        }
    }

    @MainActor
    func testContactChildObservesMembershipChangesAndReplacesPreviousRows() throws {
        try withAccount { account, network in
            try seedUsers([1000], in: account)
            network.enqueue(viewerMethod, [.value(viewerPage([viewerRow(41, 20), viewerRow(42, 21, viewerHeart), viewerRow(43, 22, viewerStars)]))])
            let parent = list(account)
            _ = try loaded(parent, count: 3)
            _ = try first(account.postbox.transaction { $0.replaceContactPeerIds([PeerId(41)]) })
            let child = list(account, mode: .contacts, sort: .reactionsFirst, parent: parent)
            let initial = try loaded(child, count: 1)
            XCTAssertEqual(initial.items.map { $0.peer.id }, [PeerId(41)])
            XCTAssertEqual(initial.totalReactedCount, 0)
            _ = try first(account.postbox.transaction { $0.replaceContactPeerIds([PeerId(42), PeerId(43)]) })
            let updated = try loaded(child, count: 2)
            XCTAssertEqual(updated.items.map { $0.peer.id }, [PeerId(43), PeerId(42)])
            XCTAssertEqual(updated.totalReactedCount, 2)
            _ = try first(account.postbox.transaction { $0.replaceContactPeerIds([]) })
            XCTAssertEqual(try loaded(child, count: 0).totalReactedCount, 0)
            XCTAssertEqual(try first(parent.state).items.count, 3)
            let expected: [Data] = [viewerRequest(0)]
            XCTAssertEqual(network.payloads(viewerMethod), expected)
        }
    }

    @MainActor
    func testSmallParentForwardsChildLoadMoreAndRecomputesFilteredTotalsAtEnd() throws {
        try withAccount { account, network in
            try seedUsers([1000], in: account)
            let page = viewerPage([viewerRow(41, 120, viewerStars), viewerRow(42, 121)], count: 100, reacted: 12, next: "small")
            let last = viewerPage([viewerRow(43, 122, viewerHeart), viewerRow(44, 123)])
            network.enqueue(viewerMethod, [.value(page), .value(last)])
            let parent = list(account)
            _ = try loaded(parent, count: 2, offset: "small")
            let child = list(account, query: "ad", parent: parent)
            let initial = try loaded(child, count: 1)
            XCTAssertEqual(initial.totalCount, 100)
            XCTAssertEqual(initial.totalReactedCount, 12)
            XCTAssertNil(initial.loadMoreToken)
            child.loadMore()
            let end = try loaded(child, count: 2)
            XCTAssertEqual(end.items.map { $0.peer.id }, [PeerId(43), PeerId(41)])
            XCTAssertEqual(end.totalReactedCount, 2)
            XCTAssertEqual(end.totalCount, 2)
            XCTAssertEqual(try loaded(parent, count: 4).totalCount, 4)
            let expected: [Data] = [viewerRequest(0), viewerRequest(0, offset: "small")]
            XCTAssertEqual(network.payloads(viewerMethod), expected)
        }
    }

    @MainActor
    func testLargeParentAndContactsOnlyParentRequireIndependentQueries() throws {
        try withAccount { account, network in
            try seedUsers([1000], in: account)
            network.enqueue(viewerMethod, [
                .value(viewerPage([viewerRow(41, 40)], count: 101, next: "large")),
                .value(viewerPage([viewerRow(42, 41, viewerStars)])),
                .value(viewerPage([viewerRow(43, 42)]))
            ])
            let parent = list(account)
            XCTAssertEqual(try loaded(parent, count: 1, offset: "large").totalCount, 101)
            let contacts = list(account, mode: .contacts, query: "ben", parent: parent)
            XCTAssertEqual(try loaded(contacts, count: 1).items.first?.peer.id, PeerId(42))
            let all = list(account, sort: .reactionsFirst, parent: contacts)
            XCTAssertEqual(try loaded(all, count: 1).items.first?.peer.id, PeerId(43))
            let expected: [Data] = [viewerRequest(0), viewerRequest(3, query: "ben"), viewerRequest(4)]
            XCTAssertEqual(network.payloads(viewerMethod), expected)
        }
    }

    @MainActor
    func testStoryStatsRefreshViewerRowsAndPreserveReactionMediaAndIdentity() throws {
        try withAccount { account, network in
            try seedUsers([1000], in: account)
            try seedReactionFile(account)
            network.enqueue(viewerMethod, [.value(viewerPage([viewerRow(41, 70, viewerCustom), viewerRepost(41, 32, 69), viewerForward(41, 33, 68)]))])
            let context = list(account)
            let old = try loaded(context, count: 3)
            XCTAssertTrue(old.items.allSatisfy { $0.storyStats == nil })
            let stats = try first(account.postbox.transaction { tx in
                tx.setStoryItemsInexactMaxId(peerId: PeerId(41), id: 55, hasLiveItems: true)
                tx.setPeerStoryState(peerId: PeerId(41), state: Stories.PeerState(maxReadId: 54).postboxRepresentation)
                return tx.getPeerStoryStats(peerId: PeerId(41))
            })
            XCTAssertEqual(stats, PeerStoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: true))
            let live = try first(context.state |> filter { $0.items.first?.storyStats?.hasLiveItems == true })
            XCTAssertEqual(live.items.map { $0.uniqueId }, old.items.map { $0.uniqueId })
            XCTAssertEqual(live.items[0].storyStats, PeerStoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: true))
            XCTAssertNil(live.items[1].storyStats)
            XCTAssertNil(live.items[2].storyStats)
            _ = try first(account.postbox.transaction { tx in
                tx.setPeerStoryState(peerId: PeerId(41), state: Stories.PeerState(maxReadId: 55).postboxRepresentation)
            })
            let seen = try first(context.state |> filter { $0.items.first?.storyStats?.unseenCount == 0 })
            guard case let .view(viewer) = seen.items[0] else { return XCTFail("Expected viewer") }
            XCTAssertEqual(viewer.timestamp, 70)
            XCTAssertEqual(viewer.reaction, .custom(987))
            XCTAssertEqual(viewer.reactionFile?.fileId.id, 987)
            XCTAssertEqual(viewer.storyStats, PeerStoryStats(totalCount: 1, unseenCount: 0, hasUnseenCloseFriends: false, hasLiveItems: true))
            let expected: [Data] = [viewerRequest(0)]
            XCTAssertEqual(network.payloads(viewerMethod), expected)
        }
    }
}
