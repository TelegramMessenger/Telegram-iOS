import Foundation
import XCTest
import TelegramApi
@testable import TelegramCore

/// The truth world's unread counters (`TruthShape.counters`, TruthWorld.swift's "Unread counters"): mentions and
/// reactions made elsewhere, seen by reads of contents, counted in dialogs and topics, against hand-computed answers.
final class TruthCounterWorldTests: XCTestCase {
    private let baseDate: Int32 = 1_700_000_000

    private func world(_ shape: TruthShape = TruthShape.small.withCounters) -> TruthWorld {
        return TruthWorld(seed: 1, initialMessagesPerChat: 0 ... 0, baseDate: self.baseDate, shape: shape)
    }

    /// A basic group's mention is in the account's pts, counted until a read of its contents, which is in the account's
    /// pts too; the message stays mentioned, no longer unread.
    func testAMentionCountsUntilItsContentsAreRead() {
        let world = self.world()
        let entry = world.receiveMention(.chat(801))
        guard case let .newMessage(message)? = entry?.event else {
            XCTFail("no mention")
            return
        }
        XCTAssertTrue(message.mentioned && message.mentionUnseen)
        XCTAssertEqual(world.counterCounts(.chat(801)).mentions, 1)
        XCTAssertEqual(entry?.pts, world.pts)

        let read = world.readContentsElsewhere(.chat(801), ids: [message.id])
        XCTAssertEqual(read?.pts, world.pts)
        XCTAssertEqual(world.counterCounts(.chat(801)).mentions, 0)
        XCTAssertNil(world.readContentsElsewhere(.chat(801), ids: [message.id]), "nothing unseen left to read")
        guard let stored = world.message(.chat(801), message.id), case let .message(data) = TruthApi.message(stored) else {
            XCTFail("no message")
            return
        }
        XCTAssertEqual(data.flags & ((1 << 4) | (1 << 5)), 1 << 4, "mentioned, no longer unread")
    }

    /// A reaction to the account's message has no pts, is counted until read, and goes to a message once.
    func testAReactionToTheAccountsMessageCountsUntilRead() {
        let world = self.world()
        world.sendFromOtherDevice(in: .user(201), text: "mine")
        let entry = world.reactElsewhere(.user(201))
        XCTAssertEqual(entry?.pts, 0)
        XCTAssertEqual(world.counterCounts(.user(201)).reactions, 1)
        XCTAssertNil(world.reactElsewhere(.user(201)), "the account's only message has its reaction")

        XCTAssertNotNil(world.readAllContentsElsewhere(.user(201)))
        XCTAssertEqual(world.counterCounts(.user(201)).reactions, 0)
    }

    /// A forum's read of contents has no pts and names the topic it read in (General's is 1).
    func testAChannelsReadOfContentsHasNoPtsAndNamesItsTopic() {
        let world = self.world(TruthShape.small.withTopicLists.withCounters)
        guard case let .newMessage(message)? = world.receiveMention(.channel(305))?.event else {
            XCTFail("no mention")
            return
        }
        XCTAssertEqual(world.counterCounts(.channel(305), topic: 1).mentions, 1)
        let read = world.readContentsElsewhere(.channel(305), ids: [message.id])
        XCTAssertEqual(read?.pts, 0)
        guard case let .readContents(_, topic, ids)? = read?.event else {
            XCTFail("no read of contents")
            return
        }
        XCTAssertEqual(topic, 1)
        XCTAssertEqual(ids, [message.id])
        XCTAssertEqual(world.counterCounts(.channel(305), topic: 1).mentions, 0)
    }

    /// A dialog carries the chat's counts.
    func testADialogCarriesTheCounts() {
        let world = self.world()
        world.receiveMention(.channel(302))
        world.receiveMention(.channel(302))
        let answer = truthAnswer(.getPeerDialogs(peers: [.channel(302)]), world: world, limits: TruthLimits())
        guard let dialogs = answer as? Api.messages.PeerDialogs, case let .peerDialogs(data) = dialogs, case let .dialog(dialog)? = data.dialogs.first else {
            XCTFail("no dialog: \(String(describing: answer))")
            return
        }
        XCTAssertEqual(dialog.unreadMentionsCount, 2)
        XCTAssertEqual(dialog.unreadReactionsCount, 0)
    }

    /// A member's vote on the account's poll (the first step sends the poll from another device, the next votes) has no
    /// pts, shows in the poll's results (`has_unread_votes`) and counts until a read of its contents.
    func testAVoteOnTheAccountsPollCountsUntilRead() {
        let world = self.world()
        XCTAssertNotNil(world.voteElsewhere(.user(201)), "the account's poll, sent from another device")
        guard let poll = world.existing(.user(201)).last, poll.poll else {
            XCTFail("no poll")
            return
        }
        XCTAssertEqual(world.counterCounts(.user(201)).pollVotes, 0)

        let vote = world.voteElsewhere(.user(201))
        XCTAssertEqual(vote?.pts, 0)
        XCTAssertEqual(world.counterCounts(.user(201)).pollVotes, 1)
        guard let stored = world.message(.user(201), poll.id), case let .message(data) = TruthApi.message(stored), case let .messageMediaPoll(media)? = data.media, case let .pollResults(results) = media.results else {
            XCTFail("no poll media")
            return
        }
        XCTAssertEqual(results.flags & ((1 << 0) | (1 << 6)), 1 << 6, "unread votes, not min")

        XCTAssertNotNil(world.readAllContentsElsewhere(.user(201)))
        XCTAssertEqual(world.counterCounts(.user(201)).pollVotes, 0)
    }

