import XCTest
import Postbox
@testable import TelegramCore

/// Differential test 3 (unread counters plan 3, Task 1): the Lean counter index (`SyncCore/Model/CounterIndex.lean`)
/// against Postbox's `MessageCountersIndex`. Seeded random operations on two keys (two chats, mentions), each one
/// Postbox transaction through the `Transaction` operations that address ids of unstored messages: a reset with its
/// answer's members stored after it, a membership, a deletion, a fill, a confirmation. After every operation the key's
/// canonical text (count, known members, lowest, confirmed, members, holes, version) is the Lean index's. A disagreement is
/// fixed in the Lean index, unless it is Postbox's defect.
final class CounterIndexDifferentialTests: XCTestCase {
    private var fixture: StateSyncFixture!

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.fixture = try StateSyncFixture(name: "counter-index")
    }

    override func tearDown() {
        if let fixture = self.fixture {
            XCTAssertTrue(fixture.close(), "the Postbox was still retained at close")
        }
        self.fixture = nil
        super.tearDown()
    }

    /// SplitMix64, as the model's `Rng`.
    private struct Rng {
        var state: UInt64

        mutating func below(_ n: UInt64) -> UInt64 {
            self.state = self.state &+ 0x9E3779B97F4A7C15
            var z = self.state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            return n == 0 ? 0 : z % n
        }
    }

    private static func distinct(_ ids: [UInt64]) -> [UInt64] {
        var seen = Set<UInt64>()
        return ids.filter { seen.insert($0).inserted }
    }

    private static func randomOp(_ rng: inout Rng) -> SyncModelIndexOp {
        let kind = rng.below(10)
        let a = rng.below(36)
        let b = rng.below(12)
        let c = rng.below(7)
        let d = rng.below(4)
        switch kind {
        case 0:
            let top = a % 31
            let members = distinct((0 ..< d).compactMap { k in top >= 1 + k * 3 ? top - k * 3 : nil })
            return .reset(top: top, count: c, confirmed: d % 2 == 0, members: members)
        case 1, 2, 3:
            return .member(id: a % 35 + 1, isMember: b % 2 == 0)
        case 4, 5:
            return .delete(id: a % 35 + 1)
        case 6, 7:
            let lo = a % 30 + 1
            let members = distinct((0 ..< d).map { k in lo + (k * 5 + c) % (b + 1) })
            return .fill(lo: lo, hi: lo + b, members: members, count: c == 6 ? nil : c)
        default:
            return .confirm(confirmed: b % 2 == 0)
        }
    }

    private func apply(_ op: SyncModelIndexOp, key: MessageCounterKey) {
        let _ = self.fixture.transaction { transaction -> Void in
            switch op {
            case let .reset(top, count, confirmed, members):
                transaction.resetMessageCounter(key, holeUpperBound: Int32(top), count: Int32(count), confirmed: confirmed, answerMessageIds: members.map { Int32($0) })
                for id in members {
                    transaction.setUnstoredMessageCounterMembership(key, id: Int32(id), isMember: true)
                }
            case let .member(id, isMember):
                transaction.setUnstoredMessageCounterMembership(key, id: Int32(id), isMember: isMember)
            case let .delete(id):
                transaction.deleteMessages([MessageId(peerId: key.peerId, namespace: Namespaces.Message.Cloud, id: Int32(id))], forEachMedia: nil)
            case let .fill(lo, hi, members, count):
                transaction.fillMessageCounterHole(key, range: Int32(lo) ... Int32(hi), memberIds: members.map { Int32($0) }, count: count.map { Int32($0) })
            case let .confirm(confirmed):
                transaction.setMessageCounterConfirmed(key, confirmed: confirmed)
            }
        }
    }

    private func canonical(_ key: MessageCounterKey) -> String {
        return self.fixture.transaction { transaction -> String in
            guard let stats = transaction.getMessageCounterStats(key) else {
                return "none"
            }
            let members = transaction.getMessageCounterMembers(key, from: 1, limit: 0)
            let holes = transaction.getMessageCounterHoles(key).map { "\($0.lowerBound)-\($0.upperBound)" }
            let version = transaction.getMessageCounterVersion(key).map { "\($0)" } ?? "-"
            return "count=\(stats.count) known=\(stats.knownMembers) lowest=\(stats.lowest.map { "\($0)" } ?? "-") confirmed=\(stats.confirmed) members=[\(members.map { "\($0)" }.joined(separator: ", "))] holes=[\(holes.joined(separator: ", "))] version=\(version)"
        } ?? "no transaction"
    }

    func testTheIndexAgreesWithPostbox() {
        for seed in UInt64(1) ... 200 {
            var rng = Rng(state: seed)
            let keys = [0, 1].map { offset in
                MessageCounterKey(peerId: StateSyncFixture.userPeerId(Int64(10_000 + seed * 2) + Int64(offset)), threadId: nil, kind: .mention)
            }
            let ops = keys.map { _ in (0 ..< 40).map { _ in CounterIndexDifferentialTests.randomOp(&rng) } }
            let expected = ops.map { syncModelCounterIndexRun(ops: $0) }
            var failed = false
            for step in 0 ..< 40 where !failed {
                for k in 0 ..< keys.count where !failed {
                    self.apply(ops[k][step], key: keys[k])
                    let postbox = self.canonical(keys[k])
                    if postbox != expected[k][step] {
                        XCTFail("seed \(seed), key \(k), op \(step) \(ops[k][step]): Postbox \(postbox), Lean \(expected[k][step]); ops \(ops[k].prefix(step + 1))")
                        failed = true
                    }
                }
            }
        }
    }
}
