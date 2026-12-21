import Foundation
import XCTest
import ChatInputDictationEngine
import ChatInputDictationGPU

/// The acceptance measurement of the GPU encoder (the plan's Task 10): word error rates of whole-file passes on the
/// CPU path and the GPU path, en-ru-uk, beam 4, against the spike's (`.superpowers/tinyasr-hw/REPORT.md`, with 25 s
/// pieces and 6 s of overlap): each within 0.1 points. Skipped without its data, which no build has:
/// - `TINYASR_WER_DATA`: the spike's audio folder, with `long/` (FLEURS 2-minute files, `{en,ru}NN.f32` + `.ref.txt`)
///   and `tedfull/` (8 whole TED talks, `enNN.f32` + `.ref.txt`); raw 16 kHz float32.
/// - `TINYASR_WER_FLEURS`: the FLEURS clips, `references.tsv` (language, WAV, id, text, normalized text, seconds) and
///   the WAVs under `stage/`.
///
/// `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationGPU:ChatInputDictationGPUTests
///  --test_filter=FileWERMeasurementTests --test_env=TINYASR_WER_DATA=<…>/audio --test_env=TINYASR_WER_FLEURS=<…>/data
///  --test_output=all --test_timeout=3000 --nocache_test_results`
final class FileWERMeasurementTests: XCTestCase {
    struct Score {
        var cpuEdits = 0
        var gpuEdits = 0
        var words = 0
        var between = 0
        var items = 0

        var cpu: Double {
            return Double(self.cpuEdits) / Double(max(self.words, 1)) * 100
        }

        var gpu: Double {
            return Double(self.gpuEdits) / Double(max(self.words, 1)) * 100
        }
    }

    /// The spike's `wer()`: lowercase, letters and digits kept, split on everything else; word edits and the
    /// reference's words.
    static func wer(_ reference: String, _ hypothesis: String) -> (edits: Int, words: Int) {
        func normalize(_ s: String) -> [String] {
            let cleaned = s.lowercased().unicodeScalars.map { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) ? Character($0) : " " }
            return String(cleaned).split(separator: " ").map(String.init)
        }
        let r = normalize(reference), h = normalize(hypothesis)
        return (GPUTestSupport.edits(r, h), r.count)
    }

    static func readF32(_ url: URL) -> [Float]? {
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    /// A WAV's `data` chunk as float32 (the FLEURS clips are).
    static func readFloatWAV(_ url: URL) -> [Float]? {
        guard let b = try? Data(contentsOf: url), b.count > 12 else {
            return nil
        }
        var i = 12
        while i + 8 <= b.count {
            let id = String(decoding: b[i ..< i + 4], as: UTF8.self)
            let n = Int(b[i + 4]) | Int(b[i + 5]) << 8 | Int(b[i + 6]) << 16 | Int(b[i + 7]) << 24
            if id == "data" {
                return b[i + 8 ..< min(i + 8 + n, b.count)].withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            }
            i += 8 + n + (n & 1)
        }
        return nil
    }

    /// Each item on the CPU path and the GPU path (no call to the CPU allowed on the latter).
    private func score(_ items: [(name: String, audio: [Float], reference: String)], language: String, encoder: TinyASRGPUEncoder) throws -> Score {
        let models = try GPUTestSupport.models("en-ru-uk")
        var score = Score()
        for item in items {
            let cpu = try GPUTestSupport.words(models, item.audio, language).joined(separator: " ")
            let before = encoder.counters
            let gpu = try GPUTestSupport.words(models, item.audio, language, encoder: encoder).joined(separator: " ")
            XCTAssertEqual(encoder.counters.fallbacks, before.fallbacks, "\(item.name): a call went to the CPU")
            let (a, n) = FileWERMeasurementTests.wer(item.reference, cpu)
            let (b, _) = FileWERMeasurementTests.wer(item.reference, gpu)
            let (d, _) = FileWERMeasurementTests.wer(cpu, gpu)
            score.cpuEdits += a
            score.gpuEdits += b
            score.words += n
            score.between += d
            score.items += 1
        }
        return score
    }

    private func check(_ label: String, _ score: Score, cpu: Double, gpu: Double) {
        print(String(format: "[wer] %@: %d items, %d words; WER CPU %.2f%%, GPU %.2f%% (the spike: %.2f / %.2f); %d edits between them", label, score.items, score.words, score.cpu, score.gpu, cpu, gpu, score.between))
        XCTAssertGreaterThan(score.items, 0, label)
        XCTAssertEqual(score.cpu, cpu, accuracy: 0.1, "\(label): CPU")
        XCTAssertEqual(score.gpu, gpu, accuracy: 0.1, "\(label): GPU")
    }

    /// The FLEURS 2-minute files and the 8 TED talks.
    func testLongFilesAndTalks() throws {
        guard let folder = ProcessInfo.processInfo.environment["TINYASR_WER_DATA"].map({ URL(fileURLWithPath: $0) }) else {
            throw XCTSkip("set TINYASR_WER_DATA to measure")
        }
        let encoder = try GPUTestSupport.encoder("en-ru-uk")
        func items(_ dir: String, _ language: String) -> [(name: String, audio: [Float], reference: String)] {
            var found: [(name: String, audio: [Float], reference: String)] = []
            for k in 0 ..< 100 {
                let base = folder.appendingPathComponent(dir).appendingPathComponent(String(format: "%@%02d", language, k))
                guard let audio = FileWERMeasurementTests.readF32(base.appendingPathExtension("f32")), !audio.isEmpty, let reference = try? String(contentsOf: base.appendingPathExtension("ref.txt"), encoding: .utf8) else {
                    break
                }
                found.append((base.lastPathComponent, audio, reference))
            }
            return found
        }
        self.check("2-minute en", try self.score(items("long", "en"), language: "en", encoder: encoder), cpu: 13.92, gpu: 13.74)
        self.check("2-minute ru", try self.score(items("long", "ru"), language: "ru", encoder: encoder), cpu: 7.67, gpu: 7.61)
        self.check("TED talks", try self.score(items("tedfull", "en"), language: "en", encoder: encoder), cpu: 5.89, gpu: 5.88)
    }

    /// 100 FLEURS clips each in English and Russian, against their normalized references.
    func testFleursClips() throws {
        guard let folder = ProcessInfo.processInfo.environment["TINYASR_WER_FLEURS"].map({ URL(fileURLWithPath: $0) }) else {
            throw XCTSkip("set TINYASR_WER_FLEURS to measure")
        }
        let encoder = try GPUTestSupport.encoder("en-ru-uk")
        let rows = try String(contentsOf: folder.appendingPathComponent("references.tsv"), encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        for (language, cpu, gpu) in [("en", 7.87, 7.78), ("ru", 7.88, 7.93)] {
            var items: [(name: String, audio: [Float], reference: String)] = []
            for row in rows where row.count >= 5 && row[0] == language {
                guard let audio = FileWERMeasurementTests.readFloatWAV(folder.appendingPathComponent("stage").appendingPathComponent(row[1])), !audio.isEmpty else {
                    continue
                }
                items.append((row[1], audio, row[4]))
            }
            self.check("FLEURS clips \(language)", try self.score(items, language: language, encoder: encoder), cpu: cpu, gpu: gpu)
        }
    }
}
