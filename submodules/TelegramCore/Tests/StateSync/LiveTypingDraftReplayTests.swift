import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// A bot's live draft (a streamed reply) through `FinalStateReplayer.applyReplay`. The bot's message that ends the stream
/// replaces the draft, and an update for the same draft that the server delivers after that message (dated no later)
/// must not start the draft again: it would draw a second copy of the reply below the message. A later update with the
/// same id is a new reply, and someone else's message does not end the bot's draft.
final class LiveTypingDraftReplayTests: StateSyncTestCase {
    private let botId: Int64 = 500
    private let draftId: Int64 = 77

    private var location: PeerAndThreadId {
        return PeerAndThreadId(peerId: StateSyncFixture.userPeerId(self.botId), threadId: nil)
    }

    private func replay(_ build: (inout AccountMutableState) -> Void) {
        let snapshot = self.state(pts: 100)
        let replayer = FinalStateReplayer(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, encryptionProvider: UnusedEncryptionProvider(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), messagesRemovedContext: MessagesRemovedContext())
        let initialState = AccountInitialState(state: snapshot, peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var state = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        build(&state)
        let finalState = AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
        let applied = self.fixture.transaction { transaction -> Bool in
            return replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction) != nil
        }
        XCTAssertEqual(applied, true)
    }

    private func draftUpdate(_ state: inout AccountMutableState, id: Int64, text: String, timestamp: Int32? = nil, threadId: Int64? = nil) {
        state.addPeerLiveTypingDraftUpdate(peerAndThreadId: PeerAndThreadId(peerId: self.location.peerId, threadId: threadId), id: id, timestamp: timestamp ?? (self.baseDate + 1), peerId: self.location.peerId, canStop: true, keepOnStop: false, content: .plain(text: text, entities: []))
    }

