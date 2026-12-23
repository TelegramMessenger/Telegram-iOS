import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// A channel's too-long answer under an open chat. A channel opened from News that the account has not joined has no
/// anchor (`synchronizedUntilMessageId`) until a fill reaches its top, so a too-long answer landing before that (the
/// view's poll, one second after the open) adds its hole from 1 (F-1), over what the open fill just stored and the chat
/// shows. The open view leaves its messages and reports the change as `.FillHole`; the chat answers that by making a
/// new view around what it shows (`ChatHistoryListNode`'s `applyHole`), which reads the hole: empty and loading until
/// the hole is filled again, the chat blinking empty. The chat hands the new view the messages it showed
/// (`keepingMessageIdsUnderHoles`), and the hole does not hide them. Both targets share the replay and the view.
final class ChannelTooLongOpenChatTests: StateSyncTestCase {
    private let channelId: Int64 = 332

    private func post(_ id: Int32) -> Api.Message {
        return StateSyncApi.channelPost(id: id, channelId: self.channelId, date: self.baseDate + id)
    }

    private func view(_ channel: PeerId, keeping keptIds: Set<MessageId> = Set()) -> SignalRecorder<(MessageHistoryView, ViewUpdateType)> {
        let anchor = MessageIndex(id: self.messageId(channel, 8), timestamp: self.baseDate + 8)
        return self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: channel, threadId: nil), anchor: .index(anchor), ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 40, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [], keepingMessageIdsUnderHoles: keptIds) |> map { ($0.0, $0.1) })
    }

    private func ids(_ view: MessageHistoryView) -> [Int32] {
        return view.entries.map { $0.message.id.id }
    }

    /// Channel 332 at pts 9 without an anchor, posts 1 to 12 stored and filled (the open's fill), the chat open around
    /// post 8. A pushed post at pts 17 has a gap; the poll is answered too long (the dialog's top 14 at pts 16, the
    /// newest posts 14 and 13). Returns the channel and the ids the chat showed.
    private func runTooLongUnderAnOpenChat() -> (PeerId, Set<MessageId>) {
        let channel = self.seedChannel(self.channelId, pts: 9, storedMessageId: nil)
        for id: Int32 in 1 ... 12 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "post \(id)", location: .Random)
        }
        self.fixture.removeAllHoles(peerId: channel)
        let open = self.view(channel)
        let shown = open.wait(until: { values in values.last.map { self.ids($0.0) } == Array(1 ... 12) }).last!.0
        self.launchIdle()

        let chats = [StateSyncApi.broadcastChannel(id: self.channelId, title: "C332")]
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(
            dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(self.channelId), topMessage: 14, pts: 16),
            messages: [self.post(14), self.post(13)],
            chats: chats
        )))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 17)) })
        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(self.post(15), pts: 17)], date: self.baseDate + 15, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()

        self.fixture.eventually {
            return self.fixture.holes(peerId: channel).contains(8)
        }
        // What the chat sees: the open view keeps its messages (with the answer's two posts) and the change is a hole
        // change, on which the chat makes a new view without applying this one: it hands over what it showed before.
        let changed = open.wait(until: { values in values.contains(where: { $0.1 == .FillHole }) })
        XCTAssertEqual(self.ids(changed.last!.0), Array(1 ... 14))
        return (channel, Set(shown.entries.map { $0.message.id }))
    }

    func testTheChatsNewViewKeepsWhatItShowed() {
        let (channel, shown) = self.runTooLongUnderAnOpenChat()

        let view = self.view(channel, keeping: shown).wait(until: { !$0.isEmpty }).last!.0
        XCTAssertFalse(view.isLoading)
        XCTAssertEqual(self.ids(view), Array(1 ... 12))
    }

    /// The blink: the new view without the messages the chat showed.
    func testANewViewWithoutThemIsEmpty() {
        let (channel, _) = self.runTooLongUnderAnOpenChat()

        let view = self.view(channel).wait(until: { !$0.isEmpty }).last!.0
        XCTAssertTrue(view.isLoading)
        XCTAssertTrue(view.entries.isEmpty)
    }
}
