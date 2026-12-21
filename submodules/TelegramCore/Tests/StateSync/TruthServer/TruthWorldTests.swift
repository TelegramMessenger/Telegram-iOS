import Foundation
import XCTest
import TelegramApi
@testable import TelegramCore

/// `TruthWorld` and `truthAnswer` (TruthWorld.swift, TruthAnswers.swift): the model server's rules, each against
/// hand-computed answers, so a wrong answer cannot pass for a client bug.
final class TruthWorldTests: XCTestCase {
    private let baseDate: Int32 = 1_700_000_000

    private func emptyWorld() -> TruthWorld {
        return TruthWorld(seed: 1, initialMessagesPerChat: 0 ... 0, baseDate: self.baseDate)
    }

    private func ids(_ messages: [Api.Message]) -> [Int32] {
        return messages.map { message -> Int32 in
            switch message {
            case let .message(data):
                return data.id
            case let .messageService(data):
                return data.id
            case let .messageEmpty(data):
                return -data.id
            }
        }
    }

    private func answer(_ request: TruthRequest, _ world: TruthWorld, limits: TruthLimits = TruthLimits()) -> Any? {
        return truthAnswer(request, world: world, limits: limits)
    }

    func testPrivateChatsAndBasicGroupsShareIdsAndPts() {
        let world = self.emptyWorld()
        let first = world.receive(in: .user(201), from: nil, text: "a")
        let second = world.receive(in: .chat(801), from: 202, text: "b")
        let third = world.sendFromOtherDevice(in: .user(202), text: "c")
        let deletion = world.delete(.user(201), [1])
        XCTAssertEqual(world.existing(.chat(801)).map { $0.id }, [2])
        XCTAssertEqual(world.existing(.user(202)).map { $0.id }, [3])
        XCTAssertEqual([first.pts, second.pts, third.pts, deletion.pts], [2, 3, 4, 5])
        XCTAssertEqual(world.pts, 5)
        XCTAssertEqual(world.accountLog(after: 3).map { $0.pts }, [4, 5])
        XCTAssertEqual(world.accountMessage(2)?.chat, .chat(801))
        XCTAssertNil(world.accountMessage(1))
    }

    /// An edit carries the time it was made as `edit_date` (flags.15), as the server's edited messages do: the app's
    /// channel revalidation tells an edited post from an unchanged one by it (`validateBatch`).
    func testAnEditCarriesItsEditDate() {
        let world = self.emptyWorld()
        world.receive(in: .channel(301), from: nil, text: "post")
        let sentDate = world.date
        let entry = world.edit(.channel(301), 1, text: "edited")
        guard case let .edit(edited) = entry.event, case let .message(data) = TruthApi.message(edited) else {
            XCTFail("not an edited message")
            return
        }
        XCTAssertEqual(data.date, sentDate, "an edit keeps the message's date")
        XCTAssertEqual(data.editDate, world.date)
        XCTAssertGreaterThan(world.date, sentDate)
        XCTAssertNotEqual(data.flags & (1 << 15), 0)
        guard case let .message(unedited) = TruthApi.message(TruthMessage(id: 2, chat: .channel(301), fromUserId: nil, outgoing: false, date: sentDate, text: "post")) else {
            XCTFail("not a message")
            return
        }
        XCTAssertNil(unedited.editDate)
        XCTAssertEqual(unedited.flags & (1 << 15), 0)
    }

    func testChannelsHaveTheirOwnIdsAndPts() {
        let world = self.emptyWorld()
        world.receive(in: .user(201), from: nil, text: "a")
        world.receive(in: .channel(301), from: nil, text: "post")
        world.receive(in: .channel(301), from: nil, text: "post")
        world.receive(in: .channel(302), from: 203, text: "group")
        let deletion = world.delete(.channel(301), [1, 2])
        XCTAssertEqual(world.existing(.channel(302)).map { $0.id }, [1])
        XCTAssertEqual(world.channelPts[301], 5)
        XCTAssertEqual(deletion.ptsCount, 2)
        XCTAssertEqual(world.channelPts[302], 2)
        XCTAssertEqual(world.pts, 2)
        XCTAssertNil(world.existing(.channel(301)).last)
    }

    /// A cleared chat holds nothing; the chat list keeps its old top as a history-cleared service message with the old
    /// id and date (Simulator A, 2026-10-24), and history and `getMessages` do not have it. A new message ends that.
    func testClearHistoryLeavesTheOldTopAsAService() {
        let world = self.emptyWorld()
        world.receive(in: .user(201), from: nil, text: "a")
        world.receive(in: .user(201), from: nil, text: "b")
        let topDate = world.existing(.user(201)).last!.date
        world.clearHistory(.user(201))
        XCTAssertEqual(world.existing(.user(201)).count, 0)
        guard case let .dialogs(dialogs)? = self.answer(.getDialogs(folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100), world) as? Api.messages.Dialogs else {
            return XCTFail("not dialogs")
        }
        XCTAssertEqual(self.ids(dialogs.messages), [2])
        if case let .messageService(service) = dialogs.messages[0] {
            XCTAssertEqual(service.date, topDate)
        } else {
            XCTFail("the cleared chat's top is not a service message")
        }
        guard case let .messages(history)? = self.answer(.getHistory(peer: .user(201), offsetId: 0, addOffset: 0, limit: 100, maxId: 0, minId: 0), world) as? Api.messages.Messages else {
            return XCTFail("not messages")
        }
        XCTAssertEqual(history.messages.count, 0)
        guard case let .messages(lookup)? = self.answer(.getMessages(ids: [2]), world) as? Api.messages.Messages else {
            return XCTFail("not messages")
        }
        XCTAssertEqual(self.ids(lookup.messages), [-2])
        world.receive(in: .user(201), from: nil, text: "c")
        XCTAssertNil(world.clearedTop[.user(201)])
    }

    /// A channel: its ids are contiguous (1…30), so the windows are easy to check by hand.
    private func channelWithThirtyPosts() -> TruthWorld {
        let world = self.emptyWorld()
        for _ in 1 ... 30 {
            world.receive(in: .channel(301), from: nil, text: "post")
        }
        return world
    }

    private func channelHistory(_ request: TruthRequest, _ world: TruthWorld) -> (ids: [Int32], count: Int32, offsetIdOffset: Int32?) {
        guard case let .channelMessages(data)? = self.answer(request, world) as? Api.messages.Messages else {
            XCTFail("not channelMessages")
            return ([], 0, nil)
        }
        return (self.ids(data.messages), data.count, data.offsetIdOffset)
    }

    /// What a downward fill from the top asks (Holes.swift: offsetId start + 1, addOffset 0, maxId start + 1).
    func testGetHistoryDownwardFromTheTop() {
        let answer = self.channelHistory(.getHistory(peer: .channel(301), offsetId: 31, addOffset: 0, limit: 10, maxId: 31, minId: 0), self.channelWithThirtyPosts())
        XCTAssertEqual(answer.ids, Array((21 ... 30).reversed()))
        XCTAssertEqual(answer.count, 30)
        XCTAssertEqual(answer.offsetIdOffset, 1)
    }

    /// What an upward fill from the bottom asks (offsetId 1, addOffset -limit, minId start - 1): the oldest ten.
    func testGetHistoryUpwardFromTheBottom() {
        let answer = self.channelHistory(.getHistory(peer: .channel(301), offsetId: 1, addOffset: -10, limit: 10, maxId: 31, minId: 0), self.channelWithThirtyPosts())
        XCTAssertEqual(answer.ids, Array((1 ... 10).reversed()))
    }

