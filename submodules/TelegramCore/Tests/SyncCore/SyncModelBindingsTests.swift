import XCTest
@testable import TelegramCore

/// The Lean model server (`SyncCore/Model/`, linked only into the tests) through its generated Swift bindings: start-up
/// after the core, a mutation's log entry, a request's signs and options, an answer read back.
final class SyncModelBindingsTests: XCTestCase {
    private let baseDate: UInt64 = 1_700_000_000
    private let limits = SyncModelLimits(differenceSlice: 20, channelDifferenceTooLong: 60, channelTooLongMessages: 20)

    private func smallWorld() -> SyncModelServerRef {
        return syncModelMake(shape: SyncModelShape(users: [201, 202, 203], basicGroups: [801], broadcastChannels: [301], megagroups: [302], groupMembers: [201, 202, 203], forums: [], savedMessages: false, readStates: false, outbox: false, pinned: [], archived: []), baseDate: self.baseDate)
    }

    func testTheModelStartsAfterTheCore() {
        LeanSyncModel.ensureInitialized()
        LeanSyncModel.ensureInitialized()
        let summary = syncModelSummary(server: self.smallWorld())
        XCTAssertEqual(summary.pts, 1)
        XCTAssertEqual(summary.qts, 0)
        XCTAssertEqual(summary.seq, 1)
        XCTAssertEqual(summary.date, self.baseDate)
        XCTAssertEqual(summary.channels.map { [$0.channelId, $0.pts, $0.delivered] }, [[301, 1, 1], [302, 1, 1]])
    }

    func testAMutationReturnsItsLogEntry() {
        let server = self.smallWorld()
        guard let entry = syncModelReceive(server: server, chat: .user(id: 201), fromUser: nil) else {
            return XCTFail("no log entry")
        }
        XCTAssertEqual(entry.pts, 2)
        XCTAssertEqual(entry.ptsCount, 1)
        guard case let .newMessage(message) = entry.event else {
            return XCTFail("not a new message: \(entry.event)")
        }
        XCTAssertEqual(message.id, 1)
        XCTAssertEqual(message.author, 201)
        XCTAssertEqual(message.date, self.baseDate + 1)
        XCTAssertEqual(syncModelSummary(server: server).pts, 2)
    }

    func testRequestsCrossWithSignsAndOptions() {
        let history = syncModelDescribe(request: .getHistory(peer: .user(id: 201), offsetId: 0, addOffset: -10, limit: 100, maxId: 0, minId: 0))
        XCTAssertTrue(history.contains("-10"), history)
        let noLimit = syncModelDescribe(request: .getDifference(pts: 5, ptsLimit: nil, ptsTotalLimit: nil, date: 0, qts: 0))
        XCTAssertTrue(noLimit.contains("none"), noLimit)
        let limited = syncModelDescribe(request: .getDifference(pts: 5, ptsLimit: nil, ptsTotalLimit: 40, date: 0, qts: 0))
        XCTAssertTrue(limited.contains("some 40"), limited)
        let dialogs = syncModelDescribe(request: .getDialogs(folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: .selfUser, limit: 1))
        XCTAssertTrue(dialogs.contains("selfUser"), dialogs)
    }

    func testAnAnswerReadsBack() {
        let server = self.smallWorld()
        let _ = syncModelReceive(server: server, chat: .user(id: 201), fromUser: nil)
        guard case let .messages(entries)? = syncModelAnswer(server: server, limits: self.limits, request: .getHistory(peer: .user(id: 201), offsetId: 0, addOffset: 0, limit: 100, maxId: 0, minId: 0)), entries.count == 1, case let .message(message) = entries[0] else {
            return XCTFail("no one-message history")
        }
        XCTAssertEqual(message.id, 1)
        XCTAssertEqual(message.fromId, 201)
        XCTAssertFalse(message.outgoing)

        let _ = syncModelReceive(server: server, chat: .channel(id: 301), fromUser: nil)
        guard case let .dialogs(dialogs, _)? = syncModelAnswer(server: server, limits: self.limits, request: .getDialogs(folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100)) else {
            return XCTFail("no full chat list")
        }
        let channelPts = dialogs.compactMap { dialog -> UInt64?? in
            if case .channel = dialog.peer {
                return .some(dialog.pts)
            }
            return nil
        }
        let userPts = dialogs.compactMap { dialog -> UInt64?? in
            if case .user = dialog.peer {
                return .some(dialog.pts)
            }
            return nil
        }
        XCTAssertEqual(channelPts, [2])
        XCTAssertEqual(userPts, [nil])
    }
}
