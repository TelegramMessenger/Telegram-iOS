import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// H-v (M5's decision 0, both paths): the revalidation of a channel's posts below its `invalidatedPts`
/// (`HistoryViewStateValidationContexts`) never deletes a post it could not confirm deleted, and never stores again a
/// post deleted while its request was in flight (D2's rule, as every history fill).
final class HistoryValidationSafetyTests: StateSyncTestCase {
    private let getHistory = "messages.getHistory"

    /// A channel with posts 10 and 11 stored, both below the channel's `invalidatedPts` (no version attribute), so a
    /// view of it validates them.
    private func seedStaleChannel() -> PeerId {
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 60, invalidatedPts: 60, synchronizedUntilMessageId: nil))
        }
        self.fixture.storeMessage(peerId: channel, id: 10, timestamp: self.baseDate, authorId: nil, text: "ten")
        self.fixture.storeMessage(peerId: channel, id: 11, timestamp: self.baseDate + 1, authorId: nil, text: "eleven")
        self.fixture.removeAllHoles(peerId: channel)
        return channel
    }

    private func post(_ id: Int32) -> Api.Message {
        return StateSyncApi.channelPost(id: id, channelId: 301, date: self.baseDate + id - 10)
    }

    /// Opens a view of the channel and keeps it until `until` holds or 5 s pass.
    private func validate(_ peerId: PeerId, tag: MessageTags? = nil, until: () -> Bool) {
        let queue = Queue(name: "HistoryValidationSafetyTests")
        let contexts = HistoryViewStateValidationContexts(queue: queue, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId)
        let location = ChatLocationInput.peer(peerId: peerId, threadId: nil)
        let disposable = self.fixture.postbox.aroundMessageHistoryViewForLocation(location, anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 50, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: tag.map { .tag($0) }, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: [], additionalData: [.peerChatState(peerId)]).start(next: { view, _, _ in
            queue.async {
                contexts.updateView(id: 1, view: view, location: location)
            }
        })
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline && !until() {
            self.server.flush()
            Thread.sleep(forTimeInterval: 0.01)
        }
        disposable.dispose()
        queue.sync {
            contexts.updateView(id: 1, view: nil, location: location)
        }
    }

    /// The answer leaves out post 11; its confirmation (`channels.getMessages`) fails. Post 11 stays stored (it was
    /// deleted before the fix: a failed confirmation counted every candidate as removed).
    func testAFailedConfirmationDeletesNothing() {
        let channel = self.seedStaleChannel()
        self.server.on(self.getHistory, .result(StateSyncApi.channelMessages(pts: 60, [self.post(10)], chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")])))
        self.server.on(Name.channelsGetMessages, .error(code: 420, text: "FLOOD_WAIT_5"))

        self.validate(channel, until: { self.server.requestNames.contains(Name.channelsGetMessages) })
        XCTAssertTrue(self.server.requestNames.contains(Name.channelsGetMessages), "no confirmation was asked: \(self.server.requestNames)")
        self.fixture.transaction { _ in }

        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)), "a failed confirmation deleted post 11")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 10)))
    }

    /// Post 12, never stored here, is deleted while the validation's getHistory is in flight (an update deleting it
    /// lands); the answer, produced before, still holds it. It is not stored.
    func testAPostDeletedDuringTheRequestIsNotStoredAgain() {
        let channel = self.seedStaleChannel()
        self.server.on(self.getHistory, .hold)

        let answered = Atomic<Bool>(value: false)
        self.validate(channel, until: {
            if !answered.with({ $0 }) && self.server.requestNames.contains(self.getHistory) {
                self.fixture.transaction { transaction -> Void in
                    transaction.deleteMessages([self.messageId(channel, 12)], forEachMedia: nil)
                }
                let _ = answered.swap(true)
                let _ = self.server.release(self.getHistory, with: .result(StateSyncApi.channelMessages(pts: 60, [self.post(10), self.post(11), self.post(12)], chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")])))
                return false
            }
            return answered.with { $0 } && self.fixture.message(self.messageId(channel, 10))?.attributes.contains(where: { $0 is ChannelMessageStateVersionAttribute }) == true
        })
        self.fixture.transaction { _ in }

        XCTAssertTrue(answered.with { $0 }, "the validation sent no getHistory: \(self.server.requestNames)")
        XCTAssertNil(self.fixture.message(self.messageId(channel, 12)), "the validation stored a post deleted while it was in flight")
    }

    /// M5's decision 0 as approved, the final review's M-3: a failed confirmation is asked again only after a backoff.
    /// The answer leaves out post 11 and every confirmation fails, so post 11 stays below `invalidatedPts`. New posts
    /// arrive every 100 ms (already current, so they need no validation) and each emits the view. Before the backoff
    /// every emission sent post 11's batch again, for as long as the error lasted; now the first backoff (1 s) holds it.
    func testAFailedConfirmationIsAskedAgainOnlyAfterABackoff() {
        let channel = self.seedStaleChannel()
        self.server.always(self.getHistory, { _ in .result(StateSyncApi.channelMessages(pts: 60, [self.post(10)], chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")])) })
        self.server.always(Name.channelsGetMessages, { _ in .error(code: 420, text: "FLOOD_WAIT_5") })

        let start = Date()
        var nextPost: Int32 = 20
        var lastPostAt = start
        self.validate(channel, until: {
            if Date().timeIntervalSince(lastPostAt) > 0.1 {
                lastPostAt = Date()
                let message = StoreMessage(id: self.messageId(channel, nextPost), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate + nextPost, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "new", attributes: [ChannelMessageStateVersionAttribute(pts: 61)], media: [])
                nextPost += 1
                self.fixture.transaction { transaction -> Void in
                    let _ = transaction.addMessages([message], location: .UpperHistoryBlock)
                }
            }
            return Date().timeIntervalSince(start) > 0.8
        })
        self.fixture.transaction { _ in }

        let asked = self.server.requestNames.filter { $0 == self.getHistory }.count
        XCTAssertEqual(asked, 1, "the unsettled batch was sent again \(asked - 1) times within 0.8 s")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
    }

    /// V-1 (M5b's decision 0, both paths): a tagged view's batch untags only the posts its confirmation finds gone or no
    /// longer tagged. Posts 10 and 11 are pinned below `invalidatedPts`; the pinned search's answer leaves 11 out, and
    /// `channels.getMessages` finds it still pinned: it stays in the pinned list. Before, every left-out post of a tagged
    /// batch was untagged before the confirmation was even asked, so a post left out by the page's limit left the list.
    func testATaggedPostTheConfirmationFindsKeepsItsTag() {
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 60, invalidatedPts: 60, synchronizedUntilMessageId: nil))
            let messages = [10, 11].map { id -> StoreMessage in
                return StoreMessage(id: MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: Int32(id)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + Int32(id) - 10, flags: [.Incoming], tags: [.pinned], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "post", attributes: [], media: [])
            }
            let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        }
        self.fixture.removeAllHoles(peerId: channel)
        let chats = [StateSyncApi.broadcastChannel(id: 301, title: "C301")]
        self.server.on("messages.search", .result(StateSyncApi.channelMessages(pts: 60, [StateSyncApi.channelPost(id: 10, channelId: 301, date: self.baseDate, pinned: true)], chats: chats)))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 60, [StateSyncApi.channelPost(id: 11, channelId: 301, date: self.baseDate + 1, pinned: true)], chats: chats)))

        self.validate(channel, tag: .pinned, until: {
            return self.server.requestNames.contains(Name.channelsGetMessages) && self.fixture.message(self.messageId(channel, 10))?.attributes.contains(where: { $0 is ChannelMessageStateVersionAttribute }) == true
        })
        self.fixture.transaction { _ in }

        XCTAssertTrue(self.server.requestNames.contains(Name.channelsGetMessages), "no confirmation was asked: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.message(self.messageId(channel, 11))?.tags.contains(.pinned), true, "a post the confirmation found pinned was untagged")
    }
}
