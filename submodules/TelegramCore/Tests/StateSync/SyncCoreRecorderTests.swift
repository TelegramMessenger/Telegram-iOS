import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The host's input recorder (`SyncCoreRecorder`, the M2b plan's decision 9): a recorded session replayed into a fresh
/// core gives its effects again, its JSON holds no content, and the ring keeps the last 4096 inputs.
final class SyncCoreRecorderTests: StateSyncTestCase {
    private func json(_ value: Any) -> Data? {
        return try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }

    /// A truth session on the core path (pushes, gaps, polls, a reset, restarts), recorded by its last launch's
    /// manager, then replayed through `step` into a fresh core: every step's effects equal the recorded ones, handles
    /// included by their numbers. So the core is deterministic over its inputs, and a recording from a bug report
    /// replays.
    func testReplayingARecordingReproducesTheEffects() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the recorder is the core path's")
        let seed: UInt64 = 7
        let session = makeTruthSession(seed: seed, extensionPolls: false)
        let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: .small)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: session.ptsTotalLimit, seed: seed)
        driver.run(session.steps)
        driver.converge()
        XCTAssertEqual(driver.compare().filter { $0.kind != .validationPending }, [])
        // The manager is not held past this call, so that `close()` finds the Postbox released.
        let result: (count: Int, effects: Int, recorded: Data?, replayed: Data?) = driver.fixture.stateManager?.withSyncCoreRecorder { recorder -> (count: Int, effects: Int, recorded: Data?, replayed: Data?) in
            guard let recorder, let replayed = recorder.replay() else {
                return (0, 0, nil, nil)
            }
            let entries = recorder.entries
            let recorded = entries.map { $0.effects.map(syncCoreRecordingValue) }
            return (entries.count, entries.reduce(0, { $0 + $1.effects.count }), self.json(recorded), self.json(replayed.map { $0.map(syncCoreRecordingValue) }))
        } ?? (0, 0, nil, nil)
        XCTAssertGreaterThan(result.count, 10, "the recording is too short to say anything")
        XCTAssertGreaterThan(result.effects, 10)
        XCTAssertNotNil(result.recorded)
        XCTAssertEqual(result.recorded, result.replayed)
        XCTAssertTrue(driver.close())
    }

    /// The final review's I1: a recording whose account machine starts timers replays too. A launch whose
    /// getDifference fails twice retries after the account's backoff (`testDifferenceErrorsAreRetriedByTheCore`'s
    /// script), a timer start each time. On the one machine the step keeps every timer; it still reports the
    /// account's starts, so the recording holds them and a fresh core's replay gives the same effects.
    func testARecordingWithTimerStartsReplays() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the recorder is the core path's")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .error(code: 500, text: "X"))
        self.server.on(Name.getDifference, .error(code: 400, text: "SOMETHING_UNKNOWN"))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 3), "no retry: \(self.server.requestNames)")
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
        let result: (starts: Int, recorded: Data?, replayed: Data?) = self.stateManager.withSyncCoreRecorder { recorder -> (starts: Int, recorded: Data?, replayed: Data?) in
            guard let recorder, let replayed = recorder.replay() else {
                return (0, nil, nil)
            }
            let starts = replayed.reduce(0) { count, effects in
                count + effects.filter { effect in
                    if case .startTimer = effect {
                        return true
                    }
                    return false
                }.count
            }
            let recorded = recorder.entries.map { $0.effects.map(syncCoreRecordingValue) }
            return (starts, self.json(recorded), self.json(replayed.map { $0.map(syncCoreRecordingValue) }))
        } ?? (0, nil, nil)
        XCTAssertEqual(result.starts, 2, "the account's two backoffs")
        XCTAssertNotNil(result.recorded)
        XCTAssertEqual(result.recorded, result.replayed, "the recording does not replay")
    }

    /// Review Focus 5: the recording of a session with messages, names and texts holds none of them: content crosses
    /// as handles, which the recording keeps as numbers.
    func testRecordingHoldsNoContent() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the recorder is the core path's")
        let user = StateSyncFixture.userPeerId(200)
        self.fixture.seedPeers([StateSyncFixture.makeUser(id: user, accessHash: 1, firstName: "Zebediah-Firstname")])
        self.fixture.seedChat(peerId: user)
        self.launchIdle()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(102, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "Quillon-Firstname")],
            state: StateSyncApi.state(pts: 103, qts: 5, date: self.baseDate + 3, seq: 10)
        )))
        self.server.push(StateSyncApi.updateShortMessage(id: 101, userId: 200, pts: 101, date: self.baseDate + 2, text: "Secret-Message-Text-4711"))
        self.waitForNotification(of: self.messageId(user, 101))
        self.server.push(StateSyncApi.updateShortMessage(id: 103, userId: 200, pts: 103, date: self.baseDate + 3, text: "Other-Secret-Text-0815"))
        self.isUpdating.wait { $0.filter { $0 == false }.count >= 2 }
        self.drainOperationQueue()

        guard let data = self.fixture.wait(self.stateManager.syncCoreRecording()) ?? nil, let text = String(data: data, encoding: .utf8) else {
            XCTFail("no recording")
            return
        }
        for secret in ["Secret-Message-Text-4711", "Other-Secret-Text-0815", "Zebediah", "Quillon", "U200"] {
            XCTAssertFalse(text.contains(secret), "the recording holds \(secret)")
        }
        XCTAssertTrue(text.contains("\"handle\""), "the recording kept no handle: \(text.prefix(300))")
        XCTAssertTrue(text.contains("pushed"), "the recording missed the pushes")
    }

    /// The ring keeps the last 4096 inputs; once it dropped one, a fresh core cannot replay it. Also the cost of
    /// recording an input, in the build the tests run (`-Onone`).
    /// M2b's minor M1 ("the handle table is never pruned"; the owner, 2026-11-03: "Then do the deferred core items"),
    /// pinned: the table is keyed by the object's address, and a gone object's entry is taken over by the next object
    /// at that address, so it is bounded by the objects alive at once, not by every push of a session. 20,000 pushes
    /// of fresh contents (twelve objects each, freed after the push) leave fewer than 20,000 entries (this passed
    /// before any change: M1 does not grow), and a live object keeps its number meanwhile.
    func testTheHandleTableForgetsObjectsThatAreGone() {
        let recorder = SyncCoreRecorder(policy: SyncCorePolicy(gapWaitMillis: 500, kind: .mainApp))
        for index in 0 ..< 20000 {
            autoreleasepool {
                let updates = (0 ..< 10).map { offset in
                    return SyncCoreUpdateRecord(span: SyncCoreSpan(last: UInt64(index * 10 + offset + 1), count: 1), kind: .other, content: NSObject())
                }
                recorder.recordInput(.pushed(groups: [.withPts(updates: updates, peers: NSObject())], source: NSObject()))
                recorder.recordEffects([])
            }
        }
        XCTAssertLessThan(recorder.handleCount, 20000, "the handle table kept every object it ever numbered")
        // A live object keeps its number across the prunes the churn makes.
        let kept = NSObject()
        func keptNumber() -> Int? {
            recorder.recordInput(.pushed(groups: [], source: kept))
            if case let .pushed(_, source)? = recorder.entries.last?.input {
                return (source as? SyncCoreRecordedHandle)?.id
            }
            return nil
        }
        let before = keptNumber()
        for _ in 0 ..< 30000 {
            autoreleasepool {
                recorder.recordInput(.pushed(groups: [], source: NSObject()))
            }
        }
        XCTAssertNotNil(before)
        XCTAssertEqual(keptNumber(), before, "a live object's number changed")
    }

    func testTheRingKeepsTheLast4096() {
        let recorder = SyncCoreRecorder(policy: SyncCorePolicy(gapWaitMillis: 500, kind: .mainApp))
        for id in 0 ..< 5000 {
            recorder.recordInput(.customAdded(id: UInt64(id)))
            recorder.recordEffects([])
        }
        XCTAssertEqual(recorder.recordedCount, 5000)
        let entries = recorder.entries
        XCTAssertEqual(entries.count, 4096)
        if case let .customAdded(id) = entries.first?.input {
            XCTAssertEqual(id, 904)
        } else {
            XCTFail("the oldest entry is not the 905th input")
        }
        if case let .customAdded(id) = entries.last?.input {
            XCTAssertEqual(id, 4999)
        } else {
            XCTFail("the newest entry is not the last input")
        }
        XCTAssertNil(recorder.replay())

        // A push of ten updates, each with its content, as the host records it before `step`.
        let source = NSObject()
        let updates = (0 ..< 10).map { index in
            return SyncCoreUpdateRecord(span: SyncCoreSpan(last: UInt64(100 + index), count: 1), kind: .other, content: NSObject())
        }
        let push: SyncCoreInput = .pushed(groups: [.withPts(updates: updates, peers: NSObject())], source: source)
        let count = 20000
        let started = CFAbsoluteTimeGetCurrent()
        for _ in 0 ..< count {
            recorder.recordInput(.timerFired(token: SyncCoreToken(n: 1)))
        }
        let plain = (CFAbsoluteTimeGetCurrent() - started) * 1_000_000.0 / Double(count)
        let pushStarted = CFAbsoluteTimeGetCurrent()
        for _ in 0 ..< count {
            recorder.recordInput(push)
        }
        let pushed = (CFAbsoluteTimeGetCurrent() - pushStarted) * 1_000_000.0 / Double(count)
        print("SyncCoreRecorder: \(String(format: "%.2f", plain)) µs per input without handles, \(String(format: "%.2f", pushed)) µs per push of ten updates")
    }
}
