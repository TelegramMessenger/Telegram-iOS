import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore
import TelegramApi

/// The no-hidden-gap design on the host (docs/superpowers/specs/2026-11-15-chat-history-no-hidden-gap-design.md): every
/// chat keeps a history anchor (Postbox's), in-order delivery stores in order and moves it, and any other store holes
/// below what it stores, so no chat shows two messages side by side with one missing between them.
final class HiddenGapTests: StateSyncTestCase {
    private func anchor(_ peerId: PeerId) -> MessageHistoryAnchor? {
        return self.fixture.transaction { transaction in
            return transaction.getMessageHistoryAnchor(peerId: peerId, namespace: Namespaces.Message.Cloud)
        } ?? nil
    }

    /// The channel's poll (`getChannelDifference`) is answered too long, its dialog's top `top` at `pts`: the core path's
    /// channel machine creates the state of a channel a dialogs answer listed without one so (phase C4h).
    private func answerChannelPollTooLong(_ channelId: Int64, top: Int32, pts: Int32) {
        self.server.always("updates.getChannelDifference", { _ in
            return .result(StateSyncApi.channelDifferenceTooLong(dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(channelId), topMessage: top, pts: pts), messages: [StateSyncApi.channelPost(id: top, channelId: channelId, date: self.baseDate + top)], chats: [StateSyncApi.broadcastChannel(id: channelId)]))
        })
    }

    /// Who created `channel`'s state: the pinned chats' or folders' sync itself (the old path: no channel poll), or the
    /// channel machine's poll it handed the channel to (the core path, phase C4h: the sync writes no channel state).
    private func assertChannelStateCreatedBy(_ channel: PeerId, pinnedOrFolderSync: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let polled = self.server.requestNames.contains("updates.getChannelDifference")
        if pinnedOrFolderSync {
            XCTAssertFalse(polled, "the old path's sync left the channel's state to a poll: \(self.server.requestNames)", file: file, line: line)
        } else {
            XCTAssertTrue(polled, "the core path's sync wrote the channel's state itself: \(self.server.requestNames)", file: file, line: line)
        }
    }

    private func bottomView(_ peerId: PeerId) -> SignalRecorder<MessageHistoryView> {
        return self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [], keepingMessageIdsUnderHoles: []) |> map { $0.0 })
    }

    private func ids(_ view: MessageHistoryView) -> [Int32] {
        return view.entries.map { $0.message.id.id }
    }

    /// Channel 400 at pts 10 with posts 1...5 stored and nothing missing: its state's anchor 5, read before any store.
    private func seedChannelUpTo5() -> PeerId {
        let channel = self.seedChannel(400, pts: 10, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: 5))
        }
        for id: Int32 in 1 ... 5 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "p\(id)", location: .Random)
        }
        self.fixture.removeAllHoles(peerId: channel)
        return channel
    }

    /// A post pushed in order (pts 11 over 10) moves the channel's anchor to it, and a view at the bottom shows 1...6
    /// with nothing loading.
    func testAChannelPushInOrderMovesTheAnchorAndShowsNoLoading() {
        let channel = self.seedChannelUpTo5()
        self.launchIdle()
        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 6, channelId: 400, date: self.baseDate + 6), pts: 11)], chats: [StateSyncApi.broadcastChannel(id: 400)], date: self.baseDate + 6, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.anchor(channel), .id(6))
        let view = self.bottomView(channel).wait(until: { values in
            return values.last.map { self.ids($0) == [1, 2, 3, 4, 5, 6] } ?? false
        }).last
        XCTAssertEqual(view?.isLoading, false)
    }

    /// A private chat's message pushed in order (the account's pts 101 over 100) moves the chat's anchor to it.
    func testAPrivateChatMessageInOrderMovesItsAnchor() {
        let user = self.seedUserChat(201)
        for id: Int32 in 1 ... 5 {
            self.fixture.storeMessage(peerId: user, id: id, timestamp: self.baseDate + id, authorId: user, text: "m\(id)", location: .Random)
        }
        self.fixture.removeAllHoles(peerId: user)
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: user, namespace: Namespaces.Message.Cloud, anchor: .id(5))
        }
        self.launchIdle()
        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewMessage(StateSyncApi.privateMessage(id: 6, peerUserId: 201, fromUserId: 201, date: self.baseDate + 6), pts: 101)], users: [StateSyncApi.user(id: 201, firstName: "U201")], date: self.baseDate + 6, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.anchor(user), .id(6))
        XCTAssertTrue(self.fixture.holes(peerId: user).intersection(IndexSet(integersIn: 1 ... 6)).isEmpty)
    }

    /// A channel's post carried by the account's own feed (`updateNewMessage`, which the account's pts orders, not the
    /// channel's; the server may never send one) is stored out of order (P6(a) of the C4a.2 plan): a hole below it down
    /// to the anchor, and nothing claimed above it, where it is no dialog's top. The hole the channel kept above the post
    /// stays.
    func testAChannelMessageInTheAccountFeedHolesBelowItself() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 10 ... (Int32.max - 1))
        }
        self.launchIdle()
        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewMessage(StateSyncApi.channelPost(id: 8, channelId: 400, date: self.baseDate + 8), pts: 101)], chats: [StateSyncApi.broadcastChannel(id: 400)], date: self.baseDate + 8, seq: 0))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.transaction { $0.getMessage(MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: 8)) } ?? nil)
        XCTAssertEqual(self.anchor(channel), .id(5))
        let holes = self.fixture.holes(peerId: channel)
        XCTAssertTrue(holes.contains(integersIn: 6 ... 7), "the hole below the post: \(Array(holes.rangeView))")
        XCTAssertFalse(holes.contains(8))
        XCTAssertTrue(holes.contains(integersIn: 10 ... Int(Int32.max - 1)), "the hole above the post: \(Array(holes.rangeView))")
    }

    /// A post loaded by id (a link) above the anchor is stored under a hole down to the anchor: a view at the bottom
    /// never shows 5 and 9 side by side.
    func testAMessageLoadedByIdAboveTheAnchorIsUnderAHole() {
        let channel = self.seedChannelUpTo5()
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in
            return .result(StateSyncApi.channelMessages(pts: 10, [StateSyncApi.channelPost(id: 9, channelId: 400, date: self.baseDate + 9)], chats: [StateSyncApi.broadcastChannel(id: 400)]))
        })
        // Its first value is `.progress`, before the request goes out: wait for the result.
        let loaded = _internal_getMessagesLoadIfNecessary([self.messageId(channel, 9)], postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId)
        |> filter { result in
            if case .result = result {
                return true
            }
            return false
        }
        |> map { _ in Void() }
        |> `catch` { _ -> Signal<Void, NoError> in .single(Void()) }
        let _ = self.fixture.wait(loaded)

        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 9)))
        XCTAssertEqual(self.fixture.holes(peerId: channel).intersection(IndexSet(integersIn: 1 ... 9)), IndexSet(integersIn: 6 ... 8))
        let shown = self.ids(self.bottomView(channel).wait(until: { !$0.isEmpty }).last!)
        XCTAssertFalse(shown.contains(5) && shown.contains(9), "5 and 9 shown side by side: \(shown)")
    }

    /// The initial anchor (a database from before anchors, forward only): a channel's state's, a private chat's newest
    /// stored message, nothing for a channel without one.
    func testTheInitialAnchorIsTheChannelsStateOrTheNewestStoredMessage() {
        let channel = self.seedChannel(401, pts: 10, storedMessageId: nil)
        let unanchored = self.seedChannel(402, pts: 10, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: 7))
        }
        let user = self.seedUserChat(202)
        for id: Int32 in 1 ... 5 {
            self.fixture.storeMessage(peerId: user, id: id, timestamp: self.baseDate + id, authorId: user, text: "m\(id)", location: .Random)
        }
        let anchors = self.fixture.transaction { transaction in
            return [channel, user, unanchored].map { initialMessageHistoryAnchor(transaction: transaction, peerId: $0, namespace: Namespaces.Message.Cloud) }
        } ?? []

        XCTAssertEqual(anchors, [.id(7), .id(5), .none])
    }

    /// The notification extension's channel poll (`standalonePollChannelOnce`) reaches the same in-order sites: its
    /// difference moves the anchor and adds no hole.
    func testTheExtensionsPollStoresInOrder() {
        let channel = self.seedChannelUpTo5()
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 11, newMessages: [
            StateSyncApi.channelPost(id: 6, channelId: 400, date: self.baseDate + 6)
        ])))
        let _ = self.fixture.wait(standalonePollChannelOnce(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, peerId: channel, stateManager: self.stateManager))

        XCTAssertEqual(self.anchor(channel), .id(6))
        XCTAssertTrue(self.fixture.holes(peerId: channel).intersection(IndexSet(integersIn: 1 ... 6)).isEmpty)
    }

    // MARK: - Dialog writers (R1's anchor from a dialog, R2 below a dialog's top, R3's batch)

    private let rootChatListHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

    /// Stores `ids` of `peerId` (`photo` among them tagged `.photoOrVideo`, `pinned` tagged `.pinned`, each id of `threads`
    /// in its thread instead of a channel's 1), clears every hole (those threads' too) and sets the chat's anchor: a fully
    /// loaded history.
    private func seedHistory(_ peerId: PeerId, _ ids: ClosedRange<Int32>, photo: Int32? = nil, pinned: Int32? = nil, threads: [Int32: Int64] = [:], anchor: MessageHistoryAnchor) {
        let channelThreadId: Int64? = peerId.namespace == Namespaces.Peer.CloudChannel ? 1 : nil
        let messages = ids.map { id -> StoreMessage in
            var tags: MessageTags = []
            if id == photo {
                tags.insert(.photoOrVideo)
            }
            if id == pinned {
                tags.insert(.pinned)
            }
            return StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threads[id] ?? channelThreadId, timestamp: self.baseDate + id, flags: [.Incoming], tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "m\(id)", attributes: [], media: [])
        }
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages(messages, location: .Random)
            transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
            for threadId in Set(threads.values) {
                transaction.closeHistoryRange(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
            }
            setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: anchor)
        }
    }

    /// The ids of 1...60 under a hole of `peerId`'s thread `threadId`.
    private func threadHoles(_ peerId: PeerId, _ threadId: Int64) -> IndexSet {
        let holes = self.fixture.transaction { transaction -> IndexSet in
            return transaction.getThreadIndexHoles(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud)
        } ?? IndexSet()
        return holes.intersection(IndexSet(integersIn: 1 ... 60))
    }

    /// The ids of 1...60 under one of `peerId`'s holes in `space`.
    private func holes(_ peerId: PeerId, _ space: MessageHistoryHoleSpace) -> IndexSet {
        return self.fixture.transaction { transaction -> IndexSet in
            var result = IndexSet()
            for id: Int32 in 1 ... 60 where transaction.getHole(containing: self.messageId(peerId, id))[space] != nil {
                result.insert(Int(id))
            }
            return result
        } ?? IndexSet()
    }

    /// The root chat list's first page (`fetchChatListHole`, whose write both paths share), run to completion with no
    /// state manager: the account's difference never runs, so the page's tops are newer than anything delivered in order.
    private func fillRootChatListPage(dialogs: [Api.Dialog], messages: [Api.Message], chats: [Api.Chat] = [], users: [Api.User] = [], file: StaticString = #filePath, line: UInt = #line) {
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(dialogs: dialogs, messages: messages, chats: chats, users: users)))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))))
        let finished: Signal<Bool, NoError> = fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: self.rootChatListHole)
        |> map { _ -> Bool in }
        |> then(Signal<Bool, NoError>.single(true))
        XCTAssertEqual(self.fixture.wait(finished, file: file, line: line), true, "the page did not complete", file: file, line: line)
    }

    /// A page names a private chat's newer top (9) while the account is behind: 9 is stored under R2's hole down to the
    /// chat's anchor (6...8), the anchor stays (the page proves nothing in order) and a view at the bottom never shows 5
    /// next to 9.
    func testAPagesNewerTopAboveAPrivateChatsGapShowsAHole() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(201)
        self.seedHistory(user, 1 ... 5, anchor: .id(5))

        self.fillRootChatListPage(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(201), topMessage: 9)], messages: [self.incomingMessage(9, from: 201, date: self.baseDate + 9)], users: [StateSyncApi.user(id: 201, firstName: "U201")])

        XCTAssertNotNil(self.fixture.message(self.messageId(user, 9)))
        XCTAssertEqual(self.fixture.holes(peerId: user).intersection(IndexSet(integersIn: 1 ... 9)), IndexSet(integersIn: 6 ... 8))
        XCTAssertEqual(self.anchor(user), .id(5))
        let shown = self.ids(self.bottomView(user).wait(until: { !$0.isEmpty }).last!)
        XCTAssertFalse(shown.contains(5) && shown.contains(9), "5 and 9 shown side by side: \(shown)")
    }

    /// A page gives a private chat without an anchor (an account reset's chat beyond the first page) its first one: the
    /// dialog's top, with [1, top - 1] holed in every space, so its photos tab shows no older photo next to a newer one
    /// and the next in-order message clears no stored top into a hole.
    func testAPageGivesAPrivateChatWithoutAnAnchorItsTop() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(202)
        self.seedHistory(user, 1 ... 3, photo: 2, anchor: .none)

        self.fillRootChatListPage(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(202), topMessage: 9)], messages: [self.incomingMessage(9, from: 202, date: self.baseDate + 9)], users: [StateSyncApi.user(id: 202, firstName: "U202")])

        XCTAssertEqual(self.anchor(user), .id(9))
        XCTAssertTrue(self.holes(user, .everywhere).isSuperset(of: IndexSet(integersIn: 1 ... 8)))
        XCTAssertTrue(self.holes(user, .tag(.photoOrVideo)).isSuperset(of: IndexSet(integersIn: 1 ... 8)), "the photos tab is not holed below the new anchor: \(self.holes(user, .tag(.photoOrVideo)))")
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "in order", location: .InOrder)
        XCTAssertTrue(self.holes(user, .everywhere).intersection(IndexSet(integersIn: 9 ... 10)).isEmpty, "in-order delivery holed the stored top")
    }

    /// A private chat with nothing stored and its history closed to the top (a fill that found nothing), owing a photo (3)
    /// the account's difference has not delivered yet: a page gives it its first anchor at its top (5, not a photo). The
    /// photo must stay under a hole of the photos tab below the anchor, or a photo stored later above it (6, `.Random`)
    /// shows there without it.
    func testAPagesFirstAnchorHolesEverySpaceBelowTheTopWithNothingStored() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(205)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: user, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
            setHistoryAnchor(transaction: transaction, peerId: user, anchor: .none)
        }
        XCTAssertTrue(self.holes(user, .tag(.photoOrVideo)).isEmpty, "precondition: the photos tab is closed: \(self.holes(user, .tag(.photoOrVideo)))")

        self.fillRootChatListPage(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(205), topMessage: 5)], messages: [self.incomingMessage(5, from: 205, date: self.baseDate + 5)], users: [StateSyncApi.user(id: 205, firstName: "U205")])
        XCTAssertEqual(self.anchor(user), .id(5))
        XCTAssertTrue(self.holes(user, .tag(.photoOrVideo)).contains(3), "the photos tab holds no hole over 3 below the first anchor 5: \(self.holes(user, .tag(.photoOrVideo)))")
    }

    /// Messages the server deleted while the account was behind (5 and 6) wait under the account reset's hole in a chat
    /// beyond its first page, which has no anchor. A page then gives the chat its top (4) as its first anchor and leaves 5
    /// and 6 under a hole for its next fill to confirm; a message delivered in order (10) must not clear that hole, or the
    /// chat shows messages the server no longer has between 4 and 10.
    func testMessagesDeletedDuringAResetStayUnderAHoleAfterAPagesFirstAnchorAndAnInOrderMessage() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(203)
        self.seedHistory(user, 1 ... 6, anchor: .none)
        self.fixture.transaction { transaction -> Void in
            transaction.addHoleInEverySpace(peerId: user, namespace: Namespaces.Message.Cloud, range: 1 ... (Int32.max - 1))
        }

        self.fillRootChatListPage(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(203), topMessage: 4)], messages: [self.incomingMessage(4, from: 203, date: self.baseDate + 4)], users: [StateSyncApi.user(id: 203, firstName: "U203")])
        XCTAssertTrue(self.holes(user, .everywhere).isSuperset(of: IndexSet(integersIn: 5 ... 6)), "the page left 5 or 6 outside a hole: \(self.holes(user, .everywhere))")

        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "in order", location: .InOrder)
        XCTAssertTrue(self.holes(user, .everywhere).isSuperset(of: IndexSet(integersIn: 5 ... 6)), "in-order delivery cleared the hole over 5 and 6, which the server deleted: \(self.holes(user, .everywhere))")
    }

    /// A counters confirmation (`messages.getPeerDialogs`) stores channel 302's newer top 9 over anchor 5: under R2's
    /// hole 6...8.
    func testAConfirmationsNewerTopIsUnderAHole() {
        self.launchIdle()
        let channel = self.seedChannel(302, pts: 10, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 5, anchor: .id(5))
        self.server.always("messages.getPeerDialogs", { _ in
            return .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(302), topMessage: 9, pts: 10, unreadMentionsCount: 0)], messages: [StateSyncApi.channelPost(id: 9, channelId: 302, date: self.baseDate + 9)], chats: [StateSyncApi.broadcastChannel(id: 302)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)))
        })
        var confirmations: MessageCounterConfirmations? = MessageCounterConfirmations(queue: Queue(name: "HiddenGapTests"), postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId)
        // Teardown blocks run before the fixture closes the Postbox, which must not be held then.
        self.addTeardownBlock {
            confirmations = nil
        }

        confirmations?.update(context: 1, keys: [MessageCounterKey(peerId: channel, threadId: nil, kind: .mention)])

        self.fixture.eventually { self.fixture.message(self.messageId(channel, 9)) != nil }
        XCTAssertEqual(self.fixture.holes(peerId: channel).intersection(IndexSet(integersIn: 1 ... 9)), IndexSet(integersIn: 6 ... 8))
        XCTAssertEqual(self.anchor(channel), .id(5))
    }

    /// The pinned chats' sync lists a pinned channel without a state. On the old path the sync creates the state; on the
    /// core path it writes none (phase C4h: a channel's state is the channel machine's, as for a chat-list page, M4) and
    /// hands the channel to the channel machine at the dialog's pts, whose poll's too-long answer creates it. Either way
    /// its anchor is the dialog's top 9, with 1...8 holed in every space below it, since 1...3 are stored with nothing
    /// known between them and 9.
    func testAPinnedChatsSyncCreatingAnAnchorHolesBelowItsTop() {
        self.launchIdle()
        let channel = self.seedChannel(303, pts: nil, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 3, photo: 2, anchor: .none)
        self.answerChannelPollTooLong(303, top: 9, pts: 20)
        self.server.always("messages.getPinnedDialogs", { _ in
            return .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(303), topMessage: 9, pts: 20, pinned: true)], messages: [StateSyncApi.channelPost(id: 9, channelId: 303, date: self.baseDate + 9)], chats: [StateSyncApi.broadcastChannel(id: 303)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)))
        })
        self.server.always("messages.reorderPinnedDialogs", { _ in .result(Api.Bool.boolTrue) })
        self.fixture.transaction { transaction -> Void in
            addSynchronizePinnedChatsOperation(transaction: transaction, groupId: .root)
        }
        let loop = managedSynchronizePinnedChatsOperations(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager, tag: OperationLogTags.SynchronizePinnedChats).start()
        self.addTeardownBlock {
            loop.dispose()
        }

        self.fixture.eventually(timeout: 15.0) { self.fixture.channelState(channel) != nil }
        self.assertChannelStateCreatedBy(channel, pinnedOrFolderSync: !StateSyncFixture.useLeanSyncCore)
        XCTAssertEqual(self.anchor(channel), .id(9))
        XCTAssertEqual(self.fixture.channelState(channel)?.synchronizedUntilMessageId, 9)
        XCTAssertTrue(self.holes(channel, .everywhere).isSuperset(of: IndexSet(integersIn: 1 ... 8)))
        XCTAssertTrue(self.holes(channel, .tag(.photoOrVideo)).isSuperset(of: IndexSet(integersIn: 1 ... 8)), "the photos tab is not holed below the new anchor: \(self.holes(channel, .tag(.photoOrVideo)))")
    }

    /// A folder's pinned chat missing from the chat list is fetched (`messages.getPeerDialogs`) and its state created, by
    /// the folders' sync on the old path and by the channel machine's poll on the core path (phase C4h, as the pinned
    /// chats' sync above): its anchor is the dialog's top 9, with 1...8 holed in every space.
    func testAFoldersMissingChatGetsItsTopAsItsAnchor() {
        self.launchIdle()
        let channel = StateSyncFixture.channelPeerId(304)
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: channel, accessHash: 1, title: "C304"), state: nil)
        self.seedHistory(channel, 1 ... 3, photo: 2, anchor: .none)
        // Out of the chat list (a channel seen before joining it elsewhere): the folder's sync fetches its dialog.
        self.fixture.transaction { transaction -> Void in
            transaction.updatePeerChatListInclusion(channel, inclusion: .notIncluded)
        }
        let folder: Api.DialogFilter = .dialogFilter(.init(flags: 0, id: 2, title: .textWithEntities(.init(text: "F", entities: [])), emoticon: nil, color: nil, pinnedPeers: [.inputPeerChannel(.init(channelId: 304, accessHash: 1))], includePeers: [], excludePeers: []))
        self.server.always("messages.getDialogFilters", { _ in .result(StateSyncApi.dialogFilters(folders: [folder])) })
        self.server.always("messages.getPeerDialogs", { _ in
            return .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(304), topMessage: 9, pts: 20)], messages: [StateSyncApi.channelPost(id: 9, channelId: 304, date: self.baseDate + 9)], chats: [StateSyncApi.broadcastChannel(id: 304)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)))
        })
        self.answerChannelPollTooLong(304, top: 9, pts: 20)
        let loop = managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager).start()
        self.addTeardownBlock {
            loop.dispose()
        }

        self.fixture.eventually(timeout: 15.0) { self.fixture.message(self.messageId(channel, 9)) != nil && self.fixture.channelState(channel) != nil }
        XCTAssertTrue(self.server.requestNames.contains("messages.getPeerDialogs"), "the folder's missing chat was not fetched: \(self.server.requestNames)")
        self.assertChannelStateCreatedBy(channel, pinnedOrFolderSync: !StateSyncFixture.useLeanSyncCore)
        XCTAssertEqual(self.anchor(channel), .id(9))
        XCTAssertTrue(self.holes(channel, .everywhere).isSuperset(of: IndexSet(integersIn: 1 ... 8)), "no hole below the new anchor: \(self.holes(channel, .everywhere))")
        XCTAssertTrue(self.holes(channel, .tag(.photoOrVideo)).isSuperset(of: IndexSet(integersIn: 1 ... 8)), "the photos tab is not holed below the new anchor: \(self.holes(channel, .tag(.photoOrVideo)))")
    }

    /// Forum 500: 1...9 stored (anchor 9), 10...30 holed. A page names its dialog's top 50 (`dialogTopStored: false`: one
    /// deleted on the device, whose deletion is not sent yet, so the page's write leaves it out, owner decision D2), and
    /// the topic resolution carries topic top 12.
    private func pageAForumWithATopicTop(dialogTopStored: Bool) -> PeerId {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(500), accessHash: 1, title: "F500", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(forum, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: 9))
        self.fixture.seedChat(peerId: forum.id)
        self.seedHistory(forum.id, 1 ... 9, anchor: .id(9))
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: forum.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 10 ... 30)
            if !dialogTopStored {
                cloudChatAddRemoveMessagesOperation(transaction: transaction, peerId: forum.id, threadId: nil, messageIds: [self.messageId(forum.id, 50)], type: .forEveryone)
            }
        }
        self.server.on("messages.getForumTopicsByID", .result(Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: 1, topics: [StateSyncApi.forumTopic(id: 1, peer: StateSyncApi.peerUser(600), title: "General", topMessage: 12)], messages: [StateSyncApi.channelPost(id: 12, channelId: 500, date: self.baseDate + 12, fromUserId: 600)], chats: [], users: [], pts: 10))))

        self.fillRootChatListPage(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(500), topMessage: 50, pts: 10)], messages: [StateSyncApi.channelPost(id: 50, channelId: 500, date: self.baseDate + 50, fromUserId: 600)], chats: [TruthApi.forum(500)], users: [StateSyncApi.user(id: 600, firstName: "U600")])

        XCTAssertTrue(self.server.requestNames.contains("messages.getForumTopicsByID"), "the page resolved no topic: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(forum.id, 12)))
        return forum.id
    }

    /// A topic top stored with a page's dialog tops erases no hole: 12 is under R2's hole [10, 11], and 13...30 stay.
    func testTopicTopsInAPageEraseNoHole() {
        let forum = self.pageAForumWithATopicTop(dialogTopStored: true)

        XCTAssertNotNil(self.fixture.message(self.messageId(forum, 50)))
        XCTAssertTrue(self.fixture.holes(peerId: forum).isSuperset(of: IndexSet(integersIn: 10 ... 30)))
    }

    /// The same page with its dialog's top left out: the topic top is then the newest of the forum's messages the page
    /// stores, and a batch at the top of the history clears the holes above its newest message. A topic top is not the
    /// forum's top (R3: a topic top never removes a hole): 13...30 stay.
    func testATopicTopWithoutItsDialogsTopErasesNoHole() {
        let forum = self.pageAForumWithATopicTop(dialogTopStored: false)

        XCTAssertNil(self.fixture.message(self.messageId(forum, 50)))
        XCTAssertTrue(self.fixture.holes(peerId: forum).isSuperset(of: IndexSet(integersIn: 13 ... 30)), "the topic top erased the hole above it: \(self.fixture.holes(peerId: forum).intersection(IndexSet(integersIn: 1 ... 60)))")
    }

    // MARK: - Resets, too-long answers and the pts jump (R1, R4)

    /// Megagroup `id` at pts 10, posts 1...5 stored with nothing missing (anchor 5): 2 a photo, 3 pinned, 4 in comment
    /// thread 3.
    private func seedMegagroupUpTo5(_ id: Int64) -> PeerId {
        let group = StateSyncFixture.channelPeerId(id)
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: group, accessHash: 1, title: "M\(id)", isBroadcast: false), state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: 5))
        self.fixture.seedChat(peerId: group)
        self.seedHistory(group, 1 ... 5, photo: 2, pinned: 3, threads: [4: 3], anchor: .id(5))
        return group
    }

    /// The old path's page moves channel 410's pts from 10 to 20, which skips whatever the channel delivered between (R4:
    /// a pts jump is a reset): 6...8, between the anchor 5 and the page's top 9, is holed in every space, the photos tab's
    /// among them, and the anchor is the top, so the next post in order from pts 20 (10) clears nothing below the top.
    func testAPagesPtsJumpHolesWhatItSkips() throws {
        try XCTSkipIf(StateSyncFixture.useLeanSyncCore, "the core path's page writes no channel state: its too-long hint polls the channel")
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(410, pts: 10, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 5, photo: 2, anchor: .id(5))

        self.fillRootChatListPage(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(410), topMessage: 9, pts: 20)], messages: [StateSyncApi.channelPost(id: 9, channelId: 410, date: self.baseDate + 9)], chats: [StateSyncApi.broadcastChannel(id: 410)])

        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 20)
        XCTAssertEqual(self.anchor(channel), .id(9))
        for space: MessageHistoryHoleSpace in [.everywhere, .tag(.photoOrVideo)] {
            XCTAssertTrue(self.holes(channel, space).isSuperset(of: IndexSet(integersIn: 6 ... 8)), "\(space) is not holed over what the jump skipped: \(self.holes(channel, space))")
        }

        self.launchIdle()
        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 10, channelId: 410, date: self.baseDate + 10), pts: 21)], chats: [StateSyncApi.broadcastChannel(id: 410)], date: self.baseDate + 10, seq: 0))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 10)))
        XCTAssertEqual(self.anchor(channel), .id(10))
        for space: MessageHistoryHoleSpace in [.everywhere, .tag(.photoOrVideo)] {
            XCTAssertTrue(self.holes(channel, space).isSuperset(of: IndexSet(integersIn: 6 ... 8)), "in-order delivery cleared \(space) over what the jump skipped: \(self.holes(channel, space))")
        }
    }

    /// A page whose pts (15) is below channel 411's stored one (20) is older than what the channel delivered: its pts and
    /// anchor stay (R4 never lowers a pts); the page's top 9 is stored under R2's hole as any other store above the anchor.
    func testAPagesLowerPtsLeavesTheChannel() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(411, pts: 20, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 5, anchor: .id(5))

        self.fillRootChatListPage(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(411), topMessage: 9, pts: 15)], messages: [StateSyncApi.channelPost(id: 9, channelId: 411, date: self.baseDate + 9)], chats: [StateSyncApi.broadcastChannel(id: 411)])

        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 20, "the page lowered the channel's pts")
        XCTAssertEqual(self.anchor(channel), .id(5))
        XCTAssertTrue(self.holes(channel, .everywhere).isSuperset(of: IndexSet(integersIn: 6 ... 8)))
    }

    /// A too-long answer for megagroup 420 (anchor 5; the push of 13 over pts 10 asks for it) holes what it skipped, 6...11
    /// below the answer's top 12, in every space: the main history, each tag (the photos tab, the pinned list) and comment
    /// thread 3; the anchor is the answer's top.
    func testATooLongAnswerHolesEverySpace() {
        let group = self.seedMegagroupUpTo5(420)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(
            dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(420), topMessage: 12, pts: 30),
            messages: [StateSyncApi.channelPost(id: 12, channelId: 420, date: self.baseDate + 12)],
            chats: [TruthApi.megagroup(420)]
        )))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 31)) })

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 13, channelId: 420, date: self.baseDate + 13), pts: 31)], chats: [TruthApi.megagroup(420)], date: self.baseDate + 13, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(group, 12)))
        XCTAssertEqual(self.anchor(group), .id(12))
        for space: MessageHistoryHoleSpace in [.everywhere, .tag(.photoOrVideo), .tag(.pinned)] {
            XCTAssertTrue(self.holes(group, space).isSuperset(of: IndexSet(integersIn: 6 ... 11)), "\(space) is not holed over what the answer skipped: \(self.holes(group, space))")
        }
        XCTAssertTrue(self.threadHoles(group, 3).isSuperset(of: IndexSet(integersIn: 6 ... 11)), "comment thread 3 is not holed over what the answer skipped: \(self.threadHoles(group, 3))")
    }

    /// An account reset (the account's pts jumps, R4): a listed private chat's anchor is its dialog's top; a private chat
    /// it does not list, out of the chat list too, keeps none, since in-order delivery from the new pts proves nothing below
    /// it; every space of every chat is holed from 1, megagroup 421's comment thread 3 among them.
    func testAnAccountResetSetsEveryListedChatsAnchor() {
        let listed = self.seedUserChat(205)
        self.seedHistory(listed, 1 ... 5, anchor: .id(5))
        let unlisted = self.seedUserChat(206)
        self.seedHistory(unlisted, 21 ... 25, anchor: .id(25))
        self.fixture.transaction { transaction -> Void in
            transaction.updatePeerChatListInclusion(unlisted, inclusion: .notIncluded)
        }
        let group = self.seedMegagroupUpTo5(421)
        self.fixture.seedAccount(state: self.state(pts: 100))

        self.startAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [
                StateSyncApi.dialog(peer: StateSyncApi.peerUser(205), topMessage: 9),
                StateSyncApi.dialog(peer: StateSyncApi.peerChannel(421), topMessage: 12, pts: 10)
            ],
            messages: [self.incomingMessage(9, from: 205, date: self.baseDate + 9), StateSyncApi.channelPost(id: 12, channelId: 421, date: self.baseDate + 12)],
            chats: [TruthApi.megagroup(421)],
            users: [StateSyncApi.user(id: 205, firstName: "U205")]
        ))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(listed, 9)), "the reset did not run: \(self.server.requestNames)")
        XCTAssertEqual(self.anchor(listed), .id(9))
        XCTAssertEqual(self.anchor(unlisted), MessageHistoryAnchor.none)
        XCTAssertTrue(self.threadHoles(group, 3).isSuperset(of: IndexSet(integersIn: 1 ... 11)), "comment thread 3 is not holed by the reset: \(self.threadHoles(group, 3))")
    }

    /// The account reset's dialogs page for channel 400 at `pts` with its top post `top`.
    private func resetDialogsOfChannel400(top: Int32, pts: Int32) -> Api.messages.Dialogs {
        return StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(400), topMessage: top, pts: pts)],
            messages: [StateSyncApi.channelPost(id: top, channelId: 400, date: self.baseDate + top)],
            chats: [StateSyncApi.broadcastChannel(id: 400)]
        )
    }

    /// A channel the account reset finds quiet (its pts the answer's, its top 5 its anchor) keeps its top out of the
    /// reset's hole, the history below it under the hole. The top's `.UpperHistoryBlock` at the anchor clears nothing
    /// above it (only a batch above the anchor does), so the reset clears from the top up itself: with the channel's pts
    /// at or below the answer's, what lies above the top is newer than the answer, and the channel's difference
    /// delivers it in order. Until the fix such a channel opened to a loading row and asked for its history again, and
    /// a send there waited for that fill.
    func testAnAccountResetLeavesAQuietChannelsTopOutOfItsHole() {
        let channel = self.seedChannelUpTo5()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 10))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertEqual(self.anchor(channel), .id(5))
        let holes = self.holes(channel, .everywhere)
        XCTAssertFalse(holes.contains(5), "the quiet channel's top stayed under the reset's hole: \(holes)")
        XCTAssertTrue(holes.contains(integersIn: 1 ... 4), "the history below the top is not under the reset's hole: \(holes)")
    }

    /// One whose newest posts 6 and 7 were deleted while it was in sync (deletions move no anchor: its anchor stays 7,
    /// its pts 13) has its top 5 below its anchor and no ghost tail; with its pts the answer's, its top is out of the
    /// hole too, and its anchor comes down to it with the clear.
    func testAnAccountResetLeavesAChannelsTopBelowItsAnchorOutOfItsHole() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 13, invalidatedPts: nil, synchronizedUntilMessageId: 7))
            transaction.setMessageHistoryAnchor(peerId: channel, namespace: Namespaces.Message.Cloud, anchor: .id(7))
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 13))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        let holes = self.holes(channel, .everywhere)
        XCTAssertFalse(holes.contains(5), "the channel's top below its anchor stayed under the reset's hole: \(holes)")
        XCTAssertTrue(holes.contains(integersIn: 1 ... 4), "the history below the top is not under the reset's hole: \(holes)")
        XCTAssertEqual(self.anchor(channel), .id(5), "the anchor stayed above the top the clear left out of every hole")
    }

    /// The same channel whose pts the reset moves (an edit during the gap, pts 14 over 13): its top 5 becomes its
    /// anchor (R4), and it is out of the hole too.
    func testAnAccountResetLeavesAMovedChannelsTopBelowItsOldAnchorOutOfItsHole() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 13, invalidatedPts: nil, synchronizedUntilMessageId: 7))
            transaction.setMessageHistoryAnchor(peerId: channel, namespace: Namespaces.Message.Cloud, anchor: .id(7))
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 14))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertEqual(self.anchor(channel), .id(5))
        let holes = self.holes(channel, .everywhere)
        XCTAssertFalse(holes.contains(5), "the moved channel's top stayed under the reset's hole: \(holes)")
    }

    /// A channel at the answer (pts 10, its top 5) whose anchor 8 lies above the top over posts it owes: 6 and 7, made
    /// after the answer, were owed when a chat-list page's top 8 gave the channel its anchor with 6 and 7 holed, and
    /// 8 was then deleted here (the account's own post). The reset clears the holes from the top up (nothing is stored
    /// above it), which leaves 6 and 7 at or below the anchor neither stored nor under a hole: another writer's store of
    /// 7 (a reply target, `.Random`) at or below the anchor holes nothing below itself, and 6 is missing below it.
    func testAnAccountResetAtTheAnswerLeavesNoOwedPostBelowAnAnchorAboveItsTopUnheld() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... 7)
            setHistoryAnchor(transaction: transaction, peerId: channel, anchor: .id(8))
        }
        XCTAssertEqual(self.anchor(channel), .id(8), "precondition: the anchor 8 above the top")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 10))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        self.assertNothingUnheldAtOrBelowTheAnchor(channel)
        self.fixture.storeMessage(peerId: channel, id: 7, timestamp: self.baseDate + 7, authorId: nil, text: "p7", location: .Random)
        let holes = self.holes(channel, .everywhere)
        XCTAssertTrue(holes.contains(6), "owed post 6 is missing below post 7, outside every hole: \(holes), anchor \(String(describing: self.anchor(channel)))")
    }

    /// Another writer committed channel 400 past the account reset's answer while the reset was in flight: posts 6 and
    /// 7, stored in order at pts 11 and 12 after the dialogs answer (top 5, pts 10) was built. The reset keeps such a
    /// channel's newer pts and anchor, and its messages above the answer's top with them: they are newer than the
    /// answer, and nothing would deliver them again (the pts is past them). Until the fix they went as a ghost tail and
    /// the holes above the top with them, so post 8, pushed in order at pts 13, was stored with 6 and 7 neither stored
    /// nor under a hole below it.
    func testAnAccountResetKeepsAChannelsPostsAnotherWriterStoredPastItsAnswer() {
        let channel = self.seedChannelUpTo5()
        for id: Int32 in 6 ... 7 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "p\(id)", location: .InOrder)
        }
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 12, invalidatedPts: nil, synchronizedUntilMessageId: 7))
        }
        XCTAssertEqual(self.anchor(channel), .id(7), "precondition: posts 6 and 7 were delivered in order")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 10))
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        let ptsAfterReset = self.fixture.transaction { transaction -> Int32? in
            return (transaction.getPeerChatState(channel) as? ChannelState)?.pts
        } ?? nil
        XCTAssertEqual(ptsAfterReset, 12, "precondition: the reset keeps a channel another writer moved past its answer")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)), "post 6, newer than the answer, went as a ghost tail")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 7)), "post 7, newer than the answer, went as a ghost tail")

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 8, channelId: 400, date: self.baseDate + 8), pts: 13)], chats: [StateSyncApi.broadcastChannel(id: 400)], date: self.baseDate + 8, seq: 0))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 8)), "post 8 was not stored: \(self.server.requestNames)")
        let holes = self.holes(channel, .everywhere)
        for id: Int32 in 6 ... 7 {
            XCTAssertTrue(self.fixture.message(self.messageId(channel, id)) != nil || holes.contains(Int(id)), "post \(id) is neither stored nor under a hole below the stored post 8: holes \(holes)")
        }
    }

    /// The same for a private chat on the core path, whose reset keeps the account's pts when another writer (the
    /// notification extension's poll) moved it past the reset's: message 11, stored in order at pts 1000 after the
    /// dialogs answer (top 10) was built, cannot be told from one deleted during the gap, so it stays under the reset's
    /// hole, the chat anchored at it, for the chat's next history fill to confirm, as a chat-list page leaves one; the
    /// follow-up difference from 1000 does not bring it back. Until the fix it went as a ghost tail with the holes
    /// above the top, and 12, delivered in order, was stored with 11 neither stored nor under a hole below it. The old
    /// path's reset moves the account's pts to its own, below 11's, so the follow-up difference delivers it again.
    func testAnAccountResetKeepsAMessageAnotherWriterStoredPastItsAnswerUnderAHole() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own: the follow-up difference delivers 11 again")
        let user = self.seedUserChat(207)
        self.seedHistory(user, 1 ... 11, anchor: .id(11))
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.server.always("messages.getMessages", { _ in .result(StateSyncApi.messages([self.incomingMessage(11, from: 207, date: self.baseDate + 11)])) })
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(207), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 207, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 207, firstName: "U207")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(12, from: 207, date: self.baseDate + 12)],
            users: [StateSyncApi.user(id: 207, firstName: "U207")],
            state: StateSyncApi.state(pts: 1001, qts: 5, date: self.baseDate + 120, seq: 10)
        )))
        self.fixture.resetStateManager()
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 12)), "12 was not delivered: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 11)), "11, maybe newer than the answer, went as a ghost tail")
        let holes = self.holes(user, .everywhere)
        XCTAssertTrue(holes.contains(11), "11 waits for no fill to confirm it: holes \(holes)")
    }

    /// A message kept above the top waits for the chat's next fill even when in-order delivery comes below it first:
    /// the chat is anchored at its newest stored message (11, stored out of order by a fill, so above the anchor 8), so
    /// the follow-up difference's 9 clears no hole and 12, pushed after it, clears only above 11. Without an anchor, 9
    /// became the anchor and 12 took the hole off 10 and 11, showing what the reset could not tell from a message
    /// deleted during the gap.
    func testAnAccountResetKeepsAMessageAboveItsTopUnderAHoleBelowLaterInOrderDelivery() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own and keeps nothing above a top")
        let user = self.seedUserChat(208)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "m11", location: .Random)
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.server.always("messages.getMessages", { _ in .result(StateSyncApi.messages([self.incomingMessage(11, from: 208, date: self.baseDate + 11)])) })
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(208), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 208, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 208, firstName: "U208")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(9, from: 208, date: self.baseDate + 9)],
            users: [StateSyncApi.user(id: 208, firstName: "U208")],
            state: StateSyncApi.state(pts: 1001, qts: 5, date: self.baseDate + 120, seq: 10)
        )))
        self.fixture.resetStateManager()
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 9)), "9 was not delivered: \(self.server.requestNames)")

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewMessage(self.incomingMessage(12, from: 208, date: self.baseDate + 12), pts: 1002, ptsCount: 1)], users: [StateSyncApi.user(id: 208, firstName: "U208")], date: self.baseDate + 12, seq: 0))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(user, 12)), "12 was not delivered: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 11)), "11 went as a ghost tail")
        let holes = self.holes(user, .everywhere)
        XCTAssertTrue(holes.contains(11), "11 waits for no fill to confirm it: holes \(holes)")
    }

    /// The same when the reset's dialog lists no top (`top_message` 0): every stored message is above it and kept, and
    /// the chat, which the reset's anchors by top never reach, is anchored at its newest stored message too; without one,
    /// 9 became the anchor and 12 took the hole off 10 and 11.
    func testAnAccountResetAnchorsAChatWithoutATopThatKeepsMessages() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own and keeps nothing above a top")
        let user = self.seedUserChat(209)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "m11", location: .Random)
        self.fixture.seedAccount(state: self.state(pts: 1000))
        // Every message it stores is above its listed top (0), kept, and confirmed after the write: all still there.
        self.server.always("messages.getMessages", { _ in .result(StateSyncApi.messages(([Int32](1 ... 8) + [11]).map { self.incomingMessage($0, from: 209, date: self.baseDate + $0) })) })
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(209), topMessage: 0)],
            messages: [],
            users: [StateSyncApi.user(id: 209, firstName: "U209")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(9, from: 209, date: self.baseDate + 9)],
            users: [StateSyncApi.user(id: 209, firstName: "U209")],
            state: StateSyncApi.state(pts: 1001, qts: 5, date: self.baseDate + 120, seq: 10)
        )))
        self.fixture.resetStateManager()
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 9)), "9 was not delivered: \(self.server.requestNames)")

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewMessage(self.incomingMessage(12, from: 209, date: self.baseDate + 12), pts: 1002, ptsCount: 1)], users: [StateSyncApi.user(id: 209, firstName: "U209")], date: self.baseDate + 12, seq: 0))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(user, 12)), "12 was not delivered: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 11)), "11 went as a ghost tail")
        let holes = self.holes(user, .everywhere)
        XCTAssertTrue(holes.contains(11), "11 waits for no fill to confirm it: holes \(holes)")
    }

    /// The reset's answer for a private chat when the account's stored pts is past the reset's (the core path keeps it):
    /// the answer's top 10 may be a message the writer that moved the account past it deleted since, which the reset
    /// cannot tell (the recently-deleted record is per process: the notification extension's is not the app's), and the
    /// newer pts means no difference delivers that deletion. The chat keeps the reset's hole over its top, anchored at its
    /// newest stored message, so its next history fill confirms the top (owner, 2026-11-20: "Hole whole when past"): here
    /// the fill finds 10 gone and removes it. Until the fix the top's store cleared the hole above it and anchored the chat
    /// there, so the deleted top stayed its newest message for good.
    func testAnAccountResetPastTheAnswerLeavesAChatsTopForItsNextFillToConfirm() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own")
        let user = self.seedUserChat(210)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(210), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 210, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 210, firstName: "U210")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 10)), "precondition: the reset stored the answer's top")
        let holes = self.holes(user, .everywhere)
        XCTAssertTrue(holes.contains(10), "the top a writer past the answer may have deleted is out of every hole: \(holes)")
        XCTAssertEqual(self.anchor(user), .id(10))

        self.server.on("messages.getHistory", .result(StateSyncApi.messages((1 ... 8).reversed().map { self.incomingMessage($0, from: 210, date: self.baseDate + $0) })))
        self.server.on("messages.getMessages", .result(StateSyncApi.messages([.messageEmpty(.init(flags: 0, id: 10, peerId: nil))])))
        let _ = self.runHistoryFill(peerInput: .direct(peerId: user, threadId: nil), direction: self.downwardFillDirection(user))
        XCTAssertNil(self.fixture.message(self.messageId(user, 10)), "the chat's fill kept the deleted top: \(self.server.requestNames)")
    }

    /// With the account's stored pts past the reset's, a private chat whose top (10) this process deleted while the answers
    /// were in flight (D2: not stored again) is anchored at that top, not at its newest stored message below it (8): 9,
    /// skipped by the gap and not stored, stays under the reset's hole when 11 is delivered in order, since in-order
    /// delivery clears only above the anchor. Anchored at 8, the delivery cleared the hole over 9 too, leaving it unheld
    /// between stored 8 and 11.
    func testAnAccountResetPastTheAnswerAnchorsNoLowerThanATopDeletedInFlight() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own")
        let user = self.seedUserChat(212)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessages([self.messageId(user, 10)], forEachMedia: nil)
        }
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(212), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 212, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 212, firstName: "U212")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNil(self.fixture.message(self.messageId(user, 10)), "precondition: the top deleted in flight is not stored")
        XCTAssertEqual(self.anchor(user), .id(10), "the chat is not anchored at its top deleted in flight")

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewMessage(self.incomingMessage(11, from: 212, date: self.baseDate + 11), pts: 1001, ptsCount: 1)], users: [StateSyncApi.user(id: 212, firstName: "U212")], date: self.baseDate + 11, seq: 0))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(user, 11)), "11 was not delivered: \(self.server.requestNames)")
        let holes = self.holes(user, .everywhere)
        XCTAssertTrue(holes.contains(9), "9, skipped by the gap and not stored, is out of every hole between stored 8 and 11: \(holes)")
    }

    /// The account reset at `pts`: getDifference answers too long at `pts`, then the dialogs page `dialogs` and the pinned
    /// chats `pinned` (none by default), then an empty difference. The account's stored pts, which the caller seeds,
    /// decides whether it is past the answer.
    private func startScriptedAccountReset(pts: Int32 = 999, dialogs: Api.messages.Dialogs, pinned: Api.messages.PeerDialogs? = nil) {
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: pts)))
        self.server.on(Name.getDialogs, .result(dialogs))
        self.server.on(Name.getPinnedDialogs, .result(pinned ?? StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: pts, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()
    }

    /// The pinned chats' answer can carry a chat's older top (8) than the root page's (10): the page's `topMessageIds` keeps
    /// the pinned answer's, and its stored messages both. With the account past the answer and 10 deleted in flight, the
    /// chat is anchored at the page's highest top, 10, as the ghost tail reads the chat's top, not at 8: 9 then stays under
    /// the reset's hole when 11 is delivered in order. Anchored at 8, the delivery cleared the hole over 9.
    func testAnAccountResetPastTheAnswerAnchorsAtThePagesHighestTop() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own")
        let user = self.seedUserChat(216)
        self.seedHistory(user, 1 ... 7, anchor: .id(7))
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessages([self.messageId(user, 10)], forEachMedia: nil)
        }
        self.startScriptedAccountReset(
            dialogs: StateSyncApi.dialogs(
                dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(216), topMessage: 10)],
                messages: [self.incomingMessage(10, from: 216, date: self.baseDate + 10)],
                users: [StateSyncApi.user(id: 216, firstName: "U216")]
            ),
            pinned: StateSyncApi.peerDialogs(
                dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(216), topMessage: 8, pinned: true)],
                messages: [self.incomingMessage(8, from: 216, date: self.baseDate + 8)],
                users: [StateSyncApi.user(id: 216, firstName: "U216")],
                state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10)
            )
        )
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNil(self.fixture.message(self.messageId(user, 10)), "precondition: the top deleted in flight is not stored")
        XCTAssertEqual(self.anchor(user), .id(10), "the chat is not anchored at the page's highest top")

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewMessage(self.incomingMessage(11, from: 216, date: self.baseDate + 11), pts: 1001, ptsCount: 1)], users: [StateSyncApi.user(id: 216, firstName: "U216")], date: self.baseDate + 11, seq: 0))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(user, 11)), "11 was not delivered: \(self.server.requestNames)")
        let holes = self.holes(user, .everywhere)
        XCTAssertTrue(holes.contains(9), "9 is out of every hole between stored 8 and 11: \(holes)")
    }

    /// A chat whose root-page top (`root`) and pinned-answer top (`pinned`) differ, the higher of the two deleted in flight
    /// (D2), reset with the account not past the answer: the lower top is stored as a dialog's top, which clears the
    /// reset's hole above it, so the chat is anchored at the top this write stored, with nothing at or below it unheld.
    /// Anchored at the higher one, the ids between them were neither stored nor under a hole.
    private func resetAChatWithSplitTops(_ id: Int64, root: Int32, pinned: Int32, file: StaticString = #filePath, line: UInt = #line) {
        let user = self.seedUserChat(id)
        self.seedHistory(user, 1 ... 7, anchor: .id(7))
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessages([self.messageId(user, max(root, pinned))], forEachMedia: nil)
        }
        self.startScriptedAccountReset(
            dialogs: StateSyncApi.dialogs(
                dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(id), topMessage: root)],
                messages: [self.incomingMessage(root, from: id, date: self.baseDate + root)],
                users: [StateSyncApi.user(id: id, firstName: "U\(id)")]
            ),
            pinned: StateSyncApi.peerDialogs(
                dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(id), topMessage: pinned, pinned: true)],
                messages: [self.incomingMessage(pinned, from: id, date: self.baseDate + pinned)],
                users: [StateSyncApi.user(id: id, firstName: "U\(id)")],
                state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10)
            )
        )
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)", file: file, line: line)
        XCTAssertNil(self.fixture.message(self.messageId(user, max(root, pinned))), "precondition: the top deleted in flight is not stored", file: file, line: line)
        XCTAssertEqual(self.anchor(user), .id(min(root, pinned)), "the chat is not anchored at the top the reset stored", file: file, line: line)
        self.assertNothingUnheldAtOrBelowTheAnchor(user, file: file, line: line)
    }

    func testAnAccountResetAnchorsAtTheTopItStoredWhenTheRootPagesHigherTopWasDeletedInFlight() {
        self.resetAChatWithSplitTops(222, root: 10, pinned: 8)
    }

    func testAnAccountResetAnchorsAtTheTopItStoredWhenThePinnedAnswersHigherTopWasDeletedInFlight() {
        self.resetAChatWithSplitTops(225, root: 8, pinned: 10)
    }

    /// With the account past the reset's pts, the answer is older than what another writer stored since, so every listed
    /// chat's read state and counters, not only a chat keeping messages above its top, are checked again: a deletion or
    /// an outgoing read that writer applied after the answer was built is not in it (owner, 2026-11-21).
    func testAnAccountResetPastTheAnswerRechecksEveryListedChat() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own")
        let user = self.seedUserChat(219)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.startScriptedAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(219), topMessage: 8, readInboxMaxId: 8)],
            messages: [self.incomingMessage(8, from: 219, date: self.baseDate + 8)],
            users: [StateSyncApi.user(id: 219, firstName: "U219")]
        ))
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")

        let pending = self.fixture.transaction { $0.getIncomingReadStateSynchronizationOperation(user) } ?? nil
        XCTAssertEqual(pending, .Validate, "the read state of a chat whose answer is older than the store is not checked again")
        let reactions = self.fixture.transaction { $0.getMessageCounterStats(MessageCounterKey(peerId: user, threadId: nil, kind: .reaction)) } ?? nil
        XCTAssertNotEqual(reactions?.confirmed, true, "the counter of a chat whose answer is older than the store is confirmed: \(String(describing: reactions))")
    }

    /// A message kept above a private chat's top with the account past the reset's pts may have been deleted during the
    /// gap: the reset asks the server about it right after its write (`messages.getMessages`), and one the server no
    /// longer has goes as a received deletion, so it does not stay the chat's newest message and chat-list preview until
    /// the chat's next fill.
    func testAnAccountResetPastTheAnswerConfirmsTheMessagesKeptAboveATop() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own and keeps nothing above a top")
        let user = self.seedUserChat(218)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "m11", location: .Random)
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.server.always("messages.getMessages", { _ in .result(StateSyncApi.messages([.messageEmpty(.init(flags: 0, id: 11, peerId: nil))])) })
        self.startScriptedAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(218), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 218, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 218, firstName: "U218")]
        ))
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")

        self.fixture.eventually { self.fixture.message(self.messageId(user, 11)) == nil }
        XCTAssertNil(self.fixture.message(self.messageId(user, 11)), "the kept message the server no longer has stayed: \(self.server.requestNames)")
        self.assertNothingUnheldAtOrBelowTheAnchor(user)
    }

    /// The same with 11 written again while the confirmation is in flight (an edit): the server's "gone" answer is older
    /// than that write, so 11 stays (the versions the reset read), while 12, untouched, goes.
    func testAnAccountResetPastTheAnswerKeepsAKeptMessageWrittenAgainWhileAskedAbout() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own and keeps nothing above a top")
        let user = self.seedUserChat(224)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "m11", location: .Random)
        self.fixture.storeMessage(peerId: user, id: 12, timestamp: self.baseDate + 12, authorId: user, text: "m12", location: .Random)
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.server.on("messages.getMessages", .hold)
        self.startScriptedAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(224), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 224, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 224, firstName: "U224")]
        ))
        self.drainOperationQueue()
        XCTAssertTrue(self.server.waitForRequest("messages.getMessages"), "the kept message was not asked about: \(self.server.requestNames)")
        self.fixture.transaction { transaction -> Void in
            transaction.updateMessage(self.messageId(user, 11), update: { message in
                return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: nil, authorId: message.author?.id, text: "m11 edited", attributes: message.attributes, media: message.media))
            })
        }
        XCTAssertTrue(self.server.release("messages.getMessages", with: .result(StateSyncApi.messages([.messageEmpty(.init(flags: 0, id: 11, peerId: nil)), .messageEmpty(.init(flags: 0, id: 12, peerId: nil))]))))
        self.fixture.eventually { self.fixture.message(self.messageId(user, 12)) == nil }
        XCTAssertNil(self.fixture.message(self.messageId(user, 12)), "precondition: the confirmation applied, deleting 12")
        XCTAssertEqual(self.fixture.message(self.messageId(user, 11))?.text, "m11 edited", "a kept message written again while asked about went on an older answer")
    }

    /// The confirmation of what a reset past the answer keeps belongs to the account: unanswered here (nothing scripted,
    /// so held), it ends with the account's state manager, and the Postbox is released at close. Detached, it held the
    /// Postbox for as long as it retried.
    func testAnAccountResetsConfirmationOfKeptMessagesEndsWithTheAccount() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own and keeps nothing above a top")
        let user = self.seedUserChat(223)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "m11", location: .Random)
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.startScriptedAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(223), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 223, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 223, firstName: "U223")]
        ))
        self.drainOperationQueue()
        XCTAssertTrue(self.server.waitForRequest("messages.getMessages"), "the kept message was not asked about: \(self.server.requestNames)")
    }

    /// The same with the server still holding 11 (a message newer than the answer) and no longer holding 12: once the
    /// confirmation has deleted 12, 11 is still stored, under the reset's hole.
    func testAnAccountResetPastTheAnswerKeepsAConfirmedMessageAboveATop() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own and keeps nothing above a top")
        let user = self.seedUserChat(221)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "m11", location: .Random)
        self.fixture.storeMessage(peerId: user, id: 12, timestamp: self.baseDate + 12, authorId: user, text: "m12", location: .Random)
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.server.always("messages.getMessages", { _ in .result(StateSyncApi.messages([self.incomingMessage(11, from: 221, date: self.baseDate + 11), .messageEmpty(.init(flags: 0, id: 12, peerId: nil))])) })
        self.startScriptedAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(221), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 221, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 221, firstName: "U221")]
        ))
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")

        self.fixture.eventually { self.fixture.message(self.messageId(user, 12)) == nil }
        XCTAssertNil(self.fixture.message(self.messageId(user, 12)), "precondition: the confirmation applied, deleting 12")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 11)), "a kept message the server still has went")
        XCTAssertTrue(self.holes(user, .everywhere).contains(11), "the confirmed message left the reset's hole: \(self.holes(user, .everywhere))")
    }

    /// Coverage (passes at once): `testAnAccountResetPastTheAnswerLeavesAChatsTopForItsNextFillToConfirm`'s write for a
    /// basic group: its top stored under the reset's hole, the group anchored at it.
    func testAnAccountResetPastTheAnswerLeavesABasicGroupsTopForItsNextFillToConfirm() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own")
        let group = self.seedHistoryFillGroup(301)
        self.seedHistory(group, 1 ... 8, anchor: .id(8))
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.startScriptedAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: HistoryFillApi.peerChat(301), topMessage: 10)],
            messages: [HistoryFillApi.groupMessage(id: 10, chatId: 301, fromUserId: 205, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 205, firstName: "U205")]
        ))
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(group, 10)), "precondition: the reset stored the answer's top")
        XCTAssertTrue(self.holes(group, .everywhere).contains(10), "the basic group's top is out of every hole: \(self.holes(group, .everywhere))")
        XCTAssertEqual(self.anchor(group), .id(10))
    }

    /// Coverage (passes at once): the account far past the reset's pts (1000 against 900) keeps the message above the
    /// top as one just past it does, under the reset's hole, the chat anchored at it.
    func testAnAccountResetFarPastTheAnswerKeepsAMessageAboveItsTop() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own and keeps nothing above a top")
        let user = self.seedUserChat(220)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "m11", location: .Random)
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.server.always("messages.getMessages", { _ in .result(StateSyncApi.messages([self.incomingMessage(11, from: 220, date: self.baseDate + 11)])) })
        self.startScriptedAccountReset(pts: 900, dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(220), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 220, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 220, firstName: "U220")]
        ))
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 11)), "11, maybe newer than the answer, went as a ghost tail")
        XCTAssertTrue(self.holes(user, .everywhere).contains(11), "11 waits for no fill to confirm it: \(self.holes(user, .everywhere))")
        XCTAssertEqual(self.anchor(user), .id(11))
    }

    /// A message kept above its chat's top when the account's stored pts is past the reset's (delivered in order by the
    /// writer that moved it past the answer; nothing delivers it again) was counted when it came, and the reset writes the
    /// answer's read state and counters over that count: the chat's read state is checked with the server again and its
    /// counters left unconfirmed (owner, 2026-11-20: "Re-check read state"), so the server's count, which includes it, is
    /// asked again.
    func testAnAccountResetPastTheAnswerRechecksTheReadStateOfAChatKeepingMessages() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own and keeps nothing above a top")
        let user = self.seedUserChat(211)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "m11", location: .Random)
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.server.always("messages.getMessages", { _ in .result(StateSyncApi.messages([self.incomingMessage(11, from: 211, date: self.baseDate + 11)])) })
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(211), topMessage: 10, readInboxMaxId: 10)],
            messages: [self.incomingMessage(10, from: 211, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 211, firstName: "U211")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 11)), "precondition: 11 is kept above the top")

        let pending = self.fixture.transaction { $0.getIncomingReadStateSynchronizationOperation(user) } ?? nil
        XCTAssertEqual(pending, .Validate, "the read state of a chat keeping a counted message above its top is not checked again")
        let reactions = self.fixture.transaction { $0.getMessageCounterStats(MessageCounterKey(peerId: user, threadId: nil, kind: .reaction)) } ?? nil
        XCTAssertNotEqual(reactions?.confirmed, true, "the reset's counter of a chat keeping messages above its top is confirmed: \(String(describing: reactions))")
    }

    // MARK: - A channel's account reset, each way the reset meets it

    /// The reset's dialogs page listing only private chat 205 (its top 9): channel 400 is not in it.
    private func resetDialogsWithoutChannel400() -> Api.messages.Dialogs {
        return StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(205), topMessage: 9)],
            messages: [self.incomingMessage(9, from: 205, date: self.baseDate + 9)],
            users: [StateSyncApi.user(id: 205, firstName: "U205")]
        )
    }

    /// Every id of `peerId` at or below its anchor is stored or under a hole of the main history (R1).
    private func assertNothingUnheldAtOrBelowTheAnchor(_ peerId: PeerId, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .id(anchor)? = self.anchor(peerId), anchor >= 1 else {
            return
        }
        let holes = self.holes(peerId, .everywhere)
        let unheld = (1 ... anchor).filter { self.fixture.message(self.messageId(peerId, $0)) == nil && !holes.contains(Int($0)) }
        XCTAssertEqual(unheld, [], "at or below the anchor \(anchor), neither stored nor under a hole (holes \(holes))", file: file, line: line)
    }

    /// Stores channel 400's post 6, made at pts 11, by a fill of the channel's top (the answer at pts 11): nothing
    /// delivers it in order, so the channel's pts does not move, and the fill raises the anchor to 6.
    private func storePost6ByAFillOfChannel400sTop(_ channel: PeerId, file: StaticString = #filePath, line: UInt = #line) {
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        let ptsBefore = self.fixture.channelState(channel)?.pts
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 11, [])) })
        self.server.on("messages.getHistory", .result(StateSyncApi.channelMessages(pts: 11, [StateSyncApi.channelPost(id: 6, channelId: 400, date: self.baseDate + 6)], chats: [StateSyncApi.broadcastChannel(id: 400)])))
        let _ = self.runHistoryFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel), file: file, line: line)
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)), "precondition: the fill stored post 6: \(self.server.requestNames)", file: file, line: line)
        XCTAssertEqual(self.anchor(channel), .id(6), "precondition: the fill raised the anchor to post 6", file: file, line: line)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, ptsBefore, "precondition: the fill moved no pts", file: file, line: line)
    }

    /// A channel the reset's answer does not list keeps its anchor and every stored post, all under the reset's hole
    /// from 1 (`addHoleInEverySpace` over every chat with a chat-list row).
    func testAnAccountResetHolesAnUnlistedChannelAndKeepsItsAnchor() {
        let channel = self.seedChannelUpTo5()
        _ = self.seedUserChat(205)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsWithoutChannel400())
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertEqual(self.anchor(channel), .id(5))
        let holes = self.holes(channel, .everywhere)
        XCTAssertTrue(holes.contains(integersIn: 1 ... 5), "the unlisted channel is not under the reset's hole: \(holes)")
        for id: Int32 in 1 ... 5 {
            XCTAssertNotNil(self.fixture.message(self.messageId(channel, id)), "post \(id) went")
        }
    }

    /// A channel whose pts the reset moves (10 to the answer's 12, its top 5) has what it stores marked unverified
    /// (`invalidatedPts` 12) and its top as its anchor.
    func testAnAccountResetMarksAMovedChannelsStoredPostsUnverified() {
        let channel = self.seedChannelUpTo5()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 12))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.channelState(channel)?.invalidatedPts, 12)
        XCTAssertEqual(self.anchor(channel), .id(5))
    }

    /// A channel without a stored state (posts 1...3 stored) takes the answer's top 7 as its anchor, stored, with 1...6
    /// under the reset's hole; what it stores is unverified (`invalidatedPts` the answer's 20), as a moved channel's.
    func testAnAccountResetGivesAFreshChannelItsTopAsAnchor() {
        let channel = self.seedChannel(400, pts: nil, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 3, anchor: .none)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 7, pts: 20))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertEqual(self.anchor(channel), .id(7))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 7)), "the fresh channel's top was not stored")
        XCTAssertEqual(self.fixture.channelState(channel)?.invalidatedPts, 20, "the fresh channel's stored posts are not unverified")
        let holes = self.holes(channel, .everywhere)
        XCTAssertTrue(holes.contains(integersIn: 1 ... 6), "the fresh channel's history below its top is not under the reset's hole: \(holes)")
    }

    /// A channel without a stored state that stores nothing holds only what the reset's answer brings: it is not marked
    /// unverified (as no channel of a first launch is), so no validation runs when it is opened.
    func testAnAccountResetLeavesAFreshChannelStoringNothingVerified() {
        let channel = self.seedChannel(400, pts: nil, storedMessageId: nil)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 7, pts: 20))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 20)
        XCTAssertNil(self.fixture.channelState(channel)?.invalidatedPts, "a fresh channel storing nothing was marked unverified")
        XCTAssertEqual(self.anchor(channel), .id(7))
    }

    /// A forum's topics with a stored record (`setMessageHistoryThreads`) are reset and each holed from 1, below a thread's
    /// fill mark too, where `addHoleInEverySpace` holes a thread only from above its mark: forum 502's topic 1, filled to
    /// its mark 4, is holed over 1...4.
    func testAnAccountResetHolesAForumsThreadsFrom1() {
        let forum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(502), accessHash: 1, title: "F502", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(forum, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: forum.id)
        self.seedHistory(forum.id, 1 ... 4, threads: [1: 1, 2: 1, 3: 1, 4: 1], anchor: .none)
        let topic = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: StateSyncFixture.accountPeerId, info: EngineMessageHistoryThread.Info(title: "General", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 4, maxKnownMessageId: 4, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryThreadInfo(peerId: forum.id, threadId: 1, info: StoredMessageHistoryThreadInfo(topic))
        }
        let raised = self.fixture.transaction { transaction -> Bool in
            return transaction.raiseMessageHistoryThreadFillMark(peerId: forum.id, threadId: 1, namespace: Namespaces.Message.Cloud, closed: IndexSet(integersIn: 1 ... 4), to: 4)
        } ?? false
        XCTAssertTrue(raised, "precondition: thread 1's fill mark is 4")
        XCTAssertEqual(self.fillMark(forum.id, 1), 4, "precondition: thread 1's fill mark is 4")
        _ = self.seedUserChat(205)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsWithoutChannel400())
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        let holes = self.threadHoles(forum.id, 1)
        XCTAssertTrue(holes.isSuperset(of: IndexSet(integersIn: 1 ... 4)), "the forum's thread is not holed from 1: \(holes)")
    }

    /// A moved channel (pts 10, the answer's 12) whose answer lists no top (`top_message` 0) is left without an anchor
    /// (`setHistoryAnchorForPtsJump` with no top), its history under the reset's hole. Everything it stores is above a
    /// dialog with no top, which a channel keeps (no ghost tail: a post there may be newer than the answer), unverified
    /// (`invalidatedPts` 12) for its history's validation to remove what was deleted.
    func testAnAccountResetDropsAMovedChannelsAnchorWhenItsDialogListsNoTop() {
        let channel = self.seedChannelUpTo5()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(400), topMessage: 0, pts: 12)],
            messages: [],
            chats: [StateSyncApi.broadcastChannel(id: 400)]
        ))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertEqual(self.anchor(channel), MessageHistoryAnchor.none)
        XCTAssertEqual(self.fixture.channelState(channel)?.invalidatedPts, 12)
        let holes = self.holes(channel, .everywhere)
        XCTAssertTrue(holes.contains(integersIn: 1 ... 5), "the channel's history is not under the reset's hole: \(holes)")
        for id: Int32 in 1 ... 5 {
            XCTAssertNotNil(self.fixture.message(self.messageId(channel, id)), "post \(id), above a dialog with no top, went as a ghost tail")
        }
    }

    /// A moved channel (pts 10, the answer's 12) whose answer's top 7 was deleted while the answer was in flight (D2): 7
    /// is not stored, so nothing is cleared above it, and the pts jump still makes it the anchor; 6...60 stay under the
    /// reset's hole.
    func testAnAccountResetWithItsTopDeletedInFlightStoresNoTop() {
        let channel = self.seedChannelUpTo5()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessages([self.messageId(channel, 7)], forEachMedia: nil)
        }
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 7, pts: 12))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNil(self.fixture.message(self.messageId(channel, 7)), "the top deleted in flight was stored")
        XCTAssertEqual(self.anchor(channel), .id(7))
        let holes = self.holes(channel, .everywhere)
        XCTAssertTrue(holes.contains(integersIn: 6 ... 60), "the holes above the unstored top went: \(holes)")
    }

    /// Decision 1's probe at the answer: channel 400 at pts 10 (posts 1...5, anchor 5); post 6, made at pts 11, stored by
    /// a fill of the channel's top (anchor 6); then the account reset's answer, built before post 6 (top 5, pts 10). The
    /// channel's pts is the answer's, so it has seen every deletion up to the answer: post 6 is no ghost, still on the
    /// server, and stays stored, with nothing at or below the anchor neither stored nor under a hole.
    func testAnAccountResetAtTheAnswerKeepsAPostAFillStoredAfterIt() {
        let channel = self.seedChannelUpTo5()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.storePost6ByAFillOfChannel400sTop(channel)
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 10))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)), "post 6, newer than the answer and still on the server, went as a ghost tail")
        self.assertNothingUnheldAtOrBelowTheAnchor(channel)
    }

    /// The same with the channel at pts 8, below the answer's 10: the reset moves its pts.
    func testAnAccountResetOfAMovedChannelKeepsAPostAFillStoredAfterIt() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 8, invalidatedPts: nil, synchronizedUntilMessageId: 5))
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.storePost6ByAFillOfChannel400sTop(channel)
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 10))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)), "post 6, newer than the answer and still on the server, went as a ghost tail")
        self.assertNothingUnheldAtOrBelowTheAnchor(channel)
    }

    /// A channel keeping a post above its top (post 6, newer than the answer: top 5, pts 10) has its read state checked
    /// with the server again and its counters left unconfirmed, as a private chat keeping messages above its top does: the
    /// answer's read state and counts leave out such a post, which counted when it came if it was delivered (owner,
    /// 2026-11-20: "Keep channels").
    func testAnAccountResetRechecksTheReadStateOfAChannelKeepingAPostAboveItsTop() {
        let channel = self.seedChannelUpTo5()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.storePost6ByAFillOfChannel400sTop(channel)
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 10))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)), "precondition: post 6 is kept above the top")
        let pending = self.fixture.transaction { $0.getIncomingReadStateSynchronizationOperation(channel) } ?? nil
        XCTAssertEqual(pending, .Validate, "the read state of a channel keeping a post above its top is not checked again")
        let reactions = self.fixture.transaction { $0.getMessageCounterStats(MessageCounterKey(peerId: channel, threadId: nil, kind: .reaction)) } ?? nil
        XCTAssertNotEqual(reactions?.confirmed, true, "the reset's counter of a channel keeping a post above its top is confirmed: \(String(describing: reactions))")
    }

    /// The same channel with a local read the server has not got yet (read up to post 6 here; the answer reads up to 4 with
    /// one unread): the reset keeps the local mark with its push queued (R-3), and the read-state re-check keeps that push,
    /// with `thenSync`, instead of replacing it with a validation, which left a local mark ahead of the server's without
    /// its push until a validation found the server behind (the read-state core's `rs_owed_always`).
    func testAnAccountResetsReadStateRecheckKeepsAQueuedPush() {
        let channel = self.seedChannelUpTo5()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.storePost6ByAFillOfChannel400sTop(channel)
        self.fixture.seedReadState(peerId: channel, maxIncomingReadId: 6, maxOutgoingReadId: 0, maxKnownId: 6, count: 0)
        self.startAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(400), topMessage: 5, readInboxMaxId: 4, unreadCount: 1, pts: 10)],
            messages: [StateSyncApi.channelPost(id: 5, channelId: 400, date: self.baseDate + 5)],
            chats: [StateSyncApi.broadcastChannel(id: 400)]
        ))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)), "precondition: post 6 is kept above the top")
        let pending = self.fixture.transaction { $0.getIncomingReadStateSynchronizationOperation(channel) } ?? nil
        guard case let .Push(_, thenSync)? = pending else {
            XCTFail("the local read the server has not got yet lost its push: \(String(describing: pending))")
            return
        }
        XCTAssertTrue(thenSync, "the pushed read is not validated after it")
    }

    /// A channel whose stored pts (12) is past its answer's (10): another writer applied the channel's updates after the
    /// answer was built, so its read state and counters, older than the store, are checked again and left unconfirmed,
    /// though it keeps no post above its top (owner, 2026-11-21).
    func testAnAccountResetRechecksAChannelPastItsAnswer() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 12, invalidatedPts: nil, synchronizedUntilMessageId: 5))
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 10))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 12, "precondition: the channel stays past its answer")
        let pending = self.fixture.transaction { $0.getIncomingReadStateSynchronizationOperation(channel) } ?? nil
        XCTAssertEqual(pending, .Validate, "the read state of a channel past its answer is not checked again")
        let reactions = self.fixture.transaction { $0.getMessageCounterStats(MessageCounterKey(peerId: channel, threadId: nil, kind: .reaction)) } ?? nil
        XCTAssertNotEqual(reactions?.confirmed, true, "the counter of a channel past its answer is confirmed: \(String(describing: reactions))")
    }

    /// A listed chat without a chat-list row (it never stored a message; neither storing its peer nor touching its hole
    /// index gives it one) whose hole index is initialized and empty (an earlier fill found nothing), its top (10)
    /// deleted in flight by global id (as a received deletion of a message never stored here does it, recording the id
    /// without a row): the reset holes every listed chat, so anchored at that top it has 1...9 under the reset's hole. The
    /// reset holed only chats with a row: 1...9 were unheld below the anchor, and a message delivered in order above it
    /// would show with nothing loading below it.
    func testAnAccountResetHolesAListedChatWithoutAChatListRow() {
        let user = StateSyncFixture.userPeerId(217)
        self.fixture.seedPeers([StateSyncFixture.makeUser(id: user, accessHash: 1, firstName: "U217")])
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: user, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.deleteMessagesWithGlobalIds([10], forEachMedia: nil)
        }
        let rowsBefore = self.fixture.transaction { $0.chatListGetAllPeerIds() } ?? []
        XCTAssertFalse(rowsBefore.contains(user), "precondition: the chat has no chat-list row")
        XCTAssertTrue(self.holes(user, .everywhere).isEmpty, "precondition: the chat's hole index is empty")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(217), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 217, date: self.baseDate + 10)],
            users: [StateSyncApi.user(id: 217, firstName: "U217")]
        ))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNil(self.fixture.message(self.messageId(user, 10)), "precondition: the top deleted in flight is not stored")
        XCTAssertEqual(self.anchor(user), .id(10))
        self.assertNothingUnheldAtOrBelowTheAnchor(user)
    }

    /// Forum 503 storing 1...12 in topic 1, whose stored record says 3 unread, known up to 12, at stored pts `storedPts`,
    /// listed by the reset's answer at pts 10 with topic 1 as 1 unread up to 10. Returns topic 1's record after the reset.
    private func resetForum503WithAStoredTopic(storedPts: Int32, file: StaticString = #filePath, line: UInt = #line) -> MessageHistoryThreadData? {
        let forum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(503), accessHash: 1, title: "F503", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(forum, state: ChannelState(pts: storedPts, invalidatedPts: nil, synchronizedUntilMessageId: 12))
        self.fixture.seedChat(peerId: forum.id)
        self.seedHistory(forum.id, 1 ... 12, anchor: .id(12))
        let topic = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: StateSyncFixture.accountPeerId, info: EngineMessageHistoryThread.Info(title: "General", icon: nil, iconColor: 0), incomingUnreadCount: 3, isMarkedUnread: false, maxIncomingReadId: 9, maxKnownMessageId: 12, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryThreadInfo(peerId: forum.id, threadId: 1, info: StoredMessageHistoryThreadInfo(topic))
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(503), topMessage: 10, pts: 10)],
            messages: [StateSyncApi.channelPost(id: 10, channelId: 503, date: self.baseDate + 10, fromUserId: 600)],
            chats: [TruthApi.forum(503)],
            users: [StateSyncApi.user(id: 600, firstName: "U600")],
            topics: [StateSyncApi.forumTopic(id: 1, peer: StateSyncApi.peerChannel(503), title: "General", topMessage: 10, readInboxMaxId: 9, unreadCount: 1)]
        ))
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)", file: file, line: line)
        XCTAssertTrue(self.threadHoles(forum.id, 1).isSuperset(of: IndexSet(integersIn: 1 ... 9)), "the reset did not hole the forum's topic: \(self.threadHoles(forum.id, 1))", file: file, line: line)
        return self.fixture.transaction { transaction -> MessageHistoryThreadData? in
            return transaction.getMessageHistoryThreadInfo(peerId: forum.id, threadId: 1)?.data.get(MessageHistoryThreadData.self)
        } ?? nil
    }

    /// A forum channel past its answer (stored pts 12 over the answer's 10): what the store holds of a topic is newer than
    /// the answer, so the reset keeps the record (3 unread, known up to 12; owner, 2026-11-23: "Keep when at or past"). The
    /// reset cleared every stored record of a forum and wrote back only the topics it fetched: topic 1 had none after it.
    func testAnAccountResetKeepsTheTopicsOfAForumPastItsAnswer() {
        let data = self.resetForum503WithAStoredTopic(storedPts: 12)
        XCTAssertEqual(data?.incomingUnreadCount, 3, "the topic's stored record went")
        XCTAssertEqual(data?.maxKnownMessageId, 12, "the topic's stored record went")
    }

    /// The same for a forum at its answer (stored pts 10, the answer's): it has seen every update the answer counts.
    func testAnAccountResetKeepsTheTopicsOfAForumAtItsAnswer() {
        let data = self.resetForum503WithAStoredTopic(storedPts: 10)
        XCTAssertEqual(data?.incomingUnreadCount, 3, "the topic's stored record went")
        XCTAssertEqual(data?.maxKnownMessageId, 12, "the topic's stored record went")
    }

    /// Coverage (passes at once): a forum the reset moves (stored pts 8, the answer's 10) skipped updates, so its stored
    /// records go, taken again with its topic list.
    func testAnAccountResetClearsTheTopicsOfAForumItMoves() {
        let data = self.resetForum503WithAStoredTopic(storedPts: 8)
        XCTAssertNil(data, "the moved forum kept a record older than its answer")
    }

    /// A kept topic is refreshed in the background (owner, 2026-11-23: "Keep + refresh"): a topic read elsewhere during the
    /// gap arrives as an update without a pts, on the account's stream the gap skipped, so the forum's pts at its answer
    /// does not vouch for the record's read. The refetch (`getForumTopicsByID`, retried until answered) brings the server's
    /// read (up to 12, nothing unread), a local read ahead of it still kept. Without it the record showed 3 unread until
    /// the forum's topic list was loaded again.
    func testAnAccountResetRefreshesTheTopicsOfAForumItKeeps() {
        // Answered before the reset: on the core path the reference follow-ups' machine asks as soon as the write queues it.
        self.server.always("messages.getForumTopicsByID", { _ in .result(Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: 1, topics: [StateSyncApi.forumTopic(id: 1, peer: StateSyncApi.peerChannel(503), title: "General", topMessage: 12, readInboxMaxId: 12, unreadCount: 0)], messages: [StateSyncApi.channelPost(id: 12, channelId: 503, date: self.baseDate + 12, fromUserId: 600)], chats: [], users: [], pts: 10))) })
        let data = self.resetForum503WithAStoredTopic(storedPts: 10)
        if !StateSyncFixture.useLeanSyncCore {
            XCTAssertEqual(data?.incomingUnreadCount, 3, "precondition: the record is kept")
        }
        // The old path's retry runs beside the account (`managedServiceViews`, not started here); on the core path the
        // reference follow-ups' machine fetches the pending topics, and the test leaves it alone.
        let retries = StateSyncFixture.useLeanSyncCore ? nil : managedForumThreadInfoRetries(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network).start()
        defer {
            retries?.dispose()
        }
        let forum = StateSyncFixture.channelPeerId(503)
        let refreshed = { () -> MessageHistoryThreadData? in
            return self.fixture.transaction { transaction -> MessageHistoryThreadData? in
                return transaction.getMessageHistoryThreadInfo(peerId: forum, threadId: 1)?.data.get(MessageHistoryThreadData.self)
            } ?? nil
        }
        let pending = { () -> [PendingForumThreadInfos.Item] in
            return self.fixture.transaction { transaction -> [PendingForumThreadInfos.Item] in
                return transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?.get(PendingForumThreadInfos.self)?.items ?? []
            } ?? []
        }
        self.fixture.eventually { refreshed()?.incomingUnreadCount == 0 && pending().isEmpty }
        XCTAssertEqual(refreshed()?.incomingUnreadCount, 0, "the kept topic read elsewhere still shows unread: \(self.server.requestNames)")
        XCTAssertEqual(refreshed()?.maxIncomingReadId, 12)
        XCTAssertEqual(pending(), [], "the refresh stays pending")
    }

    /// The counter keys of a chat whose answer is older than the store are forgotten, one hole over everything it stores:
    /// message 11, a mention kept above the answer's top 10 with the account past the answer, is unknown to the key, not a
    /// known non-member, so the key's re-ask counts it and a later read of it moves the key (owner, 2026-11-23). The key's
    /// hole ended at the answer's top: once the re-ask confirmed it, reading 11 left the count high while confirmed.
    func testAnAccountResetForgetsTheCounterKeysOfAChatKeepingAMessageAboveItsTop() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the old path's reset moves the account's pts to its own and keeps nothing above a top")
        let user = self.seedUserChat(226)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.transaction { transaction -> Void in
            if let message = StoreMessage(apiMessage: StateSyncApi.privateMessage(id: 11, peerUserId: 226, fromUserId: 226, date: self.baseDate + 11, mentioned: true), accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: false) {
                let _ = transaction.addMessages([message], location: .Random)
            }
        }
        self.fixture.seedAccount(state: self.state(pts: 1000))
        self.server.always("messages.getMessages", { _ in .result(StateSyncApi.messages([StateSyncApi.privateMessage(id: 11, peerUserId: 226, fromUserId: 226, date: self.baseDate + 11, mentioned: true)])) })
        self.startScriptedAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(226), topMessage: 10, unreadMentionsCount: 1)],
            messages: [StateSyncApi.privateMessage(id: 10, peerUserId: 226, fromUserId: 226, date: self.baseDate + 10, mentioned: true)],
            users: [StateSyncApi.user(id: 226, firstName: "U226")]
        ))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 11)), "precondition: 11 is kept above the top")
        let key = MessageCounterKey(peerId: user, threadId: nil, kind: .mention)
        let holes = self.fixture.transaction { $0.getMessageCounterHoles(key) } ?? []
        XCTAssertTrue(holes.contains(where: { $0.contains(11) }), "the kept mention is a known non-member of the reset's key: holes \(holes)")
        let stats = self.fixture.transaction { $0.getMessageCounterStats(key) } ?? nil
        XCTAssertEqual(stats?.confirmed, false)
    }

    /// The same for a channel keeping a post above its top (post 6 over the answer's top 5), on both paths; the answer
    /// counts no reaction, and a confirmed count of 0 keeps no hole, so the key, written as the answer has it, knew post 6
    /// as a non-member.
    func testAnAccountResetForgetsTheCounterKeysOfAChannelKeepingAPostAboveItsTop() {
        let channel = self.seedChannelUpTo5()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.storePost6ByAFillOfChannel400sTop(channel)
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 10))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)), "precondition: post 6 is kept above the top")
        let key = MessageCounterKey(peerId: channel, threadId: nil, kind: .reaction)
        let holes = self.fixture.transaction { $0.getMessageCounterHoles(key) } ?? []
        XCTAssertTrue(holes.contains(where: { $0.contains(6) }), "the kept post is a known non-member of the reset's key: holes \(holes)")
        let stats = self.fixture.transaction { $0.getMessageCounterStats(key) } ?? nil
        XCTAssertEqual(stats?.confirmed, false)
    }

    /// Coverage (passes at once): the reset → kept ghost → validation, end to end. Channel 400 at pts 8 stores post 6 (made
    /// at pts 11) by a fill; post 6 is deleted at pts 12, unheard here, and the reset's answer (top 5, pts 12) moves the
    /// channel to 12 and marks what it stores unverified, keeping post 6 above the top. Once a fill closes the reset's hole
    /// and a view validates the history, post 6 goes. (`testHistoryValidationRemovesAMovedChannelsGhostAboveItsTop` seeds
    /// the reset's state by hand.)
    func testAnAccountResetsKeptGhostInAMovedChannelGoesOnValidation() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 8, invalidatedPts: nil, synchronizedUntilMessageId: 5))
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.storePost6ByAFillOfChannel400sTop(channel)
        // The server after post 6's deletion at pts 12: the channel's difference from 12 is empty, and post 6 is gone.
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 12)) })
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 12, [])) })
        self.startAccountReset(dialogs: self.resetDialogsOfChannel400(top: 5, pts: 12))
        self.drainOperationQueue()
        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)), "precondition: the reset keeps post 6 above the moved channel's top")
        XCTAssertEqual(self.fixture.channelState(channel)?.invalidatedPts, 12, "precondition: the moved channel's stored posts are unverified")

        self.server.always("messages.getHistory", { _ in .result(StateSyncApi.channelMessages(pts: 12, (1 ... 5).reversed().map { StateSyncApi.channelPost(id: $0, channelId: 400, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 400)])) })
        let _ = self.runHistoryFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)), "precondition: the fill, which does not confirm a channel's posts, left post 6 for the validation")
        self.validateHistoryView(channel, until: { self.fixture.message(self.messageId(channel, 6)) == nil })
        self.fixture.transaction { _ in }

        XCTAssertNil(self.fixture.message(self.messageId(channel, 6)), "the validation kept the ghost post 6 the reset kept: \(self.server.requestNames)")
    }

    /// Coverage (passes at once): a listed forum's topic tops are stored in the reset's transaction too (`.Random`, under
    /// the reset's hole). Forum 500 (1...9 stored, anchor 9) is listed with its top 50; the topic resolution carries topic
    /// 1 with top 12. Both are stored, topic 1's info is stored, and 10...49 stay under the reset's hole.
    func testAnAccountResetStoresAListedForumsTopicTops() {
        let forum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(500), accessHash: 1, title: "F500", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(forum, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: 9))
        self.fixture.seedChat(peerId: forum.id)
        self.seedHistory(forum.id, 1 ... 9, anchor: .id(9))
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.server.on("messages.getForumTopicsByID", .result(Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: 1, topics: [StateSyncApi.forumTopic(id: 1, peer: StateSyncApi.peerUser(600), title: "General", topMessage: 12)], messages: [StateSyncApi.channelPost(id: 12, channelId: 500, date: self.baseDate + 12, fromUserId: 600)], chats: [], users: [], pts: 10))))
        self.startAccountReset(dialogs: StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(500), topMessage: 50, pts: 10)],
            messages: [StateSyncApi.channelPost(id: 50, channelId: 500, date: self.baseDate + 50, fromUserId: 600)],
            chats: [TruthApi.forum(500)],
            users: [StateSyncApi.user(id: 600, firstName: "U600")]
        ))
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "the reset did not run: \(self.server.requestNames)")
        XCTAssertTrue(self.server.requestNames.contains("messages.getForumTopicsByID"), "the reset resolved no topic: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(forum.id, 12)), "the topic top was not stored")
        XCTAssertEqual(self.fixture.message(self.messageId(forum.id, 12))?.threadId, 1, "the topic top is not in its topic")
        XCTAssertNotNil(self.fixture.message(self.messageId(forum.id, 50)), "the dialog's top was not stored")
        let info = self.fixture.transaction { $0.getMessageHistoryThreadInfo(peerId: forum.id, threadId: 1) } ?? nil
        XCTAssertNotNil(info, "topic 1's info was not stored")
        let holes = self.holes(forum.id, .everywhere)
        XCTAssertTrue(holes.contains(integersIn: 10 ... 49), "the topic top cleared the reset's hole: \(holes.intersection(IndexSet(integersIn: 1 ... 60)))")
    }

    /// Opens a view of `peerId`'s main history with its validation (`HistoryViewStateValidationContexts`) and keeps it until
    /// `until` holds or 5 s pass.
    private func validateHistoryView(_ peerId: PeerId, until: () -> Bool) {
        let queue = Queue(name: "HiddenGapTests.validation")
        let contexts = HistoryViewStateValidationContexts(queue: queue, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId)
        let location = ChatLocationInput.peer(peerId: peerId, threadId: nil)
        let disposable = self.fixture.postbox.aroundMessageHistoryViewForLocation(location, anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 50, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: [], additionalData: [.peerChatState(peerId)]).start(next: { view, _, _ in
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

    /// What a moved channel would hold had the reset kept its post 6 above the top 5 (option (a′)): posts 1...6 stored,
    /// all under the reset's hole (nothing cleared above a top with a post above it), the anchor 5, `invalidatedPts` 12.
    /// Post 6 was deleted on the server. A channel's fill does not reconcile what it closes (`historyFillReconciles`): the
    /// top fill, answered 5...1, closes the hole over 6. The view then shows 6 and validates it below `invalidatedPts`:
    /// the validation's answer leaves 6 out and `channels.getMessages` confirms it gone, so it is deleted.
    func testHistoryValidationRemovesAMovedChannelsGhostAboveItsTop() {
        let channel = self.seedChannelUpTo5()
        self.fixture.storeMessage(peerId: channel, id: 6, timestamp: self.baseDate + 6, authorId: nil, text: "p6", location: .Random)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 12, invalidatedPts: 12, synchronizedUntilMessageId: 5))
            transaction.addHoleInEverySpace(peerId: channel, namespace: Namespaces.Message.Cloud, range: 1 ... (Int32.max - 1))
            setHistoryAnchor(transaction: transaction, peerId: channel, anchor: .id(5))
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 12, [])) })
        self.server.always("messages.getHistory", { _ in .result(StateSyncApi.channelMessages(pts: 12, (1 ... 5).reversed().map { StateSyncApi.channelPost(id: $0, channelId: 400, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 400)])) })
        let _ = self.runHistoryFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel))
        XCTAssertTrue(self.server.requestNames.contains("messages.getHistory"), "no fill was sent: \(self.server.requestNames)")
        XCTAssertFalse(self.holes(channel, .everywhere).contains(6), "precondition: the top fill closed the hole over 6: \(self.holes(channel, .everywhere))")

        self.validateHistoryView(channel, until: { self.fixture.message(self.messageId(channel, 6)) == nil })
        self.fixture.transaction { _ in }

        XCTAssertNil(self.fixture.message(self.messageId(channel, 6)), "the validation kept the ghost post 6 above the top: \(self.server.requestNames)")
    }

    // MARK: - History fills store as fills of their space

    /// A fill of comment thread 3 (megagroup 430, anchor 5) stores 20...25: the thread's page proves nothing about the
    /// main history, so it is holed below each of them down to the anchor (6...19 at least). In its own space it proves
    /// only what it closes: the thread, storing nothing above the anchor and holed only from 20, is holed 6...19 too
    /// (Postbox's `.Fill` below its page; no hidden gap below a comment link's page). On the core path the fill is the
    /// history machine's (the thread opener's), which writes through the same store.
    func testAThreadFillHolesTheMainHistoryBelowItsMessages() {
        let group = self.seedMegagroupUpTo5(430)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: group, threadId: 3, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 20 ... (Int32.max - 1))
        }
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 10, [])) })
        self.server.always("messages.getReplies", { _ in .result(StateSyncApi.channelMessages(pts: 10, (20 ... 25).map { StateSyncApi.channelPost(id: $0, channelId: 430, date: self.baseDate + $0, replyToMessageId: 3) }, chats: [TruthApi.megagroup(430)])) })
        let entry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: group, namespace: Namespaces.Message.Cloud, threadId: 3)), direction: .range(start: self.messageId(group, Int32.max - 1), end: self.messageId(group, 20)), space: .everywhere, count: 40, userId: nil)

        let result: FetchMessageHistoryHoleResult??
        if StateSyncFixture.useLeanSyncCore {
            result = self.fixture.wait(self.stateManager.fillOpenerHole(entry, occupied: true), timeout: 10.0)
        } else {
            result = self.fixture.wait(fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: group, threadId: 3), namespace: Namespaces.Message.Cloud, direction: entry.direction, space: .everywhere, count: 40), timeout: 10.0)
        }

        XCTAssertNotNil(result ?? nil, "the fill ended without a result")
        XCTAssertNotNil(self.fixture.message(self.messageId(group, 20)), "the thread's page was not stored")
        XCTAssertTrue(self.holes(group, .everywhere).isSuperset(of: IndexSet(integersIn: 6 ... 19)), "the main history is not holed below the thread's page: \(self.holes(group, .everywhere))")
        XCTAssertEqual(self.threadHoles(group, 3).intersection(IndexSet(integersIn: 1 ... 25)), IndexSet(integersIn: 6 ... 19), "the thread's page stands above 6...19, which it says nothing of, with no hole below it in the thread")
        XCTAssertEqual(self.anchor(group), .id(5))
    }

    /// A fill of channel 431's main history (anchor 5, 6...max a hole) that reaches the top stores 30...40: it adds no hole
    /// over its own page, the hole below its page stays (the page proves nothing there), and the anchor is raised to 40.
    func testAMainFillAddsNoHoleInItsOwnSpace() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(431, pts: 10, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 5, anchor: .id(5))
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 10, [])) })
        self.server.always("messages.getHistory", { _ in .result(StateSyncApi.channelMessages(pts: 10, (30 ... 40).reversed().map { StateSyncApi.channelPost(id: $0, channelId: 431, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 431)])) })

        let result = self.runHistoryFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel))

        XCTAssertNotNil(result, "the fill ended without a result")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 40)), "the page was not stored")
        XCTAssertEqual(self.holes(channel, .everywhere).intersection(IndexSet(integersIn: 30 ... 40)), IndexSet(), "the fill holed its own page")
        XCTAssertTrue(self.holes(channel, .everywhere).isSuperset(of: IndexSet(integersIn: 6 ... 29)), "the fill closed what its page does not prove: \(self.holes(channel, .everywhere))")
        XCTAssertEqual(self.anchor(channel), .id(40))
    }

    // MARK: - A fill to the top and a newer message stored while it was in flight

    /// Channel 432: posts 1...5 stored, anchor 5, 6... a hole. A fill from the top is in flight when post 50 is stored out
    /// of order (a chat-list page's or a counter confirmation's top), holed below down to the anchor. The fill's answer,
    /// taken before 50 existed, is 30...40: the fill closes its page, but not 41...49, of which it says nothing now that 50
    /// stands above them, so 40 and 50 never stand side by side over them.
    func testATopFillKeepsTheHoleBelowANewerMessageStoredMeanwhile() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(432, pts: 10, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 5, anchor: .id(5))
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 10, [])) })
        self.server.on("messages.getHistory", .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel)))
        XCTAssertTrue(self.server.waitForRequest("messages.getHistory"), "no fill was sent: \(self.server.requestNames)")

        self.fixture.storeMessage(peerId: channel, id: 50, timestamp: self.baseDate + 50, authorId: nil, text: "p50", location: .Random)
        XCTAssertTrue(self.server.release("messages.getHistory", with: .result(StateSyncApi.channelMessages(pts: 10, (30 ... 40).reversed().map { StateSyncApi.channelPost(id: $0, channelId: 432, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 432)]))))
        results.wait { !$0.isEmpty }

        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 40)), "the page was not stored")
        XCTAssertEqual(self.holes(channel, .everywhere).intersection(IndexSet(integersIn: 30 ... 40)), IndexSet(), "the fill did not close its page")
        XCTAssertTrue(self.holes(channel, .everywhere).isSuperset(of: IndexSet(integersIn: 41 ... 49)), "the fill closed what lies below 50, stored while it was in flight: \(self.holes(channel, .everywhere))")
    }

    /// The same fill answered empty (taken before 50 existed: nothing in 6... then): it closes what it asked, but not
    /// 6...49, of which it says nothing now that 50 stands above them, so 5 and 50 never stand side by side over them.
    func testATopFillAnsweredEmptyKeepsTheHoleBelowANewerMessageStoredMeanwhile() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(433, pts: 10, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 5, anchor: .id(5))
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 10, [])) })
        self.server.on("messages.getHistory", .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel)))
        XCTAssertTrue(self.server.waitForRequest("messages.getHistory"), "no fill was sent: \(self.server.requestNames)")

        self.fixture.storeMessage(peerId: channel, id: 50, timestamp: self.baseDate + 50, authorId: nil, text: "p50", location: .Random)
        XCTAssertTrue(self.server.release("messages.getHistory", with: .result(StateSyncApi.channelMessages(pts: 10, [], chats: [StateSyncApi.broadcastChannel(id: 433)]))))
        results.wait { !$0.isEmpty }

        XCTAssertTrue(self.holes(channel, .everywhere).isSuperset(of: IndexSet(integersIn: 6 ... 49)), "the empty fill closed what lies below 50, stored while it was in flight: \(self.holes(channel, .everywhere))")
    }

    /// Two fills of channel 434's top in flight at once, the one answered first committing last (the old path: the chat
    /// preloader and the view's hole manager each call `fetchMessageHistoryHole`, and nothing serializes the two; the
    /// core path's machine runs one fill per key). Posts 1...5 stored, anchor 5, 6... a hole. The first fill's answer is
    /// taken before post 41 exists (30...40). Post 41 is made then, its update not delivered yet, and 42 and 43 after it.
    /// The second fill, asked later, answers 43 and 42: it stores them, closes 42... and raises the anchor to 43 (it
    /// reached the top), 41 still under the hole below 42. The first fill then closes 1... over 41, of which its answer
    /// says nothing: 41 must stay under a hole, never missing between 40 and 42.
    func testAFillAnsweredBeforeAnotherFillsPageKeepsTheHoleBelowIt() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(434, pts: 10, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 5, anchor: .id(5))
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 10, [])) })
        self.server.on("messages.getHistory", .hold)
        let first = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel)))
        XCTAssertTrue(self.server.waitForRequest("messages.getHistory"), "no fill was sent: \(self.server.requestNames)")

        self.server.on("messages.getHistory", .result(StateSyncApi.channelMessages(pts: 10, [43, 42].map { StateSyncApi.channelPost(id: $0, channelId: 434, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 434)])))
        let _ = self.fixture.wait(fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: channel, threadId: nil), namespace: Namespaces.Message.Cloud, direction: self.downwardFillDirection(channel), space: .everywhere, count: 2))
        XCTAssertEqual(self.anchor(channel), .id(43), "precondition: the second fill reached the top")
        XCTAssertTrue(self.holes(channel, .everywhere).contains(41), "precondition: 41 under the hole below the second fill's page: \(self.holes(channel, .everywhere))")

        XCTAssertTrue(self.server.release("messages.getHistory", with: .result(StateSyncApi.channelMessages(pts: 10, (30 ... 40).reversed().map { StateSyncApi.channelPost(id: $0, channelId: 434, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 434)]))))
        first.wait { !$0.isEmpty }

        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 40)), "the first fill's page was not stored")
        XCTAssertNil(self.fixture.message(self.messageId(channel, 41)))
        XCTAssertTrue(self.holes(channel, .everywhere).contains(41), "41, made after the first fill's answer, is under no hole between the stored 40 and 42: \(self.holes(channel, .everywhere))")
    }

    /// The same two fills of channel 436's top, the second's page (42, 43) deleted before the first commits: nothing is
    /// stored above 41 then, but the anchor stands at 43, raised by the second fill since the first went out. The first
    /// fill's close keeps 41's hole all the same, so a message stored out of order later (44, holed below by its store
    /// only from above the anchor) never stands beside 40 over it.
    func testAFillAnsweredBeforeAnotherFillsRaiseKeepsTheHoleBelowTheAnchor() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(436, pts: 10, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 5, anchor: .id(5))
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 10, [])) })
        self.server.on("messages.getHistory", .hold)
        let first = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel)))
        XCTAssertTrue(self.server.waitForRequest("messages.getHistory"), "no fill was sent: \(self.server.requestNames)")

        self.server.on("messages.getHistory", .result(StateSyncApi.channelMessages(pts: 10, [43, 42].map { StateSyncApi.channelPost(id: $0, channelId: 436, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 436)])))
        let _ = self.fixture.wait(fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: channel, threadId: nil), namespace: Namespaces.Message.Cloud, direction: self.downwardFillDirection(channel), space: .everywhere, count: 2))
        XCTAssertEqual(self.anchor(channel), .id(43), "precondition: the second fill reached the top")
        let deleted = [self.messageId(channel, 42), self.messageId(channel, 43)]
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessages(deleted, forEachMedia: nil)
        }

        XCTAssertTrue(self.server.release("messages.getHistory", with: .result(StateSyncApi.channelMessages(pts: 10, (30 ... 40).reversed().map { StateSyncApi.channelPost(id: $0, channelId: 436, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 436)]))))
        first.wait { !$0.isEmpty }
        self.fixture.storeMessage(peerId: channel, id: 44, timestamp: self.baseDate + 44, authorId: nil, text: "p44", location: .Random)

        XCTAssertNil(self.fixture.message(self.messageId(channel, 41)))
        XCTAssertTrue(self.holes(channel, .everywhere).contains(41), "41, made after the first fill's answer, is under no hole between the stored 40 and 44: \(self.holes(channel, .everywhere))")
    }

    /// The same two fills of channel 437's top committing in the other order: the first (answered before post 41 exists:
    /// 30...40) commits first, with nothing stored above 41 yet, and closes over it; the second (answered after: 43 and
    /// 42, both deleted before it commits) stores nothing and raises the anchor to its answer's newest, 43. A message
    /// stored out of order later (44, holed below by its store only from above the anchor) must not stand beside 40 over
    /// 41, which neither fill stored.
    func testAFillsRaiseOverItsDeletedPageLeavesNoIdBelowTheAnchorUnheld() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(437, pts: 10, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 5, anchor: .id(5))
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 10, [])) })
        self.server.on("messages.getHistory", .hold)
        let first = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel)))
        XCTAssertTrue(self.server.waitForRequest("messages.getHistory"), "no first fill was sent: \(self.server.requestNames)")
        let second = self.fixture.observe(fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: channel, threadId: nil), namespace: Namespaces.Message.Cloud, direction: self.downwardFillDirection(channel), space: .everywhere, count: 2))
        XCTAssertTrue(self.server.waitForRequest("messages.getHistory", count: 2), "no second fill was sent: \(self.server.requestNames)")

        XCTAssertTrue(self.server.release("messages.getHistory", with: .result(StateSyncApi.channelMessages(pts: 10, (30 ... 40).reversed().map { StateSyncApi.channelPost(id: $0, channelId: 437, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 437)]))))
        first.wait { !$0.isEmpty }
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 40)), "precondition: the first fill's page was stored")
        let deleted = [self.messageId(channel, 42), self.messageId(channel, 43)]
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessages(deleted, forEachMedia: nil)
        }
        XCTAssertTrue(self.server.release("messages.getHistory", with: .result(StateSyncApi.channelMessages(pts: 10, [43, 42].map { StateSyncApi.channelPost(id: $0, channelId: 437, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 437)]))))
        second.wait { !$0.isEmpty }
        self.fixture.storeMessage(peerId: channel, id: 44, timestamp: self.baseDate + 44, authorId: nil, text: "p44", location: .Random)

        XCTAssertNil(self.fixture.message(self.messageId(channel, 41)))
        XCTAssertTrue(self.holes(channel, .everywhere).contains(41), "41, which neither fill stored, is under no hole between the stored 40 and 44 (anchor \(String(describing: self.anchor(channel)))): \(self.holes(channel, .everywhere))")
    }

    // MARK: - A fill to the top raises the anchor every space shares

    /// A main fill to the top of megagroup `id` (posts 1...5, anchor 5, 6... a hole of the main history and its tags; 6
    /// made unseen, then posts 7 and 8) that asks 2 answers 8 and 7: 6 stays under the main history's hole, and the anchor
    /// is raised to 8.
    private func fillMegagroupsTopOver6(_ group: PeerId, _ id: Int64) {
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 10, [])) })
        self.server.on("messages.getHistory", .result(StateSyncApi.channelMessages(pts: 10, [8, 7].map { StateSyncApi.channelPost(id: $0, channelId: id, date: self.baseDate + $0) }, chats: [TruthApi.megagroup(id)])))
        let result: FetchMessageHistoryHoleResult?? = self.fixture.wait(fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: group, threadId: nil), namespace: Namespaces.Message.Cloud, direction: self.downwardFillDirection(group), space: .everywhere, count: 2), timeout: 10.0)
        XCTAssertNotNil(result ?? nil, "the fill ended without a result")
        XCTAssertNotNil(self.fixture.message(self.messageId(group, 8)), "precondition: the page was stored")
        XCTAssertEqual(self.anchor(group), .id(8), "precondition: the fill to the top raised the anchor")
        XCTAssertTrue(self.holes(group, .everywhere).contains(6), "precondition: 6 is under a hole of the main history: \(self.holes(group, .everywhere))")
    }

    /// Megagroup 438 (1...5, anchor 5): comment thread 3 was filled to its top, so it has no hole; the main history and its
    /// tags are holed from 6. Unseen since, comment 6 joined thread 3 and posts 7 and 8 the main history. A main fill from
    /// the top answers 8 and 7 and raises the anchor, which every space shares, to 8. Comment 10 stored out of order (a
    /// comment link's page, a reply's target) is holed in thread 3 only down to the anchor: 6 must stay under a hole of the
    /// thread, or it shows 4 and 10 side by side with 6 missing between.
    func testAFillToTheTopLeavesNoCommentOfAThreadBelowTheAnchorUnheld() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let group = self.seedMegagroupUpTo5(438)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: group, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        XCTAssertEqual(self.threadHoles(group, 3), IndexSet(), "precondition: thread 3 has no hole")
        self.fillMegagroupsTopOver6(group, 438)

        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([StoreMessage(id: self.messageId(group, 10), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 3, timestamp: self.baseDate + 10, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: group, text: "c10", attributes: [], media: [])], location: .Random)
        }

        XCTAssertNotNil(self.fixture.message(self.messageId(group, 10)))
        XCTAssertTrue(self.threadHoles(group, 3).contains(6), "comment 6 of thread 3 is under no hole of the thread between the stored 4 and 10 (anchor \(String(describing: self.anchor(group)))): \(self.threadHoles(group, 3))")
    }

    /// The same in megagroup 439's photos tab: filled to its top (no hole of the tag from 6), photo 6 and posts 7 and 8
    /// made unseen, the main fill from the top raising the anchor to 8. Photo 10 stored out of order is holed in the tab
    /// only down to the anchor: 6 must stay under a hole of the tab, or it shows 2 and 10 with 6 missing between.
    func testAFillToTheTopLeavesNoPhotoBelowTheAnchorUnheld() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let group = self.seedMegagroupUpTo5(439)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: group, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
            transaction.closeHistoryRange(peerId: group, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.photoOrVideo), range: 6 ... (Int32.max - 1))
        }
        XCTAssertFalse(self.holes(group, .tag(.photoOrVideo)).contains(6), "precondition: the photos tab has no hole from 6")
        self.fillMegagroupsTopOver6(group, 439)

        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([StoreMessage(id: self.messageId(group, 10), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + 10, flags: [.Incoming], tags: [.photoOrVideo], globalTags: [], localTags: [], forwardInfo: nil, authorId: group, text: "p10", attributes: [], media: [])], location: .Random)
        }

        XCTAssertNotNil(self.fixture.message(self.messageId(group, 10)))
        XCTAssertTrue(self.holes(group, .tag(.photoOrVideo)).contains(6), "photo 6 is under no hole of the photos tab between the stored 2 and 10 (anchor \(String(describing: self.anchor(group)))): \(self.holes(group, .tag(.photoOrVideo)))")
    }

    // MARK: - A thread's fill mark over a page deleted since

    private func fillMark(_ peerId: PeerId, _ threadId: Int64) -> Int32? {
        return self.fixture.transaction { transaction -> Int32? in
            return transaction.getMessageHistoryThreadFillMark(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud)
        } ?? nil
    }

    /// Two fills of one comment thread in flight (the old path's thread opener and the thread view's hole tracker each
    /// fetch the thread on their own): megagroup 441 without an anchor (an account not in the discussion group: nothing
    /// proves the thread but its stored comments). The first fill, sent while the thread had comments 6 and 7, is held;
    /// comments 10, 11 and 12 are made; the second, answered first with 12 and 11, raises the thread's fill mark to 12
    /// over 10, which it leaves under the thread's hole. 11 and 12 are deleted. The first fill, answered with 7 and 6,
    /// then closes its range: the thread's newest is 7 again, so I-2 keeps nothing and the hole over 10 goes. A comment
    /// delivered in order then holes the thread only above its mark: 10 must stay under a hole of the thread, or the
    /// thread shows 7 and 22 with 10 missing between.
    func testAThreadsFillMarkOverADeletedPageLeavesNoCommentUnheld() {
        let group = StateSyncFixture.channelPeerId(441)
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: group, accessHash: 1, title: "M441", isBroadcast: false), state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: group)
        self.seedHistory(group, 1 ... 5, anchor: .none)
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 10, [])) })
        let comments: ([Int32]) -> ScriptedAnswer = { ids in
            .result(StateSyncApi.channelMessages(pts: 10, ids.map { StateSyncApi.channelPost(id: $0, channelId: 441, date: self.baseDate + $0, replyToMessageId: 3) }, chats: [TruthApi.megagroup(441)]))
        }
        self.server.on("messages.getReplies", .hold)
        self.server.on("messages.getReplies", comments([12, 11]))
        let fill = { () -> Signal<FetchMessageHistoryHoleResult?, NoError> in
            return fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: group, threadId: 3), namespace: Namespaces.Message.Cloud, direction: self.downwardFillDirection(group), space: .everywhere, count: 2)
        }
        let first = self.fixture.observe(fill())
        XCTAssertTrue(self.server.waitForRequest("messages.getReplies"), "no first fill was sent: \(self.server.requestNames)")
        let second = self.fixture.observe(fill())
        second.wait { !$0.isEmpty }
        XCTAssertNotNil(self.fixture.message(self.messageId(group, 12)), "precondition: the second fill's page was stored")
        XCTAssertEqual(self.fillMark(group, 3), 12, "precondition: the second fill raised the thread's fill mark")
        XCTAssertTrue(self.threadHoles(group, 3).contains(10), "precondition: 10 is under the thread's hole: \(self.threadHoles(group, 3))")
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessages([self.messageId(group, 11), self.messageId(group, 12)], forEachMedia: nil)
        }
        XCTAssertTrue(self.server.release("messages.getReplies", with: comments([7, 6])))
        first.wait { !$0.isEmpty }
        XCTAssertNotNil(self.fixture.message(self.messageId(group, 7)), "precondition: the first fill's page was stored")

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 22, channelId: 441, date: self.baseDate + 22, replyToMessageId: 3), pts: 11)], chats: [TruthApi.megagroup(441)], date: self.baseDate + 22, seq: 0))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(group, 22)), "the comment was not delivered: \(self.server.requestNames)")
        XCTAssertTrue(self.threadHoles(group, 3).contains(10), "comment 10 of thread 3 is under no hole of the thread between the stored 7 and 22 (fill mark \(String(describing: self.fillMark(group, 3)))): \(self.threadHoles(group, 3))")
    }

    /// A fill on a chat that does not confirm closes from at most its answer's lowest message (the Lean model's
    /// `fromPage`, part of the `closeOk` that `history_agrees_always` rests on): below it the answer vouches for nothing.
    /// A chat that confirms, and an empty answer, are not held to it.
    func testAChannelFillsCloseStartsAtOrBelowItsAnswer() {
        XCTAssertTrue(syncCoreHistoryClosesFromAnswer(reconciles: false, answerIds: [8, 5], closedRange: 5 ... Int32.max - 1))
        XCTAssertTrue(syncCoreHistoryClosesFromAnswer(reconciles: false, answerIds: [8, 5], closedRange: 3 ... 10))
        XCTAssertFalse(syncCoreHistoryClosesFromAnswer(reconciles: false, answerIds: [8, 5], closedRange: 6 ... Int32.max - 1))
        XCTAssertTrue(syncCoreHistoryClosesFromAnswer(reconciles: false, answerIds: [], closedRange: 6 ... 10))
        XCTAssertTrue(syncCoreHistoryClosesFromAnswer(reconciles: true, answerIds: [8, 5], closedRange: 6 ... 10))
    }

    /// A fill below a message stored before it went out keeps nothing: channel 435 (1...5, anchor 5), 50 stored out of
    /// order with 6...49 holed below it, a fill of 49 down answered empty. Its answer was taken after 50 was stored, so it
    /// saw every id below 50: 6...49 hold nothing the server has, and it closes them (keeping them would ask the same
    /// fill again for ever).
    func testAFillBelowAMessageStoredBeforeItWentOutClosesItsRange() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(435, pts: 10, storedMessageId: nil)
        self.seedHistory(channel, 1 ... 5, anchor: .id(5))
        self.fixture.storeMessage(peerId: channel, id: 50, timestamp: self.baseDate + 50, authorId: nil, text: "p50", location: .Random)
        XCTAssertTrue(self.holes(channel, .everywhere).isSuperset(of: IndexSet(integersIn: 6 ... 49)), "precondition: 50's store holed below it: \(self.holes(channel, .everywhere))")
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 10, [])) })
        self.server.on("messages.getHistory", .result(StateSyncApi.channelMessages(pts: 10, [], chats: [StateSyncApi.broadcastChannel(id: 435)])))

        let _ = self.runHistoryFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel, from: 49))

        XCTAssertEqual(self.holes(channel, .everywhere).intersection(IndexSet(integersIn: 6 ... 49)), IndexSet(), "a fill below a message stored before it went out kept its range")
    }

    /// The same fill of channel 400 (1...5, anchor 5, 6... a hole) while posts 6 and 7 are pushed in order (pts 11 and 12
    /// over 10): they move the anchor to 7, and the fill, whose answer (1...5) was taken before them, holes nothing below
    /// them; the chat shows 1...7 with nothing loading.
    func testATopFillAddsNoHoleBelowPushesDeliveredInOrderMeanwhile() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 12, [])) })
        self.server.on("messages.getHistory", .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel)))
        XCTAssertTrue(self.server.waitForRequest("messages.getHistory"), "no fill was sent: \(self.server.requestNames)")

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 6, channelId: 400, date: self.baseDate + 6), pts: 11),
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 7, channelId: 400, date: self.baseDate + 7), pts: 12)
        ], chats: [StateSyncApi.broadcastChannel(id: 400)], date: self.baseDate + 7, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.anchor(channel), .id(7), "the pushes in order did not move the anchor")
        XCTAssertTrue(self.server.release("messages.getHistory", with: .result(StateSyncApi.channelMessages(pts: 10, (1 ... 5).reversed().map { StateSyncApi.channelPost(id: $0, channelId: 400, date: self.baseDate + $0) }, chats: [StateSyncApi.broadcastChannel(id: 400)]))))
        results.wait { !$0.isEmpty }

        XCTAssertEqual(self.holes(channel, .everywhere).intersection(IndexSet(integersIn: 1 ... 7)), IndexSet(), "the fill holed what was delivered in order: \(self.holes(channel, .everywhere))")
        let view = self.bottomView(channel).wait(until: { values in
            return values.last.map { self.ids($0) == [1, 2, 3, 4, 5, 6, 7] } ?? false
        }).last
        XCTAssertEqual(view?.isLoading, false)
    }

    /// The same fill of user 201 (1...5, anchor 5, 6... a hole) while the account sends a message answered as 9 in order
    /// (the account's pts 101 over 100; 6...8 are other chats' ids): the sending copy waits for the fill (its id lies in
    /// the hole), takes 9 once the fill closed it, and nothing is holed below it.
    func testATopFillAddsNoHoleBelowTheAccountsOwnSendMeanwhile() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(201)
        self.seedHistory(user, 1 ... 5, anchor: .id(5))
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: user, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        self.launchIdle()
        self.server.on("messages.getHistory", .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: user, threadId: nil), direction: self.downwardFillDirection(user)))
        XCTAssertTrue(self.server.waitForRequest("messages.getHistory"), "no fill was sent: \(self.server.requestNames)")

        let localId = self.storeSendingCopy(user, randomId: 7004, timestamp: self.baseDate + 9)
        self.applySendResult(localId, StateSyncApi.updateShortSentMessage(id: 9, pts: 101, date: self.baseDate + 9))
        self.managerQueueRoundTrip()
        XCTAssertTrue(self.server.release("messages.getHistory", with: .result(StateSyncApi.messages((1 ... 5).reversed().map { StateSyncApi.privateMessage(id: $0, peerUserId: 201, fromUserId: 201, date: self.baseDate + $0) }))))
        results.wait { !$0.isEmpty }

        XCTAssertNotNil(self.fixture.message(self.messageId(user, 9)), "the sent message did not take its id once the fill closed its gap")
        XCTAssertNil(self.fixture.message(localId), "the sending copy stayed")
        XCTAssertEqual(self.holes(user, .everywhere).intersection(IndexSet(integersIn: 1 ... 9)), IndexSet(), "a hole lies below the account's own message: \(self.holes(user, .everywhere))")
    }

    // MARK: - Owed messages are held (R5)

    /// A post pushed above channel 400's pts gap (pts 12 over 10: 11 lost) is owed by the channel's difference, which is
    /// asked for at once: until it answers the post is not stored (nothing stands beside the missing 6), and then both are,
    /// in order, the anchor at the newest and nothing holed.
    func testAChannelPushAboveAGapIsHeldUntilTheDifference() {
        let channel = self.seedChannelUpTo5()
        self.launchIdle()

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 7, channelId: 400, date: self.baseDate + 7), pts: 12)], chats: [StateSyncApi.broadcastChannel(id: 400)], date: self.baseDate + 7, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference), "the gap asked for no difference: \(self.server.requestNames)")
        self.managerQueueRoundTrip()

        XCTAssertNil(self.fixture.message(self.messageId(channel, 7)), "the post above the gap was stored before the difference")

        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifference(pts: 12, newMessages: [
            StateSyncApi.channelPost(id: 6, channelId: 400, date: self.baseDate + 6),
            StateSyncApi.channelPost(id: 7, channelId: 400, date: self.baseDate + 7)
        ], chats: [StateSyncApi.broadcastChannel(id: 400)]))))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 7)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 12)
        XCTAssertEqual(self.anchor(channel), .id(7))
        XCTAssertTrue(self.holes(channel, .everywhere).intersection(IndexSet(integersIn: 1 ... 7)).isEmpty, "the difference left a hole: \(self.holes(channel, .everywhere))")
    }

    /// Megagroup `id` (1...5, anchor 5, comment 4 in thread 3) with thread 3 unknown from 6 up: a hole of the thread over
    /// 6...max, as before a fill of the thread to its top.
    private func seedMegagroupWithThread3HoledFrom6(_ id: Int64) -> PeerId {
        let group = self.seedMegagroupUpTo5(id)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: group, threadId: 3, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        XCTAssertEqual(self.threadHoles(group, 3), IndexSet(integersIn: 6 ... 60), "precondition: thread 3 is holed from 6")
        return group
    }

    /// One push carrying comment 6 (thread 3), post 7 and comment 8 (thread 3) in order is stored as one in-order batch
    /// (`StateReplayBatching` merges the group's adds; the history model's `.newMessages`): thread 3 loses its hole over
    /// all of 6...8, 7 included. Stored one at a time, 7 would stay under thread 3's hole.
    func testAPushOfSeveralMessagesIsStoredAsOneBatch() {
        let group = self.seedMegagroupWithThread3HoledFrom6(444)
        self.launchIdle()
        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 6, channelId: 444, date: self.baseDate + 6, replyToMessageId: 3), pts: 11),
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 7, channelId: 444, date: self.baseDate + 7), pts: 12),
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 8, channelId: 444, date: self.baseDate + 8, replyToMessageId: 3), pts: 13)
        ], chats: [TruthApi.megagroup(444)], date: self.baseDate + 8, seq: 0))
        self.drainOperationQueue()

        for id: Int32 in 6 ... 8 {
            XCTAssertNotNil(self.fixture.message(self.messageId(group, id)), "\(id) was not stored")
        }
        XCTAssertEqual(self.anchor(group), .id(8))
        XCTAssertEqual(self.threadHoles(group, 3).intersection(IndexSet(integersIn: 6 ... 8)), IndexSet(), "thread 3 is still holed inside the push's batch: \(self.threadHoles(group, 3))")
    }

    /// The same for a page of the channel's difference: comment 8 pushed over a gap (pts 13 over 10) is held, and the
    /// difference's page 6...8 is stored as one in-order batch (the history model's `.deliverOwed` of several owed ids).
    func testAPageOfTheDifferenceIsStoredAsOneBatch() {
        let group = self.seedMegagroupWithThread3HoledFrom6(445)
        self.launchIdle()
        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 8, channelId: 445, date: self.baseDate + 8, replyToMessageId: 3), pts: 13)], chats: [TruthApi.megagroup(445)], date: self.baseDate + 8, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference), "the gap asked for no difference: \(self.server.requestNames)")
        self.managerQueueRoundTrip()
        XCTAssertNil(self.fixture.message(self.messageId(group, 8)), "precondition: the comment above the gap was held")

        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifference(pts: 13, newMessages: [
            StateSyncApi.channelPost(id: 6, channelId: 445, date: self.baseDate + 6, replyToMessageId: 3),
            StateSyncApi.channelPost(id: 7, channelId: 445, date: self.baseDate + 7),
            StateSyncApi.channelPost(id: 8, channelId: 445, date: self.baseDate + 8, replyToMessageId: 3)
        ], chats: [TruthApi.megagroup(445)]))))
        self.drainOperationQueue()

        for id: Int32 in 6 ... 8 {
            XCTAssertNotNil(self.fixture.message(self.messageId(group, id)), "\(id) was not stored")
        }
        XCTAssertEqual(self.anchor(group), .id(8))
        XCTAssertEqual(self.threadHoles(group, 3).intersection(IndexSet(integersIn: 6 ... 8)), IndexSet(), "thread 3 is still holed inside the page's batch: \(self.threadHoles(group, 3))")
    }

    /// The same for user 201 and the account's pts: a message pushed at pts 102 over 100 (101 lost) is not stored until
    /// the getDifference the gap asks for answers; then both are, in order.
    func testAnAccountPushAboveAGapIsHeldUntilTheDifference() {
        let user = self.seedUserChat(201)
        self.seedHistory(user, 1 ... 5, anchor: .id(5))
        self.launchIdle()

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewMessage(StateSyncApi.privateMessage(id: 7, peerUserId: 201, fromUserId: 201, date: self.baseDate + 7), pts: 102)], users: [StateSyncApi.user(id: 201, firstName: "U201")], date: self.baseDate + 7, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2), "the gap asked for no difference: \(self.server.requestNames)")
        self.managerQueueRoundTrip()

        XCTAssertNil(self.fixture.message(self.messageId(user, 7)), "the message above the gap was stored before the difference")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.difference(
            newMessages: [
                StateSyncApi.privateMessage(id: 6, peerUserId: 201, fromUserId: 201, date: self.baseDate + 6),
                StateSyncApi.privateMessage(id: 7, peerUserId: 201, fromUserId: 201, date: self.baseDate + 7)
            ],
            users: [StateSyncApi.user(id: 201, firstName: "U201")],
            state: StateSyncApi.state(pts: 102, qts: 5, date: self.baseDate + 7, seq: 10)
        ))))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(user, 6)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 7)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 102)
        XCTAssertEqual(self.anchor(user), .id(7))
        XCTAssertTrue(self.holes(user, .everywhere).intersection(IndexSet(integersIn: 1 ... 7)).isEmpty, "the difference left a hole: \(self.holes(user, .everywhere))")
    }

    // MARK: - The sent message keeps its place (R6)

    /// A message the account sends, stored in its sending copy (the Local namespace) with its random id, at `timestamp`.
    private func storeSendingCopy(_ peerId: PeerId, randomId: Int64, timestamp: Int32) -> MessageId {
        let message = StoreMessage(peerId: peerId, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: randomId, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: [.Unsent], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "sent", attributes: [OutgoingMessageInfoAttribute(uniqueId: randomId, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)], media: [])
        let ids = self.fixture.transaction { transaction -> [Int64: MessageId] in
            return transaction.addMessages([message], location: .Random)
        } ?? [:]
        return ids[randomId]!
    }

    /// Applies the send's result as the pending message manager does once the request is answered.
    private func applySendResult(_ localId: MessageId, _ result: Api.Updates) {
        guard let message = self.fixture.transaction({ $0.getMessage(localId) }) ?? nil else {
            XCTFail("no sending copy \(localId)")
            return
        }
        let _ = self.fixture.wait(applyUpdateMessage(postbox: self.fixture.postbox, stateManager: self.stateManager, message: message, cacheReferenceKey: nil, result: result, accountPeerId: StateSyncFixture.accountPeerId, pendingMessageEvent: { _ in }))
    }

    /// What a view shows, the sending copies marked: "l" for the Local namespace, the id alone for a Cloud message.
    private func shown(_ view: MessageHistoryView) -> [String] {
        return view.entries.map { entry in
            return entry.message.id.namespace == Namespaces.Message.Cloud ? "\(entry.message.id.id)" : "l"
        }
    }

    private func sentPost(_ id: Int32, randomId: Int64, pts: Int32) -> Api.Updates {
        return StateSyncApi.updates([
            .updateMessageID(.init(id: id, randomId: randomId)),
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: id, channelId: 400, date: self.baseDate + id, text: "sent"), pts: pts)
        ], chats: [StateSyncApi.broadcastChannel(id: 400)], date: self.baseDate + id, seq: 0)
    }

    /// Channel 400 at pts 10, anchor 5, a view at its bottom. The account's post is answered as 8 at pts 13: 6 and 7,
    /// others' posts, are not delivered yet (pts 11, 12). The sending copy stays where it is, not shown as 8 beside 5 (no
    /// Cloud 8 is stored), and is never sent again (it leaves the unsent messages). The channel's difference then brings
    /// 6, 7 and 8 in order: the post is 8, after 7, and the sending copy is gone.
    func testASentMessageKeepsItsPlaceUntilItsGapFills() {
        let channel = self.seedChannelUpTo5()
        self.launchIdle()
        let view = self.bottomView(channel)
        let localId = self.storeSendingCopy(channel, randomId: 7001, timestamp: self.baseDate + 8)
        XCTAssertEqual(self.shown(view.wait(until: { values in values.last.map { self.shown($0) } == ["1", "2", "3", "4", "5", "l"] }).last!), ["1", "2", "3", "4", "5", "l"])

        self.applySendResult(localId, self.sentPost(8, randomId: 7001, pts: 13))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference), "the gap asked for no difference: \(self.server.requestNames)")
        self.managerQueueRoundTrip()

        XCTAssertNotNil(self.fixture.message(localId), "the sending copy left before its gap filled")
        XCTAssertNil(self.fixture.message(self.messageId(channel, 8)), "the sent post was stored as 8 beside 5")
        XCTAssertEqual(self.shown(view.values.last!), ["1", "2", "3", "4", "5", "l"])
        let unsent = self.fixture.transaction { $0.getAllUnsentAndFailedMessageIds() } ?? []
        XCTAssertFalse(unsent.contains(localId), "the delivered sending copy would be sent again")

        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifference(pts: 13, newMessages: [
            StateSyncApi.channelPost(id: 6, channelId: 400, date: self.baseDate + 6),
            StateSyncApi.channelPost(id: 7, channelId: 400, date: self.baseDate + 7),
            StateSyncApi.channelPost(id: 8, channelId: 400, date: self.baseDate + 8, text: "sent")
        ], chats: [StateSyncApi.broadcastChannel(id: 400)]))))
        self.drainOperationQueue()

        XCTAssertNil(self.fixture.message(localId), "the sending copy stayed beside its post")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 8)))
        XCTAssertEqual(self.shown(view.wait(until: { values in values.last.map { self.shown($0) } == (1 ... 8).map { "\($0)" } }).last!), (1 ... 8).map { "\($0)" })
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 13)
    }

    /// Channel 400's post kept for Cloud id 8 (as above); another writer then stores the channel's newer post 9 out of
    /// order (a counter confirmation's or a chat-list page's top: `.Random`), under R2's hole 6...8. The next finalize
    /// must not give the copy its Cloud id inside that hole, where the open view would hold it back (R6): the post stays
    /// shown, as its copy or as 8, in every emission, and the difference then brings 6, 7 and 8 in order.
    func testASentMessageKeepsItsPlaceWhenANewerMessageIsStoredOutOfOrder() {
        let channel = self.seedChannelUpTo5()
        self.launchIdle()
        let view = self.bottomView(channel)
        let localId = self.storeSendingCopy(channel, randomId: 7006, timestamp: self.baseDate + 8)
        XCTAssertEqual(self.shown(view.wait(until: { values in values.last.map { self.shown($0) } == ["1", "2", "3", "4", "5", "l"] }).last!), ["1", "2", "3", "4", "5", "l"])

        self.applySendResult(localId, self.sentPost(8, randomId: 7006, pts: 13))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference), "the gap asked for no difference: \(self.server.requestNames)")
        self.managerQueueRoundTrip()
        let sentAt = view.values.count

        self.fixture.storeMessage(peerId: channel, id: 9, timestamp: self.baseDate + 9, authorId: nil, text: "p9", location: .Random)
        self.fixture.transaction { transaction -> Void in
            applyDeferredCloudIds(transaction: transaction)
        }
        XCTAssertNotNil(self.fixture.message(localId), "the copy took its Cloud id 8 inside the hole below 9")
        XCTAssertNil(self.fixture.message(self.messageId(channel, 8)), "the sent post was stored as 8 under the hole")
        for value in view.values[sentAt...] {
            let shown = self.shown(value)
            XCTAssertTrue(shown.contains("l") || shown.contains("8"), "the sent post vanished from the open view: \(shown)")
        }

        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifference(pts: 13, newMessages: [
            StateSyncApi.channelPost(id: 6, channelId: 400, date: self.baseDate + 6),
            StateSyncApi.channelPost(id: 7, channelId: 400, date: self.baseDate + 7),
            StateSyncApi.channelPost(id: 8, channelId: 400, date: self.baseDate + 8, text: "sent")
        ], chats: [StateSyncApi.broadcastChannel(id: 400)]))))
        self.drainOperationQueue()

        XCTAssertNil(self.fixture.message(localId), "the sending copy stayed beside its post")
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 8)))
        XCTAssertEqual(self.shown(view.wait(until: { values in values.last.map { self.shown($0) } == (1 ... 9).map { "\($0)" } }).last!), (1 ... 9).map { "\($0)" })
        for value in view.values[sentAt...] {
            let shown = self.shown(value)
            XCTAssertTrue(shown.contains("l") || shown.contains("8"), "the sent post vanished from the open view: \(shown)")
        }
    }

    /// Channel 400 at pts 12 with 1...6 stored, anchor 6 (7 was made and deleted at pts 11 and 12): the post answered as 8
    /// at pts 13 is next in order, but another writer stored the channel's newer post 9 out of order first, under R2's
    /// hole 7...8. The state has reached the pts before the send, so only the hole check keeps the copy from taking 8
    /// beyond that hole, where the open view would hold it back: the post stays shown, as its copy or as 8, in every
    /// emission; the push in order then stores 8 and clears the hole.
    func testASentMessageNextInOrderKeepsItsPlaceUnderANewerOutOfOrderStore() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 12, invalidatedPts: nil, synchronizedUntilMessageId: 6))
        }
        self.fixture.storeMessage(peerId: channel, id: 6, timestamp: self.baseDate + 6, authorId: nil, text: "p6", location: .InOrder)
        self.launchIdle()
        let view = self.bottomView(channel)
        let localId = self.storeSendingCopy(channel, randomId: 7007, timestamp: self.baseDate + 8)
        let expected = (1 ... 6).map { "\($0)" } + ["l"]
        XCTAssertEqual(self.shown(view.wait(until: { values in values.last.map { self.shown($0) } == expected }).last!), expected)
        let sentAt = view.values.count

        self.fixture.storeMessage(peerId: channel, id: 9, timestamp: self.baseDate + 9, authorId: nil, text: "p9", location: .Random)
        self.server.on(Name.getChannelDifference, .hold)
        self.applySendResult(localId, self.sentPost(8, randomId: 7007, pts: 13))
        self.managerQueueRoundTrip()

        let final = (1 ... 6).map { "\($0)" } + ["8", "9"]
        XCTAssertEqual(self.shown(view.wait(until: { values in values.last.map { self.shown($0) } == final }).last!), final)
        XCTAssertNil(self.fixture.message(localId), "the sending copy stayed beside its post")
        for value in view.values[sentAt...] {
            let shown = self.shown(value)
            XCTAssertTrue(shown.contains("l") || shown.contains("8"), "the sent post vanished from the open view: \(shown)")
        }
    }

    /// The same for a private chat, killed while deferred: user 201 at the account's pts 100, anchor 5; the message is
    /// answered as 8 at pts 103 (101 and 102 not delivered). It leaves the unsent messages, so a relaunch sends nothing
    /// again; the relaunch's difference brings 6, 7 and the account's 8: the message is 8.
    func testADeferredSentMessageIsNeverResent() {
        let user = self.seedUserChat(201)
        self.seedHistory(user, 1 ... 5, anchor: .id(5))
        self.launchIdle()
        let localId = self.storeSendingCopy(user, randomId: 7002, timestamp: self.baseDate + 8)

        self.applySendResult(localId, StateSyncApi.updateShortSentMessage(id: 8, pts: 103, date: self.baseDate + 8))
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2), "the gap asked for no difference: \(self.server.requestNames)")
        self.managerQueueRoundTrip()
        XCTAssertNotNil(self.fixture.message(localId), "the sending copy left before its gap filled")
        XCTAssertNil(self.fixture.message(self.messageId(user, 8)), "the sent message was stored as 8 beside 5")
        let unsent = self.fixture.transaction { $0.getAllUnsentAndFailedMessageIds() } ?? []
        XCTAssertFalse(unsent.contains(localId), "the delivered sending copy would be sent again")

        // Killed with the gap's getDifference in flight, and launched again: the launch's difference delivers what the gap
        // owed. The request is refused once the manager is gone, as the truth session's kills do, unless the manager's
        // teardown cancelled it first: the core paths dispose what is in flight, and whether that reaches the server
        // before the refusal is timing. Either way it is never answered.
        self.server.dropUpdateSinks()
        self.fixture.releaseStateManager()
        self.stateManager = nil
        let gap = self.server.requests.filter { $0.name == Name.getDifference }[1].index
        if !self.server.release(Name.getDifference, with: .error(code: 400, text: "APP_KILLED")) {
            self.fixture.eventually(timeout: 5.0) { self.server.cancelled.contains(gap) }
        }
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.difference(
            newMessages: [
                StateSyncApi.privateMessage(id: 6, peerUserId: 201, fromUserId: 201, date: self.baseDate + 6),
                StateSyncApi.privateMessage(id: 7, peerUserId: 201, fromUserId: 201, date: self.baseDate + 7),
                StateSyncApi.privateMessage(id: 8, peerUserId: 201, date: self.baseDate + 8, text: "sent", outgoing: true)
            ],
            users: [StateSyncApi.user(id: 201, firstName: "U201")],
            state: StateSyncApi.state(pts: 103, qts: 5, date: self.baseDate + 8, seq: 10)
        )) })
        self.makeStateManager()
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertNil(self.fixture.message(localId), "the sending copy stayed after the difference")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 8)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 103)
    }

    /// Channel 400 at pts 12 with 1...7 stored, anchor 7: the post answered as 8 at pts 13 is next in order, and takes its
    /// id in the send's own transaction, as before.
    func testASentMessageWithNoGapTakesItsIdAtOnce() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 12, invalidatedPts: nil, synchronizedUntilMessageId: 7))
        }
        for id: Int32 in 6 ... 7 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "p\(id)", location: .InOrder)
        }
        self.launchIdle()
        let localId = self.storeSendingCopy(channel, randomId: 7003, timestamp: self.baseDate + 8)

        self.server.on(Name.getChannelDifference, .hold)
        self.applySendResult(localId, self.sentPost(8, randomId: 7003, pts: 13))

        XCTAssertNil(self.fixture.message(localId))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 8)), "the post in order did not take its id at once")
    }

    // MARK: - A sent message taking its id in place is a named move (P2 of the C4a.2 plan)

    /// An answer giving the sending copy `randomId` the Cloud id `id` and nothing else: no send's pts (no send method's
    /// answer is this today; Task 7 of the C4a.2 plan lists where one could be).
    private func sentIdOnly(_ id: Int32, randomId: Int64) -> Api.Updates {
        return StateSyncApi.updates([.updateMessageID(.init(id: id, randomId: randomId))], users: [StateSyncApi.user(id: 201, firstName: "U201")], date: self.baseDate + id, seq: 0)
    }

    /// User 201 at the account's pts 100 with 1...5 stored and anchor 5, then 7 stored out of order under R2's hole at 6
    /// (6 deleted on the server: nothing is owed). The message answered as 8 at pts 101 is sequenced, with no hole between
    /// 7 and it: it takes its id in place and holes nothing (an out-of-order store would hole 6...7, over 7), and the anchor
    /// stays 5 below the hole at 6 (in-order delivery would have moved it to 8, clearing that hole).
    func testSentMessageInPlaceWritesNoHoleAndKeepsTheAnchor() {
        let user = self.seedUserChat(201)
        self.seedHistory(user, 1 ... 5, anchor: .id(5))
        self.fixture.storeMessage(peerId: user, id: 7, timestamp: self.baseDate + 7, authorId: user, text: "m7", location: .Random)
        XCTAssertEqual(self.holes(user, .everywhere), IndexSet(integer: 6))
        self.launchIdle()
        let localId = self.storeSendingCopy(user, randomId: 7101, timestamp: self.baseDate + 8)

        self.applySendResult(localId, StateSyncApi.updateShortSentMessage(id: 8, pts: 101, date: self.baseDate + 8))

        XCTAssertNil(self.fixture.message(localId), "the sending copy kept its local id")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 8)), "the sequenced message did not take its id in place")
        XCTAssertEqual(self.holes(user, .everywhere), IndexSet(integer: 6))
        XCTAssertEqual(self.anchor(user), .id(5))
    }

    /// User 201 at the account's pts 100 with 1...5 stored and anchor 5: the message answered as 6 at pts 101 takes its id
    /// in place, and the anchor rises over it in the send's own transaction (the derived anchor, raised after every store
    /// as the Lean history model raises it), not at the chat's next store.
    func testSentMessageInPlaceRaisesTheDerivedAnchor() {
        let user = self.seedUserChat(201)
        self.seedHistory(user, 1 ... 5, anchor: .id(5))
        self.launchIdle()
        let localId = self.storeSendingCopy(user, randomId: 7102, timestamp: self.baseDate + 6)

        self.applySendResult(localId, StateSyncApi.updateShortSentMessage(id: 6, pts: 101, date: self.baseDate + 6))

        XCTAssertNotNil(self.fixture.message(self.messageId(user, 6)), "the sequenced message did not take its id in place")
        XCTAssertTrue(self.holes(user, .everywhere).isEmpty, "a hole: \(self.holes(user, .everywhere))")
        XCTAssertEqual(self.anchor(user), .id(6))
    }

    /// User 201 with 1...8 stored, a hole at 6 and anchor 5 below it. The message answered as 8 with only its id (no pts)
    /// finds 8 stored: the copy merges into it (the guard's first branch) and nothing is written: an out-of-order store's
    /// hole 6...7 would cover 7.
    func testSentMessageWhoseCloudIdIsStoredWritesNothing() {
        let user = self.seedUserChat(201)
        self.seedHistory(user, 1 ... 8, anchor: .id(8))
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: user, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... 6)
            transaction.setMessageHistoryAnchor(peerId: user, namespace: Namespaces.Message.Cloud, anchor: .id(5))
        }
        XCTAssertEqual(self.holes(user, .everywhere), IndexSet(integer: 6))
        XCTAssertEqual(self.anchor(user), .id(5))
        self.launchIdle()
        let localId = self.storeSendingCopy(user, randomId: 7103, timestamp: self.baseDate + 9)

        self.applySendResult(localId, self.sentIdOnly(8, randomId: 7103))

        XCTAssertNil(self.fixture.message(localId), "the sending copy stayed beside the stored message")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 8)))
        XCTAssertEqual(self.holes(user, .everywhere), IndexSet(integer: 6))
        XCTAssertEqual(self.anchor(user), .id(5))
    }

    /// User 201 at the account's pts 100 with 1...5 stored and anchor 5: an album of two answered as 6 and 7 at pts 101 and
    /// 102 takes both ids in place in one transaction, the lowest first, the second's guard seeing the first stored: no copy
    /// is kept for its Cloud id, and nothing is holed (Review Focus 3 of the C4a.2 plan).
    func testAlbumTakesItsIdsInPlace() {
        let user = self.seedUserChat(201)
        self.seedHistory(user, 1 ... 5, anchor: .id(5))
        self.launchIdle()
        let first = self.storeSendingCopy(user, randomId: 7104, timestamp: self.baseDate + 6)
        let second = self.storeSendingCopy(user, randomId: 7105, timestamp: self.baseDate + 6)
        let copies = self.fixture.transaction { transaction -> [Message] in
            return [first, second].compactMap { transaction.getMessage($0) }
        } ?? []
        XCTAssertEqual(copies.count, 2)
        let result = StateSyncApi.updates([
            .updateMessageID(.init(id: 6, randomId: 7104)),
            .updateMessageID(.init(id: 7, randomId: 7105)),
            StateSyncApi.updateNewMessage(StateSyncApi.privateMessage(id: 6, peerUserId: 201, date: self.baseDate + 6, text: "sent", outgoing: true), pts: 101),
            StateSyncApi.updateNewMessage(StateSyncApi.privateMessage(id: 7, peerUserId: 201, date: self.baseDate + 6, text: "sent", outgoing: true), pts: 102)
        ], users: [StateSyncApi.user(id: 201, firstName: "U201")], date: self.baseDate + 6, seq: 0)

        let _ = self.fixture.wait(applyUpdateGroupMessages(postbox: self.fixture.postbox, stateManager: self.stateManager, messages: copies, result: result, pendingMessageEvents: { _ in }))

        XCTAssertNil(self.fixture.message(first), "the album's first copy kept its local id")
        XCTAssertNil(self.fixture.message(second), "the album's second copy kept its local id")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 6)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 7)))
        let deferred = self.fixture.transaction { $0.getMessageIdsWithLocalTag(.DeferredCloudId) } ?? []
        XCTAssertTrue(deferred.isEmpty, "copies kept for their Cloud ids: \(deferred)")
        XCTAssertTrue(self.holes(user, .everywhere).intersection(IndexSet(integersIn: 1 ... 7)).isEmpty, "a hole: \(self.holes(user, .everywhere))")
    }

    /// User 201 at the account's pts 100 with 1...5 stored and anchor 5: the message answered as 8 with only its id (no
    /// pts) has nothing sequencing it, so it is stored out of order: R2's hole 6...7 below it, the anchor kept.
    func testSentMessageWithoutPtsStoresOutOfOrder() {
        let user = self.seedUserChat(201)
        self.seedHistory(user, 1 ... 5, anchor: .id(5))
        self.launchIdle()
        let localId = self.storeSendingCopy(user, randomId: 7106, timestamp: self.baseDate + 8)

        self.applySendResult(localId, self.sentIdOnly(8, randomId: 7106))

        XCTAssertNil(self.fixture.message(localId), "the sending copy kept its local id")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 8)))
        XCTAssertEqual(self.holes(user, .everywhere), IndexSet(integersIn: 6 ... 7))
        XCTAssertEqual(self.anchor(user), .id(5))
    }

    /// Channel 400's post kept for Cloud id 8 (as above), deleted for everyone: the deletion names 8 to the server, the
    /// sending copy is gone and not among the messages to send, and a fill whose answer still holds 8 (taken before the
    /// server had the deletion) does not bring it back.
    func testDeletingADeferredSentMessageDeletesItsCloudId() {
        let channel = self.seedChannelUpTo5()
        self.launchIdle()
        let localId = self.storeSendingCopy(channel, randomId: 7005, timestamp: self.baseDate + 8)
        self.applySendResult(localId, self.sentPost(8, randomId: 7005, pts: 13))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference), "the gap asked for no difference: \(self.server.requestNames)")
        self.managerQueueRoundTrip()
        XCTAssertNotNil(self.fixture.message(localId), "the sending copy is not kept for its Cloud id")

        let postbox: Postbox = self.fixture.postbox
        let stateManager = self.stateManager
        self.fixture.transaction { transaction -> Void in
            deleteMessagesInteractively(transaction: transaction, stateManager: stateManager, postbox: postbox, messageIds: [localId], type: .forEveryone, removeIfPossiblyDelivered: true)
        }

        XCTAssertNil(self.fixture.message(localId))
        let unsent = self.fixture.transaction { $0.getAllUnsentAndFailedMessageIds() } ?? []
        XCTAssertFalse(unsent.contains(localId), "the deleted sending copy would be sent")
        let queued = self.fixture.transaction { transaction -> [MessageId] in
            var ids: [MessageId] = []
            transaction.operationLogEnumerateEntries(peerId: channel, tag: OperationLogTags.CloudChatRemoveMessages, { entry in
                if let operation = entry.contents as? CloudChatRemoveMessagesOperation {
                    ids.append(contentsOf: operation.messageIds)
                }
                return true
            })
            return ids
        } ?? []
        XCTAssertTrue(queued.contains(self.messageId(channel, 8)), "the deletion never names 8 to the server: \(queued)")

        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... (Int32.max - 1))
        }
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 13, [])) })
        self.server.on("messages.getHistory", .result(StateSyncApi.channelMessages(pts: 13, (6 ... 8).reversed().map { StateSyncApi.channelPost(id: $0, channelId: 400, date: self.baseDate + $0, text: $0 == 8 ? "sent" : "p\($0)") }, chats: [StateSyncApi.broadcastChannel(id: 400)])))
        let _ = self.runHistoryFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 7)), "the fill was not stored")
        XCTAssertNil(self.fixture.message(self.messageId(channel, 8)), "the post deleted for everyone came back")

        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifference(pts: 13, newMessages: [
            StateSyncApi.channelPost(id: 6, channelId: 400, date: self.baseDate + 6),
            StateSyncApi.channelPost(id: 7, channelId: 400, date: self.baseDate + 7)
        ], chats: [StateSyncApi.broadcastChannel(id: 400)]))))
        self.drainOperationQueue()
    }

    /// A reply to channel 400's post kept for Cloud id 8 names 8, the id the server knows it by; any other message names
    /// its own id.
    func testAReplyToADeferredSentMessageNamesItsCloudId() {
        let channel = self.seedChannelUpTo5()
        self.launchIdle()
        let localId = self.storeSendingCopy(channel, randomId: 7006, timestamp: self.baseDate + 8)
        self.applySendResult(localId, self.sentPost(8, randomId: 7006, pts: 13))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference), "the gap asked for no difference: \(self.server.requestNames)")
        self.managerQueueRoundTrip()
        XCTAssertNotNil(self.fixture.message(localId), "the sending copy is not kept for its Cloud id")

        let named = self.fixture.transaction { transaction -> [MessageId] in
            return [sentMessageReferenceId(transaction: transaction, messageId: localId), sentMessageReferenceId(transaction: transaction, messageId: self.messageId(channel, 5))]
        } ?? []
        XCTAssertEqual(named, [self.messageId(channel, 8), self.messageId(channel, 5)])

        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifference(pts: 13, newMessages: [
            StateSyncApi.channelPost(id: 6, channelId: 400, date: self.baseDate + 6),
            StateSyncApi.channelPost(id: 7, channelId: 400, date: self.baseDate + 7),
            StateSyncApi.channelPost(id: 8, channelId: 400, date: self.baseDate + 8, text: "sent")
        ], chats: [StateSyncApi.broadcastChannel(id: 400)]))))
        self.drainOperationQueue()
    }

    // MARK: - The final review's deferred minors

    /// A forward of a sending copy kept for its Cloud id forwards the server's message by that id (the final review's
    /// I-4, its forward): it is not sent again as a new upload of the copy, and the forward names the Cloud id.
    func testAForwardOfADeferredSentMessageForwardsItsCloudId() {
        let channel = self.seedChannelUpTo5()
        self.launchIdle()
        let localId = self.storeSendingCopy(channel, randomId: 7007, timestamp: self.baseDate + 8)
        self.applySendResult(localId, self.sentPost(8, randomId: 7007, pts: 13))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference), "the gap asked for no difference: \(self.server.requestNames)")
        self.managerQueueRoundTrip()
        XCTAssertNotNil(self.fixture.message(localId), "the sending copy is not kept for its Cloud id")

        let forward = self.fixture.transaction { transaction -> (reuploaded: Bool, source: MessageId?) in
            guard let copy = transaction.getMessage(localId) else {
                return (false, nil)
            }
            return (forwardedMessageToBeReuploaded(transaction: transaction, id: localId) != nil, forwardSourceId(transaction: transaction, sourceMessage: copy))
        }
        XCTAssertEqual(forward?.reuploaded, false, "the kept copy is forwarded as a new upload")
        XCTAssertEqual(forward?.source, self.messageId(channel, 8))

        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifference(pts: 13, newMessages: [
            StateSyncApi.channelPost(id: 6, channelId: 400, date: self.baseDate + 6),
            StateSyncApi.channelPost(id: 7, channelId: 400, date: self.baseDate + 7),
            StateSyncApi.channelPost(id: 8, channelId: 400, date: self.baseDate + 8, text: "sent")
        ], chats: [StateSyncApi.broadcastChannel(id: 400)]))))
        self.drainOperationQueue()
    }

    /// After a downgrade and an upgrade again, the older build's too-long hole stays (the final review's M-3): that build
    /// moved the channel's state's anchor (`synchronizedUntilMessageId`) to its answer's top and left Postbox's, which it
    /// does not know, at 5. This build keeps the state's at or below Postbox's, so a higher one is an older build's: the
    /// anchor read is the higher, and the next post in order clears only above that top.
    func testInOrderDeliveryKeepsTheHoleAnOlderBuildAddedAboveAStaleAnchor() {
        let channel = self.seedChannelUpTo5()
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 6 ... 19)
        }
        self.fixture.storeMessage(peerId: channel, id: 20, timestamp: self.baseDate + 20, authorId: nil, text: "the older build's too-long top", location: .Random)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 30, invalidatedPts: nil, synchronizedUntilMessageId: 20))
        }
        self.launchIdle()
        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 21, channelId: 400, date: self.baseDate + 21), pts: 31)], chats: [StateSyncApi.broadcastChannel(id: 400)], date: self.baseDate + 21, seq: 0))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 21)))
        XCTAssertEqual(self.fixture.holes(peerId: channel).intersection(IndexSet(integersIn: 1 ... 21)), IndexSet(integersIn: 6 ... 19), "in-order delivery cleared the older build's hole down to the stale anchor")
        XCTAssertEqual(self.anchor(channel), .id(21))
    }

    /// The initial anchor of a channel from before anchors whose state has none (`synchronizedUntilMessageId` nil; the
    /// final review's M-4): its newest stored message when no hole lies at or above it (forward only: the history the
    /// older build showed as complete up to its top), nothing when a hole holds it (a channel opened from News, its posts
    /// inside the whole-history hole), so its first in-order post does not hole all of its stored history again.
    func testAChannelWithoutAnAnchorInItsStateTakesItsNewestStoredMessageWhenNothingAboveIsHoled() {
        let complete = self.seedChannel(403, pts: 10, storedMessageId: nil)
        let holed = self.seedChannel(404, pts: 10, storedMessageId: nil)
        for channel in [complete, holed] {
            for id: Int32 in 1 ... 5 {
                self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "p\(id)", location: .Random)
            }
        }
        self.fixture.removeAllHoles(peerId: complete)
        let anchors = self.fixture.transaction { transaction in
            return [complete, holed].map { initialMessageHistoryAnchor(transaction: transaction, peerId: $0, namespace: Namespaces.Message.Cloud) }
        } ?? []

        XCTAssertEqual(anchors, [.id(5), .none])
    }

    /// Clearing a chat's history proves nothing is missing up to its top (the final review's M-1, its clear): the cleared
    /// placeholder at the top goes under no hole, though the anchor lagged below the top (the account's own message
    /// renamed in place, as `applyUpdateMessage` does, moves none).
    func testClearingHistoryLeavesTheClearedTopOutOfAHole() {
        let user = self.seedUserChat(204)
        for id: Int32 in 1 ... 5 {
            self.fixture.storeMessage(peerId: user, id: id, timestamp: self.baseDate + id, authorId: user, text: "m\(id)", location: .Random)
        }
        self.fixture.removeAllHoles(peerId: user)
        let local = MessageId(peerId: user, namespace: Namespaces.Message.Local, id: 1)
        let sent = self.messageId(user, 8)
        let date = self.baseDate + 8
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: user, namespace: Namespaces.Message.Cloud, anchor: .id(5))
            let _ = transaction.addMessages([StoreMessage(id: local, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: date, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "sent", attributes: [], media: [])], location: .Random)
            transaction.updateMessage(local, update: { _ in
                return .update(StoreMessage(id: sent, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: date, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "sent", attributes: [], media: []))
            })
        }
        XCTAssertNotNil(self.fixture.message(sent))
        XCTAssertEqual(self.anchor(user), .id(5), "the rename moved the anchor: the test no longer sets up the lag")

        let _ = self.fixture.wait(_internal_clearHistoryInteractively(postbox: self.fixture.postbox, peerId: user, threadId: nil, type: .forLocalPeer))

        XCTAssertNotNil(self.fixture.message(sent), "the clear stored no placeholder at the top")
        XCTAssertEqual(self.fixture.holes(peerId: user).intersection(IndexSet(integersIn: 1 ... 8)), IndexSet(), "the cleared placeholder at the top went under a hole")
    }

    /// The common live chat (the final review's M-6): a private chat open at its bottom, its ids skipping (6...8 are other
    /// chats'), shows 9 pushed in order at once, with nothing loading and no hole added.
    func testAnOpenPrivateChatShowsAMessageInOrderWhoseIdSkipsAtOnce() {
        let user = self.seedUserChat(203)
        for id: Int32 in 1 ... 5 {
            self.fixture.storeMessage(peerId: user, id: id, timestamp: self.baseDate + id, authorId: user, text: "m\(id)", location: .Random)
        }
        self.fixture.removeAllHoles(peerId: user)
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: user, namespace: Namespaces.Message.Cloud, anchor: .id(5))
        }
        self.launchIdle()
        let view = self.bottomView(user)
        XCTAssertEqual(view.wait(until: { values in values.last.map { self.ids($0) == [1, 2, 3, 4, 5] } ?? false }).last.map(self.ids), [1, 2, 3, 4, 5])

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewMessage(StateSyncApi.privateMessage(id: 9, peerUserId: 203, fromUserId: 203, date: self.baseDate + 9), pts: 101)], users: [StateSyncApi.user(id: 203, firstName: "U203")], date: self.baseDate + 9, seq: 0))
        self.drainOperationQueue()

        let shown = view.wait(until: { values in values.last.map { self.ids($0) == [1, 2, 3, 4, 5, 9] } ?? false }).last
        XCTAssertEqual(shown.map(self.ids), [1, 2, 3, 4, 5, 9])
        XCTAssertEqual(shown?.isLoading, false)
        XCTAssertTrue(self.fixture.holes(peerId: user).intersection(IndexSet(integersIn: 1 ... 9)).isEmpty)
        XCTAssertEqual(self.anchor(user), .id(9))
    }

    // MARK: - Imported history (old dates above newer ids)

    /// `id` of `peerId` tagged `.photoOrVideo`, dated `timestamp`, stored out of order.
    private func storePhoto(_ peerId: PeerId, _ id: Int32, timestamp: Int32) {
        let message = StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: [.Incoming], tags: [.photoOrVideo], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "m\(id)", attributes: [], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    /// User 227 with 1...10 stored (10 a photo), anchor 10, and every space holed from 11. A fill of the photo tag over
    /// 11...40 goes out with the tag proving 10; while it is in flight photo 15 is stored, then photo 20, imported, dated
    /// before 15. The fill answers empty (taken before either existed). The newest the tag proves is 20, by id: the close
    /// keeps 11...19, of which the answer says nothing, under the tag's hole. Read by date the newest is 15, and the close
    /// took the hole off 16...19 below the stored 20 (I-2 over imported history).
    func testAFillOverImportedHistoryKeepsTheHoleBelowAnOldDatedMessageStoredMeanwhile() {
        let user = self.seedUserChat(227)
        self.seedHistory(user, 1 ... 10, photo: 10, anchor: .id(10))
        let namespace = Namespaces.Message.Cloud
        let newestAtSend = self.fixture.transaction { transaction -> MessageId.Id? in
            transaction.addHoleInEverySpace(peerId: user, namespace: namespace, range: 11 ... (Int32.max - 1))
            return historyFillSpaceProvenTop(transaction: transaction, peerId: user, threadId: nil, namespace: namespace, space: .tag(.photoOrVideo))
        } ?? nil
        XCTAssertEqual(newestAtSend, 10, "precondition: the tag proves 10 when the fill goes out")

        self.storePhoto(user, 15, timestamp: self.baseDate + 15)
        self.storePhoto(user, 20, timestamp: self.baseDate + 14)

        self.fixture.transaction { transaction -> Void in
            let closedRange: ClosedRange<Int32> = 11 ... 40
            let kept = historyFillHolesKeptBelowNewerStore(transaction: transaction, peerId: user, threadId: nil, namespace: namespace, space: .tag(.photoOrVideo), answerIds: [], closedRange: closedRange, newestAtSend: newestAtSend)
            for part in IndexSet(integersIn: 11 ... 40).subtracting(kept).rangeView {
                transaction.closeHistoryRange(peerId: user, threadId: nil, namespace: namespace, space: .tag(.photoOrVideo), range: Int32(part.lowerBound) ... Int32(part.upperBound - 1))
            }
        }

        XCTAssertTrue(self.holes(user, .tag(.photoOrVideo)).isSuperset(of: IndexSet(integersIn: 16 ... 19)), "the empty answer, taken before 15 and 20 were stored, says nothing of 16...19 below the stored 20 (dated before 15): \(self.holes(user, .tag(.photoOrVideo)))")
    }

    /// User 228 with 1...5 stored and anchor 5; photo 10 stored, then photo 20, imported, dated before 10, each holed
    /// below by its store; the photo tag's holes removed below 41 (filled since). A fill of the tag over 30...40 stores
    /// photo 35: the tag's floor is its newest id, 20, so its own hole below the page is 21...29. Read by date the floor
    /// is 10, and the fill holed 11...29, over the stored 20 (Postbox's `holeFillSpaceBelowPage`).
    func testAFillOfATagOverImportedHistoryHolesFromItsNewestId() {
        let user = self.seedUserChat(228)
        self.seedHistory(user, 1 ... 5, anchor: .id(5))
        let namespace = Namespaces.Message.Cloud
        self.storePhoto(user, 10, timestamp: self.baseDate + 10)
        self.storePhoto(user, 20, timestamp: self.baseDate + 3)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: user, threadId: nil, namespace: namespace, space: .tag(.photoOrVideo), range: 1 ... 40)
        }
        XCTAssertTrue(self.holes(user, .tag(.photoOrVideo)).intersection(IndexSet(integersIn: 1 ... 40)).isEmpty, "precondition: no photo hole below 41")

        let page = StoreMessage(id: self.messageId(user, 35), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + 35, flags: [.Incoming], tags: [.photoOrVideo], globalTags: [], localTags: [], forwardInfo: nil, authorId: user, text: "m35", attributes: [], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([page], location: .Fill(.tag(.photoOrVideo), threadId: nil, range: 30 ... 40))
        }

        let holes = self.holes(user, .tag(.photoOrVideo)).intersection(IndexSet(integersIn: 1 ... 40))
        XCTAssertEqual(holes, IndexSet(integersIn: 21 ... 29), "the photo tag's own hole below the fill's page runs from just above its newest id, 20 (dated before 10)")
    }
}
