import Foundation
import XCTest
import ChatInputDictationEngine

/// The device benchmark of tinyasr's parallelism (`TinyASRBenchmark`, the app's `-tinyasr-benchmark`), unpaced and short
/// here: it reads the clip the app is given, runs every setup, and says so.
final class TinyASRBenchmarkTests: XCTestCase {
    func testItReadsAClipAsTheTestsDo() throws {
        let url = TestResources.url("submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/Tests/Clips/ru.wav")
        let data = try Data(contentsOf: url)
        XCTAssertEqual(TinyASRBenchmark.samples(wav: data), TestResources.clip("ru.wav"))
        XCTAssertNil(TinyASRBenchmark.samples(wav: Data("not a wav".utf8)))
    }

    func testTheSetupsAreOneThreadCappedAndUncapped() {
        XCTAssertEqual(TinyASRBenchmark.setups(threads: 2).map(\.description), ["1 thread", "2 threads capped", "2 threads uncapped"])
        XCTAssertEqual(TinyASRBenchmark.setups(threads: 1).map(\.description), ["1 thread"])
    }

    func testARunReportsEverySetup() throws {
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        var lines: [String] = []
        TinyASRBenchmark.run(asr: asr, vad: vad, samples: TestResources.clip("ru.wav"), language: "ru", threads: 2, beam: 4, rounds: 1, streamSeconds: 3.0, paced: false, log: { lines.append($0) })
        XCTAssertEqual(lines.filter { $0.hasPrefix("TinyASRBenchmark round 1,") }.count, 3, "\(lines)")
        XCTAssertEqual(lines.filter { $0.hasPrefix("TinyASRBenchmark summary,") }.count, 3, "\(lines)")
        XCTAssertTrue(lines.contains(where: { $0.contains("2 threads capped: file") && $0.contains("push p50") }), "\(lines)")
    }

    /// With a host encoder (the app's GPU encoder, from the store's maker) one more arm: the file pass on it, the
    /// threads capped; its stream would be the capped one's (a live session never uses the encoder), so it has none.
    func testAHostEncoderAddsAnArm() throws {
        XCTAssertEqual(TinyASRBenchmark.setups(threads: 2, hostEncoder: true).map(\.description), ["1 thread", "2 threads capped", "2 threads uncapped", "2 threads capped + host encoder"])
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let encoder = CountingEncoder(url: TestResources.modelURL("en-ru-uk.tzf"))
        var lines: [String] = []
        TinyASRBenchmark.run(asr: asr, vad: vad, samples: TestResources.clip("ru.wav"), language: "ru", threads: 2, beam: 4, rounds: 1, streamSeconds: 3.0, paced: false, hostEncoder: encoder, log: { lines.append($0) })
        XCTAssertEqual(lines.filter { $0.hasPrefix("TinyASRBenchmark round 1,") }.count, 4, "\(lines)")
        XCTAssertTrue(lines.contains(where: { $0.contains("+ host encoder: file") && !$0.contains("push p50") && $0.contains("counting encoder:") }), "\(lines)")
        XCTAssertEqual(encoder.passes, 1)
        XCTAssertGreaterThan(encoder.calls, 0)
    }
}
