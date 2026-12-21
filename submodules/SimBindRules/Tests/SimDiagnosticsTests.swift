import Foundation
import XCTest
import SimBindRules

private let now: Int32 = 1_800_000_000

private func snapshot(appActive: Bool = true, backgroundSeconds: Int32? = nil, cachedStateAgeSeconds: Int32? = nil, clientDate: Int32 = now) -> SimDiagnosticSnapshot {
    return SimDiagnosticSnapshot(clientDate: clientDate, network: .wifi, appActive: appActive, backgroundSeconds: backgroundSeconds, cachedStateAgeSeconds: cachedStateAgeSeconds)
}

private func checked(_ authorization: SimAuthorization?, hint: SimHint? = nil) -> SimCheckObservation {
    return SimCheckObservation(authorization: authorization, authorizationBefore: nil, hint: hint, interactive: false, checkDate: now)
}

private func check(_ trigger: SimReportTrigger, durationMs: Int32 = 10) -> SimDiagnosticObservation {
    return .check(SimDiagnosticCheck(trigger: trigger, observation: checked(.authorized, hint: .availableHigh), durationMs: durationMs))
}

private func stateRead(restricted: Bool = false, limited: Bool = false, hasPrompt: Bool = false, fresh: Bool = true, userStarted: Bool = false, call: Bool = false) -> SimDiagnosticObservation {
    return .state(SimDiagnosticStateRead(restricted: restricted, limited: limited, hasPrompt: hasPrompt, fresh: fresh, userStarted: userStarted, call: call))
}

private func event(_ id: String, clientDate: Int32 = now) -> SimDiagnosticEvent {
    return SimDiagnosticEvent(eventId: id, trigger: .logout, network: .wifi, clientDate: clientDate)
}

/// SIM binding Part 4: the diagnostics queue's rules (design `2026-12-20-sim-binding-part4-diagnostics-design.md`).
final class SimDiagnosticsTests: XCTestCase {
    private var lastId: UInt64 = 0

    private func record(_ queue: SimDiagnosticsQueue, _ observation: SimDiagnosticObservation, snapshot: SimDiagnosticSnapshot = snapshot(), recording: Bool = true) -> SimDiagnosticsQueue {
        return simDiagnosticsRecord(queue, observation, snapshot: snapshot, recording: recording, newId: {
            self.lastId += 1
            return simDiagnosticId(self.lastId)
        })
    }

    // MARK: - Ids and the queue

    func testIdsAre16LowercaseHex() {
        XCTAssertEqual(simDiagnosticId(0x00ab_cdef_0123_4567), "00abcdef01234567")
        XCTAssertEqual(simDiagnosticId(1), "0000000000000001")
        XCTAssertEqual(simDiagnosticId(UInt64.max), "ffffffffffffffff")
        let first = simDiagnosticNewId()
        let second = simDiagnosticNewId()
        XCTAssertNotEqual(first, second)
        for id in [first, second] {
            XCTAssertNotNil(id.range(of: "^[0-9a-f]{16}$", options: .regularExpression), id)
        }
    }

    func testTheQueueKeepsTheNewest20() {
        var queue = SimDiagnosticsQueue()
        for _ in 0 ..< 25 {
            queue = self.record(queue, .logout)
        }
        XCTAssertEqual(queue.events.count, 20)
        XCTAssertEqual(queue.events.first?.eventId, simDiagnosticId(6))
        XCTAssertEqual(queue.events.last?.eventId, simDiagnosticId(25))
    }

    func testEventsOlderThan30DaysGo() {
        let queue = SimDiagnosticsQueue(events: [event("a", clientDate: now - 2_592_001), event("b", clientDate: now - 2_592_000)])
        XCTAssertEqual(simDiagnosticsBatch(queue, now: now).map(\.eventId), ["b"])
        XCTAssertEqual(self.record(queue, .logout).events.map(\.eventId), ["b", simDiagnosticId(1)])
    }

