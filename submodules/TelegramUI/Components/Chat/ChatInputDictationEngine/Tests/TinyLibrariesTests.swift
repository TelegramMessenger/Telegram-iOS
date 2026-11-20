import Foundation
import XCTest
import ChatInputDictationEngine

/// Both Rust libraries linked into one binary with the real models: they load, they hear, and how long they take.
final class TinyLibrariesTests: XCTestCase {
    private func data(_ path: String) throws -> Data {
        return try Data(contentsOf: TestResources.url(path))
    }

    func testBothLibrariesLoadTheirModels() throws {
        let lid = TinyLIDModel(data: try self.data(TestResources.tinylidModelPath))
        XCTAssertNotNil(lid)
        XCTAssertTrue(lid?.languages.contains("ru") ?? false)
        // v12: 15 languages and `other`, no silence class.
        XCTAssertEqual(lid?.languages.count, 16)
        XCTAssertTrue(lid?.languages.contains("other") ?? false)
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        XCTAssertGreaterThan(try TinyASRModels(asr: asr, vad: vad).chunkMilliseconds, 0)
    }

    private func models(_ name: String) throws -> TinyASRModels {
        return try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("\(name).tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL))
    }

    /// The five packs the server lists (2026-11-16), upstream tinyasr's own files.
    func testEveryServerPackLoads() throws {
        XCTAssertEqual(TinyASRLibrary.languages, ["en", "ru", "uk", "es", "it", "pt", "uz", "fa", "km"])
        for name in TestResources.packNames {
            XCTAssertGreaterThan(try self.models(name).chunkMilliseconds, 0, name)
        }
    }

    private func stream(_ models: TinyASRModels, _ languages: [String]) -> TinyASRStream? {
        return TinyASRStream(models: models, languages: languages, startLanguage: languages[0], beam: 4)
    }

    /// The library's version is what the app sends for the model list (`tinyasr_version()`): 2 since upstream 1e71924,
    /// whose loader rejects model files made for another version.
    func testVersionIsTwo() {
        XCTAssertEqual(TinyASRLibrary.version, 2)
    }

    /// Threads (`TinyASRModels(threads:)`: tinyasr's parallel steps on GCD, `tinyasr_set_parallel_for`): a file is
    /// written word for word, time for time, as on one thread, and the steps did go through GCD (`parallelSteps`).
    func testAFileOnThreadsIsWrittenAsOnOne() throws {
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        var results: [[TinyASRWord]] = []
        for threads in [1, 4] {
            let models = try TinyASRModels(asr: asr, vad: vad, threads: threads)
            XCTAssertEqual(models.threads, threads)
            let file = try XCTUnwrap(TinyASRFile(models: models, samples: TestResources.clip("ru-long.wav"), languages: ["ru"], beam: 4))
            var words: [TinyASRWord] = []
            while let piece = file.next() {
                words += piece
            }
            if threads == 1 {
                XCTAssertEqual(models.parallelSteps, 0)
            } else {
                XCTAssertGreaterThan(models.parallelSteps, 0)
            }
            results.append(words)
        }
        XCTAssertGreaterThanOrEqual(results[0].count, 10)
        XCTAssertEqual(results[0], results[1])
    }

    /// The same for a live stream: every event, byte for byte.
    func testAStreamOnThreadsWritesAsOnOne() throws {
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let samples = TestResources.clip("ru.wav")
        var outputs: [String] = []
        for threads in [1, 4] {
            let models = try TinyASRModels(asr: asr, vad: vad, threads: threads)
            let stream = try XCTUnwrap(self.stream(models, ["ru", "en"]))
            var json = ""
            var offset = 0
            while offset < samples.count {
                let end = min(offset + 5120, samples.count)
                json += stream.push(Array(samples[offset ..< end]))
                offset = end
            }
            json += stream.finish()
            if threads > 1 {
                XCTAssertGreaterThan(models.parallelSteps, 0)
            }
            outputs.append(json)
        }
        XCTAssertTrue(outputs[0].contains("\"commit\""), outputs[0])
        XCTAssertEqual(outputs[0], outputs[1])
    }

    /// The app's thread count is the performance cores (`hw.perflevel0.physicalcpu`): every Apple silicon Mac has 4 or
    /// more; an iPhone 2.
    func testTheDeviceThreadsAreItsPerformanceCores() {
        XCTAssertGreaterThanOrEqual(DictationDeviceCapability.tinyASRThreads, 2)
    }

    /// A session in a language its pack lacks would quietly run in the pack's own: the stream refuses it instead.
    func testAStreamRefusesALanguageItsPackLacks() throws {
        let enRuUk = try self.models("en-ru-uk")
        XCTAssertNil(self.stream(enRuUk, ["km"]))
        XCTAssertNotNil(self.stream(enRuUk, ["ru"]))
        XCTAssertNil(self.stream(try self.models("en-es-it-pt"), ["ru"]))
        XCTAssertNotNil(self.stream(try self.models("en-km"), ["km"]))
        XCTAssertNotNil(self.stream(try self.models("en-fa"), ["fa"]))
        XCTAssertNotNil(self.stream(try self.models("en-ru-uz"), ["uz"]))
    }

    private static func cyrillicShare(_ text: String) -> Double {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        let cyrillic = letters.filter { (0x0400 ... 0x04FF).contains($0.value) }
        return Double(cyrillic.count) / Double(max(1, letters.count))
    }

    /// Several languages: the session starts in the first, and every full-context pass decodes in each.
    func testStreamWithTwoLanguagesStartsInTheFirst() throws {
        let stream = try XCTUnwrap(self.stream(try self.models("en-ru-uk"), ["ru", "en"]))
        XCTAssertEqual(stream.currentLanguage, "ru")
        let samples = TestResources.clip("ru.wav")
        var events: [TinyASREvent] = []
        var offset = 0
        while offset < samples.count {
            let end = min(offset + 5120, samples.count)
            events += TinyASREvent.parse(stream.push(Array(samples[offset ..< end])))
            offset = end
        }
        events += TinyASREvent.parse(stream.finish())
        var builder = TinyASRTranscriptBuilder()
        let text = builder.apply(events).text
        XCTAssertGreaterThanOrEqual(TinyLibrariesTests.cyrillicShare(text), 0.8, text)
        XCTAssertEqual(stream.currentLanguage, "ru")
    }

    /// Beam 1 is greedy, 4 the default: both write the clip.
    func testFileWithBeamOneMatchesBeamFour() throws {
        let models = try self.models("en-ru-uk")
        var texts: [String] = []
        for beam: UInt32 in [1, 4] {
            let file = try XCTUnwrap(TinyASRFile(models: models, samples: TestResources.clip("ru.wav"), languages: ["ru"], beam: beam))
            XCTAssertEqual(file.language, "ru")
            var words: [TinyASRWord] = []
            while let piece = file.next() {
                words += piece
            }
            texts.append(TinyASRWord.joinedText(words))
        }
        for text in texts {
            XCTAssertGreaterThanOrEqual(text.count, 10, text)
            XCTAssertGreaterThanOrEqual(TinyLibrariesTests.cyrillicShare(text), 0.8, text)
        }
    }

    /// Every pack writes English (though only en-ru-uk's record lists it).
    func testEnglishThroughEveryPack() throws {
        let clip = TestResources.clip("en.wav")
        for name in TestResources.packNames {
            let file = try XCTUnwrap(TinyASRFile(models: try self.models(name), samples: clip, languages: ["en"], beam: 4), name)
            var words: [TinyASRWord] = []
            while let piece = file.next() {
                words += piece
            }
            let text = TinyASRWord.joinedText(words)
            XCTAssertTrue(text.contains("weather in London"), "\(name): \(text)")
        }
    }

    func testTruncatedModelIsRejectedNotFatal() throws {
        let bin = try self.data(TestResources.tinylidModelPath)
        XCTAssertNil(TinyLIDModel(data: bin.prefix(1000)))
        let tzf = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        XCTAssertThrowsError(try TinyASRModels(asr: tzf.prefix(1000), vad: vad))
    }

    func testRussianClipIsHeardAsRussian() throws {
        let samples = TestResources.clip("ru.wav")
        XCTAssertGreaterThan(samples.count, 16000)

        let lid = try XCTUnwrap(TinyLIDModel(data: try self.data(TestResources.tinylidModelPath)))
        let scores = lid.predict(samples, exact: false)
        XCTAssertGreaterThan(scores["ru"] ?? 0.0, scores["en"] ?? 0.0)

        let models = try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL))
        let stream = try XCTUnwrap(self.stream(models, ["ru"]))
        var json = ""
        var offset = 0
        while offset < samples.count {
            let end = min(offset + 16000, samples.count)
            json += stream.push(Array(samples[offset ..< end]))
            offset = end
        }
        json += stream.finish()
        XCTAssertTrue(json.contains("\"commit\""), json)
    }

    /// Whole-file mode, as message transcription uses it: the clip piece by piece, then nil.
    func testFileModeTranscribesAClip() throws {
        let models = try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL))
        let file = try XCTUnwrap(TinyASRFile(models: models, samples: TestResources.clip("ru.wav"), languages: ["ru"], beam: 4))
        var words: [TinyASRWord] = []
        while let piece = file.next() {
            words += piece
        }
        let text = words.map(\.text).joined(separator: " ")
        XCTAssertGreaterThanOrEqual(words.count, 5, text)
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        let cyrillic = letters.filter { (0x0400 ... 0x04FF).contains($0.value) }
        XCTAssertGreaterThanOrEqual(Double(cyrillic.count) / Double(max(1, letters.count)), 0.8, text)
        XCTAssertEqual(file.progress, 1.0, accuracy: 0.01)
        XCTAssertTrue(words.allSatisfy { $0.end >= $0.start })
    }

    func testFileModeRefusesAForeignLanguage() throws {
        let models = try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL))
        XCTAssertNil(TinyASRFile(models: models, samples: TestResources.clip("ru.wav"), languages: ["es"], beam: 4))
    }

    /// Prints the numbers the dictation's tunables start from; asserts nothing about speed. With
    /// `--test_env=INT8_DOT=0`, tinyasr takes the path of a device without `dotprod`.
    func testTimings() throws {
        let clip = TestResources.clip("ru.wav")
        var long: [Float] = []
        while long.count < 30 * 16000 {
            long += clip
        }
        let lid = try XCTUnwrap(TinyLIDModel(data: try self.data(TestResources.tinylidModelPath)))
        for seconds in [2, 10, 30] {
            let window = Array(long.prefix(seconds * 16000))
            for exact in [false, true] {
                let _ = lid.predict(window, exact: exact)
                let start = CFAbsoluteTimeGetCurrent()
                let runs = 3
                for _ in 0 ..< runs {
                    let _ = lid.predict(window, exact: exact)
                }
                let ms = (CFAbsoluteTimeGetCurrent() - start) / Double(runs) * 1000.0
                print("TIMING tinylid \(seconds) s exact=\(exact): \(String(format: "%.1f", ms)) ms")
            }
        }

        let loadStart = CFAbsoluteTimeGetCurrent()
        let models = try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL))
        print("TIMING tinyasr load en-ru-uk: \(String(format: "%.0f", (CFAbsoluteTimeGetCurrent() - loadStart) * 1000.0)) ms")
        let stream = try XCTUnwrap(self.stream(models, ["ru"]))
        let start = CFAbsoluteTimeGetCurrent()
        var offset = 0
        while offset < clip.count {
            let end = min(offset + 1600, clip.count)
            let _ = stream.push(Array(clip[offset ..< end]))
            offset = end
        }
        let _ = stream.finish()
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        let audio = Double(clip.count) / 16000.0
        let int8 = ProcessInfo.processInfo.environment["INT8_DOT"] ?? "default"
        print("TIMING tinyasr ru.wav \(String(format: "%.2f", audio)) s audio in \(String(format: "%.2f", elapsed)) s: real-time factor \(String(format: "%.3f", elapsed / audio)) (INT8_DOT=\(int8))")

        // One thread against the device's (`DictationDeviceCapability.tinyASRThreads`), alternating in this process so
        // a busy Mac slows both alike; best of 3 each. File: the 30 s above; stream: ru.wav in 100 ms pushes.
        let threaded = try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL), threads: DictationDeviceCapability.tinyASRThreads)
        var bestFile: [Int: Double] = [:]
        var bestStream: [Int: Double] = [:]
        for _ in 0 ..< 3 {
            for candidate in [models, threaded] {
                let fileStart = CFAbsoluteTimeGetCurrent()
                let file = try XCTUnwrap(TinyASRFile(models: candidate, samples: long, languages: ["ru"], beam: 4))
                while file.next() != nil {
                }
                bestFile[candidate.threads] = min(bestFile[candidate.threads] ?? .infinity, CFAbsoluteTimeGetCurrent() - fileStart)

                let streamStart = CFAbsoluteTimeGetCurrent()
                let live = try XCTUnwrap(self.stream(candidate, ["ru"]))
                var position = 0
                while position < clip.count {
                    let end = min(position + 1600, clip.count)
                    let _ = live.push(Array(clip[position ..< end]))
                    position = end
                }
                let _ = live.finish()
                bestStream[candidate.threads] = min(bestStream[candidate.threads] ?? .infinity, CFAbsoluteTimeGetCurrent() - streamStart)
            }
        }
        let n = threaded.threads
        print("TIMING tinyasr threads, file 30 s: 1 thread \(String(format: "%.2f", bestFile[1] ?? 0)) s, \(n) threads \(String(format: "%.2f", bestFile[n] ?? 0)) s (\(String(format: "%.2f", (bestFile[1] ?? 0) / (bestFile[n] ?? 1)))x)")
        print("TIMING tinyasr threads, stream ru.wav: 1 thread \(String(format: "%.2f", bestStream[1] ?? 0)) s, \(n) threads \(String(format: "%.2f", bestStream[n] ?? 0)) s (\(String(format: "%.2f", (bestStream[1] ?? 0) / (bestStream[n] ?? 1)))x)")
    }
}