    /// A dialog carries the chat's unseen votes.
    func testADialogCarriesTheVotes() {
        let world = self.world()
        world.voteElsewhere(.channel(302))
        world.voteElsewhere(.channel(302))
        let answer = truthAnswer(.getPeerDialogs(peers: [.channel(302)]), world: world, limits: TruthLimits())
        guard let dialogs = answer as? Api.messages.PeerDialogs, case let .peerDialogs(data) = dialogs, case let .dialog(dialog)? = data.dialogs.first else {
            XCTFail("no dialog: \(String(describing: answer))")
            return
        }
        XCTAssertEqual(dialog.unreadPollVotesCount, 1)
    }

    /// The app's read of a basic group's mention (`messages.readMessageContents`) is an entry of the account's pts; again,
    /// it reads nothing and has no count.
    func testAReadOfContentsFromTheAppIsInTheAccountsPts() {
        let world = self.world()
        guard case let .newMessage(message)? = world.receiveMention(.chat(801))?.event else {
            XCTFail("no mention")
            return
        }
        let before = world.pts
        guard let answer = truthAnswer(.readMessageContents(ids: [message.id]), world: world, limits: TruthLimits()) as? Api.messages.AffectedMessages, case let .affectedMessages(data) = answer else {
            XCTFail("no affectedMessages")
            return
        }
        XCTAssertEqual(data.pts, before + 1)
        XCTAssertEqual(data.ptsCount, 1)
        XCTAssertEqual(world.counterCounts(.chat(801)).mentions, 0)
        guard let again = truthAnswer(.readMessageContents(ids: [message.id]), world: world, limits: TruthLimits()) as? Api.messages.AffectedMessages, case let .affectedMessages(againData) = again else {
            XCTFail("no affectedMessages")
            return
        }
        XCTAssertEqual(againData.ptsCount, 0)
    }

    /// A channel's read-all of mentions from the app (`messages.readMentions`) sees them with the channel's pts and count
    /// 0; its reactions are left.
    func testAChannelsReadAllFromTheAppHasItsPts() {
        let world = self.world()
        world.receiveMention(.channel(302))
        world.receiveMention(.channel(302))
        guard let answer = truthAnswer(.readMentions(peer: .channel(302), topMsgId: nil), world: world, limits: TruthLimits()) as? Api.messages.AffectedHistory, case let .affectedHistory(data) = answer else {
            XCTFail("no affectedHistory")
            return
        }
        XCTAssertEqual(data.pts, world.channelPts[302])
        XCTAssertEqual(data.ptsCount, 0)
        XCTAssertEqual(world.counterCounts(.channel(302)).mentions, 0)
    }

    /// A world without counters makes none and counts none.
    func testAWorldWithoutCountersCountsNothing() {
        let world = self.world(.small)
        XCTAssertNil(world.receiveMention(.chat(801)))
        XCTAssertEqual(world.counterCounts(.chat(801)).mentions, 0)
    }

    private func unreadPage(_ world: TruthWorld, _ kind: TruthCounterKind, _ peer: TruthPeer, topMsgId: Int32? = nil, offsetId: Int32 = 1, addOffset: Int32 = -100, limit: Int32 = 100, maxId: Int32 = 0, minId: Int32 = 0) -> (count: Int32, ids: [Int32])? {
        let answer = truthAnswer(.getUnread(kind: kind, peer: peer, topMsgId: topMsgId, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId), world: world, limits: TruthLimits())
        guard let messages = answer as? Api.messages.Messages else {
            return nil
        }
        let ids: ([Api.Message]) -> [Int32] = { $0.compactMap { message -> Int32? in
            if case let .message(data) = message {
                return data.id
            }
            return nil
        } }
        switch messages {
        case let .channelMessages(data):
            return (data.count, ids(data.messages))
        case let .messagesSlice(data):
            return (data.count, ids(data.messages))
        case let .messages(data):
            return (Int32(data.messages.count), ids(data.messages))
        default:
            return nil
        }
    }

    /// `getUnreadMentions` (and its kin) page the key's unseen messages as `getHistory` pages a chat: the key's count,
    /// its members inside the bounds, from the bottom with a negative offset (as `MessageCounterFill` asks); a topic's
    /// page lists that topic's only.
    func testUnreadPagesListTheKeysMembers() {
        let world = self.world(TruthShape.small.withTopicLists.withCounters)
        let ids = (0 ..< 3).compactMap { _ -> Int32? in
            guard case let .newMessage(message)? = world.receiveMention(.channel(302))?.event else {
                return nil
            }
            return message.id
        }
        XCTAssertEqual(ids.count, 3)
        guard let all = self.unreadPage(world, .mention, .channel(302)) else {
            XCTFail("no page")
            return
        }
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(Set(all.ids), Set(ids))
        XCTAssertEqual(self.unreadPage(world, .mention, .channel(302), maxId: ids[2], minId: ids[0])?.ids, [ids[1]])
        XCTAssertEqual(self.unreadPage(world, .reaction, .channel(302))?.count, 0)

        world.readContentsElsewhere(.channel(302), ids: [ids[1]])
        XCTAssertEqual(Set(self.unreadPage(world, .mention, .channel(302))?.ids ?? []), Set([ids[0], ids[2]]))
        XCTAssertEqual(self.unreadPage(world, .mention, .channel(302))?.count, 2)

        guard case let .newMessage(topicMention)? = world.receiveMention(.channel(305), topic: 1)?.event else {
            XCTFail("no topic mention")
            return
        }
        XCTAssertEqual(self.unreadPage(world, .mention, .channel(305), topMsgId: 1)?.ids, [topicMention.id])
        XCTAssertEqual(self.unreadPage(world, .mention, .channel(305), topMsgId: 2)?.ids ?? [], [])
    }
}
