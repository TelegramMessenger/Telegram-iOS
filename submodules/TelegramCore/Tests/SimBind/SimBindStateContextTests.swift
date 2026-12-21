import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
import Postbox
import TelegramApi
@testable import TelegramCore

/// SIM binding (India), the main app's reading of the account's state (`SimBindStateContext`): outside state sync, a
/// probe when the gate turns held and on every chance while it is held, a release only on a fresh state without
/// `restricted`, and never a hold started by a state.
final class SimBindStateContextTests: StateSyncTestCase {
    private static let simBindRequired = ScriptedAnswer.error(code: 401, text: "SIM_BIND_REQUIRED")
    private static let getSimBindState = "account.getSimBindState"

    private static let boundBit: Int32 = 1 << 0
    private static let primaryBit: Int32 = 1 << 1
    private static let untilDateBit: Int32 = 1 << 3
    private static let requiredBit: Int32 = 1 << 4
    private static let restrictedBit: Int32 = 1 << 5
    private static let limitedBit: Int32 = 1 << 6
    private static let simBindLimited = ScriptedAnswer.error(code: 403, text: "SIM_BIND_LIMITED")

    private var context: SimBindStateContext?
    private var disposables: [Disposable] = []

    override func tearDown() {
        for disposable in self.disposables {
            disposable.dispose()
        }
        self.disposables = []
        self.context = nil
        #if DEBUG
        SimBindDebug.simulatesFreeze = false
        SimBindDebug.simulatedRole = nil
        SimBindDebug.simulatedPrompt = nil
        SimBindDebug.uiOverride = nil
        SimBindDebug.simulatesLimited = false
        #endif
        super.tearDown()
    }

    private func makeContext(applicationInForeground: Signal<Bool, NoError> = .single(true)) {
        self.context = SimBindStateContext(network: self.network, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, applicationInForeground: applicationInForeground)
        XCTAssertTrue(self.server.waitForUpdateSink())
    }

