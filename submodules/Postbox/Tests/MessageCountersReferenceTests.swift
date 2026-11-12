import Foundation
import XCTest
@testable import Postbox

/// The counter index against a reference: a small server model drives a client through random sessions in which every
/// change reaches the client (new messages, membership changes, deletes, resets, history stores, hole fills), and after
/// every operation the key's invariants hold, a confirmed count equals the server's, and outside the holes the known
/// members are exactly the server's.
final class MessageCountersReferenceTests: XCTestCase {
    private var fixture: PostboxFixture!

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "MessageCountersReferenceTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private struct Random {
        var state: UInt64

        mutating func next(_ bound: Int) -> Int {
            self.state = self.state &* 6364136223846793005 &+ 1442695040888963407
            return Int((self.state >> 33) % UInt64(bound))
        }
    }

    private struct Snapshot {
        let stats: MessageCounterStats?
        let holes: [ClosedRange<MessageId.Id>]
        let members: [MessageId.Id]
    }

    private func snapshot(_ key: MessageCounterKey) -> Snapshot {
        return self.fixture.transaction { transaction in
            return Snapshot(stats: transaction.getMessageCounterStats(key), holes: transaction.getMessageCounterHoles(key), members: transaction.getMessageCounterMembers(key, from: Int32.min, limit: 0))
        }!
    }

    /// The spec's invariants for a key with stats.
    private func assertCounterInvariants(_ snapshot: Snapshot, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let stats = snapshot.stats else {
            return
        }
        XCTAssertGreaterThanOrEqual(stats.count, stats.knownMembers, context, file: file, line: line)
        if snapshot.holes.isEmpty {
            XCTAssertEqual(stats.count, stats.knownMembers, "no hole: the count is the known members; " + context, file: file, line: line)
        }
        XCTAssertEqual(Int(stats.knownMembers), snapshot.members.count, "knownMembers counts the members; " + context, file: file, line: line)
        XCTAssertEqual(stats.lowest, snapshot.members.first, "lowest is the lowest member; " + context, file: file, line: line)
        XCTAssertEqual(snapshot.members, snapshot.members.sorted(), context, file: file, line: line)
        for (lhs, rhs) in zip(snapshot.holes, snapshot.holes.dropFirst()) {
            XCTAssertLessThan(lhs.upperBound, rhs.lowerBound, "holes ascending and disjoint; " + context, file: file, line: line)
        }
    }

    private func message(peerId: PeerId, id: MessageId.Id, isMember: Bool) -> StoreMessage {
        let media: [Media] = isMember ? [FixtureMedia(id: MediaId(namespace: 7, id: peerId.toInt64() &* 100_000 &+ Int64(id)), label: "counter:mention")] : []
        return MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peerId, namespace: PostboxFixture.messageNamespace, id: id), timestamp: id, media: media)
    }

    func testStatsAndKeysSurviveAMemoryCacheClear() {
        let peerId = MessageHistoryTableFixture.peerId(1)
        let key = MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention)
        let first = self.message(peerId: peerId, id: 120, isMember: true)
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 2, confirmed: true, answerMessageIds: [])
            let _ = transaction.addMessages([first], location: .Random)
        }
        let before = self.snapshot(key)
        XCTAssertEqual(before.stats, MessageCounterStats(count: 3, knownMembers: 1, lowest: 120, confirmed: true))
        self.fixture.postbox.clearCaches()
        let after = self.snapshot(key)
        XCTAssertEqual(after.stats, before.stats, "the stats decode from their committed row")
        XCTAssertEqual(after.holes, [1 ... 100])
        // The key is found again for the peer after the caches went (keysWithStats over committed rows).
        let second = self.message(peerId: peerId, id: 130, isMember: true)
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages([second], location: .Random)
        }
        XCTAssertEqual(self.snapshot(key).stats?.count, 4)
    }

    func testRandomSessionsAgreeWithTheServer() {
        var steps = 0
        for seed in 1 ... 120 {
            steps += self.runSession(seed: seed, operations: 40)
            if self.failures > 0 {
                return
            }
        }
        XCTAssertGreaterThan(steps, 120 * 30, "the sessions ran their operations")
    }

    /// The failures recorded so far in this test (`hasSucceeded` is false until the run stops).
    private var failures: Int {
        return self.testRun?.totalFailureCount ?? 0
    }

    /// Runs one session; returns how many operations it applied.
    @discardableResult
    private func runSession(seed: Int, operations: Int) -> Int {
        var random = Random(state: UInt64(seed) &* 0x9E3779B97F4A7C15)
        let peerId = MessageHistoryTableFixture.peerId(Int64(1000 + seed))
        let key = MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention)
        // The server: id → member, for the messages that exist.
        var server: [MessageId.Id: Bool] = [:]
        var maxId: MessageId.Id = 0
        var stored = Set<MessageId.Id>()
        for _ in 0 ..< 10 {
            maxId += 1
            server[maxId] = random.next(3) == 0
        }

        func existing() -> MessageId.Id? {
            let ids = server.keys.sorted()
            return ids.isEmpty ? nil : ids[random.next(ids.count)]
        }

        func reset() -> String {
            let top = maxId
            let count = Int32(server.values.filter { $0 }.count)
            let answer: StoreMessage? = server[top].map { self.message(peerId: peerId, id: top, isMember: $0) }
            self.fixture.transaction { transaction in
                transaction.resetMessageCounter(key, holeUpperBound: top, count: count, confirmed: true, answerMessageIds: answer == nil ? [] : [top])
                if let answer {
                    let _ = transaction.addMessages([answer], location: .Random)
                }
            }
            if answer != nil {
                stored.insert(top)
            }
            return "reset top \(top) count \(count)"
        }

        var log: [String] = [reset()]
        var applied = 0
        for step in 0 ..< operations {
            let description: String
            switch random.next(6) {
            case 0:
                maxId += 1
                let id = maxId
                let isMember = random.next(2) == 0
                server[id] = isMember
                let message = self.message(peerId: peerId, id: id, isMember: isMember)
                self.fixture.transaction { transaction in
                    let _ = transaction.addMessages([message], location: .Random)
                }
                stored.insert(id)
                description = "new \(id) member \(isMember)"
            case 1:
                guard let id = existing() else {
                    continue
                }
                let isMember = !(server[id] ?? false)
                server[id] = isMember
                if stored.contains(id) {
                    let replacement = self.message(peerId: peerId, id: id, isMember: isMember)
                    self.fixture.transaction { transaction in
                        transaction.updateMessage(MessageId(peerId: peerId, namespace: PostboxFixture.messageNamespace, id: id), update: { current in
                            return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: current.threadId, timestamp: current.timestamp, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: replacement.media))
                        })
                    }
                } else {
                    self.fixture.transaction { transaction in
                        transaction.setUnstoredMessageCounterMembership(key, id: id, isMember: isMember)
                    }
                }
                description = "toggle \(id) → member \(isMember) (stored \(stored.contains(id)))"
            case 2:
                guard let id = existing() else {
                    continue
                }
                server.removeValue(forKey: id)
                let wasStored = stored.remove(id) != nil
                self.fixture.transaction { transaction in
                    transaction.deleteMessages([MessageId(peerId: peerId, namespace: PostboxFixture.messageNamespace, id: id)], forEachMedia: nil)
                }
                description = "delete \(id) (stored \(wasStored))"
            case 3:
                description = reset()
            case 4:
                let unstored = server.keys.filter { !stored.contains($0) }.sorted()
                if unstored.isEmpty {
                    continue
                }
                let id = unstored[random.next(unstored.count)]
                let message = self.message(peerId: peerId, id: id, isMember: server[id]!)
                self.fixture.transaction { transaction in
                    let _ = transaction.addMessages([message], location: .Random)
                }
                stored.insert(id)
                description = "history store \(id)"
            default:
                let lower = MessageId.Id(1 + random.next(Int(maxId)))
                let upper = min(maxId, lower + MessageId.Id(random.next(8)))
                let members = server.filter { $0.value && $0.key >= lower && $0.key <= upper }.keys.sorted()
                let pageMessages = members.filter { !stored.contains($0) }.map { self.message(peerId: peerId, id: $0, isMember: true) }
                let count = Int32(server.values.filter { $0 }.count)
                self.fixture.transaction { transaction in
                    let _ = transaction.addMessages(pageMessages, location: .Random)
                    transaction.fillMessageCounterHole(key, range: lower ... upper, memberIds: members, count: count)
                }
                stored.formUnion(members)
                description = "fill \(lower)...\(upper) members \(members) count \(count)"
            }
            log.append(description)
            applied += 1

            let snapshot = self.snapshot(key)
            let context = "seed \(seed), step \(step): " + log.suffix(6).joined(separator: "; ")
            self.assertCounterInvariants(snapshot, context)
            guard let stats = snapshot.stats else {
                XCTFail("no stats after a reset; " + context)
                return applied
            }
            let serverMembers = server.filter { $0.value }.keys.sorted()
            if stats.confirmed {
                XCTAssertEqual(Int(stats.count), serverMembers.count, "a confirmed count is the server's; " + context)
            }
            XCTAssertTrue(Set(snapshot.members).isSubset(of: Set(serverMembers)), "every known member is a server member: \(snapshot.members) vs \(serverMembers); " + context)
            for id in 1 ... max(maxId, 1) where !snapshot.holes.contains(where: { $0.contains(id) }) {
                XCTAssertEqual(snapshot.members.contains(id), server[id] ?? false, "outside the holes, id \(id) is known exactly; " + context)
            }
            if self.failures > 0 {
                return applied
            }
        }
        return applied
    }
}
