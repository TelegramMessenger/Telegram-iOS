import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func storyString(_ text: String) -> Data {
    var data = Data([UInt8(text.utf8.count)]) + Data(text.utf8)
    while data.count % 4 != 0 { data.append(0) }
    return data
}

private func storyPhoto(_ id: UInt32, _ date: UInt32, _ text: String) -> Data {
    var data = wireWords(0x53a1f8f1, 0x800a9, id, date, 2100000000) + storyString(text)
    data += wireWords(0xe216eb63, 1, 0xfb197a65, 0) + wireLong(Int64(id)) + wireLong(412)
    data += wireWords(0, date) + wireVector([wireWords(0x75c78e60) + storyString("x") + wireWords(640, 480, 7000)])
    data += wireWords(2, 0x1f68f201, 3, 7) + wireVector([wireLong(41)]) + wireVector([])
    return data
}

private func storyPage(_ stories: [Data], total: UInt32, pins: [UInt32]? = nil) -> Data {
    var data = wireWords(0x63c3dd0a, pins == nil ? 0 : 1, total) + wireVector(stories)
    if let pins { data += wireVector(pins.map { wireWords($0) }) }
    return data + wireVector([]) + wireVector([])
}

private func storyAlbum(_ id: UInt32, _ title: String) -> Data {
    wireWords(0x9325705a, 0, id) + storyString(title)
}

private func storyAlbums(_ entries: [Data]) -> Data {
    wireWords(0xc3987a3a) + wireLong(19) + wireVector(entries)
}

private func foundStories(_ entries: [Data], next: String) -> Data {
    let found = entries.map { wireWords(0xe87acbc0, 0x59511722) + wireLong(41) + $0 }
    return wireWords(0xe2de7737, 1, 23) + wireVector(found) + storyString(next) + wireVector([]) + wireVector([])
}

final class StoryListNetworkContracts: OfflineAccountCase {
    private let peer = wireWords(0xdde8a54c) + wireLong(41) + wireLong(1041)

    private func loaded(_ context: StoryListContext) throws -> StoryListContextState {
        try first(context.state |> filter { !$0.isLoading && $0.hasCache && !$0.isCached })
    }

    private func more(_ context: StoryListContext) throws -> StoryListContextState {
        let done = expectation(description: "Story page settled")
        context.loadMore { done.fulfill() }
        wait(for: [done], timeout: 5)
        return try first(context.state)
    }

    private func mutation<T>(_ start: (@escaping (T) -> Void) -> Disposable) throws -> T {
        let done = expectation(description: "Story mutation completed")
        let result = Atomic<T?>(value: nil)
        let disposable = start { value in
            _ = result.swap(.some(value))
            done.fulfill()
        }
        defer { disposable.dispose() }
        wait(for: [done], timeout: 5)
        return try XCTUnwrap(result.with { $0 })
    }