    func testAnEventDatedAheadOfTheClockIsKept() {
        let queue = SimDiagnosticsQueue(events: [event("a", clientDate: now + 86_400)])
        XCTAssertEqual(self.record(queue, .logout).events.first?.eventId, "a")
        XCTAssertEqual(simDiagnosticsBatch(queue, now: now).map(\.eventId), ["a"])
    }

    func testTheBatchIsTheOldest20InOrder() {
        let queue = SimDiagnosticsQueue(events: (0 ..< 22).map { event("e\($0)") })
        XCTAssertEqual(simDiagnosticsBatch(queue, now: now).map(\.eventId), (0 ..< 20).map { "e\($0)" })
    }

    func testRemovingSentIdsKeepsTheRest() {
        let queue = SimDiagnosticsQueue(events: ["a", "b", "c"].map { event($0) }, lastServerOutcome: "ok", pendingLogin: true)
        let removed = simDiagnosticsRemoving(queue, ids: ["a", "c", "z"])
        XCTAssertEqual(removed.events.map(\.eventId), ["b"])
        XCTAssertEqual(removed.lastServerOutcome, "ok")
        XCTAssertTrue(removed.pendingLogin)
    }

    func testNoBatchDuringAFloodWait() {
        var queue = SimDiagnosticsQueue(events: [event("a")], floodUntil: now + 1)
        XCTAssertEqual(simDiagnosticsBatch(queue, now: now), [])
        queue.floodUntil = now
        XCTAssertEqual(simDiagnosticsBatch(queue, now: now).map(\.eventId), ["a"])
    }

    // MARK: - Mappings

    func testTriggers() {
        for trigger in [SimReportTrigger.launch, .daily, .push] {
            XCTAssertEqual(simDiagnosticTrigger(trigger, appActive: true), .foreground, trigger.rawValue)
            XCTAssertEqual(simDiagnosticTrigger(trigger, appActive: false), .background, trigger.rawValue)
        }
        for appActive in [true, false] {
            XCTAssertEqual(simDiagnosticTrigger(.resume, appActive: appActive), .resume)
            XCTAssertEqual(simDiagnosticTrigger(.recovery, appActive: appActive), .recovery)
            XCTAssertEqual(simDiagnosticTrigger(.permissionResult, appActive: appActive), .recovery)
            XCTAssertEqual(simDiagnosticTrigger(.bind, appActive: appActive), .bind)
        }
    }

    func testReasons() {
        XCTAssertEqual(simDiagnosticReason(checked(.authorized, hint: .availableHigh)), .boundReady)
        XCTAssertEqual(simDiagnosticReason(checked(.authorized, hint: .availableLow)), .boundReady)
        XCTAssertEqual(simDiagnosticReason(checked(.authorized, hint: .unavailableHigh)), .boundMissing)
        XCTAssertEqual(simDiagnosticReason(checked(.authorized, hint: .unavailableLow)), .boundMissing)
        XCTAssertEqual(simDiagnosticReason(checked(.authorized)), .other)
        XCTAssertEqual(simDiagnosticReason(checked(.notAuthorized)), .permissionMissing)
        XCTAssertEqual(simDiagnosticReason(checked(.restricted)), .other)
        XCTAssertEqual(simDiagnosticReason(checked(.notSupported)), .other)
        XCTAssertEqual(simDiagnosticReason(checked(nil)), .apiError)
        XCTAssertEqual(SimDiagnosticReason.boundReady.rawValue, "bound_ready")
        XCTAssertEqual(SimDiagnosticReason.cachedServerState.rawValue, "cached_server_state")
        XCTAssertEqual(SimDiagnosticUIEvent.verifyShown.rawValue, "verify_shown")
    }