    private func botMessage(_ id: Int32, text: String, threadId: Int64? = nil) -> StoreMessage {
        return StoreMessage(id: .Id(self.messageId(self.location.peerId, id)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: self.baseDate + 2, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: self.location.peerId, text: text, attributes: [], media: [])
    }

    private func currentDraft(threadId: Int64? = nil) -> (id: Int64, stableId: UInt32, text: String)? {
        let location = PeerAndThreadId(peerId: self.location.peerId, threadId: threadId)
        return self.fixture.transaction { transaction -> (id: Int64, stableId: UInt32, text: String)? in
            return transaction.getCurrentTypingDraft(location: location).map { ($0.id, $0.stableId, $0.text) }
        } ?? nil
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.seedUserChat(self.botId)
    }

    /// The stream as the bot sends it: two draft updates, then the message.
    private func streamAndFinish() -> UInt32? {
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time") }
        let draftStableId = self.currentDraft()?.stableId
        XCTAssertEqual(self.currentDraft()?.text, "Once upon a time")
        self.replay { $0.addMessages([self.botMessage(10, text: "Once upon a time, there was a clock.")], location: .UpperHistoryBlock) }
        XCTAssertNil(self.currentDraft())
        return draftStableId
    }

    func testTheMessageTakesOverTheDraftsRowWhenALastUpdateComesWithIt() {
        // The server can send the draft's last update and the message in one batch.
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        let draftStableId = self.currentDraft()?.stableId
        XCTAssertNotNil(draftStableId)
        self.replay {
            self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time")
            $0.addMessages([self.botMessage(10, text: "Once upon a time, there was a clock.")], location: .UpperHistoryBlock)
        }
        XCTAssertNil(self.currentDraft())
        XCTAssertEqual(self.fixture.message(self.messageId(self.location.peerId, 10))?.stableId, draftStableId)
    }

    func testOnlyOneMessageOfABatchTakesOverTheDraftsRow() {
        // Two messages in one batch after a stored draft: the first takes its row, the second keeps its own.
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        let draftStableId = self.currentDraft()?.stableId
        XCTAssertNotNil(draftStableId)
        self.replay {
            $0.addMessages([self.botMessage(10, text: "Once upon a time."), self.botMessage(11, text: "The end.")], location: .UpperHistoryBlock)
        }
        let first = self.fixture.message(self.messageId(self.location.peerId, 10))?.stableId
        let second = self.fixture.message(self.messageId(self.location.peerId, 11))?.stableId
        XCTAssertEqual(first, draftStableId)
        XCTAssertNotNil(second)
        XCTAssertNotEqual(first, second)
    }

    func testOnlyOneMessageTakesOverTheDraftsRowWhenTheBatchIsSplit() {
        // Any other operation between two messages (here a draft update) splits them into two add operations.
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        let draftStableId = self.currentDraft()?.stableId
        XCTAssertNotNil(draftStableId)
        self.replay {
            $0.addMessages([self.botMessage(10, text: "Once upon a time.")], location: .UpperHistoryBlock)
            self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time")
            $0.addMessages([self.botMessage(11, text: "The end.")], location: .UpperHistoryBlock)
        }
        let first = self.fixture.message(self.messageId(self.location.peerId, 10))?.stableId
        let second = self.fixture.message(self.messageId(self.location.peerId, 11))?.stableId
        XCTAssertEqual(first, draftStableId)
        XCTAssertNotNil(second)
        XCTAssertNotEqual(first, second)
    }

    func testSomeoneElsesMessageDoesNotTakeTheDraftsRow() {
        // The account's own message (sent from another device) must not turn the bot's partial reply into it.
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        let draftStableId = self.currentDraft()?.stableId
        XCTAssertNotNil(draftStableId)
        let own = StoreMessage(id: .Id(self.messageId(self.location.peerId, 10)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + 2, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "Stop", attributes: [], media: [])
        self.replay { $0.addMessages([own], location: .UpperHistoryBlock) }
        XCTAssertNotNil(self.fixture.message(self.messageId(self.location.peerId, 10)))
        XCTAssertNotEqual(self.fixture.message(self.messageId(self.location.peerId, 10))?.stableId, draftStableId)
    }

    func testTheMessageTakesOverTheDraftsRow() {
        let draftStableId = self.streamAndFinish()
        XCTAssertNotNil(draftStableId)
        XCTAssertEqual(self.fixture.message(self.messageId(self.location.peerId, 10))?.stableId, draftStableId)
    }

    func testALateUpdateOfTheReplacedDraftDoesNotStartItAgain() {
        let _ = self.streamAndFinish()
        // Dated before the message, in its second, and in the next one (dates are whole seconds).
        for offset: Int32 in [1, 2, 3] {
            self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time, there was a clock", timestamp: self.baseDate + offset) }
            XCTAssertNil(self.currentDraft(), "dated +\(offset)")
        }
    }

    func testANewDraftAfterTheMessageStillShows() {
        let _ = self.streamAndFinish()
        self.replay { self.draftUpdate(&$0, id: self.draftId + 1, text: "And then") }
        XCTAssertEqual(self.currentDraft()?.id, self.draftId + 1)
    }

    func testALateUpdateAfterAStopDoesNotStartTheDraftAgain() {
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        self.replay { $0.addPeerLiveTypingDraftStop(peerAndThreadId: self.location, randomId: self.draftId, timestamp: self.baseDate + 2) }
        XCTAssertNil(self.currentDraft())
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time") }
        XCTAssertNil(self.currentDraft())
    }

    func testAReplyThatReusesTheDraftIdStillStreams() {
        // A bot can use one draft id for every reply: an update dated a few seconds after the message is the next one.
        let _ = self.streamAndFinish()
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "And then", timestamp: self.baseDate + 6) }
        XCTAssertEqual(self.currentDraft()?.text, "And then")
    }