    func testPinnedPagesRetryFromLastIdAndApplyLiveChanges() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let head = [storyPhoto(9, 300, "first"), storyPhoto(8, 200, "second"), storyPhoto(7, 100, "third")]
            let full = head + Array(repeating: wireWords(0x51e6ee4f, 6), count: 97)
            engine.enqueue("stories.getPinnedStories", [
                .value(storyPage(full, total: 126, pins: [7, 8])), .error("STORY_ID_INVALID"),
                .value(storyPage([storyPhoto(9, 301, "edited"), storyPhoto(5, 400, "last")], total: 126))
            ])
            engine.enqueue("stories.getAlbums", [.value(storyAlbums([storyAlbum(2, "Two")])), .error("ALBUM_INVALID"), .value(wireWords(0x564edaeb))])
            let list = PeerStoryListContext(account: account, peerId: PeerId(41), isArchived: false, folderId: nil)
            let page = try loaded(list)
            XCTAssertEqual(page.items.map(\.id.id), [7, 8, 9])
            XCTAssertEqual(page.totalCount, 126)
            XCTAssertEqual(page.loadMoreToken, AnyHashable(6))
            XCTAssertEqual(page.availableFolders.map(\.title), ["Two"])
            XCTAssertEqual(try more(list), page)
            let end = try more(list)
            XCTAssertNil(end.loadMoreToken)
            XCTAssertEqual(end.items.map(\.storyItem.text), ["third", "second", "last", "edited"])
            XCTAssertEqual(end.totalCount, 4)
            XCTAssertEqual(end.pinnedIds, [7, 8])
            XCTAssertEqual(try more(list), end)
            let method = wireWords(0x5821a5dc) + peer
            let expected: [Data] = [method + wireWords(0, 100), method + wireWords(6, 100), method + wireWords(6, 100)]
            XCTAssertEqual(engine.payloads("stories.getPinnedStories"), expected)
            XCTAssertEqual(engine.payloads("stories.getAlbums"), Array(repeating: wireWords(0x25b3eac7) + peer + wireLong(0), count: 3))
            let views = Stories.Item.Views(seenCount: 21, reactedCount: 2, forwardCount: 1, seenPeerIds: [PeerId(41)], reactions: [], hasList: true)
            let edited = try XCTUnwrap(end.items.last).storyItem.asStoryItem()
            account.stateManager.injectStoryUpdates(updates: [
                .added(peerId: PeerId(41), item: .item(edited)),
                .updateViews(peerId: PeerId(41), views: [9: views]),
                .updateMyReaction(peerId: PeerId(41), id: 9, reaction: .builtin("👍")),
                .deleted(peerId: PeerId(41), id: 8),
                .updatePinnedToTopList(peerId: PeerId(41), ids: [9])
            ])
            let changed = try first(list.state |> filter { $0.pinnedIds == [9] })
            XCTAssertEqual(changed.items.map(\.id.id), [9, 5, 7])
            XCTAssertEqual(changed.totalCount, 3)
            XCTAssertEqual(changed.items.first?.storyItem.myReaction, .builtin("👍"))
            XCTAssertEqual(changed.items.first?.storyItem.views?.seenCount, 21)
        }
    }

    func testFolderMutationsUseCanonicalTitlesDeduplicateAndPersistAcrossReloadFailure() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            engine.enqueue("stories.getPinnedStories", [.value(storyPage([storyPhoto(8, 200, "eight")], total: 1)), .error("PEER_ID_INVALID")])
            engine.enqueue("stories.getAlbums", [.value(storyAlbums([storyAlbum(2, "Two")])), .error("PEER_ID_INVALID")])
            engine.enqueue("stories.createAlbum", [.value(storyAlbum(3, "Three"))])
            engine.enqueue("stories.updateAlbum", [.value(storyAlbum(4, "Wrong")), .value(storyAlbum(3, "New")), .value(storyAlbum(3, "New")), .value(storyAlbum(3, "New"))])
            engine.enqueue("stories.reorderAlbums", [.value(wireWords(0x997275b5))])
            engine.enqueue("stories.deleteAlbum", [.value(wireWords(0xbc799737)), .value(wireWords(0x997275b5))])
            let list = PeerStoryListContext(account: account, peerId: PeerId(41), isArchived: false, folderId: nil)
            let item = try XCTUnwrap(loaded(list).items.first).storyItem
            let created: Int64? = try mutation { list.addFolder(title: "3", items: [item, item], completion: $0) }
            XCTAssertEqual(created, 3)
            XCTAssertFalse(try mutation { list.renameFolder(id: 3, title: "Bad", completion: $0) })
            XCTAssertEqual(try first(list.state).availableFolders.map(\.title), ["Two", "Three"])
            XCTAssertTrue(try mutation { list.renameFolder(id: 3, title: "new", completion: $0) })
            XCTAssertTrue(try mutation { list.reorderFolders(ids: [3, 3, 2], completion: $0) })
            XCTAssertEqual(try first(list.state).availableFolders.map(\.title), ["New", "Two"])
            XCTAssertFalse(try mutation { list.reorderItemsInFolder(itemIds: [8], completion: $0) })
            XCTAssertFalse(try mutation { list.updateFolderStories(id: 3, added: [item], removed: [8], completion: $0) })
            XCTAssertTrue(try mutation { list.addToFolder(id: 3, items: [item, item], completion: $0) })
            _ = try first(list.state |> filter { $0.items.first?.storyItem.folderIds == [3] })
            XCTAssertTrue(try mutation { list.removeFromFolder(id: 3, itemIds: [8, 8], completion: $0) })
            _ = try first(list.state |> filter { $0.items.first?.storyItem.folderIds == [] })
            XCTAssertFalse(try mutation { list.removeFolder(id: 2, completion: $0) })
            XCTAssertEqual(try first(list.state).availableFolders.map(\.id), [3, 2])
            XCTAssertTrue(try mutation { list.removeFolder(id: 2, completion: $0) })
            let reopened = PeerStoryListContext(account: account, peerId: PeerId(41), isArchived: false, folderId: nil)
            let restored = try more(reopened)
            XCTAssertTrue(restored.isCached)
            XCTAssertEqual(restored.availableFolders.map(\.title), ["New"])
            XCTAssertEqual(restored.items.map(\.id.id), [8])
            let ids = wireVector([wireWords(8)])
            let create: [Data] = [wireWords(0xa36396e5) + peer + storyString("3") + ids]
            let rename = wireWords(0x5e5259b6, 1) + peer + wireWords(3)
            let updates: [Data] = [
                rename + storyString("Bad"), rename + storyString("new"),
                wireWords(0x5e5259b6, 4) + peer + wireWords(3) + ids,
                wireWords(0x5e5259b6, 2) + peer + wireWords(3) + ids
            ]
            let order: [Data] = [wireWords(0x8535fbd9) + peer + wireVector([wireWords(3), wireWords(2)])]
            XCTAssertEqual(engine.payloads("stories.createAlbum"), create)
            XCTAssertEqual(engine.payloads("stories.updateAlbum"), updates)
            XCTAssertEqual(engine.payloads("stories.reorderAlbums"), order)
            XCTAssertEqual(engine.payloads("stories.deleteAlbum"), Array(repeating: wireWords(0x8d3456d0) + peer + wireWords(2), count: 2))
        }
    }

    func testAlbumPagesCountSkippedRecordsAndReorderReloadsFromZero() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let a = storyPhoto(8, 100, "eight")
            let b = storyPhoto(9, 200, "nine")
            let full = [a] + Array(repeating: wireWords(0xffadc913, 0, 77, 300, 2100000000), count: 99)
            engine.enqueue("stories.getAlbumStories", [
                .value(storyPage(full, total: 101)), .value(storyPage([b], total: 101)),
                .value(storyPage([b, a], total: 2))
            ])
            engine.enqueue("stories.updateAlbum", [.error("ALBUM_INVALID"), .value(storyAlbum(3, "Three"))])
            let list = PeerStoryListContext(account: account, peerId: PeerId(41), isArchived: false, folderId: 3)
            let head = try loaded(list)
            XCTAssertEqual(head.loadMoreToken, AnyHashable(100))
            XCTAssertEqual(head.items.map(\.id.id), [8])
            XCTAssertEqual(try more(list).items.map(\.id.id), [8, 9])
            XCTAssertTrue(try mutation { list.reorderItemsInFolder(itemIds: [], completion: $0) })
            XCTAssertFalse(try mutation { list.reorderItemsInFolder(itemIds: [0], completion: $0) })
            XCTAssertFalse(try mutation { list.reorderItemsInFolder(itemIds: [9], completion: $0) })
            XCTAssertTrue(try mutation { list.reorderItemsInFolder(itemIds: [9, 8, 9], completion: $0) })
            let reordered = try first(list.state |> filter { !$0.isCached && $0.items.first?.id.id == 9 })
            XCTAssertEqual(reordered.items.map(\.id.id), [9, 8])
            XCTAssertEqual(reordered.totalCount, 2)
            let method = wireWords(0xac806d61) + peer + wireWords(3)
            let requests: [Data] = [method + wireWords(0, 100), method + wireWords(100, 100), method + wireWords(0, 100)]
            let update = wireWords(0x5e5259b6, 8) + peer + wireWords(3)
            let edits: [Data] = [update + wireVector([wireWords(9)]), update + wireVector([wireWords(9), wireWords(8)])]
            XCTAssertEqual(engine.payloads("stories.getAlbumStories"), requests)
            XCTAssertEqual(engine.payloads("stories.updateAlbum"), edits)
            XCTAssertTrue(engine.payloads("stories.getAlbums").isEmpty)
        }
    }

    func testArchiveStopsWhenServerRepeatsTheLastStoryId() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let deleted = Array(repeating: wireWords(0x51e6ee4f, 5), count: 99)
            engine.enqueue("stories.getStoriesArchive", [
                .value(storyPage([storyPhoto(7, 200, "old")] + deleted, total: 200)),
                .value(storyPage([storyPhoto(6, 300, "new")] + deleted, total: 200))
            ])
            let list = PeerStoryListContext(account: account, peerId: PeerId(41), isArchived: true, folderId: nil)
            XCTAssertEqual(try loaded(list).loadMoreToken, AnyHashable(5))
            let end = try more(list)
            XCTAssertNil(end.loadMoreToken)
            XCTAssertEqual(end.totalCount, 2)
            XCTAssertEqual(end.items.map(\.id.id), [6, 7])
            let method = wireWords(0xb4352016) + peer
            let requests: [Data] = [method + wireWords(0, 100), method + wireWords(5, 100)]
            XCTAssertEqual(engine.payloads("stories.getStoriesArchive"), requests)
            XCTAssertTrue(engine.payloads("stories.getPinnedStories").isEmpty)
        }
    }

    func testScopedSearchRetriesAndRejectsRepeatedCursorThenAppliesUpdates() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            engine.enqueue("stories.searchPosts", [
                .value(foundStories([storyPhoto(9, 300, "first")], next: "abc")),
                .error("SEARCH_QUERY_EMPTY"),
                .value(foundStories([storyPhoto(9, 400, "replacement"), storyPhoto(8, 200, "last")], next: "abc"))
            ])
            let list = SearchStoryListContext(account: account, source: .hashtag(PeerId(41), "#tag"))
            let page = try loaded(list)
            XCTAssertEqual(page.loadMoreToken, AnyHashable("abc"))
            XCTAssertEqual(page.totalCount, 23)
            XCTAssertEqual(try more(list), page)
            let end = try more(list)
            XCTAssertNil(end.loadMoreToken)
            XCTAssertEqual(end.items.map(\.storyItem.text), ["replacement", "last"])
            XCTAssertEqual(end.totalCount, 2)
            XCTAssertEqual(try more(list), end)
            let method = wireWords(0xd1810907, 5) + storyString("tag") + peer
            let next = method + storyString("abc") + wireWords(100)
            let requests: [Data] = [method + wireWords(0, 100), next, next]
            XCTAssertEqual(engine.payloads("stories.searchPosts"), requests)
            let item = try XCTUnwrap(page.items.first).storyItem.asStoryItem()
            let views = Stories.Item.Views(seenCount: 42, reactedCount: 1, forwardCount: 0, seenPeerIds: [PeerId(41)], reactions: [], hasList: true)
            account.stateManager.injectStoryUpdates(updates: [
                .added(peerId: PeerId(41), item: .item(item)),
                .updateMyReaction(peerId: PeerId(41), id: 9, reaction: .builtin("❤")),
                .updateViews(peerId: PeerId(41), views: [9: views]),
                .deleted(peerId: PeerId(41), id: 8)
            ])
            let live = try first(list.state |> filter { $0.totalCount == 1 })
            XCTAssertEqual(live.items.map(\.storyItem.text), ["first"])
            XCTAssertEqual(live.items.first?.storyItem.myReaction, .builtin("❤"))
            XCTAssertEqual(live.items.first?.storyItem.views?.seenCount, 42)
            XCTAssertEqual(live.items.first?.storyItem.views?.seenPeers.map(\.id), [PeerId(41)])
        }
    }
}
