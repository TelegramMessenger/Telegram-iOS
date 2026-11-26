import XCTest
import CryptoKit
import SwiftSignalKit
import TelegramCore
@testable import TelegramCallsUI

// Opus DRED's weights are downloaded on first need (OpusDredWeightsLoader): a group call starts with them when they
// are cached or arrive within the start timeout (4 s in the app), else without DRED while the download goes on; a 1:1
// call never waits (prefetch).
final class OpusDredWeightsLoaderTests: XCTestCase {
    private var directory: URL!
    private let blob = Data((0 ..< 4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })

    override func setUp() {
        super.setUp()
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("dred-weights-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: self.directory)
        super.tearDown()
    }

    private var expected: OpusDredWeightsLoader.Expected {
        let sha256 = SHA256.hash(data: self.blob).map { String(format: "%02x", $0) }.joined()
        return OpusDredWeightsLoader.Expected(size: self.blob.count, sha256: sha256)
    }

    private final class FakeFetch {
        var calls = 0
        let result: Data?
        let delay: Double

        init(result: Data?, delay: Double) {
            self.result = result
            self.delay = delay
        }

        func signal() -> Signal<Data?, NoError> {
            self.calls += 1
            return .single(self.result) |> SwiftSignalKit.delay(self.delay, queue: Queue.concurrentDefaultQueue())
        }
    }

    private func makeLoader() -> OpusDredWeightsLoader {
        return OpusDredWeightsLoader(directory: self.directory, expected: self.expected)
    }

    // Waits for the call-start signal; returns what it gave and after how long.
    private func waitForCallStart(_ loader: OpusDredWeightsLoader, _ fetch: FakeFetch, timeout: Double) -> (Data?, Double) {
        let done = expectation(description: "call start")
        var result: Data?
        let start = CFAbsoluteTimeGetCurrent()
        var elapsed = 0.0
        let disposable = loader.weightsForCallStart(timeout: timeout, fetch: { fetch.signal() }).start(next: { value in
            result = value
            elapsed = CFAbsoluteTimeGetCurrent() - start
            done.fulfill()
        })
        wait(for: [done], timeout: timeout + 5.0)
        disposable.dispose()
        return (result, elapsed)
    }

    func testADownloadWithinTheTimeoutGivesTheWeightsAndCachesThem() {
        let fetch = FakeFetch(result: self.blob, delay: 0.05)
        let (weights, _) = self.waitForCallStart(self.makeLoader(), fetch, timeout: 2.0)
        XCTAssertEqual(weights, self.blob)
        XCTAssertEqual(fetch.calls, 1)

        // Another loader on the same directory (the next launch) has them at once, without downloading.
        let next = FakeFetch(result: nil, delay: 0.0)
        let loader = self.makeLoader()
        XCTAssertEqual(loader.cachedWeights(), self.blob)
        let (cached, elapsed) = self.waitForCallStart(loader, next, timeout: 2.0)
        XCTAssertEqual(cached, self.blob)
        XCTAssertLessThan(elapsed, 0.5)
        XCTAssertEqual(next.calls, 0)
    }

    func testASlowDownloadStartsTheCallWithoutWeightsAndGoesOn() {
        let fetch = FakeFetch(result: self.blob, delay: 0.6)
        let loader = self.makeLoader()
        let (weights, elapsed) = self.waitForCallStart(loader, fetch, timeout: 0.2)
        XCTAssertNil(weights)
        XCTAssertGreaterThanOrEqual(elapsed, 0.15)
        XCTAssertLessThan(elapsed, 0.55)

        // The download was not cancelled: the next call has the weights at once.
        let arrived = expectation(description: "download finished")
        Queue.mainQueue().after(1.0) {
            arrived.fulfill()
        }
        wait(for: [arrived], timeout: 3.0)
        XCTAssertEqual(loader.cachedWeights(), self.blob)
        let (next, nextElapsed) = self.waitForCallStart(loader, fetch, timeout: 0.2)
        XCTAssertEqual(next, self.blob)
        XCTAssertLessThan(nextElapsed, 0.15)
        XCTAssertEqual(fetch.calls, 1)
    }

    // A download that hangs costs the first call its wait, and no later call of the session waits again: they start
    // at once without DRED (a new download when none runs), and the first call after one lands has the weights.
    func testAfterAWaitInVainLaterCallsDoNotWait() {
        let hanging = FakeFetch(result: self.blob, delay: 0.8)
        let loader = self.makeLoader()
        let (first, firstElapsed) = self.waitForCallStart(loader, hanging, timeout: 0.2)
        XCTAssertNil(first)
        XCTAssertGreaterThanOrEqual(firstElapsed, 0.15)

        // While the download still runs: at once, and no second download.
        let (second, secondElapsed) = self.waitForCallStart(loader, hanging, timeout: 0.2)
        XCTAssertNil(second)
        XCTAssertLessThan(secondElapsed, 0.1)
        XCTAssertEqual(hanging.calls, 1)

        // Once it has landed: the weights.
        let arrived = expectation(description: "download finished")
        Queue.mainQueue().after(1.0) {
            arrived.fulfill()
        }
        wait(for: [arrived], timeout: 3.0)
        XCTAssertEqual(self.waitForCallStart(loader, hanging, timeout: 0.2).0, self.blob)
    }

    func testAfterAWaitInVainAFailedDownloadIsRetriedWithoutWaiting() {
        let failing = FakeFetch(result: nil, delay: 0.4)
        let loader = self.makeLoader()
        XCTAssertNil(self.waitForCallStart(loader, failing, timeout: 0.1).0)
        let ended = expectation(description: "download ended")
        Queue.mainQueue().after(0.6) {
            ended.fulfill()
        }
        wait(for: [ended], timeout: 3.0)
        let slow = FakeFetch(result: self.blob, delay: 0.3)
        let (next, elapsed) = self.waitForCallStart(loader, slow, timeout: 1.0)
        XCTAssertNil(next)
        XCTAssertLessThan(elapsed, 0.1)
        XCTAssertEqual(slow.calls, 1)
    }

    func testTwoCallsShareOneDownload() {
        let fetch = FakeFetch(result: self.blob, delay: 0.3)
        let loader = self.makeLoader()
        let first = loader.weightsForCallStart(timeout: 2.0, fetch: { fetch.signal() }).start()
        let (weights, _) = self.waitForCallStart(loader, fetch, timeout: 2.0)
        first.dispose()
        XCTAssertEqual(weights, self.blob)
        XCTAssertEqual(fetch.calls, 1)
    }

    // Weights that are not the pinned ones never reach libopus, are not kept, and the next call downloads again.
    func testWrongBytesAreRefused() {
        var wrong = self.blob
        wrong[100] ^= 0xFF
        let fetch = FakeFetch(result: wrong, delay: 0.05)
        let loader = self.makeLoader()
        let (weights, _) = self.waitForCallStart(loader, fetch, timeout: 0.5)
        XCTAssertNil(weights)
        XCTAssertNil(loader.cachedWeights())
        let _ = self.waitForCallStart(loader, fetch, timeout: 0.5)
        XCTAssertEqual(fetch.calls, 2)
    }

    // A download that fails (offline, no post yet) does not hold the call for the whole timeout, and the next call
    // tries again.
    func testAFailedDownloadIsRetriedByTheNextCall() {
        let fetch = FakeFetch(result: nil, delay: 0.05)
        let loader = self.makeLoader()
        let (first, elapsed) = self.waitForCallStart(loader, fetch, timeout: 2.0)
        XCTAssertNil(first)
        XCTAssertLessThan(elapsed, 1.0)
        XCTAssertNil(self.waitForCallStart(loader, fetch, timeout: 2.0).0)
        XCTAssertEqual(fetch.calls, 2)
    }

    // A cached file that was damaged on disk is not used: it is downloaded again.
    func testADamagedCachedFileIsDownloadedAgain() {
        let first = FakeFetch(result: self.blob, delay: 0.0)
        XCTAssertEqual(self.waitForCallStart(self.makeLoader(), first, timeout: 1.0).0, self.blob)
        let files = (try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil)) ?? []
        XCTAssertEqual(files.count, 1)
        if let file = files.first {
            var damaged = self.blob
            damaged[0] ^= 0xFF
            try? damaged.write(to: file)
        }
        let second = FakeFetch(result: self.blob, delay: 0.0)
        let loader = self.makeLoader()
        XCTAssertNil(loader.cachedWeights())
        XCTAssertEqual(self.waitForCallStart(loader, second, timeout: 1.0).0, self.blob)
        XCTAssertEqual(second.calls, 1)
    }

