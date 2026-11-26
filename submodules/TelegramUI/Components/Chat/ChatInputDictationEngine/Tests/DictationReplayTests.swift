import Foundation
import XCTest
import ChatInputDictationEngine

/// Whole dictations on the real models, as the integration guide runs them (§7.1): recognition starts at once on the
/// starting route, tinylid's verdicts confirm or switch it, the stop may run one full-context pass. The clips are fed
/// in 100 ms chunks, paced on the verdicts the way live audio would be.
final class DictationReplayTests: XCTestCase {
    private struct Outcome {
        var routes: [SpeechRoute] = []
        var confirmed: [String] = []
        var text: String?
        var transcript: DictationTranscript?
        var failure: DictationFailure?
        var logs: [String] = []
        /// The coordinator's route when it finished.
        var route: SpeechRoute?
    }

    /// tinylid's classes, read from the model the tests run.
    private static let tinylidClasses: Set<String> = {
        guard let data = try? Data(contentsOf: TestResources.tinylidModelURL), let model = TinyLIDModel(data: data) else {
            return []
        }
        return Set(model.languages)
    }()

    /// The model's classes are known: `dc720ee`'s 59 languages and `other` (v12 had 15 and no Polish or Arabic).
    func testTheModelsClasses() {
        XCTAssertTrue(DictationReplayTests.tinylidClasses.isSuperset(of: ["en", "ru", "uk", "es", "pt", "ar", "pl", "de", "fr", "id", "ms", "other"]), "\(DictationReplayTests.tinylidClasses.sorted())")
        XCTAssertFalse(DictationReplayTests.tinylidClasses.contains("sw"))
        print("REPLAY tinylid classes: \(DictationReplayTests.tinylidClasses.sorted())")
    }

    /// `system`: what a system recognizer would take (none runs in a test: such a route fails as unavailable).
    /// `otherFallback`: what tinylid's `other` counts for (the session's keyboard or system language).
    private func dictate(_ samples: [Float], candidates: [String], system: Set<String> = [], otherFallback: String? = nil, paced: Bool = true, noAnswerTimeout: Double? = nil, downloaded: Set<TinyASRPack> = [], restrictedTo: [String]? = nil) -> Outcome {
        let queue = DispatchQueue(label: "DictationReplayTests")
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let routing = SpeechRouting(packs: TestResources.allPacks, downloaded: downloaded, candidates: candidates, systemLanguages: system, siblingRule: true)
        var configuration = DictationCoordinator.Configuration(candidates: candidates, routing: routing, otherFallback: otherFallback)
        if let noAnswerTimeout {
            configuration.noAnswerTimeout = noAnswerTimeout
        }
        let coordinator = DictationCoordinator(configuration: configuration, identifier: TinyLIDIdentifier(store: store, restrictedTo: restrictedTo), makeRecognizer: { route, callbacks, _, completion in
            guard case let .pack(pack, languages) = route else {
                completion(.failure(.unavailable))
                return {}
            }
            TinyASRRecognizer.make(languages: languages, pack: pack, store: store, beam: 4, callbacks: callbacks, completion: completion)
            return {}
        }, transcribeFile: { route, samples, completion in
            guard case let .pack(pack, languages) = route else {
                completion(nil)
                return {}
            }
            DispatchQueue.global().async {
                completion(DictationFilePass.run(pack: pack, languages: languages, samples: samples, store: store, beam: 4, isCancelled: { false }))
            }
            return {}
        }, queue: queue)
        var outcome = Outcome()
        let done = self.expectation(description: "finished")
        coordinator.routeChanged = { route in
            outcome.routes.append(route)
        }
        coordinator.languageConfirmed = { language in
            outcome.confirmed.append(language)
        }
        coordinator.finished = { transcript in
            outcome.text = transcript.text
            outcome.transcript = transcript
            done.fulfill()
        }
        coordinator.failed = { failure in
            outcome.failure = failure
            done.fulfill()
        }
        coordinator.log = { line in
            outcome.logs.append(line)
            print("DICTATION \(line)")
        }
        var offset = 0
        while offset < samples.count {
            let end = min(offset + 1600, samples.count)
            let chunk = Array(samples[offset ..< end])
            queue.sync {
                coordinator.append(chunk)
            }
            while paced && queue.sync(execute: { coordinator.isIdentifying }) {
                usleep(1000)
            }
            offset = end
        }
        queue.sync {
            coordinator.finish()
        }
        self.wait(for: [done], timeout: 120.0)
        let route = queue.sync { coordinator.route }
        var result = queue.sync { outcome }
        result.route = route
        return result
    }

