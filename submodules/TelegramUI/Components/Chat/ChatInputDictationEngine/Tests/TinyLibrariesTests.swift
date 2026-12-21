import Foundation
import XCTest
import ChatInputDictationEngine

/// Both Rust libraries linked into one binary with the real models: they load, they hear, and how long they take.
final class TinyLibrariesTests: XCTestCase {
    private func data(_ path: String) throws -> Data {
        return try Data(contentsOf: TestResources.url(path))
    }

    func testBothLibrariesLoadTheirModels() throws {
        let lid = TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL))
        XCTAssertNotNil(lid)
        XCTAssertTrue(lid?.languages.contains("ru") ?? false)
        // dc720ee: 59 languages and `other` (the guide of 2026-11-24 says 58), no silence class (v12 had 15).
        XCTAssertEqual(lid?.languages.count, 60)
        XCTAssertTrue(lid?.languages.contains("other") ?? false)
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        XCTAssertGreaterThan(try TinyASRModels(asr: asr, vad: vad).chunkMilliseconds, 0)
    }

    private func models(_ name: String) throws -> TinyASRModels {
        return try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("\(name).tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL))
    }

    /// tinyasr 3: each pack names its languages; the Uzbek one has no plain "uz", only its scripts.
    func testEveryPackNamesItsLanguages() throws {
        XCTAssertEqual(try self.models("en-ru-uk").languages, ["en", "ru", "uk"])
        XCTAssertEqual(try self.models("en-es-it-pt").languages, ["en", "es", "it", "pt"])
        XCTAssertEqual(try self.models("uz").languages, ["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"])
        XCTAssertEqual(try self.models("en-fa").languages, ["en", "fa"])
        XCTAssertEqual(try self.models("en-km").languages, ["en", "km"])
        // tinyasr 6's new packs (the guide of 2026-11-24): not every one has English.
        // Arabic and its dialects: a code each, sharing the acoustic model (the guide's §3.1 variants).
        XCTAssertEqual(try self.models("ar").languages, ["ar", "ar-EG", "ar-Levantine", "ar-Gulf", "ar-IQ", "ar-MA", "ar-DZ", "ar-TN", "ar-LY", "ar-SD", "ar-YE", "ar-MR"])
        XCTAssertEqual(try self.models("id-ms").languages, ["id", "ms"])
        XCTAssertEqual(try self.models("fr-de").languages, ["fr", "de"])
        // tinyasr 9's (2026-12-09): Zipformer packs and Zapformer ones (`arch` 1), none with English.
        XCTAssertEqual(try self.models("hi-mr-ur").languages, ["hi", "hi-Deva", "mr", "mr-Deva", "ur"])
        XCTAssertEqual(try self.models("pl-cs-sk").languages, ["pl", "cs", "sk"])
        XCTAssertEqual(try self.models("tr-az").languages, ["tr", "az"])
        XCTAssertEqual(try self.models("zh").languages, ["zh-Hans", "zh-Hant"])
        XCTAssertEqual(try self.models("bg-sr-hr-bs-sl-mk").languages, ["bg", "sr", "sr_latn", "hr", "bs", "sl", "mk"])
        XCTAssertEqual(try self.models("he").languages, ["he"])
        XCTAssertEqual(try self.models("ja").languages, ["ja", "ja-Hira", "ja-Kana"])
        XCTAssertEqual(try self.models("kk-ky").languages, ["kk", "ky"])
        XCTAssertEqual(try self.models("ko").languages, ["ko"])
        XCTAssertEqual(try self.models("nl-sv-no-da-is-af").languages, ["nl", "sv", "no-Bokmål", "no-Nynorsk", "da", "is", "af"])
        XCTAssertEqual(try self.models("vi").languages, ["vi"])
    }

    /// The dictation's "uz" runs in the script asked for (the person's keyboard), Latin otherwise, a stream and a file
    /// alike, and reads back as "uz".
    func testUzbekRunsInTheScriptAsked() throws {
        let uzbek = try self.models("uz")
        let latin = try XCTUnwrap(TinyASRStream(models: uzbek, languages: ["uz"], startLanguage: "uz", beam: 4))
        XCTAssertEqual(latin.currentLanguage, "uz")
        XCTAssertEqual(latin.currentCode, "uz-Latn")
        let cyrillic = try XCTUnwrap(TinyASRStream(models: uzbek, languages: ["uz"], startLanguage: "uz", beam: 4, preferredCodes: ["uz": "uz-Cyrl"]))
        XCTAssertEqual(cyrillic.currentLanguage, "uz")
        XCTAssertEqual(cyrillic.currentCode, "uz-Cyrl")
        // A file too, and the script reaches tinyasr (the review of the update, M1): the same speech written in
        // Cyrillic when asked, in Latin otherwise (Russian speech here, the clips have no Uzbek).
        var texts: [String: String] = [:]
        for preferred in ["uz-Cyrl", "uz-Latn"] {
            let file = try XCTUnwrap(TinyASRFile(models: uzbek, samples: TestResources.clip("ru.wav"), languages: ["uz"], beam: 1, preferredCodes: ["uz": preferred]))
            XCTAssertEqual(file.language, "uz")
            var words: [TinyASRWord] = []
            while let piece = file.next() {
                words += piece
            }
            texts[preferred] = TinyASRWord.joinedText(words)
        }
        let cyrillicFileShare = TinyLibrariesTests.cyrillicShare(texts["uz-Cyrl"] ?? "")
        let latinFileShare = TinyLibrariesTests.cyrillicShare(texts["uz-Latn"] ?? "")
        XCTAssertGreaterThan(cyrillicFileShare, latinFileShare + 0.5, "\(texts)")
    }

    /// The packs the server lists (version 9, 2026-12-09), upstream tinyasr's own files.
    func testEveryServerPackLoads() throws {
        for name in TestResources.packNames + TinyLibrariesTests.packsWithoutEnglish {
            XCTAssertGreaterThan(try self.models(name).chunkMilliseconds, 0, name)
        }
    }

    private func stream(_ models: TinyASRModels, _ languages: [String]) -> TinyASRStream? {
        return TinyASRStream(models: models, languages: languages, startLanguage: languages[0], beam: 4)
    }

    /// The packs of tinyasr 6 and 9 the engine's own tests don't route: none writes English.
    static let packsWithoutEnglish = ["ar", "id-ms", "fr-de", "hi-mr-ur", "pl-cs-sk", "tr-az", "zh", "bg-sr-hr-bs-sl-mk", "he", "ja", "kk-ky", "ko", "nl-sv-no-da-is-af", "vi"]

    /// The library's version is what the app sends for the model list (`tinyasr_version()`): 9 since upstream 529f4b1
    /// (Zapformer packs, `arch` 1; TZF7's VAD thresholds; it still reads TZF1-6), 6 from 5ac356b (TZF6, each
    /// language's writing rules), 3 from 5807974, 2 from 1e71924.
    func testVersionIsNine() {
        XCTAssertEqual(TinyASRLibrary.version, 9)
    }

    /// The thread counts the app runs with: 2 (an iPhone's performance cores) and 6 (this Mac's), and 4. Also the old,
    /// uncapped width, which the device benchmark compares.
    private static let threadedSetups: [(threads: Int, parallelism: TinyASRParallelism)] = [(2, .capped), (4, .capped), (6, .capped), (2, .uncapped)]

    /// Threads (`TinyASRModels(threads:)`: tinyasr's parallel steps on GCD, `tinyasr_set_parallel_for`): a file is
    /// written word for word, time for time, as on one thread, and the steps did go through GCD (`parallelSteps`).
    func testAFileOnThreadsIsWrittenAsOnOne() throws {
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let samples = TestResources.clip("ru-long.wav")
        let write: (TinyASRModels) throws -> [TinyASRWord] = { models in
            let file = try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: ["ru"], beam: 4))
            var words: [TinyASRWord] = []
            while let piece = file.next() {
                words += piece
            }
            return words
        }
        let single = try TinyASRModels(asr: asr, vad: vad, threads: 1)
        let reference = try write(single)
        XCTAssertEqual(single.parallelSteps, 0)
        XCTAssertGreaterThanOrEqual(reference.count, 10)
        for setup in TinyLibrariesTests.threadedSetups {
            let models = try TinyASRModels(asr: asr, vad: vad, threads: setup.threads, parallelism: setup.parallelism, countsTasks: true)
            XCTAssertEqual(models.threads, setup.threads)
            XCTAssertEqual(try write(models), reference, "\(setup)")
            XCTAssertGreaterThan(models.parallelSteps, 0, "\(setup)")
        }
    }

    /// A file in one language decodes a piece on a second thread while it scans the next (patch 0002): its words and
    /// times are those of one piece at a time (`TINYASR_FILE_SERIAL=1`), on the two talks, whose pieces end sentences,
    /// run full and close the audio (each has two pieces cut at 25 s, with patch 0003's overlap and seams).
    func testAPipelinedFileWritesAsASerialOne() throws {
        let models = try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL), threads: 2)
        for (clip, language) in [("en-talk.wav", "en"), ("ru-talk.wav", "ru")] {
            let samples = TestResources.clip(clip)
            let write: () throws -> [TinyASRWord] = {
                let file = try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: [language], beam: 4))
                var words: [TinyASRWord] = []
                while let piece = file.next() {
                    words += piece
                }
                return words
            }
            setenv("TINYASR_FILE_SERIAL", "1", 1)
            let serial = try write()
            unsetenv("TINYASR_FILE_SERIAL")
            let pipelined = try write()
            XCTAssertGreaterThanOrEqual(serial.count, 50, clip)
            XCTAssertEqual(pipelined, serial, clip)
        }
    }

    /// A message's speech flags made before its pack and language are known (`TinyASRSpeech`, patch 0005: beside
    /// tinylid), on one thread or two: a file from them writes the words and times of one from the samples, and the
    /// flags go to one file only.
    func testAFileFromItsSpeechWritesAsOneFromTheSamples() throws {
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let models = try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf")), vad: vad, threads: 2)
        let words: (TinyASRFile) -> [TinyASRWord] = { file in
            var words: [TinyASRWord] = []
            while let piece = file.next() {
                words += piece
            }
            return words
        }
        for (clip, language) in [("en-talk.wav", "en"), ("ru-talk.wav", "ru")] {
            let samples = TestResources.clip(clip)
            let reference = words(try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: [language], beam: 4)))
            XCTAssertGreaterThanOrEqual(reference.count, 50, clip)
            for threads in [1, 2] {
                let speech = try XCTUnwrap(TinyASRSpeech(vad: vad, samples: samples, threads: threads))
                XCTAssertEqual(speech.sampleCount, samples.count)
                let file = try XCTUnwrap(TinyASRFile(models: models, speech: speech, languages: [language], beam: 4))
                XCTAssertEqual(words(file), reference, "\(clip), \(threads) threads")
                XCTAssertNil(TinyASRFile(models: models, speech: speech, languages: [language], beam: 4), "taken once")
            }
        }
        XCTAssertNil(TinyASRSpeech(vad: Data("not a model".utf8), samples: TestResources.clip("ru.wav")))
    }

    /// The same for a live stream, every event byte for byte, on a frozen clock: a stream times its next re-decode of the
    /// open sentence by how long the last one took on the wall clock, so on the real clock its events depend on how fast
    /// the machine was (a stalled run writes other partials), threads or not (the review of the threads change, M2).
    func testAStreamOnThreadsWritesAsOnOne() throws {
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let samples = TestResources.clip("ru.wav")
        let write: (TinyASRModels) throws -> String = { models in
            let stream = try XCTUnwrap(TinyASRStream(models: models, languages: ["ru", "en"], startLanguage: "ru", beam: 4, clock: .frozen))
            var json = ""
            var offset = 0
            while offset < samples.count {
                let end = min(offset + 5120, samples.count)
                json += stream.push(Array(samples[offset ..< end]))
                offset = end
            }
            return json + stream.finish()
        }
        let reference = try write(try TinyASRModels(asr: asr, vad: vad, threads: 1))
        XCTAssertTrue(reference.contains("\"commit\""), reference)
        for setup in TinyLibrariesTests.threadedSetups {
            let models = try TinyASRModels(asr: asr, vad: vad, threads: setup.threads, parallelism: setup.parallelism, countsTasks: true)
            XCTAssertEqual(try write(models), reference, "\(setup)")
            XCTAssertGreaterThan(models.parallelSteps, 0, "\(setup)")
        }
    }

    /// The review of the threads change, I1 (the user, 2026-11-21: "Accept recommendations"): at most `threads` of a
    /// step's tasks run at once. tinyasr splits a step into about four tasks a thread (`par.rs`'s `block_rows`); handed
    /// straight to `concurrentPerform` they ran on as many cores as were free (a phone's efficiency cores too), which the
    /// count of performance cores was meant to rule out. Both a file and a stream, at the phone's 2 and at 3.
    func testAtMostThreadsTasksRunAtOnce() throws {
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        for threads in [2, 3] {
            let models = try TinyASRModels(asr: asr, vad: vad, threads: threads, countsTasks: true)
            let file = try XCTUnwrap(TinyASRFile(models: models, samples: TestResources.clip("ru-long.wav"), languages: ["ru"], beam: 4))
            while file.next() != nil {
            }
            let stream = try XCTUnwrap(TinyASRStream(models: models, languages: ["ru"], startLanguage: "ru", beam: 4))
            let samples = TestResources.clip("ru.wav")
            var offset = 0
            while offset < samples.count {
                let end = min(offset + 1600, samples.count)
                let _ = stream.push(Array(samples[offset ..< end]))
                offset = end
            }
            let _ = stream.finish()
            XCTAssertGreaterThan(models.parallelSteps, 0)
            XCTAssertLessThanOrEqual(models.mostTasksAtOnce, threads, "threads \(threads)")
            XCTAssertGreaterThanOrEqual(models.mostTasksAtOnce, 1)
        }
    }

    /// The app's models count nothing (the review of fix pass 4, M-1): the counters take a lock per step and two per
    /// worker, so only tests ask for them (`countsTasks`). The branches the app and the benchmark run, uncounted, write
    /// what one thread writes (the review of its follow-up, M1: the other equality tests run the counted ones), and the
    /// clip does reach the parallel-for (a counted control), so the zeros aren't vacuous.
    func testOnlyTestsCountTheSteps() throws {
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let samples = TestResources.clip("ru-long.wav")
        let write: (TinyASRModels) throws -> [TinyASRWord] = { models in
            let file = try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: ["ru"], beam: 4))
            var words: [TinyASRWord] = []
            while let piece = file.next() {
                words += piece
            }
            return words
        }
        let reference = try write(try TinyASRModels(asr: asr, vad: vad, threads: 1))
        let control = try TinyASRModels(asr: asr, vad: vad, threads: 2, countsTasks: true)
        XCTAssertEqual(try write(control), reference)
        XCTAssertGreaterThan(control.parallelSteps, 0)
        for parallelism in [TinyASRParallelism.capped, .uncapped] {
            let models = try TinyASRModels(asr: asr, vad: vad, threads: 2, parallelism: parallelism)
            XCTAssertEqual(try write(models), reference, "\(parallelism)")
            XCTAssertEqual(models.parallelSteps, 0)
            XCTAssertEqual(models.mostTasksAtOnce, 0)
        }
    }

    /// The app's thread count is the performance cores, `hw.perflevel0.physicalcpu` (2 on an iPhone; every Apple silicon
    /// Mac has 4 or more).
    func testTheDeviceThreadsAreItsPerformanceCores() {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        XCTAssertEqual(sysctlbyname("hw.perflevel0.physicalcpu", &value, &size, nil, 0), 0)
        XCTAssertEqual(DictationDeviceCapability.tinyASRThreads, Int(value))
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
        XCTAssertNotNil(self.stream(try self.models("uz"), ["uz"]))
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

    /// `tinylid_restrict` (the guide's §6): Ukrainian speech with only Russian and English usable counts as Russian, and
    /// what is left sums to 1 over the listed languages and `other`.
    func testRestrictingFoldsUkrainianOntoRussian() throws {
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
        let scores = lid.predict(TestResources.clip("uk.wav"), exact: false)
        XCTAssertEqual(scores.max(by: { $0.value < $1.value })?.key, "uk", "\(scores)")
        let restricted = lid.restricted(scores, to: ["ru", "en"])
        XCTAssertEqual(restricted.max(by: { $0.value < $1.value })?.key, "ru", "\(restricted)")
        XCTAssertEqual(restricted["uk"] ?? 0.0, 0.0, accuracy: 1e-6)
        let total = (restricted["ru"] ?? 0.0) + (restricted["en"] ?? 0.0) + (restricted["other"] ?? 0.0)
        XCTAssertEqual(total, 1.0, accuracy: 1e-3, "\(restricted)")
    }

    /// A code tinylid has no class for in the list (a pack's language it doesn't identify) doesn't undo the restriction:
    /// the dictation passes the languages packs write (`SpeechRouting.identifiableLanguages(keyboardLanguages:
    /// systemLanguage:)`) without asking which the model knows.
    func testRestrictingIgnoresACodeTinylidDoesntKnow() throws {
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
        let scores = lid.predict(TestResources.clip("uk.wav"), exact: false)
        let restricted = lid.restricted(scores, to: ["ru", "en", "zz"])
        XCTAssertEqual(restricted.max(by: { $0.value < $1.value })?.key, "ru", "\(restricted)")
        XCTAssertEqual(restricted["uk"] ?? 0.0, 0.0, accuracy: 1e-6)
    }

    /// No languages: the scores as they were (the library copies them).
    func testRestrictingToNoLanguagesKeepsTheScores() throws {
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
        let scores = lid.predict(TestResources.clip("uk.wav"), exact: false)
        let restricted = lid.restricted(scores, to: [])
        for (language, score) in scores {
            XCTAssertEqual(restricted[language] ?? -1.0, score, accuracy: 1e-6, language)
        }
    }

    /// Close languages (the user, 2026-11-26: a language with no keyboard counts as its close keyboard language on the
    /// same model): tinylid's own groups, through `tinylid_restrict` of all of one language's probability.
    func testUkrainianIsCloseToRussian() throws {
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
        XCTAssertEqual(lid.closeLanguage(of: "uk", among: ["en", "ru"]), "ru")
    }

    /// Spanish shares en-es-it-pt with English but isn't close to it: its probability goes to `other`.
    func testSpanishIsCloseToNoneOfEnglish() throws {
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
        XCTAssertNil(lid.closeLanguage(of: "es", among: ["en"]))
    }

    func testMalayIsCloseToIndonesian() throws {
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
        XCTAssertEqual(lid.closeLanguage(of: "ms", among: ["id"]), "id")
    }

    /// A language already listed folds onto nothing, nor does one tinylid has no class for.
    func testAListedLanguageOrAnUnknownOneIsNotFolded() throws {
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
        XCTAssertNil(lid.closeLanguage(of: "ru", among: ["ru"]))
        XCTAssertNil(lid.closeLanguage(of: "zz", among: ["ru"]))
    }

    func testTruncatedModelIsRejectedNotFatal() throws {
        let bin = try Data(contentsOf: TestResources.tinylidModelURL)
        XCTAssertNil(TinyLIDModel(data: bin.prefix(1000)))
        let tzf = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        XCTAssertThrowsError(try TinyASRModels(asr: tzf.prefix(1000), vad: vad))
    }

    func testRussianClipIsHeardAsRussian() throws {
        let samples = TestResources.clip("ru.wav")
        XCTAssertGreaterThan(samples.count, 16000)

        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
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

    /// tinyasr's stage timers (patch 0004): a file pass's report has its VAD, fbank, encoder and search, each with time,
    /// and with `TINYASR_TIMELINE` the timeline of its steps; it prints the report. Skipped unless the process was
    /// launched with `TINYASR_PROFILE`: tinyasr reads it once, at its first use, so a `setenv` here would depend on
    /// which test ran first. `--test_filter=TinyLibrariesTests/testTheProfileReportsStagesWhenAsked
    /// --test_env=TINYASR_PROFILE=1 --test_env=TINYASR_TIMELINE=1 --test_output=all`.
    func testTheProfileReportsStagesWhenAsked() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TINYASR_PROFILE"] != nil else {
            throw XCTSkip("launch with TINYASR_PROFILE (and TINYASR_TIMELINE) to profile")
        }
        let models = try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL), threads: 2)
        TinyASRProfile.reset()
        let file = try XCTUnwrap(TinyASRFile(models: models, samples: TestResources.clip("ru-talk.wav"), languages: ["ru"], beam: 4))
        var words = 0
        while let piece = file.next() {
            words += piece.count
        }
        let report = TinyASRProfile.report()
        print(report)
        XCTAssertGreaterThanOrEqual(words, 50)
        let milliseconds: (String) -> Double? = { stage in
            for line in report.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix(stage) {
                    let rest = trimmed.dropFirst(stage.count).trimmingCharacters(in: .whitespaces)
                    return rest.split(separator: " ").first.flatMap { Double($0) }
                }
            }
            return nil
        }
        for stage in ["file: vad (whole file)", "file: next() total", "fbank", "encoder stacks", "beam/greedy search", "tdt: decoder advance"] {
            XCTAssertGreaterThan(milliseconds(stage) ?? 0, 0, "\(stage) in\n\(report)")
        }
        if environment["TINYASR_TIMELINE"] != nil {
            for step in ["timeline", "vad done", "scan from", "decode", "closing check", "words out"] {
                XCTAssertTrue(report.contains(step), "\(step) in\n\(report)")
            }
        }
    }

    /// Prints the numbers the dictation's tunables start from; asserts nothing about speed. With
    /// `--test_env=TINYASR_KERNEL=neon`, tinyasr takes the path of a device without `dotprod` (`INT8_DOT=0` is floats
    /// since `054bd19`).
    func testTimings() throws {
        let clip = TestResources.clip("ru.wav")
        var long: [Float] = []
        while long.count < 30 * 16000 {
            long += clip
        }
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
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

    // MARK: - A host classifier (tinylid_predict_with, the GPU's seam)

    /// What a host saw, and what it answers: probabilities (model order) or a refusal.
    private final class RecordingHost: TinyLIDHostClassifier {
        var calls: [(frames: Int, melBins: Int, valid: Int, count: Int)] = []
        var answer: [Float]?
        var refusal: String = "refused in the test"

        func classify(mel: UnsafePointer<Float>, frames: Int, melBins: Int, valid: Int, probabilities: UnsafeMutablePointer<Float>, count: Int) -> Bool {
            self.calls.append((frames, melBins, valid, count))
            guard let answer = self.answer, answer.count == count else {
                return false
            }
            for i in 0 ..< count {
                probabilities[i] = answer[i]
            }
            return true
        }
    }

    private func lid() throws -> TinyLIDModel {
        return try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
    }

    /// The host gets tinylid's own window: frames = ceil(n / 320) * 2, valid = floor(n / 320), 80 mel bins, 60 classes.
    func testAHostSeesTinylidsOwnMelAndWindow() throws {
        let lid = try self.lid()
        let clip = TestResources.clip("ru.wav")
        let host = RecordingHost()
        let _ = lid.predict(Array(clip.prefix(16000)), exact: false, host: host, accept: { _ in true })
        let _ = lid.predict(Array(clip.prefix(16100)), exact: false, host: host, accept: { _ in true })
        XCTAssertEqual(host.calls.count, 2)
        XCTAssertEqual(host.calls.first?.frames, 100)
        XCTAssertEqual(host.calls.first?.valid, 50)
        XCTAssertEqual(host.calls.first?.melBins, 80)
        XCTAssertEqual(host.calls.first?.count, 60)
        XCTAssertEqual(host.calls.last?.frames, 102)
        XCTAssertEqual(host.calls.last?.valid, 50)
    }

    private func answer(_ lid: TinyLIDModel, top: String, share: Float) throws -> [Float] {
        let index = try XCTUnwrap(lid.languages.firstIndex(of: top))
        var answer = [Float](repeating: (1.0 - share) / Float(lid.languages.count - 1), count: lid.languages.count)
        answer[index] = share
        return answer
    }

    func testAHostsAcceptedAnswerIsTheVerdict() throws {
        let lid = try self.lid()
        let host = RecordingHost()
        host.answer = try self.answer(lid, top: "ru", share: 0.9)
        let prediction = lid.predict(TestResources.clip("en.wav"), exact: false, host: host, accept: { _ in true })
        XCTAssertEqual(prediction.scores["ru"] ?? 0.0, 0.9, accuracy: 1e-6)
        XCTAssertEqual(prediction.classifiedBy, "gpu")
    }

    func testARefusedOrRefusingHostLeavesTheCPUsVerdict() throws {
        let lid = try self.lid()
        let samples = TestResources.clip("ru.wav")
        let cpu = lid.predict(samples, exact: false)

        let refused = RecordingHost()
        refused.answer = try self.answer(lid, top: "ru", share: 0.9)
        let notAccepted = lid.predict(samples, exact: false, host: refused, accept: { _ in false })
        XCTAssertEqual(refused.calls.count, 1)
        XCTAssertEqual(notAccepted.scores, cpu)
        XCTAssertTrue(notAccepted.classifiedBy.hasPrefix("cpu (not clear-cut"), notAccepted.classifiedBy)

        let refusing = RecordingHost()
        let refusal = lid.predict(samples, exact: false, host: refusing, accept: { _ in true })
        XCTAssertEqual(refusal.scores, cpu)
        XCTAssertEqual(refusal.classifiedBy, "cpu (refused in the test)")

        let none = lid.predict(samples, exact: false, host: nil, accept: { _ in true })
        XCTAssertEqual(none.scores, cpu)
        XCTAssertEqual(none.classifiedBy, "cpu")
    }
}
