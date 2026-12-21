import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getReplies = "messages.getReplies"

/// Revalidation on the core path (M5b Task 5): a channel view's posts below the channel's `invalidatedPts` go to the
/// history machine as `validation` wants (`HistoryViewStateValidationContexts` → `showHistoryValidations`), which sends
/// the old path's request, confirms what the answer leaves out, and commits guarded by the gaps. Only on
/// `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreValidationTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    private let chats = [StateSyncApi.broadcastChannel(id: 301, title: "C301")]

    /// A channel with posts `ids` (10 and 11) stored, all below its `invalidatedPts` (no version attribute), and no hole.
    private func seedStaleChannel(threadId: Int64? = nil, tags: MessageTags = [], ids: [Int32] = [10, 11]) -> PeerId {
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 60, invalidatedPts: 60, synchronizedUntilMessageId: nil))
            let messages = ids.map { id -> StoreMessage in
                return StoreMessage(id: MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: self.baseDate + id - 10, flags: [.Incoming], tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "post", attributes: [], media: [])
            }
            let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        }
        self.fixture.removeAllHoles(peerId: channel)
        if let threadId {
            self.fixture.transaction { transaction -> Void in
                transaction.closeHistoryRange(peerId: channel, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
            }
        }
        return channel
    }

    private func post(_ id: Int32) -> Api.Message {
        return StateSyncApi.channelPost(id: id, channelId: 301, date: self.baseDate + id - 10)
    }

    private func isCurrent(_ id: MessageId) -> Bool {
        guard let message = self.fixture.message(id) else {
            return false
        }
        return message.attributes.contains(where: { ($0 as? ChannelMessageStateVersionAttribute).map { $0.pts >= 60 } ?? false })
    }

    /// Opens `views` views of the channel (or of its thread), each with its own validation context on the core path, and
    /// keeps them until `until` holds or `timeout` passes.
    private func validate(_ peerId: PeerId, threadId: Int64? = nil, tag: MessageTags? = nil, views: Int = 1, timeout: Double = 5.0, until: () -> Bool) {
        let queue = Queue(name: "LeanSyncCoreValidationTests")
        let contexts = HistoryViewStateValidationContexts(queue: queue, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager)
        let location = ChatLocationInput.peer(peerId: peerId, threadId: threadId)
        var disposables: [Disposable] = []
        for viewId in 1 ... views {
            disposables.append(self.fixture.postbox.aroundMessageHistoryViewForLocation(location, anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 50, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: tag.map { .tag($0) }, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: [], additionalData: [.peerChatState(peerId)]).start(next: { view, _, _ in
                queue.async {
                    contexts.updateView(id: Int32(viewId), view: view, location: location)
                }
            }))
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline && !until() {
            self.server.flush()
            Thread.sleep(forTimeInterval: 0.01)
        }
        for disposable in disposables {
            disposable.dispose()
        }
        queue.sync {
            for viewId in 1 ... views {
                contexts.updateView(id: Int32(viewId), view: nil, location: location)
            }
        }
    }

    /// V-4: the answer holds post 10 and leaves 11 out; the confirmation finds 11. Both are stamped current, and the
    /// request was the old path's (getHistory over the run, through the machine).
    func testAPostTheConfirmationFindsIsStamped() {
        let channel = self.seedStaleChannel()
        self.launchIdle()
        self.server.on(getHistory, .result(StateSyncApi.channelMessages(pts: 60, [self.post(10)], chats: self.chats)))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 60, [self.post(11)], chats: self.chats)))

        self.validate(channel, until: { self.isCurrent(self.messageId(channel, 10)) && self.isCurrent(self.messageId(channel, 11)) })

        XCTAssertTrue(self.isCurrent(self.messageId(channel, 10)), "the answer's post was not stamped")
        XCTAssertTrue(self.isCurrent(self.messageId(channel, 11)), "a post the confirmation found was not stamped")
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, 1)
        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.channelsGetMessages }.count, 1)
    }

    /// M7, the owner's ruling "Open chat is visible (Recommended)": an open channel's revalidation is not held by a
    /// catch-up: its request goes while the launch's getDifference is still out.
    func testAnOpenChannelsRevalidationIsNotHeld() {
        let channel = self.seedStaleChannel()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.server.on(getHistory, .result(StateSyncApi.channelMessages(pts: 60, [self.post(10), self.post(11)], chats: self.chats)))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))

        self.validate(channel, timeout: 3.0, until: { self.server.requestNames.contains(getHistory) })

        XCTAssertTrue(self.server.requestNames.contains(getHistory), "the open channel's revalidation waited for the catch-up")
        XCTAssertEqual(self.server.heldNames, [Name.getDifference])
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
    }

    /// The confirmation finds post 11 gone: it is deleted, post 10 stamped.
    func testAPostTheConfirmationFindsGoneIsDeleted() {
        let channel = self.seedStaleChannel()
        self.launchIdle()
        self.server.on(getHistory, .result(StateSyncApi.channelMessages(pts: 60, [self.post(10)], chats: self.chats)))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 60, [], chats: self.chats)))

        self.validate(channel, until: { self.fixture.message(self.messageId(channel, 11)) == nil })

        XCTAssertNil(self.fixture.message(self.messageId(channel, 11)), "a post the confirmation found gone stayed")
        XCTAssertTrue(self.isCurrent(self.messageId(channel, 10)))
    }

    /// V-7: a hole is added over the batch's run while its request is in flight; the commit writes nothing (`raced`)
    /// and the batch is asked again after the backoff.
    func testAGapWrittenMeanwhileWritesNothing() {
        let channel = self.seedStaleChannel()
        self.launchIdle()
        self.server.on(getHistory, .hold)
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 60, [self.post(11)], chats: self.chats)))
        self.server.on(getHistory, .hold)

        var released = false
        var stampedAfterRaced = false
        self.validate(channel, timeout: 8.0, until: {
            if !released && self.server.requestNames.contains(getHistory) {
                self.fixture.transaction { transaction -> Void in
                    transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 11 ... 11)
                }
                released = true
                let _ = self.server.release(getHistory, with: .result(StateSyncApi.channelMessages(pts: 60, [self.post(10)], chats: self.chats)))
                return false
            }
            if released && self.isCurrent(self.messageId(channel, 10)) {
                stampedAfterRaced = true
                return true
            }
            return released && self.server.requestNames.filter { $0 == getHistory }.count >= 2
        })
        self.server.dropHeld()

        XCTAssertTrue(released, "no validation was sent: \(self.server.requestNames)")
        XCTAssertFalse(stampedAfterRaced, "a validation sent before a gap wrote its answer")
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, 2, "the raced batch was not asked again: \(self.server.requestNames)")
    }

    /// V-3: a thread's batch answered `notModified` stamps its posts.
    func testANotModifiedThreadStampsItsPosts() {
        let channel = self.seedStaleChannel(threadId: 5)
        self.launchIdle()
        self.server.on(getReplies, .result(Api.messages.Messages.messagesNotModified(.init(count: 2))))

        self.validate(channel, threadId: 5, until: { self.isCurrent(self.messageId(channel, 10)) && self.isCurrent(self.messageId(channel, 11)) })

        XCTAssertTrue(self.server.requestNames.contains(getReplies), "no thread validation was sent: \(self.server.requestNames)")
        XCTAssertTrue(self.isCurrent(self.messageId(channel, 10)) && self.isCurrent(self.messageId(channel, 11)), "notModified stamped nothing")
    }

    /// I-1 (the final review): on a pinned view, a post the server no longer has (`getMessages` does not return it) is
    /// deleted, not untagged and stamped as if current.
    func testATaggedPostTheServerNoLongerHasIsDeleted() {
        let channel = self.seedStaleChannel(tags: [.pinned])
        self.launchIdle()
        self.server.on("messages.search", .result(StateSyncApi.channelMessages(pts: 60, [StateSyncApi.channelPost(id: 10, channelId: 301, date: self.baseDate, pinned: true)], chats: self.chats)))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 60, [], chats: self.chats)))

        self.validate(channel, tag: .pinned, until: { self.fixture.message(self.messageId(channel, 11)) == nil })

        XCTAssertNil(self.fixture.message(self.messageId(channel, 11)), "a pinned post the server no longer has was kept")
    }

    /// I-2 (the final review): a found post the page left out is written from the confirmation's copy before it is stamped:
    /// an edit made in the gap is not stamped away.
    func testAFoundPostIsWrittenAsTheServerHasIt() {
        let channel = self.seedStaleChannel()
        self.launchIdle()
        self.server.on(getHistory, .result(StateSyncApi.channelMessages(pts: 60, [self.post(10)], chats: self.chats)))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 60, [StateSyncApi.channelPost(id: 11, channelId: 301, date: self.baseDate + 1, text: "edited in the gap", editDate: self.baseDate + 50)], chats: self.chats)))

        self.validate(channel, until: { self.isCurrent(self.messageId(channel, 11)) })

        XCTAssertTrue(self.isCurrent(self.messageId(channel, 11)))
        XCTAssertEqual(self.fixture.message(self.messageId(channel, 11))?.text, "edited in the gap", "a found post was stamped without the server's copy")
    }

    /// V-6: two views of the channel validate its posts once.
    func testTwoViewsShareOneValidation() {
        let channel = self.seedStaleChannel()
        self.launchIdle()
        self.server.always(getHistory, { _ in .result(StateSyncApi.channelMessages(pts: 60, [self.post(10), self.post(11)], chats: self.chats)) })

        self.validate(channel, views: 2, until: { self.isCurrent(self.messageId(channel, 10)) && self.isCurrent(self.messageId(channel, 11)) })

        XCTAssertTrue(self.isCurrent(self.messageId(channel, 11)))
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, 1, "two views validated the same posts twice")
    }

    /// V-5: the first request fails (transient); the view stays quiet, and the batch is asked again after the backoff.
    func testAFailedValidationIsAskedAgainWithoutAnEmission() {
        let channel = self.seedStaleChannel()
        self.launchIdle()
        self.server.on(getHistory, .error(code: 500, text: "INTERNAL"))
        self.server.on(getHistory, .result(StateSyncApi.channelMessages(pts: 60, [self.post(10), self.post(11)], chats: self.chats)))

        self.validate(channel, timeout: 10.0, until: { self.isCurrent(self.messageId(channel, 10)) && self.isCurrent(self.messageId(channel, 11)) })

        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, 2, "the failed batch was not asked again: \(self.server.requestNames)")
        XCTAssertTrue(self.isCurrent(self.messageId(channel, 10)) && self.isCurrent(self.messageId(channel, 11)))
    }

    /// The ids a held validation's `getHistory` asks for: above its `minId`, below its `maxId`.
    private func askedRange(_ request: ScriptedRequest) -> ClosedRange<Int32>? {
        func argument(_ name: String) -> Int32? {
            guard let range = request.arguments.range(of: "\(name): ") else {
                return nil
            }
            return Int32(request.arguments[range.upperBound...].prefix(while: { $0.isNumber || $0 == "-" }))
        }
        guard let maxId = argument("maxId"), let minId = argument("minId"), minId + 1 <= maxId - 1 else {
            return nil
        }
        return (minId + 1) ... (maxId - 1)
    }

    /// M-3 (M5b's review): a view's run grows while its first batch is in flight (a scroll to older posts). The batch is
    /// kept, and only the posts it does not hold are cut into a new one, so no post is asked twice; cut afresh, the run's
    /// one batch held the posts just validated, and the machine sent it as soon as the first committed.
    func testARunThatGrewWhileABatchWasInFlightAsksNoPostTwice() {
        let ids = Array(Int32(50) ... 109)
        let channel = self.seedStaleChannel(ids: ids)
        self.launchIdle()
        self.server.always(getHistory, { _ in .hold })

        let queue = Queue(name: "LeanSyncCoreValidationTests")
        let contexts = HistoryViewStateValidationContexts(queue: queue, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager)
        let location = ChatLocationInput.peer(peerId: channel, threadId: nil)
        let seen = Atomic<Int>(value: 0)
        let open: (Int) -> Disposable = { count in
            return self.fixture.postbox.aroundMessageHistoryViewForLocation(location, anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: count, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: [], additionalData: [.peerChatState(channel)]).start(next: { view, _, _ in
                queue.async {
                    contexts.updateView(id: 1, view: view, location: location)
                    let _ = seen.modify { $0 + 1 }
                }
            })
        }
        var asked: [ClosedRange<Int32>] = []
        var released = 0
        let releaseHeld: () -> Void = {
            let held = self.server.requests.filter { $0.name == getHistory }
            while released < held.count {
                guard let range = self.askedRange(held[released]) else {
                    XCTFail("unreadable getHistory: \(held[released].arguments)")
                    released = held.count
                    return
                }
                asked.append(range)
                released += 1
                let posts = ids.filter { range.contains($0) }.map { self.post($0) }
                let _ = self.server.release(getHistory, with: .result(StateSyncApi.channelMessages(pts: 60, posts, chats: self.chats)))
            }
        }
        let wait: (Double, () -> Bool) -> Void = { timeout, until in
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline && !until() {
                self.server.flush()
                Thread.sleep(forTimeInterval: 0.01)
            }
        }

        // The top of the channel: one batch, held.
        let small = open(20)
        wait(5.0, { self.server.requestNames.contains(getHistory) })
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, 1, "the first view's batch was not sent: \(self.server.requestNames)")
        // The view now holds every post: one run of 60.
        let before = seen.with { $0 }
        let large = open(200)
        small.dispose()
        wait(5.0, { seen.with { $0 } > before })
        Thread.sleep(forTimeInterval: 0.2)
        wait(10.0, {
            releaseHeld()
            return ids.allSatisfy { self.isCurrent(self.messageId(channel, $0)) }
        })
        large.dispose()
        queue.sync {
            contexts.updateView(id: 1, view: nil, location: location)
        }
        self.server.dropHeld()

        XCTAssertTrue(ids.allSatisfy { self.isCurrent(self.messageId(channel, $0)) }, "not every post was validated; asked \(asked)")
        for (i, a) in asked.enumerated() {
            for b in asked[(i + 1)...] where a.overlaps(b) {
                XCTFail("a post was asked twice: \(a) and \(b), of \(asked)")
            }
        }
    }
}
