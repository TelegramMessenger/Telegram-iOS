import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
import SimBindRules
@testable import TelegramCore

/// SIM binding Part 3: the account's lineage (one durable sequence of `InputSimStatus.seq`, `PreferencesKeys.simBindLineage`),
/// the server's switches, and the read state's `limited` and `prompt`.
final class SimBindLineageTests: StateSyncTestCase {
    private func allocate(postbox: Postbox? = nil, fresh: Int64? = nil, now: Int64) -> Int64? {
        return self.fixture.wait(allocateSimBindSeq(postbox: postbox ?? self.fixture.postbox, freshLastSeq: fresh, nowMilliseconds: now))
    }

    private func lineage(postbox: Postbox? = nil) -> SavedSimBindLineage? {
        return self.fixture.wait(simBindLineage(postbox: postbox ?? self.fixture.postbox))
    }

    private func saveState(lastSeq: Int64?, prompt: String? = nil) {
        var saved = SavedSimBindState(state: SimBindState(bound: true, primary: true, weak: false, untilDate: nil, required: true, restricted: false, lastSeq: lastSeq), receivedAt: 1)
        saved.prompt = prompt
        let _ = self.fixture.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.simBindState, value: PreferencesEntry(saved))
        }
    }

    func testAllocationGrowsAndPersists() {
        XCTAssertEqual(self.allocate(now: 1_000), 1_000)
        XCTAssertEqual(self.allocate(now: 1_000), 1_001)
        XCTAssertEqual(self.allocate(now: 1_000), 1_002)
        XCTAssertEqual(self.lineage()?.lastSeq, 1_002)
    }

    func testAllocationUsesTheSavedLastSeq() {
        self.saveState(lastSeq: 9_000)
        XCTAssertEqual(self.allocate(now: 1_000), 9_001)
    }

    func testAllocationUsesTheFreshLastSeq() {
        self.saveState(lastSeq: 9_000)
        XCTAssertEqual(self.allocate(fresh: 12_000, now: 1_000), 12_001)
    }

    func testTwoAllocationsStartedTogetherDiffer() {
        XCTAssertEqual(self.allocate(now: 5_000), 5_000)
        let first = Atomic<Int64?>(value: nil)
        let second = Atomic<Int64?>(value: nil)
        let a = allocateSimBindSeq(postbox: self.fixture.postbox, freshLastSeq: nil, nowMilliseconds: 5_000).start(next: { value in
            let _ = first.swap(value)
        })
        let b = allocateSimBindSeq(postbox: self.fixture.postbox, freshLastSeq: nil, nowMilliseconds: 5_000).start(next: { value in
            let _ = second.swap(value)
        })
        self.fixture.eventually {
            return first.with { $0 } != nil && second.with { $0 } != nil
        }
        a.dispose()
        b.dispose()
        let values = [first.with { $0 }!, second.with { $0 }!]
        XCTAssertNotEqual(values[0], values[1])
        XCTAssertEqual(Set(values), Set([5_001, 5_002]))
    }

    func testTwoAccountsAllocateIndependently() throws {
        let other = try StateSyncFixture(name: "sync-other")
        defer {
            let _ = other.close()
        }
        XCTAssertEqual(self.allocate(now: 7_000), 7_000)
        XCTAssertEqual(self.allocate(now: 7_000), 7_001)
        XCTAssertEqual(self.allocate(postbox: other.postbox, now: 7_000), 7_000)
        XCTAssertEqual(self.lineage(postbox: other.postbox)?.lastSeq, 7_000)
        XCTAssertEqual(self.lineage()?.lastSeq, 7_001)
    }

    func testTheLineageKeepsItsOtherFields() {
        let _ = self.fixture.wait(updateSimBindLineage(postbox: self.fixture.postbox, { lineage in
            var lineage = lineage
            lineage.handledDueToken = 42
            lineage.lastRoutineReportAt = 43
            return lineage
        }))
        XCTAssertEqual(self.allocate(now: 100), 100)
        XCTAssertEqual(self.lineage(), SavedSimBindLineage(lastSeq: 100, handledDueToken: 42, lastRoutineReportAt: 43))
    }

    func testSwitchesFollowTheAppConfiguration() {
        XCTAssertEqual(self.fixture.wait(simBindSwitches(postbox: self.fixture.postbox) |> take(1)), SimBindSwitches.off)
        let _ = self.fixture.transaction { transaction in
            updateAppConfiguration(transaction: transaction, { _ in
                return AppConfiguration(data: JSON(dictionary: ["sim_bind_enabled": true, "sim_bind_prompt_interval": 600.0]), hash: 1)
            })
        }
        XCTAssertEqual(self.fixture.wait(simBindSwitches(postbox: self.fixture.postbox) |> take(1)), SimBindSwitches(uiEnabled: true, nativeEnabled: false, promptInterval: 600))
    }

    func testAStateSavedWithAPromptStillReads() {
        self.saveState(lastSeq: nil, prompt: "warning")
        let state = self.fixture.wait(savedSimBindState(postbox: self.fixture.postbox) |> take(1)) ?? nil
        XCTAssertEqual(state?.prompt, .warning)
    }

    func testTheEngineStateCarriesLimitedAndPrompt() {
        var state = SimBindState(bound: true, primary: false, weak: false, untilDate: nil, required: true, restricted: false)
        state.limited = true
        state.prompt = .bind
        let engineState = EngineSimBindState(state)
        XCTAssertTrue(engineState.limited)
        XCTAssertEqual(engineState.prompt, .bind)
    }

    #if DEBUG
    func testTheDebugOverlayLaysPromptAndLimitedOver() {
        let state = SimBindState(bound: true, primary: true, weak: false, untilDate: nil, required: true, restricted: false)
        let overlaid = simBindDebugOverlay(state, simulatesFreeze: false, role: nil, prompt: .permission, limited: true)
        XCTAssertEqual(overlaid?.prompt, .permission)
        XCTAssertEqual(overlaid?.limited, true)
        XCTAssertEqual(overlaid?.restricted, false)
        XCTAssertEqual(simBindDebugOverlay(state, simulatesFreeze: false, role: nil, prompt: nil, limited: false), state)
        let role = simBindDebugOverlay(state, simulatesFreeze: false, role: .anotherDevice, prompt: nil, limited: false)
        XCTAssertEqual(role?.bound, true)
        XCTAssertEqual(role?.primary, false)
    }
    #endif
}
