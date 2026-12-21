import XCTest
import TelegramCore
@testable import NewsFeedSupport

final class NewsPostVotesTests: XCTestCase {
    private let channel = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(1))

    private func message(_ id: Int32) -> EngineMessage.Id {
        return EngineMessage.Id(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: id)
    }

    func testAVoteGoesOutAtOnceWhenNoneIsInFlight() {
        var queue = NewsPostVoteQueue()
        XCTAssertEqual(queue.cast(.like, messageId: self.message(1)), NewsPostVoteRequest(messageId: self.message(1), vote: .like))
    }

    /// No load-more goes out while a dislike waits to be sent or for its answer, so the next posts follow it (the server
    /// team, 2026-12-16; the review of 2026-12-16: a load-more sent between two dislikes was cancelled by the second's
    /// answer, losing its batch).
    func testADislikeOutOrQueuedHoldsLoadMore() {
        var queue = NewsPostVoteQueue()
        XCTAssertFalse(queue.holdsLoadMore)
        let _ = queue.cast(.like, messageId: self.message(1))
        XCTAssertFalse(queue.holdsLoadMore)
        XCTAssertNil(queue.cast(.dislike, messageId: self.message(2)))
        XCTAssertTrue(queue.holdsLoadMore)
        XCTAssertEqual(queue.finished(answered: true).next, NewsPostVoteRequest(messageId: self.message(2), vote: .dislike))
        XCTAssertTrue(queue.holdsLoadMore)
        XCTAssertNil(queue.finished(answered: true).next)
        queue.dislikeEndHandled()
        XCTAssertFalse(queue.holdsLoadMore)
    }

    // A dislike's answer is handled a turn after its request ends (the tail cut): until then it still holds the load-more,
    // or the bottom edge could send one that the cut cancels (the review of 2026-12-17).
    func testAFinishedDislikeHoldsLoadMoreUntilItsEndIsHandled() {
        var queue = NewsPostVoteQueue()
        let _ = queue.cast(.dislike, messageId: self.message(1))
        XCTAssertNil(queue.finished(answered: true).next)
        XCTAssertTrue(queue.holdsLoadMore)
        queue.dislikeEndHandled()
        XCTAssertFalse(queue.holdsLoadMore)
    }

    func testAFinishedLikeHoldsNothing() {
        var queue = NewsPostVoteQueue()
        let _ = queue.cast(.like, messageId: self.message(1))
        XCTAssertNil(queue.finished(answered: true).next)
        XCTAssertFalse(queue.holdsLoadMore)
    }

    func testUndosLikeWaitsForTheDislikeItTakesBack() {
        var queue = NewsPostVoteQueue()
        XCTAssertEqual(queue.cast(.dislike, messageId: self.message(1)), NewsPostVoteRequest(messageId: self.message(1), vote: .dislike))
        XCTAssertNil(queue.cast(.like, messageId: self.message(1)))
        XCTAssertEqual(queue.finished(answered: true).next, NewsPostVoteRequest(messageId: self.message(1), vote: .like))
        XCTAssertNil(queue.finished(answered: true).next)
    }

    func testVotesGoOutInTheOrderTheyWereCast() {
        var queue = NewsPostVoteQueue()
        XCTAssertNotNil(queue.cast(.dislike, messageId: self.message(1)))
        XCTAssertNil(queue.cast(.like, messageId: self.message(2)))
        XCTAssertNil(queue.cast(.like, messageId: self.message(1)))
        XCTAssertEqual(queue.finished(answered: true).next, NewsPostVoteRequest(messageId: self.message(2), vote: .like))
        XCTAssertEqual(queue.finished(answered: true).next, NewsPostVoteRequest(messageId: self.message(1), vote: .like))
        XCTAssertNil(queue.finished(answered: true).next)
        XCTAssertEqual(queue.cast(.dislike, messageId: self.message(3)), NewsPostVoteRequest(messageId: self.message(3), vote: .dislike))
    }

    // An Undo's like the server took brings its post back into the stored feed (`ForYouFeedContext.setPostDisliked`):
    // the queue names it as the like ends (the review of 2026-12-17).
    func testAnUndosLikeTakenRestoresItsPost() {
        var queue = NewsPostVoteQueue()
        let _ = queue.cast(.dislike, messageId: self.message(1))
        XCTAssertNil(queue.cast(.like, messageId: self.message(1)))
        let dislikeEnd = queue.finished(answered: true)
        XCTAssertEqual(dislikeEnd.next, NewsPostVoteRequest(messageId: self.message(1), vote: .like))
        XCTAssertNil(dislikeEnd.restoredPost)
        let likeEnd = queue.finished(answered: true)
        XCTAssertNil(likeEnd.next)
        XCTAssertEqual(likeEnd.restoredPost, self.message(1))
    }

    // A like that never landed leaves the post out, as the server still has it disliked.
    func testAnUndosLikeNotTakenRestoresNothing() {
        var queue = NewsPostVoteQueue()
        let _ = queue.cast(.dislike, messageId: self.message(1))
        let _ = queue.cast(.like, messageId: self.message(1))
        let _ = queue.finished(answered: true)
        XCTAssertNil(queue.finished(answered: false).restoredPost)
    }

    // Disliked again after the Undo: the like's answer restores nothing, the dislike cast since going out after it.
    func testALikeTakenBeforeADislikeAgainRestoresNothing() {
        var queue = NewsPostVoteQueue()
        let _ = queue.cast(.dislike, messageId: self.message(1))
        XCTAssertNil(queue.cast(.like, messageId: self.message(1)))
        XCTAssertNil(queue.cast(.dislike, messageId: self.message(1)))
        let _ = queue.finished(answered: true)
        let likeEnd = queue.finished(answered: true)
        XCTAssertEqual(likeEnd.next, NewsPostVoteRequest(messageId: self.message(1), vote: .dislike))
        XCTAssertNil(likeEnd.restoredPost)
    }

    // Another post's dislike still to come does not keep this one out.
    func testALikeTakenWithAnotherPostsDislikeToComeRestoresItsPost() {
        var queue = NewsPostVoteQueue()
        let _ = queue.cast(.like, messageId: self.message(1))
        XCTAssertNil(queue.cast(.dislike, messageId: self.message(2)))
        XCTAssertEqual(queue.finished(answered: true).restoredPost, self.message(1))
    }
}
