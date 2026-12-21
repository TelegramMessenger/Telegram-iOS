import Foundation
import XCTest
import SwiftSignalKit
import NetworkPrimitives
import Postbox
@testable import TelegramCore

/// An answered request lets go of its bytes (#296). The engine's disposable for a request holds the request until it is
/// disposed (legacy transport's holds its `pending request`, the scripted server's the request itself), and the
/// request the gate hands the engine completes into the gate's entry. When the entry kept that disposable after the
/// answer, the two held each other for good: every answered request stayed in memory with its payload, an upload's
/// 512 KB parts too, and a file over 1 GB sent from Paperclip > File had the app killed for memory around its 1 GB mark.
final class NetworkRequestGateReleaseTests: XCTestCase {
    /// Counts the request payloads still in memory, and the most that were at once.
    private final class LivePayloads {
        private let lock = NSLock()
        private var live = 0
        private var peak = 0

        var count: Int {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.live
        }

        var maximum: Int {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.peak
        }

        /// A copy of `data` whose release is counted.
        func make(_ data: Data) -> Data {
            let count = data.count
            let bytes = malloc(max(1, count))!
            data.copyBytes(to: bytes.assumingMemoryBound(to: UInt8.self), count: count)
            self.lock.lock()
            self.live += 1
            self.peak = max(self.peak, self.live)
            self.lock.unlock()
            return Data(bytesNoCopy: bytes, count: count, deallocator: .custom({ [self] pointer, _ in
                free(pointer)
                self.lock.lock()
                self.live -= 1
                self.lock.unlock()
            }))
        }
    }

    /// Answers every request with `true`, on its own queue or (`answersAtOnce`) before `add` returns, and returns a
    /// disposable that holds the request until it is disposed, as legacy transport's does.
    private final class AnsweringService: NetworkEngineRequestService {
        private let queue = Queue(name: "NetworkRequestGateReleaseTests")
        private let answersAtOnce: Bool

        init(answersAtOnce: Bool = false) {
            self.answersAtOnce = answersAtOnce
        }

        func add(_ request: NetworkEngineRequest) -> Disposable {
            let answer = {
                request.completed(.success(NetworkEngineResponse(result: true, info: NetworkEngineResponseInfo(timestamp: 0.0, networkType: 0, duration: 0.0))))
            }
            if self.answersAtOnce {
                answer()
            } else {
                self.queue.async(answer)
            }
            return ActionDisposable {
                withExtendedLifetime(request) {
                }
            }
        }
    }

    /// Never answers; counts the disposals of the disposables it returns, each of which holds its request. With
    /// `onAdd`, runs it before `add` returns.
    private final class SilentService: NetworkEngineRequestService {
        private let lock = NSLock()
        private var disposals = 0
        var onAdd: (() -> Void)?

        var disposedCount: Int {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.disposals
        }

        func add(_ request: NetworkEngineRequest) -> Disposable {
            self.onAdd?()
            return ActionDisposable { [weak self] in
                withExtendedLifetime(request) {
                }
                guard let self else {
                    return
                }
                self.lock.lock()
                self.disposals += 1
                self.lock.unlock()
            }
        }
    }

    private static func request(payload: Data, completed: @escaping (Result<NetworkEngineResponse, NetworkEngineRequestFailure>) -> Void) -> NetworkEngineRequest {
        return NetworkEngineRequest(
            payload: payload,
            metadata: WrappedRequestMetadata(metadata: "upload.saveBigFilePart", tag: nil),
            shortMetadata: WrappedRequestShortMetadata(shortMetadata: "upload.saveBigFilePart"),
            parse: { _ in true },
            options: NetworkEngineRequestOptions(),
            shouldContinueAfterError: { _ in false },
            dependsOn: nil,
            acknowledged: nil,
            progress: nil,
            completed: completed
        )
    }

    /// Sends one request through `gate` the way `Download` does (a signal whose disposable is the gate's), and waits
    /// for its answer.
    private func send(through gate: NetworkRequestGate, to service: NetworkEngineRequestService, payload: Data) {
        let answered = self.expectation(description: "answered")
        let disposable = Signal<Void, NoError> { subscriber in
            return gate.add(NetworkRequestGateReleaseTests.request(payload: payload, completed: { _ in
                subscriber.putCompletion()
            }), to: service)
        }.start(completed: {
            answered.fulfill()
        })
        self.wait(for: [answered], timeout: 5.0)
        disposable.dispose()
    }

