import Foundation
import Metal
import XCTest
import ChatInputDictationEngine
import ChatInputDictationGPU

/// tinylid's classification on this Mac's GPU (`TinyLIDGPUGraph`, through `TinyLIDModel.predict(_:exact:host:accept:)`)
/// against tinylid's own CPU: every probability within 0.02, the same top language wherever the CPU's top two are more
/// than 0.04 apart, and the same route for a message wherever the guard takes the GPU's answer (the design of
/// 2026-12-03).
final class TinyLIDGPUGraphTests: XCTestCase {
    /// The graph as tinylid's host, every answer taken.
    private final class GraphHost: TinyLIDHostClassifier {
        let graph: TinyLIDGPUGraph
        var peakScratch = 0
        let refusal = "the graph answered false"

        init(graph: TinyLIDGPUGraph) {
            self.graph = graph
        }

        func classify(mel: UnsafePointer<Float>, frames: Int, melBins: Int, valid: Int, probabilities: UnsafeMutablePointer<Float>, count: Int) -> Bool {
            let answered = self.graph.classify(mel: mel, frames: frames, valid: valid, probabilities: probabilities)
            self.peakScratch = max(self.peakScratch, self.graph.lastCallScratchBytes)
            return answered
        }
    }

    static let clipNames = ["ar.wav", "de.wav", "en.wav", "en-short.wav", "en-phrase.wav", "en-talk.wav", "pt.wav", "ru.wav", "ru-long.wav", "ru-talk.wav", "uk.wav"]
    static let tolerance: Double = 0.02

    private func make() throws -> (TinyLIDModel, GraphHost) {
        let data = try Data(contentsOf: TestResources.tinylidModelURL, options: .alwaysMapped)
        let lid = try XCTUnwrap(TinyLIDModel(data: data))
        let device = try GPUTestSupport.device()
        let library = try device.makeLibrary(URL: GPUTestSupport.libraryURL)
        return (lid, GraphHost(graph: try TinyLIDGPUGraph(device: device, library: library, file: data)))
    }

    /// The speech of a clip as a message's verdict hears it (`SpeechTrim`, at most 30 s).
    private func speech(_ samples: [Float]) -> [Float] {
        var joined: [Float] = []
        for range in SpeechTrim.keptRanges(of: samples, limitSamples: 30 * 16000) {
            joined += samples[range]
        }
        return joined.isEmpty ? samples : joined
    }

    private let routing = MessageTranscriber.routing(packs: TestResources.allPacks, downloaded: Set(TestResources.allPacks))

    /// Compares the GPU's verdict with the CPU's on `samples`; returns the largest difference and records failures.
    @discardableResult
    private func compare(_ lid: TinyLIDModel, _ host: GraphHost, _ samples: [Float], exact: Bool, label: String) -> Double {
        let cpu = lid.predict(samples, exact: exact)
        let gpu = lid.predict(samples, exact: exact, host: host, accept: { _ in true })
        XCTAssertEqual(gpu.classifiedBy, "gpu", label)
        var largest = 0.0
        for language in lid.languages {
            largest = max(largest, abs((gpu.scores[language] ?? -1.0) - (cpu[language] ?? 1.0)))
        }
        XCTAssertLessThanOrEqual(largest, TinyLIDGPUGraphTests.tolerance, "\(label): a probability \(largest) off")
        let ranked = cpu.sorted { $0.value > $1.value }
        if ranked.count >= 2, ranked[0].value - ranked[1].value > 2.0 * TinyLIDGPUGraphTests.tolerance {
            let gpuTop = gpu.scores.max(by: { $0.value < $1.value })?.key
            XCTAssertEqual(gpuTop, ranked[0].key, "\(label): another top language")
        }
        let ordered = lid.languages.map { Float(gpu.scores[$0] ?? 0.0) }
        if MessageTranscriber.acceptsHostVerdict(ordered, sureBar: 0.60) {
            let seconds = Double(samples.count) / 16000.0
            let fromGPU = MessageTranscriber.decide(scores: gpu.scores, speechSeconds: seconds, routing: self.routing, sureBar: 0.60)
            let fromCPU = MessageTranscriber.decide(scores: cpu, speechSeconds: seconds, routing: self.routing, sureBar: 0.60)
            XCTAssertEqual(fromGPU, fromCPU, "\(label): another route")
        }
        return largest
    }

    func testEveryClipAndPrefixMatchesTheCPU() throws {
        let (lid, host) = try self.make()
        var worst = 0.0
        var compared = 0
        for name in TinyLIDGPUGraphTests.clipNames {
            let speech = self.speech(TestResources.clip(name))
            for seconds in [0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 30.0] where Int(seconds * 16000.0) <= speech.count {
                worst = max(worst, self.compare(lid, host, Array(speech.prefix(Int(seconds * 16000.0))), exact: false, label: "\(name) \(seconds) s"))
                compared += 1
            }
            worst = max(worst, self.compare(lid, host, speech, exact: false, label: "\(name) whole"))
            compared += 1
        }
        print("TinyLIDGPUGraph: \(compared) verdicts, the largest difference \(String(format: "%.4f", worst))")
        XCTAssertGreaterThan(compared, 40)
    }

    func testExactModeMatchesTheCPU() throws {
        let (lid, host) = try self.make()
        let worst = self.compare(lid, host, self.speech(TestResources.clip("ru.wav")), exact: true, label: "ru.wav exact")
        print("TinyLIDGPUGraph exact: the largest difference \(String(format: "%.4f", worst))")
    }

    /// The scratch (~27 MB at 30 s) is let go when the call returns, not when some autorelease pool drains: a command
    /// buffer keeps the buffers it used, and an autoreleased one would hold them through the tinyasr pass that follows
    /// on a queue whose pool never drains (the final review, Important 3).
    func testNoScratchOutlivesTheCall() throws {
        let (lid, host) = try self.make()
        let _ = lid.predict(TestResources.clip("ru-long.wav"), exact: false, host: host, accept: { _ in true })
        XCTAssertGreaterThan(host.graph.lastCallScratchBytes, 0)
        XCTAssertEqual(host.graph.liveScratchBuffers, 0)
    }

    /// The 30 s cap (1500 encoder frames, the scratch at its largest): long audio's first 30 s.
    func testThirtySecondsAndBeyondMatchTheCPU() throws {
        let (lid, host) = try self.make()
        var inputs: [(String, [Float])] = []
        if let folder = ProcessInfo.processInfo.environment["TINYLID_GPU_LONG_AUDIO"], !folder.isEmpty {
            let files = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".wav") }.sorted()
            for file in files {
                if let samples = MessageAudioDecoder.decode(url: URL(fileURLWithPath: folder).appendingPathComponent(file)) {
                    inputs.append((file, self.speech(samples)))
                }
            }
        }
        if inputs.isEmpty {
            let clip = TestResources.clip("ru-long.wav")
            var repeated: [Float] = []
            while repeated.count < 35 * 16000 {
                repeated += clip
            }
            inputs.append(("ru-long.wav to 35 s", Array(repeated.prefix(35 * 16000))))
        }
        for (label, samples) in inputs {
            self.compare(lid, host, samples, exact: false, label: label)
        }
        print("TinyLIDGPUGraph: the scratch peaked at \(host.peakScratch) bytes")
        XCTAssertGreaterThan(host.peakScratch, 0)
        XCTAssertLessThanOrEqual(host.peakScratch, 32 * 1024 * 1024)
        XCTAssertEqual(host.graph.scratchBytes, 0, "nothing kept between calls")
    }
}
