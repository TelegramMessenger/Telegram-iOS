import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Drafts in `messages.getPeerDialogs` dialogs (the truth server's drafts made elsewhere, decision 9, finding A; owner,
/// 2026-11-05: "Apply it (Recommended)"): a dialog's draft is applied with the chat-list page's guard, non-empty and
/// newer than the local draft, by a channel reset as by a page. Until the fix only the account reset and the chat-list
/// page applied one.
final class DialogDraftFixesTests: StateSyncTestCase {
    private func draftText(_ peerId: PeerId) -> String? {
        return self.fixture.transaction { transaction -> String? in
            guard let data = transaction.getPeerChatInterfaceState(peerId)?.data else {
                return nil
            }
            return (try? AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data))?.synchronizeableInputState?.text
        } ?? nil
    }

    /// A channel reset (`updateChannelTooLong` in a difference, then `messages.getPeerDialogs`) whose dialog carries a
    /// draft made elsewhere: the app stores it.
    func testAChannelResetAppliesItsDialogsDraft() {
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        let draft: Api.DraftMessage = .draftMessage(.init(flags: 0, replyTo: nil, message: "made elsewhere", entities: nil, media: nil, date: self.baseDate + 5, effect: nil, suggestedPost: nil, richMessage: nil, aiStyle: nil))
        let dialog: Api.Dialog = .dialog(.init(flags: 1 << 0, peer: StateSyncApi.peerChannel(302), topMessage: 15, readInboxMaxId: 15, readOutboxMaxId: 15, unreadCount: 0, unreadMentionsCount: 0, unreadReactionsCount: 0, unreadPollVotesCount: 0, notifySettings: StateSyncApi.emptyNotifySettings(), pts: 60, draft: draft, folderId: nil, ttlPeriod: nil))
        self.server.on(Name.getPeerDialogs, .result(StateSyncApi.peerDialogs(
            dialogs: [dialog],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 302, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.fixture.eventually {
            return self.fixture.channelState(channel)?.pts == 60
        }
        self.drainOperationQueue()
        XCTAssertEqual(self.draftText(channel), "made elsewhere")
    }

    func testStyleOnlyDraftUpdatePreservesUnsentText() {
        let peer = self.seedUserChat(500)
        let date = self.baseDate + 15
        self.fixture.transaction { transaction in
            let local = SynchronizeableChatInputState(replySubject: nil, text: "local draft", entities: [], timestamp: date, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
            _internal_updateChatInputState(transaction: transaction, peerId: peer, threadId: nil, inputState: local)
        }
        self.launchIdle()

        let tone = Api.InputAiComposeTone.inputAiComposeToneDefault(.init(tone: "formal"))
        let style = Api.InputAiComposeStyle.inputAiComposeStyle(.init(flags: 7, tone: tone, toLang: "es"))
        let draft = Api.DraftMessage.draftMessageEmpty(.init(flags: 2, date: nil, aiStyle: style))
        let update = Api.Update.updateDraftMessage(.init(flags: 0, peer: .peerUser(.init(userId: 500)), topMsgId: nil, savedPeerId: nil, draft: draft))
        self.server.push(StateSyncApi.updates([update], users: [StateSyncApi.user(id: 500, firstName: "U500")], date: date, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.draftText(peer), "local draft")
        let stored = self.fixture.transaction { transaction in
            transaction.getPreferencesEntry(key: PreferencesKeys.chatAIComposeStyle(peer))?.get(TelegramChatAIComposeStylePreference.self)?.style
        }
        XCTAssertEqual(stored ?? nil, TelegramChatAIComposeStyle(tone: .standard("formal"), language: "es", emojify: true))
    }
}
