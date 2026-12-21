import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"

/// A page of history is answered, a message of it is then deleted on the server, and the notification extension, another
/// process on the same database, applies the deletion and moves the feed's pts past it. The app's record of recent
/// deletions is its own process's, so the page would bring the message back, over a hole it closes, with the deletion
/// behind the stored pts: nothing would ever remove it. A fill whose feed another process moved since the request went
/// out stores nothing and is asked again (`ForeignFeedMark`). Found by the one world's runs (phase C4b.3b-2).
final class AnotherProcessDeletionTests: StateSyncTestCase {
    private func privatePage(_ ids: [Int32]) -> Api.messages.Messages {
        return StateSyncApi.messages(ids.map { StateSyncApi.privateMessage(id: $0, peerUserId: 500, fromUserId: 500, date: self.baseDate + $0) })
    }

    private func channelPage(_ ids: [Int32], pts: Int32) -> Api.messages.Messages {
        return StateSyncApi.channelMessages(pts: pts, ids.map { StateSyncApi.channelPost(id: $0, channelId: 301, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")])
    }

    /// The extension applies an account update at the next pts: the deletion of `deleted`, or one that touches nothing here.
    private func extensionMovesTheAccount(deleting deleted: [MessageId]) {
        self.fixture.anotherProcess { transaction in
            transaction.deleteMessages(deleted, forEachMedia: nil)
            let state = transaction.getState() as! AuthorizedAccountState
            let inner = state.state!
            transaction.setState(state.changedState(AuthorizedAccountState.State(pts: inner.pts + 1, qts: inner.qts, date: inner.date, seq: inner.seq)))
        }
    }

    private func extensionMovesTheChannel(_ channel: PeerId, deleting deleted: [MessageId]) {
        self.fixture.anotherProcess { transaction in
            transaction.deleteMessages(deleted, forEachMedia: nil)
            let state = transaction.getPeerChatState(channel) as! ChannelState
            transaction.setPeerChatState(channel, state: state.withUpdatedPts(state.pts + 1))
        }
    }

    private func holesEntry(_ peerId: PeerId) -> MessageHistoryHolesViewEntry {
        return MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: self.downwardFillDirection(peerId), space: .everywhere, count: 100, userId: nil)
    }

    // MARK: - The old path's fill

    func testAPrivateChatsFillDoesNotBringBackAMessageAnotherProcessDeleted() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        self.extensionMovesTheAccount(deleting: [self.messageId(peerId, 12)])
        self.server.always(getHistory, { _ in .result(self.privatePage([10])) })
        XCTAssertTrue(self.server.release(getHistory, with: .result(self.privatePage([12, 10]))))
        results.wait { !$0.isEmpty }

        XCTAssertNil(self.fixture.message(self.messageId(peerId, 12)), "the fill brought back a message another process deleted")
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)), "the fill was not asked again")
        XCTAssertTrue(self.fixture.holes(peerId: peerId).isEmpty || !self.fixture.holes(peerId: peerId).contains(12))
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, 2)
    }

    func testAChannelsFillDoesNotBringBackAPostAnotherProcessDeleted() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        self.addHistoryFillHole(channel)
        self.server.on(getHistory, .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel)))
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        self.extensionMovesTheChannel(channel, deleting: [self.messageId(channel, 12)])
        self.server.always(getHistory, { _ in .result(self.channelPage([10], pts: 61)) })
        XCTAssertTrue(self.server.release(getHistory, with: .result(self.channelPage([12, 10], pts: 60))))
        results.wait { !$0.isEmpty }

        XCTAssertNil(self.fixture.message(self.messageId(channel, 12)), "the fill brought back a post another process deleted")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 10)), "the fill was not asked again")
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, 2)
    }

    // MARK: - The core path's

    private func runCoreFill(peerId: PeerId, first: Api.messages.Messages, second: Api.messages.Messages, meanwhile: () -> Void) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's fill")
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.on(getHistory, .hold)
        self.stateManager.showHistoryHoles([self.holesEntry(peerId)], pendingReferences: nil)
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        meanwhile()
        self.server.always(getHistory, { _ in .result(second) })
        XCTAssertTrue(self.server.release(getHistory, with: .result(first)))
        self.fixture.eventually {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        self.drainOperationQueue()
        self.stateManager.showHistoryHoles(Set(), pendingReferences: nil)

        XCTAssertNil(self.fixture.message(self.messageId(peerId, 12)), "the fill brought back a message another process deleted")
        XCTAssertGreaterThanOrEqual(self.server.requestNames.filter { $0 == getHistory }.count, 2)
    }

    func testTheCoresFillDoesNotBringBackAMessageAnotherProcessDeleted() throws {
        let peerId = self.seedUserChat(500)
        try self.runCoreFill(peerId: peerId, first: self.privatePage([12, 10]), second: self.privatePage([10]), meanwhile: {
            self.extensionMovesTheAccount(deleting: [self.messageId(peerId, 12)])
        })
    }

    func testTheCoresFillDoesNotBringBackAPostAnotherProcessDeleted() throws {
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        try self.runCoreFill(peerId: channel, first: self.channelPage([12, 10], pts: 60), second: self.channelPage([10], pts: 61), meanwhile: {
            self.extensionMovesTheChannel(channel, deleting: [self.messageId(channel, 12)])
        })
    }

    // MARK: - Revalidation

    /// The target's path: a channel's stored posts 10 and 11, both below its `invalidatedPts`, are asked about; 11 is
    /// deleted on the server after the answer, and by the extension here. The answer does not store it again, and post 10
    /// is validated by the next request.
    func testAChannelsRevalidationDoesNotBringBackAPostAnotherProcessDeleted() {
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 60, invalidatedPts: 60, synchronizedUntilMessageId: nil))
        }
        self.fixture.storeMessage(peerId: channel, id: 10, timestamp: self.baseDate + 10, authorId: nil, text: "ten")
        self.fixture.storeMessage(peerId: channel, id: 11, timestamp: self.baseDate + 11, authorId: nil, text: "eleven")
        self.fixture.removeAllHoles(peerId: channel)
        self.launchIdle()
        self.server.on(getHistory, .hold)

        let queue = Queue(name: "AnotherProcessDeletionTests")
        let contexts = HistoryViewStateValidationContexts(queue: queue, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager)
        let location = ChatLocationInput.peer(peerId: channel, threadId: nil)
        let disposable = self.fixture.postbox.aroundMessageHistoryViewForLocation(location, anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 50, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: [], additionalData: [.peerChatState(channel)]).start(next: { view, _, _ in
            queue.async {
                contexts.updateView(id: 1, view: view, location: location)
            }
        })
        XCTAssertTrue(self.server.waitForRequest(getHistory), "nothing was asked: \(self.server.requestNames)")

        self.extensionMovesTheChannel(channel, deleting: [self.messageId(channel, 11)])
        self.server.always(getHistory, { _ in .result(self.channelPage([10], pts: 61)) })
        XCTAssertTrue(self.server.release(getHistory, with: .result(self.channelPage([11, 10], pts: 60))))
        self.fixture.eventually(timeout: 20.0) {
            return self.fixture.message(self.messageId(channel, 10))?.attributes.contains(where: { $0 is ChannelMessageStateVersionAttribute }) == true
        }
        self.drainOperationQueue()
        disposable.dispose()
        queue.sync {
            contexts.updateView(id: 1, view: nil, location: location)
        }

        XCTAssertNil(self.fixture.message(self.messageId(channel, 11)), "the validation brought back a post another process deleted")
        XCTAssertGreaterThanOrEqual(self.server.requestNames.filter { $0 == getHistory }.count, 2)
    }

    // MARK: - A commit of another process that moves nothing here

    /// The app's own writes move the account's pts all the time: without another process's commit the answer is stored.
    func testAFillIsStoredWhenOnlyThisProcessMovedTheFeed() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        self.fixture.seedAccount(state: self.state(pts: 101))
        XCTAssertTrue(self.server.release(getHistory, with: .result(self.privatePage([12, 10]))))
        results.wait { !$0.isEmpty }

        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 12)))
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, 1)
    }

    /// Another process's commit that leaves the chat's feed where it was (the extension storing another channel's post)
    /// does not drop the answer.
    func testAFillIsStoredWhenAnotherProcessMovedAnotherFeed() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        self.extensionMovesTheChannel(channel, deleting: [])
        XCTAssertTrue(self.server.release(getHistory, with: .result(self.privatePage([12, 10]))))
        results.wait { !$0.isEmpty }

        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 12)))
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, 1)
    }
}
