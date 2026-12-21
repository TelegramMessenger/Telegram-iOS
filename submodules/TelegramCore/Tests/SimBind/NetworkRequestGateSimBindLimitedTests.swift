import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
import TelegramApi
@testable import TelegramCore

/// SIM binding (India), Part 3: a `limited` session (`NetworkRequestGate`'s second set). A request the server refuses
/// with `403 SIM_BIND_LIMITED` waits at the gate instead of failing, without holding the gate: every other request still
/// goes out. `releaseSimBindLimited` sends the set again in its first order; the hold's release and this one leave each
/// other's set alone; `close` fails what waits once.
final class NetworkRequestGateSimBindLimitedTests: StateSyncTestCase {
    private static let simBindLimited = ScriptedAnswer.error(code: 403, text: "SIM_BIND_LIMITED")
    private static let simBindRequired = ScriptedAnswer.error(code: 401, text: "SIM_BIND_REQUIRED")
    private static let getSimBindState = "account.getSimBindState"
    private static let getUsers = "users.getUsers"

    private final class Outcome<T> {
        let values = Atomic<[T]>(value: [])
        let errors = Atomic<[MTRpcError]>(value: [])
        let disposable = MetaDisposable()

        var valueCount: Int {
            return self.values.with { $0.count }
        }

        var errorList: [MTRpcError] {
            return self.errors.with { $0 }
        }

        var ended: Bool {
            return self.valueCount + self.errorList.count != 0
        }
    }

    private var disposables: [Disposable] = []

    override func tearDown() {
        for disposable in self.disposables {
            disposable.dispose()
        }
        self.disposables = []
        #if DEBUG
        SimBindDebug.simulatesLimited = false
        #endif
        super.tearDown()
    }

    private func observe<T>(_ signal: Signal<T, MTRpcError>) -> Outcome<T> {
        let outcome = Outcome<T>()
        self.disposables.append(outcome.disposable)
        outcome.disposable.set(signal.start(next: { [weak outcome] value in
            let _ = outcome?.values.modify { $0 + [value] }
        }, error: { [weak outcome] error in
            let _ = outcome?.errors.modify { $0 + [error] }
        }))
        return outcome
    }

    private func start<T>(_ data: (FunctionDescription, Buffer, DeserializeFunctionResponse<T>)) -> Outcome<T> {
        return self.observe(self.network.request(data))
    }