    func testOutcomes() {
        let codes = [
            "SIM_BIND_NOT_IN_SCOPE", "SIM_BIND_MOBILE_REQUIRED", "SIM_BIND_UNAVAILABLE", "SIM_BIND_NATIVE_REJECTED",
            "SIM_BIND_STRONG_PRIMARY_EXISTS", "SIM_BIND_STATUS_INVALID", "SIM_BIND_DIAGNOSTICS_INVALID", "SIM_BIND_TOKEN_INVALID",
            "SIM_BIND_SENDER_MISMATCH", "SIM_BIND_STORE_FAILED", "SIM_BIND_LIMITED", "SIM_BIND_REQUIRED", "PHONE_CODE_EMPTY",
            "PHONE_CODE_INVALID", "PHONE_CODE_EXPIRED", "AUTH_KEY_UNREGISTERED", "SESSION_REVOKED", "USER_DEACTIVATED",
            "BAD_REQUEST", "UNAUTHORIZED", "INTERNAL"
        ]
        for code in codes {
            XCTAssertEqual(simDiagnosticOutcome(error: code), "error:\(code)")
            XCTAssertLessThanOrEqual(("error:" + code).count, 40)
        }
        XCTAssertEqual(simDiagnosticOutcome(error: "FLOOD_WAIT_120"), "error:FLOOD_WAIT_120")
        for error in ["INTERNAL_SERVER_ERROR", "FLOOD_WAIT_X", "FLOOD_WAIT_", "INTERNAL_1", ""] {
            XCTAssertEqual(simDiagnosticOutcome(error: error), "other", error)
        }

        var queue = SimDiagnosticsQueue(lastServerOutcome: "ok")
        queue = self.record(queue, .callFailed(error: "INTERNAL_SERVER_ERROR"))
        XCTAssertEqual(queue.lastServerOutcome, "other")
        queue = self.record(queue, .callFailed(error: "SIM_BIND_UNAVAILABLE"))
        XCTAssertEqual(queue.lastServerOutcome, "error:SIM_BIND_UNAVAILABLE")
        queue = self.record(queue, stateRead(restricted: true, call: true))
        XCTAssertEqual(queue.lastServerOutcome, "restricted")
        queue = self.record(queue, stateRead(call: true))
        XCTAssertEqual(queue.lastServerOutcome, "ok")
        queue.lastServerOutcome = "restricted"
        queue = self.record(queue, stateRead(call: false))
        XCTAssertEqual(queue.lastServerOutcome, "restricted")
    }

    // MARK: - Events

    func testACheckEventCarriesItsFields() {
        let episode = SimDiagnosticEpisode(id: "00000000000000aa", kind: .restricted)
        let queue = SimDiagnosticsQueue(lastServerOutcome: "ok", episode: episode)
        let result = self.record(queue, check(.resume, durationMs: 120), snapshot: snapshot(backgroundSeconds: 300, cachedStateAgeSeconds: 40))
        XCTAssertEqual(result.events, [SimDiagnosticEvent(
            eventId: simDiagnosticId(1),
            correlationId: episode.id,
            trigger: .resume,
            network: .wifi,
            clientDate: now,
            backgroundSeconds: 300,
            checkDurationMs: 120,
            reason: .boundReady,
            uiEvent: nil,
            cachedStateAgeSeconds: 40,
            lastServerOutcome: "ok"
        )])
        XCTAssertEqual(result.episode, episode)
    }

    func testBackgroundSecondsOnlyOnForegroundAndResume() {
        let withBackground = snapshot(appActive: true, backgroundSeconds: 300)
        XCTAssertNil(self.record(SimDiagnosticsQueue(), check(.recovery), snapshot: withBackground).events.first?.backgroundSeconds)
        XCTAssertNil(self.record(SimDiagnosticsQueue(), .logout, snapshot: withBackground).events.first?.backgroundSeconds)
        XCTAssertNil(self.record(SimDiagnosticsQueue(), check(.launch), snapshot: snapshot(appActive: false, backgroundSeconds: 300)).events.first?.backgroundSeconds)
        XCTAssertEqual(self.record(SimDiagnosticsQueue(), check(.launch), snapshot: withBackground).events.first?.backgroundSeconds, 300)
    }

