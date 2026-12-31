import Foundation
import XCTest
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

/// `updateStoryExtendedMedia` brings a bought story's media: every stored copy unlocks where it is, and open viewers are told.
final class StoryExtendedMediaTests: StateSyncTestCase {
    private let userId: Int64 = 200

    private func locked(id: Int32) -> Api.StoryItem {
        return PaidStoryApi.story(id: id, media: PaidStoryApi.paid(PaidStoryApi.preview), date: self.baseDate, expires: self.baseDate + 86400)
    }

    private func push(_ update: Api.Update) {
        self.server.push(StateSyncApi.updates([update], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.server.droppedPushes, 0, "a push reached no update sink")
    }

    private func pushUnlock(id: Int32, media: Api.MessageExtendedMedia = PaidStoryApi.full(PaidStoryApi.video(id: 5, alternativeIds: [6]))) {
        self.push(.updateStoryExtendedMedia(.init(peer: StateSyncApi.peerUser(self.userId), storyId: id, extendedMedia: [media])))
    }

    private func storedItem(_ peerId: PeerId, _ id: Int32) -> Stories.Item? {
        return self.fixture.transaction { transaction -> Stories.Item? in
            if case let .item(item)? = transaction.getStory(id: StoryId(peerId: peerId, id: id))?.get(Stories.StoredItem.self) {
                return item
            }
            return nil
        } ?? nil
    }

    private func activeItems(_ peerId: PeerId) -> [Stories.Item] {
        return self.fixture.transaction { transaction -> [Stories.Item] in
            return transaction.getStoryItems(peerId: peerId).compactMap { entry in
                if case let .item(item)? = entry.value.get(Stories.StoredItem.self) {
                    return item
                }
                return nil
            }
        } ?? []
    }

    private func unlockEvents(_ recorder: SignalRecorder<[InternalStoryUpdate]>, _ peerId: PeerId, _ id: Int32) -> [(media: Media, alternativeMediaList: [Media])] {
        return recorder.values.flatMap { $0 }.compactMap { update in
            if case let .unlocked(updatePeerId, updateId, media, alternativeMediaList) = update, updatePeerId == peerId, updateId == id {
                return (media, alternativeMediaList)
            }
            return nil
        }
    }

    private func assertUnlocked(_ item: Stories.Item?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(item?.paid, Stories.Item.Paid(amount: 50, state: .unlocked), file: file, line: line)
        XCTAssertEqual((item?.media as? TelegramMediaFile)?.fileId.id, 5, file: file, line: line)
        XCTAssertEqual(item?.alternativeMediaList.compactMap { ($0 as? TelegramMediaFile)?.fileId.id }, [6], file: file, line: line)
    }

    /// The story as it is stored once it left the active list: by id only.
    private func storeByIdOnly(_ peerId: PeerId, _ item: Stories.Item) {
        self.fixture.transaction { transaction in
            transaction.setStory(id: StoryId(peerId: peerId, id: item.id), value: CodableEntry(Stories.StoredItem.item(item))!)
        }
    }

    private func lockedItem(_ peerId: PeerId, id: Int32) -> Stories.Item {
        return PaidStoryFixtures.item(id: id, media: TelegramMediaImage(imageId: lockedStoryMediaId(peerId: peerId, storyId: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []), paid: Stories.Item.Paid(amount: 50, state: .locked(dimensions: nil, videoDuration: nil)))
    }

    func testAnActiveLockedStoryUnlocks() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        let events = self.fixture.observe(self.stateManager.storyUpdates)
        self.managerQueueRoundTrip()
        self.push(.updateStory(.init(peer: StateSyncApi.peerUser(self.userId), story: self.locked(id: 1))))
        XCTAssertEqual(self.storedItem(user, 1)?.paid?.isLocked, true)

        self.pushUnlock(id: 1)
        self.assertUnlocked(self.storedItem(user, 1))
        XCTAssertEqual(self.activeItems(user).count, 1)
        self.assertUnlocked(self.activeItems(user).first)
        let unlocks = self.unlockEvents(events, user, 1)
        XCTAssertEqual(unlocks.count, 1)
        XCTAssertEqual((unlocks.first?.media as? TelegramMediaFile)?.fileId.id, 5)
    }

    func testAnExpiredStoryUnlocksWithoutBecomingActive() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.managerQueueRoundTrip()
        self.storeByIdOnly(user, self.lockedItem(user, id: 1))

        self.pushUnlock(id: 1)
        self.assertUnlocked(self.storedItem(user, 1))
        XCTAssertTrue(self.activeItems(user).isEmpty)
    }

