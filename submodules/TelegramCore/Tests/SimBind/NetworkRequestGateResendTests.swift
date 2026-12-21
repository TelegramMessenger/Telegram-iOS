import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
@testable import TelegramCore

/// SIM binding (India): a request the gate sends again after a release. Unlike its first send, a resend's caller already
/// holds the request's disposable, so it can cancel while the engine is still taking the resend; and a resend can be
/// answered SIM_BIND_REQUIRED again, which holds the gate again.
final class NetworkRequestGateResendTests: XCTestCase {
    /// The gate logs its hold and release.
    private static let logger: Logger = {
        let path = NSTemporaryDirectory() + "network-request-gate-resend-tests-\(getpid())"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        return logger
    }()

    override func setUp() {
        super.setUp()
        Logger.setSharedLogger(NetworkRequestGateResendTests.logger)
    }

    /// Keeps every send it is handed, answers one when told, and counts the disposals of each send's disposable. With
    /// `onAdd`, runs it inside `add`, before the disposable is returned.
    private final class ScriptedService: NetworkEngineRequestService {
        private let lock = NSLock()
        private var requests: [NetworkEngineRequest] = []
        private var disposals: [Int] = []
        var onAdd: ((Int) -> Void)?

        var addedCount: Int {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.requests.count
        }

        func disposedCount(send index: Int) -> Int {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.disposals[index]
        }

        func add(_ request: NetworkEngineRequest) -> Disposable {
            self.lock.lock()
            let index = self.requests.count
            self.requests.append(request)
            self.disposals.append(0)
            self.lock.unlock()
            self.onAdd?(index)
            return ActionDisposable { [weak self] in
                guard let self else {
                    return
                }
                self.lock.lock()
                self.disposals[index] += 1
                self.lock.unlock()
            }
        }

        /// Answers send `index`; nothing when there was no such send (a failing test's count assertion says so).
        func answer(_ index: Int, with result: Result<NetworkEngineResponse, NetworkEngineRequestFailure>) {
            self.lock.lock()
            let request = index < self.requests.count ? self.requests[index] : nil
            self.lock.unlock()
            request?.completed(result)
        }
    }