    func testValuesAreClampedToTheirRanges() {
        let big = self.record(SimDiagnosticsQueue(), check(.resume, durationMs: 4_000_000), snapshot: snapshot(backgroundSeconds: 40_000_000, cachedStateAgeSeconds: -5)).events[0]
        XCTAssertEqual(big.backgroundSeconds, 31_536_000)
        XCTAssertEqual(big.checkDurationMs, 3_600_000)
        XCTAssertEqual(big.cachedStateAgeSeconds, 0)
        let negative = self.record(SimDiagnosticsQueue(), check(.resume, durationMs: -1), snapshot: snapshot(backgroundSeconds: -3, cachedStateAgeSeconds: 40_000_000)).events[0]
        XCTAssertEqual(negative.checkDurationMs, 0)
        XCTAssertEqual(negative.backgroundSeconds, 0)
        XCTAssertEqual(negative.cachedStateAgeSeconds, 31_536_000)
    }

    func testFlowEndedIsABindEventWithoutAReason() {
        let result = self.record(SimDiagnosticsQueue(), .flowEnded)
        XCTAssertEqual(result.events.map(\.trigger), [.bind])
        XCTAssertNil(result.events[0].reason)
        XCTAssertNil(result.events[0].checkDurationMs)
        XCTAssertNil(result.events[0].uiEvent)
    }

    // MARK: - Episodes

    func testARestrictedStateOpensAnEpisode() {
        let result = self.record(SimDiagnosticsQueue(), stateRead(restricted: true))
        guard let episode = result.episode else {
            XCTFail("no episode")
            return
        }
        XCTAssertEqual(episode.kind, .restricted)
        XCTAssertEqual(result.events.count, 1)
        XCTAssertEqual(result.events[0].uiEvent, .verifyShown)
        XCTAssertEqual(result.events[0].trigger, .recovery)
        XCTAssertEqual(result.events[0].correlationId, episode.id)
        XCTAssertNotEqual(result.events[0].eventId, episode.id)
        XCTAssertNil(result.events[0].reason)

        XCTAssertEqual(self.record(SimDiagnosticsQueue(), stateRead(limited: true)).episode?.kind, .limited)
    }

    func testASavedRestrictedStateOpensWithCachedServerState() {
        let result = self.record(SimDiagnosticsQueue(), stateRead(restricted: true, fresh: false))
        XCTAssertEqual(result.episode?.kind, .restricted)
        XCTAssertEqual(result.events.first?.reason, .cachedServerState)
        XCTAssertEqual(result.events.first?.uiEvent, .verifyShown)
    }

    func testLimitedAfterRestrictedKeepsTheEpisode() {
        let opened = self.record(SimDiagnosticsQueue(), stateRead(restricted: true))
        let limited = self.record(opened, stateRead(limited: true))
        XCTAssertEqual(limited.episode, SimDiagnosticEpisode(id: opened.episode?.id ?? "", kind: .limited))
        XCTAssertEqual(limited.events.count, 1)
    }

    func testAFreshStateWithoutRestrictionClosesItAutomatically() {
        let opened = self.record(SimDiagnosticsQueue(), stateRead(restricted: true))
        let closed = self.record(opened, stateRead())
        XCTAssertNil(closed.episode)
        XCTAssertEqual(closed.events.count, 2)
        XCTAssertEqual(closed.events.last?.uiEvent, .clearedAuto)
        XCTAssertEqual(closed.events.last?.trigger, .recovery)
        XCTAssertEqual(closed.events.last?.correlationId, opened.episode?.id)
    }

    func testAUserStartedAnswerClosesItByTap() {
        let opened = self.record(SimDiagnosticsQueue(), stateRead(limited: true))
        let closed = self.record(opened, stateRead(userStarted: true))
        XCTAssertNil(closed.episode)
        XCTAssertEqual(closed.events.last?.uiEvent, .clearedTap)
    }

    func testASavedStateNeverCloses() {
        let opened = self.record(SimDiagnosticsQueue(), stateRead(restricted: true))
        let saved = self.record(opened, stateRead(fresh: false))
        XCTAssertEqual(saved.episode, opened.episode)
        XCTAssertEqual(saved.events.count, 1)
    }

    func testAPromptStateAloneOpensNothing() {
        let result = self.record(SimDiagnosticsQueue(), stateRead(hasPrompt: true))
        XCTAssertNil(result.episode)
        XCTAssertEqual(result.events, [])
    }

