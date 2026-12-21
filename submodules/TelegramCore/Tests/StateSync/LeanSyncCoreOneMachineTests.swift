import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The one machine's host (`ios_lean_sync_core` 2, `SyncCoreHost2`; the one machine's phase B): on
/// `TelegramCoreTestsOneMachine` every StateSync suite runs on it, as on `TelegramCoreTestsLeanSyncCore` they run on
/// `SyncCoreHost`. These are its own: that it is the host there, and scenarios whose request log must be the core
/// path's (`assertSameRequestLog`).
final class LeanSyncCoreOneMachineTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the one machine's tests run on the core targets")
        try super.setUpWithError()
        self.scriptServer()
    }

    /// What every scenario's server answers (a first launch's batch asks for the account's folders too).
    private func scriptServer() {
        self.server.always(Name.getDialogFilters, { _ in .result(StateSyncApi.dialogFilters()) })
    }

    /// On the one machine's target the managers the tests build run the one machine's host, the app's and the
    /// notification extension's alike (the plan's Review Focus 1: a target that ran the old path or `SyncCoreHost`
    /// would pass every test and test nothing).
    func testTheHostIsTheOneMachine() throws {
        try XCTSkipUnless(StateSyncFixture.variant == .oneMachine, "the one machine's target only")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        XCTAssertEqual(self.stateManager.syncCoreHostName(), "SyncCoreHost2")
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)
        XCTAssertEqual(self.stateManager.syncCoreExtensionHostName(), "SyncCoreHost2")
    }

    /// The launch's poll (`LeanSyncCoreHostTests.testLaunchPollsOnceAndGoesIdle`'s script) on both cores.
    func testLaunchPollsOnceOnBothCores() {
        self.assertSameRequestLog {
            self.fixture.seedAccount(state: self.state(pts: 100))
            self.makeStateManager()
            self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
            self.fixture.resetStateManager()
            self.isUpdating.wait { $0.last == false }
            self.drainOperationQueue()
        }
    }

    /// An outbox change before the first state waits for it, then is sent
    /// (`LeanSyncCoreHostTests.testAnOutboxChangeBeforeTheFirstStateIsSentAfterIt`'s script; the start gate, Task 4).
    func testAnOutboxChangeBeforeTheFirstStateOnBothCores() {
        let readMessageContents = "messages.readMessageContents"
        self.assertSameRequestLog {
            let user = self.seedUserChat(200)
            self.fixture.storeMessage(peerId: user, id: 1, timestamp: self.baseDate, authorId: user, text: "in 1")
            self.fixture.seedAccount(state: nil)
            self.server.on(Name.getState, .result(StateSyncApi.state(pts: 300, qts: 7, date: self.baseDate, seq: 20)))
            self.server.on(Name.getDialogs, .hold)
            self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
            self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 5, seq: 20)) })
            self.server.always(readMessageContents, { _ in .result(Api.messages.AffectedMessages.affectedMessages(.init(pts: 300, ptsCount: 0))) })
            self.makeStateManager()
            self.fixture.resetStateManager()
            let loop = managedSynchronizeConsumeMessageContentOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager).start()
            let _ = self.fixture.transaction { transaction -> Void in
                addSynchronizeConsumeMessageContentsOperation(transaction: transaction, messageIds: [self.messageId(user, 1)])
            }
            XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
            self.managerQueueRoundTrip()
            Thread.sleep(forTimeInterval: 0.3)
            XCTAssertFalse(self.server.requestNames.contains(readMessageContents), "sent before the first state: \(self.server.requestNames)")
            let page = StateSyncApi.dialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 1)],
                messages: [StateSyncApi.privateMessage(id: 1, peerUserId: 200, fromUserId: 200, date: self.baseDate)],
                users: [StateSyncApi.user(id: 200)])
            XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(page)))
            XCTAssertTrue(self.server.waitForRequest(readMessageContents), "the change was dropped: \(self.server.requestNames)")
            self.isUpdating.wait { $0.last == false }
            self.drainOperationQueue()
            loop.dispose()
        }
    }

    /// A channel too long in a difference, its reset still running when the chain ends (the chain's end taken, then
    /// the reset settling: `chainEnded`, `channelResetsEnded`; Task 5), on both cores
    /// (`ChannelSyncCharacterizationTests.testChannelTooLongInDifferenceResetsChannelAfterTheDifference`'s script).
    func testAChannelResetPastTheChainsEndOnBothCores() {
        self.assertSameRequestLog {
            let _ = self.seedChannel(302, pts: 50, storedMessageId: 10)
            self.fixture.seedAccount(state: self.state(pts: 100))
            self.makeStateManager()
            self.server.on(Name.getDifference, .result(StateSyncApi.difference(
                otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60)],
                chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
                state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
            )))
            self.server.on(Name.getPeerDialogs, .hold)
            self.fixture.resetStateManager()
            XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
            self.drainOperationQueue()
            XCTAssertEqual(self.isUpdating.values, [true], "the chain ended while its reset still ran")
            XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(StateSyncApi.peerDialogs(
                dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(302), topMessage: 15, pts: 60)],
                messages: [StateSyncApi.channelPost(id: 15, channelId: 302, date: self.baseDate + 3)],
                chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
                state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
            ))))
            self.isUpdating.wait { $0 == [true, false] }
            self.drainOperationQueue()
        }
    }

    /// The final review's I2 (the plan's Review Focus 2): a release's re-feeds, on both cores. A preload hole, a
    /// read-state validation and a saved GIFs pull, fed while the launch's catch-up holds background work, go out at
    /// the chain's end in the release's order (history, then the validation, then the pull), each through the feed-time
    /// rules again. The validation's `getPeerDialogs` goes out only after its `getHistory` is answered, so it lands
    /// before or after the pull's `getSavedGifs` by timing alone, on either core (after the pull once in 30 runs on the
    /// one machine, and in one run of the core path in a 20-run loop): it is compared by count; the validation's start,
    /// its `getHistory`, keeps its place before the pull.
    func testAReleasesWantsGoOutInOrderOnBothCores() {
        let getSavedGifs = "messages.getSavedGifs"
        let getHistory = "messages.getHistory"
        self.assertSameRequestLog(unordered: [Name.getPeerDialogs]) {
            let preloaded = self.seedUserChat(500)
            self.fixture.transaction { transaction -> Void in
                transaction.addHole(peerId: preloaded, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere,
                    range: 1 ... (Int32.max - 1))
            }
            let validated = self.seedUserChat(230)
            for id: Int32 in 1 ... 3 {
                self.fixture.storeMessage(peerId: validated, id: id, timestamp: self.baseDate + id, authorId: validated, text: "in \(id)")
            }
            self.fixture.removeAllHoles(peerId: validated)
            self.fixture.seedReadState(peerId: validated, maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 3, count: 3)
            self.fixture.seedAccount(state: self.state(pts: 100))
            self.makeStateManager()
            self.server.onWorker(getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
            self.server.always(getHistory, { _ in .result(StateSyncApi.messages([self.incomingMessage(3, from: 230, date: self.baseDate + 3)])) })
            self.server.always(Name.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(230), topMessage: 3, readInboxMaxId: 1, unreadCount: 2)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
            self.server.always(getSavedGifs, { _ in .result(Api.messages.SavedGifs.savedGifsNotModified) })
            self.fixture.transaction { transaction -> Void in
                transaction.setNeedsIncomingReadStateSynchronization(validated)
                addSynchronizeSavedGifsOperation(transaction: transaction, operation: .sync)
            }
            let readStates = managedSynchronizePeerReadStates(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start()
            let savedGifs = managedSynchronizeSavedGifsOperations(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, revalidationContext: MediaReferenceRevalidationContext(), stateManager: self.stateManager).start()
            Thread.sleep(forTimeInterval: 0.3)
            self.managerQueueRoundTrip()
            self.server.on(Name.getDifference, .hold)
            self.fixture.resetStateManager()
            XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
            let top = MessageId(peerId: preloaded, namespace: Namespaces.Message.Cloud, id: Int32.max - 1)
            let bottom = MessageId(peerId: preloaded, namespace: Namespaces.Message.Cloud, id: 1)
            self.stateManager.showPreloadHoles([MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: preloaded, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: top, end: bottom), space: .everywhere, count: 60, userId: nil)])
            self.managerQueueRoundTrip()
            self.server.flush()
            XCTAssertEqual(self.server.workerRequests.count, 0, "the preload fill went during the catch-up")
            XCTAssertFalse(self.server.requestNames.contains(Name.getPeerDialogs), "the validation went during the catch-up")
            XCTAssertFalse(self.server.requestNames.contains(getSavedGifs), "the pull went during the catch-up")
            XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
            XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs), "the validation at the release")
            XCTAssertTrue(self.server.waitForRequest(getSavedGifs), "the pull at the release")
            self.fixture.eventually(timeout: 5.0) {
                return self.fixture.message(self.messageId(preloaded, 10)) != nil
            }
            self.isUpdating.wait { $0.last == false }
            self.drainOperationQueue()
            self.stateManager.showPreloadHoles([])
            readStates.dispose()
            savedGifs.dispose()
        }
    }

    /// The final review's I2: the idle's outbox entries, on both cores. An installed packs' `.sync` stored before the
    /// launch waits until the account is idle, then goes out
    /// (`LeanSyncCoreOutboxTests.testAnInstalledEntryStoredBeforeTheLaunchWaitsForTheIdle`'s script).
    func testAnInstalledEntryWaitsForTheIdleOnBothCores() {
        let getAllStickers = "messages.getAllStickers"
        self.assertSameRequestLog {
            self.fixture.seedAccount(state: self.state(pts: 100))
            self.makeStateManager()
            self.server.always(getAllStickers, { _ in .result(Api.messages.AllStickers.allStickersNotModified) })
            self.fixture.transaction { transaction -> Void in
                addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .stickers, content: .sync, noDelay: false)
            }
            let loop = managedSynchronizeInstalledStickerPacksOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, namespace: .stickers).start()
            Thread.sleep(forTimeInterval: 0.3)
            self.managerQueueRoundTrip()
            self.server.on(Name.getDifference, .hold)
            self.fixture.resetStateManager()
            XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
            XCTAssertFalse(self.server.waitForRequest(getAllStickers, timeout: 1.0), "sent while the launch catches up")
            XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
            XCTAssertTrue(self.server.waitForRequest(getAllStickers), "not sent once the account is idle")
            self.isUpdating.wait { $0.last == false }
            self.drainOperationQueue()
            loop.dispose()
        }
    }

    /// A first launch releases its hold (the plan's Review Focus 5): the launch holds background work from its start,
    /// before the priority machine's own hold with its cap, so a preload shown during the first launch's batch must be
    /// fetched once the batch has answered, within the cap (400 ms here) and 3 s. On both core targets: a failure on
    /// `TelegramCoreTestsLeanSyncCore` is today's host's (the owner's O9).
    func testAFirstLaunchReleasesItsHold() {
        let savedCap = SyncCoreHost.priorityCapMillis
        SyncCoreHost.priorityCapMillis = 400
        defer {
            SyncCoreHost.priorityCapMillis = savedCap
        }
        let getHistory = "messages.getHistory"
        let peerId = self.seedUserChat(500)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        self.fixture.seedAccount(state: nil)
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 300, qts: 7, date: self.baseDate, seq: 20)))
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 5, seq: 20)) })
        self.server.onWorker(getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
        self.makeStateManager()
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        let top = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max - 1)
        let bottom = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
        let preload = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: top, end: bottom), space: .everywhere, count: 60, userId: nil)
        self.stateManager.showPreloadHoles([preload])
        self.managerQueueRoundTrip()
        XCTAssertTrue(self.server.workerRequests.isEmpty, "the preload fill went during the first launch's batch")
        let page = StateSyncApi.dialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(500), topMessage: 10)],
            messages: [StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate)],
            users: [StateSyncApi.user(id: 500)])
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(page)))
        self.fixture.eventually(timeout: 3.4) {
            return self.server.workerRequests.contains(where: { $0.name == getHistory })
        }
        self.stateManager.showPreloadHoles([])
        self.drainOperationQueue()
    }

    // MARK: - The step's clocks (Task 8)

    /// The priority cap counts connected time once it started (R2): armed online, it stands still while the network is
    /// away and runs on at the connection. A hold of 400 ms, 100 ms of it connected, then a second offline: no release;
    /// connected again, the release within a second.
    func testACapArmedOnlineDoesNotRunOffline() throws {
        try XCTSkipUnless(StateSyncFixture.variant == .oneMachine, "the one machine's clocks")
        let getHistory = "messages.getHistory"
        let savedCap = SyncCoreHost.priorityCapMillis
        SyncCoreHost.priorityCapMillis = 400
        defer {
            SyncCoreHost.priorityCapMillis = savedCap
        }
        let peerId = self.seedUserChat(500)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.server.onWorker(getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        let top = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max - 1)
        let bottom = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
        self.stateManager.showPreloadHoles([MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: top, end: bottom), space: .everywhere, count: 60, userId: nil)])
        Thread.sleep(forTimeInterval: 0.1)
        self.server.setConnected(false)
        Thread.sleep(forTimeInterval: 1.0)
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.server.workerRequests.count, 0, "the cap ran offline")
        XCTAssertEqual(self.fixture.wait(self.stateManager.priorityProbe())?.capReleases, 0)

        self.server.setConnected(true)
        self.fixture.eventually(timeout: 1.0) {
            return self.server.workerRequests.contains(where: { $0.name == getHistory })
        }
        XCTAssertEqual(self.fixture.wait(self.stateManager.priorityProbe())?.capReleases, 1)
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
        self.isUpdating.wait { $0 == [true, false] }
        self.stateManager.showPreloadHoles([])
        self.drainOperationQueue()
    }

    /// A refresh request's lease counts connected time and keeps what is left of it offline (R2): a lease of 1.5 s, a
    /// second of it connected, two seconds offline, then the rest from the connection, not the whole lease again. The
    /// fifth entry goes out when the lease passes.
    func testALeaseKeepsItsRemainderOffline() throws {
        try XCTSkipUnless(StateSyncFixture.variant == .oneMachine, "the one machine's clocks")
        let savedScale = SyncCoreHost.refreshTimeScale
        SyncCoreHost.refreshTimeScale = 0.05
        defer {
            SyncCoreHost.refreshTimeScale = savedScale
        }
        let stuck = ["help.getAppConfig", "help.getTermsOfServiceUpdate", "help.getAppUpdate", "help.getPromoData"]
        for name in stuck {
            self.server.on(name, .hold)
        }
        self.server.always("contacts.getBirthdays", { _ in .error(code: 400, text: "TEST_REFUSED") })
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: [.appConfiguration, .termsOfService, .appUpdate, .promoData, .contactBirthdays]))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        for name in stuck {
            XCTAssertTrue(self.server.waitForRequest(name), name)
        }
        Thread.sleep(forTimeInterval: 1.0)
        self.server.setConnected(false)
        XCTAssertFalse(self.server.waitForRequest("contacts.getBirthdays", timeout: 2.0), "a lease passed offline: \(self.server.requestNames)")
        self.server.setConnected(true)
        XCTAssertTrue(self.server.waitForRequest("contacts.getBirthdays", timeout: 1.0), "the lease ran its whole length again from the connection")
    }

    // MARK: - Both cores, one request log

    /// Runs `scenario` on a core path manager (`SyncCoreHost`) and then, over a fresh fixture, on a one machine
    /// manager, and asserts the same requests (the main session's and the worker's), `isUpdating` values and
    /// `isUpdatingChatList` values. The scenario builds
    /// its manager with `makeStateManager()` and drives it through `self` (`fixture`, `server`, `isUpdating`).
    /// `unordered`: request names compared by count only, left out of the order: a request an executor sends only
    /// after an earlier one's answer, so where it lands among other executors' requests is the scripted server's and
    /// the queues' timing, on either core, not the host's.
    func assertSameRequestLog(unordered: Set<String> = [], file: StaticString = #filePath, line: UInt = #line, _ scenario: () -> Void) {
        struct Run: Equatable {
            var requests: [String]
            var unorderedCounts: [String: Int]
            var workerRequests: [String]
            var isUpdating: [Bool]
            var isUpdatingChatList: [Bool]
        }
        var runs: [Run] = []
        for variant in [LeanSyncCoreVariant.core, .oneMachine] {
            if !runs.isEmpty {
                self.rebuildFixture()
                self.scriptServer()
            }
            self.managerVariant = variant
            var chatList: SignalRecorder<Bool>?
            self.onStateManagerBuilt = { [unowned self] manager in
                chatList = self.fixture.observe(manager.isUpdatingChatList)
            }
            scenario()
            XCTAssertEqual(self.stateManager.syncCoreHostName(), variant == .core ? "SyncCoreHost" : "SyncCoreHost2", file: file, line: line)
            let names = self.server.requestNames
            runs.append(Run(
                requests: names.filter { !unordered.contains($0) },
                unorderedCounts: Dictionary(names.filter { unordered.contains($0) }.map { ($0, 1) }, uniquingKeysWith: +),
                workerRequests: self.server.workerRequests.map(\.name),
                isUpdating: self.isUpdating.values,
                isUpdatingChatList: chatList?.values ?? []
            ))
            self.onStateManagerBuilt = nil
        }
        XCTAssertEqual(runs[0], runs[1], "the one machine's run differs from the core path's", file: file, line: line)
    }
}