    /// Sends `help.test` and refuses it as limited: it waits from here on.
    private func refusedHelpTest(count: Int = 1, file: StaticString = #filePath, line: UInt = #line) -> Outcome<Api.Bool> {
        let test = self.start(Api.functions.help.test())
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: count), file: file, line: line)
        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindLimited), file: file, line: line)
        self.server.flush()
        return test
    }

    private func refusedGetUsers(file: StaticString = #filePath, line: UInt = #line) -> Outcome<[Api.User]> {
        let users = self.start(Api.functions.users.getUsers(id: [.inputUserSelf]))
        XCTAssertTrue(self.server.waitForRequest(Self.getUsers), file: file, line: line)
        XCTAssertTrue(self.server.release(Self.getUsers, with: Self.simBindLimited), file: file, line: line)
        self.server.flush()
        return users
    }

    func testALimitedRefusalWaitsWithoutHolding() {
        let refused = self.refusedHelpTest()

        XCTAssertFalse(refused.ended, "the limited request ended")
        XCTAssertFalse(self.network.requestGate.isSimBindHeld, "a limited refusal held the gate")
        XCTAssertTrue(self.network.requestGate.hasSimBindLimitedParked)

        let next = self.start(Api.functions.users.getUsers(id: [.inputUserSelf]))
        XCTAssertTrue(self.server.waitForRequest(Self.getUsers), "a later request waited")
        XCTAssertTrue(self.server.release(Self.getUsers, with: .result([Api.User]())))
        self.fixture.eventually {
            return next.valueCount == 1
        }
        XCTAssertFalse(refused.ended)
    }

    func testAnAllowedCallRefusedLimitedFails() {
        let state = self.start(Api.functions.account.getSimBindState())
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: Self.simBindLimited))
        self.server.flush()

        self.fixture.eventually {
            return state.errorList.count == 1
        }
        XCTAssertEqual(state.errorList.first?.errorCode, 403)
        XCTAssertEqual(state.errorList.first?.errorDescription, "SIM_BIND_LIMITED")
        XCTAssertFalse(self.network.requestGate.hasSimBindLimitedParked)
    }

    func testTheLimitedReleaseKeepsFirstAddedOrder() {
        let first = self.start(Api.functions.help.test())
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))
        let users = self.start(Api.functions.users.getUsers(id: [.inputUserSelf]))
        XCTAssertTrue(self.server.waitForRequest(Self.getUsers))
        let last = self.start(Api.functions.help.test())
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2))
        // Refused out of their order: users first.
        XCTAssertTrue(self.server.release(Self.getUsers, with: Self.simBindLimited))
        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindLimited))
        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindLimited))
        self.server.flush()
        XCTAssertEqual(self.server.requestNames, [Name.helpTest, Self.getUsers, Name.helpTest])

        self.network.requestGate.releaseSimBindLimited()

        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 4))
        XCTAssertTrue(self.server.waitForRequest(Self.getUsers, count: 2))
        XCTAssertEqual(self.server.requestNames, [Name.helpTest, Self.getUsers, Name.helpTest, Name.helpTest, Self.getUsers, Name.helpTest])
        XCTAssertFalse(self.network.requestGate.hasSimBindLimitedParked)
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        XCTAssertTrue(self.server.release(Self.getUsers, with: .result([Api.User]())))
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return first.valueCount == 1 && users.valueCount == 1 && last.valueCount == 1
        }
        XCTAssertEqual(first.errorList.count + users.errorList.count + last.errorList.count, 0)
    }

    func testTheHoldsReleaseLeavesTheLimitedSet() {
        let limited = self.refusedGetUsers()
        let held = self.start(Api.functions.help.test())
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))
        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindRequired))
        self.server.flush()
        XCTAssertTrue(self.network.requestGate.isSimBindHeld)

        self.network.requestGate.releaseSimBindHold()

        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2))
        self.server.flush()
        XCTAssertEqual(self.server.requestNames, [Self.getUsers, Name.helpTest, Name.helpTest], "the hold's release sent a limited request")
        XCTAssertFalse(limited.ended)
        XCTAssertTrue(self.network.requestGate.hasSimBindLimitedParked)

        self.network.requestGate.releaseSimBindLimited()
        XCTAssertTrue(self.server.waitForRequest(Self.getUsers, count: 2))
        withExtendedLifetime(held) {
        }
    }

    func testTheLimitedReleaseLeavesTheHold() {
        let limited = self.refusedGetUsers()
        let held = self.start(Api.functions.help.test())
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))
        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindRequired))
        self.server.flush()
        XCTAssertTrue(self.network.requestGate.isSimBindHeld)

        self.network.requestGate.releaseSimBindLimited()
        self.server.flush()

        XCTAssertTrue(self.network.requestGate.isSimBindHeld, "the limited release ended the hold")
        XCTAssertEqual(self.server.requestNames, [Self.getUsers, Name.helpTest], "a request went out while held")
        XCTAssertFalse(limited.ended)
        XCTAssertFalse(held.ended)

        // While held, the released request waits with the held ones, and the hold's release sends both in first order.
        self.network.requestGate.releaseSimBindHold()
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2))
        XCTAssertTrue(self.server.waitForRequest(Self.getUsers, count: 2))
        XCTAssertEqual(self.server.requestNames, [Self.getUsers, Name.helpTest, Self.getUsers, Name.helpTest])
    }

    /// An extension's network has no `SimBindStateContext`: nothing releases the set, and nothing fails it.
    func testANetworkWithoutAContextKeepsLimitedRequestsWaiting() {
        let refused = self.refusedHelpTest()

        Thread.sleep(forTimeInterval: 1.0)
        self.server.flush()

        XCTAssertFalse(refused.ended)
        XCTAssertEqual(self.server.requestNames, [Name.helpTest])
        XCTAssertTrue(self.network.requestGate.hasSimBindLimitedParked)
    }

    func testCloseFailsTheLimitedSetOnce() {
        let first = self.refusedHelpTest()
        let users = self.refusedGetUsers()

        self.network.closeForRemovedAccount()

        self.fixture.eventually {
            return first.errorList.count == 1 && users.errorList.count == 1
        }
        for errors in [first.errorList, users.errorList] {
            XCTAssertEqual(errors.count, 1)
            XCTAssertEqual(errors.first?.errorCode, 400)
            XCTAssertEqual(errors.first?.errorDescription, "ACCOUNT_REMOVED")
        }

        self.network.requestGate.releaseSimBindLimited()
        self.server.flush()
        XCTAssertEqual(self.server.requestNames, [Name.helpTest, Self.getUsers], "a request failed by the close went out again")
        XCTAssertEqual(first.errorList.count, 1)
        XCTAssertEqual(users.errorList.count, 1)
        XCTAssertFalse(self.network.requestGate.hasSimBindLimitedParked)
    }

    func testTheLimitedCapFailsTheOldest() {
        XCTAssertEqual(NetworkRequestGate.simBindLimitedCap, 500)
        self.server.always(Name.helpTest, { _ in Self.simBindLimited })
        var outcomes: [Outcome<Api.Bool>] = []
        for _ in 0 ..< 501 {
            outcomes.append(self.start(Api.functions.help.test()))
        }
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 501))
        self.fixture.eventually {
            return outcomes[0].errorList.count == 1
        }
        self.server.flush()

        XCTAssertEqual(outcomes[0].errorList.first?.errorCode, 403)
        XCTAssertEqual(outcomes[0].errorList.first?.errorDescription, "SIM_BIND_LIMITED")
        XCTAssertEqual(outcomes.dropFirst().filter(\.ended).count, 0, "more than the oldest failed")
    }

    func testACancelledLimitedRequestIsDropped() {
        let cancelled = self.refusedHelpTest()
        let kept = self.refusedGetUsers()
        cancelled.disposable.dispose()

        self.network.requestGate.releaseSimBindLimited()

        XCTAssertTrue(self.server.waitForRequest(Self.getUsers, count: 2))
        self.server.flush()
        XCTAssertEqual(self.server.requestNames, [Name.helpTest, Self.getUsers, Self.getUsers], "a cancelled request went out again")
        withExtendedLifetime(kept) {
        }
    }

    func testTheListenerRunsOncePerParking() {
        let parkings = Atomic<Int>(value: 0)
        self.network.requestGate.setSimBindLimitedParked {
            let _ = parkings.modify { $0 + 1 }
        }

        let _ = self.refusedHelpTest()
        self.fixture.eventually {
            return parkings.with { $0 } == 1
        }
        let _ = self.refusedGetUsers()
        self.fixture.eventually {
            return parkings.with { $0 } == 2
        }
        // An answer that is not a limited refusal parks nothing.
        let answered = self.start(Api.functions.help.test())
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 2))
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.fixture.eventually {
            return answered.valueCount == 1
        }
        XCTAssertEqual(parkings.with { $0 }, 2)
    }

    #if DEBUG
    func testTheLimitedSimulationParksTheSendsWithoutSending() {
        let forward = Api.functions.messages.forwardMessages(flags: 0, fromPeer: .inputPeerSelf, id: [1], randomId: [1], toPeer: .inputPeerSelf, topMsgId: nil, replyTo: nil, scheduleDate: nil, scheduleRepeatPeriod: nil, sendAs: nil, quickReplyShortcut: nil, effect: nil, videoTimestamp: nil, allowPaidStars: nil, suggestedPost: nil)
        let payload = forward.1.makeData()
        let constructorId = UInt32(littleEndian: payload.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        XCTAssertEqual(NetworkRequestGate.simBindDebugLimitedFunctions, [0xfef48f62, 0x57af76ca, 0x1bf89d74, 0x13704a7c])
        XCTAssertTrue(NetworkRequestGate.simBindDebugLimitedFunctions.contains(constructorId))

        let parkings = Atomic<Int>(value: 0)
        self.network.requestGate.setSimBindLimitedParked {
            let _ = parkings.modify { $0 + 1 }
        }
        SimBindDebug.simulatesLimited = true

        let parked = self.start(forward)
        let test = self.start(Api.functions.help.test())
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest))
        self.server.flush()

        XCTAssertEqual(self.server.requestNames, [Name.helpTest], "the simulation sent a refused call")
        XCTAssertFalse(parked.ended)
        XCTAssertEqual(parkings.with { $0 }, 1)
        XCTAssertFalse(self.network.requestGate.isSimBindHeld)
        withExtendedLifetime(test) {
        }
    }
    #endif
}