    func testAMessageFromSomeoneElseDoesNotEndTheDraft() {
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        // The account's own message (sent from another device) cancels the draft but does not end it.
        let own = StoreMessage(id: .Id(self.messageId(self.location.peerId, 10)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + 2, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "Stop", attributes: [], media: [])
        self.replay { $0.addMessages([own], location: .UpperHistoryBlock) }
        XCTAssertNil(self.currentDraft())
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time") }
        XCTAssertEqual(self.currentDraft()?.text, "Once upon a time")
    }

    func testALocalStopDropsTheStreamsLateUpdates() {
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        // Stopped at server time +2; the bot's updates still on their way are dated up to a few seconds later.
        let _ = self.fixture.transaction { transaction -> Void in
            applyTypingDraftStop(transaction: transaction, peerAndThreadId: self.location, randomId: self.draftId, stoppedAt: self.baseDate + 2)
        }
        XCTAssertNil(self.currentDraft())
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time", timestamp: self.baseDate + 4) }
        XCTAssertNil(self.currentDraft())
        // The bot's next reply, with the same id.
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Another story", timestamp: self.baseDate + 30) }
        XCTAssertEqual(self.currentDraft()?.text, "Another story")
    }

    func testAStopAfterSomeoneElsesMessageInOneBatchEndsTheDraft() {
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        let own = StoreMessage(id: .Id(self.messageId(self.location.peerId, 10)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + 2, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "Stop", attributes: [], media: [])
        self.replay {
            $0.addMessages([own], location: .UpperHistoryBlock)
            $0.addPeerLiveTypingDraftStop(peerAndThreadId: self.location, randomId: self.draftId, timestamp: self.baseDate + 2)
        }
        XCTAssertNil(self.currentDraft())
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time", timestamp: self.baseDate + 4) }
        XCTAssertNil(self.currentDraft())
    }

    func testTheStopButtonsCompletionStopsADraftThatCameBack() {
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        let _ = self.fixture.transaction { transaction -> Void in
            applyTypingDraftStop(transaction: transaction, peerAndThreadId: self.location, randomId: self.draftId, stoppedAt: self.baseDate + 2)
        }
        // A slow link: the bot streamed on, and an update dated past the pressed stop's window brings the draft back.
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time", timestamp: self.baseDate + 9) }
        XCTAssertEqual(self.currentDraft()?.text, "Once upon a time")
        // The request completes at +12: the draft goes, and the bot's updates up to then are late.
        let _ = self.fixture.transaction { transaction -> Void in
            applyConfirmedTypingDraftStop(transaction: transaction, peerAndThreadId: self.location, randomId: self.draftId, stoppedAt: self.baseDate + 12)
        }
        XCTAssertNil(self.currentDraft())
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time, there", timestamp: self.baseDate + 14) }
        XCTAssertNil(self.currentDraft())
    }

    func testAStopInTheBatchOfSomeoneElsesMessageEndsTheDraft() {
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon") }
        let own = StoreMessage(id: .Id(self.messageId(self.location.peerId, 10)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + 2, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "Stop", attributes: [], media: [])
        self.replay {
            $0.addPeerLiveTypingDraftStop(peerAndThreadId: self.location, randomId: self.draftId, timestamp: self.baseDate + 2)
            $0.addMessages([own], location: .UpperHistoryBlock)
        }
        XCTAssertNil(self.currentDraft())
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time", timestamp: self.baseDate + 3) }
        XCTAssertNil(self.currentDraft())
    }

    func testAMessageInAnotherTopicDoesNotEndATopicsDraft() {
        // Each topic streams a reply; a thread draft is stored under its topic and peer-wide, where the latest is.
        let otherDraftId = self.draftId + 11
        self.replay { self.draftUpdate(&$0, id: otherDraftId, text: "Elsewhere", threadId: 6) }
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon", threadId: 5) }
        XCTAssertEqual(self.currentDraft(threadId: 5)?.id, self.draftId)
        XCTAssertEqual(self.currentDraft(threadId: 6)?.id, otherDraftId)
        XCTAssertEqual(self.currentDraft()?.id, self.draftId)
        // Topic 6's reply ends with its message, which also cancels the peer-wide copy (topic 5's draft).
        self.replay { $0.addMessages([self.botMessage(10, text: "Elsewhere, done.", threadId: 6)], location: .UpperHistoryBlock) }
        XCTAssertNil(self.currentDraft(threadId: 6))
        XCTAssertNil(self.currentDraft())
        // Topic 5's draft has not ended: its next update shows in the topic and peer-wide, even dated in the same second.
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time", timestamp: self.baseDate + 2, threadId: 5) }
        XCTAssertEqual(self.currentDraft(threadId: 5)?.text, "Once upon a time")
        XCTAssertEqual(self.currentDraft()?.text, "Once upon a time")
        // Topic 6's late update is dropped in both places.
        self.replay { self.draftUpdate(&$0, id: otherDraftId, text: "Elsewhere, do", timestamp: self.baseDate + 2, threadId: 6) }
        XCTAssertNil(self.currentDraft(threadId: 6))
        XCTAssertEqual(self.currentDraft()?.id, self.draftId)
    }

    func testADraftReplacedWithinOneBatchIsNotStartedAgainByALateUpdate() {
        // The draft's first update and the message come in one batch: there was never a stored draft to replace.
        self.replay {
            self.draftUpdate(&$0, id: self.draftId, text: "Once upon")
            $0.addMessages([self.botMessage(10, text: "Once upon a time.")], location: .UpperHistoryBlock)
        }
        XCTAssertNil(self.currentDraft())
        self.replay { self.draftUpdate(&$0, id: self.draftId, text: "Once upon a time") }
        XCTAssertNil(self.currentDraft())
    }
}
