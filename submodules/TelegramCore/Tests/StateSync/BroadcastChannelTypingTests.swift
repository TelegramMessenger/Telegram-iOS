import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// Typing in a broadcast channel through `FinalStateReplayer.applyReplay` (issue #385). Nobody types in a broadcast
/// channel: the app never sends typing to one (`requestActivity`), and an `updateChannelUserTyping` the server addresses
/// to one (the channel itself typing, as when someone writes in its discussion group as the channel) is dropped, as
/// TDLib drops it, so the channel's header and chat-list row never show it. Speaking in its live stream stays, and
/// typing in its discussion group, a supergroup, is kept for the group and its comment threads.
final class BroadcastChannelTypingTests: StateSyncTestCase {
    private func replayedTyping(_ build: (inout AccountMutableState) -> Void) -> [PeerActivitySpace: [PeerId: PeerInputActivity?]]? {
        let snapshot = self.state(pts: 100)
        let replayer = FinalStateReplayer(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, encryptionProvider: UnusedEncryptionProvider(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), messagesRemovedContext: MessagesRemovedContext())
        let initialState = AccountInitialState(state: snapshot, peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var state = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        build(&state)
        let finalState = AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
        return self.fixture.transaction { transaction -> [PeerActivitySpace: [PeerId: PeerInputActivity?]]? in
            return replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction)?.updatedTypingActivities
        } ?? nil
    }

    private func seedGroup(_ id: Int64) -> PeerId {
        let peerId = StateSyncFixture.channelPeerId(id)
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "G\(id)", isBroadcast: false), state: nil)
        return peerId
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.fixture.seedAccount(state: self.state(pts: 100))
    }

    func testTheChannelTypingInItsOwnBroadcastIsDropped() {
        let channel = self.seedChannel(300, pts: nil, storedMessageId: nil)
        let typing = self.replayedTyping {
            $0.addPeerInputActivity(chatPeerId: PeerActivitySpace(peerId: channel, category: .global), peerId: channel, activity: .typingText)
            $0.addPeerInputActivity(chatPeerId: PeerActivitySpace(peerId: channel, category: .thread(10)), peerId: channel, activity: .typingText)
        }
        XCTAssertNotNil(typing)
        XCTAssertNil(typing?[PeerActivitySpace(peerId: channel, category: .global)] ?? nil)
        XCTAssertNil(typing?[PeerActivitySpace(peerId: channel, category: .thread(10))] ?? nil)
    }

    func testSpeakingInABroadcastsLiveStreamIsKept() {
        let channel = self.seedChannel(300, pts: nil, storedMessageId: nil)
        let speaker = self.seedUserChat(500)
        let typing = self.replayedTyping {
            $0.addPeerInputActivity(chatPeerId: PeerActivitySpace(peerId: channel, category: .voiceChat), peerId: speaker, activity: .speakingInGroupCall(timestamp: self.baseDate))
        }
        XCTAssertEqual(typing?[PeerActivitySpace(peerId: channel, category: .voiceChat)]?[speaker] ?? nil, .speakingInGroupCall(timestamp: self.baseDate))
    }

    func testTheChannelTypingInItsDiscussionGroupStaysThere() {
        let channel = self.seedChannel(300, pts: nil, storedMessageId: nil)
        let group = self.seedGroup(301)
        let typing = self.replayedTyping {
            $0.addPeerInputActivity(chatPeerId: PeerActivitySpace(peerId: group, category: .global), peerId: channel, activity: .typingText)
            $0.addPeerInputActivity(chatPeerId: PeerActivitySpace(peerId: group, category: .thread(20)), peerId: channel, activity: .typingText)
        }
        XCTAssertEqual(typing?[PeerActivitySpace(peerId: group, category: .global)]?[channel] ?? nil, .typingText)
        XCTAssertEqual(typing?[PeerActivitySpace(peerId: group, category: .thread(20))]?[channel] ?? nil, .typingText)
        XCTAssertNil(typing?[PeerActivitySpace(peerId: channel, category: .global)] ?? nil)
    }

    func testTypingInAChannelNotStoredIsKept() {
        // Nothing tells such a channel from a supergroup: it keeps its typing, as before.
        let unknown = StateSyncFixture.channelPeerId(302)
        let user = self.seedUserChat(500)
        let typing = self.replayedTyping {
            $0.addPeerInputActivity(chatPeerId: PeerActivitySpace(peerId: unknown, category: .global), peerId: user, activity: .typingText)
        }
        XCTAssertEqual(typing?[PeerActivitySpace(peerId: unknown, category: .global)]?[user] ?? nil, .typingText)
    }
}
