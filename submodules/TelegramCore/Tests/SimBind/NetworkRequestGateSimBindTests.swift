import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
import TelegramApi
@testable import TelegramCore

/// SIM binding (India), the frozen session (`NetworkRequestGate`'s hold): a request the server answers 401
/// SIM_BIND_REQUIRED waits at the gate instead of failing, every later request but the twelve the server still
/// answers waits before the engine, and a release sends them all again in their first order. Nothing in it decides a
/// logout: the account stays, and only the gate's close (the account's removal) fails what waits.
final class NetworkRequestGateSimBindTests: StateSyncTestCase {
    private static let simBindRequired = ScriptedAnswer.error(code: 401, text: "SIM_BIND_REQUIRED")
    private static let getSimBindState = "account.getSimBindState"
    private static let getUsers = "users.getUsers"

    /// How one request ended so far: its values and errors.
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
    }

    private var disposables: [Disposable] = []

    override func tearDown() {
        for disposable in self.disposables {
            disposable.dispose()
        }
        self.disposables = []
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

    /// Sends `help.test` and answers it SIM_BIND_REQUIRED: the gate is held from here on.
    private func holdWithHelpTest(file: StaticString = #filePath, line: UInt = #line) -> Outcome<Api.Bool> {
        let test = self.start(Api.functions.help.test())
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest), file: file, line: line)
        XCTAssertTrue(self.server.release(Name.helpTest, with: Self.simBindRequired), file: file, line: line)
        self.server.flush()
        XCTAssertTrue(self.network.requestGate.isSimBindHeld, "the gate did not hold", file: file, line: line)
        return test
    }

    private static func constructorId(_ payload: Data) -> UInt32 {
        return UInt32(littleEndian: payload.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
    }

    private static let simStatus: Api.InputSimStatus = .inputSimStatus(.init(flags: 0, status: .simMatchStatusUnsupported, trigger: "test", seq: 1, checkDate: 1, matchedSubscriptionId: nil, slots: nil, activeSubscriptionCount: nil, env: nil, iosAuthStatus: nil, iosHint: nil))

    func testAllowedFunctionIdsMatchTheSchema() {
        let payloads: [Data] = [
            Api.functions.account.requestSimBind(settings: .codeSettings(.init(flags: 0, logoutTokens: nil, token: nil, appSandbox: nil, simStatus: nil))).1.makeData(),
            Api.functions.account.confirmSimBind(flags: 0, phoneCodeHash: "h", phoneCode: "1", sim: nil, status: nil).1.makeData(),
            Api.functions.account.requestSimBindOutbound().1.makeData(),
            Api.functions.account.confirmSimBindOutbound(token: "t").1.makeData(),
            Api.functions.account.getSimBindState().1.makeData(),
            Api.functions.account.reportSimState(flags: 0, sim: nil).1.makeData(),
            Api.functions.account.reportSimBindDiagnostics(events: []).1.makeData(),
            Api.functions.account.getAuthorizations().1.makeData(),
            Api.functions.account.resetAuthorization(hash: 1).1.makeData(),
            Api.functions.auth.resetAuthorizations().1.makeData(),
            Api.functions.help.getConfig().1.makeData(),
            Api.functions.help.getAppConfig(hash: 0).1.makeData(),
            Api.functions.auth.logOut().1.makeData(),
            // Added by the spec of 2026-12-19: push registration, the language pack and Part 3's native binding.
            Api.functions.account.registerDevice(flags: 0, tokenType: 1, token: "t", appSandbox: .boolFalse, secret: Buffer(), otherUids: []).1.makeData(),
            Api.functions.account.unregisterDevice(tokenType: 1, token: "t", otherUids: []).1.makeData(),
            Api.functions.langpack.getLangPack(langPack: "ios", langCode: "en").1.makeData(),
            Api.functions.langpack.getDifference(langPack: "ios", langCode: "en", fromVersion: 1).1.makeData(),
            Api.functions.langpack.getStrings(langPack: "ios", langCode: "en", keys: []).1.makeData(),
            Api.functions.account.reportSimStatus(status: Self.simStatus).1.makeData(),
            Api.functions.account.requestSimBindNative().1.makeData(),
            Api.functions.account.confirmSimBindNative(nonce: "n", status: Self.simStatus).1.makeData()
        ]
        XCTAssertEqual(NetworkRequestGate.simBindAllowedFunctions.count, 21)
        XCTAssertEqual(Set(payloads.map(Self.constructorId)), NetworkRequestGate.simBindAllowedFunctions)
        for payload in payloads {
            XCTAssertTrue(NetworkRequestGate.isAllowedWhileSimBindHeld(payload: payload), "\(String(Self.constructorId(payload), radix: 16))")
        }
        XCTAssertFalse(NetworkRequestGate.isAllowedWhileSimBindHeld(payload: Api.functions.help.test().1.makeData()))
        XCTAssertFalse(NetworkRequestGate.isAllowedWhileSimBindHeld(payload: Data([0xad, 0x6a, 0x8a])), "a payload shorter than a constructor id")
    }

    func testARequestAnsweredSimBindRequiredWaitsInsteadOfFailing() {
        let holdsStarted = Atomic<Int>(value: 0)
        self.network.requestGate.setSimBindHoldStarted {
            let _ = holdsStarted.modify { $0 + 1 }
        }
        XCTAssertFalse(self.network.requestGate.isSimBindHeld)

        let test = self.holdWithHelpTest()

        XCTAssertEqual(test.valueCount, 0)
        XCTAssertEqual(test.errorList.count, 0, "the frozen request failed")
        XCTAssertEqual(holdsStarted.with { $0 }, 1)
    }

    func testWhileHeldOnlyAllowedCallsReachTheServer() {
        let _ = self.holdWithHelpTest()

        let parked = self.start(Api.functions.help.test())
        let _ = self.start(Api.functions.account.getSimBindState())
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        self.server.flush()

        XCTAssertEqual(self.server.requestNames, [Name.helpTest, Self.getSimBindState])
        XCTAssertEqual(parked.valueCount, 0)
        XCTAssertEqual(parked.errorList.count, 0)
    }

    func testReleaseSendsParkedRequestsAgainInOrder() {
        let first = self.holdWithHelpTest()
        let users = self.start(Api.functions.users.getUsers(id: [.inputUserSelf]))
        let second = self.start(Api.functions.help.test())
        self.server.flush()
        XCTAssertEqual(self.server.requestNames, [Name.helpTest])

        self.network.requestGate.releaseSimBindHold()

        XCTAssertFalse(self.network.requestGate.isSimBindHeld)
        XCTAssertTrue(self.server.waitForRequest(Name.helpTest, count: 3))
        XCTAssertEqual(self.server.requestNames, [Name.helpTest, Name.helpTest, Self.getUsers, Name.helpTest])
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        XCTAssertTrue(self.server.release(Self.getUsers, with: .result([Api.User]())))
        XCTAssertTrue(self.server.release(Name.helpTest, with: .result(StateSyncApi.boolTrue())))
        self.server.flush()
        self.fixture.eventually {
            return first.valueCount == 1 && users.valueCount == 1 && second.valueCount == 1
        }
        XCTAssertEqual(first.valueCount, 1)
        XCTAssertEqual(users.valueCount, 1)
        XCTAssertEqual(second.valueCount, 1)
        XCTAssertEqual(first.errorList.count + users.errorList.count + second.errorList.count, 0)
    }

    func testACancelledParkedRequestIsNotSentAgain() {
        let first = self.holdWithHelpTest()
        let users = self.start(Api.functions.users.getUsers(id: [.inputUserSelf]))
        first.disposable.dispose()
        users.disposable.dispose()

        self.network.requestGate.releaseSimBindHold()
        self.server.flush()

        XCTAssertEqual(self.server.requestNames, [Name.helpTest], "a cancelled request went out again")
    }

    func testCloseFailsParkedRequestsOnce() {
        let first = self.holdWithHelpTest()
        let users = self.start(Api.functions.users.getUsers(id: [.inputUserSelf]))

        self.network.closeForRemovedAccount()

        self.fixture.eventually {
            return first.errorList.count == 1 && users.errorList.count == 1
        }
        for outcome in [first.errorList, users.errorList] {
            XCTAssertEqual(outcome.count, 1)
            XCTAssertEqual(outcome.first?.errorCode, 400)
            XCTAssertEqual(outcome.first?.errorDescription, "ACCOUNT_REMOVED")
        }

        self.network.requestGate.releaseSimBindHold()
        self.server.flush()
        XCTAssertEqual(self.server.requestNames, [Name.helpTest], "a request failed by the close went out again")
        XCTAssertEqual(first.errorList.count, 1)
        XCTAssertEqual(users.errorList.count, 1)
    }

    func testAnAllowedCallAnsweredSimBindRequiredFails() {
        let state = self.start(Api.functions.account.getSimBindState())
        XCTAssertTrue(self.server.waitForRequest(Self.getSimBindState))
        XCTAssertTrue(self.server.release(Self.getSimBindState, with: Self.simBindRequired))
        self.server.flush()

        self.fixture.eventually {
            return state.errorList.count == 1
        }
        XCTAssertEqual(state.errorList.first?.errorCode, 401)
        XCTAssertEqual(state.errorList.first?.errorDescription, "SIM_BIND_REQUIRED")
        XCTAssertFalse(self.network.requestGate.isSimBindHeld)
    }

    /// An extension's network has no `SimBindStateContext`: nothing releases its hold, and nothing fails its requests.
    func testAHoldWithoutAReleaseLastsForever() {
        let first = self.holdWithHelpTest()
        let users = self.start(Api.functions.users.getUsers(id: [.inputUserSelf]))

        Thread.sleep(forTimeInterval: 1.0)
        self.server.flush()

        XCTAssertTrue(self.network.requestGate.isSimBindHeld)
        XCTAssertEqual(self.server.requestNames, [Name.helpTest])
        XCTAssertEqual(first.valueCount + first.errorList.count + users.valueCount + users.errorList.count, 0)
    }

    /// A media download's worker request in flight when the freeze starts parks like a main-session one.
    func testAWorkerRequestAnsweredSimBindRequiredWaitsToo() {
        self.server.onWorker(Name.helpTest, Self.simBindRequired)
        guard let download = self.fixture.wait(self.network.download(datacenterId: 2, isMedia: true, tag: nil)) else {
            XCTFail("no download session")
            return
        }
        let test = self.observe(download.request(Api.functions.help.test()))
        self.fixture.eventually {
            return self.network.requestGate.isSimBindHeld
        }
        self.server.flush()
        XCTAssertEqual(self.server.workerRequests.map(\.name), [Name.helpTest])
        XCTAssertEqual(test.errorList.count, 0, "the frozen worker request failed")

        self.network.requestGate.releaseSimBindHold()

        self.fixture.eventually {
            return self.server.workerRequests.count == 2
        }
        XCTAssertEqual(self.server.workerRequests.map(\.name), [Name.helpTest, Name.helpTest])
        XCTAssertEqual(test.errorList.count, 0)
        withExtendedLifetime(download) {
        }
    }
}