    /// What an around fill asks (offsetId anchor, addOffset -limit/2, maxId Int32.max, minId 0): the anchor, four
    /// newer and five older; `offset_id_offset` is the anchor's 1-based position from the newest.
    func testGetHistoryAroundAnAnchor() {
        let answer = self.channelHistory(.getHistory(peer: .channel(301), offsetId: 15, addOffset: -5, limit: 10, maxId: Int32.max, minId: 0), self.channelWithThirtyPosts())
        XCTAssertEqual(answer.ids, Array((10 ... 19).reversed()))
        XCTAssertEqual(answer.offsetIdOffset, 16)
    }

    /// A private chat answers `.messages` when the window is the whole chat, `.messagesSlice` when it is not.
    func testGetHistoryOfAWholeShortChatIsMessages() {
        let world = self.emptyWorld()
        world.receive(in: .user(201), from: nil, text: "a")
        world.receive(in: .user(202), from: nil, text: "b")
        world.receive(in: .user(201), from: nil, text: "c")
        guard case let .messages(whole)? = self.answer(.getHistory(peer: .user(201), offsetId: Int32.max, addOffset: 0, limit: 100, maxId: Int32.max, minId: 0), world) as? Api.messages.Messages else {
            return XCTFail("not messages")
        }
        XCTAssertEqual(self.ids(whole.messages), [3, 1])
        guard case let .messagesSlice(part)? = self.answer(.getHistory(peer: .user(201), offsetId: Int32.max, addOffset: 0, limit: 1, maxId: Int32.max, minId: 0), world) as? Api.messages.Messages else {
            return XCTFail("not messagesSlice")
        }
        XCTAssertEqual(self.ids(part.messages), [3])
        XCTAssertEqual(part.count, 2)
    }

    func testGetMessagesAnswersEveryIdInOrder() {
        let world = self.emptyWorld()
        world.receive(in: .user(201), from: nil, text: "a")
        world.receive(in: .chat(801), from: 201, text: "b")
        world.delete(.user(201), [1])
        guard case let .messages(data)? = self.answer(.getMessages(ids: [2, 1, 99]), world) as? Api.messages.Messages else {
            return XCTFail("not messages")
        }
        XCTAssertEqual(self.ids(data.messages), [2, -1, -99])
    }

    func testDifferenceEmptySliceAndTooLong() {
        let world = self.emptyWorld()
        for _ in 1 ... 5 {
            world.receive(in: .user(201), from: nil, text: "a")
        }
        guard case .differenceEmpty? = self.answer(.getDifference(pts: 6, ptsLimit: nil, ptsTotalLimit: nil, date: 0, qts: 0), world) as? Api.updates.Difference else {
            return XCTFail("not empty")
        }
        guard case let .differenceSlice(slice)? = self.answer(.getDifference(pts: 1, ptsLimit: nil, ptsTotalLimit: nil, date: 0, qts: 0), world, limits: TruthLimits(differenceSlice: 2)) as? Api.updates.Difference else {
            return XCTFail("not a slice")
        }
        XCTAssertEqual(self.ids(slice.newMessages), [1, 2])
        if case let .state(state) = slice.intermediateState {
            XCTAssertEqual(state.pts, 3)
        }
        // Message k was made at pts k + 1: after pts 4 come 4 and 5, which fit in one answer.
        guard case let .difference(whole)? = self.answer(.getDifference(pts: 4, ptsLimit: nil, ptsTotalLimit: 10, date: 0, qts: 0), world, limits: TruthLimits(differenceSlice: 2)) as? Api.updates.Difference else {
            return XCTFail("not a difference")
        }
        XCTAssertEqual(self.ids(whole.newMessages), [4, 5])
        guard case let .differenceTooLong(tooLong)? = self.answer(.getDifference(pts: 1, ptsLimit: nil, ptsTotalLimit: 4, date: 0, qts: 0), world) as? Api.updates.Difference else {
            return XCTFail("not too long")
        }
        XCTAssertEqual(tooLong.pts, 6)
    }

    /// A message created and deleted after the client's pts is not in `new_messages`; its deletion is. An edit of a
    /// message older than the client's pts is an `updateEditMessage` with the text now.
    func testDifferenceOmitsMessagesDeletedSinceAndCarriesTheDeletion() {
        let world = self.emptyWorld()
        world.receive(in: .user(201), from: nil, text: "old")
        let clientPts = world.pts
        world.receive(in: .user(201), from: nil, text: "new")
        world.edit(.user(201), 1, text: "edited")
        world.delete(.user(201), [2])
        guard case let .difference(difference)? = self.answer(.getDifference(pts: clientPts, ptsLimit: nil, ptsTotalLimit: nil, date: 0, qts: 0), world) as? Api.updates.Difference else {
            return XCTFail("not a difference")
        }
        XCTAssertEqual(difference.newMessages.count, 0)
        XCTAssertEqual(difference.otherUpdates.count, 2)
        if case let .updateEditMessage(edit) = difference.otherUpdates[0], case let .message(message) = edit.message {
            XCTAssertEqual(message.message, "edited")
            XCTAssertEqual(edit.pts, 4)
        } else {
            XCTFail("the first update is not the edit")
        }
        if case let .updateDeleteMessages(deletion) = difference.otherUpdates[1] {
            XCTAssertEqual(deletion.messages, [2])
            XCTAssertEqual(deletion.pts, 5)
        } else {
            XCTFail("the second update is not the deletion")
        }
    }

    func testChannelDifferenceEmptyPartialAndTooLong() {
        let world = self.channelWithThirtyPosts()
        guard case .channelDifferenceEmpty? = self.answer(.getChannelDifference(channelId: 301, pts: 31, limit: 100), world) as? Api.updates.ChannelDifference else {
            return XCTFail("not empty")
        }
        guard case let .channelDifference(partial)? = self.answer(.getChannelDifference(channelId: 301, pts: 21, limit: 4), world) as? Api.updates.ChannelDifference else {
            return XCTFail("not a difference")
        }
        XCTAssertEqual(self.ids(partial.newMessages), [21, 22, 23, 24])
        XCTAssertEqual(partial.pts, 25)
        XCTAssertEqual(partial.flags & 1, 0, "a partial difference is not final")
        guard case let .channelDifferenceTooLong(tooLong)? = self.answer(.getChannelDifference(channelId: 301, pts: 1, limit: 100), world, limits: TruthLimits(channelDifferenceTooLong: 10)) as? Api.updates.ChannelDifference else {
            return XCTFail("not too long")
        }
        XCTAssertEqual(self.ids(tooLong.messages).first, 30)
        if case let .dialog(dialog) = tooLong.dialog {
            XCTAssertEqual(dialog.pts, 31)
            XCTAssertEqual(dialog.topMessage, 30)
        }
    }

    /// Newest top first; a page continues below the given offset; the archive folder is empty.
    /// The chat a dialog or message names.
    private func truthPeer(_ peer: Api.Peer) -> TruthPeer {
        switch peer {
        case let .peerUser(data):
            return .user(data.userId)
        case let .peerChat(data):
            return .chat(data.chatId)
        case let .peerChannel(data):
            return .channel(data.channelId)
        }
    }

