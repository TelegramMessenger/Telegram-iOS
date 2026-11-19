import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The drift log (unread counters plan 5, Task 1): a confirmation's answer that contradicts a confirmed key is drift the
/// index did not see (a push without a pts lost, or counted twice), logged as `MessageCounterDrift` with the answer's pts
/// and the store's, so a push still on its way (the answer ahead of the store) is told apart from drift.
final class MessageCounterDriftTests: StateSyncTestCase {
    private func key(_ peerId: PeerId, _ kind: MessageCounterKind) -> MessageCounterKey {
        return MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
    }

    private func setKey(_ key: MessageCounterKey, count: Int32, confirmed: Bool) {
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: count, confirmed: confirmed, answerMessageIds: [])
        }
    }

    private func drift(_ key: MessageCounterKey, server: Int32, answerPts: Int32?) -> MessageCounterDrift? {
        return self.fixture.transaction { transaction -> MessageCounterDrift? in
            return messageCounterDrift(transaction: transaction, key: key, serverCount: server, answerPts: answerPts)
        } ?? nil
    }

    /// A confirmed key whose count the answer contradicts: drift, with the answer's pts and the account's stored pts.
    func testAConfirmedKeyTheAnswerContradictsIsDrift() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.setKey(key, count: 2, confirmed: true)

        XCTAssertEqual(self.drift(key, server: 3, answerPts: 105), MessageCounterDrift(key: key, stored: 2, server: 3, answerPts: 105, storedPts: 100))
    }

    /// A channel's key carries the channel's stored pts, not the account's.
    func testAChannelKeyCarriesTheChannelsPts() {
        self.launchIdle()
        let channel = self.seedChannel(300, pts: 50, storedMessageId: nil)
        let key = self.key(channel, .reaction)
        self.setKey(key, count: 4, confirmed: true)

        XCTAssertEqual(self.drift(key, server: 1, answerPts: 52), MessageCounterDrift(key: key, stored: 4, server: 1, answerPts: 52, storedPts: 50))
    }

    /// An unconfirmed key was not claimed right: nothing is drift.
    func testAnUnconfirmedKeyIsNoDrift() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.setKey(key, count: 2, confirmed: false)

        XCTAssertNil(self.drift(key, server: 3, answerPts: 100))
    }

    /// An answer that agrees is no drift.
    func testAnEqualCountIsNoDrift() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.setKey(key, count: 2, confirmed: true)

        XCTAssertNil(self.drift(key, server: 2, answerPts: 100))
    }

    /// A key with a read here the server has not acknowledged takes nothing from the answer: no drift.
    func testAPendingReadIsNoDrift() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.fixture.storeMessage(peerId: user, id: 9, timestamp: self.baseDate, authorId: user, text: "mention")
        self.setKey(key, count: 2, confirmed: true)
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(user, 9), action: ConsumePersonalMessageAction())
        }

        XCTAssertNil(self.drift(key, server: 1, answerPts: 100))
    }

    /// A key no answer has set is not confirmed: no drift.
    func testAKeyWithoutStatsIsNoDrift() {
        self.launchIdle()
        let user = self.seedUserChat(200)

        XCTAssertNil(self.drift(self.key(user, .mention), server: 1, answerPts: 100))
    }
}
