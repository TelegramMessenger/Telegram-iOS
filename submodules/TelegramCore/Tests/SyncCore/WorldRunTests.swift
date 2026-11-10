import XCTest
@testable import TelegramCore

/// The Lean world (`SyncCore/Model/World.lean`, `Run.lean`), compiled: seeded random sessions of the account and
/// channel cores against the model server, with dropped, duplicated and reordered pushes, failed requests, late answers,
/// kills, CHANNEL_PRIVATE and view watches, then quiescence. After every step the store agrees with the server, the
/// account and each channel (`agreesB`, `channelsAgreeB`), and the stored pts has not gone down; the quiesced world is
/// synced, within `World.fullBound` quiescent steps.
final class WorldRunTests: XCTestCase {
    static let oneChat = SyncModelShape(users: [201], basicGroups: [], broadcastChannels: [], megagroups: [], groupMembers: [], forums: [], savedMessages: false, readStates: false, outbox: false, pinned: [], archived: [])
    static let account = SyncModelShape(users: [201, 202], basicGroups: [801], broadcastChannels: [], megagroups: [], groupMembers: [201, 202], forums: [], savedMessages: false, readStates: false, outbox: false, pinned: [], archived: [])
    /// `Shape.small`: a broadcast channel and a megagroup beside the account's chats.
    static let channels = SyncModelShape(users: [201, 202, 203], basicGroups: [801], broadcastChannels: [301], megagroups: [302], groupMembers: [201, 202, 203], forums: [], savedMessages: false, readStates: false, outbox: false, pinned: [], archived: [])
    static let standard = SyncModelLimits(differenceSlice: 20, channelDifferenceTooLong: 60, channelTooLongMessages: 20)
    static let small = SyncModelLimits(differenceSlice: 2, channelDifferenceTooLong: 5, channelTooLongMessages: 2)
    static let steps: UInt64 = 300

    private static func holds(_ summary: SyncModelWorldRunSummary) -> Bool {
        return summary.agreedEveryStep && summary.ptsNeverDecreased && summary.synced && summary.quiescentSteps <= summary.bound
    }

    func testWorldRunsAgreeAndSync() {
        for (shapeName, shape) in [("oneChat", WorldRunTests.oneChat), ("account", WorldRunTests.account), ("channels", WorldRunTests.channels)] {
            for (limitsName, limits) in [("standard", WorldRunTests.standard), ("small", WorldRunTests.small)] {
                for seed in UInt64(1) ... 200 {
                    let summary = syncModelWorldRun(seed: seed, steps: WorldRunTests.steps, shape: shape, limits: limits)
                    if !WorldRunTests.holds(summary) {
                        XCTFail("seed \(seed), \(shapeName), \(limitsName): \(summary)")
                    }
                }
            }
        }
    }

    /// `WORLD_SEEDS=<first>-<last>` from the test environment, skipped without it; `WORLD_SHAPE=account|channels`,
    /// `WORLD_LIMITS=small`, `WORLD_STEPS=<n>` (300). One line per seed, then a summary (`run-world.sh` collects them).
    func testWorldRunsLong() throws {
        let environment = ProcessInfo.processInfo.environment
        let range = environment["WORLD_SEEDS"]?.split(separator: "-").compactMap { UInt64($0) } ?? []
        try XCTSkipIf(range.count != 2 || range[0] > range[1], "WORLD_SEEDS=<first>-<last> is not set")
        let shape: SyncModelShape
        switch environment["WORLD_SHAPE"] {
        case "account":
            shape = WorldRunTests.account
        case "channels":
            shape = WorldRunTests.channels
        default:
            shape = WorldRunTests.oneChat
        }
        let limits = environment["WORLD_LIMITS"] == "small" ? WorldRunTests.small : WorldRunTests.standard
        let steps = environment["WORLD_STEPS"].flatMap { UInt64($0) } ?? WorldRunTests.steps
        var ok = 0
        var reset = 0
        var rejected = 0
        for seed in range[0] ... range[1] {
            let summary = syncModelWorldRun(seed: seed, steps: steps, shape: shape, limits: limits)
            // The account resets the random part wrote (`Choice.commitAccountReset`'s count, kind 13).
            let resets = summary.kindCounts.count > 13 ? summary.kindCounts[13] : 0
            if resets > 0 {
                reset += 1
            }
            if summary.rejections > 0 {
                rejected += 1
            }
            if WorldRunTests.holds(summary) {
                print("WORLD seed=\(seed) result=ok quiescentSteps=\(summary.quiescentSteps) bound=\(summary.bound) resets=\(resets) rejections=\(summary.rejections)")
                ok += 1
            } else {
                print("WORLD seed=\(seed) result=fail \(summary)")
                XCTFail("seed \(seed): \(summary)")
            }
        }
        print("WORLD summary seeds: \(range[1] - range[0] + 1), ok: \(ok), reset: \(reset), rejected: \(rejected)")
    }
}
