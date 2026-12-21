import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getReplies = "messages.getReplies"

/// The Lean sync core M5b plan's rulings where the old path differs, one test each on both targets: on
/// `TelegramCoreTests` the test pins today's behaviour (the defect the ruling removes), on `TelegramCoreTestsLeanSyncCore`
/// the ruling. The opener's T-4 and the list's S-2 and S-3 need an `Account`, which the harness has not: their core
/// halves are `LeanSyncCoreOpenerTests` and `LeanSyncCoreSparseTests`; T-3 and T-5 are the machine's guarded commit and
/// preemption (`HistoryTests.lean`); S-4 is the sparse source's (`LeanSyncCoreSparseTests`).
final class HistoryRulingsM5bTests: StateSyncTestCase {
    private var corePath: Bool {
        return StateSyncFixture.useLeanSyncCore
    }

    private let chats = [StateSyncApi.broadcastChannel(id: 301, title: "C301")]

    /// A channel with posts 10 and 11 stored, both below its `invalidatedPts`, and no hole.
    private func seedStaleChannel(threadId: Int64? = nil) -> PeerId {
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 60, invalidatedPts: 60, synchronizedUntilMessageId: nil))
            let messages = [10, 11].map { id -> StoreMessage in
                return StoreMessage(id: MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: Int32(id)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: self.baseDate + Int32(id) - 10, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "post", attributes: [], media: [])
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

    /// Views of the channel (or its thread), each validated as `AccountViewTracker` validates it on this target, kept until
    /// `until` holds or `timeout` passes.
    private func validate(_ peerId: PeerId, threadId: Int64? = nil, views: Int = 1, timeout: Double = 5.0, until: () -> Bool) {
        let queue = Queue(name: "HistoryRulingsM5bTests")
        let contexts = HistoryViewStateValidationContexts(queue: queue, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager)
        let location = ChatLocationInput.peer(peerId: peerId, threadId: threadId)
        var disposables: [Disposable] = []
        for viewId in 1 ... views {
            disposables.append(self.fixture.postbox.aroundMessageHistoryViewForLocation(location, anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 50, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: [], additionalData: [.peerChatState(peerId)]).start(next: { view, _, _ in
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

    /// Ruling V-4: a left-out post the confirmation finds still there is stamped current. Today it is not, so it is asked
    /// again for ever.
    func testAFoundPostIsStamped() {
        let channel = self.seedStaleChannel()
        self.launchIdle()
        self.server.always(getHistory, { _ in .result(StateSyncApi.channelMessages(pts: 60, [self.post(10)], chats: self.chats)) })
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 60, [self.post(11)], chats: self.chats)) })

        self.validate(channel, until: { self.isCurrent(self.messageId(channel, 10)) && self.server.requestNames.contains(Name.channelsGetMessages) && (!self.corePath || self.isCurrent(self.messageId(channel, 11))) })
        self.fixture.transaction { _ in }

        XCTAssertTrue(self.isCurrent(self.messageId(channel, 10)))
        XCTAssertEqual(self.isCurrent(self.messageId(channel, 11)), self.corePath, self.corePath ? "the core path did not stamp a found post" : "the old path stamped a found post")
    }

    /// Ruling V-6: two views of the channel validate its posts once. Today each view validates them.
    func testTwoViewsValidateOnce() {
        let channel = self.seedStaleChannel()
        self.launchIdle()
        self.server.always(getHistory, { _ in .result(StateSyncApi.channelMessages(pts: 60, [self.post(10), self.post(11)], chats: self.chats)) })

        self.validate(channel, views: 2, until: { self.isCurrent(self.messageId(channel, 11)) && self.server.requestNames.filter { $0 == getHistory }.count >= (self.corePath ? 1 : 2) })
        Thread.sleep(forTimeInterval: 0.3)
        self.server.flush()

        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, self.corePath ? 1 : 2)
    }

    /// Ruling V-7: a hole added over the batch's run while its request is in flight: the commit writes nothing. Today the
    /// answer is written.
    func testAGapWrittenMeanwhileWritesNothing() {
        let channel = self.seedStaleChannel()
        self.launchIdle()
        self.server.on(getHistory, .hold)
        self.server.on(getHistory, .hold)
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 60, [self.post(11)], chats: self.chats)) })

        var released = false
        self.validate(channel, timeout: 8.0, until: {
            if !released && self.server.requestNames.contains(getHistory) {
                // In a tag's space: the plain view stays as it is (a changed view would cancel the old path's batch), and
                // the core's guard counts a hole added by any writer in any space.
                self.fixture.transaction { transaction -> Void in
                    transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.pinned), range: 11 ... 11)
                }
                released = true
                let _ = self.server.release(getHistory, with: .result(StateSyncApi.channelMessages(pts: 60, [self.post(10)], chats: self.chats)))
                return false
            }
            return released && (self.isCurrent(self.messageId(channel, 10)) || self.server.requestNames.filter { $0 == getHistory }.count >= 2)
        })
        self.server.dropHeld()

        XCTAssertTrue(released, "no validation was sent: \(self.server.requestNames)")
        XCTAssertEqual(self.isCurrent(self.messageId(channel, 10)), !self.corePath, self.corePath ? "the core path wrote a page sent before a gap" : "the old path guarded its write")
    }

    /// Ruling V-3: a thread's batch answered `notModified` stamps its posts. Today it stamps nothing.
    func testANotModifiedThreadStampsItsPosts() {
        let channel = self.seedStaleChannel(threadId: 5)
        self.launchIdle()
        self.server.always(getReplies, { _ in .result(Api.messages.Messages.messagesNotModified(.init(count: 2))) })

        self.validate(channel, threadId: 5, timeout: 3.0, until: { self.isCurrent(self.messageId(channel, 10)) && self.isCurrent(self.messageId(channel, 11)) })

        XCTAssertTrue(self.server.requestNames.contains(getReplies), "no thread validation was sent: \(self.server.requestNames)")
        XCTAssertEqual(self.isCurrent(self.messageId(channel, 10)), self.corePath)
    }

    /// Ruling V-5: a failed batch is asked again after a backoff with no emission of the view. Today a quiet view never
    /// asks again.
    func testAFailedBatchIsAskedAgainWithoutAnEmission() {
        let channel = self.seedStaleChannel()
        self.launchIdle()
        self.server.on(getHistory, .error(code: 500, text: "INTERNAL"))
        self.server.always(getHistory, { _ in .result(StateSyncApi.channelMessages(pts: 60, [self.post(10), self.post(11)], chats: self.chats)) })

        self.validate(channel, timeout: 4.0, until: { self.isCurrent(self.messageId(channel, 11)) })

        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, self.corePath ? 2 : 1)
        XCTAssertEqual(self.isCurrent(self.messageId(channel, 11)), self.corePath)
    }

    /// Ruling T-2: the thread opener's fill of a thread the server reported comments for, answered empty, closes
    /// nothing. Today an empty thread page closes the whole range.
    func testAnEmptyPageOfAThreadWithCommentsClosesNothing() {
        let group = self.seedChannel(400, pts: 20, storedMessageId: nil)
        self.launchIdle()
        self.server.always(getReplies, { _ in .result(StateSyncApi.channelMessages(pts: 20, [], chats: [StateSyncApi.broadcastChannel(id: 400, title: "G")])) })
        let entry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: group, namespace: Namespaces.Message.Cloud, threadId: 5)), direction: .range(start: self.messageId(group, Int32.max - 1), end: self.messageId(group, 1)), space: .everywhere, count: 40, userId: nil)

        let result: FetchMessageHistoryHoleResult??
        if self.corePath {
            result = self.fixture.wait(self.stateManager.fillOpenerHole(entry, occupied: true), timeout: 10.0)
        } else {
            result = self.fixture.wait(fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: group, threadId: 5), namespace: Namespaces.Message.Cloud, direction: entry.direction, space: .everywhere, count: 40), timeout: 10.0)
        }

        XCTAssertNotNil(result ?? nil, "the fill ended without a result")
        XCTAssertEqual((result ?? nil)?.removedIndices.isEmpty, self.corePath)
    }
}
