import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// The counter kinds of a message (`messageCounterKinds`, the seed's closure): an unseen mention (not consumed and not
/// pending: a local read sets pending, so it stops counting at once), an unseen reaction, unseen poll votes.
final class MessageCounterMembershipTests: XCTestCase {
    private let id = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7)), namespace: Namespaces.Message.Cloud, id: 10)
    private let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5))

    private func poll(hasUnseenVotes: Bool?) -> TelegramMediaPoll {
        return TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "q", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: hasUnseenVotes, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
    }

    private func reactions(unseen: Bool) -> ReactionsMessageAttribute {
        return ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [ReactionsMessageAttribute.RecentPeer(value: .builtin("👍"), isLarge: false, isUnseen: unseen, isMy: false, peerId: self.peer, timestamp: nil)], topPeers: [])
    }

    func testAnUnconsumedMentionIsAMember() {
        XCTAssertEqual(messageCounterKinds(id: self.id, attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)], media: []), .mention)
    }

    func testAPendingMentionIsNotAMember() {
        XCTAssertEqual(messageCounterKinds(id: self.id, attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: true)], media: []), [])
    }

    func testAConsumedMentionIsNotAMember() {
        XCTAssertEqual(messageCounterKinds(id: self.id, attributes: [ConsumablePersonalMentionMessageAttribute(consumed: true, pending: false)], media: []), [])
    }

    func testAnUnseenReactionIsAMember() {
        XCTAssertEqual(messageCounterKinds(id: self.id, attributes: [self.reactions(unseen: true)], media: []), .reaction)
        XCTAssertEqual(messageCounterKinds(id: self.id, attributes: [self.reactions(unseen: false)], media: []), [])
    }

    func testAPollWithUnseenVotesIsAMember() {
        XCTAssertEqual(messageCounterKinds(id: self.id, attributes: [], media: [self.poll(hasUnseenVotes: true)]), .pollVote)
        XCTAssertEqual(messageCounterKinds(id: self.id, attributes: [], media: [self.poll(hasUnseenVotes: false)]), [])
        XCTAssertEqual(messageCounterKinds(id: self.id, attributes: [], media: [self.poll(hasUnseenVotes: nil)]), [], "min results say nothing")
    }

    func testAMessageCanBeAMemberOfSeveralKinds() {
        let kinds = messageCounterKinds(id: self.id, attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false), self.reactions(unseen: true)], media: [self.poll(hasUnseenVotes: true)])
        XCTAssertEqual(kinds, [.mention, .reaction, .pollVote])
    }
}