    /// Saves a state as the context would have in an earlier launch.
    private func saveState(flags: Int32) {
        let state = SimBindState(apiState: .simBindState(.init(flags: flags, untilDate: nil, prompt: nil, nextCheck: nil, lastSeq: nil)))
        let _ = self.fixture.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.simBindState, value: PreferencesEntry(SavedSimBindState(state: state, receivedAt: 1)))
        }
    }

    private func savedState() -> SimBindState? {
        return self.fixture.wait(savedSimBindState(postbox: self.fixture.postbox) |> take(1)) ?? nil
    }

    private func stateUpdates(flags: Int32, untilDate: Int32? = nil) -> Api.Updates {
        return StateSyncApi.updates([.updateSimBindState(.init(state: .simBindState(.init(flags: flags, untilDate: untilDate, prompt: nil, nextCheck: nil, lastSeq: nil))))], date: self.baseDate, seq: 0)
    }

    private var restrictedState: Api.Updates {
        return self.stateUpdates(flags: Self.boundBit | Self.requiredBit | Self.restrictedBit)
    }

    private var boundState: Api.Updates {
        return self.stateUpdates(flags: Self.boundBit | Self.primaryBit)
    }

    private var limitedState: Api.Updates {
        return self.stateUpdates(flags: Self.boundBit | Self.requiredBit | Self.limitedBit)
    }

    /// Sends `help.test` and refuses it as limited.
    private func refuseLimited(count: Int = 1, file: StaticString = #filePath, line: UInt = #line) -> Atomic<Int> {
        let answers = self.startTest()
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: count), file: file, line: line)
        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindLimited), file: file, line: line)
        return answers
    }

    /// `help.test` and how many answers it got.
    private func startTest() -> Atomic<Int> {
        let answers = Atomic<Int>(value: 0)
        self.disposables.append(self.network.request(Api.functions.help.test()).start(next: { _ in
            let _ = answers.modify { $0 + 1 }
        }))
        return answers
    }

    /// Sends `help.test`, answers it SIM_BIND_REQUIRED and waits for the context's first probe.
    private func hold(file: StaticString = #filePath, line: UInt = #line) -> Atomic<Int> {
        let answers = self.startTest()
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest), file: file, line: line)
        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindRequired), file: file, line: line)
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "the hold started no probe", file: file, line: line)
        XCTAssertTrue(self.network.requestGate.isSimBindHeld, file: file, line: line)
        return answers
    }

    private func count(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    func testParsesTheStateFromEveryUpdatesShape() {
        let update: Api.Update = .updateSimBindState(.init(state: .simBindState(.init(flags: 0b111011, untilDate: 1_700_000_000, prompt: nil, nextCheck: nil, lastSeq: nil))))
        let expected = SimBindState(bound: true, primary: true, weak: false, untilDate: 1_700_000_000, required: true, restricted: true)
        XCTAssertEqual(simBindState(from: StateSyncApi.updates([update], date: self.baseDate, seq: 0)), expected)
        XCTAssertEqual(simBindState(from: .updateShort(.init(update: update, date: self.baseDate))), expected)

        let empty: Api.Update = .updateSimBindState(.init(state: .simBindState(.init(flags: 0, untilDate: nil, prompt: nil, nextCheck: nil, lastSeq: nil))))
        XCTAssertEqual(simBindState(from: StateSyncApi.updates([empty], date: self.baseDate, seq: 0)), SimBindState(bound: false, primary: false, weak: false, untilDate: nil, required: false, restricted: false))

        XCTAssertNil(simBindState(from: StateSyncApi.updates([], date: self.baseDate, seq: 0)))
    }

    func testProbeDelay() {
        XCTAssertEqual(simBindProbeDelay(previousDelay: 0, secondsSinceRelease: nil), 0)
        XCTAssertEqual(simBindProbeDelay(previousDelay: 0, secondsSinceRelease: 10), 1)
        XCTAssertEqual(simBindProbeDelay(previousDelay: 1, secondsSinceRelease: 10), 2)
        XCTAssertEqual(simBindProbeDelay(previousDelay: 32, secondsSinceRelease: 10), 60)
        XCTAssertEqual(simBindProbeDelay(previousDelay: 60, secondsSinceRelease: 10), 60)
        XCTAssertEqual(simBindProbeDelay(previousDelay: 8, secondsSinceRelease: 61), 0)
    }

    func testAHoldStartProbesAndAStateWithoutRestrictedReleases() {
        self.makeContext()
        let answers = self.hold()

        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
        self.server.flush()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.count(Name.helpTest), 1, "a restricted state released the hold")
        XCTAssertTrue(self.network.requestGate.isSimBindHeld)

        self.server.push(self.boundState)

        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2), "the pushed state did not release the hold")
        XCTAssertFalse(self.network.requestGate.isSimBindHeld)
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return answers.with { $0 } == 1
        }
    }

    func testAProbeAnswerWithoutRestrictedReleases() {
        self.makeContext()
        let answers = self.hold()

        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))

        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2), "the probe's state did not release the hold")
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return answers.with { $0 } == 1
        }
    }

    /// The server answers SIM_BIND_REQUIRED again right after a state without `restricted` released the hold: the hold
    /// starts again, but its probe waits (1 s, doubling), so hold, probe and release never spin.
    func testAHoldRightAfterAReleaseProbesAfterADelay() {
        self.makeContext()
        let answers = self.hold()
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2), "the probe's state did not release the hold")

        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindRequired))
        self.fixture.eventually {
            return self.network.requestGate.isSimBindHeld
        }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.count(Self.getSimBindState), 1, "a hold right after a release probed at once")

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState, count: 2), "the delayed probe never came")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 3), "the second release sent nothing again")
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return answers.with { $0 } == 1
        }
    }

    /// The server's note of 2026-12-20: a `SIM_BIND_REQUIRED` that arrives after a state without `restricted`, to a
    /// request sent before that state, is older than it. The request goes again at once; nothing holds or probes.
    func testALate401AfterAFreshStateIsSentAgainWithoutAHold() {
        self.makeContext()
        let answers = self.startTest()
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))
        self.server.push(self.boundState)
        self.fixture.eventually {
            return self.savedState()?.bound == true
        }
        // The context saves a state before it releases: let it finish applying.
        Thread.sleep(forTimeInterval: 0.2)

        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindRequired))

        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2), "the late answer's request was not sent again")
        XCTAssertFalse(self.network.requestGate.isSimBindHeld, "a late SIM_BIND_REQUIRED held the gate")
        XCTAssertEqual(self.count(Self.getSimBindState), 0, "a late SIM_BIND_REQUIRED probed")
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return answers.with { $0 } == 1
        }
    }

    /// The same for `SIM_BIND_LIMITED` after a state with neither `limited` nor `restricted`.
    func testALate403AfterAFreshStateIsSentAgainWithoutParking() {
        self.makeContext()
        let answers = self.startTest()
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))
        self.server.push(self.boundState)
        self.fixture.eventually {
            return self.savedState()?.bound == true
        }
        // The context saves a state before it releases: let it finish applying.
        Thread.sleep(forTimeInterval: 0.2)

        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindLimited))

        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2), "the late answer's request was not sent again")
        XCTAssertFalse(self.network.requestGate.hasSimBindLimitedParked, "a late SIM_BIND_LIMITED parked")
        XCTAssertEqual(self.count(Self.getSimBindState), 0, "a late SIM_BIND_LIMITED probed")
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return answers.with { $0 } == 1
        }
    }

    func testASessionResetWhileHeldProbesAgain() {
        self.makeContext()
        let _ = self.hold()
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
        self.server.flush()

        self.server.pushSessionReset()

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState, count: 2), "a session reset while held started no probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
    }

    func testForegroundWhileHeldProbes() {
        let foreground = ValuePromise<Bool>(false)
        self.makeContext(applicationInForeground: foreground.get())
        let _ = self.hold()
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
        self.server.flush()

        foreground.set(true)

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState, count: 2), "the foreground while held started no probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
    }

    func testAFailedProbeIsRetriedWhileHeld() {
        self.makeContext()
        let _ = self.hold()

        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .error(code: 500, text: "INTERNAL")))

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState, count: 2, timeout: 3.0), "a failed probe was given up")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
    }

    func testAStateWithRestrictedNeverStartsAHold() {
        self.makeContext()

        self.server.push(self.restrictedState)
        self.server.flush()
        let _ = self.startTest()

        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))
        XCTAssertFalse(self.network.requestGate.isSimBindHeld)
        XCTAssertEqual(self.count(Self.getSimBindState), 0, "a pushed state started a probe")
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
    }

    // MARK: - The saved state

    func testAFreshStateIsSaved() {
        self.makeContext()
        let answers = self.hold()

        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))

        self.fixture.eventually {
            let state = self.savedState()
            return state?.bound == true && state?.primary == true && state?.restricted == false
        }
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2))
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return answers.with { $0 } == 1
        }
    }

    /// A launch with a saved restriction asks the server at once, without a hold: a freeze lifted while the app was not
    /// running must lift the frozen screen.
    func testAStartWithASavedRestrictionProbesWithoutAHold() {
        self.saveState(flags: Self.boundBit | Self.requiredBit | Self.restrictedBit)
        self.makeContext()

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "a saved restriction started no probe")
        XCTAssertFalse(self.network.requestGate.isSimBindHeld, "a saved restriction started a hold")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
    }

    func testASavedRestrictionAnsweredUnrestrictedIsLiftedAndSaved() {
        self.saveState(flags: Self.boundBit | Self.requiredBit | Self.restrictedBit)
        let foreground = ValuePromise<Bool>(true)
        self.makeContext(applicationInForeground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "a saved restriction started no probe")

        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))

        self.fixture.eventually {
            return self.savedState()?.restricted == false
        }
        foreground.set(false)
        foreground.set(true)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.count(Self.getSimBindState), 1, "an unrestricted state kept probing")
    }

    func testASavedRestrictionProbesOnForeground() {
        self.saveState(flags: Self.boundBit | Self.requiredBit | Self.restrictedBit)
        let foreground = ValuePromise<Bool>(true)
        self.makeContext(applicationInForeground: foreground.get())
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "a saved restriction started no probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
        self.server.flush()

        foreground.set(false)
        foreground.set(true)

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState, count: 2), "the foreground while restricted started no probe")
        XCTAssertFalse(self.network.requestGate.isSimBindHeld)
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
    }

    func testAFailedProbeOfASavedRestrictionIsRetried() {
        self.saveState(flags: Self.boundBit | Self.requiredBit | Self.restrictedBit)
        self.makeContext()
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "a saved restriction started no probe")

        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .error(code: 500, text: "INTERNAL")))

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState, count: 2, timeout: 3.0), "a failed probe of a saved restriction was given up")
        XCTAssertFalse(self.network.requestGate.isSimBindHeld)
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
    }

    // MARK: - limited (Part 3)

    func testAFreshStateWithoutLimitedReleasesTheLimitedSet() {
        self.makeContext()
        let answers = self.refuseLimited()
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "the parking started no probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.limitedState)))
        self.server.flush()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.count(Name.helpTest), 1, "a limited state released the set")
        XCTAssertTrue(self.network.requestGate.hasSimBindLimitedParked)

        self.server.push(self.boundState)

        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2), "the state without limited did not release the set")
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return answers.with { $0 } == 1
        }
    }

    func testARestrictedStateKeepsTheLimitedSetWaiting() {
        self.makeContext()
        let _ = self.refuseLimited()
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.restrictedState)))
        self.server.flush()
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertEqual(self.count(Name.helpTest), 1, "a restricted state released the limited set")
        XCTAssertTrue(self.network.requestGate.hasSimBindLimitedParked)
    }

    func testAParkingWhileTheStateSaidNotLimitedProbes() {
        self.makeContext()
        self.server.push(self.boundState)
        self.fixture.eventually {
            return self.savedState() != nil
        }
        XCTAssertEqual(self.count(Self.getSimBindState), 0)

        let _ = self.refuseLimited()

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "a parking after a state without limited started no probe")
    }

    func testAParkingWhileTheStateSaysLimitedDoesNotProbe() {
        self.makeContext()
        self.server.push(self.limitedState)
        self.fixture.eventually {
            return self.savedState()?.limited == true
        }

        let _ = self.refuseLimited()
        self.server.flush()
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertEqual(self.count(Self.getSimBindState), 0, "a parking under a limited state probed")
    }

    func testWhileLimitedTheForegroundProbes() {
        let foreground = ValuePromise<Bool>(false)
        self.makeContext(applicationInForeground: foreground.get())
        self.server.push(self.limitedState)
        self.fixture.eventually {
            return self.savedState()?.limited == true
        }
        XCTAssertEqual(self.count(Self.getSimBindState), 0)

        foreground.set(true)

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "the foreground while limited started no probe")
    }

    func testTheLimitedEventsComeOncePerParking() {
        self.makeContext()
        guard let context = self.context else {
            XCTFail()
            return
        }
        let events = Atomic<Int>(value: 0)
        self.disposables.append(context.limitedEvents.start(next: { _ in
            let _ = events.modify { $0 + 1 }
        }))
        self.server.push(self.limitedState)
        self.fixture.eventually {
            return self.savedState()?.limited == true
        }
        let _ = self.refuseLimited()
        let _ = self.refuseLimited(count: 2)
        self.fixture.eventually {
            return events.with { $0 } == 2
        }
    }

    func testARefusalSoonAfterAReleaseWaitsForTheBackedOffProbe() {
        self.makeContext()
        let answers = self.refuseLimited()
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2), "the probe's state did not release the set")

        // Refused again right after the release: the server's state and its refusals disagree.
        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindLimited))
        self.server.flush()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.count(Self.getSimBindState), 1, "a refusal right after a release probed at once")
        XCTAssertEqual(self.count(Name.helpTest), 2, "the set went out again without a probe")

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState, count: 2), "no backed-off probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 3), "the backed-off probe's state did not release the set")
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return answers.with { $0 } == 1
        }
    }

    func testAnAnswerCarryingAStateIsApplied() {
        self.makeContext()
        guard let context = self.context else {
            XCTFail()
            return
        }
        let limitedState = self.limitedState
        let applied = self.fixture.wait(Signal<SimBindState?, NoError> { subscriber in
            context.queueForTesting.async {
                subscriber.putNext(context.applyAnswer(limitedState, source: "test"))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }) ?? nil
        XCTAssertEqual(applied?.limited, true)
        self.fixture.eventually {
            return self.savedState()?.limited == true
        }
        let lastFresh = self.fixture.wait(Signal<SimBindState?, NoError> { subscriber in
            context.queueForTesting.async {
                subscriber.putNext(context.lastFreshState)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }) ?? nil
        XCTAssertEqual(lastFresh, applied)
    }

    #if DEBUG
    func testTheLimitedSimulationOverlaysAndReleasesWhenOff() {
        self.makeContext()
        guard let context = self.context else {
            XCTFail()
            return
        }
        SimBindDebug.simulatesLimited = true
        let forward = Api.functions.messages.forwardMessages(flags: 0, fromPeer: .inputPeerSelf, id: [1], randomId: [1], toPeer: .inputPeerSelf, topMsgId: nil, replyTo: nil, scheduleDate: nil, scheduleRepeatPeriod: nil, sendAs: nil, quickReplyShortcut: nil, effect: nil, videoTimestamp: nil, allowPaidStars: nil, suggestedPost: nil)
        self.disposables.append(self.network.request(forward).start())

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "the simulated refusal started no probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))
        self.fixture.eventually {
            return (self.fixture.wait(context.state |> take(1)) ?? nil)?.limited == true
        }
        XCTAssertFalse(self.server.requestNames.contains("messages.forwardMessages"), "the simulated refusal went out")
        XCTAssertTrue(self.network.requestGate.hasSimBindLimitedParked)

        SimBindDebug.simulatesLimited = false

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState, count: 2), "turning the simulation off started no probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))
        XCTAssertTrue(self.server.waitForRequest("messages.forwardMessages"), "the server's state did not release the set")
    }

    /// The simulation reads every state as restricted, but what is saved is the server's: turning it off leaves no saved
    /// freeze behind.
    func testASimulatedFreezeSavesTheServersState() {
        SimBindDebug.simulatesFreeze = true
        self.makeContext()
        let _ = self.startTest()
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "the simulated hold started no probe")

        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))

        self.fixture.eventually {
            let state = self.savedState()
            return state?.bound == true && state?.restricted == false
        }
    }

    /// Turning the simulation off while it holds the gate asks the server at once, whose state releases the hold: the
    /// app does not wait for the next foreground (the frozen screen's debug button turns it off in place).
    func testTurningTheSimulationOffWhileHeldProbes() {
        SimBindDebug.simulatesFreeze = true
        let foreground = ValuePromise<Bool>(false)
        self.makeContext(applicationInForeground: foreground.get())
        let answers = self.startTest()
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState), "the simulated hold started no probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))
        self.server.flush()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(self.network.requestGate.isSimBindHeld, "the simulation released its own hold")

        SimBindDebug.simulatesFreeze = false

        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState, count: 2), "turning the simulation off started no probe")
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: .result(self.boundState)))
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest), "the server's state did not release the hold")
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return answers.with { $0 } == 1
        }
    }

    func testTheDebugOverlay() {
        XCTAssertNil(simBindDebugOverlay(nil, simulatesFreeze: false, role: nil, prompt: nil, limited: false))

        guard let simulated = simBindDebugOverlay(nil, simulatesFreeze: true, role: nil, prompt: nil, limited: false) else {
            XCTFail("the simulation gave no state")
            return
        }
        XCTAssertTrue(simulated.restricted && simulated.required && !simulated.bound && !simulated.primary)

        let thisDevice = simBindDebugOverlay(nil, simulatesFreeze: true, role: .thisDevice, prompt: nil, limited: false)
        XCTAssertTrue(thisDevice?.restricted == true && thisDevice?.bound == true && thisDevice?.primary == true)
        let anotherDevice = simBindDebugOverlay(nil, simulatesFreeze: true, role: .anotherDevice, prompt: nil, limited: false)
        XCTAssertTrue(anotherDevice?.restricted == true && anotherDevice?.bound == true && anotherDevice?.primary == false)
        let noMainDevice = simBindDebugOverlay(nil, simulatesFreeze: true, role: .noMainDevice, prompt: nil, limited: false)
        XCTAssertTrue(noMainDevice?.restricted == true && noMainDevice?.bound == false && noMainDevice?.primary == false)

        let server = SimBindState(bound: true, primary: false, weak: true, untilDate: 5, required: true, restricted: false)
        XCTAssertEqual(simBindDebugOverlay(server, simulatesFreeze: false, role: nil, prompt: nil, limited: false), server)
        // Part 3: a simulated role applies without the freeze too, so that SIM Verification's variants can be seen.
        let unfrozenRole = simBindDebugOverlay(server, simulatesFreeze: false, role: .thisDevice, prompt: nil, limited: false)
        XCTAssertTrue(unfrozenRole?.bound == true && unfrozenRole?.primary == true && unfrozenRole?.restricted == false)
        XCTAssertEqual(simBindDebugOverlay(server, simulatesFreeze: true, role: nil, prompt: nil, limited: false)?.restricted, true)
        XCTAssertEqual(simBindDebugOverlay(server, simulatesFreeze: true, role: nil, prompt: nil, limited: false)?.weak, true, "the simulation keeps the server's other fields")
    }
    #endif
}