    /// M4: an archived chat is listed only in folder 1 (its dialog naming it), the root list's first page starts with
    /// its pinned chats in their order (flagged pinned), and getPinnedDialogs lists those.
    func testArchiveAndPinnedChatsAreAnsweredWhereTheyAreListed() {
        let world = self.emptyWorld()
        world.archived = [.user(202)]
        world.pinned = [.chat(801), .user(203)]
        let _ = world.receive(in: .user(203), from: nil, text: "a")
        let _ = world.receive(in: .chat(801), from: nil, text: "b")
        let _ = world.receive(in: .user(201), from: nil, text: "c")
        let _ = world.receive(in: .user(202), from: nil, text: "d")

        func dialogs(_ answer: Any?) -> [(TruthPeer, Bool, Int32?)] {
            var result: [(TruthPeer, Bool, Int32?)] = []
            var list: [Api.Dialog] = []
            if let answer = answer as? Api.messages.Dialogs {
                switch answer {
                case let .dialogs(data):
                    list = data.dialogs
                case let .dialogsSlice(data):
                    list = data.dialogs
                case .dialogsNotModified:
                    break
                }
            } else if let answer = answer as? Api.messages.PeerDialogs, case let .peerDialogs(data) = answer {
                list = data.dialogs
            }
            for dialog in list {
                if case let .dialog(data) = dialog {
                    result.append((self.truthPeer(data.peer), (data.flags & (1 << 2)) != 0, data.folderId))
                }
            }
            return result
        }
        let root = dialogs(self.answer(.getDialogs(folderId: 0, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100), world))
        XCTAssertEqual(root.map { $0.0 }, [.chat(801), .user(203), .user(201)])
        XCTAssertEqual(root.map { $0.1 }, [true, true, false])
        let archive = dialogs(self.answer(.getDialogs(folderId: 1, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100), world))
        XCTAssertEqual(archive.map { $0.0 }, [.user(202)])
        XCTAssertEqual(archive.map { $0.2 }, [1])
        XCTAssertEqual(dialogs(self.answer(.getPinnedDialogs(folderId: 0), world)).map { $0.0 }, [.chat(801), .user(203)])
        XCTAssertTrue(dialogs(self.answer(.getPinnedDialogs(folderId: 1), world)).isEmpty)
    }

