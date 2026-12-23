import XCTest
import TelegramApi
@testable import TelegramCore

/// The channel machine (`SyncCore/Channels/`) through the generated Swift bindings (M3 Task 5): a push classified with
/// its span commits guarded by its channel's state, a reset context crosses as a list, and the classification groups a
/// push's channel updates per channel with their spans.
final class LeanChannelCoreTests: XCTestCase {
    private final class Source {}

    private func machine() -> SyncCoreChannelMachineRef {
        return syncCoreChannelInitial(policy: SyncCoreChannelPolicy(limit: 100, kind: .mainApp))
    }

    private func delete(_ channelId: Int64, pts: Int32) -> Api.Update {
        return .updateDeleteChannelMessages(.init(channelId: channelId, messages: [1], pts: pts, ptsCount: 1))
    }

    private func span(_ record: SyncCoreUpdateRecord) -> (UInt64, UInt64)? {
        return record.span.map { ($0.last, $0.count) }
    }

    func testInSequencePushCommitsGuardedByItsChannel() {
        let core = self.machine()
        let update = self.delete(5, pts: 11)
        let groups = syncCoreChannelGroups([.withPts(updates: [update], users: [], chats: [])],
            stored: { _ in SyncCoreChannelState(pts: 10, invalidated: nil) }, reachable: { _ in true })
        XCTAssertEqual(groups.count, 1)
        let source = Source()
        let effects = syncCoreChannelStep(core, .pushed(group: groups[0], source: source))
        XCTAssertEqual(effects.count, 1)
        guard case let .commit(_, plan) = effects[0] else {
            return XCTFail("expected a commit, got \(effects)")
        }
        XCTAssertEqual(plan.origin, .push)
        XCTAssertEqual(plan.channel.apiChannelId, 5)
        XCTAssertEqual(plan.guard?.pts, 10)
        XCTAssertEqual(plan.state.pts, 11)
        XCTAssertTrue(plan.sources.count == 1 && plan.sources[0] === source)
        XCTAssertEqual(plan.updates.count, 1)
        guard let box = plan.updates.first?.content as? SyncCoreUpdateBox, case .updateDeleteChannelMessages = box.update else {
            return XCTFail("the plan's update is not the pushed one")
        }
    }

    func testResetContextCrossesAsAList() {
        let core = self.machine()
        let effects = syncCoreChannelStep(core, .resetAsked(channels: [SyncCoreChannelId(5), SyncCoreChannelId(7),
            SyncCoreChannelId(5)], fromAccount: true))
        let read: [Int64] = effects.compactMap {
            if case let .readState(_, channel) = $0 { return channel.apiChannelId } else { return nil }
        }
        XCTAssertEqual(Set(read), [5, 7])
        XCTAssertEqual(read.count, 2)

        let empty = syncCoreChannelStep(self.machine(), .resetAsked(channels: [], fromAccount: true))
        XCTAssertEqual(empty.count, 1)
        guard case .resetsSettled = empty.first else {
            return XCTFail("an empty account context settles at once, got \(empty)")
        }
    }

    func testClassificationGroupsPerChannelWithSpans() {
        let pinned = Api.Update.updatePinnedChannelMessages(.init(flags: 1 << 0, channelId: 7, messages: [10], pts: 51,
            ptsCount: 1))
        let common = Api.Update.updateDeleteMessages(.init(messages: [1], pts: 3, ptsCount: 1))
        let tooLong = StateSyncApi.updateChannelTooLong(channelId: 9, pts: 40)
        let groups: [UpdateGroup] = [
            .withPts(updates: [self.delete(5, pts: 11), common, pinned], users: [], chats: []),
            .updateChannelPts(channelId: 5, pts: 13, ptsCount: 2),
            .withDate(updates: [tooLong, self.delete(5, pts: 12)], date: 1, users: [], chats: [])
        ]
        let stored: [Int64: SyncCoreChannelState] = [5: SyncCoreChannelState(pts: 10, invalidated: 4)]
        let result = syncCoreChannelGroups(groups, stored: { stored[$0] }, reachable: { $0 != 7 })
        XCTAssertEqual(result.count, 3)

        guard case let .updates(first, firstStored, firstReachable, firstRecords) = result[0] else {
            return XCTFail("expected channel 5's updates first, got \(result)")
        }
        XCTAssertEqual(first.apiChannelId, 5)
        XCTAssertEqual(firstStored?.pts, 10)
        XCTAssertEqual(firstStored?.invalidated, 4)
        XCTAssertTrue(firstReachable)
        XCTAssertEqual(firstRecords.compactMap(self.span).map { $0.0 }, [11, 12, 13])
        XCTAssertEqual(firstRecords.compactMap(self.span).map { $0.1 }, [1, 1, 2])

        guard case let .updates(second, secondStored, secondReachable, secondRecords) = result[1] else {
            return XCTFail("expected channel 7's updates second, got \(result)")
        }
        XCTAssertEqual(second.apiChannelId, 7)
        XCTAssertNil(secondStored)
        XCTAssertFalse(secondReachable)
        XCTAssertEqual(secondRecords.compactMap(self.span).map { $0.0 }, [51])

        guard case let .tooLong(third, _, _, pts) = result[2] else {
            return XCTFail("expected channel 9's too-long last, got \(result)")
        }
        XCTAssertEqual(third.apiChannelId, 9)
        XCTAssertEqual(pts, 40)
    }
}