    // 1:1 calls never wait (owner, 2026-11-26): a call without cached weights starts without DRED and starts the
    // download for the next one, once however often it asks.
    func testPrefetchStartsOneDownloadAndCaches() {
        let fetch = FakeFetch(result: self.blob, delay: 0.2)
        let loader = self.makeLoader()
        let start = CFAbsoluteTimeGetCurrent()
        loader.prefetch(fetch: { fetch.signal() })
        loader.prefetch(fetch: { fetch.signal() })
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 0.1)
        XCTAssertEqual(fetch.calls, 1)
        XCTAssertNil(loader.cachedWeights())
        let landed = expectation(description: "download landed")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) {
            landed.fulfill()
        }
        wait(for: [landed], timeout: 2.0)
        XCTAssertEqual(loader.cachedWeights(), self.blob)
        XCTAssertEqual(self.makeLoader().cachedWeights(), self.blob)
        loader.prefetch(fetch: { fetch.signal() })
        XCTAssertEqual(fetch.calls, 1)
    }

    func testPrefetchWithCachedWeightsDoesNothing() {
        let first = FakeFetch(result: self.blob, delay: 0.0)
        XCTAssertEqual(self.waitForCallStart(self.makeLoader(), first, timeout: 1.0).0, self.blob)
        let fetch = FakeFetch(result: self.blob, delay: 0.0)
        self.makeLoader().prefetch(fetch: { fetch.signal() })
        XCTAssertEqual(fetch.calls, 0)
    }

    // The app's pin is libopus 1.6.1's blob (//third-party/opus:opus_dnn_weights).
    func testTheAppPinsLibopus161sWeights() {
        XCTAssertEqual(OpusDredWeightsLoader.Expected.opus161.size, 1998208)
        XCTAssertEqual(OpusDredWeightsLoader.Expected.opus161.sha256, "f4aed08a74ad36089194989e17514f0d9cd17ecde4d5c866470ea764387a84c8")
    }

    // The weights are asked for with messages.getVoipModels' version 1.
    func testTheAppAsksForVersion1() {
        XCTAssertEqual(OpusDredWeightsLoader.voipModelsVersion, 1)
    }

    private func model(id: Int64, size: Int64?, version: Int32 = 1) -> TelegramEngine.Calls.VoipModel {
        let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 1, size: size, fileReference: Data([1]), fileName: "weights_blob.bin")
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: size, attributes: [], alternativeRepresentations: [])
        return TelegramEngine.Calls.VoipModel(document: file, version: version)
    }

    // The record downloaded is the first of the pinned size, whatever its version or place; none of that size, none.
    func testTheWeightsAreTheRecordOfThePinnedSize() {
        let expected = OpusDredWeightsLoader.Expected.opus161
        let models = [self.model(id: 1, size: 512), self.model(id: 2, size: nil), self.model(id: 3, size: 1998208, version: 2), self.model(id: 4, size: 1998208)]
        XCTAssertEqual(OpusDredWeightsLoader.weightsDocument(in: models, expected: expected)?.fileId.id, 3)
        XCTAssertNil(OpusDredWeightsLoader.weightsDocument(in: [self.model(id: 1, size: 512), self.model(id: 2, size: nil)], expected: expected))
        XCTAssertNil(OpusDredWeightsLoader.weightsDocument(in: [], expected: expected))
    }
}