    func testAStoredListCopyUnlocks() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.managerQueueRoundTrip()
        let key = ValueBoxKey(length: 9)
        key.setInt64(0, value: user.toInt64())
        key.setInt8(8, value: 0)
        let cacheId = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPeerStoryListHeads, key: key)
        let item = self.lockedItem(user, id: 1)
        self.fixture.transaction { transaction in
            transaction.putItemCacheEntry(id: cacheId, entry: CodableEntry(CachedPeerStoryListHead(items: [.item(item)], pinnedIds: [], totalCount: 1, folders: []))!)
        }

        self.pushUnlock(id: 1)
        let cached = self.fixture.transaction { transaction -> CachedPeerStoryListHead? in
            return transaction.retrieveItemCacheEntry(id: cacheId)?.get(CachedPeerStoryListHead.self)
        } ?? nil
        XCTAssertEqual(cached?.items.count, 1)
        guard case let .item(cachedItem)? = cached?.items.first else {
            return XCTFail("the cached list lost its item")
        }
        self.assertUnlocked(cachedItem)
        // By id too: the copy a later preview of the story is read against.
        self.assertUnlocked(self.storedItem(user, 1))
        XCTAssertTrue(self.activeItems(user).isEmpty)
    }

    func testAnUnknownStoryStoresNothingButTellsViewers() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        let events = self.fixture.observe(self.stateManager.storyUpdates)
        self.managerQueueRoundTrip()

        self.pushUnlock(id: 1)
        XCTAssertNil(self.storedItem(user, 1))
        XCTAssertTrue(self.activeItems(user).isEmpty)
        XCTAssertEqual(self.unlockEvents(events, user, 1).count, 1)
    }

    func testAPreviewInTheUpdateIsIgnored() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        let events = self.fixture.observe(self.stateManager.storyUpdates)
        self.managerQueueRoundTrip()
        self.push(.updateStory(.init(peer: StateSyncApi.peerUser(self.userId), story: self.locked(id: 1))))
        let before = self.storedItem(user, 1)

        self.pushUnlock(id: 1, media: PaidStoryApi.preview)
        XCTAssertNotNil(before)
        XCTAssertEqual(self.storedItem(user, 1), before)
        XCTAssertEqual(self.unlockEvents(events, user, 1).count, 0)
    }

    func testAFreeStoryIsLeftAlone() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.managerQueueRoundTrip()
        self.push(.updateStory(.init(peer: StateSyncApi.peerUser(self.userId), story: PaidStoryApi.story(id: 1, media: PaidStoryApi.photo(id: 7), date: self.baseDate, expires: self.baseDate + 86400))))
        let before = self.storedItem(user, 1)

        self.pushUnlock(id: 1)
        XCTAssertNotNil(before)
        XCTAssertEqual(self.storedItem(user, 1), before)
    }

    private func requestMedia(_ id: StoryId) -> (outcome: String?, refreshes: Int) {
        let refreshes = Atomic<Int>(value: 0)
        let outcome = Atomic<String?>(value: nil)
        let disposable = requestStoryExtendedMedia(id, postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, refresh: {
            _ = refreshes.modify { $0 + 1 }
            return .complete()
        }).start(error: { _ in
            _ = outcome.swap("unavailable")
        }, completed: {
            _ = outcome.swap("answered")
        })
        self.fixture.eventually { outcome.with { $0 } != nil }
        disposable.dispose()
        return (outcome.with { $0 }, refreshes.with { $0 })
    }

    /// The buyer paid: a server that has trouble for a moment must not bring "Unlock" back.
    func testATransientErrorDoesNotEndTheWaitForABoughtStory() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.server.on("stories.getExtendedMedia", .error(code: 500, text: "INTERNAL"))
        self.server.on("stories.getExtendedMedia", .result(StateSyncApi.updates([], date: self.baseDate + 2, seq: 0)))
        let result = self.requestMedia(StoryId(peerId: user, id: 1))
        XCTAssertEqual(result.outcome, "answered")
        XCTAssertEqual(result.refreshes, 0)
        XCTAssertEqual(self.server.requests.filter { $0.name == "stories.getExtendedMedia" }.count, 2)
    }

    func testADefiniteErrorEndsTheWaitAndLoadsTheStory() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.server.on("stories.getExtendedMedia", .error(code: 400, text: "STORY_ID_INVALID"))
        let result = self.requestMedia(StoryId(peerId: user, id: 1))
        XCTAssertEqual(result.outcome, "unavailable")
        XCTAssertEqual(result.refreshes, 1)
    }
}
