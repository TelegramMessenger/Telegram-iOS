import Foundation
import XCTest
import Postbox
@testable import TelegramCore

final class StoryStarsQueueTests: XCTestCase {
    private func add(_ queue: inout StoryStarsQueue, _ count: Int32, privacy: TelegramPaidReactionPrivacy? = nil, max: Int32 = 2500, randomId: Int64 = 1) -> Int32 {
        return queue.add(count: count, privacy: privacy, maxCount: max, randomId: randomId)
    }

    func testTapsAddUpInOneBatch() {
        var queue = StoryStarsQueue()
        XCTAssertEqual(self.add(&queue, 1, randomId: 10), 1)
        XCTAssertEqual(self.add(&queue, 1, randomId: 11), 1)
        XCTAssertEqual(self.add(&queue, 50, randomId: 12), 50)
        XCTAssertEqual(queue.open, StoryStarsBatch(randomId: 10, count: 52, privacy: nil))
        XCTAssertEqual(queue.committed, [])
    }

    func testABatchStopsAtTheMaximum() {
        var queue = StoryStarsQueue()
        XCTAssertEqual(self.add(&queue, 90, max: 100), 90)
        XCTAssertEqual(self.add(&queue, 20, max: 100), 10)
        XCTAssertEqual(self.add(&queue, 1, max: 100), 0)
        XCTAssertEqual(queue.open?.count, 100)
    }

    func testTheLastChosenPrivacyIsSent() {
        var queue = StoryStarsQueue()
        _ = self.add(&queue, 1, privacy: .anonymous)
        _ = self.add(&queue, 1)
        XCTAssertEqual(queue.open?.privacy, .anonymous)
        _ = self.add(&queue, 1, privacy: .default)
        XCTAssertEqual(queue.open?.privacy, .default)
        queue.setPrivacy(.anonymous)
        XCTAssertEqual(queue.commit()?.privacy, .anonymous)
        queue.setPrivacy(.default)
        XCTAssertEqual(queue.committed.first?.privacy, .anonymous, "a batch being sent changed")
    }

    func testAChosenNameReachesTheBatchesThatWait() {
        var queue = StoryStarsQueue()
        _ = queue.add(count: 1, privacy: .default, maxCount: 100, randomId: 1)
        _ = queue.commit()
        _ = queue.add(count: 2, privacy: .default, maxCount: 100, randomId: 2)
        _ = queue.commit()
        _ = queue.add(count: 3, privacy: nil, maxCount: 100, randomId: 3)
        queue.setPrivacy(.anonymous)
        XCTAssertEqual(queue.committed.map(\.privacy), [.default, .anonymous], "the first is on its way already")
        XCTAssertEqual(queue.open?.privacy, .anonymous)
    }

    func testUndoBeforeCommitTakesEverythingBack() {
        var queue = StoryStarsQueue()
        _ = self.add(&queue, 5)
        XCTAssertTrue(queue.cancel())
        XCTAssertNil(queue.open)
        XCTAssertNil(queue.commit())
        XCTAssertFalse(queue.cancel())
    }

    func testUndoAfterCommitDoesNothing() {
        var queue = StoryStarsQueue()
        _ = self.add(&queue, 5)
        let batch = queue.commit()
        XCTAssertEqual(batch?.count, 5)
        XCTAssertFalse(queue.cancel())
        XCTAssertEqual(queue.committed, [batch].compactMap { $0 })
    }

    func testUndoDuringASendTakesBackOnlyTheNew() {
        var queue = StoryStarsQueue()
        _ = self.add(&queue, 5)
        _ = queue.commit()
        _ = self.add(&queue, 3, randomId: 2)
        XCTAssertTrue(queue.cancel())
        XCTAssertNil(queue.open)
        XCTAssertEqual(queue.committed.map(\.count), [5])
    }

    func testOneBatchIsSentAtATime() {
        var queue = StoryStarsQueue()
        _ = self.add(&queue, 5, randomId: 1)
        XCTAssertEqual(queue.commit()?.randomId, 1)
        _ = self.add(&queue, 3, randomId: 2)
        XCTAssertNil(queue.commit())
        XCTAssertEqual(queue.finish()?.randomId, 2)
        XCTAssertNil(queue.finish())
        XCTAssertEqual(queue.committed, [])
    }

