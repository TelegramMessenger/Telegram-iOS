import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
import MtProtoKit
@testable import TelegramCore

private let saveGif = "messages.saveGif"
private let sendScheduledMessages = "messages.sendScheduledMessages"
private let updateNotifySettings = "account.updateNotifySettings"
private let readHistory = "messages.readHistory"
private let getNotifySettings = "account.getNotifySettings"

/// The main app's `AccountTaskManager` over the fixture's state manager (launch sync time, Part 4d): on the core path its
/// Outbox loops and edit tasks start at the account's launch, so an edit stored before it goes out during the launch's
/// catch-up and an account never launched (a dropped duplicate) sends none; on the old path they start at the first idle.
/// Every refresh entry's request is refused at once so none keeps a slot.
final class AccountTaskManagerTests: StateSyncTestCase {
    private var taskManager: AccountTaskManager?
    private var isCorePath: Bool {
        return ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1"
    }

    override func tearDown() {
        self.taskManager = nil
        // Its state is released on the shared queue, holding postbox views: that runs before the fixture closes.
        Account.sharedQueue.sync {}
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeTaskManager() {
        for entry in RefreshExecutorTests.everyEntry {
            for name in RefreshExecutorTests.refreshMethods(entry) {
                self.server.always(name, { _ in .error(code: 400, text: "TEST_REFUSED") })
            }
        }
        self.taskManager = AccountTaskManager(accountId: AccountRecordId(rawValue: 1), stateManager: self.stateManager, accountManager: self.fixture.accountManager, appVersion: "test", polledChannel: { _ in .never() }, mediaReferenceRevalidationContext: MediaReferenceRevalidationContext(), isMainApp: true, testingEnvironment: true)
    }

    /// Four edits of four tasks: a saved GIF removed (the Outbox), a scheduled message sent now, a chat's notification
    /// setting, a local read (the read state's machine). Answers each.
    private func storeEdits() -> PeerId {
        let peerId = self.seedUserChat(240)
        for id: Int32 in 1 ... 3 {
            self.fixture.storeMessage(peerId: peerId, id: id, timestamp: self.baseDate + id, authorId: peerId, text: "in \(id)")
        }
        self.fixture.removeAllHoles(peerId: peerId)
        self.fixture.seedReadState(peerId: peerId, maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 3, count: 3)
        self.server.always(saveGif, { _ in .result(Api.Bool.boolTrue) })
        self.server.always("messages.getSavedGifs", { _ in .result(Api.messages.SavedGifs.savedGifsNotModified) })
        self.server.always(sendScheduledMessages, { _ in .result(StateSyncApi.updates([], date: self.baseDate + 1, seq: 0)) })
        self.server.always(updateNotifySettings, { _ in .result(Api.Bool.boolTrue) })
        self.server.always(readHistory, { _ in .result(Api.messages.AffectedMessages.affectedMessages(.init(pts: 100, ptsCount: 0))) })
        let stateManager = self.stateManager!
        let index = self.fixture.message(self.messageId(peerId, 3))!.index
        let scheduledId = MessageId(peerId: peerId, namespace: Namespaces.Message.ScheduledCloud, id: 5)
        self.fixture.transaction { transaction -> Void in
            // A pending action lives on its message's history entry: the scheduled message is stored first.
            let _ = transaction.addMessages([StoreMessage(id: scheduledId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + 3600, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "later", attributes: [], media: [])], location: .Random)
            addSynchronizeSavedGifsOperation(transaction: transaction, operation: .remove(id: 5, accessHash: 6))
            transaction.setPendingMessageAction(type: .sendScheduledMessageImmediately, id: scheduledId, action: SendScheduledMessageImmediatelyAction())
            transaction.updatePendingPeerNotificationSettings(peerId: peerId, settings: TelegramPeerNotificationSettings.defaultSettings.withUpdatedMuteState(.muted(until: Int32.max)))
            _internal_applyMaxReadIndexInteractively(transaction: transaction, stateManager: stateManager, index: index)
        }
        return peerId
    }

    private func count(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    /// Builds the managers and launches with an empty difference, waiting for the account to be idle.
    private func launchIdleWithTaskManager() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.makeTaskManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
    }

    // MARK: - Core path

    /// An account never launched (one the app drops as a duplicate) sends none of the edits its store holds.
    func testNothingIsSentBeforeTheAccountLaunches() throws {
        try XCTSkipUnless(self.isCorePath, "the core path's start")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        let _ = self.storeEdits()
        self.makeTaskManager()
        Thread.sleep(forTimeInterval: 1.0)
        self.managerQueueRoundTrip()

        for name in [saveGif, sendScheduledMessages, updateNotifySettings, readHistory] {
            XCTAssertEqual(self.count(name), 0, "\(name) sent before the launch: \(self.server.requestNames)")
        }
    }

    /// Edits stored before the launch go out during its catch-up, before the getDifference is answered.
    func testEditsGoOutDuringTheLaunchCatchUp() throws {
        try XCTSkipUnless(self.isCorePath, "the core path's start")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        let _ = self.storeEdits()
        self.makeTaskManager()
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))

        for name in [saveGif, sendScheduledMessages, updateNotifySettings, readHistory] {
            XCTAssertTrue(self.server.waitForRequest(name, timeout: 5.0), "\(name) waits for the catch-up: \(self.server.requestNames)")
        }
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
    }

    /// The account user's premium changing makes top reactions due (launch sync time, Part 4b).
    func testAPremiumChangeFetchesTopReactions() throws {
        try XCTSkipUnless(self.isCorePath, "the refresh machine's trigger")
        let getTopReactions = "messages.getTopReactions"
        self.launchIdleWithTaskManager()
        XCTAssertTrue(self.server.waitForRequest(getTopReactions))
        self.fixture.eventually { self.count(getTopReactions) == 1 }
        Thread.sleep(forTimeInterval: 0.3)

        self.stateManager.isPremiumUpdated?()
        self.fixture.eventually { self.count(getTopReactions) == 2 }
    }

    /// The network's proxy changing makes the promo data due (launch sync time, Part 4b).
    func testAProxyChangeFetchesPromoData() throws {
        try XCTSkipUnless(self.isCorePath, "the refresh machine's trigger")
        let getPromoData = "help.getPromoData"
        self.launchIdleWithTaskManager()
        XCTAssertTrue(self.server.waitForRequest(getPromoData))
        self.fixture.eventually { self.count(getPromoData) == 1 }
        Thread.sleep(forTimeInterval: 0.3)

        self.network.context.updateApiEnvironment { environment in
            // An MTProxy (one with a secret): the promo data names its sponsor, so only such a proxy counts.
            return environment?.withUpdatedSocksProxySettings(MTSocksProxySettings(ip: "127.0.0.1", port: 443, username: nil, password: nil, secret: Data(repeating: 1, count: 16)))
        }
        self.fixture.eventually { self.count(getPromoData) == 2 }
    }

    // MARK: - Old path

    /// The old path starts the edit tasks and its global notification settings' fetch at the first idle.
    func testTheOldPathStartsTheTasksAtTheFirstIdle() throws {
        try XCTSkipIf(self.isCorePath, "the old path's start")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        let _ = self.storeEdits()
        self.makeTaskManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()

        for name in [saveGif, sendScheduledMessages, updateNotifySettings, readHistory, getNotifySettings] {
            XCTAssertTrue(self.server.waitForRequest(name, timeout: 5.0), "\(name) not sent: \(self.server.requestNames)")
        }
    }
}
