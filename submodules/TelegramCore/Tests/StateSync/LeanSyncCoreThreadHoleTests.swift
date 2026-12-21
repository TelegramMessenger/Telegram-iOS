import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getReplies = "messages.getReplies"

/// An open thread's holes on the core path (F-2, M5b report). The thread's chat view takes its holes from
/// `ReplyThreadHistoryContext`'s `state.holeIndices`, not from the store; the machine fills them, so the context reads the
/// thread's stored holes again after each commit of the thread (`AccountStateManager.historyThreadCommits`). Before the
/// fix it read them only when its hole entry changed: after a commit the view kept showing the filled hole, and the
/// machine asked it again after every 20 s pause for as long as the thread stayed open. `ReplyThreadHistoryContext` needs
/// an `Account`, which the harness lacks: the view's input is built here as the context builds it. Only on
/// `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreThreadHoleTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    private let groupId: Int64 = 400

    /// A getReplies page of thread 5: `ids`, and `above` comments newer than it (`offset_id_offset`) of 322.
    private func page(_ ids: ClosedRange<Int32>, above: Int32) -> Api.messages.Messages {
        let messages = ids.reversed().map { StateSyncApi.channelPost(id: $0, channelId: self.groupId, date: self.baseDate + $0, replyToMessageId: 5) }
        return .channelMessages(.init(flags: 1 << 2, pts: 20, count: 322, offsetIdOffset: above, messages: messages, topics: [], chats: [StateSyncApi.broadcastChannel(id: self.groupId, title: "G")], users: []))
    }

    /// Thread 5 with comments 30 to 50 stored and its upper hole 51...; the view open around 45, wide enough to reach the
    /// hole above the first page; the first page (51 to
    /// 149) does not reach the top. The next hole, above the page, is asked at once, not the filled one after the pause.
    func testAThreadsFilledHoleLeavesItsViewAndTheNextIsAsked() {
        let group = self.seedChannel(self.groupId, pts: 20, storedMessageId: nil)
        self.storeHistoryFillMessages(peerId: group, ids: Array(30 ... 50), threadId: 5)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: group, threadId: 5, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.addHole(peerId: group, threadId: 5, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 51 ... (Int32.max - 1))
        }
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 20, [])) })
        self.server.on(getReplies, .result(self.page(51 ... 149, above: 204)))
        self.server.always(getReplies, { _ in .result(self.page(150 ... 248, above: 0)) })

        // The context's state: its hole indices, narrowed to the stored ones after each commit of the thread.
        let holes = Promise<IndexSet>()
        let holesAtOpen = self.fixture.transaction { $0.getThreadIndexHoles(peerId: group, threadId: 5, namespace: Namespaces.Message.Cloud) } ?? IndexSet()
        holes.set(.single(holesAtOpen))
        let postbox: Postbox = self.fixture.postbox
        let current = Atomic<IndexSet>(value: holesAtOpen)
        let commitsDisposable = (self.stateManager.historyThreadCommits(peerId: group, threadId: 5)
        |> mapToSignal { _ in
            return postbox.transaction { transaction -> IndexSet in
                return transaction.getThreadIndexHoles(peerId: group, threadId: 5, namespace: Namespaces.Message.Cloud)
            }
        }).start(next: { stored in
            holes.set(.single(current.modify { $0.intersection(stored) }))
        })
        let input = holes.get() |> map { indices in
            return MessageHistoryViewExternalInput(content: .thread(peerId: group, id: 5, holes: [Namespaces.Message.Cloud: indices]), maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil)
        }
        let anchor = MessageIndex(id: self.messageId(group, 45), timestamp: self.baseDate + 45)
        let views = self.fixture.observe(postbox.aroundMessageHistoryViewForLocation(.thread(peerId: group, threadId: 5, data: input), anchor: .index(anchor), ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 400, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0 })
        views.wait { !$0.isEmpty }
        // The holes the views show go to the machine for the view source, and the thread's for the thread source.
        let stateManager = self.stateManager!
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: postbox, pendingReferences: PendingMessageReferences(), stateManager: stateManager)
        let threadDisposable = (postbox.messageHistoryHolesView()
        |> map { replyThreadHoleEntry($0.entries, peerId: group, threadId: 5, matchesPeer: true) }
        |> distinctUntilChanged).start(next: { entry in
            stateManager.showThreadHole(context: 1, entry: entry)
        })
        defer {
            commitsDisposable.dispose()
            holesDisposable.dispose()
            threadDisposable.dispose()
        }

        XCTAssertTrue(self.server.waitForRequest(getReplies), "no fill was sent: \(self.server.requestNames)")
        XCTAssertTrue(self.server.waitForRequest(getReplies, count: 2, timeout: 5.0), "the next hole was not asked at once (the machine's pause is 20 s)")
        let asked = self.server.requests.filter { $0.name == getReplies }.map(\.payload)
        XCTAssertNotEqual(asked.first, asked.last, "the filled hole was asked again")
        let stored = self.fixture.transaction { $0.getThreadIndexHoles(peerId: group, threadId: 5, namespace: Namespaces.Message.Cloud) } ?? IndexSet()
        XCTAssertFalse(stored.intersects(integersIn: 51 ... 149), "the first page's range is still under the thread's hole")
    }
}
