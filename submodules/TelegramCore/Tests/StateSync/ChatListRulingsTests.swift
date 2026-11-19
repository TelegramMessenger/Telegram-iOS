import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// M4 decision 3's chat-list rulings, on both targets (`LEAN_SYNC_CORE` picks the path): where the core path differs from
/// the old one, both are pinned. On the core path a view's hole goes to the chat-list machine
/// (`AccountStateManager.showChatListHoles`); on the old path `ManagedChatListHoles` fills it (`fetchChatListHole`).
final class ChatListRulingsTests: StateSyncTestCase {
    private var corePath: Bool {
        return StateSyncFixture.useLeanSyncCore
    }

    private let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))
    private var fills: [Disposable] = []

    override func tearDownWithError() throws {
        for disposable in self.fills {
            disposable.dispose()
        }
        self.fills = []
        try super.tearDownWithError()
    }

    private func fill(_ groupId: PeerGroupId = .root, entries: [ChatListHolesEntry]? = nil) {
        let shown = entries ?? [ChatListHolesEntry(groupId: groupId, hole: self.rootHole)]
        if self.corePath {
            self.stateManager.showChatListHoles(shown)
        } else {
            for entry in shown {
                self.fills.append(fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: entry.groupId, hole: entry.hole).start())
            }
        }
    }

    private func holes(_ groupId: PeerGroupId = .root) -> [ChatListHole] {
        return self.fixture.transaction { transaction -> [ChatListHole] in
            return transaction.allChatListHoles(groupId: groupId)
        } ?? []
    }

    private func page(user: Int64, top: Int32) -> Api.messages.Dialogs {
        return StateSyncApi.dialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(user), topMessage: top)],
            messages: [self.incomingMessage(top, from: user, date: self.baseDate)], users: [StateSyncApi.user(id: user, firstName: "U\(user)")])
    }

    private func pinnedNothing() {
        self.server.always(Name.getPinnedDialogs, { _ in .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
    }

    /// Ruling 1 (C7, D-a): a page's channel pts. The old path writes the dialog's pts over the stored one (raising
    /// `invalidatedPts`); on the core path the page leaves the channel's state to the channel machine, which polls it.
    func testAPagesChannelPtsAreTheChannelMachines() {
        let channel = self.seedChannel(301, pts: 50, storedMessageId: 20)
        self.launchIdle()
        self.pinnedNothing()
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(301), topMessage: 20, pts: 70)],
            messages: [StateSyncApi.channelPost(id: 20, channelId: 301, date: self.baseDate)],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")])))
        self.server.on(Name.getChannelDifference, .hold)

        self.fill()
        self.fixture.eventually { !self.holes().contains(self.rootHole) }
        if self.corePath {
            XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
            XCTAssertEqual(self.fixture.channelState(channel)?.pts, 50)
            XCTAssertNil(self.fixture.channelState(channel)?.invalidatedPts)
        } else {
            self.drainOperationQueue()
            XCTAssertEqual(self.fixture.channelState(channel)?.pts, 70)
            XCTAssertEqual(self.fixture.channelState(channel)?.invalidatedPts, 70)
        }
    }

    /// Ruling 2 (D-f): a page whose hole is gone when it commits (a reset rebuilt the holes). The core path writes
    /// nothing; the old path writes the page anyway.
    func testAPageAcrossAResetWritesOnlyOnTheOldPath() {
        let user = self.seedUserChat(200)
        self.launchIdle()
        self.pinnedNothing()
        self.server.on(Name.getDialogs, .hold)

        self.fill()
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        self.fixture.transaction { transaction -> Void in
            transaction.replaceChatListHole(groupId: .root, index: self.rootHole.index, hole: nil)
        }
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.page(user: 200, top: 10))))
        if self.corePath {
            self.drainOperationQueue()
            XCTAssertNil(self.fixture.message(self.messageId(user, 10)))
        } else {
            self.fixture.eventually { self.fixture.message(self.messageId(user, 10)) != nil }
        }
    }

    /// Ruling 3 (D-b), the core path: while the root list's page keeps failing (a definite error, retried), the archive's
    /// hole is filled.
    func testAFailingPageHoldsOnlyItsOwnHole() throws {
        try XCTSkipUnless(self.corePath, "the old path's manager fills one hole at a time (D-b)")
        let user = self.seedUserChat(200)
        // The archive's list, with its hole at the top (as once a chat is archived).
        self.fixture.transaction { transaction -> Void in
            transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: self.rootHole)
        }
        XCTAssertTrue(self.holes(Namespaces.PeerGroup.archive).contains(self.rootHole), "precondition: the archive's hole")
        self.launchIdle()
        self.pinnedNothing()
        self.server.always(Name.getDialogs, { request in
            if case let .getDialogs(folderId, _, _, _, _) = decodeTruthRequest(name: Name.getDialogs, payload: request.payload), folderId == 1 {
                return .result(self.page(user: 200, top: 10))
            }
            return .error(code: 400, text: "SOME_DEFINITE_ERROR")
        })

        self.fill(entries: [ChatListHolesEntry(groupId: .root, hole: self.rootHole),
                            ChatListHolesEntry(groupId: Namespaces.PeerGroup.archive, hole: self.rootHole)])
        self.fixture.eventually { self.fixture.message(self.messageId(user, 10)) != nil }
        XCTAssertTrue(self.holes().contains(self.rootHole), "the failing root hole was closed")
    }

    /// Ruling 4, the same on both paths: `dialogsNotModified` closes the hole and writes nothing.
    func testNotModifiedClosesTheHole() {
        self.launchIdle()
        self.pinnedNothing()
        self.server.on(Name.getDialogs, .result(Api.messages.Dialogs.dialogsNotModified(.init(count: 0))))

        self.fill()
        self.fixture.eventually { !self.holes().contains(self.rootHole) }
        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDialogs }.count, 1)
    }

    /// Ruling 4, the same on both paths: an answer too old to store (`FetchedAnswerAge`) writes nothing and the page is
    /// asked again.
    func testAnAnswerTooOldToStoreIsAskedAgain() {
        let user = self.seedUserChat(200)
        self.launchIdle()
        self.pinnedNothing()
        let maximum = FetchedAnswerAge.maximum
        let restartDelay = FetchedAnswerAge.staleRestartDelay
        self.addTeardownBlock {
            FetchedAnswerAge.maximum = maximum
            FetchedAnswerAge.staleRestartDelay = restartDelay
        }
        FetchedAnswerAge.staleRestartDelay = { _ in 0.0 }
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getDialogs, .hold)

        self.fill()
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        FetchedAnswerAge.maximum = -1.0
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.page(user: 200, top: 10))))
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs, count: 2))
        XCTAssertNil(self.fixture.message(self.messageId(user, 10)), "an answer too old to store was written")
        FetchedAnswerAge.maximum = maximum
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.page(user: 200, top: 10))))
        self.fixture.eventually { self.fixture.message(self.messageId(user, 10)) != nil }
    }
}
