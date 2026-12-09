import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

final class AyuGramArchiveIntegrationTests: StateSyncTestCase {
    private var previous: [AyuGramFeature: Bool] = [:]

    override func setUpWithError() throws {
        try super.setUpWithError()
        for feature in AyuGramFeature.allCases {
            previous[feature] = AyuGramFeatures.isEnabled(feature)
            AyuGramFeatures.setEnabled(false, for: feature)
        }
    }

    override func tearDown() {
        for (feature, value) in previous { AyuGramFeatures.setEnabled(value, for: feature) }
        super.tearDown()
    }

    private func archive() -> [AyuGramArchiveRecord] {
        return fixture.wait(_internal_ayuGramArchive(postbox: fixture.postbox) |> take(1)) ?? []
    }

    func testArchivePreferencesRoundTripPreservesBothKindsAndRecordIdentity() throws {
        var state = AyuGramArchiveState()
        for kind in [AyuGramArchiveRecord.Kind.deleted, .edited] {
            state.append(AyuGramArchiveRecord(
                peerId: Int64.max, messageId: Int32.max, timestamp: baseDate,
                capturedAt: baseDate + 1, chatTitle: "Чат 🪽", author: "Автор",
                text: "before \(kind.rawValue)", kind: kind, savedAttachmentNames: ["photo.jpg", "file.bin"]
            ))
        }
        let entry = try XCTUnwrap(PreferencesEntry(state))
        let restored = try XCTUnwrap(PreferencesEntry(data: entry.data).get(AyuGramArchiveState.self))
        XCTAssertEqual(restored, state)
        XCTAssertEqual(restored.records.map { $0.kind }, [.deleted, .edited])
        XCTAssertEqual(restored.records.map { $0.id }, state.records.map { $0.id })
        let empty = try XCTUnwrap(PreferencesEntry(AyuGramArchiveState()))
        XCTAssertEqual(empty.get(AyuGramArchiveState.self), AyuGramArchiveState())
    }

    func testReceivedDeleteArchivesTextAndStillAdvancesSync() {
        let peer = seedUserChat(500)
        fixture.storeMessage(peerId: peer, id: 12, timestamp: baseDate, authorId: peer, text: "before deletion")
        AyuGramFeatures.setEnabled(true, for: .antiDelete)
        launchIdle()
        server.push(StateSyncApi.updates([
            .updateDeleteMessages(.init(messages: [12], pts: 101, ptsCount: 1))
        ], date: baseDate + 20, seq: 0))
        drainOperationQueue()
        XCTAssertEqual(fixture.accountState()?.state?.pts, 101)
        XCTAssertNil(fixture.message(messageId(peer, 12)))
        XCTAssertEqual(archive().map { $0.text }, ["before deletion"])
        XCTAssertEqual(archive().first?.kind, .deleted)
    }

    func testReceivedEditArchivesPreviousTextAndAppliesNewText() {
        let peer = seedUserChat(500)
        fixture.storeMessage(peerId: peer, id: 12, timestamp: baseDate, authorId: peer, text: "original")
        AyuGramFeatures.setEnabled(true, for: .antiEdit)
        launchIdle()
        server.push(StateSyncApi.updates([
            .updateEditMessage(.init(message: StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: baseDate, text: "new text"), pts: 101, ptsCount: 1))
        ], users: [StateSyncApi.user(id: 500, firstName: "U500")], date: baseDate + 20, seq: 0))
        drainOperationQueue()
        XCTAssertEqual(fixture.message(messageId(peer, 12))?.text, "new text")
        XCTAssertEqual(archive().map { $0.text }, ["original"])
        XCTAssertEqual(archive().first?.kind, .edited)
    }

    func testMissingMessagesAndDisabledArchiveStoreNothing() {
        let peer = seedUserChat(500)
        fixture.storeMessage(peerId: peer, id: 12, timestamp: baseDate, authorId: peer, text: "stored")
        fixture.transaction { transaction -> Void in
            ayuGramArchiveMessages(transaction: transaction, ids: [self.messageId(peer, 12)], kind: .deleted)
        }
        XCTAssertTrue(archive().isEmpty)
        AyuGramFeatures.setEnabled(true, for: .antiDelete)
        fixture.transaction { transaction -> Void in
            ayuGramArchiveMessages(transaction: transaction, ids: [self.messageId(peer, 99)], kind: .deleted)
        }
        XCTAssertTrue(archive().isEmpty)
    }

    func testAntiReadLeavesReadMarkAndPendingPushUntouched() {
        let peer = seedUserChat(500)
        fixture.storeMessage(peerId: peer, id: 12, timestamp: baseDate, authorId: peer, text: "unread")
        fixture.seedReadState(peerId: peer, maxIncomingReadId: 11, maxOutgoingReadId: 0, maxKnownId: 12, count: 1)
        AyuGramFeatures.setEnabled(true, for: .antiRead)
        fixture.transaction { transaction -> Void in
            guard let storedPeer = transaction.getPeer(peer) else { return XCTFail("missing peer") }
            _internal_readPeerHistoryToTopInteractively(transaction: transaction, peer: storedPeer, principalNamespace: Namespaces.Message.Cloud)
        }
        let state = fixture.transaction { $0.getPeerReadStates(peer)?.first(where: { $0.0 == Namespaces.Message.Cloud })?.1 }
        XCTAssertEqual(state ?? nil, .idBased(maxIncomingReadId: 11, maxOutgoingReadId: 0, maxKnownId: 12, count: 1, markedUnread: false))
    }

    func testObservationPreferencesRoundTripAndDistinctReadCheckpoints() throws {
        var state = AyuGramObservationState()
        state.append(AyuGramObservationRecord(peerId: Int64.max, title: "Чат 🪽", kind: "read", messageId: 12, timestamp: baseDate, observedAt: baseDate + 1, approximate: true))
        state.append(AyuGramObservationRecord(peerId: 500, title: "Онлайн", kind: "online", timestamp: baseDate, observedAt: baseDate + 1, approximate: true))
        let entry = try XCTUnwrap(PreferencesEntry(state))
        XCTAssertEqual(PreferencesEntry(data: entry.data).get(AyuGramObservationState.self), state)
    }

    func testExcludedChatDoesNotEnterArchive() {
        let peer = seedUserChat(500)
        fixture.storeMessage(peerId: peer, id: 12, timestamp: baseDate, authorId: peer, text: "excluded")
        let wasExcluded = !AyuGramFeatures.savesChat(peer.toInt64())
        let previousTitle = AyuGramFeatures.excludedChats()[String(peer.toInt64())] ?? ""
        AyuGramFeatures.setExcludedChat(peer.toInt64(), title: "excluded", excluded: true)
        defer { AyuGramFeatures.setExcludedChat(peer.toInt64(), title: previousTitle, excluded: wasExcluded) }
        AyuGramFeatures.setEnabled(true, for: .antiDelete)
        fixture.transaction { transaction -> Void in
            ayuGramArchiveMessages(transaction: transaction, ids: [self.messageId(peer, 12)], kind: .deleted)
        }
        XCTAssertTrue(archive().isEmpty)
    }

}
