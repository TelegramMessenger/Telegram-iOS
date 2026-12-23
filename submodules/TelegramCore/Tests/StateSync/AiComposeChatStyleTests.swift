import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// A chat's AI composer style (layer 234, `ai_style` on drafts): read from a dialog's draft, empty or not, and kept
/// apart from the draft itself.
final class AiComposeChatStyleTests: StateSyncTestCase {
    private func storedStyle(_ peerId: PeerId) -> AiComposeChatStyle? {
        return self.fixture.transaction { transaction -> AiComposeChatStyle? in
            return transaction.getPreferencesEntry(key: PreferencesKeys.aiComposeChatStyle(peerId: peerId))?.get(AiComposeChatStyle.self)
        } ?? nil
    }

    func testStyleRoundTripsThroughItsInputForm() {
        let styles: [AiComposeChatStyle] = [
            AiComposeChatStyle(tone: .standard("formal"), toLanguage: "es", emojify: true),
            AiComposeChatStyle(tone: .custom(id: 7, accessHash: -3), toLanguage: nil, emojify: false),
            AiComposeChatStyle(tone: .slug("pirate"), toLanguage: nil, emojify: true),
            AiComposeChatStyle(tone: nil, toLanguage: "de", emojify: false)
        ]
        for style in styles {
            XCTAssertEqual(AiComposeChatStyle(apiStyle: style.apiStyle), style)
        }
        XCTAssertNil(AiComposeChatStyle(apiStyle: AiComposeChatStyle(tone: nil, toLanguage: nil, emojify: false).apiStyle))
    }

    func testAnEmptyDraftCarriesTheStyleAndNoDraftMeansNone() {
        let style = AiComposeChatStyle(tone: .standard("formal"), toLanguage: nil, emojify: true)
        let empty: Api.DraftMessage = .draftMessageEmpty(.init(flags: 1 << 1, date: nil, aiStyle: style.apiStyle))
        XCTAssertEqual(_internal_aiComposeChatStyle(apiDraft: empty), style)
        let withText: Api.DraftMessage = .draftMessage(.init(flags: 1 << 10, replyTo: nil, message: "hi", entities: nil, media: nil, date: 1, effect: nil, suggestedPost: nil, richMessage: nil, aiStyle: style.apiStyle))
        XCTAssertEqual(_internal_aiComposeChatStyle(apiDraft: withText), style)
        XCTAssertNil(_internal_aiComposeChatStyle(apiDraft: nil))
        XCTAssertNil(_internal_aiComposeChatStyle(apiDraft: .draftMessageEmpty(.init(flags: 0, date: nil, aiStyle: nil))))
    }

    /// A channel reset whose `messages.getPeerDialogs` dialog has no draft text but a style: the style is stored, the
    /// draft stays empty.
    func testAChannelResetStoresTheDialogsStyle() {
        let channel = self.seedChannel(303, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 303, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 303, title: "C303")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        let style = AiComposeChatStyle(tone: .custom(id: 11, accessHash: 12), toLanguage: "fr", emojify: false)
        let draft: Api.DraftMessage = .draftMessageEmpty(.init(flags: 1 << 1, date: nil, aiStyle: style.apiStyle))
        let dialog: Api.Dialog = .dialog(.init(flags: 1 << 0 | 1 << 1, peer: StateSyncApi.peerChannel(303), topMessage: 15, readInboxMaxId: 15, readOutboxMaxId: 15, unreadCount: 0, unreadMentionsCount: 0, unreadReactionsCount: 0, unreadPollVotesCount: 0, notifySettings: StateSyncApi.emptyNotifySettings(), pts: 60, draft: draft, folderId: nil, ttlPeriod: nil))
        self.server.on(Name.getPeerDialogs, .result(StateSyncApi.peerDialogs(
            dialogs: [dialog],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 303, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 303, title: "C303")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.fixture.eventually {
            return self.fixture.channelState(channel)?.pts == 60
        }
        self.drainOperationQueue()
        XCTAssertEqual(self.storedStyle(channel), style)
    }
}
