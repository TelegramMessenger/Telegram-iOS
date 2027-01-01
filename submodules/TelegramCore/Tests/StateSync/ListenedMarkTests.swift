import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"

/// A voice or round video message played here or on another device stays listened when an answer made before that
/// arrives (`mergeMessageAttributes`). Helpers are in HistoryFillReconciliationTests.swift.
final class ListenedMarkTests: StateSyncTestCase {
    /// A voice message in the chat with `userId`; `media_unread` (flags.5) until it is played.
    private func voiceMessage(_ id: Int32, userId: Int64 = 500, listened: Bool) -> Api.Message {
        let document = Api.Document.document(.init(flags: 0, id: 9000 + Int64(id), accessHash: 1, fileReference: Buffer(), date: self.baseDate, mimeType: "audio/ogg", size: 100, thumbs: nil, videoThumbs: nil, dcId: 2, attributes: [
            .documentAttributeAudio(.init(flags: 1 << 10, duration: 3, title: nil, performer: nil, waveform: nil))
        ]))
        let media = Api.MessageMedia.messageMediaDocument(.init(flags: 1 << 0, document: document, altDocuments: nil, videoCover: nil, videoTimestamp: nil, ttlSeconds: nil))
        guard case let .message(data) = StateSyncApi.privateMessage(id: id, peerUserId: userId, fromUserId: userId, date: self.baseDate + id, media: media) else {
            fatalError()
        }
        if !listened {
            data.flags |= 1 << 5
        }
        return .message(data)
    }

    private func isListened(_ peerId: PeerId, _ id: Int32) -> Bool? {
        return self.fixture.message(self.messageId(peerId, id))?.attributes.compactMap { ($0 as? ConsumableContentMessageAttribute)?.consumed }.first
    }

    /// Message 12, not listened yet, comes with a first fill; a second request for the history is then left in flight.
    private func openChatWithARequestInFlight() -> (PeerId, () -> Void) {
        self.launchIdle()
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([self.voiceMessage(12, listened: false)])))
        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))
        XCTAssertEqual(self.isListened(peerId, 12), false)

        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))
        XCTAssertTrue(self.server.waitForRequest(getHistory, count: 2))
        return (peerId, {
            XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.messages([self.voiceMessage(12, listened: false)]))))
            results.wait { !$0.isEmpty }
        })
    }

    func testAMessagePlayedHereStaysListened() {
        let (peerId, answer) = self.openChatWithARequestInFlight()
        let _ = self.fixture.wait(_internal_markMessageContentAsConsumedInteractively(postbox: self.fixture.postbox, messageId: self.messageId(peerId, 12)))
        XCTAssertEqual(self.isListened(peerId, 12), true)

        answer()

        XCTAssertEqual(self.isListened(peerId, 12), true)
    }

    func testAMessagePlayedOnAnotherDeviceStaysListened() {
        let (peerId, answer) = self.openChatWithARequestInFlight()
        self.server.push(StateSyncApi.updates([.updateReadMessagesContents(.init(flags: 0, messages: [12], pts: 101, ptsCount: 1, date: nil))], date: self.baseDate + 20, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.isListened(peerId, 12), true)

        answer()

        XCTAssertEqual(self.isListened(peerId, 12), true)
    }

    func testAnAnswerMarksAMessageListened() {
        let (peerId, answer) = self.openChatWithARequestInFlight()
        answer()
        XCTAssertEqual(self.isListened(peerId, 12), false)

        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([self.voiceMessage(12, listened: true)])))
        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))
        XCTAssertEqual(self.isListened(peerId, 12), true)
    }
}
