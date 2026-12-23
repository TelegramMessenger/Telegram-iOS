import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Truth seed 63 (old path, large, M7a round 5; the owner: "Find and fix (Recommended)"): the account reset unlists every
/// chat and lists again only its page's; a chat below the page that gets a message afterwards is listed through
/// `resolveMissingPeerChatInfos` (getPeerDialogs). A transient failure of that request used to leave the chat out for
/// good: its messages stored, no chat-list index, and the hole below the reset's page never reaching it (its top is
/// above the hole). The request is now asked again until the server answers; a definite answer ends it. Whatever the
/// page's size (50 or 100): it happens to any chat below the reset's page. Both paths.
final class ResetBelowPageInclusionTests: StateSyncTestCase {
    func testAChatBelowTheResetsPageIsListedWhenItsChatInfoFailsOnce() {
        let onPage = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: onPage, id: 10, timestamp: self.baseDate, authorId: onPage, text: "m")
        let below = self.seedUserChat(300)
        self.fixture.storeMessage(peerId: below, id: 5, timestamp: self.baseDate - 100, authorId: below, text: "old")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        // The reset's page lists user 200 only and says more follow: user 300 is below it.
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogsSlice(count: 500,
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10)],
            messages: [self.incomingMessage(10, from: 200, date: self.baseDate)], users: [StateSyncApi.user(id: 200, firstName: "U200")])))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        // After the reset: user 300 writes; the chat is unlisted, so its chat info is asked; the first ask fails.
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(20, from: 300, date: self.baseDate + 50)],
            users: [StateSyncApi.user(id: 300, firstName: "U300")],
            state: StateSyncApi.state(pts: 1000, qts: 5, date: self.baseDate + 50, seq: 10))))
        self.server.on(Name.getPeerDialogs, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.always(Name.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(300), topMessage: 20)],
            messages: [self.incomingMessage(20, from: 300, date: self.baseDate + 50)],
            users: [StateSyncApi.user(id: 300, firstName: "U300")],
            state: StateSyncApi.state(pts: 1000, qts: 5, date: self.baseDate + 50, seq: 10))) })
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 60, seq: 10)) })
        self.fixture.resetStateManager()

        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(below, 20)) != nil
        }
        self.drainOperationQueue()
        self.fixture.eventually(timeout: 5.0) {
            return (self.fixture.transaction { $0.getPeerChatListIndex(below) } ?? nil) != nil
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(below, 20)))
        let index = self.fixture.transaction { $0.getPeerChatListIndex(below) } ?? nil
        XCTAssertNotNil(index, "the chat below the reset's page is stored but not listed: \(self.server.requestNames)")
    }
}
