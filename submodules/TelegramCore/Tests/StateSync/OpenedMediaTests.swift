import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"

/// A timed or view-once photo opened here or on another device stays opened when an answer made before that arrives
/// (`fetchedMessagesWithRecentEdits`). Helpers are in HistoryFillReconciliationTests.swift.
final class OpenedMediaTests: StateSyncTestCase {
    private func photoMessage(_ id: Int32, timeout: Int32) -> Api.Message {
        let photo = Api.Photo.photo(.init(flags: 0, id: 9000 + Int64(id), accessHash: 1, fileReference: Buffer(), date: self.baseDate, sizes: [
            .photoSize(.init(type: "x", w: 100, h: 100, size: 1000))
        ], videoSizes: nil, dcId: 2))
        let media = Api.MessageMedia.messageMediaPhoto(.init(flags: (1 << 0) | (1 << 2), photo: photo, ttlSeconds: timeout, video: nil))
        guard case let .message(data) = StateSyncApi.privateMessage(id: id, peerUserId: 500, fromUserId: 500, date: self.baseDate + id, text: "", media: media) else {
            fatalError()
        }
        data.flags |= 1 << 5
        return .message(data)
    }

    private enum Shown: Equatable {
        case unopened
        case counting
        case expired
    }

    private func shown(_ peerId: PeerId) -> Shown? {
        guard let message = self.fixture.message(self.messageId(peerId, 12)) else {
            return nil
        }
        if message.media.contains(where: { $0 is TelegramMediaExpiredContent }) {
            return .expired
        }
        guard let timer = message.attributes.first(where: { $0 is AutoclearTimeoutMessageAttribute }) as? AutoclearTimeoutMessageAttribute else {
            return nil
        }
        return (timer.countdownBeginTime ?? 0) != 0 ? .counting : .unopened
    }

    /// Message 12, not opened yet, comes with a first fill; a second request for the history is then left in flight.
    private func openChatWithARequestInFlight(timeout: Int32) -> (PeerId, () -> Void) {
        self.launchIdle()
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([self.photoMessage(12, timeout: timeout)])))
        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))
        XCTAssertEqual(self.shown(peerId), .unopened)

        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))
        XCTAssertTrue(self.server.waitForRequest(getHistory, count: 2))
        return (peerId, {
            XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.messages([self.photoMessage(12, timeout: timeout)]))))
            results.wait { !$0.isEmpty }
        })
    }

    private func openOnAnotherDevice() {
        self.server.push(StateSyncApi.updates([.updateReadMessagesContents(.init(flags: 0, messages: [12], pts: 101, ptsCount: 1, date: nil))], date: self.baseDate + 20, seq: 0))
        self.drainOperationQueue()
    }

    func testAPhotoOpenedHereKeepsItsCountdown() {
        let (peerId, answer) = self.openChatWithARequestInFlight(timeout: 30)
        let _ = self.fixture.wait(_internal_markMessageContentAsConsumedInteractively(postbox: self.fixture.postbox, messageId: self.messageId(peerId, 12)))
        XCTAssertEqual(self.shown(peerId), .counting)

        answer()

        XCTAssertEqual(self.shown(peerId), .counting)
    }

    func testAViewOncePhotoOpenedOnAnotherDeviceStaysExpired() {
        let (peerId, answer) = self.openChatWithARequestInFlight(timeout: viewOnceTimeout)
        self.openOnAnotherDevice()
        XCTAssertEqual(self.shown(peerId), .expired)

        answer()

        XCTAssertEqual(self.shown(peerId), .expired)
    }

    /// The server may not know yet that the photo was opened here, so a request sent afterwards can bring it unopened too.
    func testARequestSentAfterOpeningKeepsTheCountdown() {
        let (peerId, answer) = self.openChatWithARequestInFlight(timeout: 30)
        answer()
        let _ = self.fixture.wait(_internal_markMessageContentAsConsumedInteractively(postbox: self.fixture.postbox, messageId: self.messageId(peerId, 12)))

        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([self.photoMessage(12, timeout: 30)])))
        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))
        XCTAssertEqual(self.shown(peerId), .counting)
    }

    func testAnUnopenedPhotoStaysUnopened() {
        let (peerId, answer) = self.openChatWithARequestInFlight(timeout: viewOnceTimeout)
        answer()
        XCTAssertEqual(self.shown(peerId), .unopened)
    }
}
