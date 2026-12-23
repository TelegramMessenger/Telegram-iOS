import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let search = "messages.search"
private let getMessages = "messages.getMessages"

/// The shared-media list on the core path (M5b Task 7, decision 4): `SparseMessageList.loadHole`'s fill is the history
/// machine's, for the sparse source (`AccountStateManager.fillSparseHole`). Only on `TelegramCoreTestsLeanSyncCore`
/// (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreSparseTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    private func photoEntry(_ peerId: PeerId) -> MessageHistoryHolesViewEntry {
        return MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 50), end: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 9)), space: .tag(.photoOrVideo), count: 100, userId: nil)
    }

    /// The list's fill goes through the machine: one search over the range, the result handed back.
    func testTheListsFillIsTheMachines() {
        let channel = self.seedChannel(301, pts: 20, storedMessageId: nil)
        self.launchIdle()
        self.server.always(search, { _ in .result(StateSyncApi.channelMessages(pts: 20, [], chats: [StateSyncApi.broadcastChannel(id: 301, title: "C")])) })

        let result = self.fixture.wait(self.stateManager.fillSparseHole(self.photoEntry(channel)), timeout: 10.0)

        XCTAssertNotNil(result ?? nil, "the list's fill ended without a result")
        XCTAssertEqual(self.server.requestNames.filter { $0 == search }.count, 1)
    }

    /// S-2: a fill that fails for good ends the wait (nil), so the list's `loadingHole` is freed.
    func testADefiniteFailureEndsTheWait() {
        let channel = self.seedChannel(301, pts: 20, storedMessageId: nil)
        self.launchIdle()
        self.server.on(search, .error(code: 400, text: "CHANNEL_PRIVATE"))

        let result = self.fixture.wait(self.stateManager.fillSparseHole(self.photoEntry(channel)), timeout: 10.0)

        XCTAssertNotNil(result, "the wait never ended")
        XCTAssertNil(result ?? nil)
    }

    /// M-5 (M5b's review) suspected a confirmation here: the host shapes a user's list fill as reconciling without reading
    /// the user's forum flag (`fillAwaitedHole`). But `historyFillCandidates` reads no candidates for a bot with a forum,
    /// so the stored post its answer leaves out is not confirmed, as on the old path.
    func testABotWithAForumsListFillConfirmsNothing() {
        let botId = StateSyncFixture.userPeerId(600)
        self.fixture.seedPeers([TelegramUser(
            id: botId, accessHash: .personal(1), firstName: "Bot", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: BotUserInfo(flags: [.hasForum], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        )])
        self.fixture.seedChat(peerId: botId)
        self.storeHistoryFillMessages(peerId: botId, ids: [20], tags: [.photoOrVideo])
        self.launchIdle()
        self.server.always(search, { _ in .result(StateSyncApi.messages([])) })
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([])) })

        let result = self.fixture.wait(self.stateManager.fillSparseHole(self.photoEntry(botId)), timeout: 10.0)

        XCTAssertNotNil(result ?? nil, "the list's fill ended without a result")
        XCTAssertEqual(self.server.requestNames.filter { $0 == search }.count, 1)
        XCTAssertFalse(self.server.requestNames.contains(getMessages), "a bot with a forum's list fill confirmed what it left out: \(self.server.requestNames)")
    }
}