    private func waitUntilReleased(_ payloads: LivePayloads, timeout: Double = 5.0) {
        let deadline = CFAbsoluteTimeGetCurrent() + timeout
        while payloads.count != 0 && CFAbsoluteTimeGetCurrent() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    func testAnAnsweredRequestLetsGoOfItsPayload() {
        let gate = NetworkRequestGate()
        let service = AnsweringService()
        let payloads = LivePayloads()

        self.send(through: gate, to: service, payload: payloads.make(Data(count: 512 * 1024)))

        self.waitUntilReleased(payloads)
        XCTAssertEqual(payloads.count, 0, "an answered request kept its payload")
    }

    /// An engine may answer before `add` returns its disposable to the gate.
    func testARequestAnsweredBeforeTheEngineReturnsLetsGoOfItsPayload() {
        let gate = NetworkRequestGate()
        let service = AnsweringService(answersAtOnce: true)
        let payloads = LivePayloads()

        self.send(through: gate, to: service, payload: payloads.make(Data(count: 512 * 1024)))

        self.waitUntilReleased(payloads)
        XCTAssertEqual(payloads.count, 0, "a request answered at once kept its payload")
    }

    /// The caller's cancellation reaches the engine once, a later close does nothing more to the request, and the
    /// request lets go of its payload.
    func testACancelledRequestIsCancelledInTheEngineAndLetsGoOfItsPayload() {
        let gate = NetworkRequestGate()
        let service = SilentService()
        let payloads = LivePayloads()
        let ended = Atomic<Int>(value: 0)

        let disposable = gate.add(NetworkRequestGateReleaseTests.request(payload: payloads.make(Data(count: 512 * 1024)), completed: { _ in
            let _ = ended.modify { $0 + 1 }
        }), to: service)
        disposable.dispose()
        // The gate's close afterwards neither cancels it again nor fails it.
        gate.close()

        XCTAssertEqual(service.disposedCount, 1, "the cancellation did not reach the engine once")
        XCTAssertEqual(ended.with { $0 }, 0, "a cancelled request completed")
        self.waitUntilReleased(payloads)
        XCTAssertEqual(payloads.count, 0, "a cancelled request kept its payload")
    }

    /// The gate closes while the engine takes the request, before the gate has its disposable: the request is
    /// cancelled in the engine, fails once, and lets go of its payload.
    func testARequestTheGateClosesOnWhileTheEngineTakesItIsCancelledAndFailsOnce() {
        let gate = NetworkRequestGate()
        let service = SilentService()
        service.onAdd = {
            gate.close()
        }
        let payloads = LivePayloads()
        let errors = Atomic<[String]>(value: [])

        let disposable = gate.add(NetworkRequestGateReleaseTests.request(payload: payloads.make(Data(count: 512 * 1024)), completed: { result in
            if case let .failure(failure) = result {
                let _ = errors.modify { $0 + [failure.error.errorDescription] }
            }
        }), to: service)
        service.onAdd = nil
        disposable.dispose()

        XCTAssertEqual(service.disposedCount, 1, "the close did not cancel the request in the engine once")
        XCTAssertEqual(errors.with { $0 }, ["ACCOUNT_REMOVED"])
        self.waitUntilReleased(payloads)
        XCTAssertEqual(payloads.count, 0, "a request the gate closed on kept its payload")
    }

    /// The report's case: a file over 1 GB uploads part by part through the gate, and its parts never pile up in
    /// memory. The file is sparse (truncated, not written), so it takes no disk space.
    func testAnUploadPastOneGigabyteKeepsOnlyItsPartsInFlight() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("NetworkRequestGateReleaseTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let path = directory.appendingPathComponent("video.mp4").path
        let size: Int64 = 1024 * 1024 * 1024 + 512 * 1024 + 4096
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: nil))
        XCTAssertEqual(truncate(path, off_t(size)), 0)

        let gate = NetworkRequestGate()
        let service = AnsweringService()
        let payloads = LivePayloads()
        let partCount = Atomic<Int>(value: 0)
        let result = Atomic<MultipartIntermediateResult??>(value: nil)
        let finished = self.expectation(description: "upload finished")
        // Every failing part in flight reports the upload's failure.
        finished.assertForOverFulfill = false

        let manager = MultipartUploadManager(headerSize: { 0 }, data: .single(.resourceData(MediaResourceData(path: path, offset: 0, size: size, complete: true))), encryptionKey: nil, hintFileSize: size, hintFileIsLarge: false, forceNoBigParts: false, useLargerParts: false, increaseParallelParts: false, uploadPart: { part in
            let _ = partCount.modify { $0 + 1 }
            return Signal { subscriber in
                return gate.add(NetworkRequestGateReleaseTests.request(payload: payloads.make(part.data), completed: { result in
                    switch result {
                    case .success:
                        subscriber.putCompletion()
                    case .failure:
                        subscriber.putError(.generic)
                    }
                }), to: service)
            }
        }, progress: { _ in
        }, completed: { value in
            let _ = result.swap(.some(value))
            finished.fulfill()
        })
        manager.start()
        self.wait(for: [finished], timeout: 300.0)

        guard case let .some(.some(uploaded)) = result.with({ $0 }) else {
            XCTFail("the upload failed")
            return
        }
        XCTAssertEqual(uploaded.size, size)
        XCTAssertEqual(uploaded.bigTotalParts, 2050)
        XCTAssertEqual(partCount.with { $0 }, 2050)

        self.waitUntilReleased(payloads)
        XCTAssertEqual(payloads.count, 0, "answered parts stayed in memory")
        XCTAssertLessThanOrEqual(payloads.maximum, 2 * manager.parallelParts, "answered parts piled up in memory")
        withExtendedLifetime(manager) {
        }
    }
}
