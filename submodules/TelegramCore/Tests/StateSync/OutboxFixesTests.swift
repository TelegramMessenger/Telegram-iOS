import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// M6's decision 0, the outbox defects fixed on both paths (`docs/superpowers/plans/2026-11-01-lean-sync-core-m6.md`,
/// "Defects found" O-1 to O-6): the operation-log loops that carry a local change to the server, their adders and
/// their retries.
final class OutboxFixesTests: StateSyncTestCase {
    private let userId: Int64 = 200

    private var user: PeerId {
        return StateSyncFixture.userPeerId(self.userId)
    }

    // MARK: - Helpers

    private func count(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    /// The queued entries of `tag` for `peerId`, oldest first.
    private func entries(_ tag: PeerOperationLogTag, peerId: PeerId) -> [QueuedEntry] {
        return self.fixture.transaction { transaction -> [QueuedEntry] in
            var result: [QueuedEntry] = []
            transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
                result.append(QueuedEntry(tagLocalIndex: entry.tagLocalIndex, contents: entry.contents))
                return true
            })
            return result
        } ?? []
    }

    private struct QueuedEntry {
        let tagLocalIndex: Int32
        let contents: PostboxCoding
    }

    /// `(threadId, maxId)` of the queued "mark all read" entries of `tag` for the user's chat.
    private func markAllReadEntries(_ tag: PeerOperationLogTag) -> [String] {
        return self.entries(tag, peerId: self.user).compactMap { entry -> String? in
            guard let operation = entry.contents as? SynchronizeMarkAllUnseenReactionsOperation else {
                return nil
            }
            return "\(operation.threadId.flatMap { "\($0)" } ?? "nil"):\(operation.maxId)"
        }
    }

    /// How many entries of `tag` are queued, over every peer.
    private func queued(_ tag: PeerOperationLogTag) -> Int {
        return self.fixture.wait(self.fixture.postbox.mergedOperationLogView(tag: tag, limit: 1000) |> take(1) |> map { $0.entries.count }) ?? -1
    }

    /// Runs an operation-log loop until the test ends.
    private func startLoop<T>(_ signal: Signal<T, NoError>) {
        let disposable = signal.start()
        self.addTeardownBlock {
            disposable.dispose()
        }
    }

    // MARK: - O-1: the reactions and poll-votes adders replace only the same thread's entry

    /// O-1: a second thread's "mark all reactions read" keeps the first thread's queued entry (it removed the peer's
    /// oldest entry whatever its thread), and a higher mark of the same thread replaces only that thread's entry.
    func testReactionsMarkAllReadKeepsAnotherThreadsEntry() {
        self.launchIdle()
        self.seedUserChat(self.userId)
        let user = self.user
        let tag = OperationLogTags.SynchronizeMarkAllUnseenReactions
        self.fixture.transaction { transaction -> Void in
            addSynchronizeMarkAllUnseenReactionsOperation(transaction: transaction, peerId: user, maxId: 10, threadId: 1)
            addSynchronizeMarkAllUnseenReactionsOperation(transaction: transaction, peerId: user, maxId: 20, threadId: 2)
        }
        XCTAssertEqual(self.markAllReadEntries(tag), ["1:10", "2:20"], "another thread's mark-read was lost")

        self.fixture.transaction { transaction -> Void in
            addSynchronizeMarkAllUnseenReactionsOperation(transaction: transaction, peerId: user, maxId: 15, threadId: 1)
            addSynchronizeMarkAllUnseenReactionsOperation(transaction: transaction, peerId: user, maxId: 5, threadId: 2)
        }
        XCTAssertEqual(self.markAllReadEntries(tag), ["2:20", "1:15"])
    }

    /// O-1: the same for poll votes (whose adder also looked for the peer's oldest entry only).
    func testPollVotesMarkAllReadKeepsAnotherThreadsEntry() {
        self.launchIdle()
        self.seedUserChat(self.userId)
        let user = self.user
        let tag = OperationLogTags.SynchronizeMarkAllUnseenPollVotes
        self.fixture.transaction { transaction -> Void in
            addSynchronizeMarkAllUnseenPollVotesOperation(transaction: transaction, peerId: user, maxId: 10, threadId: nil)
            addSynchronizeMarkAllUnseenPollVotesOperation(transaction: transaction, peerId: user, maxId: 20, threadId: 7)
        }
        XCTAssertEqual(self.markAllReadEntries(tag), ["nil:10", "7:20"], "another thread's mark-read was lost")

        self.fixture.transaction { transaction -> Void in
            addSynchronizeMarkAllUnseenPollVotesOperation(transaction: transaction, peerId: user, maxId: 30, threadId: 7)
        }
        XCTAssertEqual(self.markAllReadEntries(tag), ["nil:10", "7:30"])
    }

    // MARK: - O-2: the pinned saved-chats loop backs off instead of hanging

    private func startPinnedSavedChatsLoop() {
        self.startLoop(managedSynchronizePinnedChatsOperations(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager, tag: OperationLogTags.SynchronizePinnedSavedChats))
    }

    private func addPinnedSavedChatsOperation() {
        self.fixture.transaction { transaction -> Void in
            addSynchronizePinnedSavedChatsOperation(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId)
        }
    }

    /// O-2: a failed `messages.getPinnedSavedDialogs` is asked again with the backoff and the entry goes once it answers
    /// (any error hung the loop for good: `.never()`, the entry kept and nothing behind it run).
    func testPinnedSavedChatsAskAFailedRequestAgain() {
        self.launchIdle()
        let name = "messages.getPinnedSavedDialogs"
        self.server.on(name, .error(code: 500, text: "INTERNAL"))
        self.server.on(name, .result(Api.messages.SavedDialogs.savedDialogsNotModified(.init(count: 0))))
        self.addPinnedSavedChatsOperation()
        self.startPinnedSavedChatsLoop()

        self.fixture.eventually(timeout: 15.0) { self.queued(OperationLogTags.SynchronizePinnedSavedChats) == 0 }
        XCTAssertEqual(self.count(name), 2, "the failed request was not asked again: \(self.server.requestNames)")
    }

    /// O-2: a definite answer ends the operation (logged) and the next one runs.
    func testPinnedSavedChatsEndOnADefiniteAnswer() {
        self.launchIdle()
        let name = "messages.getPinnedSavedDialogs"
        self.server.on(name, .error(code: 400, text: "PEER_ID_INVALID"))
        self.addPinnedSavedChatsOperation()
        self.startPinnedSavedChatsLoop()

        self.fixture.eventually(timeout: 15.0) { self.queued(OperationLogTags.SynchronizePinnedSavedChats) == 0 }
        XCTAssertEqual(self.count(name), 1)
    }

    // MARK: - The pinned saved chats' sync applies the server's order (the truth-server plan's decision 7)

    /// The saved chats' pinned order as the app stores it (`getPeerPinnedThreads` of the account), as user ids.
    private func appPinnedSaved() -> [Int64] {
        return self.fixture.transaction { transaction -> [Int64] in
            return transaction.getPeerPinnedThreads(peerId: StateSyncFixture.accountPeerId).map { PeerId($0).id._internalGetInt64Value() }
        } ?? []
    }

    /// A `messages.getPinnedSavedDialogs` answer of `userIds`, each pinned, in order.
    private func pinnedSavedAnswer(_ userIds: [Int64]) -> Api.messages.SavedDialogs {
        return .savedDialogs(.init(dialogs: userIds.map { .savedDialog(.init(flags: 1 << 2, peer: .peerUser(.init(userId: $0)), topMessage: 1)) }, messages: [], chats: [], users: []))
    }

    /// Decision 7 (owner, 2026-11-03: "Fix the loop, both paths (Recommended)"): an order pinned elsewhere, its push lost,
    /// reaches the app at the next sync. The loop threw the server's answer away (`let _ = dialogs`).
    func testThePinnedSavedOrderMadeElsewhereReachesTheApp() {
        self.launchIdle()
        for id: Int64 in [201, 202] {
            self.seedUserChat(id)
        }
        self.server.on("messages.getPinnedSavedDialogs", .result(self.pinnedSavedAnswer([201, 202])))
        self.addPinnedSavedChatsOperation()
        self.startPinnedSavedChatsLoop()

        self.fixture.eventually(timeout: 15.0) { self.queued(OperationLogTags.SynchronizePinnedSavedChats) == 0 }
        XCTAssertEqual(self.appPinnedSaved(), [201, 202], "the server's pinned saved order never reached the app")
    }

    /// Decision 7: a local pin made since the entry's base is kept, merged over the server's order, and sent
    /// (`messages.reorderPinnedSavedDialogs`), as the root list's sync does (M6b).
    func testALocalPinnedSavedChangeIsMergedAndSent() {
        self.launchIdle()
        for id: Int64 in [201, 203] {
            self.seedUserChat(id)
        }
        self.server.on("messages.getPinnedSavedDialogs", .result(self.pinnedSavedAnswer([201])))
        self.server.on("messages.reorderPinnedSavedDialogs", .result(Api.Bool.boolTrue))
        // The entry's base is the list before the local pin, as a local change queues it.
        self.addPinnedSavedChatsOperation()
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerPinnedThreads(peerId: StateSyncFixture.accountPeerId, threadIds: [StateSyncFixture.userPeerId(203).toInt64()])
        }
        self.startPinnedSavedChatsLoop()

        self.fixture.eventually(timeout: 15.0) { self.queued(OperationLogTags.SynchronizePinnedSavedChats) == 0 }
        XCTAssertEqual(self.appPinnedSaved(), [203, 201])
        XCTAssertEqual(self.count("messages.reorderPinnedSavedDialogs"), 1, "the local pin was not sent: \(self.server.requestNames)")
    }

    /// Decision 7 (the truth server's pinned saved chats, the oracle's test): a local pin made while the app has not been
    /// told a pin made elsewhere (its push lost) keeps that pin on the server. The local change sent the app's whole list
    /// as the order (`reorderPinnedSavedDialogs` with `force`), which unpinned the other device's chat.
    func testALocalPinnedSavedChangeKeepsAPinMadeElsewhere() {
        self.launchIdle()
        for id: Int64 in [201, 203] {
            self.seedUserChat(id)
        }
        // The server has 203 pinned by another device; the app has nothing pinned.
        let serverPinned = Atomic<[Int64]>(value: [203])
        let answer = self.pinnedSavedAnswer
        self.server.always("messages.getPinnedSavedDialogs", { _ in
            return .result(answer(serverPinned.with { $0 }))
        })
        self.server.always("messages.reorderPinnedSavedDialogs", { request in
            if case let .reorderPinnedSavedDialogs(order) = decodeTruthRequest(name: "messages.reorderPinnedSavedDialogs", payload: request.payload) {
                let _ = serverPinned.swap(order.compactMap { peer -> Int64? in
                    if case let .user(userId) = peer {
                        return userId
                    }
                    return nil
                })
            }
            return .result(Api.Bool.boolTrue)
        })
        self.startPinnedSavedChatsLoop()
        let pin = _internal_setSavedChatsPinnedThreads(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, threadIds: [StateSyncFixture.userPeerId(201).toInt64()])
        |> `catch` { _ -> Signal<Never, NoError> in
            return .complete()
        }
        let _ = self.fixture.wait(pin |> map { _ in true } |> then(.single(true)), timeout: 10.0)

        self.fixture.eventually(timeout: 15.0) { self.queued(OperationLogTags.SynchronizePinnedSavedChats) == 0 }
        XCTAssertEqual(Set(serverPinned.with { $0 }), Set([201, 203]), "the other device's pin was undone: \(self.server.requestNames)")
        XCTAssertEqual(Set(self.appPinnedSaved()), Set([201, 203]))
    }

    // MARK: - O-3: the viewed-stories and peer-stories loops start an entry only once

    /// O-3: a view emission (here another peer's entry) does not start an entry already running again (every emission
    /// started every entry again, overwriting the old run without disposing it: duplicate requests).
    func testViewedStoriesStartARunningEntryOnlyOnce() {
        self.launchIdle()
        let first = self.seedUserChat(200)
        let second = self.seedUserChat(201)
        let name = "stories.readStories"
        self.server.always(name, { _ in .hold })
        self.startLoop(managedSynchronizeViewStoriesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))

        self.fixture.transaction { transaction -> Void in
            _internal_addSynchronizeViewStoriesOperation(peerId: first, storyId: 5, transaction: transaction)
        }
        XCTAssertTrue(self.server.waitForRequest(name, count: 1))
        self.fixture.transaction { transaction -> Void in
            _internal_addSynchronizeViewStoriesOperation(peerId: second, storyId: 7, transaction: transaction)
        }
        XCTAssertTrue(self.server.waitForRequest(name, count: 2))
        XCTAssertFalse(self.server.waitForRequest(name, count: 3, timeout: 1.0), "a running entry was started again: \(self.server.requestNames)")

        // A higher story of the first peer replaces its entry, and runs.
        self.fixture.transaction { transaction -> Void in
            _internal_addSynchronizeViewStoriesOperation(peerId: first, storyId: 6, transaction: transaction)
        }
        XCTAssertTrue(self.server.waitForRequest(name, count: 3))
        XCTAssertFalse(self.server.waitForRequest(name, count: 4, timeout: 1.0), "a running entry was started again: \(self.server.requestNames)")
    }

    /// O-3: the same for the peer-stories loop.
    func testPeerStoriesStartARunningEntryOnlyOnce() {
        self.launchIdle()
        let first = self.seedUserChat(200)
        let second = self.seedUserChat(201)
        let name = "stories.getPeerStories"
        self.server.always(name, { _ in .hold })
        self.startLoop(managedSynchronizePeerStoriesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))

        self.fixture.transaction { transaction -> Void in
            _internal_addSynchronizePeerStoriesOperation(peerId: first, transaction: transaction)
        }
        XCTAssertTrue(self.server.waitForRequest(name, count: 1))
        self.fixture.transaction { transaction -> Void in
            _internal_addSynchronizePeerStoriesOperation(peerId: second, transaction: transaction)
        }
        XCTAssertTrue(self.server.waitForRequest(name, count: 2))
        XCTAssertFalse(self.server.waitForRequest(name, count: 3, timeout: 1.0), "a running entry was started again: \(self.server.requestNames)")
    }

    // MARK: - O-4: chat-list filters move their stored base only with the calls that succeeded

    private func folder(_ id: Int32) -> ChatListFilter {
        return .filter(id: id, title: ChatFolderTitle(text: "F\(id)", entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: .contacts, excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
    }

    private func chatListFiltersState() -> ChatListFiltersState? {
        return self.fixture.transaction { transaction -> ChatListFiltersState in
            return _internal_currentChatListFiltersState(transaction: transaction)
        }
    }

    private func setChatListFiltersState(filters: [ChatListFilter], remoteFilters: [ChatListFilter], displayTags: Bool, remoteDisplayTags: Bool) {
        self.fixture.transaction { transaction -> Void in
            let _ = updateChatListFiltersState(transaction: transaction, { state in
                var state = state
                state.filters = filters
                state.remoteFilters = remoteFilters
                state.displayTags = displayTags
                state.remoteDisplayTags = remoteDisplayTags
                return state
            })
        }
    }

    private func dialogFiltersAnswer(tags: Bool) -> ScriptedAnswer {
        return .result(Api.messages.DialogFilters.dialogFilters(.init(flags: tags ? 1 : 0, filters: [])))
    }

    /// O-4: a folder whose `messages.updateDialogFilter` was refused stays out of the stored base, so the next sync sends
    /// it again (the base was set to the merged result whatever the calls answered: the next sync found nothing to send).
    func testAFailedFolderUpdateIsSentAgainByTheNextSync() {
        self.launchIdle()
        let folder = self.folder(2)
        self.setChatListFiltersState(filters: [folder], remoteFilters: [], displayTags: false, remoteDisplayTags: false)
        let dialogFilters = self.dialogFiltersAnswer(tags: false)
        self.server.always("messages.getDialogFilters", { _ in dialogFilters })
        self.server.always("messages.updateDialogFiltersOrder", { _ in .result(Api.Bool.boolTrue) })
        self.server.on("messages.updateDialogFilter", .error(code: 400, text: "FILTER_INCLUDE_EMPTY"))
        self.server.on("messages.updateDialogFilter", .result(Api.Bool.boolTrue))
        self.startLoop(managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId))

        XCTAssertTrue(self.server.waitForRequest("messages.updateDialogFiltersOrder"))
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeChatListFilters) == 0 }
        XCTAssertEqual(self.chatListFiltersState()?.filters, [folder])
        XCTAssertEqual(self.chatListFiltersState()?.remoteFilters, [], "the refused folder moved the stored base")

        self.fixture.transaction { transaction -> Void in
            requestChatListFiltersSync(transaction: transaction)
        }
        XCTAssertTrue(self.server.waitForRequest("messages.updateDialogFilter", count: 2), "the refused change was not sent again: \(self.server.requestNames)")
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeChatListFilters) == 0 && self.chatListFiltersState()?.remoteFilters == [folder] }
    }

    // MARK: - The folders' three-way merge (the truth server's chat folders, finding A)

    private func folder(_ id: Int32, title: String) -> ChatListFilter {
        return .filter(id: id, title: ChatFolderTitle(text: title, entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: .contacts, excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
    }

    /// The server's copy of `folder(id, title:)`.
    private func apiFolder(_ id: Int32, title: String) -> Api.DialogFilter {
        return .dialogFilter(.init(flags: 1 << 0, id: id, title: .textWithEntities(.init(text: title, entities: [])), emoticon: nil, color: nil, pinnedPeers: [], includePeers: [], excludePeers: []))
    }

    /// The folders' requests the sync sent, decoded.
    private func folderRequests() -> [TruthRequest] {
        return self.server.requests.filter { $0.name == "messages.updateDialogFilter" || $0.name == "messages.updateDialogFiltersOrder" }.map { decodeTruthRequest(name: $0.name, payload: $0.payload) }
    }

    /// The truth server's chat folders (decision 4), finding A; owner, 2026-11-04: "Three-way merge (Recommended)". A
    /// folder changed only elsewhere is kept while another folder's local change syncs: the sync sends the folder the app
    /// changed (its copy differs from the stored base), not the other one, whose stale copy reverted the change made
    /// elsewhere.
    func testAFolderChangedOnlyElsewhereIsKeptWhileAnotherSyncs() {
        self.launchIdle()
        let base = [self.folder(2, title: "A"), self.folder(3, title: "B")]
        self.setChatListFiltersState(filters: [self.folder(2, title: "A"), self.folder(3, title: "B local")], remoteFilters: base, displayTags: false, remoteDisplayTags: false)
        let server = Api.messages.DialogFilters.dialogFilters(.init(flags: 0, filters: [self.apiFolder(2, title: "A elsewhere"), self.apiFolder(3, title: "B")]))
        self.server.always("messages.getDialogFilters", { _ in .result(server) })
        self.server.always("messages.updateDialogFilter", { _ in .result(Api.Bool.boolTrue) })
        self.server.always("messages.updateDialogFiltersOrder", { _ in .result(Api.Bool.boolTrue) })
        self.startLoop(managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager))

        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeChatListFilters) == 0 && self.server.requestNames.contains("messages.getDialogFilters") }
        let expected = [self.folder(2, title: "A elsewhere"), self.folder(3, title: "B local")]
        XCTAssertEqual(self.folderRequests().compactMap { request -> Int32? in
            if case let .updateDialogFilter(id, _) = request {
                return id
            }
            return nil
        }, [3], "the sync sent a folder the app did not change: \(self.folderRequests())")
        XCTAssertEqual(self.chatListFiltersState()?.filters, expected)
        XCTAssertEqual(self.chatListFiltersState()?.remoteFilters, expected)
    }

    /// Finding A: an order changed elsewhere is kept while a folder's local change syncs (the merged order was the
    /// local one, sent over the server's); a local reorder is still sent, over the server's order with the folders it
    /// added kept.
    func testAnOrderChangedElsewhereIsKeptAndALocalOneSent() {
        self.launchIdle()
        let base = [self.folder(2, title: "A"), self.folder(3, title: "B"), self.folder(4, title: "C")]
        self.setChatListFiltersState(filters: [self.folder(2, title: "A"), self.folder(3, title: "B"), self.folder(4, title: "C local")], remoteFilters: base, displayTags: false, remoteDisplayTags: false)
        let server = Atomic<Api.messages.DialogFilters>(value: .dialogFilters(.init(flags: 0, filters: [self.apiFolder(4, title: "C"), self.apiFolder(3, title: "B"), self.apiFolder(2, title: "A")])))
        self.server.always("messages.getDialogFilters", { _ in .result(server.with { $0 }) })
        self.server.always("messages.updateDialogFilter", { _ in .result(Api.Bool.boolTrue) })
        self.server.always("messages.updateDialogFiltersOrder", { _ in .result(Api.Bool.boolTrue) })
        self.startLoop(managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager))

        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeChatListFilters) == 0 && self.server.requestNames.contains("messages.getDialogFilters") }
        XCTAssertFalse(self.folderRequests().contains(where: { if case .updateDialogFiltersOrder = $0 { return true } else { return false } }), "the sync sent its stale order: \(self.folderRequests())")
        let kept = [self.folder(4, title: "C local"), self.folder(3, title: "B"), self.folder(2, title: "A")]
        XCTAssertEqual(self.chatListFiltersState()?.filters, kept)
        XCTAssertEqual(self.chatListFiltersState()?.remoteFilters, kept)

        // A local reorder (A first) over a server that meanwhile added folder 5 last: A first, the rest in the server's
        // order, 5 kept.
        let _ = server.swap(.dialogFilters(.init(flags: 0, filters: [self.apiFolder(4, title: "C local"), self.apiFolder(3, title: "B"), self.apiFolder(2, title: "A"), self.apiFolder(5, title: "E")])))
        self.fixture.transaction { transaction -> Void in
            _internal_updateChatListFiltersInteractively(transaction: transaction, { filters in
                var filters = filters
                filters.insert(filters.removeLast(), at: 0)
                return filters
            })
        }
        self.fixture.eventually { self.folderRequests().contains(where: { if case .updateDialogFiltersOrder = $0 { return true } else { return false } }) && self.queued(OperationLogTags.SynchronizeChatListFilters) == 0 }
        XCTAssertEqual(self.folderRequests().last, .updateDialogFiltersOrder(order: [2, 4, 3, 5]))
        XCTAssertEqual(self.chatListFiltersState()?.filters.map { $0.id }, [2, 4, 3, 5])
    }

    /// Finding A: a folder the app made and moved first before the sync ran is a local reorder too (the order the
    /// folders both the local list and the base hold was unchanged, so the server's order, the new folder last, won).
    func testANewFolderMovedFirstKeepsItsPlace() {
        self.launchIdle()
        self.setChatListFiltersState(filters: [self.folder(200, title: "New"), self.folder(2, title: "A")], remoteFilters: [self.folder(2, title: "A")], displayTags: false, remoteDisplayTags: false)
        let server = Atomic<[Api.DialogFilter]>(value: [self.apiFolder(2, title: "A")])
        self.server.always("messages.getDialogFilters", { _ in .result(Api.messages.DialogFilters.dialogFilters(.init(flags: 0, filters: server.with { $0 }))) })
        self.server.always("messages.updateDialogFilter", { _ in
            let _ = server.modify { $0 + [self.apiFolder(200, title: "New")] }
            return .result(Api.Bool.boolTrue)
        })
        self.server.always("messages.updateDialogFiltersOrder", { _ in .result(Api.Bool.boolTrue) })
        self.startLoop(managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager))

        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeChatListFilters) == 0 && self.server.requestNames.contains("messages.getDialogFilters") }
        XCTAssertEqual(self.folderRequests().last, .updateDialogFiltersOrder(order: [200, 2]), "\(self.folderRequests())")
        XCTAssertEqual(self.chatListFiltersState()?.filters.map { $0.id }, [200, 2])
    }

    private func folderPush(_ update: Api.Update) -> Api.Updates {
        return StateSyncApi.updates([update], users: [], chats: [], date: self.baseDate + 5, seq: 0)
    }

    /// Finding P of the truth server's chat folders (owner, 2026-11-04: "Base per pushed item (Recommended)"): a pushed
    /// folder moves the stored base for that folder only, so the app's unsent changes (a new folder, an edit of another)
    /// stay differences the next sync sends; the base took the whole local list, so the next sync found nothing to send
    /// and took the server's, dropping them. A pushed folder the app changed itself (unsent) keeps the app's copy
    /// ("App's folder wins (Recommended)"); one it did not takes the pushed.
    func testAPushedFolderMovesTheBaseForThatFolderOnly() {
        self.launchIdle()
        self.setChatListFiltersState(filters: [self.folder(2, title: "A"), self.folder(3, title: "B local"), self.folder(200, title: "New")], remoteFilters: [self.folder(2, title: "A"), self.folder(3, title: "B")], displayTags: false, remoteDisplayTags: false)
        self.server.push(self.folderPush(.updateDialogFilter(.init(flags: 1 << 0, id: 2, filter: self.apiFolder(2, title: "A elsewhere")))))
        self.fixture.eventually { self.chatListFiltersState()?.filters.first == self.folder(2, title: "A elsewhere") }
        self.server.push(self.folderPush(.updateDialogFilter(.init(flags: 1 << 0, id: 3, filter: self.apiFolder(3, title: "B elsewhere")))))
        self.fixture.eventually { self.chatListFiltersState()?.remoteFilters?.contains(self.folder(3, title: "B elsewhere")) == true || self.chatListFiltersState()?.filters.contains(self.folder(3, title: "B elsewhere")) == true }
        XCTAssertEqual(self.chatListFiltersState()?.filters, [self.folder(2, title: "A elsewhere"), self.folder(3, title: "B local"), self.folder(200, title: "New")])
        XCTAssertEqual(self.chatListFiltersState()?.remoteFilters, [self.folder(2, title: "A elsewhere"), self.folder(3, title: "B elsewhere")], "the push moved the base for folders it did not carry")
    }

    /// Finding P: a pushed order moves the base's order; the app's unsent reorder stays the app's order (a difference the
    /// next sync sends), where the push put the pushed order over it, base and all.
    func testAPushedOrderKeepsAnUnsentLocalReorder() {
        self.launchIdle()
        let base = [self.folder(2, title: "A"), self.folder(3, title: "B"), self.folder(4, title: "C")]
        self.setChatListFiltersState(filters: [base[2], base[0], base[1]], remoteFilters: base, displayTags: false, remoteDisplayTags: false)
        self.server.push(self.folderPush(.updateDialogFilterOrder(.init(order: [3, 2, 4]))))
        self.fixture.eventually { self.chatListFiltersState()?.remoteFilters?.map { $0.id } == [3, 2, 4] || self.chatListFiltersState()?.filters.map { $0.id } == [3, 2, 4] }
        XCTAssertEqual(self.chatListFiltersState()?.filters.map { $0.id }, [4, 2, 3], "the push undid the app's unsent reorder")
        XCTAssertEqual(self.chatListFiltersState()?.remoteFilters?.map { $0.id }, [3, 2, 4])
    }

    /// Finding K (owner, 2026-11-04: "Store per answer (Recommended)"): each answered call of the folders' sync moves the
    /// stored base at once, so an app killed before the sync's end still knows the server holds what was answered; the
    /// base moved only in the sync's last transaction, so a kill in between lost it all (and a folder deleted elsewhere
    /// meanwhile was then sent again as new).
    func testAnAnsweredFolderCallMovesTheBaseBeforeTheSyncEnds() {
        self.launchIdle()
        self.setChatListFiltersState(filters: [self.folder(2, title: "A"), self.folder(200, title: "New")], remoteFilters: [self.folder(2, title: "A")], displayTags: false, remoteDisplayTags: false)
        let server = Api.messages.DialogFilters.dialogFilters(.init(flags: 0, filters: [self.apiFolder(2, title: "A")]))
        self.server.always("messages.getDialogFilters", { _ in .result(server) })
        self.server.always("messages.updateDialogFilter", { _ in .result(Api.Bool.boolTrue) })
        self.server.on("messages.updateDialogFiltersOrder", .hold)
        let loop = managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager).start()
        XCTAssertTrue(self.server.waitForRequest("messages.updateDialogFiltersOrder"), "\(self.server.requestNames)")
        // The app is killed with the reorder in flight.
        loop.dispose()
        self.drainOperationQueue()
        XCTAssertEqual(self.chatListFiltersState()?.remoteFilters?.map { $0.id }, [2, 200], "the answered update did not reach the base")
    }

    /// The folders' sync run once, as a loop runs an entry, with no loop that would cancel it.
    private func runChatListFiltersSync(completed: Atomic<Bool>) -> Disposable {
        let signal = self.fixture.transaction { transaction -> Signal<Never, NoError> in
            requestChatListFiltersSync(transaction: transaction)
            var operation: SynchronizeChatListFiltersOperation?
            transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeChatListFilters, { entry in
                operation = entry.contents as? SynchronizeChatListFiltersOperation
                return true
            })
            return synchronizeChatListFilters(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, operation: operation!, channelStates: .written)
        }
        return signal!.start(completed: {
            let _ = completed.swap(true)
        })
    }

    /// The truth server's chat folders, core seed 70 (owner, 2026-11-04: "Merge onto current (Recommended)"): a local
    /// change made while a sync is out is kept. The sync's writes stored its merge, made from the folders as they were
    /// when it read them, over the change (the loops cancel a running sync when a change queues another, but a sync whose
    /// answer arrived just before the change still wrote; core seed 70), and the sync the change queued then found
    /// nothing to send. Both of the sync's paths: the local folders were the base (the server's taken), or they differed
    /// (merged and sent).
    func testAFolderChangedWhileTheSyncIsOutIsKept() {
        self.launchIdle()
        let base = [self.folder(2, title: "A"), self.folder(3, title: "B")]
        let answer: ScriptedAnswer = .result(Api.messages.DialogFilters.dialogFilters(.init(flags: 0, filters: [self.apiFolder(2, title: "A"), self.apiFolder(3, title: "B")])))
        self.server.always("messages.updateDialogFilter", { _ in .result(Api.Bool.boolTrue) })
        self.server.always("messages.updateDialogFiltersOrder", { _ in .result(Api.Bool.boolTrue) })

        // The early path: the local folders are the base's when the sync reads them; the app renames A meanwhile.
        self.setChatListFiltersState(filters: base, remoteFilters: base, displayTags: false, remoteDisplayTags: false)
        self.server.on("messages.getDialogFilters", .hold)
        let earlyDone = Atomic<Bool>(value: false)
        let early = self.runChatListFiltersSync(completed: earlyDone)
        XCTAssertTrue(self.server.waitForRequest("messages.getDialogFilters"), "\(self.server.requestNames)")
        self.setChatListFiltersState(filters: [self.folder(2, title: "A local"), self.folder(3, title: "B")], remoteFilters: base, displayTags: false, remoteDisplayTags: false)
        XCTAssertTrue(self.server.release("messages.getDialogFilters", with: answer))
        self.fixture.eventually { earlyDone.with { $0 } }
        early.dispose()
        XCTAssertEqual(self.chatListFiltersState()?.filters, [self.folder(2, title: "A local"), self.folder(3, title: "B")], "the early path wrote the server's folders over a change made meanwhile")

        // The merge path: the local folders differ from the base when the sync reads them (B renamed); the app renames A
        // meanwhile.
        self.setChatListFiltersState(filters: [self.folder(2, title: "A"), self.folder(3, title: "B local")], remoteFilters: base, displayTags: false, remoteDisplayTags: false)
        self.server.on("messages.getDialogFilters", .hold)
        let mergedDone = Atomic<Bool>(value: false)
        let merged = self.runChatListFiltersSync(completed: mergedDone)
        XCTAssertTrue(self.server.waitForRequest("messages.getDialogFilters", count: 2), "\(self.server.requestNames)")
        self.setChatListFiltersState(filters: [self.folder(2, title: "A local"), self.folder(3, title: "B local")], remoteFilters: base, displayTags: false, remoteDisplayTags: false)
        XCTAssertTrue(self.server.release("messages.getDialogFilters", with: answer))
        self.fixture.eventually { mergedDone.with { $0 } }
        merged.dispose()
        XCTAssertEqual(self.chatListFiltersState()?.remoteFilters, [self.folder(2, title: "A"), self.folder(3, title: "B local")])
        XCTAssertEqual(self.chatListFiltersState()?.filters, [self.folder(2, title: "A local"), self.folder(3, title: "B local")], "the merge wrote over a change made meanwhile")
    }

    /// The truth server's chat folders, core seed 70 again (owner, 2026-11-04: "Store at answer (Recommended)"): as soon
    /// as getDialogFilters answers, the base holds every folder the merge keeps as the server has it (A, changed here
    /// and elsewhere alike, so no call is sent for it; C, changed only elsewhere) and the server's order the merge keeps,
    /// so an app killed before the sync's end does not read a later change back to the stale copy as no change. They
    /// reached the base only in the sync's last write.
    func testTheAnswerMovesTheBaseForTheFoldersKeptAsTheServersBeforeTheSyncEnds() {
        self.launchIdle()
        self.setChatListFiltersState(filters: [self.folder(2, title: "A new"), self.folder(4, title: "C"), self.folder(200, title: "New")], remoteFilters: [self.folder(2, title: "A"), self.folder(4, title: "C")], displayTags: false, remoteDisplayTags: false)
        let server = Api.messages.DialogFilters.dialogFilters(.init(flags: 0, filters: [self.apiFolder(4, title: "C elsewhere"), self.apiFolder(2, title: "A new")]))
        self.server.always("messages.getDialogFilters", { _ in .result(server) })
        self.server.on("messages.updateDialogFilter", .hold)
        let loop = managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager).start()
        XCTAssertTrue(self.server.waitForRequest("messages.updateDialogFilter"), "\(self.server.requestNames)")
        // The app is killed with the new folder's update in flight.
        loop.dispose()
        self.drainOperationQueue()
        XCTAssertEqual(self.chatListFiltersState()?.remoteFilters, [self.folder(4, title: "C elsewhere"), self.folder(2, title: "A new")], "the answer did not reach the base")
    }

    /// The answer's store moves the local folders with the base (the regression of 219b8b9be8, found by the truth runs):
    /// a folder made elsewhere that the answer put on the base, with the sync then killed before its last write, was
    /// read by the next sync as deleted here (the base had it, the local folders did not) and deleted on the server.
    func testAFolderMadeElsewhereSurvivesASyncKilledAfterTheAnswer() {
        self.launchIdle()
        self.setChatListFiltersState(filters: [self.folder(2, title: "A"), self.folder(200, title: "New")], remoteFilters: [self.folder(2, title: "A")], displayTags: false, remoteDisplayTags: false)
        let server = Api.messages.DialogFilters.dialogFilters(.init(flags: 0, filters: [self.apiFolder(2, title: "A"), self.apiFolder(5, title: "E")]))
        self.server.always("messages.getDialogFilters", { _ in .result(server) })
        self.server.on("messages.updateDialogFilter", .hold)
        let loop = managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager).start()
        XCTAssertTrue(self.server.waitForRequest("messages.updateDialogFilter"), "\(self.server.requestNames)")
        // Killed with the new folder's update in flight; the next launch syncs again.
        loop.dispose()
        self.drainOperationQueue()
        self.server.always("messages.updateDialogFilter", { _ in .result(Api.Bool.boolTrue) })
        self.server.always("messages.updateDialogFiltersOrder", { _ in .result(Api.Bool.boolTrue) })
        self.startLoop(managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager))
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeChatListFilters) == 0 && self.chatListFiltersState()?.remoteFilters?.contains(where: { $0.id == 200 }) == true }
        XCTAssertFalse(self.folderRequests().contains(.updateDialogFilter(id: 5, folder: nil)), "the folder made elsewhere was deleted: \(self.folderRequests())")
        XCTAssertEqual(self.chatListFiltersState()?.filters.map { $0.id }, [2, 5, 200])
    }

    /// O-4: a refused `messages.toggleDialogFilterTags` keeps the stored base's tags setting.
    func testAFailedTagsToggleKeepsTheStoredBase() {
        self.launchIdle()
        self.setChatListFiltersState(filters: [], remoteFilters: [], displayTags: true, remoteDisplayTags: false)
        let dialogFilters = self.dialogFiltersAnswer(tags: false)
        self.server.always("messages.getDialogFilters", { _ in dialogFilters })
        self.server.on("messages.toggleDialogFilterTags", .error(code: 403, text: "PREMIUM_ACCOUNT_REQUIRED"))
        self.startLoop(managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId))

        XCTAssertTrue(self.server.waitForRequest("messages.toggleDialogFilterTags"))
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeChatListFilters) == 0 }
        XCTAssertEqual(self.chatListFiltersState()?.displayTags, true)
        XCTAssertEqual(self.chatListFiltersState()?.remoteDisplayTags, false, "the refused toggle moved the stored base")
    }

    // MARK: - O-5: a failed sticker-pack fetch keeps the stored items

    /// O-5: a locally added pack whose `messages.getStickerSet` fails keeps its stored items (the failed fetch wrote an
    /// empty item list over them).
    func testAFailedStickerPackFetchKeepsTheStoredItems() {
        self.launchIdle()
        let packId = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 1)
        let info = StickerPackCollectionInfo(id: packId, flags: [], accessHash: 2, title: "Pack", shortName: "pack", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 7, count: 1)
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 10), partialReference: nil, resource: LocalFileMediaResource(fileId: 10), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        let item = StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 10), file: file, indexKeys: [])
        // The pack is added locally after the operation recorded the previous (empty) list, as installing one does.
        self.fixture.transaction { transaction -> Void in
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .stickers, content: .add([packId]), noDelay: true)
            transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: [(packId, info)])
            transaction.replaceItemCollectionItems(collectionId: packId, items: [item])
        }
        self.server.on("messages.getStickerSet", .error(code: 400, text: "STICKERSET_INVALID"))
        self.server.always("messages.getAllStickers", { _ in .result(Api.messages.AllStickers.allStickersNotModified) })
        self.server.always("messages.reorderStickerSets", { _ in .result(Api.Bool.boolTrue) })
        self.startLoop(managedSynchronizeInstalledStickerPacksOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers))

        XCTAssertTrue(self.server.waitForRequest("messages.getStickerSet"))
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeInstalledStickerPacks) == 0 }
        let items = self.fixture.transaction { transaction -> Int in
            return transaction.getItemCollectionItems(collectionId: packId).count
        }
        XCTAssertEqual(items, 1, "the failed fetch wrote an empty item list over the pack: \(self.server.requestNames)")
    }

    // MARK: - O-6: the loops retry a transient error and drop their entry only on a definite answer

    private func affectedMessages() -> ScriptedAnswer {
        return .result(Api.messages.AffectedMessages.affectedMessages(.init(pts: 100, ptsCount: 0)))
    }

    private func affectedHistory() -> ScriptedAnswer {
        return .result(Api.messages.AffectedHistory.affectedHistory(.init(pts: 100, ptsCount: 0, offset: 0)))
    }

    /// `name` fails with a transient error (500) and then answers `success`: the loop started by `startLoop` asks it
    /// again and its queued work (`isDone`) goes once it answers. Before O-6 the error dropped the entry after one request.
    private func assertTransientErrorIsAskedAgain(_ name: String, success: ScriptedAnswer, enqueue: @escaping (Transaction) -> Void, startLoop: () -> Void, isDone: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        self.server.on(name, .error(code: 500, text: "INTERNAL"))
        self.server.on(name, success)
        self.fixture.transaction { transaction -> Void in
            enqueue(transaction)
        }
        startLoop()
        XCTAssertTrue(self.server.waitForRequest(name, count: 2, timeout: 10.0), "the failed request was not asked again: \(self.server.requestNames)", file: file, line: line)
        self.fixture.eventually(file: file, line: line) { isDone() }
        XCTAssertEqual(self.count(name), 2, file: file, line: line)
    }

    private func launchWithUserChat() {
        self.launchIdle()
        self.seedUserChat(self.userId)
        self.fixture.storeMessage(peerId: self.user, id: 1, timestamp: self.baseDate + 1, authorId: self.user, text: "in 1")
    }

    func testConsumeMessageContentsAskATransientErrorAgain() {
        self.launchWithUserChat()
        let id = self.messageId(self.user, 1)
        self.assertTransientErrorIsAskedAgain("messages.readMessageContents", success: self.affectedMessages(), enqueue: { transaction in
            addSynchronizeConsumeMessageContentsOperation(transaction: transaction, messageIds: [id])
        }, startLoop: {
            self.startLoop(managedSynchronizeConsumeMessageContentOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        }, isDone: { self.queued(OperationLogTags.SynchronizeConsumeMessageContents) == 0 })
    }

    func testMarkAllMentionsReadAskATransientErrorAgain() {
        self.launchWithUserChat()
        let user = self.user
        self.assertTransientErrorIsAskedAgain("messages.readMentions", success: self.affectedHistory(), enqueue: { transaction in
            addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: transaction, peerId: user, maxId: 1, threadId: nil, counterVersion: nil)
        }, startLoop: {
            self.startLoop(managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        }, isDone: { self.queued(OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages) == 0 })
    }

    func testMarkAllReactionsReadAskATransientErrorAgain() {
        self.launchWithUserChat()
        let user = self.user
        self.assertTransientErrorIsAskedAgain("messages.readReactions", success: self.affectedHistory(), enqueue: { transaction in
            addSynchronizeMarkAllUnseenReactionsOperation(transaction: transaction, peerId: user, maxId: 1, threadId: nil)
        }, startLoop: {
            self.startLoop(managedSynchronizeMarkAllUnseenReactionsOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        }, isDone: { self.queued(OperationLogTags.SynchronizeMarkAllUnseenReactions) == 0 })
    }

    func testMarkAllPollVotesReadAskATransientErrorAgain() {
        self.launchWithUserChat()
        let user = self.user
        self.assertTransientErrorIsAskedAgain("messages.readPollVotes", success: self.affectedHistory(), enqueue: { transaction in
            addSynchronizeMarkAllUnseenPollVotesOperation(transaction: transaction, peerId: user, maxId: 1, threadId: nil)
        }, startLoop: {
            self.startLoop(managedSynchronizeMarkAllUnseenPollVotesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        }, isDone: { self.queued(OperationLogTags.SynchronizeMarkAllUnseenPollVotes) == 0 })
    }

    private func pendingAction(_ type: PendingMessageActionType, _ id: MessageId) -> Bool {
        return self.fixture.transaction { transaction -> Bool in
            return transaction.getPendingMessageAction(type: type, id: id) != nil
        } ?? true
    }

    func testConsumeActionsAskATransientErrorAgain() {
        self.launchWithUserChat()
        let id = self.messageId(self.user, 1)
        self.assertTransientErrorIsAskedAgain("messages.readMessageContents", success: self.affectedMessages(), enqueue: { transaction in
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id, action: ConsumePersonalMessageAction())
        }, startLoop: {
            self.startLoop(managedConsumePersonalMessagesActions(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        }, isDone: { !self.pendingAction(.consumeUnseenPersonalMessage, id) })
    }

    func testReadReactionActionsAskATransientErrorAgain() {
        self.launchWithUserChat()
        let id = self.messageId(self.user, 1)
        self.assertTransientErrorIsAskedAgain("messages.readMessageContents", success: self.affectedMessages(), enqueue: { transaction in
            transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: id, action: ReadReactionAction())
        }, startLoop: {
            self.startLoop(managedReadReactionOrPollVoteActions(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        }, isDone: { !self.pendingAction(.readReactionOrPollVote, id) })
    }

    func testCloudMessageDeletionAsksATransientErrorAgain() {
        self.launchWithUserChat()
        let user = self.user
        let id = self.messageId(self.user, 1)
        self.assertTransientErrorIsAskedAgain("messages.deleteMessages", success: self.affectedMessages(), enqueue: { transaction in
            cloudChatAddRemoveMessagesOperation(transaction: transaction, peerId: user, threadId: nil, messageIds: [id], type: .forEveryone)
        }, startLoop: {
            self.startLoop(managedCloudChatRemoveMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        }, isDone: { self.queued(OperationLogTags.CloudChatRemoveMessages) == 0 })
    }

    /// A definite answer drops the entry after one request (logged), as before.
    func testCloudMessageDeletionDropsADefinitelyRejectedEntry() {
        self.launchWithUserChat()
        let user = self.user
        let id = self.messageId(self.user, 1)
        self.server.on("messages.deleteMessages", .error(code: 400, text: "MESSAGE_DELETE_FORBIDDEN"))
        self.fixture.transaction { transaction -> Void in
            cloudChatAddRemoveMessagesOperation(transaction: transaction, peerId: user, threadId: nil, messageIds: [id], type: .forEveryone)
        }
        self.startLoop(managedCloudChatRemoveMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        self.fixture.eventually { self.queued(OperationLogTags.CloudChatRemoveMessages) == 0 }
        XCTAssertEqual(self.count("messages.deleteMessages"), 1)
    }

    func testDraftsAskATransientErrorAgain() {
        self.launchWithUserChat()
        let user = self.user
        self.assertTransientErrorIsAskedAgain("messages.saveDraft", success: .result(Api.Bool.boolTrue), enqueue: { transaction in
            addSynchronizeChatInputStateOperation(transaction: transaction, peerId: user, threadId: nil)
        }, startLoop: {
            self.startLoop(managedSynchronizeChatInputStateOperations(postbox: self.fixture.postbox, network: self.network, messageMediaPreuploadManager: MessageMediaPreuploadManager(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods()))
        }, isDone: { self.queued(OperationLogTags.SynchronizeChatInputStates) == 0 })
    }

    /// The drafts' sync reads the draft once, then sends it after its delay and on every retry (the truth server's drafts,
    /// core 114 and old 188 and 107: a recommended fix taken under the owner's standing instruction of 2026-11-05). A
    /// newer draft made elsewhere, stored meanwhile, must not be overwritten on the server by the retry's stale one: the
    /// retry is not sent when the stored draft is no longer the one the sync read.
    func testADraftRetriedAfterANewerOneArrivedIsNotSentStale() {
        self.launchWithUserChat()
        let user = self.user
        let baseDate = self.baseDate
        self.server.on("messages.saveDraft", .error(code: 500, text: "INTERNAL"))
        self.server.on("messages.saveDraft", .result(Api.Bool.boolTrue))
        self.fixture.transaction { transaction -> Void in
            _internal_updateChatInputState(transaction: transaction, peerId: user, threadId: nil, inputState: SynchronizeableChatInputState(replySubject: nil, text: "local", entities: [], timestamp: baseDate + 10, textSelection: nil, messageEffectId: nil, suggestedPost: nil))
            addSynchronizeChatInputStateOperation(transaction: transaction, peerId: user, threadId: nil)
        }
        self.startLoop(managedSynchronizeChatInputStateOperations(postbox: self.fixture.postbox, network: self.network, messageMediaPreuploadManager: MessageMediaPreuploadManager(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods()))
        XCTAssertTrue(self.server.waitForRequest("messages.saveDraft", count: 1, timeout: 10.0))
        // A newer draft made elsewhere arrives while the retry waits (as the replay stores `updateDraftMessage`).
        self.fixture.transaction { transaction -> Void in
            _internal_updateChatInputState(transaction: transaction, peerId: user, threadId: nil, inputState: SynchronizeableChatInputState(replySubject: nil, text: "remote", entities: [], timestamp: baseDate + 20, textSelection: nil, messageEffectId: nil, suggestedPost: nil))
        }
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeChatInputStates) == 0 }
        XCTAssertEqual(self.count("messages.saveDraft"), 1, "the retry sent the stale draft: \(self.server.requestNames)")
    }

    func testGroupedPeersAskATransientErrorAgain() {
        self.launchWithUserChat()
        let user = self.user
        self.assertTransientErrorIsAskedAgain("folders.editPeerFolders", success: .result(StateSyncApi.updates([], date: self.baseDate + 2, seq: 0)), enqueue: { transaction in
            _internal_updatePeerGroupIdInteractively(transaction: transaction, peerId: user, groupId: Namespaces.PeerGroup.archive)
        }, startLoop: {
            self.startLoop(managedSynchronizeGroupedPeersOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        }, isDone: { self.queued(OperationLogTags.SynchronizeGroupedPeers) == 0 })
    }

    /// The old path's grouped-peers loop sends its batches one at a time, in log order (the owner's "Fix old path", M6b):
    /// a chat archived and then unarchived while the archive's request is in flight waits for it, so the unarchive is
    /// the server's last word even when the archive is asked again after a transient error. Before, the second move
    /// began at once beside the first (old truth seed 2: the archive, answered but not yet removed when the app was
    /// killed, was sent again after the unarchive and won). The core path's outbox machine already sends in order.
    func testGroupedPeersSendASecondMoveOfAChatOnlyAfterTheFirst() {
        self.launchWithUserChat()
        let user = self.user
        let name = "folders.editPeerFolders"
        self.server.on(name, .hold)
        self.server.always(name, { _ in .result(StateSyncApi.updates([], date: self.baseDate + 2, seq: 0)) })
        self.fixture.transaction { transaction -> Void in
            _internal_updatePeerGroupIdInteractively(transaction: transaction, peerId: user, groupId: Namespaces.PeerGroup.archive)
        }
        self.startLoop(managedSynchronizeGroupedPeersOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        XCTAssertTrue(self.server.waitForRequest(name))
        self.fixture.transaction { transaction -> Void in
            _internal_updatePeerGroupIdInteractively(transaction: transaction, peerId: user, groupId: .root)
        }
        XCTAssertFalse(self.server.waitForRequest(name, count: 2, timeout: 1.0), "the unarchive was sent while the archive was in flight: \(self.server.requestNames)")
        XCTAssertTrue(self.server.release(name, with: .error(code: 500, text: "INTERNAL")))
        self.fixture.eventually(timeout: 10.0) { self.queued(OperationLogTags.SynchronizeGroupedPeers) == 0 }

        let payloads = self.fixture.transaction { transaction -> (archive: Data, unarchive: Data, both: Data)? in
            guard let inputPeer = transaction.getPeer(user).flatMap(apiInputPeer) else {
                return nil
            }
            let archive = Api.InputFolderPeer.inputFolderPeer(.init(peer: inputPeer, folderId: Namespaces.PeerGroup.archive.rawValue))
            let unarchive = Api.InputFolderPeer.inputFolderPeer(.init(peer: inputPeer, folderId: PeerGroupId.root.rawValue))
            return (
                Api.functions.folders.editPeerFolders(folderPeers: [archive]).1.makeData(),
                Api.functions.folders.editPeerFolders(folderPeers: [unarchive]).1.makeData(),
                Api.functions.folders.editPeerFolders(folderPeers: [archive, unarchive]).1.makeData()
            )
        } ?? nil
        guard let payloads else {
            XCTFail("no input peer for the user")
            return
        }
        let sent = self.server.requests.filter { $0.name == name }.map { request -> String in
            switch request.payload {
            case payloads.archive:
                return "archive"
            case payloads.unarchive:
                return "unarchive"
            case payloads.both:
                return "archive+unarchive"
            default:
                return "other"
            }
        }
        XCTAssertTrue(sent.last == "unarchive" || sent.last == "archive+unarchive", "the archive reached the server after the unarchive: \(sent)")
        XCTAssertFalse(sent.dropLast().contains { $0.hasSuffix("unarchive") }, "the unarchive was sent before the archive's last request: \(sent)")
    }

    func testViewedStoriesAskATransientErrorAgain() {
        self.launchWithUserChat()
        let user = self.user
        self.assertTransientErrorIsAskedAgain("stories.readStories", success: .result([Int32]()), enqueue: { transaction in
            _internal_addSynchronizeViewStoriesOperation(peerId: user, storyId: 5, transaction: transaction)
        }, startLoop: {
            self.startLoop(managedSynchronizeViewStoriesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        }, isDone: { self.queued(OperationLogTags.SynchronizeViewStories) == 0 })
    }

    // MARK: - O-6: pins and folders

    private func startPinnedChatsLoop() {
        self.startLoop(managedSynchronizePinnedChatsOperations(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager, tag: OperationLogTags.SynchronizePinnedChats))
    }

    private func pinnedDialogsAnswer() -> ScriptedAnswer {
        return .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)))
    }

    /// The user's chat pinned locally after the operation recorded the previous (empty) list, as pinning does.
    private func pinUserChatLocally() {
        let user = self.user
        self.fixture.transaction { transaction -> Void in
            addSynchronizePinnedChatsOperation(transaction: transaction, groupId: .root)
            transaction.setPinnedItemIds(groupId: .root, itemIds: [.peer(user)])
        }
    }

    /// Old seed 239's race at the core path's timing (owner, 2026-11-05: "Epoch guard, both (Recommended)"): an account
    /// reset reads the server's pinned chats (none) and its dialogs page is held; the app then pins the user's chat, and
    /// its sync's reorder succeeds at the first try, so the sync ends and its entry goes; the reset's page then comes and
    /// it writes its pinned list. The app keeps the pin the server now holds. Before, with no entry left to merge against,
    /// the reset wrote its stale (empty) list.
    func testAResetReadBeforeAFirstTryReorderKeepsTheAppsPin() {
        self.launchWithUserChat()
        let user = self.user
        self.server.on("messages.getDialogs", .hold)
        self.server.on("messages.getPinnedDialogs", self.pinnedDialogsAnswer())
        let reset = self.fixture.observe(_internal_resetAccountState(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, pts: 100) |> map { _ in true } |> then(.single(true)))
        XCTAssertTrue(self.server.waitForRequest("messages.getPinnedDialogs", count: 1, timeout: 10.0), "the reset never asked: \(self.server.requestNames)")
        let pinnedDialogs = self.pinnedDialogsAnswer()
        self.server.always("messages.getPinnedDialogs", { _ in pinnedDialogs })
        self.server.always("messages.reorderPinnedDialogs", { _ in .result(Api.Bool.boolTrue) })
        self.pinUserChatLocally()
        self.startPinnedChatsLoop()
        self.fixture.eventually(timeout: 15.0) { self.queued(OperationLogTags.SynchronizePinnedChats) == 0 && self.count("messages.reorderPinnedDialogs") == 1 }
        XCTAssertEqual(self.count("messages.reorderPinnedDialogs"), 1, "the reorder was not sent once: \(self.server.requestNames)")
        XCTAssertTrue(self.server.release("messages.getDialogs", with: .result(StateSyncApi.dialogs())))
        self.fixture.eventually(timeout: 10.0) { !reset.values.isEmpty }
        XCTAssertEqual(self.fixture.transaction { $0.getPinnedItemIds(groupId: .root) } ?? [], [.peer(user)], "the reset's pinned list, read before the reorder landed, dropped the app's pin")
    }

    /// O-6: a definite answer to `messages.getPinnedDialogs` ends the operation, logged (`retryRequestIfNotFrozen` asked
    /// every definite answer but FROZEN_METHOD_INVALID again for ever, so the entry never went).
    func testPinnedChatsEndOnADefiniteAnswer() {
        self.launchWithUserChat()
        let name = "messages.getPinnedDialogs"
        self.server.on(name, .error(code: 400, text: "FOLDER_ID_INVALID"))
        self.pinUserChatLocally()
        self.startPinnedChatsLoop()

        self.fixture.eventually(timeout: 15.0) { self.queued(OperationLogTags.SynchronizePinnedChats) == 0 }
        XCTAssertEqual(self.count(name), 1, "a definite answer was asked again: \(self.server.requestNames)")
    }

    /// O-6: the reorder that carries the local pins asks a transient error again.
    func testPinnedChatsReorderAsksATransientErrorAgain() {
        self.launchWithUserChat()
        let pinnedDialogs = self.pinnedDialogsAnswer()
        self.server.always("messages.getPinnedDialogs", { _ in pinnedDialogs })
        self.assertTransientErrorIsAskedAgain("messages.reorderPinnedDialogs", success: .result(Api.Bool.boolTrue), enqueue: { _ in
        }, startLoop: {
            self.pinUserChatLocally()
            self.startPinnedChatsLoop()
        }, isDone: { self.queued(OperationLogTags.SynchronizePinnedChats) == 0 })
    }

    /// O-6: the folders' sync asks a failed `messages.getDialogFilters` again (the error ended the sync and dropped the
    /// entry).
    func testChatListFiltersFetchAsksATransientErrorAgain() {
        self.launchIdle()
        self.setChatListFiltersState(filters: [], remoteFilters: [], displayTags: false, remoteDisplayTags: false)
        self.assertTransientErrorIsAskedAgain("messages.getDialogFilters", success: self.dialogFiltersAnswer(tags: false), enqueue: { _ in
        }, startLoop: {
            self.startLoop(managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId))
        }, isDone: { self.queued(OperationLogTags.SynchronizeChatListFilters) == 0 })
    }

    /// O-6: a folder update that fails with a transient error is asked again, and then moves the stored base.
    func testChatListFilterUpdateAsksATransientErrorAgain() {
        self.launchIdle()
        let folder = self.folder(2)
        self.setChatListFiltersState(filters: [folder], remoteFilters: [], displayTags: false, remoteDisplayTags: false)
        let dialogFilters = self.dialogFiltersAnswer(tags: false)
        self.server.always("messages.getDialogFilters", { _ in dialogFilters })
        self.server.always("messages.updateDialogFiltersOrder", { _ in .result(Api.Bool.boolTrue) })
        self.assertTransientErrorIsAskedAgain("messages.updateDialogFilter", success: .result(Api.Bool.boolTrue), enqueue: { _ in
        }, startLoop: {
            self.startLoop(managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId))
        }, isDone: { self.queued(OperationLogTags.SynchronizeChatListFilters) == 0 && self.chatListFiltersState()?.remoteFilters == [folder] })
    }

    // MARK: - O-6: stickers and GIFs

    /// O-6: a definite answer to `messages.getAllStickers` ends the installed packs' operation, logged
    /// (`retryRequestIfNotFrozen` asked it again for ever).
    func testInstalledStickerPacksEndOnADefiniteAnswer() {
        self.launchIdle()
        let name = "messages.getAllStickers"
        self.server.on(name, .error(code: 400, text: "HASH_INVALID"))
        self.fixture.transaction { transaction -> Void in
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .stickers, content: .sync, noDelay: true)
        }
        self.startLoop(managedSynchronizeInstalledStickerPacksOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers))

        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeInstalledStickerPacks) == 0 }
        XCTAssertEqual(self.count(name), 1, "a definite answer was asked again: \(self.server.requestNames)")
    }

    /// O-6: the reorder that carries a locally added pack asks a transient error again.
    func testInstalledStickerPacksReorderAsksATransientErrorAgain() {
        self.launchIdle()
        let packId = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 1)
        let info = StickerPackCollectionInfo(id: packId, flags: [], accessHash: 2, title: "Pack", shortName: "pack", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 7, count: 0)
        self.server.always("messages.getStickerSet", { _ in .error(code: 400, text: "STICKERSET_INVALID") })
        self.server.always("messages.getAllStickers", { _ in .result(Api.messages.AllStickers.allStickersNotModified) })
        self.assertTransientErrorIsAskedAgain("messages.reorderStickerSets", success: .result(Api.Bool.boolTrue), enqueue: { transaction in
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .stickers, content: .add([packId]), noDelay: true)
            transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: [(packId, info)])
        }, startLoop: {
            self.startLoop(managedSynchronizeInstalledStickerPacksOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers))
        }, isDone: { self.queued(OperationLogTags.SynchronizeInstalledStickerPacks) == 0 })
    }

    // MARK: - Truth server stickers (decision 6): a local change beside a running sync

    private func stickerPackId(_ id: Int64) -> ItemCollectionId {
        return ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: id)
    }

    private func apiStickerSet(_ id: Int64) -> Api.StickerSet {
        return .stickerSet(.init(flags: 0, installedDate: nil, id: id, accessHash: 1, title: "S\(id)", shortName: "s\(id)", thumbs: nil, thumbDcId: nil, thumbVersion: nil, thumbDocumentId: nil, count: 1, hash: Int32(id)))
    }

    /// The server's installed sticker sets, `ids` at first (a set's `getStickerSet` answers one document): installs put a
    /// set first, uninstalls and archives take it away, a reorder puts the sets it names first, as a server keeps them.
    private func scriptStickerServer(_ ids: [Int64], holdFirstAllStickers: Bool = false) {
        let installed = Atomic<[Int64]>(value: ids)
        if holdFirstAllStickers {
            self.server.on("messages.getAllStickers", .hold)
        }
        self.server.always("messages.getAllStickers", { _ in .result(Api.messages.AllStickers.allStickers(.init(hash: 0, sets: installed.with { $0 }.map(self.apiStickerSet)))) })
        self.server.always("messages.getStickerSet", { request in
            guard case let .getStickerSet(id) = decodeTruthRequest(name: "messages.getStickerSet", payload: request.payload) else {
                return .error(code: 400, text: "STICKERSET_INVALID")
            }
            let document: Api.Document = .document(.init(flags: 0, id: id * 100 + 1, accessHash: 1, fileReference: Buffer(), date: 1, mimeType: "application/x-tgsticker", size: 100, thumbs: nil, videoThumbs: nil, dcId: 1, attributes: [.documentAttributeSticker(.init(flags: 0, alt: "*", stickerset: .inputStickerSetID(.init(id: id, accessHash: 1)), maskCoords: nil))]))
            return .result(Api.messages.StickerSet.stickerSet(.init(set: self.apiStickerSet(id), packs: [], keywords: [], documents: [document])))
        })
        self.server.always("messages.installStickerSet", { request in
            if case let .installStickerSet(id, archived) = decodeTruthRequest(name: "messages.installStickerSet", payload: request.payload) {
                let _ = installed.modify { current in archived ? current.filter { $0 != id } : (current.contains(id) ? current : [id] + current) }
            }
            return .result(Api.messages.StickerSetInstallResult.stickerSetInstallResultSuccess)
        })
        self.server.always("messages.uninstallStickerSet", { request in
            if case let .uninstallStickerSet(id) = decodeTruthRequest(name: "messages.uninstallStickerSet", payload: request.payload) {
                let _ = installed.modify { $0.filter { $0 != id } }
            }
            return .result(Api.Bool.boolTrue)
        })
        self.server.always("messages.toggleStickerSets", { request in
            if case let .toggleStickerSets(toggled, uninstall, archive, _) = decodeTruthRequest(name: "messages.toggleStickerSets", payload: request.payload), uninstall || archive {
                let _ = installed.modify { $0.filter { !toggled.contains($0) } }
            }
            return .result(Api.Bool.boolTrue)
        })
        self.server.always("messages.reorderStickerSets", { request in
            if case let .reorderStickerSets(_, emoji, order) = decodeTruthRequest(name: "messages.reorderStickerSets", payload: request.payload), !emoji {
                let _ = installed.modify { current in
                    let named = order.filter { current.contains($0) }
                    return named + current.filter { !named.contains($0) }
                }
            }
            return .result(Api.Bool.boolTrue)
        })
        self.stickerServerSets = installed
    }

    /// The scripted server's installed sticker sets (`scriptStickerServer`).
    private var stickerServerSets: Atomic<[Int64]>?

    private func storedStickerSets() -> [Int64] {
        return self.fixture.transaction { transaction in
            return transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks).map { $0.0.id }
        } ?? []
    }

    /// The truth server's stickers (decision 6), smoke seed 5 on both paths: the first sync stores the server's sets
    /// [1, 2, 3], and the user uninstalls set 2 before that sync's entry has ended. The uninstall merges into the entry,
    /// whose base is the empty list from before the sync stored anything, so the next sync read set 2 as installed on the
    /// server and put it back. Owner, 2026-11-04: "Move base at store (Recommended)": the uninstall reaches the server.
    func testAnUninstallRightAfterTheFirstSyncStoredReachesTheServer() {
        self.launchIdle()
        self.scriptStickerServer([1, 2, 3])
        self.fixture.transaction { transaction -> Void in
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .stickers, content: .sync, noDelay: true)
        }
        let removed = Atomic<Bool>(value: false)
        guard let postbox = self.fixture.postbox else {
            return XCTFail("no postbox")
        }
        let key = PostboxViewKey.itemCollectionInfos(namespaces: [Namespaces.ItemCollection.CloudStickerPacks])
        let watcher = postbox.combinedView(keys: [key]).start(next: { view in
            let ids = (view.views[key] as? ItemCollectionInfosView)?.entriesByNamespace[Namespaces.ItemCollection.CloudStickerPacks]?.map { $0.id.id } ?? []
            if ids == [1, 2, 3] && !removed.swap(true) {
                // At once, inside the window between the sync's store and its entry's end.
                let _ = _internal_removeStickerPacksInteractively(postbox: postbox, ids: [ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 2)], option: .delete).start()
            }
        })
        self.addTeardownBlock {
            watcher.dispose()
        }
        self.startLoop(managedSynchronizeInstalledStickerPacksOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers))

        self.fixture.eventually { removed.with { $0 } && self.queued(OperationLogTags.SynchronizeInstalledStickerPacks) == 0 }
        let uninstalled = self.server.requestNames.contains("messages.uninstallStickerSet") || self.server.requestNames.contains("messages.toggleStickerSets")
        XCTAssertTrue(uninstalled, "the uninstall never reached the server: \(self.server.requestNames)")
        XCTAssertEqual(self.storedStickerSets(), [1, 3], "the uninstalled set came back: \(self.server.requestNames)")
    }

    /// The truth server's stickers (decision 6), old seed 38: the sync's `getAllStickers` is in flight when the user moves
    /// the last set first; the answer is the order the sync started from. The reorder must reach the server and stay.
    /// Owner, 2026-11-04: "Failing test, then report (Recommended)".
    func testAReorderWhileTheSyncIsOutIsSent() {
        self.launchIdle()
        let ids: [Int64] = [1, 2, 3]
        self.fixture.transaction { transaction -> Void in
            transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: ids.map { id in
                (self.stickerPackId(id), StickerPackCollectionInfo(apiSet: self.apiStickerSet(id), namespace: Namespaces.ItemCollection.CloudStickerPacks))
            })
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .stickers, content: .sync, noDelay: true)
        }
        self.scriptStickerServer(ids, holdFirstAllStickers: true)
        self.startLoop(managedSynchronizeInstalledStickerPacksOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers))
        XCTAssertTrue(self.server.waitForRequest("messages.getAllStickers"))
        self.fixture.eventually { self.server.heldNames.contains("messages.getAllStickers") }
        // The user moves the last set first, as TelegramEngine.Stickers.reorderStickerPacks writes it.
        self.fixture.transaction { transaction -> Void in
            var infos = transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks)
            infos.insert(infos.removeLast(), at: 0)
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .stickers, content: .sync, noDelay: false)
            transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: infos)
        }
        let _ = self.server.release("messages.getAllStickers", with: .result(Api.messages.AllStickers.allStickers(.init(hash: 0, sets: ids.map(self.apiStickerSet)))))

        self.fixture.eventually(timeout: 20.0) { self.queued(OperationLogTags.SynchronizeInstalledStickerPacks) == 0 }
        XCTAssertTrue(self.server.requestNames.contains("messages.reorderStickerSets"), "the reorder was never sent: \(self.server.requestNames)")
        XCTAssertEqual(self.storedStickerSets(), [3, 1, 2], "the reorder was undone: \(self.server.requestNames)")
    }

    /// The truth server's stickers (decision 6), core 11, 13, 99, 260: the user installs set 4, whose sync's
    /// `installStickerSet` is answered; before that sync stores anything (its reorder held), the user uninstalls 4, whose
    /// entry replaces the running one (the core outbox cancels it, the old path's loop disposes it). Its base was never
    /// told of the answered install, so the uninstall read as no change and set 4 stayed on the server and came back.
    /// Owner, 2026-11-04: "Store per answer (Recommended)": the uninstall reaches the server.
    func testAnUninstallAfterACancelledSyncsAnsweredInstallReachesTheServer() {
        self.launchIdle()
        let ids: [Int64] = [1, 2, 3]
        self.fixture.transaction { transaction -> Void in
            transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: ids.map { id in
                (self.stickerPackId(id), StickerPackCollectionInfo(apiSet: self.apiStickerSet(id), namespace: Namespaces.ItemCollection.CloudStickerPacks))
            })
        }
        guard let postbox = self.fixture.postbox else {
            return XCTFail("no postbox")
        }
        self.server.on("messages.reorderStickerSets", .hold)
        self.scriptStickerServer(ids)
        let info = StickerPackCollectionInfo(apiSet: self.apiStickerSet(4), namespace: Namespaces.ItemCollection.CloudStickerPacks)
        let _ = self.fixture.wait(_internal_addStickerPackInteractively(postbox: postbox, info: info, items: [], noDelay: true) |> map { _ in Void() }, timeout: 10.0)
        self.startLoop(managedSynchronizeInstalledStickerPacksOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers))
        XCTAssertTrue(self.server.waitForRequest("messages.installStickerSet"))
        self.fixture.eventually { self.server.heldNames.contains("messages.reorderStickerSets") }
        // The install landed; the sync that sent it has stored nothing yet.
        let _ = self.fixture.wait(_internal_removeStickerPacksInteractively(postbox: postbox, ids: [self.stickerPackId(4)], option: .delete) |> map { _ in Void() }, timeout: 10.0)
        let _ = self.server.release("messages.reorderStickerSets", with: .result(Api.Bool.boolTrue))

        self.fixture.eventually(timeout: 20.0) { self.queued(OperationLogTags.SynchronizeInstalledStickerPacks) == 0 }
        let uninstalled = self.server.requestNames.contains("messages.uninstallStickerSet") || self.server.requestNames.contains("messages.toggleStickerSets")
        XCTAssertTrue(uninstalled, "the uninstall never reached the server: \(self.server.requestNames)")
        XCTAssertEqual(self.storedStickerSets(), [1, 2, 3], "the uninstalled set came back: \(self.server.requestNames)")
        XCTAssertEqual(self.stickerServerSets?.with { $0 }, [1, 2, 3], "the server keeps the uninstalled set: \(self.server.requestNames)")
    }

    private func seedStickerSets(_ ids: [Int64]) {
        self.fixture.transaction { transaction -> Void in
            transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: ids.map { id in
                (self.stickerPackId(id), StickerPackCollectionInfo(apiSet: self.apiStickerSet(id), namespace: Namespaces.ItemCollection.CloudStickerPacks))
            })
        }
    }

    /// The truth server's stickers (decision 6), core 11, 13, 99, 198: the user installs set 4; the server applies the
    /// sync's `installStickerSet` but its answer is never handled (here the app is killed while it is out: its loop goes
    /// and starts again, as a relaunch; in the truth runs the core outbox cancelled the running sync, which it no longer
    /// does); the next sync's `getAllStickers` shows 4 on both sides, so it sends nothing for it, and the user uninstalls
    /// 4 before its store (its reorder held). The base never learned of 4, so the uninstall read as no change. Owner,
    /// 2026-11-04: "Store at answer (Recommended)": the uninstall reaches the server.
    func testAnUninstallAfterAnInstallAppliedWithoutItsAnswerReachesTheServer() {
        self.launchIdle()
        self.seedStickerSets([1, 2, 3])
        guard let postbox = self.fixture.postbox else {
            return XCTFail("no postbox")
        }
        self.scriptStickerServer([1, 2, 3])
        // The first install is applied and never answered.
        self.server.on("messages.installStickerSet", { _ in
            let _ = self.stickerServerSets?.modify { $0.contains(4) ? $0 : [4] + $0 }
            return .hold
        })
        let info = StickerPackCollectionInfo(apiSet: self.apiStickerSet(4), namespace: Namespaces.ItemCollection.CloudStickerPacks)
        let _ = self.fixture.wait(_internal_addStickerPackInteractively(postbox: postbox, info: info, items: [], noDelay: true) |> map { _ in Void() }, timeout: 10.0)
        let firstLoop = managedSynchronizeInstalledStickerPacksOperations(postbox: postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers).start()
        self.fixture.eventually { self.server.heldNames.contains("messages.installStickerSet") }
        // The app is killed with the install out; the next launch runs the entry again.
        firstLoop.dispose()
        self.server.dropHeld()
        self.server.on("messages.reorderStickerSets", .hold)
        self.startLoop(managedSynchronizeInstalledStickerPacksOperations(postbox: postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers))
        self.fixture.eventually(timeout: 15.0) { self.server.heldNames.contains("messages.reorderStickerSets") }
        // The second sync was answered [4, 1, 2, 3] and has stored nothing yet; the user uninstalls 4.
        let _ = self.fixture.wait(_internal_removeStickerPacksInteractively(postbox: postbox, ids: [self.stickerPackId(4)], option: .delete) |> map { _ in Void() }, timeout: 10.0)
        let _ = self.server.release("messages.reorderStickerSets", with: .result(Api.Bool.boolTrue))

        self.fixture.eventually(timeout: 20.0) { self.queued(OperationLogTags.SynchronizeInstalledStickerPacks) == 0 }
        XCTAssertEqual(self.stickerServerSets?.with { $0 }, [1, 2, 3], "the server keeps the uninstalled set: \(self.server.requestNames)")
        XCTAssertEqual(self.storedStickerSets(), [1, 2, 3], "the uninstalled set came back: \(self.server.requestNames)")
    }

    /// The folders' lesson (1b318b389e) for the installed sets: a merging sync stopped right after its answer (its
    /// install held, the entry replaced) leaves the next sync reading the difference as before. Another device installed
    /// set 5, the user set 4: both end on the server and here, and 5 is not read as uninstalled here.
    func testASyncStoppedRightAfterItsAnswerKeepsASetInstalledElsewhere() {
        self.launchIdle()
        self.seedStickerSets([1, 2, 3])
        guard let postbox = self.fixture.postbox else {
            return XCTFail("no postbox")
        }
        self.scriptStickerServer([5, 1, 2, 3])
        self.server.on("messages.installStickerSet", .hold)
        let info = StickerPackCollectionInfo(apiSet: self.apiStickerSet(4), namespace: Namespaces.ItemCollection.CloudStickerPacks)
        let _ = self.fixture.wait(_internal_addStickerPackInteractively(postbox: postbox, info: info, items: [], noDelay: true) |> map { _ in Void() }, timeout: 10.0)
        self.startLoop(managedSynchronizeInstalledStickerPacksOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers))
        self.fixture.eventually { self.server.heldNames.contains("messages.installStickerSet") }
        // Right after the answer: the running sync is replaced before any store.
        self.fixture.transaction { transaction -> Void in
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .stickers, content: .sync, noDelay: true)
        }
        let _ = self.server.release("messages.installStickerSet", with: .error(code: 500, text: "INTERNAL"))

        self.fixture.eventually(timeout: 20.0) { self.queued(OperationLogTags.SynchronizeInstalledStickerPacks) == 0 }
        XCTAssertFalse(self.server.requestNames.contains("messages.uninstallStickerSet") || self.server.requestNames.contains("messages.toggleStickerSets"), "a set installed elsewhere was uninstalled: \(self.server.requestNames)")
        XCTAssertEqual(Set(self.stickerServerSets?.with { $0 } ?? []), [1, 2, 3, 4, 5], "\(self.server.requestNames)")
        XCTAssertEqual(Set(self.storedStickerSets()), [1, 2, 3, 4, 5], "\(self.server.requestNames)")
    }

    /// The truth server's stickers (decision 6), core 198 and 13: the user installs set 4; the server applies the sync's
    /// `installStickerSet` while its answer is out, and the user archives 4 before it comes. The newer entry cancelled the
    /// running sync, so the answer was never handled; the next answer showed 4 on the server, in neither the app's sets
    /// nor the base, read as installed elsewhere, and 4 came back. Owner, 2026-11-04: "Don't cancel sent syncs
    /// (Recommended)": the core outbox lets the running sync end, and the archive reaches the server. Core path only (the
    /// old path stays as it is).
    func testAnArchiveWhileTheInstallIsOutReachesTheServer() throws {
        try XCTSkipIf(!StateSyncFixture.useLeanSyncCore, "the core outbox's rule; the old path stays as it is")
        self.launchIdle()
        self.seedStickerSets([1, 2, 3])
        guard let postbox = self.fixture.postbox else {
            return XCTFail("no postbox")
        }
        self.scriptStickerServer([1, 2, 3])
        // The install is applied at once and its answer held.
        self.server.on("messages.installStickerSet", { _ in
            let _ = self.stickerServerSets?.modify { $0.contains(4) ? $0 : [4] + $0 }
            return .hold
        })
        let info = StickerPackCollectionInfo(apiSet: self.apiStickerSet(4), namespace: Namespaces.ItemCollection.CloudStickerPacks)
        let _ = self.fixture.wait(_internal_addStickerPackInteractively(postbox: postbox, info: info, items: [], noDelay: true) |> map { _ in Void() }, timeout: 10.0)
        self.startLoop(managedSynchronizeInstalledStickerPacksOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers))
        self.fixture.eventually { self.server.heldNames.contains("messages.installStickerSet") }
        let _ = self.fixture.wait(_internal_removeStickerPacksInteractively(postbox: postbox, ids: [self.stickerPackId(4)], option: .archive) |> map { _ in Void() }, timeout: 10.0)
        let _ = self.server.release("messages.installStickerSet", with: .result(Api.messages.StickerSetInstallResult.stickerSetInstallResultSuccess))

        self.fixture.eventually(timeout: 20.0) { self.queued(OperationLogTags.SynchronizeInstalledStickerPacks) == 0 }
        XCTAssertEqual(self.stickerServerSets?.with { $0 }, [1, 2, 3], "the server keeps the archived set: \(self.server.requestNames)")
        XCTAssertEqual(self.storedStickerSets(), [1, 2, 3], "the archived set came back: \(self.server.requestNames)")
    }

    /// The installed sets' sync on the core path, the main session's review of a2a49297a3: a pending local install of set
    /// 4 whose `getAllStickers` is out when the sets are reordered by a writer that queues no entry (the replay's
    /// `updateStickerSetsOrder`, `.reorder`; the bubble-up of a sent message's packs). The run found the app's sets
    /// changed and ended as done, as if a newer entry followed; none did, so the install was never sent. On the old path
    /// the same shape restarted against the stale first read and asked `getAllStickers` again and again. Owner,
    /// 2026-11-05: "Fresh re-read, both (Recommended)": on both paths the install reaches the server, with no such loop.
    func testAPendingInstallSurvivesAReorderThatQueuesNoEntry() {
        self.launchIdle()
        self.seedStickerSets([1, 2, 3])
        guard let postbox = self.fixture.postbox else {
            return XCTFail("no postbox")
        }
        self.scriptStickerServer([1, 2, 3], holdFirstAllStickers: true)
        let info = StickerPackCollectionInfo(apiSet: self.apiStickerSet(4), namespace: Namespaces.ItemCollection.CloudStickerPacks)
        let _ = self.fixture.wait(_internal_addStickerPackInteractively(postbox: postbox, info: info, items: [], noDelay: true) |> map { _ in Void() }, timeout: 10.0)
        self.startLoop(managedSynchronizeInstalledStickerPacksOperations(postbox: postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers))
        self.fixture.eventually { self.server.heldNames.contains("messages.getAllStickers") }
        // A pushed order, applied as the replay's `.reorder` applies it: the same sets, another order, no entry.
        self.fixture.transaction { transaction -> Void in
            var infos = transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks)
            infos.append(infos.removeFirst())
            transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: infos)
        }
        let _ = self.server.release("messages.getAllStickers", with: .result(Api.messages.AllStickers.allStickers(.init(hash: 0, sets: [1, 2, 3].map(self.apiStickerSet)))))

        self.fixture.eventually(timeout: 20.0) { self.server.requestNames.contains("messages.installStickerSet") }
        self.fixture.eventually(timeout: 20.0) { self.queued(OperationLogTags.SynchronizeInstalledStickerPacks) == 0 }
        XCTAssertLessThanOrEqual(self.count("messages.getAllStickers"), 3, "the sync asked again and again: \(self.server.requestNames)")
        XCTAssertTrue(self.stickerServerSets?.with { $0.contains(4) } ?? false, "the install never reached the server: \(self.server.requestNames)")
        XCTAssertTrue(self.storedStickerSets().contains(4), "\(self.server.requestNames)")
    }

    func testFeaturedStickerPacksSeenAskATransientErrorAgain() {
        self.launchIdle()
        let packId = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 1)
        self.assertTransientErrorIsAskedAgain("messages.readFeaturedStickers", success: .result(Api.Bool.boolTrue), enqueue: { transaction in
            addSynchronizeMarkFeaturedStickerPacksAsSeenOperation(transaction: transaction, ids: [packId])
        }, startLoop: {
            self.startLoop(managedSynchronizeMarkFeaturedStickerPacksAsSeenOperations(postbox: self.fixture.postbox, network: self.network))
        }, isDone: { self.queued(OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen) == 0 })
    }

    func testSavedStickerRemovalAsksATransientErrorAgain() {
        self.launchIdle()
        // The removal queues a pull behind it.
        self.server.always("messages.getFavedStickers", { _ in .result(Api.messages.FavedStickers.favedStickersNotModified) })
        self.assertTransientErrorIsAskedAgain("messages.faveSticker", success: .result(Api.Bool.boolTrue), enqueue: { transaction in
            addSynchronizeSavedStickersOperation(transaction: transaction, operation: .remove(id: 10, accessHash: 11))
        }, startLoop: {
            self.startLoop(managedSynchronizeSavedStickersOperations(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, revalidationContext: MediaReferenceRevalidationContext()))
        }, isDone: { self.queued(OperationLogTags.SynchronizeSavedStickers) == 0 })
    }

    func testSavedGifRemovalAsksATransientErrorAgain() {
        self.launchIdle()
        self.server.always("messages.getSavedGifs", { _ in .result(Api.messages.SavedGifs.savedGifsNotModified) })
        self.assertTransientErrorIsAskedAgain("messages.saveGif", success: .result(Api.Bool.boolTrue), enqueue: { transaction in
            addSynchronizeSavedGifsOperation(transaction: transaction, operation: .remove(id: 10, accessHash: 11))
        }, startLoop: {
            self.startLoop(managedSynchronizeSavedGifsOperations(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, revalidationContext: MediaReferenceRevalidationContext()))
        }, isDone: { self.queued(OperationLogTags.SynchronizeSavedGifs) == 0 })
    }

    func testRecentStickersClearAsksATransientErrorAgain() {
        self.launchIdle()
        self.server.always("messages.getRecentStickers", { _ in .result(Api.messages.RecentStickers.recentStickersNotModified) })
        self.assertTransientErrorIsAskedAgain("messages.clearRecentStickers", success: .result(Api.Bool.boolTrue), enqueue: { transaction in
            addSynchronizeRecentlyUsedMediaOperation(transaction: transaction, category: .stickers, operation: .clear)
        }, startLoop: {
            self.startLoop(managedSynchronizeRecentlyUsedMediaOperations(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, category: .stickers, revalidationContext: MediaReferenceRevalidationContext()))
        }, isDone: { self.queued(OperationLogTags.SynchronizeRecentlyUsedStickers) == 0 })
    }

    // MARK: - O-6: the pull loops and the app log

    /// O-6: a definite answer to `messages.getEmojiKeywords` (a bad language code) ends the operation, logged
    /// (`retryRequest` asked it again for ever).
    func testEmojiKeywordsEndOnADefiniteAnswer() {
        self.launchIdle()
        let name = "messages.getEmojiKeywords"
        self.server.on(name, .error(code: 400, text: "LANG_CODE_INVALID"))
        self.fixture.transaction { transaction -> Void in
            addSynchronizeEmojiKeywordsOperation(transaction: transaction, inputLanguageCode: "xx", languageCode: nil, fromVersion: nil)
        }
        self.startLoop(managedSynchronizeEmojiKeywordsOperations(postbox: self.fixture.postbox, network: self.network))

        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeEmojiKeywords) == 0 }
        XCTAssertEqual(self.count(name), 1, "a definite answer was asked again: \(self.server.requestNames)")
    }

    /// O-6: the localization pull asks a failed `langpack.getDifference` again (any error went to a full download).
    func testLocalizationUpdatesAskATransientErrorAgain() {
        self.launchIdle()
        self.assertTransientErrorIsAskedAgain("langpack.getDifference", success: .result(Api.LangPackDifference.langPackDifference(.init(langCode: "en", fromVersion: 0, version: 1, strings: []))), enqueue: { transaction in
            addSynchronizeLocalizationUpdatesOperation(transaction: transaction)
        }, startLoop: {
            self.startLoop(managedLocalizationUpdatesOperations(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, network: self.network))
        }, isDone: { self.queued(OperationLogTags.SynchronizeLocalizationUpdates) == 0 })
    }

    /// O-6: the peer-stories pull asks a failed `stories.getPeerStories` again (the error ended the poll).
    func testPeerStoriesAskATransientErrorAgain() {
        self.launchWithUserChat()
        let user = self.user
        let answer = Api.stories.PeerStories.peerStories(.init(stories: .peerStories(.init(flags: 0, peer: StateSyncApi.peerUser(self.userId), maxReadId: nil, stories: [])), chats: [], users: []))
        self.assertTransientErrorIsAskedAgain("stories.getPeerStories", success: .result(answer), enqueue: { transaction in
            _internal_addSynchronizePeerStoriesOperation(peerId: user, transaction: transaction)
        }, startLoop: {
            self.startLoop(managedSynchronizePeerStoriesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        }, isDone: { self.queued(OperationLogTags.SynchronizePeerStories) == 0 })
    }

    /// O-6: a batch of app log events whose `help.saveAppLog` fails with a transient error is sent again (it was dropped).
    func testAppLogEventsAskATransientErrorAgain() {
        self.launchIdle()
        let name = "help.saveAppLog"
        self.server.on(name, .error(code: 500, text: "INTERNAL"))
        self.server.on(name, .result(Api.Bool.boolTrue))
        let events: [Api.InputAppEvent] = [.inputAppEvent(.init(time: 1.0, type: "test", peer: 0, data: .jsonNull))]
        let ended = self.fixture.wait(sendAppLogEvents(network: self.network, events: events) |> then(Signal<Void, NoError>.single(Void())))
        XCTAssertNotNil(ended, "the batch never ended")
        XCTAssertEqual(self.count(name), 2, "the failed batch was not sent again: \(self.server.requestNames)")
    }

    // MARK: - Launch sync time, Part 4c: a folder pull is marked in its stored entry

    private func storedFolderKinds(_ transaction: Transaction) -> [Bool] {
        var kinds: [Bool] = []
        transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeChatListFilters, { entry in
            if let operation = entry.contents as? SynchronizeChatListFiltersOperation {
                kinds.append(operation.isPull)
            }
            return true
        })
        return kinds
    }

    /// An edit's sync over a stored pull makes the one entry an edit; a pull over a stored edit leaves it an edit.
    func testAFolderEditOverAPullIsAnEdit() {
        let kinds = self.fixture.transaction { transaction -> [[Bool]] in
            requestChatListFiltersSync(transaction: transaction, isPull: true)
            let pull = self.storedFolderKinds(transaction)
            requestChatListFiltersSync(transaction: transaction)
            let edit = self.storedFolderKinds(transaction)
            requestChatListFiltersSync(transaction: transaction, isPull: true)
            return [pull, edit, self.storedFolderKinds(transaction)]
        }
        XCTAssertEqual(kinds, [[true], [false], [false]])
    }

    /// An edit's entry is encoded as before Part 4c (no `pl` key), so an older build reads both; an entry without the key
    /// (every one an older build wrote) decodes as an edit.
    func testAFolderOperationWithoutTheKeyDecodesAsAnEdit() {
        let operations = self.fixture.transaction { transaction -> [SynchronizeChatListFiltersOperation] in
            var result: [SynchronizeChatListFiltersOperation] = []
            for isPull in [false, true] {
                requestChatListFiltersSync(transaction: transaction, isPull: isPull)
                transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeChatListFilters, { entry in
                    if let operation = entry.contents as? SynchronizeChatListFiltersOperation {
                        result.append(operation)
                    }
                    return false
                })
                transaction.operationLogRemoveAllEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeChatListFilters)
            }
            return result
        } ?? []
        XCTAssertEqual(operations.count, 2)
        for (operation, isPull) in zip(operations, [false, true]) {
            let encoder = PostboxEncoder()
            operation.encode(encoder)
            let data = encoder.makeData()
            let decoder = PostboxDecoder(buffer: MemoryBuffer(data: data))
            XCTAssertEqual(decoder.decodeOptionalInt32ForKey("pl"), isPull ? 1 : nil, "the key only on a pull")
            XCTAssertEqual(SynchronizeChatListFiltersOperation(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data))).isPull, isPull)
        }
    }
}