    private static func share(_ text: String, _ isScript: (Unicode.Scalar) -> Bool) -> Double {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else {
            return 0.0
        }
        return Double(letters.filter(isScript).count) / Double(letters.count)
    }

    private static func isCyrillic(_ scalar: Unicode.Scalar) -> Bool {
        return (0x0400 ... 0x04FF).contains(scalar.value)
    }

    private static func isLatin(_ scalar: Unicode.Scalar) -> Bool {
        return (0x0041 ... 0x024F).contains(scalar.value)
    }

    private static func silence(_ seconds: Double) -> [Float] {
        return [Float](repeating: 0.0, count: Int(seconds * 16000.0))
    }

    private static func firstIndex(_ logs: [String], _ prefix: String) -> Int? {
        return logs.firstIndex(where: { $0.hasPrefix(prefix) })
    }

    /// Russian among en/ru: the session starts in English alone (one language per tinyasr session since 2026-11-24;
    /// before, in both); tinylid's sure Russian switches it to en-ru-uk [ru], the same pack, which hears the capture
    /// again (before, Russian was only confirmed on the same route).
    func testRussianClip() {
        let outcome = self.dictate(TestResources.clip("ru.wav"), candidates: ["en", "ru"])
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.confirmed, ["ru"], "\(outcome.logs)")
        XCTAssertEqual(outcome.routes, [.pack(TestResources.pack("en-ru-uk"), languages: ["ru"])])
        let text = outcome.text ?? ""
        print("TEXT ru: \(text)")
        XCTAssertGreaterThanOrEqual(text.split(separator: " ").count, 5, text)
        XCTAssertGreaterThanOrEqual(DictationReplayTests.share(text, DictationReplayTests.isCyrillic), 0.8, text)
    }

    /// Ukrainian speech, keyboards en and ru, Auto-Detect: Ukrainian is left out of tinylid's list (close to Russian, both
    /// on en-ru-uk), so it is written in Russian (the user, 2026-11-26).
    func testUkrainianWithARussianKeyboardIsWrittenInRussian() throws {
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
        // Every pack is on the device here, as the replays run them: en-ru-uk brings Ukrainian into the list.
        let routing = SpeechRouting(packs: TestResources.allPacks, downloaded: Set(TestResources.allPacks), candidates: ["en", "ru"], systemLanguages: [], siblingRule: true)
        let listed = routing.identifiableLanguages(keyboardLanguages: ["en", "ru"], systemLanguage: nil)
        XCTAssertTrue(listed.contains("uk"), "\(listed)")
        let folds = routing.closeFolds(among: listed, keyboardLanguages: ["en", "ru"], closeLanguage: lid.closeLanguage(of:among:))
        XCTAssertEqual(folds["uk"], "ru", "\(folds)")
        let outcome = self.dictate(TestResources.clip("uk.wav"), candidates: ["en", "ru"], restrictedTo: listed.filter { folds[$0] == nil })
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.confirmed, ["ru"], "\(outcome.logs)")
        XCTAssertEqual(outcome.routes.last, .pack(TestResources.pack("en-ru-uk"), languages: ["ru"]), "\(outcome.routes)")
        print("TEXT uk as ru: \(outcome.text ?? "")")
    }

    /// Arabic, a candidate with a system route the engine still supports: Arabic's system route is taken. No system
    /// recognizer runs in a test, so the switch can't be made and the dictation goes back to the route that worked
    /// (review I5) rather than failing. tinylid `dc720ee` names Arabic (v12 heard it as `other`, which stood for the
    /// fallback and wasn't reported), so it is a real verdict and is reported. The route that worked is the starting
    /// route, English alone (one language per route since 2026-11-24).
    func testArabicAmongEnRuArIsArabic() {
        let outcome = self.dictate(TestResources.clip("ar.wav"), candidates: ["en", "ru", "ar"], system: ["ar"], otherFallback: "ar")
        XCTAssertEqual(outcome.routes.first, .system("ar"), outcome.logs.joined(separator: "\n"))
        XCTAssertEqual(outcome.routes.last, .pack(TestResources.pack("en-ru-uk"), languages: ["en"]))
        XCTAssertNil(outcome.failure)
        XCTAssertTrue(outcome.confirmed.contains("ar"), "\(outcome.confirmed)")
    }

    func testEnglishClip() {
        // Russian leads: the session starts in Russian alone (one language per session since 2026-11-24), and English
        // must win.
        let outcome = self.dictate(TestResources.clip("en.wav"), candidates: ["ru", "en"])
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.confirmed, ["en"], "\(outcome.logs)")
        let text = outcome.text ?? ""
        print("TEXT en: \(text)")
        XCTAssertGreaterThanOrEqual(text.split(separator: " ").count, 5, text)
        XCTAssertGreaterThanOrEqual(DictationReplayTests.share(text, DictationReplayTests.isLatin), 0.8, text)
    }

    /// A long recording handed over at once and stopped at once (a locked recording turned into dictation, then Stop):
    /// tinyasr takes longer than the no-answer timeout to get through it, and every word must still be written.
    func testLongHandOverStoppedAtOnceKeepsEverything() {
        var audio: [Float] = []
        for _ in 0 ..< 7 {
            audio += TestResources.clip("ru-long.wav")
        }
        // A short no-answer timeout, so the test tells regardless of how fast the host gets through the audio.
        let outcome = self.dictate(audio, candidates: ["ru"], paced: false, noAnswerTimeout: 0.1)
        XCTAssertNil(outcome.failure)
        let text = outcome.text ?? ""
        let repeats = text.components(separatedBy: "Москв").count - 1
        XCTAssertGreaterThanOrEqual(repeats, 6, text)
        // The words' times run on through every commit of the long stream, from its first sample.
        let clip = TestResources.clip("ru-long.wav")
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let reference = DictationFilePass.run(pack: TestResources.pack("en-ru-uk"), languages: ["ru"], samples: clip, store: store, beam: 4, isCancelled: { false })
        if let transcript = outcome.transcript, let reference {
            assertWordSegments(transcript, duration: Double(audio.count) / 16000.0)
            assertRepeatedClipTimes(transcript, reference: reference, clipSeconds: Double(clip.count) / 16000.0, count: 7)
            print("SEGMENTS long stream: \(transcript.segments.count) words, last \(String(describing: transcript.segments.last)) of \(Double(audio.count) / 16000.0) s")
        } else {
            XCTFail("no transcript")
        }
    }

    /// A recognizer cancelled while it works through a long handed-over recording (the wrong first pick, after a
    /// switch) stops, instead of computing the rest beside its replacement and keeping its pack loaded.
    func testCancelStopsWorkingThroughABacklog() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let callbacks = DictationRecognizerCallbacks(queue: DispatchQueue(label: "DictationReplayTests.cancel"), update: { _ in }, completed: {}, failed: {})
        let made = self.expectation(description: "made")
        var recognizer: TinyASRRecognizer?
        TinyASRRecognizer.make(languages: ["ru"], pack: TestResources.pack("en-ru-uk"), store: store, beam: 4, callbacks: callbacks, completion: { result in
            if case let .success(value) = result {
                recognizer = value as? TinyASRRecognizer
            }
            made.fulfill()
        })
        self.wait(for: [made], timeout: 10.0)
        let tinyasr = try XCTUnwrap(recognizer)
        var audio: [Float] = []
        for _ in 0 ..< 7 {
            audio += TestResources.clip("ru-long.wav")
        }
        tinyasr.append(audio)
        usleep(200000)
        tinyasr.cancel()
        XCTAssertLessThan(tinyasr.processedSampleCount, audio.count)
    }

    func testEnglishThenRussianSwitches() {
        let audio = TestResources.clip("en-short.wav") + [Float](repeating: 0.0, count: 4800) + TestResources.clip("ru-long.wav")
        let outcome = self.dictate(audio, candidates: ["en", "ru"])
        XCTAssertNil(outcome.failure)
        let text = outcome.text ?? ""
        print("TEXT en→ru: \(text) \(outcome.confirmed)")
        // English, then at 10 s of speech a switch to en-ru-uk [ru], which hears the whole capture again in Russian alone
        // (one language per session since 2026-11-24; before, one session in en and ru): its English opening, still in
        // Latin letters, and its Russian, most of the audio.
        XCTAssertTrue(text.unicodeScalars.first(where: { CharacterSet.letters.contains($0) }).map(DictationReplayTests.isLatin) ?? false, text)
        XCTAssertGreaterThanOrEqual(DictationReplayTests.share(text, DictationReplayTests.isCyrillic), 0.5, text)
        XCTAssertEqual(outcome.confirmed.last, "ru", "\(outcome.logs)")
    }

    /// Portuguese for someone whose languages are English and Russian: tinylid is sure of it, so its pack is
    /// switched to and the capture replayed (the guide's routeFor).
    func testPortugueseOutsideTheCandidatesIsFound() {
        let outcome = self.dictate(TestResources.clip("pt.wav"), candidates: ["en", "ru"])
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.routes.last, .pack(TestResources.pack("en-es-it-pt"), languages: ["pt"]), "\(outcome.logs)")
        let text = outcome.text ?? ""
        print("TEXT pt: \(text)")
        XCTAssertGreaterThanOrEqual(DictationReplayTests.share(text, DictationReplayTests.isLatin), 0.8, text)
        XCTAssertTrue(text.lowercased().contains("lisboa"), text)
    }

    /// A switch to another pack replays the capture from its first sample: the words' times stay the recording's.
    /// Portuguese after 2 s of silence, for someone whose languages are English and Russian: every word is where the
    /// Portuguese pack alone puts it in the clip, 2 s later.
    func testASwitchKeepsTheRecordingsTimeBase() throws {
        let lead = 2.0
        let clip = TestResources.clip("pt.wav")
        let audio = DictationReplayTests.silence(lead) + clip
        let outcome = self.dictate(audio, candidates: ["en", "ru"])
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.routes.last, .pack(TestResources.pack("en-es-it-pt"), languages: ["pt"]), "\(outcome.logs)")
        let transcript = try XCTUnwrap(outcome.transcript)
        assertWordSegments(transcript, duration: Double(audio.count) / 16000.0)
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let direct = try XCTUnwrap(DictationFilePass.run(pack: TestResources.pack("en-es-it-pt"), languages: ["pt"], samples: clip, store: store, beam: 4, isCancelled: { false }))
        print("SEGMENTS switch: \(transcript.segments.prefix(3)) / direct \(direct.segments.prefix(3))")
        let first = try XCTUnwrap(transcript.segments.first)
        let directFirst = try XCTUnwrap(direct.segments.first)
        XCTAssertEqual(first.start, directFirst.start + lead, accuracy: 0.4)
        let last = try XCTUnwrap(transcript.segments.last)
        let directLast = try XCTUnwrap(direct.segments.last)
        XCTAssertEqual(last.end, directLast.end + lead, accuracy: 0.6)
    }

    /// "Okay, on my way." and then nothing: a verdict comes at the pause, before Stop.
    func testAShortPhraseThenSilenceGetsAVerdictAtThePause() {
        let outcome = self.dictate(TestResources.clip("en-phrase.wav") + DictationReplayTests.silence(2.5), candidates: ["en", "ru"])
        XCTAssertNil(outcome.failure)
        let pause = DictationReplayTests.firstIndex(outcome.logs, "pause after")
        let ended = DictationReplayTests.firstIndex(outcome.logs, "audio ended")
        XCTAssertNotNil(pause, "\(outcome.logs)")
        if let pause, let ended {
            XCTAssertLessThan(pause, ended)
        }
        print("TEXT phrase: \(outcome.text ?? "")")
    }

    // MARK: - `other` counts for a fallback only on top (fix pass 3)

    private static func describe(_ route: SpeechRoute?) -> String {
        switch route {
        case let .pack(pack, languages)?:
            return "\(pack.name) [\(languages.joined(separator: ","))]"
        case let .system(language)?:
            return "system \(language)"
        case nil:
            return "-"
        }
    }

    /// The user's words (2026-11-18): "When the language detected is 'other', we should use the keyboard language (if
    /// available), then system language". On speech tinylid hears as a language, a fallback changes nothing: the clip
    /// is dictated with no fallback twice (the replay is deterministic, so a difference below is the fallback's), then
    /// with each of `fallbacks`; the languages confirmed, the final route and the text must be the same. The checks
    /// where `other` was tinylid's top class are printed (REPLAY lines), so a pass can be told from one where `other`
    /// never came up.
    private func assertAFallbackChangesNothing(_ samples: [Float], candidates: [String], fallbacks: [String], name: String, file: StaticString = #filePath, line: UInt = #line) {
        let baseline = self.dictate(samples, candidates: candidates)
        let again = self.dictate(samples, candidates: candidates)
        XCTAssertNil(baseline.failure, name, file: file, line: line)
        XCTAssertEqual(again.text, baseline.text, "\(name): two dictations with no fallback differ", file: file, line: line)
        XCTAssertEqual(again.confirmed, baseline.confirmed, "\(name): two dictations with no fallback differ", file: file, line: line)
        XCTAssertEqual(again.route, baseline.route, "\(name): two dictations with no fallback differ", file: file, line: line)
        let checks = baseline.logs.filter { $0.hasPrefix("check ") }
        let otherOnTop = checks.filter { $0.contains("): other ") }
        print("REPLAY \(name) no fallback: confirmed \(baseline.confirmed), route \(DictationReplayTests.describe(baseline.route)), other on top in \(otherOnTop.count) of \(checks.count) checks, text: \(baseline.text ?? "-")")
        for check in checks {
            print("REPLAY \(name)   \(check)")
        }
        for fallback in fallbacks {
            let outcome = self.dictate(samples, candidates: candidates, otherFallback: fallback)
            print("REPLAY \(name) other → \(fallback): confirmed \(outcome.confirmed), route \(DictationReplayTests.describe(outcome.route)), text: \(outcome.text ?? "-")")
            for check in outcome.logs where check.hasPrefix("check ") || check.hasPrefix("confirmed ") || check.hasPrefix("switch ") {
                print("REPLAY \(name)   \(check)")
            }
            XCTAssertNil(outcome.failure, "\(name), other → \(fallback)", file: file, line: line)
            XCTAssertEqual(outcome.confirmed, baseline.confirmed, "\(name), other → \(fallback)", file: file, line: line)
            XCTAssertEqual(outcome.route, baseline.route, "\(name), other → \(fallback)", file: file, line: line)
            XCTAssertEqual(outcome.text, baseline.text, "\(name), other → \(fallback)", file: file, line: line)
        }
    }

    /// Russian among en/ru: a fallback of the other candidate, or of another pack's language.
    func testAFallbackChangesNothingForRussian() {
        self.assertAFallbackChangesNothing(TestResources.clip("ru.wav"), candidates: ["en", "ru"], fallbacks: ["en", "es"], name: "ru")
    }

    func testAFallbackChangesNothingForEnglish() {
        self.assertAFallbackChangesNothing(TestResources.clip("en.wav"), candidates: ["ru", "en"], fallbacks: ["ru", "es"], name: "en")
    }

    /// English, then Russian (`testEnglishThenRussianSwitches`'s audio).
    func testAFallbackChangesNothingForEnglishThenRussian() {
        let audio = TestResources.clip("en-short.wav") + [Float](repeating: 0.0, count: 4800) + TestResources.clip("ru-long.wav")
        self.assertAFallbackChangesNothing(audio, candidates: ["en", "ru"], fallbacks: ["en", "es"], name: "en→ru")
    }

    /// Portuguese outside the candidates: a candidate's fallback, its own pack's other language, another pack's.
    func testAFallbackChangesNothingForPortuguese() {
        self.assertAFallbackChangesNothing(TestResources.clip("pt.wav"), candidates: ["en", "ru"], fallbacks: ["ru", "es", "uz"], name: "pt")
    }

    /// The review of fix pass 3 (I1): a short Portuguese phrase, stopped before tinylid is sure of it (pt.wav cut where
    /// the trim has heard 2.5 s of speech, in the 100 ms chunks the replay feeds). Its stop sees `other` on top, with
    /// Portuguese at `routeAmong`'s floor. With a Russian keyboard's fallback it must get the same Portuguese pass as
    /// with none: `routeAmong` comes before the fallback.
    func testAShortPortuguesePhraseGetsItsPassWithAFallback() throws {
        let clip = TestResources.clip("pt.wav")
        var trim = SpeechTrim()
        var cut = 0
        while cut < clip.count && trim.speechSeconds < 2.5 {
            let end = min(cut + 1600, clip.count)
            trim.append(Array(clip[cut ..< end]))
            cut = end
        }
        let audio = Array(clip.prefix(cut))
        // The Portuguese pack is on the device: an unsure verdict counts a pack that isn't only for a candidate (the
        // guide's §7.3, since 2026-11-25), and the stop's pass runs only on a pack on the device.
        let downloaded: Set<TinyASRPack> = [TestResources.pack("en-es-it-pt")]
        let baseline = self.dictate(audio, candidates: ["en", "ru"], downloaded: downloaded)
        let outcome = self.dictate(audio, candidates: ["en", "ru"], otherFallback: "ru", downloaded: downloaded)
        for (name, run) in [("no fallback", baseline), ("other → ru", outcome)] {
            print("REPLAY pt cut at \(String(format: "%.2f", Double(cut) / 16000.0)) s, \(name): confirmed \(run.confirmed), route \(DictationReplayTests.describe(run.route)), text: \(run.text ?? "-")")
            for line in run.logs where line.hasPrefix("check ") || line.hasPrefix("confirmed ") || line.hasPrefix("switch ") || line.hasPrefix("the last check") || line.hasPrefix("audio ended") {
                print("REPLAY pt   \(line)")
            }
        }
        XCTAssertNil(baseline.failure)
        XCTAssertNil(outcome.failure)
        XCTAssertEqual(baseline.route?.firstLanguage, "pt", baseline.logs.joined(separator: "\n"))
        XCTAssertEqual(outcome.route, baseline.route, outcome.logs.joined(separator: "\n"))
        XCTAssertEqual(outcome.text, baseline.text)
    }

    /// "Okay, on my way." and silence: the verdict at the pause.
    func testAFallbackChangesNothingForAShortPhrase() {
        self.assertAFallbackChangesNothing(TestResources.clip("en-phrase.wav") + DictationReplayTests.silence(2.5), candidates: ["en", "ru"], fallbacks: ["ru", "es"], name: "en-phrase")
    }

    /// The review's scenario B: a second of pink noise at -35 dBFS before the Russian, with the fallback another pack's
    /// language (a Spanish keyboard). A noise lead-in must not pin the fallback, nor take the dictation through it.
    func testAFallbackChangesNothingAfterANoiseLeadIn() {
        let noise = TestResources.scaled(TestResources.pinkNoise(count: 16000), toDecibels: -35.0)
        self.assertAFallbackChangesNothing(noise + TestResources.clip("ru.wav"), candidates: ["en", "ru"], fallbacks: ["es"], name: "noise+ru")
    }

    /// That lead-in isn't in tinylid's first checks (ru 0.94 at 1.1 s, fix pass 3), although the trim counts it as speech
    /// by the end (6.2 s of speech against ru.wav's 5.1 s). After a second of digital silence it is in the first check:
    /// tinylid hears it (pink: uz 0.67 at 1 s; white: uz 0.52), still not as `other`, and the fallback changes nothing.
    func testAFallbackChangesNothingAfterANoiseLeadInTheTrimKeeps() {
        let pink = TestResources.scaled(TestResources.pinkNoise(count: 16000), toDecibels: -35.0)
        self.assertAFallbackChangesNothing(DictationReplayTests.silence(1.0) + pink + TestResources.clip("ru.wav"), candidates: ["en", "ru"], fallbacks: ["es"], name: "silence+pink+ru")
        let white = TestResources.scaled(TestResources.whiteNoise(count: 16000), toDecibels: -35.0)
        self.assertAFallbackChangesNothing(DictationReplayTests.silence(1.0) + white + TestResources.clip("ru.wav"), candidates: ["en", "ru"], fallbacks: ["es"], name: "silence+white+ru")
    }
}
