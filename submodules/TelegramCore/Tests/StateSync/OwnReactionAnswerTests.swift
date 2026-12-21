import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The answer to `messages.sendReaction` in a channel or supergroup carries the account's reactions
/// (`updateMessageReactions`, with its chosen order) beside the message edit the reaction causes
/// (`updateEditChannelMessage`), whose reactions are the copy every member gets: no chosen order, and its counts may
/// not include the reaction yet. The old path replayed one batch, the edit first. On the core path the channel machine
/// commits the edit and the account machine the reactions update, each on its own.
final class OwnReactionAnswerTests: StateSyncTestCase {
    private let channelId: Int64 = 320
    private let like = MessageReaction.Reaction.builtin("👍")

    private func apiReactions(count: Int32, chosenOrder: Int32?, min: Bool) -> Api.MessageReactions {
        let result: Api.ReactionCount = .reactionCount(.init(flags: chosenOrder == nil ? 0 : 1 << 0, chosenOrder: chosenOrder, reaction: .reactionEmoji(.init(emoticon: "👍")), count: count))
        return .messageReactions(.init(flags: min ? 1 << 0 : 0, results: [result], recentReactions: nil, topReactors: nil))
    }

    private func editedPost(id: Int32, reactions: Api.MessageReactions) -> Api.Message {
        let flags: Int32 = (1 << 14) | (1 << 20)
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: nil, fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(self.channelId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate, message: "stored", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: reactions, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    private func setStoredReactions(_ id: MessageId, _ reactions: [MessageReaction]) {
        self.fixture.transaction { transaction -> Void in
            transaction.updateMessage(id, update: { current in
                var attributes = current.attributes.filter { !($0 is ReactionsMessageAttribute) }
                attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: reactions, recentPeers: [], topPeers: []))
                return .update(StoreMessage(updating: current, attributes: attributes, tags: current.tags))
            })
        }
    }

    private func storedReactions(_ id: MessageId) -> [MessageReaction] {
        return self.fixture.message(id).flatMap { mergedMessageReactions(attributes: $0.attributes, isTags: false)?.reactions } ?? []
    }

    /// The account's 👍 joins two others: the answer's reactions update counts three, the account's among them, and
    /// its edit chooses nothing and counts `editCount`. Whichever machine commits last, the account's 👍 stays chosen.
    private func answerKeepsTheAccountsReaction(editCount: Int32 = 2, updates: (Api.Update, Api.Update) -> [Api.Update], file: StaticString = #filePath, line: UInt = #line) {
        let peerId = self.seedChannel(self.channelId, pts: 20, storedMessageId: 12)
        self.launchIdle()
        let id = self.messageId(peerId, 12)
        self.setStoredReactions(id, [MessageReaction(value: self.like, count: 3, chosenOrder: Int(Int32.max - 100))])

        let edit: Api.Update = .updateEditChannelMessage(.init(message: self.editedPost(id: 12, reactions: self.apiReactions(count: editCount, chosenOrder: nil, min: true)), pts: 21, ptsCount: 1))
        let own: Api.Update = .updateMessageReactions(.init(flags: 0, peer: StateSyncApi.peerChannel(self.channelId), msgId: 12, topMsgId: nil, savedPeerId: nil, reactions: self.apiReactions(count: 3, chosenOrder: 0, min: false)))
        self.server.push(StateSyncApi.updates(updates(edit, own), chats: [StateSyncApi.broadcastChannel(id: self.channelId, title: "C320")], date: self.baseDate + 20, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.channelState(peerId)?.pts, 21, "precondition: the edit was replayed", file: file, line: line)
        let reactions = self.storedReactions(id)
        XCTAssertEqual(reactions.map(\.value), [self.like], file: file, line: line)
        XCTAssertEqual(reactions.map(\.isSelected), [true], "the account's reaction was lost: \(reactions)", file: file, line: line)
        XCTAssertEqual(reactions.map(\.count), [3], file: file, line: line)
    }

    func testAnswerWithTheEditFirstKeepsTheAccountsReaction() {
        self.answerKeepsTheAccountsReaction(updates: { edit, own in [edit, own] })
    }

    func testAnswerWithTheReactionsFirstKeepsTheAccountsReaction() {
        self.answerKeepsTheAccountsReaction(updates: { edit, own in [own, edit] })
    }

    func testAnswerWhoseEditCountsTheReactionKeepsIt() {
        self.answerKeepsTheAccountsReaction(editCount: 3, updates: { edit, own in [own, edit] })
    }

    private func edit(_ id: Int32, pts: Int32) -> Api.Update {
        return .updateEditChannelMessage(.init(message: self.editedPost(id: id, reactions: self.apiReactions(count: 1, chosenOrder: nil, min: true)), pts: pts, ptsCount: 1))
    }

    private func own(_ id: Int32, count: Int32) -> Api.Update {
        return .updateMessageReactions(.init(flags: 0, peer: StateSyncApi.peerChannel(self.channelId), msgId: id, topMsgId: nil, savedPeerId: nil, reactions: self.apiReactions(count: count, chosenOrder: 0, min: false)))
    }

    private func replayedCounts(_ pushes: [[Api.Update]], edits: [Api.Update]) -> [Int32] {
        return syncCoreReactionsOfEditedMessages(pushes, edits: edits).compactMap { update -> Int32? in
            guard case let .updateMessageReactions(data) = update, case let .messageReactions(reactions) = data.reactions, case let .reactionCount(result)? = reactions.results.first else {
                return nil
            }
            return result.count
        }
    }

    /// Only the push of a message's newest applied edit gives its reactions update: not a push whose edit the commit
    /// does not apply, not an older push when a newer one edits the message again, and nothing for a message no
    /// applied edit changes.
    func testOnlyThePushOfTheNewestAppliedEditGivesItsReactions() {
        let first = [self.edit(12, pts: 21), self.own(12, count: 1)]
        let second = [self.edit(12, pts: 22), self.own(12, count: 2)]
        XCTAssertEqual(self.replayedCounts([first, second], edits: [self.edit(12, pts: 21), self.edit(12, pts: 22)]), [2])
        XCTAssertEqual(self.replayedCounts([first, [self.edit(12, pts: 22)]], edits: [self.edit(12, pts: 21), self.edit(12, pts: 22)]), [])
        XCTAssertEqual(self.replayedCounts([first, second], edits: [self.edit(12, pts: 22)]), [2])
        XCTAssertEqual(self.replayedCounts([first], edits: [self.edit(12, pts: 22)]), [])
        XCTAssertEqual(self.replayedCounts([[self.edit(12, pts: 21), self.own(13, count: 1)]], edits: [self.edit(12, pts: 21)]), [])
    }
}