    private static let info = NetworkEngineResponseInfo(timestamp: 0.0, networkType: 0, duration: 0.0)
    private static let simBindRequired: Result<NetworkEngineResponse, NetworkEngineRequestFailure> = .failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: 401, errorDescription: "SIM_BIND_REQUIRED"), info: NetworkRequestGateResendTests.info))
    private static let simBindLimited: Result<NetworkEngineResponse, NetworkEngineRequestFailure> = .failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: 403, errorDescription: "SIM_BIND_LIMITED"), info: NetworkRequestGateResendTests.info))
    private static let answered: Result<NetworkEngineResponse, NetworkEngineRequestFailure> = .success(NetworkEngineResponse(result: true, info: NetworkRequestGateResendTests.info))

    /// A call a frozen session refuses (constructor id 0 is none of the allowed ones), whose results are collected.
    private static func request(results: Atomic<[Bool]>) -> NetworkEngineRequest {
        return NetworkEngineRequest(
            payload: Data([0x00, 0x00, 0x00, 0x00]),
            metadata: WrappedRequestMetadata(metadata: "test", tag: nil),
            shortMetadata: WrappedRequestShortMetadata(shortMetadata: "test"),
            parse: { _ in true },
            options: NetworkEngineRequestOptions(),
            shouldContinueAfterError: { _ in false },
            dependsOn: nil,
            acknowledged: nil,
            progress: nil,
            completed: { result in
                let succeeded: Bool
                if case .success = result {
                    succeeded = true
                } else {
                    succeeded = false
                }
                let _ = results.modify { $0 + [succeeded] }
            }
        )
    }

    /// The caller cancels while the engine is taking the resend, before the gate has the resend's disposable: the
    /// cancellation must still reach the engine, or the request goes to the server after all (a deleted message sent,
    /// a cancelled upload uploaded) and can no longer be cancelled.
    func testACancelWhileTheEngineTakesAResendCancelsTheResend() {
        let gate = NetworkRequestGate()
        let service = ScriptedService()
        let results = Atomic<[Bool]>(value: [])
        let disposable = gate.add(Self.request(results: results), to: service)
        service.answer(0, with: Self.simBindRequired)
        XCTAssertTrue(gate.isSimBindHeld)

        service.onAdd = { index in
            if index == 1 {
                disposable.dispose()
            }
        }
        gate.releaseSimBindHold()

        XCTAssertEqual(service.addedCount, 2)
        XCTAssertEqual(service.disposedCount(send: 1), 1, "the resend stayed live in the engine after its caller cancelled")
        XCTAssertEqual(results.with { $0 }, [])
    }

    /// A cancel after the resend reached the engine cancels the resend, not the answered first send.
    func testACancelAfterAResendCancelsTheResend() {
        let gate = NetworkRequestGate()
        let service = ScriptedService()
        let results = Atomic<[Bool]>(value: [])
        let disposable = gate.add(Self.request(results: results), to: service)
        service.answer(0, with: Self.simBindRequired)
        gate.releaseSimBindHold()
        XCTAssertEqual(service.addedCount, 2)

        disposable.dispose()

        XCTAssertEqual(service.disposedCount(send: 1), 1, "the cancel did not reach the resend")
        XCTAssertEqual(results.with { $0 }, [])
    }

    /// The server answers SIM_BIND_REQUIRED again to the resend: the request waits again, the gate holds again, and the
    /// third send's answer completes the request exactly once.
    func testAResendAnsweredSimBindRequiredWaitsAgainAndCompletesOnce() {
        let gate = NetworkRequestGate()
        let service = ScriptedService()
        let holds = Atomic<Int>(value: 0)
        gate.setSimBindHoldStarted {
            let _ = holds.modify { $0 + 1 }
        }
        let results = Atomic<[Bool]>(value: [])
        let disposable = gate.add(Self.request(results: results), to: service)

        service.answer(0, with: Self.simBindRequired)
        XCTAssertTrue(gate.isSimBindHeld)
        gate.releaseSimBindHold()
        XCTAssertFalse(gate.isSimBindHeld)
        XCTAssertEqual(service.addedCount, 2)

        service.answer(1, with: Self.simBindRequired)
        XCTAssertTrue(gate.isSimBindHeld, "the resend's SIM_BIND_REQUIRED did not hold the gate again")
        XCTAssertEqual(holds.with { $0 }, 2)
        XCTAssertEqual(results.with { $0 }, [], "the resend's SIM_BIND_REQUIRED reached the caller")

        gate.releaseSimBindHold()
        XCTAssertEqual(service.addedCount, 3)
        service.answer(2, with: Self.answered)

        XCTAssertEqual(results.with { $0 }, [true])
        disposable.dispose()
        XCTAssertEqual(results.with { $0 }, [true])
        XCTAssertFalse(gate.isSimBindHeld)
    }
    // MARK: - A late answer (the server's note of 2026-12-20)

    /// A request sent before a state without `restricted` arrived (`releaseSimBindHold`, called on every such state,
    /// held or not) and answered `SIM_BIND_REQUIRED` after it: the answer is older than the state, so the request goes
    /// again at once, and the gate does not hold.
    func testALate401IsSentAgainAtOnceWithoutAHold() {
        let gate = NetworkRequestGate()
        let service = ScriptedService()
        let holds = Atomic<Int>(value: 0)
        gate.setSimBindHoldStarted {
            let _ = holds.modify { $0 + 1 }
        }
        let results = Atomic<[Bool]>(value: [])
        let _ = gate.add(Self.request(results: results), to: service)

        gate.releaseSimBindHold()
        service.answer(0, with: Self.simBindRequired)

        XCTAssertFalse(gate.isSimBindHeld, "a late SIM_BIND_REQUIRED held the gate")
        XCTAssertEqual(holds.with { $0 }, 0)
        XCTAssertEqual(service.addedCount, 2, "the late SIM_BIND_REQUIRED's request was not sent again")
        XCTAssertEqual(results.with { $0 }, [])
        service.answer(1, with: Self.answered)
        XCTAssertEqual(results.with { $0 }, [true])
    }

    /// The resend of a late answer is sent after the latest state: a `SIM_BIND_REQUIRED` to it is the server's, and holds.
    func testALate401sResendAnswered401Holds() {
        let gate = NetworkRequestGate()
        let service = ScriptedService()
        let results = Atomic<[Bool]>(value: [])
        let _ = gate.add(Self.request(results: results), to: service)
        gate.releaseSimBindHold()
        service.answer(0, with: Self.simBindRequired)
        XCTAssertEqual(service.addedCount, 2)

        service.answer(1, with: Self.simBindRequired)

        XCTAssertTrue(gate.isSimBindHeld, "a SIM_BIND_REQUIRED to a send after the latest state did not hold")
        XCTAssertEqual(service.addedCount, 2)
        XCTAssertEqual(results.with { $0 }, [])
    }

    /// A request sent after the latest state and answered `SIM_BIND_REQUIRED` holds, as before.
    func testA401ToASendAfterTheLatestStateHolds() {
        let gate = NetworkRequestGate()
        let service = ScriptedService()
        let results = Atomic<[Bool]>(value: [])
        gate.releaseSimBindHold()
        let _ = gate.add(Self.request(results: results), to: service)

        service.answer(0, with: Self.simBindRequired)

        XCTAssertTrue(gate.isSimBindHeld)
        XCTAssertEqual(service.addedCount, 1)
    }

    /// The same for `SIM_BIND_LIMITED` and a state with neither `limited` nor `restricted` (`releaseSimBindLimited`).
    func testALate403IsSentAgainAtOnceWithoutParking() {
        let gate = NetworkRequestGate()
        let service = ScriptedService()
        let parkings = Atomic<Int>(value: 0)
        gate.setSimBindLimitedParked {
            let _ = parkings.modify { $0 + 1 }
        }
        let results = Atomic<[Bool]>(value: [])
        let _ = gate.add(Self.request(results: results), to: service)

        gate.releaseSimBindLimited()
        service.answer(0, with: Self.simBindLimited)

        XCTAssertFalse(gate.hasSimBindLimitedParked, "a late SIM_BIND_LIMITED parked")
        XCTAssertEqual(parkings.with { $0 }, 0)
        XCTAssertEqual(service.addedCount, 2, "the late SIM_BIND_LIMITED's request was not sent again")
        service.answer(1, with: Self.simBindLimited)
        XCTAssertTrue(gate.hasSimBindLimitedParked, "a SIM_BIND_LIMITED to a send after the latest state did not park")
        XCTAssertEqual(results.with { $0 }, [])
    }

    /// A state without `restricted` but with `limited` releases only the hold: a `SIM_BIND_LIMITED` to a request sent
    /// before it is still the server's, and parks.
    func testAHoldsReleaseDoesNotMakeA403Late() {
        let gate = NetworkRequestGate()
        let service = ScriptedService()
        let results = Atomic<[Bool]>(value: [])
        let _ = gate.add(Self.request(results: results), to: service)

        gate.releaseSimBindHold()
        service.answer(0, with: Self.simBindLimited)

        XCTAssertTrue(gate.hasSimBindLimitedParked)
        XCTAssertEqual(service.addedCount, 1)
    }
    /// Another request's `SIM_BIND_REQUIRED`, to a send after the latest state, held the gate again: a late answer then
    /// waits with the held ones for the next release, as every request does while held.
    func testALate401WhileHeldAgainWaits() {
        let gate = NetworkRequestGate()
        let service = ScriptedService()
        let results = Atomic<[Bool]>(value: [])
        let _ = gate.add(Self.request(results: results), to: service)
        gate.releaseSimBindHold()
        let _ = gate.add(Self.request(results: results), to: service)
        service.answer(1, with: Self.simBindRequired)
        XCTAssertTrue(gate.isSimBindHeld)

        service.answer(0, with: Self.simBindRequired)

        XCTAssertEqual(service.addedCount, 2, "a late answer went out while the gate was held")
        gate.releaseSimBindHold()
        XCTAssertEqual(service.addedCount, 4)
        XCTAssertEqual(results.with { $0 }, [])
    }

    /// A cancel while the engine takes a late answer's resend reaches the engine, as a release's resend's does.
    func testACancelWhileTheEngineTakesALateResendCancelsIt() {
        let gate = NetworkRequestGate()
        let service = ScriptedService()
        let results = Atomic<[Bool]>(value: [])
        let disposable = gate.add(Self.request(results: results), to: service)
        gate.releaseSimBindHold()
        service.onAdd = { index in
            if index == 1 {
                disposable.dispose()
            }
        }

        service.answer(0, with: Self.simBindRequired)

        XCTAssertEqual(service.addedCount, 2)
        XCTAssertEqual(service.disposedCount(send: 1), 1, "the late resend stayed live in the engine after its caller cancelled")
        XCTAssertEqual(results.with { $0 }, [])
    }
}
