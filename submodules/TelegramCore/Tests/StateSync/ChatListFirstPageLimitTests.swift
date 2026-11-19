import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// M7a, the owner: "Make it 50 then the rest", "Both paths (Recommended)": the first request for the root list's top
/// hole asks for 50 dialogs; the next page, the archive and every other page ask for 100. On both paths: the old path's
/// `fetchChatListHole` and the core path's chat-list machine (`showChatListHoles`).
final class ChatListFirstPageLimitTests: StateSyncTestCase {
    private let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

    private func dialogsLimits() -> [Int32] {
        return self.server.requests.compactMap { request -> Int32? in
            if case let .getDialogs(_, _, _, _, limit) = decodeTruthRequest(name: request.name, payload: request.payload) {
                return limit
            }
            return nil
        }
    }

    private func fill(_ groupId: PeerGroupId, _ hole: ChatListHole) {
        if self.stateManager.usesLeanSyncCore {
            self.stateManager.showChatListHoles([ChatListHolesEntry(groupId: groupId, hole: hole)])
            self.fixture.eventually(timeout: 5.0) {
                return !(self.fixture.transaction { $0.allChatListHoles(groupId: groupId).contains(hole) } ?? true)
            }
            self.stateManager.showChatListHoles([])
        } else {
            let fetch: Signal<Void, NoError> = fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: groupId, hole: hole)
            |> map { _ -> Void in }
            let _ = self.fixture.wait(fetch |> then(Signal<Void, NoError>.single(Void())))
        }
    }

    func testTheRootTopHolesFirstPageAsksFiftyAndTheNextAHundred() {
        self.launchIdle()
        self.server.always(Name.getPinnedDialogs, { _ in .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
        // A first page of one chat that says more follow (a slice), so its lower bound becomes the next hole.
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogsSlice(count: 500,
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 200, date: self.baseDate)], users: [StateSyncApi.user(id: 200, firstName: "U200")])))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.fill(.root, self.rootHole)
        let next = (self.fixture.transaction { $0.allChatListHoles(groupId: .root).max(by: { $0.index < $1.index }) }) ?? nil
        XCTAssertNotNil(next, "the first page's lower bound left no hole")
        if let next {
            self.fill(.root, next)
        }
        self.drainOperationQueue()
        XCTAssertEqual(self.dialogsLimits(), [50, 100], "the root top hole's first page did not ask 50, or the next page not 100")
    }

    func testTheArchivesFirstPageStillAsksAHundred() {
        self.launchIdle()
        self.server.always(Name.getPinnedDialogs, { _ in .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        let archiveHole = (self.fixture.transaction { $0.allChatListHoles(groupId: Namespaces.PeerGroup.archive).max(by: { $0.index < $1.index }) }) ?? nil
        guard let archiveHole else {
            return
        }
        self.fill(Namespaces.PeerGroup.archive, archiveHole)
        self.drainOperationQueue()
        XCTAssertEqual(self.dialogsLimits(), [100])
    }

    /// The owner: "Yes, make the reset 50 too": the account reset's own page (after differenceTooLong) asks 50 dialogs;
    /// its lower bound becomes the next hole, which a later page fills at 100.
    func testTheResetsPageAsksFiftyAndLeavesTheRestAHole() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: StateSyncApi.dialogsSlice(count: 500,
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 200, date: self.baseDate)], users: [StateSyncApi.user(id: 200, firstName: "U200")]))
        self.isUpdating.wait(timeout: 10.0) { $0.last == false && $0.count >= 2 }
        self.drainOperationQueue()
        XCTAssertEqual(self.dialogsLimits(), [50], "the reset's page did not ask 50")
        let next = (self.fixture.transaction { $0.allChatListHoles(groupId: .root).max(by: { $0.index < $1.index }) }) ?? nil
        XCTAssertNotNil(next, "the reset's page left no hole below it")
        if let next {
            XCTAssertNotEqual(next.index.id.peerId.namespace, Namespaces.Peer.Empty, "the hole is the top's, not the page's lower bound")
            self.server.always(Name.getPinnedDialogs, { _ in .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, date: self.baseDate, seq: 10))) })
            self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
            self.fill(.root, next)
        }
        self.drainOperationQueue()
        XCTAssertEqual(self.dialogsLimits(), [50, 100])
    }
}
