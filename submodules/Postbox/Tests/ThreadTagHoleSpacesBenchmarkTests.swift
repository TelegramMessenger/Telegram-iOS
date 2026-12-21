import Foundation
import XCTest
@testable import Postbox

/// What a thread's tag spaces (D18 of the proved-store design) cost the hole rules, measured before and after the change
/// (the C4a.1 plan's G4). Runs only in `//submodules/Postbox:PostboxBenchmarks` (`POSTBOX_BENCHMARK=1`), built release
/// (`Make.py test --testConfiguration release_sim_arm64`). Prints one `BENCH` line per case: the median of its samples, in
/// milliseconds.
final class ThreadTagHoleSpacesBenchmarkTests: XCTestCase {
    /// Postbox's thirteen hole tags (TelegramCore's `MessageTags.all`).
    private let holeTags: Set<MessageTags> = Set([1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384].map { MessageTags(rawValue: $0) })
    private let namespace = MessageHistoryTableFixture.messageNamespace
    private let topics = 3000

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["POSTBOX_BENCHMARK"] == "1", "benchmarks run in PostboxBenchmarks")
        try super.setUpWithError()
    }

    private func seed(holeTags: Set<MessageTags>) -> SeedConfiguration {
        return MessageHistoryTableFixture.makeSeedConfiguration(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [MessageHistoryTableFixture.messageNamespace]],
            holeTags: holeTags,
            threadHoles: true
        )
    }

    private var peer: PeerId {
        return MessageHistoryTableFixture.peerId(1)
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

    /// A forum whose `topics` topics each hold one stored message, each topic's hole index initialized.
    private func forum(name: String, holeTags: Set<MessageTags>) -> PostboxFixture {
        let fixture = PostboxFixture(name: name, seedConfiguration: self.seed(holeTags: holeTags))
        let (peer, namespace, topics) = (self.peer, self.namespace, self.topics)
        fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .id(1))
            for topic in 1 ... topics {
                let id = MessageId(peerId: peer, namespace: namespace, id: Int32(1 + topic))
                let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: id, timestamp: Int32(1 + topic), threadId: Int64(topic))], location: .Random)
                let _ = transaction.getHoles(peerId: peer, threadId: Int64(topic), namespace: namespace, space: .everywhere, in: 1 ... 10)
            }
        }
        return fixture
    }

    /// (a) A gap's hole in every space of a forum with 3,000 topics; (b) the first such gap after an upgrade, every
    /// topic's hole index initialized before its tag spaces were seeded; (c) a channel's posts delivered in order one
    /// transaction each, every post in thread 1.
    func testBenchmarkThreadTagSpaces() {
        let (peer, namespace) = (self.peer, self.namespace)

        let warm = self.forum(name: "bench-gap", holeTags: self.holeTags)
        var gap: [Double] = []
        for i in 0 ..< 20 {
            let lo = Int32(10_000 + i * 100)
            gap.append(self.time(warm) { transaction in
                transaction.addHoleInEverySpace(peerId: peer, namespace: namespace, range: lo ... (lo + 50))
            })
        }
        warm.close()
        print("BENCH (a) gap in every space, \(self.topics) topics: \(String(format: "%.2f", self.median(gap))) ms")

        var upgrade: [Double] = []
        for i in 0 ..< 5 {
            let old = self.forum(name: "bench-upgrade-\(i)", holeTags: [])
            old.reopen(seedConfiguration: self.seed(holeTags: self.holeTags))
            upgrade.append(self.time(old) { transaction in
                transaction.addHoleInEverySpace(peerId: peer, namespace: namespace, range: 10_000 ... 10_050)
            })
            old.close()
        }
        print("BENCH (b) first gap after the upgrade, \(self.topics) topics: \(String(format: "%.2f", self.median(upgrade))) ms")

        let channel = PostboxFixture(name: "bench-in-order", seedConfiguration: self.seed(holeTags: self.holeTags))
        channel.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peer, namespace: namespace, anchor: .id(1))
        }
        var inOrder: [Double] = []
        for i in 0 ..< 100 {
            let id = MessageId(peerId: peer, namespace: namespace, id: Int32(2 + i))
            inOrder.append(self.time(channel) { transaction in
                let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: id, timestamp: Int32(2 + i), tags: MessageTags(rawValue: 1), threadId: 1)], location: .InOrder)
            })
        }
        channel.close()
        print("BENCH (c) one in-order post of thread 1: \(String(format: "%.3f", self.median(inOrder))) ms")
    }
}