    /// The stored story and the pending value change at different moments; a screen shows neither twice nor drops one.
    func testTheShownCountIsTheSameInEitherOrder() {
        let sending = PendingStoryStars(undoable: 3, sending: 5, storedCount: 2)
        let accepted = PendingStoryStars(undoable: 3, sending: 0, storedCount: 7)
        XCTAssertEqual(2 + sending.added(toStored: 2), 10)
        XCTAssertEqual(7 + sending.added(toStored: 7), 10, "the story changed first")
        XCTAssertEqual(2 + accepted.added(toStored: 2), 10, "the pending value changed first")
        XCTAssertEqual(7 + accepted.added(toStored: 7), 10)
        XCTAssertEqual(PendingStoryStars(undoable: 0, sending: 0, storedCount: 2).added(toStored: 2), 0, "refused")
        XCTAssertEqual(PendingStoryStars(undoable: 0, sending: 0, storedCount: 7).added(toStored: 9), 0, "sent from another device too")
        XCTAssertEqual(PendingStoryStars(undoable: 1, sending: 5, storedCount: nil).added(toStored: 0), 6)
    }

    /// A list can hold a story no store has, and can have loaded one after its Stars were counted.
    func testAListItemCountsAcceptedStarsOnce() {
        let account = PaidStoryFixtures.peer(1)
        let stars = StoryStarsSent(count: 5, privacy: .default, isNamed: true, accountPeerId: account)
        func item(myCount: Int32, total: Int32) -> EngineStoryItem {
            let stored = PaidStoryFixtures.item(media: TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []), views: PaidStoryFixtures.views(reactions: [MessageReaction(value: .stars, count: total, chosenOrder: -1)]), myPaidReactionCount: myCount)
            return PaidStoryFixtures.engineItem(stored)
        }
        let counted = _internal_engineStoryWithStars(item(myCount: 2, total: 10), isChannel: true, stars: stars, storedCount: 7)
        XCTAssertEqual(counted?.myPaidReactionCount, 7)
        XCTAssertEqual(counted?.views?.reactions.first?.count, 15)
        XCTAssertEqual(counted?.views?.topReactors.map(\.count), [5])
        XCTAssertNil(_internal_engineStoryWithStars(item(myCount: 7, total: 15), isChannel: true, stars: stars, storedCount: 7))
        XCTAssertEqual(_internal_engineStoryWithStars(item(myCount: 2, total: 10), isChannel: true, stars: stars, storedCount: nil)?.myPaidReactionCount, 7)
        let personal = _internal_engineStoryWithStars(item(myCount: 2, total: 10), isChannel: false, stars: stars, storedCount: 7)
        XCTAssertEqual(personal?.myPaidReactionCount, 7)
        XCTAssertEqual(personal?.views?.reactions.first?.count, 10)
    }

    private func listItem(myCount: Int32, privacy: TelegramPaidReactionPrivacy?) -> EngineStoryItem {
        return PaidStoryFixtures.engineItem(PaidStoryFixtures.item(media: TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []), myPaidReactionCount: myCount, myPaidReactionPrivacy: privacy))
    }

    /// The amount sheet opens under the name the story says these Stars have.
    func testAListItemTakesTheNameStarsWentOutUnder() {
        let account = PaidStoryFixtures.peer(1)
        let named = StoryStarsSent(count: 5, privacy: .anonymous, isNamed: true, accountPeerId: account)
        XCTAssertEqual(_internal_engineStoryWithStars(self.listItem(myCount: 0, privacy: nil), isChannel: false, stars: named, storedCount: 5)?.myPaidReactionPrivacy, .anonymous)
        // Sent without a name: the server keeps the one the earlier Stars have.
        let unnamed = StoryStarsSent(count: 5, privacy: .default, isNamed: false, accountPeerId: account)
        XCTAssertEqual(_internal_engineStoryWithStars(self.listItem(myCount: 2, privacy: .anonymous), isChannel: false, stars: unnamed, storedCount: 7)?.myPaidReactionPrivacy, .anonymous)
    }

    func testAListItemChangesTheNameOfItsStars() {
        XCTAssertEqual(_internal_engineStoryWithStarsPrivacy(self.listItem(myCount: 5, privacy: .default), privacy: .anonymous)?.myPaidReactionPrivacy, .anonymous)
        XCTAssertNil(_internal_engineStoryWithStarsPrivacy(self.listItem(myCount: 5, privacy: .anonymous), privacy: .anonymous))
        XCTAssertNil(_internal_engineStoryWithStarsPrivacy(self.listItem(myCount: 0, privacy: nil), privacy: .anonymous), "no Stars, no name")
    }
}