    /// The large shape: 129 chats, every quiet chat's messages older than any other chat's, and two long histories.
    func testTheLargeShapeHasMoreThanAPageOfChatsAndLongHistories() {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: .large)
        XCTAssertEqual(world.chats().count, 129)
        let quiet = Set(TruthShape.large.quietChats)
        let newestQuiet = quiet.compactMap { world.existing($0).last?.date }.max() ?? Int32.max
        let oldestActive = world.chats().filter { !quiet.contains($0) }.compactMap { world.existing($0).first?.date }.min() ?? 0
        XCTAssertLessThan(newestQuiet, oldestActive)
        XCTAssertTrue(quiet.allSatisfy { (1 ... 3).contains(world.existing($0).count) })
        XCTAssertTrue((300 ... 400).contains(world.existing(.user(201)).count))
        XCTAssertTrue((300 ... 400).contains(world.existing(.channel(301)).count))
        XCTAssertTrue((3 ... 8).contains(world.existing(.user(202)).count))
    }

    /// Two pages of 100 cover the large world's 129 chats once each, newest first: the second starts after the first
    /// page's last dialog (its top's date and id, and its peer).
    /// Two tops with the same date and id (a private chat's message and a channel's post share no id space): the page
    /// after the first, asked from its last dialog with `offset_peer`, holds the other one.
    func testDialogsPageOnATieOfDateAndIdByOffsetPeer() {
        let world = self.emptyWorld()
        world.holdsClock = true
        let _ = world.receive(in: .user(201), from: nil, text: "a")
        let _ = world.receive(in: .channel(301), from: nil, text: "b")
        guard case let .dialogsSlice(first)? = self.answer(.getDialogs(folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 1), world) as? Api.messages.Dialogs, case let .message(lastTop)? = first.messages.last else {
            return XCTFail("no first page")
        }
        XCTAssertEqual(first.count, 2)
        guard let second = self.answer(.getDialogs(folderId: nil, offsetDate: lastTop.date, offsetId: lastTop.id, offsetPeer: self.truthPeer(lastTop.peerId), limit: 1), world) as? Api.messages.Dialogs, case let .dialogsSlice(page) = second, case let .message(secondTop)? = page.messages.first else {
            return XCTFail("no second page")
        }
        XCTAssertEqual(secondTop.date, lastTop.date)
        XCTAssertEqual(secondTop.id, lastTop.id)
        XCTAssertEqual(Set([self.truthPeer(lastTop.peerId), self.truthPeer(secondTop.peerId)]), [.user(201), .channel(301)])
    }

    func testDialogsPagesOfALargeChatList() {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: .large)
        guard case let .dialogsSlice(first)? = self.answer(.getDialogs(folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100), world) as? Api.messages.Dialogs else {
            return XCTFail("not a slice")
        }
        XCTAssertEqual(first.count, 129)
        XCTAssertEqual(first.dialogs.count, 100)
        guard case let .message(lastTop)? = first.messages.last else {
            return XCTFail("no last top message")
        }
        guard case let .dialogsSlice(second)? = self.answer(.getDialogs(folderId: nil, offsetDate: lastTop.date, offsetId: lastTop.id, offsetPeer: self.truthPeer(lastTop.peerId), limit: 100), world) as? Api.messages.Dialogs else {
            return XCTFail("not a slice")
        }
        XCTAssertEqual(second.dialogs.count, 29)
        let peers = (first.dialogs + second.dialogs).compactMap { dialog -> TruthPeer? in
            if case let .dialog(data) = dialog {
                return self.truthPeer(data.peer)
            }
            return nil
        }
        XCTAssertEqual(Set(peers), Set(world.chats()))
        XCTAssertEqual(peers.count, 129)
        let dates = (first.messages + second.messages).compactMap { message -> Int32? in
            if case let .message(data) = message {
                return data.date
            }
            return nil
        }
        XCTAssertEqual(dates, dates.sorted(by: >))
    }

    func testDialogsPageNewestFirst() {
        let world = self.emptyWorld()
        world.receive(in: .user(201), from: nil, text: "a")
        world.receive(in: .channel(302), from: 201, text: "b")
        world.receive(in: .chat(801), from: 201, text: "c")
        guard case let .dialogsSlice(first)? = self.answer(.getDialogs(folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 2), world) as? Api.messages.Dialogs else {
            return XCTFail("not a slice")
        }
        // chat801's 2 is newest, then channel302's 1, then user201's 1.
        XCTAssertEqual(self.ids(first.messages), [2, 1])
        XCTAssertEqual(first.count, 3)
        let secondDate = world.existing(.channel(302)).last!.date
        guard case let .dialogsSlice(second)? = self.answer(.getDialogs(folderId: nil, offsetDate: secondDate, offsetId: 1, offsetPeer: .channel(302), limit: 2), world) as? Api.messages.Dialogs else {
            return XCTFail("not a slice")
        }
        XCTAssertEqual(self.ids(second.messages), [1])
        guard case let .dialogs(archive)? = self.answer(.getDialogs(folderId: 1, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100), world) as? Api.messages.Dialogs else {
            return XCTFail("not dialogs")
        }
        XCTAssertEqual(archive.dialogs.count, 0)
    }

    /// Monoforums (decision 8 of the truth-server plan; owner, 2026-11-03: "All of them", "Approve as written
    /// (Recommended)"): a monoforum's saved dialogs are its users', each by its newest message, answered as
    /// `monoForumDialog` by `getSavedDialogs` and `getSavedDialogsByID` with the parent peer; a dialog emptied is a deleted
    /// topic; a parent peer that is no monoforum is refused with a definite error, never held.
    func testAMonoforumListsItsUsersDialogs() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 0 ... 0, baseDate: self.baseDate, shape: TruthShape.small.withMonoforums)
        let monoforum = TruthPeer.channel(306)
        XCTAssertTrue(world.isMonoforum(monoforum))
        XCTAssertTrue(world.channels.contains(306))
        XCTAssertTrue(world.topicLists.contains(monoforum))
        XCTAssertTrue(world.chats().contains(monoforum))
        XCTAssertTrue(world.existing(monoforum).allSatisfy { $0.savedPeer != nil }, "a monoforum message outside a dialog")
        XCTAssertFalse(world.existing(monoforum).isEmpty, "the monoforum started empty")
        // Its own messages: in the users' dialogs; an answer only in a dialog that has a message.
        for message in world.existing(monoforum) {
            world.delete(monoforum, [message.id])
        }
        XCTAssertNil(world.answerInMonoforum(monoforum, to: 201))
        world.receiveInMonoforum(monoforum, from: 201)
        world.receiveInMonoforum(monoforum, from: 202)
        let answer = try XCTUnwrap(world.answerInMonoforum(monoforum, to: 201))
        guard case let .newMessage(answered) = answer.event else {
            return XCTFail("not a new message")
        }
        XCTAssertTrue(answered.outgoing)
        XCTAssertEqual(answered.savedPeer, 201)
        XCTAssertEqual(world.savedTops(monoforum).map { $0.peer }, [201, 202])
        XCTAssertEqual(world.savedTops(monoforum).first?.top.id, answered.id)
        XCTAssertNil(world.receiveInMonoforum(.channel(302), from: 201), "a megagroup is no monoforum")

        func monoforumDialogs(_ answer: Any?) -> [(peer: Int64, top: Int32)] {
            guard let answer = answer as? Api.messages.SavedDialogs else {
                return []
            }
            let dialogs: [Api.SavedDialog]
            switch answer {
            case let .savedDialogs(data):
                dialogs = data.dialogs
            case let .savedDialogsSlice(data):
                dialogs = data.dialogs
            case .savedDialogsNotModified:
                dialogs = []
            }
            return dialogs.compactMap { dialog in
                if case let .monoForumDialog(data) = dialog, case let .peerUser(user) = data.peer {
                    return (user.userId, data.topMessage)
                }
                return nil
            }
        }
        let page = monoforumDialogs(self.answer(.getSavedDialogs(parentPeer: monoforum, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100), world))
        XCTAssertEqual(page.map { $0.peer }, [201, 202])
        XCTAssertEqual(page.first?.top, answered.id)
        let byId = monoforumDialogs(self.answer(.getSavedDialogsByID(parentPeer: monoforum, ids: [.user(202), .user(203)]), world))
        XCTAssertEqual(byId.map { $0.peer }, [202])
        // The account's saved messages are not the monoforum's.
        XCTAssertTrue(world.savedTops().isEmpty)

        // A dialog emptied is a deleted topic; written in again, it is not.
        let before = world.topicListEventCount
        world.delete(monoforum, world.existing(monoforum).filter { $0.savedPeer == 202 }.map { $0.id })
        XCTAssertEqual(world.deletedTopics[monoforum]?[202], before + 1)
        world.receiveInMonoforum(monoforum, from: 202)
        XCTAssertNil(world.deletedTopics[monoforum]?[202])

        // Another parent peer: a definite error.
        XCTAssertEqual(truthError(.getSavedDialogs(parentPeer: .channel(302), offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100), world: world)?.code, 400)
        XCTAssertEqual(truthError(.getSavedDialogsByID(parentPeer: .channel(302), ids: [.user(201)]), world: world)?.code, 400)
        XCTAssertNil(truthError(.getSavedDialogs(parentPeer: monoforum, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100), world: world))
        XCTAssertNil(truthError(.getSavedDialogs(parentPeer: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100), world: world))
    }

    // The streams' tests below draw without the open views' steps (`viewSteps: false`): that stream draws last, over every
    // other stream's steps, so a stream turned on moves it, as it does the counters' (off by default).

    /// Decision 1: monoforums draw from streams of their own, so a world and a session without them are the ones they
    /// always were, and a shape without monoforums draws no monoforum step even with the switch on.
    func testMonoforumsLeaveOtherSeedsAsTheyWere() {
        for seed in UInt64(1) ... 20 {
            let shape = TruthShape.small.withTopicLists.withReadStates.withOutbox
            let plain = makeTruthSession(seed: seed, shape: shape, monoforumSteps: false, viewSteps: false)
            let drawn = makeTruthSession(seed: seed, shape: shape, monoforumSteps: true, viewSteps: false)
            XCTAssertEqual(plain.steps.map { $0.description }, drawn.steps.map { $0.description }, "seed \(seed)")
            // Without topic lists no other step fails a saved-dialogs request, so the monoforum's steps can be told apart.
            let noLists = TruthShape.small.withReadStates.withOutbox
            let without = makeTruthSession(seed: seed, shape: noLists, monoforumSteps: true, viewSteps: false)
            let with = makeTruthSession(seed: seed, shape: noLists.withMonoforums, monoforumSteps: true, viewSteps: false)
            XCTAssertEqual(with.steps.filter { !Self.isMonoforumStep($0) }.map { $0.description }, without.steps.map { $0.description }, "seed \(seed): the monoforum steps moved the others")
            XCTAssertEqual(with.ptsTotalLimit, without.ptsTotalLimit)
            // The other chats of a world with a monoforum start as they always did.
            let old = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
            let new = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape.withMonoforums)
            for chat in old.chats() {
                XCTAssertEqual(old.existing(chat), new.existing(chat), "seed \(seed): \(chat)")
            }
        }
    }

    /// Chat folders (decision 4 of the truth-server plan; owner, 2026-11-03: "All of them", "Approve as written
    /// (Recommended)"): a world with folders starts with one to three of them, answers them (`getDialogFilters`), sets,
    /// deletes and reorders them by the app's requests, and changes them elsewhere with a push; nothing changed pushes
    /// nothing.
    func testChatFoldersAreTheServersAndItsAnswers() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 0 ... 0, baseDate: self.baseDate, shape: TruthShape.small.withFolders)
        XCTAssertTrue((1 ... 3).contains(world.chatFolders.count), "\(world.chatFolders)")
        XCTAssertEqual(world.chatFolders.map { $0.id }, Array(Int32(2) ..< 2 + Int32(world.chatFolders.count)))
        for folder in world.chatFolders {
            XCTAssertFalse(folder.included.isEmpty && folder.pinned.isEmpty, "\(folder)")
            XCTAssertTrue((folder.included + folder.excluded + folder.pinned).allSatisfy { TruthShape.small.folderChats.contains($0) })
        }
        let answered = try XCTUnwrap(self.answer(.getDialogFilters, world) as? Api.messages.DialogFilters)
        guard case let .dialogFilters(data) = answered else {
            return XCTFail("not dialogFilters")
        }
        XCTAssertEqual(data.filters.compactMap(truthChatFolder), world.chatFolders)

        let made = TruthChatFolder(id: 200, title: "L200", included: [.user(202), .channel(301)], excluded: [], pinned: [.user(201)], flags: 0)
        XCTAssertEqual(self.answer(.updateDialogFilter(id: 200, folder: made), world) as? Api.Bool, .boolTrue)
        XCTAssertEqual(world.chatFolders.last, made)
        let firstId = world.chatFolders[0].id
        let _ = self.answer(.updateDialogFiltersOrder(order: [200]), world)
        XCTAssertEqual(world.chatFolders.first?.id, 200)
        XCTAssertEqual(world.chatFolders.dropFirst().first?.id, firstId, "the folders the order leaves out keep theirs")
        let _ = self.answer(.updateDialogFilter(id: 200, folder: nil), world)
        XCTAssertFalse(world.chatFolders.contains(where: { $0.id == 200 }))
        XCTAssertEqual((self.answer(.getSuggestedDialogFilters, world) as? [Api.DialogFilterSuggested])?.count, 0)

        // Elsewhere: a change is a push; the same folder again, or one order again, pushes nothing.
        var changed = world.chatFolders[0]
        changed.title = "R1"
        let entry = try XCTUnwrap(world.chatFolderElsewhere(id: changed.id, changed, asChanged: false))
        guard case .chatFolders(.folder(changed.id, changed)) = entry.event else {
            return XCTFail("\(entry.event)")
        }
        XCTAssertEqual(entry.pts, 0)
        XCTAssertNil(world.chatFolderElsewhere(id: changed.id, changed, asChanged: false))
        var random = TruthRandom(seed: 9)
        let made2 = try XCTUnwrap(world.newChatFolderElsewhere(random: &random, asChanged: true))
        guard case .chatFolders(.changed) = made2.event else {
            return XCTFail("\(made2.event)")
        }
        let order = world.chatFolders.map { $0.id }
        XCTAssertNil(world.chatFolderOrderElsewhere(order))
        let reordered = try XCTUnwrap(world.chatFolderOrderElsewhere(Array(order.reversed())))
        guard case .chatFolders(.order(Array(order.reversed()))) = reordered.event else {
            return XCTFail("\(reordered.event)")
        }
        // A world without folders has none.
        XCTAssertTrue(TruthWorld(seed: 1, initialMessagesPerChat: 0 ... 0, baseDate: self.baseDate).chatFolders.isEmpty)
    }

    /// Decision 1: chat folders draw from streams of their own, so a world and a session without them are the ones they
    /// always were (with a monoforum too), and a shape without folders draws no folder step even with the switch on.
    func testChatFoldersLeaveOtherSeedsAsTheyWere() {
        for seed in UInt64(1) ... 20 {
            for base in [TruthShape.small.withTopicLists.withReadStates.withOutbox, TruthShape.small.withTopicLists.withReadStates.withOutbox.withMonoforums] {
                let plain = makeTruthSession(seed: seed, shape: base, monoforumSteps: true, folderSteps: false, viewSteps: false)
                let drawn = makeTruthSession(seed: seed, shape: base, monoforumSteps: true, folderSteps: true, viewSteps: false)
                XCTAssertEqual(plain.steps.map { $0.description }, drawn.steps.map { $0.description }, "seed \(seed)")
                let with = makeTruthSession(seed: seed, shape: base.withFolders, monoforumSteps: true, folderSteps: true, viewSteps: false)
                XCTAssertEqual(with.steps.filter { !Self.isChatFolderStep($0) }.map { $0.description }, plain.steps.map { $0.description }, "seed \(seed): the folder steps moved the others")
                XCTAssertEqual(with.ptsTotalLimit, plain.ptsTotalLimit)
                let old = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base)
                let new = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base.withFolders)
                for chat in old.chats() {
                    XCTAssertEqual(old.existing(chat), new.existing(chat), "seed \(seed): \(chat)")
                }
                XCTAssertEqual(old.pts, new.pts)
                XCTAssertEqual(old.date, new.date)
            }
        }
    }

    /// Stickers and custom emoji (decision 6 of the truth-server plan; owner, 2026-11-03: "All of them", "Approve as written
    /// (Recommended)"): a world with stickers starts with two to four sticker sets and one to three custom-emoji sets
    /// installed, answers them and the catalog's sets and documents, installs, uninstalls and reorders them by the app's
    /// requests, changes them elsewhere with a push, and about one message in four carries a custom emoji of the catalog.
    func testStickerSetsAreTheServersAndItsAnswers() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: TruthShape.small.withStickers)
        XCTAssertTrue((2 ... 4).contains(world.installedStickerSets(.stickers).count), "\(world.installedStickerSets(.stickers))")
        XCTAssertTrue((1 ... 3).contains(world.installedStickerSets(.emoji).count), "\(world.installedStickerSets(.emoji))")
        XCTAssertTrue(world.installedStickerSets(.stickers).allSatisfy { TruthWorld.stickerSet($0)?.kind == .stickers })
        XCTAssertTrue(world.installedStickerSets(.emoji).allSatisfy { TruthWorld.stickerSet($0)?.kind == .emoji })
        func ids(_ answer: Any?) -> [Int64]? {
            guard let answer = answer as? Api.messages.AllStickers, case let .allStickers(data) = answer else {
                return nil
            }
            return data.sets.map { set -> Int64 in
                guard case let .stickerSet(setData) = set else {
                    return 0
                }
                return setData.id
            }
        }
        XCTAssertEqual(ids(self.answer(.getAllStickers, world)), world.installedStickerSets(.stickers))
        XCTAssertEqual(ids(self.answer(.getEmojiStickers, world)), world.installedStickerSets(.emoji))
        XCTAssertEqual(ids(self.answer(.getMaskStickers, world)), [])

        let notInstalled = try XCTUnwrap(TruthWorld.stickerCatalog.first(where: { $0.kind == .stickers && !world.installedStickerSets(.stickers).contains($0.id) }))
        let set = try XCTUnwrap(self.answer(.getStickerSet(id: notInstalled.id), world) as? Api.messages.StickerSet)
        guard case let .stickerSet(setData) = set else {
            return XCTFail("not stickerSet")
        }
        XCTAssertEqual(setData.documents.count, 2)
        XCTAssertEqual(truthError(.getStickerSet(id: 1), world: world)?.text, "STICKERSET_INVALID")
        let _ = self.answer(.installStickerSet(id: notInstalled.id, archived: false), world)
        XCTAssertEqual(world.installedStickerSets(.stickers).first, notInstalled.id, "an installed set goes first")
        let order = world.installedStickerSets(.stickers)
        let _ = self.answer(.reorderStickerSets(masks: false, emoji: false, order: [order.last!]), world)
        XCTAssertEqual(world.installedStickerSets(.stickers), [order.last!] + order.dropLast(), "the sets the order leaves out keep theirs")
        let _ = self.answer(.uninstallStickerSet(id: notInstalled.id), world)
        XCTAssertFalse(world.installedStickerSets(.stickers).contains(notInstalled.id))
        let emoji = world.installedStickerSets(.emoji)[0]
        let _ = self.answer(.toggleStickerSets(ids: [emoji], uninstall: false, archive: true, unarchive: false), world)
        XCTAssertFalse(world.installedStickerSets(.emoji).contains(emoji), "an archived set is no longer installed")
        let documents = TruthWorld.stickerSet(emoji)!.documents
        XCTAssertEqual((self.answer(.getCustomEmojiDocuments(ids: documents + [5]), world) as? [Api.Document])?.count, 2)

        // Elsewhere: a push, never logged.
        var random = TruthRandom(seed: 9)
        let installed = try XCTUnwrap(world.stickerSetsChangedElsewhere(.emoji, install: true, random: &random))
        guard case .stickerSets(.changed(.emoji)) = installed.entry.event else {
            return XCTFail("\(installed.entry.event)")
        }
        XCTAssertEqual(installed.entry.pts, 0)
        XCTAssertEqual(world.installedStickerSets(.emoji).first, installed.id)
        let before = world.installedStickerSets(.stickers)
        let reordered = try XCTUnwrap(world.stickerSetsReorderedElsewhere(.stickers))
        guard case let .stickerSets(.order(.stickers, newOrder)) = reordered.event else {
            return XCTFail("\(reordered.event)")
        }
        XCTAssertEqual(newOrder, [before.last!] + before.dropLast())

        // Custom emoji: some messages carry one, a document of the catalog's emoji sets, as an entity of their text.
        let carrying = world.chats().flatMap { world.existing($0) }.filter { !$0.customEmoji.isEmpty }
        XCTAssertFalse(carrying.isEmpty, "no message with a custom emoji")
        XCTAssertTrue(carrying.allSatisfy { $0.customEmoji.allSatisfy { TruthWorld.stickerSet(ofDocument: $0)?.kind == .emoji } })
        guard case let .message(messageData) = TruthApi.message(carrying[0]) else {
            return XCTFail("not a message")
        }
        guard case let .messageEntityCustomEmoji(entity)? = messageData.entities?.first else {
            return XCTFail("no custom emoji entity: \(String(describing: messageData.entities))")
        }
        XCTAssertEqual(entity.documentId, carrying[0].customEmoji[0])

        // A world without stickers has none, and no message carries a custom emoji.
        let plain = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate)
        XCTAssertTrue(plain.installedStickerSets(.stickers).isEmpty && plain.installedStickerSets(.emoji).isEmpty)
        XCTAssertTrue(plain.chats().flatMap { plain.existing($0) }.allSatisfy { $0.customEmoji.isEmpty })
    }

    /// Decision 1: stickers draw from streams of their own, so a world and a session without them are the ones they always
    /// were (with a monoforum and folders too), and a shape without stickers draws no sticker step even with the switch on.
    /// A world with them has the same messages, some with a custom emoji added.
    func testStickersLeaveOtherSeedsAsTheyWere() {
        for seed in UInt64(1) ... 20 {
            for base in [TruthShape.small.withTopicLists.withReadStates.withOutbox, TruthShape.small.withTopicLists.withReadStates.withOutbox.withMonoforums.withFolders] {
                let plain = makeTruthSession(seed: seed, shape: base, monoforumSteps: true, folderSteps: true, stickerSteps: false, viewSteps: false)
                let drawn = makeTruthSession(seed: seed, shape: base, monoforumSteps: true, folderSteps: true, stickerSteps: true, viewSteps: false)
                XCTAssertEqual(plain.steps.map { $0.description }, drawn.steps.map { $0.description }, "seed \(seed)")
                let with = makeTruthSession(seed: seed, shape: base.withStickers, monoforumSteps: true, folderSteps: true, stickerSteps: true, viewSteps: false)
                XCTAssertEqual(with.steps.filter { !Self.isStickerStep($0) }.map { $0.description }, plain.steps.map { $0.description }, "seed \(seed): the sticker steps moved the others")
                XCTAssertEqual(with.ptsTotalLimit, plain.ptsTotalLimit)
                let old = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base)
                let new = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base.withStickers)
                for chat in old.chats() {
                    XCTAssertEqual(old.existing(chat).map { [$0.id, $0.date] }, new.existing(chat).map { [$0.id, $0.date] }, "seed \(seed): \(chat)")
                    XCTAssertEqual(old.existing(chat).map { $0.text }, new.existing(chat).map { $0.text }, "seed \(seed): \(chat)")
                    XCTAssertEqual(old.existing(chat), new.existing(chat).map { message -> TruthMessage in
                        var message = message
                        message.customEmoji = []
                        return message
                    }, "seed \(seed): \(chat)")
                }
                XCTAssertEqual(old.pts, new.pts)
                XCTAssertEqual(old.date, new.date)
                XCTAssertEqual(old.chatFolders, new.chatFolders)
            }
        }
    }

    /// Stories (decision 5): a world with them has one to three stories for each of the first three users, and some
    /// messages are a story's media (`messageMediaStory`, by reference); `getStoriesByID` answers only the live ones, and
    /// a deleted or expired story is no longer live. A world without them has none.
    func testAWorldWithStoriesHasThemAndMessagesCarryThem() {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: TruthShape.small.withStoryReplies)
        for peer in TruthShape.small.storyPeers {
            XCTAssertTrue((1 ... 3).contains(world.stories[peer]?.count ?? 0), "\(peer): \(world.stories[peer] ?? [])")
        }
        let carrying = world.chats().flatMap { world.existing($0) }.filter { $0.story != nil }
        XCTAssertFalse(carrying.isEmpty, "no message is a story's media")
        guard case let .message(data) = TruthApi.message(carrying[0]), case let .messageMediaStory(media)? = data.media else {
            return XCTFail("the message carries no messageMediaStory")
        }
        XCTAssertEqual(media.id, carrying[0].story?.id)
        let replying = world.chats().flatMap { world.existing($0) }.filter { $0.replyStory != nil }
        XCTAssertFalse(replying.isEmpty, "no message replies to a story")
        guard case let .message(replyData) = TruthApi.message(replying[0]), case let .messageReplyStoryHeader(header)? = replyData.replyTo else {
            return XCTFail("the reply carries no messageReplyStoryHeader")
        }
        XCTAssertEqual(header.storyId, replying[0].replyStory?.id)
        let key = TruthStoryKey(peer: 201, id: 1)
        func answered(_ ids: [Int32]) -> [Int32] {
            guard case let .stories(data)? = truthAnswer(.getStoriesByID(peer: .user(201), ids: ids), world: world, limits: TruthLimits()) as? Api.stories.Stories else {
                return [-1]
            }
            return data.stories.compactMap { item -> Int32? in
                if case let .storyItem(item) = item {
                    return item.id
                }
                return nil
            }
        }
        XCTAssertEqual(answered([1]), [1])
        XCTAssertTrue(world.endStory(key, deleted: true))
        XCTAssertFalse(world.endStory(key, deleted: false), "a deleted story expired")
        XCTAssertEqual(answered([1]), [])
        let plain = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate)
        XCTAssertTrue(plain.stories.isEmpty)
        XCTAssertTrue(plain.chats().flatMap { plain.existing($0) }.allSatisfy { $0.story == nil })
    }

    /// Decision 1: stories draw from streams of their own, so a world and a session without them are the ones they always
    /// were (with a monoforum, folders and stickers too), and a shape without stories draws no story step even with the
    /// switch on. A world with them has the same messages, some a story's media.
    func testStoriesLeaveOtherSeedsAsTheyWere() {
        for seed in UInt64(1) ... 20 {
            for base in [TruthShape.small.withTopicLists.withReadStates.withOutbox, TruthShape.small.withTopicLists.withReadStates.withOutbox.withMonoforums.withFolders.withStickers] {
                let plain = makeTruthSession(seed: seed, shape: base, monoforumSteps: true, folderSteps: true, stickerSteps: true, storySteps: false, viewSteps: false)
                let drawn = makeTruthSession(seed: seed, shape: base, monoforumSteps: true, folderSteps: true, stickerSteps: true, storySteps: true, viewSteps: false)
                XCTAssertEqual(plain.steps.map { $0.description }, drawn.steps.map { $0.description }, "seed \(seed)")
                let with = makeTruthSession(seed: seed, shape: base.withStoryReplies, monoforumSteps: true, folderSteps: true, stickerSteps: true, storySteps: true, viewSteps: false)
                XCTAssertEqual(with.steps.filter { !Self.isStoryStep($0) }.map { $0.description }, plain.steps.map { $0.description }, "seed \(seed): the story steps moved the others")
                XCTAssertEqual(with.ptsTotalLimit, plain.ptsTotalLimit)
                let old = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base)
                let new = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base.withStoryReplies)
                for chat in old.chats() {
                    XCTAssertEqual(old.existing(chat), new.existing(chat).map { message -> TruthMessage in
                        var message = message
                        message.story = nil
                        message.replyStory = nil
                        return message
                    }, "seed \(seed): \(chat)")
                }
                XCTAssertEqual(old.pts, new.pts)
                XCTAssertEqual(old.date, new.date)
                XCTAssertEqual(old.chatFolders, new.chatFolders)
                XCTAssertEqual(old.installedStickerSets(.stickers), new.installedStickerSets(.stickers))
            }
        }
    }

    /// Drafts made elsewhere (decision 9): the drafts' stream adds steps and moves no other, with the other switches on or
    /// off, and the world starts as it did.
    func testDraftsLeaveOtherSeedsAsTheyWere() {
        for seed in UInt64(1) ... 20 {
            for base in [TruthShape.small.withTopicLists.withReadStates.withOutbox, TruthShape.small.withTopicLists.withReadStates.withOutbox.withMonoforums.withFolders.withStickers.withStoryReplies] {
                let plain = makeTruthSession(seed: seed, shape: base, monoforumSteps: true, folderSteps: true, stickerSteps: true, storySteps: true, draftSteps: false, viewSteps: false)
                let drawn = makeTruthSession(seed: seed, shape: base, monoforumSteps: true, folderSteps: true, stickerSteps: true, storySteps: true, draftSteps: true, viewSteps: false)
                XCTAssertEqual(plain.steps.map { $0.description }, drawn.steps.map { $0.description }, "seed \(seed): a shape without drafts drew draft steps")
                let with = makeTruthSession(seed: seed, shape: base.withDrafts, monoforumSteps: true, folderSteps: true, stickerSteps: true, storySteps: true, draftSteps: true, viewSteps: false)
                XCTAssertEqual(with.ptsTotalLimit, plain.ptsTotalLimit)
                // `plain` is `with` without the drafts' own steps: a subsequence, every other step a draft's.
                var index = 0
                for step in with.steps {
                    if index < plain.steps.count && step.description == plain.steps[index].description {
                        index += 1
                    } else {
                        XCTAssertTrue(Self.isDraftStep(step), "seed \(seed): \(step) is no draft step")
                    }
                }
                XCTAssertEqual(index, plain.steps.count, "seed \(seed): the draft steps moved the others")
                let old = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base)
                let new = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base.withDrafts.withDifferenceCarries)
                for chat in old.chats() {
                    XCTAssertEqual(old.existing(chat), new.existing(chat), "seed \(seed): \(chat)")
                }
                XCTAssertEqual(old.pts, new.pts)
                XCTAssertEqual(old.date, new.date)
                XCTAssertEqual(old.seq, new.seq)
            }
        }
    }

    /// The refresh machine's entries (launch sync time, Part 4a) off: every session and world is the one it was, with the
    /// view steps and the counters on (as the long runs draw them); on, their steps are drawn over the others without
    /// moving them, and the world starts as it did.
    func testRefreshLeavesOtherSeedsAsTheyWere() {
        for seed in UInt64(1) ... 20 {
            for base in [TruthShape.small.withTopicLists.withReadStates.withOutbox, TruthShape.small.withTopicLists.withReadStates.withOutbox.withCounters.withDifferenceCarries] {
                let plain = makeTruthSession(seed: seed, shape: base, counterSteps: true, viewSteps: true, refreshSteps: false)
                let drawn = makeTruthSession(seed: seed, shape: base, counterSteps: true, viewSteps: true, refreshSteps: true)
                XCTAssertEqual(plain.steps.map { $0.description }, drawn.steps.map { $0.description }, "seed \(seed): a shape without the refresh entries drew their steps")
                let with = makeTruthSession(seed: seed, shape: base.withRefresh, counterSteps: true, viewSteps: true, refreshSteps: true)
                XCTAssertEqual(with.ptsTotalLimit, plain.ptsTotalLimit)
                var index = 0
                var drawnRefresh = 0
                for step in with.steps {
                    if index < plain.steps.count && step.description == plain.steps[index].description {
                        index += 1
                    } else if case .refreshChange = step {
                        drawnRefresh += 1
                    } else {
                        XCTFail("seed \(seed): \(step) is no refresh step")
                    }
                }
                XCTAssertEqual(index, plain.steps.count, "seed \(seed): the refresh steps moved the others")
                XCTAssertGreaterThan(drawnRefresh, 0, "seed \(seed): no refresh step drawn")
                let old = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base)
                let new = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base.withRefresh)
                for chat in old.chats() {
                    XCTAssertEqual(old.existing(chat), new.existing(chat), "seed \(seed): \(chat)")
                }
                XCTAssertEqual(old.pts, new.pts)
                XCTAssertEqual(old.date, new.date)
                XCTAssertEqual(old.seq, new.seq)
            }
        }
    }

    /// The refresh machine's entries' answers: each hashed one carries the entry's version, not modified when asked with
    /// it; a change moves the version and pushes only a signalled entry that has a push; the app configuration carries the
    /// session's `pts_total_limit`.
    func testRefreshAnswersCarryTheVersion() {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 0 ... 0, baseDate: self.baseDate, shape: TruthShape.small.withRefresh)
        world.appConfigurationPtsTotalLimit = 25
        guard case .availableReactionsNotModified? = truthAnswer(.getAvailableReactions(hash: 1), world: world, limits: TruthLimits()) as? Api.messages.AvailableReactions else {
            return XCTFail("the version asked is not modified")
        }
        XCTAssertNil(world.changeRefresh(.availableReactions, signalled: true), "the reactions have no push")
        guard case let .availableReactions(reactions)? = truthAnswer(.getAvailableReactions(hash: 1), world: world, limits: TruthLimits()) as? Api.messages.AvailableReactions else {
            return XCTFail("a changed list is answered")
        }
        XCTAssertEqual(reactions.hash, 2)
        guard case let .attachMenuBots(bots)? = truthAnswer(.getAttachMenuBots(hash: 0), world: world, limits: TruthLimits()) as? Api.AttachMenuBots else {
            return XCTFail("the bots are answered to hash 0")
        }
        XCTAssertEqual(bots.hash, 1)
        guard case .refresh(.attachMenuBots)? = world.changeRefresh(.attachMenuBots, signalled: true)?.event else {
            return XCTFail("a signalled change of the bots pushes")
        }
        XCTAssertNil(world.changeRefresh(.appConfiguration, signalled: false), "an unsignalled change pushes nothing")
        guard case let .appConfig(config)? = truthAnswer(.getAppConfig(hash: 1), world: world, limits: TruthLimits()) as? Api.help.AppConfig else {
            return XCTFail("a changed configuration is answered")
        }
        XCTAssertEqual(config.hash, 2)
        XCTAssertEqual(JSON(apiJson: config.config)?["pts_total_limit"] as? Double, 25.0)
        guard case .appConfigNotModified? = truthAnswer(.getAppConfig(hash: 2), world: world, limits: TruthLimits()) as? Api.help.AppConfig else {
            return XCTFail("the version asked is not modified")
        }
        XCTAssertNotNil(truthAnswer(.getTopPeers(flags: 1 << 2, hash: 0), world: world, limits: TruthLimits()) as? Api.contacts.TopPeers)
    }

    /// Pinned saved chats (decision 7) off: every session and world is the one it was, with the other features on and off;
    /// on, its steps are drawn over the others without moving them.
    func testPinnedSavedLeavesOtherSeedsAsTheyWere() {
        for seed in UInt64(1) ... 20 {
            for base in [TruthShape.small.withTopicLists.withReadStates.withOutbox, TruthShape.small.withTopicLists.withReadStates.withOutbox.withMonoforums.withFolders.withStickers.withStoryReplies.withDrafts.withDifferenceCarries] {
                let plain = makeTruthSession(seed: seed, shape: base, monoforumSteps: true, folderSteps: true, stickerSteps: true, storySteps: true, draftSteps: true, pinnedSavedSteps: false, viewSteps: false)
                let drawn = makeTruthSession(seed: seed, shape: base, monoforumSteps: true, folderSteps: true, stickerSteps: true, storySteps: true, draftSteps: true, pinnedSavedSteps: true, viewSteps: false)
                XCTAssertEqual(plain.steps.map { $0.description }, drawn.steps.map { $0.description }, "seed \(seed): a shape without pinned saved chats drew their steps")
                let with = makeTruthSession(seed: seed, shape: base.withPinnedSaved, monoforumSteps: true, folderSteps: true, stickerSteps: true, storySteps: true, draftSteps: true, pinnedSavedSteps: true, viewSteps: false)
                XCTAssertEqual(with.ptsTotalLimit, plain.ptsTotalLimit)
                var index = 0
                for step in with.steps {
                    if index < plain.steps.count && step.description == plain.steps[index].description {
                        index += 1
                    } else {
                        XCTAssertTrue(Self.isPinnedSavedStep(step), "seed \(seed): \(step) is no pinned saved step")
                    }
                }
                XCTAssertEqual(index, plain.steps.count, "seed \(seed): the pinned saved steps moved the others")
                let old = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base)
                let new = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: base.withPinnedSaved)
                for chat in old.chats() {
                    XCTAssertEqual(old.existing(chat), new.existing(chat), "seed \(seed): \(chat)")
                }
                XCTAssertEqual(old.pts, new.pts)
                XCTAssertEqual(old.date, new.date)
                XCTAssertEqual(old.seq, new.seq)
                XCTAssertEqual(new.savedPinned, [])
            }
        }
    }

    private static func isPinnedSavedStep(_ step: TruthStep) -> Bool {
        switch step {
        case .savedPinElsewhere, .savedReorderElsewhere, .savedPinLocally, .savedReorderLocally:
            return true
        case let .failNext(name, _, _):
            return name == "messages.getPinnedSavedDialogs" || name == "messages.reorderPinnedSavedDialogs"
        default:
            return false
        }
    }

    private static func isDraftStep(_ step: TruthStep) -> Bool {
        switch step {
        case .draftElsewhere, .draftLocally:
            return true
        case let .failNext(name, _, _):
            return name == "messages.saveDraft"
        default:
            return false
        }
    }

    /// The owner's Q5 answer ("Yes, difference carries them"): with `differenceCarries`, a pinned order, a draft and a
    /// channel's read made elsewhere each move the clock and the seq; a difference asked from before them carries them, at
    /// the same pts, and one asked from after carries nothing. Without, nothing of that changes.
    func testADifferenceCarriesWhatHasNoPts() {
        let shape = TruthShape.small.withReadStates.withOutbox
        for carries in [false, true] {
            let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: carries ? shape.withDifferenceCarries : shape)
            let before = (pts: world.pts, date: world.date, seq: world.seq)
            XCTAssertNotNil(world.pinnedElsewhere([.user(201)]))
            XCTAssertNotNil(world.draftElsewhere(.user(202), text: "elsewhere 1"))
            let channel = TruthPeer.channel(302)
            let top = world.existing(channel).last?.id ?? 0
            let read = world.readElsewhere(channel, outbox: false, maxId: top)
            XCTAssertEqual(world.pts, before.pts)
            XCTAssertEqual(world.seq, carries ? before.seq + (read == nil ? 2 : 3) : before.seq)
            let answer = truthAnswer(.getDifference(pts: before.pts, ptsLimit: nil, ptsTotalLimit: nil, date: before.date, qts: 0), world: world, limits: TruthLimits())
            guard let difference = answer as? Api.updates.Difference else {
                return XCTFail("no difference: \(String(describing: answer))")
            }
            switch difference {
            case let .difference(data):
                XCTAssertTrue(carries, "a difference without differenceCarries")
                let names = data.otherUpdates.map { "\($0)".prefix(30) }
                XCTAssertTrue(data.otherUpdates.contains(where: { if case .updatePinnedDialogs = $0 { return true } else { return false } }), "\(names)")
                XCTAssertTrue(data.otherUpdates.contains(where: { if case .updateDraftMessage = $0 { return true } else { return false } }), "\(names)")
                XCTAssertEqual(world.carriedPinnedOrder, [.user(201)])
                XCTAssertTrue(world.draftTold(.user(202)))
            case .differenceEmpty:
                XCTAssertFalse(carries, "an empty difference with differenceCarries")
                XCTAssertFalse(world.draftTold(.user(202)))
            default:
                XCTFail("\(difference)")
            }
            if carries {
                let after = truthAnswer(.getDifference(pts: world.pts, ptsLimit: nil, ptsTotalLimit: nil, date: world.date, qts: 0), world: world, limits: TruthLimits())
                if case .differenceEmpty? = after as? Api.updates.Difference {
                } else {
                    XCTFail("a difference from now carries something: \(String(describing: after))")
                }
            }
        }
    }

    /// Drafts made elsewhere (decision 9): with `drafts`, a dialog carries the chat's draft with its date and the app is
    /// told it; a cleared one is in no dialog. Without, dialogs carry none.
    func testADialogCarriesTheDraft() {
        for drafts in [false, true] {
            let shape = TruthShape.small.withOutbox
            let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: drafts ? shape.withDrafts : shape)
            XCTAssertNotNil(world.draftElsewhere(.user(201), text: "elsewhere 1"))
            let answer = truthAnswer(.getPeerDialogs(peers: [.user(201)]), world: world, limits: TruthLimits())
            guard case let .peerDialogs(data)? = answer as? Api.messages.PeerDialogs, case let .dialog(dialog)? = data.dialogs.first else {
                return XCTFail("no dialog: \(String(describing: answer))")
            }
            if drafts {
                guard case let .draftMessage(draft)? = dialog.draft else {
                    return XCTFail("no draft: \(String(describing: dialog.draft))")
                }
                XCTAssertEqual(draft.message, "elsewhere 1")
                XCTAssertTrue(world.draftTold(.user(201)))
            } else {
                XCTAssertNil(dialog.draft)
                XCTAssertFalse(world.draftTold(.user(201)))
            }
        }
    }

    private static func isStoryStep(_ step: TruthStep) -> Bool {
        switch step {
        case .storyElsewhere:
            return true
        case let .failNext(name, _, _):
            return truthStoryRequests.contains(where: { $0.name == name })
        default:
            return false
        }
    }

    private static func isStickerStep(_ step: TruthStep) -> Bool {
        switch step {
        case .stickersLocally, .stickersElsewhere:
            return true
        case let .failNext(name, _, _):
            return truthStickerRequests.contains(where: { $0.name == name })
        default:
            return false
        }
    }

    private static func isChatFolderStep(_ step: TruthStep) -> Bool {
        switch step {
        case .chatFolderLocally, .chatFolderElsewhere:
            return true
        case let .failNext(name, _, _):
            return truthChatFolderRequests.contains(where: { $0.name == name })
        default:
            return false
        }
    }

    private static func isMonoforumStep(_ step: TruthStep) -> Bool {
        switch step {
        case .receiveInMonoforum, .answerInMonoforum, .deleteInMonoforum:
            return true
        case let .openTopicList(list):
            return list == .channel(306)
        case let .failNext(name, _, _):
            return name == "messages.getSavedDialogs" || name == "messages.getSavedDialogsByID"
        default:
            return false
        }
    }
}
