import Foundation
import XCTest
@testable import Postbox

/// `PostboxIndexRules.checked` (P8 of the C4a.2 plan): Postbox's Swift rules write, and each of an anchored chat's rules
/// is checked against the Lean index's decision, applied in memory to the chat's index as it was before the rule.
final class IndexSideBySideTests: XCTestCase {
    /// What the check reported (its hooks), on the Postbox's queue.
    private final class Report {
        private let lock = NSLock()
        private var recordedFailures: [String] = []
        private var recordedChecks: [PostboxIndexRule] = []

        func fail(_ message: String) {
            self.lock.lock()
            self.recordedFailures.append(message)
            self.lock.unlock()
        }

        func check(_ rule: PostboxIndexRule) {
            self.lock.lock()
            self.recordedChecks.append(rule)
            self.lock.unlock()
        }

        var failures: [String] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.recordedFailures
        }

        var checked: [PostboxIndexRule] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.recordedChecks
        }

        func hooks(perturb: ((PostboxIndexRule, [SyncIndexPrim]) -> [SyncIndexPrim])? = nil) -> PostboxIndexCheckHooks {
            return PostboxIndexCheckHooks(failure: self.fail, checked: self.check, perturb: perturb)
        }
    }

    private typealias Chat = ProvedIndexRulesTests.Chat
    private typealias Step = ProvedIndexRulesTests.Step

    /// `steps` on a fresh Postbox under `rules`; the chats' text at the end (`ProvedIndexRulesTests.text`).
    private func run(_ rules: PostboxIndexRules, seed: SeedConfiguration, chats: [Chat], steps: [Step], hooks: PostboxIndexCheckHooks = PostboxIndexCheckHooks(), observer: PostboxIndexDecisionObserver? = nil, file: StaticString = #filePath, line: UInt = #line) -> String {
        let fixture = PostboxFixture(name: "index-side-by-side-\(rules)", seedConfiguration: seed, indexRules: rules, indexDecisionObserver: observer, indexCheckHooks: hooks)
        return ProvedIndexRulesTests.run(fixture, chats: chats, steps: steps, file: file, line: line)
    }

    /// The every-rule scenario (`ProvedIndexRulesTests.everyRuleScenario`) under `.checked`: no difference; one check
    /// per decision `.lean` makes, in its order (a rule inside a checked rule is part of it: the Swift segment the
    /// decision replaces); the store as `.swift` leaves it, so the Lean decisions, read and never applied, write nothing.
    func testCheckedModeAgreesOnEveryRule() {
        let (seed, chats, steps) = ProvedIndexRulesTests.everyRuleScenario()
        let lock = NSLock()
        var leanRules: [PostboxIndexRule] = []
        let _ = self.run(.lean, seed: seed, chats: chats, steps: steps, observer: { decision in
            lock.lock()
            leanRules.append(decision.rule)
            lock.unlock()
        })
        let swift = self.run(.swift, seed: seed, chats: chats, steps: steps)
        let report = Report()
        let checked = self.run(.checked, seed: seed, chats: chats, steps: steps, hooks: report.hooks())
        XCTAssertEqual(report.failures, [])
        XCTAssertEqual(report.checked, leanRules)
        XCTAssertEqual(Set(report.checked), Set(PostboxIndexRule.allCases))
        XCTAssertEqual(checked, swift)
    }

    /// A Lean decision's writes changed before the check applies them (an extra hole at 30 in the main history of an
    /// out-of-order store): the check reports the difference, naming the rule and both results.
    func testCheckedModeCatchesADifference() {
        let a = ProvedIndexRulesTests.peerA
        let report = Report()
        let _ = self.run(.checked, seed: ProvedIndexRulesTests.seed(), chats: [Chat(peerId: a)], steps: [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, [1, 2, 3, 4, 5], .InOrder),
            ProvedIndexRulesTests.store(a, [9], .Random)
        ], hooks: report.hooks(perturb: { rule, prims in
            return rule == .random ? prims + [.addIn(sp: SyncIndexSpace(thread: 0, tag: 0, custom: 0), lo: 30, hi: 30)] : prims
        }))
        XCTAssertEqual(report.failures.count, 1, "\(report.failures)")
        let failure = report.failures.first ?? ""
        XCTAssertTrue(failure.contains("rule random"), failure)
        XCTAssertTrue(failure.contains("space 0/0 [6-8,30] vs [6-8]"), failure)
        XCTAssertTrue(report.checked.contains(.random))
    }

    /// A fill of a topic's tag space no read seeded first, its page above the space's floor: Postbox's Swift reads the
    /// space below the page, which seeds it (one hole over every id, the metadata key set), once; the Lean view reads no
    /// hole of it, so the check, comparing that space absent before as one hole over every id, agrees, and the store ends
    /// as `.swift` leaves it.
    func testCheckedModeSeedsAFreshSpaceOnce() {
        let a = ProvedIndexRulesTests.peerA
        let tagA = ProvedIndexRulesTests.tagA
        let chats = [Chat(peerId: a, threads: [1])]
        let steps: [Step] = [
            ProvedIndexRulesTests.clean(a, threads: [1]),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 7, tags: tagA, thread: 1)], .Fill(.tag(tagA), threadId: 1, range: 3 ... 9))
        ]
        let seed = ProvedIndexRulesTests.seed()
        let swift = self.run(.swift, seed: seed, chats: chats, steps: steps)
        let report = Report()
        let checked = self.run(.checked, seed: seed, chats: chats, steps: steps, hooks: report.hooks())
        XCTAssertEqual(report.failures, [])
        XCTAssertTrue(report.checked.contains(.fill), "\(report.checked)")
        XCTAssertEqual(checked, swift)
        XCTAssertTrue(checked.contains("thread 1 own") && !checked.contains("t2 unseeded"), checked)
    }

    /// A batch's repeated id in two threads, which `.lean` and Postbox's Swift hole differently (Swift also holes the
    /// thread the message no longer lies in; `ProvedIndexRulesTests.testARepeatedIdInTwoThreadsHolesTheStoredOnesThread`):
    /// the check leaves that store to Swift unchecked, and checks the rest.
    func testCheckedModeLeavesARepeatedIdInTwoThreadsUnchecked() {
        let a = ProvedIndexRulesTests.peerA
        let namespace = ProvedIndexRulesTests.namespace
        let chats = [Chat(peerId: a, threads: [7, 8])]
        let steps: [Step] = [
            ProvedIndexRulesTests.clean(a),
            ProvedIndexRulesTests.store(a, Array(1 ... 3), .InOrder),
            { transaction in
                let _ = transaction.getHoles(peerId: a, threadId: 7, namespace: namespace, space: .everywhere, in: 1 ... 60)
                let _ = transaction.getHoles(peerId: a, threadId: 8, namespace: namespace, space: .everywhere, in: 1 ... 60)
            },
            ProvedIndexRulesTests.clean(a, threads: [7, 8]),
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 9, thread: 7), ProvedIndexRulesTests.message(a, 9, thread: 8)], .Random)
        ]
        let seed = ProvedIndexRulesTests.seed()
        let swift = self.run(.swift, seed: seed, chats: chats, steps: steps)
        let report = Report()
        let checked = self.run(.checked, seed: seed, chats: chats, steps: steps, hooks: report.hooks())
        XCTAssertEqual(report.failures, [])
        XCTAssertTrue(report.checked.contains(.inOrder), "\(report.checked)")
        XCTAssertFalse(report.checked.contains(.random), "\(report.checked)")
        XCTAssertEqual(checked, swift)
    }

    /// A chat the seed does not anchor (its local namespace) is never checked, nor is a whole chat's clear by dates (no
    /// decision); the anchored chat's store is, after its anchor's first read (seeded as none, then raised).
    func testCheckedModeChecksOnlyAnchoredChats() {
        let a = ProvedIndexRulesTests.peerA
        let local = ProvedIndexRulesTests.namespace + 1
        let report = Report()
        let _ = self.run(.checked, seed: ProvedIndexRulesTests.seed(), chats: [Chat(peerId: a)], steps: [
            ProvedIndexRulesTests.store([ProvedIndexRulesTests.message(a, 5, namespace: local)], .Random),
            ProvedIndexRulesTests.store(a, [1], .InOrder),
            { transaction in
                transaction.clearHistory(a, threadId: nil, minTimestamp: 1, maxTimestamp: 10, namespaces: .just(Set([ProvedIndexRulesTests.namespace])), forEachMedia: nil)
            }
        ], hooks: report.hooks())
        XCTAssertEqual(report.failures, [])
        XCTAssertEqual(report.checked, [.raiseAnchor, .inOrder])
    }
}
