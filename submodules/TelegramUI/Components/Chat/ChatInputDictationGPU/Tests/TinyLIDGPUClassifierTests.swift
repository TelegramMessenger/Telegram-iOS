import Foundation
import Metal
import XCTest
import ChatInputDictationEngine
import ChatInputDictationGPU

/// tinylid's GPU classifier as the app makes it: built in the background, used only in front, every call it can't
/// serve left to tinylid's CPU, one call at a time.
final class TinyLIDGPUClassifierTests: XCTestCase {
    override func tearDown() {
        TinyASRGPUEncoder.isAppInFront = true
        super.tearDown()
    }

    private func lid() throws -> TinyLIDModel {
        return try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
    }

    private func classifier(fileURL: URL = TestResources.tinylidModelURL, buildDelay: TimeInterval = 0) throws -> TinyLIDGPUClassifier {
        let classifier = try XCTUnwrap(TinyLIDGPUClassifier.make(fileURL: fileURL, libraryURL: GPUTestSupport.libraryURL, device: try GPUTestSupport.device(), buildDelay: buildDelay, log: { print("TINYLID GPU \($0)") }))
        classifier.waitBound = 60
        return classifier
    }

    private func accept(_ probabilities: [Float]) -> Bool {
        return MessageTranscriber.acceptsHostVerdict(probabilities, sureBar: 0.60)
    }

    private func largestDifference(_ a: [String: Double], _ b: [String: Double]) -> Double {
        return a.keys.map { abs((a[$0] ?? 0) - (b[$0] ?? 1)) }.max() ?? 1.0
    }

    func testItMatchesTheCPUThroughTheModel() throws {
        let lid = try self.lid()
        let classifier = try self.classifier()
        let samples = TestResources.clip("ru.wav")
        let gpu = lid.predict(samples, exact: false, host: classifier, accept: self.accept)
        XCTAssertEqual(gpu.classifiedBy, "gpu")
        XCTAssertLessThanOrEqual(self.largestDifference(gpu.scores, lid.predict(samples, exact: false)), 0.02)
        XCTAssertEqual(classifier.gpuCalls, 1)
    }

    func testNotInFrontGoesToTheCPUWithoutTheGPU() throws {
        let lid = try self.lid()
        let classifier = try self.classifier()
        let samples = TestResources.clip("ru.wav")
        XCTAssertEqual(lid.predict(samples, exact: false, host: classifier, accept: self.accept).classifiedBy, "gpu")
        TinyASRGPUEncoder.isAppInFront = false
        let behind = lid.predict(samples, exact: false, host: classifier, accept: self.accept)
        XCTAssertEqual(behind.classifiedBy, "cpu (not in front)")
        XCTAssertEqual(behind.scores, lid.predict(samples, exact: false))
        XCTAssertEqual(classifier.gpuCalls, 1, "no GPU work while behind")
        XCTAssertEqual(classifier.scratchBytes, 0)
        TinyASRGPUEncoder.isAppInFront = true
        XCTAssertEqual(lid.predict(samples, exact: false, host: classifier, accept: self.accept).classifiedBy, "gpu")
        XCTAssertEqual(classifier.gpuCalls, 2)
    }

    func testASlowBuildIsWaitedForThenRetried() throws {
        let lid = try self.lid()
        let classifier = try self.classifier(buildDelay: 2.0)
        classifier.waitBound = 0.1
        let samples = TestResources.clip("ru.wav")
        XCTAssertEqual(lid.predict(samples, exact: false, host: classifier, accept: self.accept).classifiedBy, "cpu (building)")
        Thread.sleep(forTimeInterval: 2.5)
        XCTAssertEqual(lid.predict(samples, exact: false, host: classifier, accept: self.accept).classifiedBy, "gpu")
    }

    func testAFailedBuildLeavesEveryCallToTheCPU() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tinylid-gpu-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
        }
        let truncated = folder.appendingPathComponent("tinylid.bin")
        try Data(contentsOf: TestResources.tinylidModelURL).prefix(10_000).write(to: truncated)
        let lid = try self.lid()
        let classifier = try self.classifier(fileURL: truncated)
        let samples = TestResources.clip("ru.wav")
        for _ in 0 ..< 2 {
            XCTAssertEqual(lid.predict(samples, exact: false, host: classifier, accept: self.accept).classifiedBy, "cpu (build failed)")
        }
        XCTAssertEqual(classifier.gpuCalls, 0)
    }

    /// Loud or clipped audio past fp16's range: that call goes to the CPU, the next is the GPU's again.
    func testANonFiniteAnswerGoesToTheCPUForThatCallOnly() throws {
        let classifier = try self.classifier()
        let frames = 100
        var probabilities = [Float](repeating: 0, count: 60)
        let huge = [Float](repeating: 1e30, count: frames * 80)
        let answered = huge.withUnsafeBufferPointer { mel in
            classifier.classify(mel: mel.baseAddress!, frames: frames, melBins: 80, valid: 50, probabilities: &probabilities, count: 60)
        }
        XCTAssertFalse(answered)
        XCTAssertEqual(classifier.refusal, "non-finite")
        let lid = try self.lid()
        XCTAssertEqual(lid.predict(TestResources.clip("ru.wav"), exact: false, host: classifier, accept: self.accept).classifiedBy, "gpu")
    }

    func testTwoCallsAtOnceBothMatchTheCPU() throws {
        let lid = try self.lid()
        let classifier = try self.classifier()
        let clips = ["ru.wav", "en.wav"]
        var results: [String: TinyLIDPrediction] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: clips.count) { i in
            let prediction = lid.predict(TestResources.clip(clips[i]), exact: false, host: classifier, accept: { _ in true })
            lock.lock()
            results[clips[i]] = prediction
            lock.unlock()
        }
        for name in clips {
            let prediction = try XCTUnwrap(results[name])
            XCTAssertEqual(prediction.classifiedBy, "gpu", name)
            XCTAssertLessThanOrEqual(self.largestDifference(prediction.scores, lid.predict(TestResources.clip(name), exact: false)), 0.02, name)
        }
        XCTAssertEqual(classifier.gpuCalls, 2)
    }

    func testTheScratchIsZeroBetweenCalls() throws {
        let lid = try self.lid()
        let classifier = try self.classifier()
        XCTAssertEqual(classifier.scratchBytes, 0)
        let _ = lid.predict(TestResources.clip("ru-long.wav"), exact: false, host: classifier, accept: { _ in true })
        XCTAssertEqual(classifier.scratchBytes, 0)
        XCTAssertGreaterThan(classifier.lastCallScratchBytes, 0)
    }
}
