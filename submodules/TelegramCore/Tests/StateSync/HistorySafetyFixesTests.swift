import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// M5b's decision 0 (both paths): three writes that hid or brought back history. T-1, the thread opener's close of the
/// ids its fill filled, closed one id past each range; V-2, an older channel invalidation lowered `invalidatedPts`; S-1,
/// the calendar stored a message deleted while its request was in flight. (V-1 is `HistoryValidationSafetyTests`'.)
final class HistorySafetyFixesTests: StateSyncTestCase {
    /// T-1: closing the ids 10...20 a thread's opening fill filled leaves 21, the next comment, in its hole. The opener
    /// read the fill's half-open index ranges as closed ones and closed 10...21, so comment 21 was never loaded.
    func testTheThreadOpenerClosesOnlyTheIdsItsFillFilled() {
        let group = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(401))
        let threadId: Int64 = 5
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: group, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 100)
            replyThreadCloseFilledHoles(transaction: transaction, peerId: group, threadId: threadId, indices: IndexSet(integersIn: 10 ... 20))
        }
        let holes = self.fixture.transaction { transaction -> IndexSet in
            return transaction.getThreadIndexHoles(peerId: group, threadId: threadId, namespace: Namespaces.Message.Cloud)
        } ?? IndexSet()
        XCTAssertFalse(holes.contains(15))
        XCTAssertTrue(holes.contains(21), "the opener closed one id past what its fill filled")
        XCTAssertTrue(holes.contains(9))
    }

    /// V-2: replaying an invalidation older than the stored one leaves `invalidatedPts` where it is. It was set without
    /// `max`, so an older pts lowered it and posts it had marked for revalidation counted as valid.
    func testAnOlderInvalidationDoesNotLowerTheStoredOne() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(300, pts: 80, storedMessageId: 10)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 80, invalidatedPts: 80, synchronizedUntilMessageId: nil))
        }
        let replayer = FinalStateReplayer(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, encryptionProvider: UnusedEncryptionProvider(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), messagesRemovedContext: MessagesRemovedContext())
        let initialState = AccountInitialState(state: self.state(pts: 100), peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var state = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        state.updateChannelInvalidationPts(channel, invalidationPts: 60)
        let finalState = AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
        let applied = self.fixture.transaction { transaction -> Bool in
            return replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction) != nil
        }
        XCTAssertEqual(applied, true)
        XCTAssertEqual(self.fixture.channelState(channel)?.invalidatedPts, 80, "an older invalidation lowered invalidatedPts")
    }

    /// S-1: a calendar page's messages are stored as a history fill stores its answer: not one deleted while the request
    /// was in flight (D2). The calendar stored them with a plain `addMessages`, so the deleted message came back.
    func testACalendarPageDoesNotStoreAMessageDeletedWhileItWasInFlight() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        let sentAt = FetchedAnswerAge.now()
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessages([self.messageId(channel, 12)], forEachMedia: nil)
        }
        guard let message = StoreMessage(apiMessage: StateSyncApi.channelPost(id: 12, channelId: 301, date: self.baseDate), accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: false) else {
            XCTFail("the post did not parse")
            return
        }
        self.fixture.transaction { transaction -> Void in
            storeSparseCalendarMessages(transaction: transaction, messages: [message], sentAt: sentAt)
        }
        XCTAssertNil(self.fixture.message(self.messageId(channel, 12)), "the calendar stored a message deleted while its request was in flight")
    }

    /// M-6 (M5b's review): a calendar answer too old to store stores nothing and says so, which makes its page be asked
    /// again (`loadSparseCalendarPage`, which needs an `Account`), instead of a page whose days stay blank.
    func testACalendarAnswerTooOldToStoreSaysSo() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        let defaultMaximum = FetchedAnswerAge.maximum
        defer {
            FetchedAnswerAge.maximum = defaultMaximum
        }
        FetchedAnswerAge.maximum = 0.2
        guard let message = StoreMessage(apiMessage: StateSyncApi.channelPost(id: 12, channelId: 301, date: self.baseDate), accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: false) else {
            XCTFail("the post did not parse")
            return
        }
        let old = FetchedAnswerAge.now() - 1.0
        let storedOld = self.fixture.transaction { transaction -> Bool in
            return storeSparseCalendarMessages(transaction: transaction, messages: [message], sentAt: old)
        }
        XCTAssertEqual(storedOld, false, "a too-old answer was reported stored")
        XCTAssertNil(self.fixture.message(self.messageId(channel, 12)), "a too-old answer was stored")
        let storedFresh = self.fixture.transaction { transaction -> Bool in
            return storeSparseCalendarMessages(transaction: transaction, messages: [message], sentAt: FetchedAnswerAge.now())
        }
        XCTAssertEqual(storedFresh, true)
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 12)))
    }
}
