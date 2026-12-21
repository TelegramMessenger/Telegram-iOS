import Foundation
import XCTest
import ChatInputDictationEngine

/// tinyasr's host encoder (`third-party/tinyasr/patches/0001-host-encoder.patch`, `tinyasr_file_set_encoder`): a file's
/// full-context encodes go to the host's encoder, which may decline (0: tinyasr's own); a live stream never asks.
final class TinyASRHostEncoderTests: XCTestCase {
    /// A host encoder that counts its passes and calls, and answers with `answer` (nil: declines every call).
    final class FakeEncoder: TinyASRHostEncoder {
        private let lock = NSLock()
        private var _calls = 0
        private var _begins: [Int] = []
        private var _ends = 0
        var answer: ((UnsafePointer<Float>, Int, Int, UnsafeMutablePointer<Float>, Int) -> Int)?

        var calls: Int {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self._calls
        }

        var begins: [Int] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self._begins
        }

        var ends: Int {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self._ends
        }

        func beginPass(maxFrames: Int) {
            self.lock.lock()
            self._begins.append(maxFrames)
            self.lock.unlock()
        }

        func encode(features: UnsafePointer<Float>, frames: Int, language: Int, output: UnsafeMutablePointer<Float>, capacity: Int) -> Int {
            self.lock.lock()
            self._calls += 1
            self.lock.unlock()
            return self.answer?(features, frames, language, output, capacity) ?? 0
        }

        func endPass() -> String {
            self.lock.lock()
            self._ends += 1
            let calls = self._calls
            self.lock.unlock()
            return "fake: \(calls) calls"
        }
    }

    private static var loaded: TinyASRModels?

    private func models() throws -> TinyASRModels {
        if let models = TinyASRHostEncoderTests.loaded {
            return models
        }
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let models = try TinyASRModels(asr: asr, vad: vad, threads: 2)
        TinyASRHostEncoderTests.loaded = models
        return models
    }

    private func words(_ file: TinyASRFile) -> [TinyASRWord] {
        var words: [TinyASRWord] = []
        while let piece = file.next() {
            words += piece
        }
        return words
    }

    private static let clips: [(name: String, language: String)] = [("ru.wav", "ru"), ("en-talk.wav", "en")]

    func testARefusingEncoderLeavesTheWords() throws {
        let models = try self.models()
        for clip in TinyASRHostEncoderTests.clips {
            let samples = TestResources.clip(clip.name)
            let plain = self.words(try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: [clip.language], beam: 4)))
            let fake = FakeEncoder()
            let file = try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: [clip.language], beam: 4, encoder: fake))
            XCTAssertEqual(self.words(file), plain, clip.name)
            XCTAssertGreaterThan(fake.calls, 0, clip.name)
        }
    }

    func testAnEncoderReturningTinyASRsOwnOutputLeavesTheWords() throws {
        let models = try self.models()
        for clip in TinyASRHostEncoderTests.clips {
            let samples = TestResources.clip(clip.name)
            let plain = self.words(try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: [clip.language], beam: 4)))
            let fake = FakeEncoder()
            fake.answer = { features, frames, language, output, capacity in
                let own = models.encodeOwn(features: Array(UnsafeBufferPointer(start: features, count: frames * 80)), frames: frames, language: language)
                guard !own.isEmpty, own.count <= capacity else {
                    return 0
                }
                output.update(from: own, count: own.count)
                return own.count / 512
            }
            let file = try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: [clip.language], beam: 4, encoder: fake))
            XCTAssertEqual(self.words(file), plain, clip.name)
            XCTAssertGreaterThan(fake.calls, 0, clip.name)
        }
    }

    func testEndPassRunsOnceAtTheEnd() throws {
        let samples = TestResources.clip("ru.wav")
        let fake = FakeEncoder()
        var file: TinyASRFile? = try XCTUnwrap(TinyASRFile(models: try self.models(), samples: samples, languages: ["ru"], beam: 4, encoder: fake))
        XCTAssertEqual(fake.begins, [min(samples.count / 160 + 2, 3202)])
        XCTAssertEqual(fake.begins, [TinyASRFile.maxEncoderFrames(sampleCount: samples.count)])
        XCTAssertEqual(fake.ends, 0)
        while file?.next() != nil {
        }
        XCTAssertEqual(fake.ends, 1)
        XCTAssertEqual(file?.encoderLog, "fake: \(fake.calls) calls")
        file = nil
        XCTAssertEqual(fake.ends, 1)
        XCTAssertEqual(TinyASRFile.maxEncoderFrames(sampleCount: 16000 * 120), 3202)
    }

    func testEndPassRunsOnceWhenTheFileIsDropped() throws {
        let fake = FakeEncoder()
        var file: TinyASRFile? = try XCTUnwrap(TinyASRFile(models: try self.models(), samples: TestResources.clip("en-talk.wav"), languages: ["en"], beam: 4, encoder: fake))
        XCTAssertNotNil(file?.next())
        XCTAssertEqual(fake.ends, 0)
        file = nil
        XCTAssertEqual(fake.ends, 1)
    }

    func testAStreamNeverCallsAnEncoder() throws {
        let models = try self.models()
        let samples = TestResources.clip("ru.wav")
        let fake = FakeEncoder()
        let file = try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: ["ru"], beam: 4, encoder: fake))
        _ = self.words(file)
        let calls = fake.calls
        XCTAssertGreaterThan(calls, 0)
        let stream = try XCTUnwrap(TinyASRStream(models: models, languages: ["ru"], startLanguage: "ru", beam: 4, clock: .frozen))
        var offset = 0
        var events = ""
        while offset < samples.count {
            let end = min(offset + 5120, samples.count)
            events += stream.push(Array(samples[offset ..< end]))
            offset = end
        }
        events += stream.finish()
        XCTAssertTrue(events.contains("\"commit\""))
        XCTAssertEqual(fake.calls, calls)
    }
}