    func testPromptShownOpensAPromptEpisode() {
        let result = self.record(SimDiagnosticsQueue(), .promptShown(hasPrompt: true))
        XCTAssertEqual(result.episode?.kind, .prompt)
        XCTAssertEqual(result.events.count, 1)
        XCTAssertEqual(result.events[0].uiEvent, .verifyShown)
        XCTAssertEqual(result.events[0].trigger, .bind)
        XCTAssertEqual(result.events[0].correlationId, result.episode?.id)
    }

    func testPromptShownWithoutAPromptDoesNothing() {
        XCTAssertEqual(self.record(SimDiagnosticsQueue(), .promptShown(hasPrompt: false)), SimDiagnosticsQueue())
    }

    func testASecondShowingRecordsNothing() {
        let shown = self.record(SimDiagnosticsQueue(), .promptShown(hasPrompt: true))
        XCTAssertEqual(self.record(shown, .promptShown(hasPrompt: true)), shown)
        let restricted = self.record(SimDiagnosticsQueue(), stateRead(restricted: true, hasPrompt: true))
        XCTAssertEqual(self.record(restricted, .promptShown(hasPrompt: true)), restricted)
    }

    func testAPromptEpisodeClosesWhenThePromptGoes() {
        let shown = self.record(SimDiagnosticsQueue(), .promptShown(hasPrompt: true))
        let still = self.record(shown, stateRead(hasPrompt: true))
        XCTAssertEqual(still.episode, shown.episode)
        XCTAssertEqual(still.events.count, 1)
        let closed = self.record(still, stateRead())
        XCTAssertNil(closed.episode)
        XCTAssertEqual(closed.events.last?.uiEvent, .clearedAuto)
        XCTAssertEqual(closed.events.last?.trigger, .bind)
        XCTAssertEqual(closed.events.last?.correlationId, shown.episode?.id)
    }

    func testRestrictedTakesOverAPromptEpisode() {
        let shown = self.record(SimDiagnosticsQueue(), .promptShown(hasPrompt: true))
        let restricted = self.record(shown, stateRead(restricted: true, hasPrompt: true))
        XCTAssertEqual(restricted.episode, SimDiagnosticEpisode(id: shown.episode?.id ?? "", kind: .restricted))
        XCTAssertEqual(restricted.events.count, 1)
    }

    func testARestrictedEpisodeEndingWithAPromptCloses() {
        let opened = self.record(SimDiagnosticsQueue(), stateRead(restricted: true))
        let closed = self.record(opened, stateRead(hasPrompt: true))
        XCTAssertNil(closed.episode)
        XCTAssertEqual(closed.events.last?.uiEvent, .clearedAuto)
        XCTAssertEqual(closed.events.last?.trigger, .recovery)
    }

    func testACheckAndAFlowEndKeepTheEpisodeTheyStartedIn() {
        var queue = self.record(SimDiagnosticsQueue(), stateRead(restricted: true))
        let episodeId = queue.episode?.id
        XCTAssertNotNil(episodeId)
        var started = snapshot()
        started.episodeId = episodeId
        // The answer that lifts the freeze is applied first, then the check that asked for it, then the flow's end.
        queue = self.record(queue, stateRead(userStarted: true, call: true))
        XCTAssertNil(queue.episode)
        queue = self.record(queue, check(.recovery), snapshot: started)
        queue = self.record(queue, .flowEnded, snapshot: started)
        XCTAssertEqual(queue.events.map(\.uiEvent), [.verifyShown, .clearedTap, nil, nil])
        XCTAssertEqual(queue.events.map(\.correlationId), [episodeId, episodeId, episodeId, episodeId])
        // Without one, the episode open when the event is saved.
        queue = self.record(queue, check(.recovery))
        XCTAssertNil(queue.events.last?.correlationId)
    }

