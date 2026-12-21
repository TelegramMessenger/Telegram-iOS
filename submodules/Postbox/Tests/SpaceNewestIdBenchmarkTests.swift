import Foundation
import XCTest
@testable import Postbox

/// What reading a history space's newest stored id by id costs a tag fill (Task 8 of the C4a.2 plan): the `.Fill`
/// store's floor and I-2's read at the commit and at the send (TelegramCore's `historyFillSpaceProvenTop`). Runs only in
/// `//submodules/Postbox:PostboxBenchmarks` (`POSTBOX_BENCHMARK=1`), built release (`Make.py test --testConfiguration
/// release_sim_arm64`). Prints one `BENCH` line per case: the median of its samples, in milliseconds, of one fill (its
/// commit's transaction and its send's).
final class SpaceNewestIdBenchmarkTests: XCTestCase {
    private let namespace = MessageHistoryTableFixture.messageNamespace
    private let tag = MessageTags(rawValue: 4)
    private let stored: Int32 = 20_000
    private let samples = 20

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["POSTBOX_BENCHMARK"] == "1", "benchmarks run in PostboxBenchmarks")
        try super.setUpWithError()
    }

    private var peer: PeerId {
        return MessageHistoryTableFixture.peerId(1)
    }

    private func date(_ id: Int32) -> Int32 {
        return 1_000_000 + id * 10
    }

    private func median(_ samples: [Double]) -> Double {
        let sorted = samples.sorted()
        return sorted[sorted.count / 2]
    }

    private func time(_ fixture: PostboxFixture, _ f: @escaping (Transaction) -> Void) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        fixture.transaction { transaction -> Void in
            f(transaction)
        }
        return (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    }

    /// A chat of `stored` messages, ids 1… dated by id, `tagged` of them carrying the tag, and `imported` more above them
    /// dated before the tag's newest (old history imported), none tagged; stored before the chat keeps an anchor (no hole
    /// below any), then `anchor` set.
    private func chat(name: String, tagged: ClosedRange<Int32>, imported: Int32, anchor: MessageHistoryAnchor) -> PostboxFixture {
        let fixture = PostboxFixture(name: name, seedConfiguration: MessageHistoryTableFixture.makeSeedConfiguration(holeTags: [self.tag]))
        let (peer, namespace, tag) = (self.peer, self.namespace, self.tag)
        let messages: [StoreMessage] = (1 ... self.stored).map { id in
            MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: id), timestamp: self.date(id), tags: tagged.contains(id) ? tag : [])
        } + (0 ..< imported).map { i in
            MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: self.stored + 1 + i), timestamp: self.date(tagged.upperBound) - 1 - i % 5)
        }
        for start in stride(from: 0, to: messages.count, by: 1000) {
            fixture.transaction { transaction -> Void in
                let _ = transaction.addMessages(Array(messages[start ..< min(messages.count, start + 1000)]), location: .Random)
            }
        }
        fixture.reopen(seedConfiguration: MessageHistoryTableFixture.makeSeedConfiguration(anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [namespace]], holeTags: [tag]))
        if case .id = anchor {
            fixture.transaction { transaction -> Void in
                transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: anchor)
            }
        }
        return fixture
    }

    /// I-2's read of the tag's newest id (TelegramCore's, floored at the chat's anchor).
    private func newestRead(_ transaction: Transaction, floor: Int32) -> Int32? {
        return transaction.getMessageHistorySpaceNewestId(peerId: self.peer, threadId: nil, namespace: self.namespace, space: .tag(self.tag), floor: floor)
    }

    /// One fill of the tag over `page` (stored already): its commit (the page's `.Fill` store, its floor read inside, then
    /// I-2's read) and its send (I-2's read), timed as one.
    private func fills(_ fixture: PostboxFixture, page: ClosedRange<Int32>, floor: Int32) -> (Double, Int32?) {
        let (peer, namespace, tag) = (self.peer, self.namespace, self.tag)
        let messages = page.map { id in
            MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: id), timestamp: self.date(id), tags: tag)
        }
        var samples: [Double] = []
        var newest: Int32?
        for _ in 0 ..< self.samples {
            let send = self.time(fixture) { transaction in
                newest = self.newestRead(transaction, floor: floor)
            }
            let commit = self.time(fixture) { transaction in
                let _ = transaction.addMessages(messages, location: .Fill(.tag(tag), threadId: nil, range: page))
                newest = self.newestRead(transaction, floor: floor)
            }
            samples.append(send + commit)
        }
        return (self.median(samples), newest)
    }

    /// (A) an anchored chat, its anchor at the top, the tag's newest 5,000 ids below it; (B) no anchor, a rare tag (ten
    /// messages) whose newest is among the chat's oldest; (C) as (B) with 5,000 imported messages above, dated before the
    /// tag's newest; (D) no anchor, a common tag (the oldest 10,000 messages) whose newest is 10,000 ids below the top.
    func testBenchmarkSpaceNewestId() {
        let a = self.chat(name: "bench-newest-a", tagged: 1 ... 15_000, imported: 0, anchor: .id(self.stored))
        let (aTime, aNewest) = self.fills(a, page: 14_951 ... 15_000, floor: self.stored)
        a.close()
        print("BENCH (A) anchored at the top, the tag's newest 5000 below: \(String(format: "%.3f", aTime)) ms (newest \(aNewest.map { "\($0)" } ?? "nil"))")

        let b = self.chat(name: "bench-newest-b", tagged: 1 ... 10, imported: 0, anchor: .none)
        let (bTime, bNewest) = self.fills(b, page: 1 ... 10, floor: 0)
        b.close()
        print("BENCH (B) no anchor, a rare tag at the bottom: \(String(format: "%.3f", bTime)) ms (newest \(bNewest.map { "\($0)" } ?? "nil"))")

        let c = self.chat(name: "bench-newest-c", tagged: 1 ... 10, imported: 5_000, anchor: .none)
        let (cTime, cNewest) = self.fills(c, page: 1 ... 10, floor: 0)
        c.close()
        print("BENCH (C) as (B), 5000 imported above: \(String(format: "%.3f", cTime)) ms (newest \(cNewest.map { "\($0)" } ?? "nil"))")

        let d = self.chat(name: "bench-newest-d", tagged: 1 ... 10_000, imported: 0, anchor: .none)
        let (dTime, dNewest) = self.fills(d, page: 9_951 ... 10_000, floor: 0)
        d.close()
        print("BENCH (D) no anchor, a common tag 10000 below the top: \(String(format: "%.3f", dTime)) ms (newest \(dNewest.map { "\($0)" } ?? "nil"))")
    }
}