    func testTheCloseEventCarriesTheNewOutcome() {
        let opened = self.record(SimDiagnosticsQueue(), stateRead(restricted: true, call: true))
        XCTAssertEqual(opened.events.first?.lastServerOutcome, "restricted")
        let closed = self.record(opened, stateRead(call: true))
        XCTAssertEqual(closed.events.last?.lastServerOutcome, "ok")
    }

    /// The network's gate fails a removed account's pending calls with `ACCOUNT_REMOVED` itself: at a logout, just before
    /// the `logout` event takes the last outcome.
    func testARemovedAccountsOwnErrorIsNoServerOutcome() {
        XCTAssertNil(simDiagnosticOutcome(error: "ACCOUNT_REMOVED"))
        let queue = self.record(SimDiagnosticsQueue(lastServerOutcome: "restricted"), .callFailed(error: "ACCOUNT_REMOVED"))
        XCTAssertEqual(self.record(queue, .logout).events.last?.lastServerOutcome, "restricted")
    }

    func testAFreshStateSetsLastFreshStateAt() {
        XCTAssertEqual(self.record(SimDiagnosticsQueue(), stateRead()).lastFreshStateAt, now)
        XCTAssertNil(self.record(SimDiagnosticsQueue(), stateRead(fresh: false)).lastFreshStateAt)
    }

    // MARK: - Recording off, login

    func testWithRecordingOffNothingIsAppended() {
        var queue = self.record(SimDiagnosticsQueue(), stateRead(restricted: true), recording: false)
        XCTAssertEqual(queue.events, [])
        XCTAssertEqual(queue.episode?.kind, .restricted)
        queue = self.record(queue, check(.launch), recording: false)
        queue = self.record(queue, .flowEnded, recording: false)
        queue = self.record(queue, .logout, recording: false)
        queue = self.record(queue, stateRead(), recording: false)
        queue = self.record(queue, .promptShown(hasPrompt: true), recording: false)
        XCTAssertEqual(queue.events, [])
        XCTAssertEqual(queue.episode?.kind, .prompt)
        queue = self.record(queue, .callFailed(error: "SIM_BIND_UNAVAILABLE"), recording: false)
        XCTAssertEqual(queue.lastServerOutcome, "error:SIM_BIND_UNAVAILABLE")
        XCTAssertEqual(queue.lastFreshStateAt, now)
    }

    func testLogin() {
        let pending = SimDiagnosticsQueue(pendingLogin: true)
        let recorded = self.record(pending, .login)
        XCTAssertEqual(recorded.events.map(\.trigger), [.login])
        XCTAssertFalse(recorded.pendingLogin)
        XCTAssertEqual(self.record(SimDiagnosticsQueue(), .login), SimDiagnosticsQueue())
        let off = self.record(pending, .login, recording: false)
        XCTAssertEqual(off.events, [])
        XCTAssertFalse(off.pendingLogin)
    }

    // MARK: - Sending

    func testSendFailures() {
        XCTAssertEqual(simDiagnosticsSendFailure(error: "FLOOD_WAIT_30"), .floodWait(seconds: 30))
        XCTAssertEqual(simDiagnosticsSendFailure(error: "SIM_BIND_DIAGNOSTICS_INVALID"), .dropBatch)
        XCTAssertEqual(simDiagnosticsSendFailure(error: "INTERNAL"), .keep)
    }

    func testTheQueueRoundTripsThroughJSON() throws {
        let queue = SimDiagnosticsQueue(
            events: [SimDiagnosticEvent(eventId: "0000000000000001", correlationId: "0000000000000002", trigger: .resume, network: .cellular, clientDate: now, backgroundSeconds: 1, checkDurationMs: 2, reason: .boundMissing, uiEvent: .clearedTap, cachedStateAgeSeconds: 3, lastServerOutcome: "ok")],
            lastServerOutcome: "restricted",
            lastFreshStateAt: now - 10,
            floodUntil: now + 10,
            pendingLogin: true,
            episode: SimDiagnosticEpisode(id: "0000000000000002", kind: .limited)
        )
        let data = try JSONEncoder().encode(queue)
        XCTAssertEqual(try JSONDecoder().decode(SimDiagnosticsQueue.self, from: data), queue)
    }
}
