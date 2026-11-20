import Foundation
import AVFoundation
import XCTest
import ChatInputDictationEngine

/// Message transcription on the real models (the integration guide, §7.2): the decoder, the language route and
/// tinyasr's whole-file mode.
final class MessageTranscriberTests: XCTestCase {
    private struct Run {
        var outcome: MessageTranscriber.Outcome?
        var updates: [String] = []
        var logs: [String] = []
        var needs: [MessageTranscriber.Need] = []
        var downloadProgress: [Double?] = []
    }

    /// `prepare`: what a step's models answer (the app downloads them); all present unless given. The default route's
    /// candidates are en, ru.
    /// `cancelAfter`: the job is cancelled that many seconds in. `timeout`: how long the test waits for the outcome.
    private func transcribe(_ samples: [Float], store: DictationModelStore? = nil, cancelAfterFirstUpdate: Bool = false, cancelAfter: Double? = nil, configure: (inout MessageTranscriber.Configuration) -> Void = { _ in }, prepare: ((MessageTranscriber.Need, (Double) -> Void) -> Bool)? = nil, analyzer: MessageTranscriber.Analyzer? = nil, timeout: Double = 120.0) -> Run {
        let queue = DispatchQueue(label: "MessageTranscriberTests")
        var run = Run()
        let needsLock = NSLock()
        var needs: [MessageTranscriber.Need] = []
        var configuration = MessageTranscriber.Configuration()
        configuration.beam = 4
        configure(&configuration)
        let transcriber = MessageTranscriber(store: store ?? DictationModelStore(locations: DictationModelStoreTests.embeddedLocations()), routing: {
            SpeechRouting(packs: TestResources.allPacks, downloaded: [], candidates: ["en", "ru"], systemLanguages: [], siblingRule: false)
        }, prepare: { need, progress in
            needsLock.lock()
            needs.append(need)
            needsLock.unlock()
            return prepare?(need, progress) ?? true
        }, configuration: configuration, analyzer: analyzer, log: { line in
            queue.async {
                run.logs.append(line)
            }
            print("TRANSCRIPTION \(line)")
        })
        let done = self.expectation(description: "done")
        transcriber.transcribe(samples, callbackQueue: queue, downloadProgress: { value in
            run.downloadProgress.append(value)
        }, update: { text in
            run.updates.append(text)
            if cancelAfterFirstUpdate && run.updates.count == 1 {
                transcriber.cancel()
            }
        }, completion: { outcome in
            run.outcome = outcome
            done.fulfill()
        })
        if let cancelAfter {
            DispatchQueue.global().asyncAfter(deadline: .now() + cancelAfter) {
                transcriber.cancel()
            }
        }
        self.wait(for: [done], timeout: timeout)
        needsLock.lock()
        let asked = needs
        needsLock.unlock()
        return queue.sync {
            var result = run
            result.needs = asked
            return result
        }
    }

    private static func share(_ text: String, _ range: ClosedRange<UInt32>) -> Double {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        return Double(letters.filter { range.contains($0.value) }.count) / Double(max(1, letters.count))
    }

    private static func temporaryURL(_ name: String) -> URL {
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(UUID().uuidString)-\(name)")
    }

    /// One second of a 440 Hz tone at amplitude 0.5 (RMS about -9 dBFS), 48 kHz stereo, written in `settings`' format.
    private static func writeTone(to url: URL, settings: [String: Any]) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000.0, channels: 2))
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000))
        buffer.frameLength = 48000
        for channel in 0 ..< 2 {
            let data = try XCTUnwrap(buffer.floatChannelData?[channel])
            for i in 0 ..< 48000 {
                data[i] = 0.5 * sin(2.0 * Float.pi * 440.0 * Float(i) / 48000.0)
            }
        }
        try file.write(from: buffer)
    }

    // MARK: - The decoder

    func testDecoderResamplesToSixteenKilohertzMono() throws {
        let url = MessageTranscriberTests.temporaryURL("tone.wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try MessageTranscriberTests.writeTone(to: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000.0, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
        let samples = try XCTUnwrap(MessageAudioDecoder.decode(url: url))
        XCTAssertEqual(Double(samples.count), 16000.0, accuracy: 160.0)
        XCTAssertEqual(TestResources.rmsDecibels(samples), -9.03, accuracy: 1.0)
    }

    /// AAC in an MPEG-4 container, as voice messages are after `convertOpusToAAC`: the encoder's priming makes the
    /// length less exact.
    func testDecoderReadsAAC() throws {
        let url = MessageTranscriberTests.temporaryURL("tone.m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try MessageTranscriberTests.writeTone(to: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000.0, AVNumberOfChannelsKey: 2])
        let samples = try XCTUnwrap(MessageAudioDecoder.decode(url: url))
        XCTAssertEqual(Double(samples.count), 16000.0, accuracy: 800.0)
        XCTAssertEqual(TestResources.rmsDecibels(samples), -9.03, accuracy: 3.0)
    }

    func testDecoderFailsOnAFileThatIsNotAudio() throws {
        let url = MessageTranscriberTests.temporaryURL("text.m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not audio".utf8).write(to: url)
        XCTAssertNil(MessageAudioDecoder.decode(url: url))
    }

    // MARK: - The transcriber

    func testRussianIsTranscribedLocally() {
        let run = self.transcribe(TestResources.clip("ru.wav"))
        guard case let .transcribed(language, text, words)? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertEqual(language, "ru")
        XCTAssertGreaterThanOrEqual(text.split(separator: " ").count, 5, text)
        XCTAssertGreaterThanOrEqual(MessageTranscriberTests.share(text, 0x0400 ... 0x04FF), 0.8, text)
        XCTAssertGreaterThanOrEqual(run.updates.count, 1)
        // The words, with their times, are the text's: what playback highlights.
        XCTAssertEqual(words.count, text.split(separator: " ").count)
        XCTAssertEqual(words.map(\.start), words.map(\.start).sorted())
        XCTAssertNotNil(TranscriptionWordTimings(words: words).ranges(in: text))
    }

    func testEnglishIsTranscribedLocally() {
        let run = self.transcribe(TestResources.clip("en.wav"))
        guard case let .transcribed(language, text, _)? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertEqual(language, "en")
        XCTAssertGreaterThanOrEqual(MessageTranscriberTests.share(text, 0x0041 ... 0x024F), 0.8, text)
    }

    /// The app downloads what each step needs before it runs: tinylid, then the route's pack (with the VAD).
    func testPrepareIsAskedForEachStepInOrder() {
        let run = self.transcribe(TestResources.clip("ru.wav"), prepare: { _, progress in
            progress(0.5)
            return true
        })
        XCTAssertEqual(run.needs, [.languageIdentifier, .recognizer(TestResources.pack("en-ru-uk"))], "\(run.logs)")
        XCTAssertEqual(run.downloadProgress, [0.5, nil, 0.5, nil])
        guard case .transcribed(language: "ru", _, _)? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
    }

    func testPrepareFailingGoesToTheServer() {
        let run = self.transcribe(TestResources.clip("ru.wav"), prepare: { need, _ in
            return need == .languageIdentifier
        })
        XCTAssertEqual(run.outcome, .server(.noModel), "\(run.logs)")
        XCTAssertEqual(run.updates, [])
    }

    func testGermanGoesToTheServer() {
        let run = self.transcribe(TestResources.clip("de.wav"))
        XCTAssertEqual(run.outcome, .server(.otherLanguage("de")), "\(run.logs)")
        XCTAssertEqual(run.updates, [])
    }

    /// A language outside tinylid v12's 15 comes out as `other`, which is never a pack language.
    func testArabicMessageGoesToTheServer() {
        let run = self.transcribe(TestResources.clip("ar.wav"))
        XCTAssertEqual(run.outcome, .server(.otherLanguage("other")), "\(run.logs)")
        XCTAssertEqual(run.updates, [])
    }

    /// Steady noise: the trim keeps nothing, so the default route takes it, and tinyasr writes nothing.
    func testNoSpeechGoesToTheServer() {
        let noise = TestResources.scaled(TestResources.pinkNoise(count: 5 * 16000), toDecibels: -30.0)
        let run = self.transcribe(noise)
        XCTAssertEqual(run.outcome, .server(.noSpeech), "\(run.logs)")
    }

    private final class Calls: @unchecked Sendable {
        let lock = NSLock()
        var count = 0
    }

    /// tinylid unsure between ru and uk: both go to tinyasr, which keeps the surest.
    func testUnsureUsesRouteAmong() {
        let run = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["ru": 0.45, "uk": 0.40, "en": 0.05] }
        })
        XCTAssertTrue(run.logs.contains(where: { $0.contains("route en-ru-uk [ru,uk]") }), "\(run.logs)")
        guard case let .transcribed(language, text, _)? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertTrue(["ru", "uk"].contains(language), language)
        XCTAssertGreaterThanOrEqual(MessageTranscriberTests.share(text, 0x0400 ... 0x04FF), 0.8, text)
    }

    func testNoPackGoesToTheServer() {
        let german = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["de": 0.9, "ru": 0.1] }
        })
        XCTAssertEqual(german.outcome, .server(.otherLanguage("de")), "\(german.logs)")
        let other = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["other": 0.8, "ru": 0.05, "de": 0.15] }
        })
        XCTAssertEqual(other.outcome, .server(.otherLanguage("other")), "\(other.logs)")
    }

    /// Review I3: `other` on top goes to the server even when another language passes routeAmong's 0.10.
    func testOtherOnTopGoesToTheServer() {
        let run = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["other": 0.55, "fa": 0.20, "ru": 0.25] }
        })
        XCTAssertEqual(run.outcome, .server(.otherLanguage("other")), "\(run.logs)")
    }

    /// Under 0.5 s of speech there is no verdict: the default route (the first candidate a pack has, alone).
    func testShortSpeechUsesTheDefaultRoute() {
        let calls = Calls()
        let tone = (0 ..< 960).map { Float(0.2 * sin(Double($0) * 2.0 * Double.pi * 440.0 / 16000.0)) }
        let run = self.transcribe(tone + [Float](repeating: 0.0, count: 32000), configure: { configuration in
            configuration.identify = { _ in
                calls.lock.lock()
                calls.count += 1
                calls.lock.unlock()
                return ["ru": 0.9]
            }
        })
        XCTAssertEqual(calls.count, 0)
        XCTAssertTrue(run.logs.contains(where: { $0.contains("route en-ru-uk [en]") }), "\(run.logs)")
    }

    /// The first time, tinylid is waited for at most `identifierWait`; then the default route.
    func testIdentifierWaitTimesOut() {
        let run = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identifierWait = 0.2
        }, prepare: { need, _ in
            if need == .languageIdentifier {
                usleep(2_000_000)
            }
            return true
        })
        XCTAssertTrue(run.logs.contains(where: { $0.contains("route en-ru-uk [en]") }), "\(run.logs)")
        XCTAssertTrue(run.logs.contains(where: { $0.contains("tinylid isn't here") }), "\(run.logs)")
    }

    /// Every piece posts the text (`updateInterval` 0): with the app's 0.5 s the count would depend on how fast tinyasr
    /// is (054bd19 writes these 7 clips in about 1.5 s on an M5 Max, 2 updates).
    func testALongMessageUpdatesAsItGoes() {
        var audio: [Float] = []
        for _ in 0 ..< 7 {
            audio += TestResources.clip("ru-long.wav")
        }
        let run = self.transcribe(audio, configure: { configuration in
            configuration.updateInterval = 0.0
        })
        guard case let .transcribed(_, text, _)? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertGreaterThanOrEqual(run.updates.count, 3)
        let counts = run.updates.map { $0.split(separator: " ").count }
        XCTAssertEqual(counts, counts.sorted(), "the text never shrinks")
        XCTAssertGreaterThanOrEqual(text.components(separatedBy: "Москв").count - 1, 6, text)
    }

    /// The throttle (`updateInterval`, the app's 0.5 s): the text is posted at once with the first words, then at most
    /// once an interval, so with one longer than the whole job only the first comes; the full text is the outcome's
    /// (the review of the threads change, M4: the test above no longer exercises it).
    func testUpdatesAreThrottledByTheirInterval() {
        var audio: [Float] = []
        for _ in 0 ..< 3 {
            audio += TestResources.clip("ru-long.wav")
        }
        let run = self.transcribe(audio, configure: { configuration in
            configuration.updateInterval = 3600.0
        })
        guard case let .transcribed(_, text, _)? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertEqual(run.updates.count, 1, "\(run.updates)")
        XCTAssertLessThan(run.updates.first?.count ?? 0, text.count)
    }

    func testCancelStopsBetweenPieces() {
        var audio: [Float] = []
        for _ in 0 ..< 7 {
            audio += TestResources.clip("ru-long.wav")
        }
        let run = self.transcribe(audio, cancelAfterFirstUpdate: true)
        XCTAssertEqual(run.outcome, .cancelled)
    }

    func testWithoutModelsItGoesToTheServer() {
        let run = self.transcribe(TestResources.clip("ru.wav"), store: DictationModelStore(locations: DictationModelStore.Locations()))
        XCTAssertEqual(run.outcome, .server(.noModel))
    }

    // MARK: - SpeechAnalyzer forced (the user, 2026-11-18)

    private let enru = TinyASRPack(name: "en-ru-uk", languages: ["en", "ru", "uk"])
    private let esitpt = TinyASRPack(name: "en-es-it-pt", languages: ["es", "it", "pt"])

    private func decide(_ scores: [String: Double]?, speech: Double = 5.0, analyzer: SpeechAnalyzerLanguages?) -> MessageTranscriber.Route {
        let routing = SpeechRouting(packs: [self.enru, self.esitpt], downloaded: [], candidates: ["en", "ru"], systemLanguages: [], siblingRule: false)
        return MessageTranscriber.decide(scores: scores, speechSeconds: speech, routing: routing, speechAnalyzer: analyzer, sureBar: 0.60)
    }

    /// The flag off: as before.
    func testTheRouteWithoutSpeechAnalyzer() {
        XCTAssertEqual(self.decide(["ru": 0.9, "en": 0.1], analyzer: nil), MessageTranscriber.Route(route: .pack(self.enru, languages: ["ru"]), usual: .pack(self.enru, languages: ["ru"]), server: nil, install: nil))
        XCTAssertEqual(self.decide(["de": 0.9, "en": 0.1], analyzer: nil), MessageTranscriber.Route(route: nil, usual: nil, server: .otherLanguage("de"), install: nil))
        XCTAssertEqual(self.decide(["other": 0.9, "en": 0.1], analyzer: nil), MessageTranscriber.Route(route: nil, usual: nil, server: .otherLanguage("other"), install: nil))
        XCTAssertEqual(self.decide(nil, analyzer: nil), MessageTranscriber.Route(route: .pack(self.enru, languages: ["en"]), usual: .pack(self.enru, languages: ["en"]), server: nil, install: nil))
    }

    /// A sure language with Apple's model installed: SpeechAnalyzer, even where a pack writes it; the pack (or the
    /// server) should Apple write nothing.
    func testASureInstalledLanguageGoesToSpeechAnalyzer() {
        let analyzer = SpeechAnalyzerLanguages(supported: ["ru", "de"], installed: ["ru", "de"])
        XCTAssertEqual(self.decide(["ru": 0.9, "en": 0.1], analyzer: analyzer), MessageTranscriber.Route(route: .system("ru"), usual: .pack(self.enru, languages: ["ru"]), server: nil, install: nil))
        XCTAssertEqual(self.decide(["de": 0.9, "en": 0.1], analyzer: analyzer), MessageTranscriber.Route(route: .system("de"), usual: nil, server: .otherLanguage("de"), install: nil))
    }

    /// Apple's model not installed: the install is asked for, and the message goes the usual way.
    func testASureLanguageNotInstalledAsksForItsModelAndGoesTheUsualWay() {
        let analyzer = SpeechAnalyzerLanguages(supported: ["ru", "de"], installed: [])
        XCTAssertEqual(self.decide(["ru": 0.9, "en": 0.1], analyzer: analyzer), MessageTranscriber.Route(route: .pack(self.enru, languages: ["ru"]), usual: .pack(self.enru, languages: ["ru"]), server: nil, install: "ru"))
        XCTAssertEqual(self.decide(["de": 0.9, "en": 0.1], analyzer: analyzer), MessageTranscriber.Route(route: nil, usual: nil, server: .otherLanguage("de"), install: "de"))
    }

    /// Apple writes a message only in a language tinylid is sure of: unsure (`routeAmong`), no verdict (the default
    /// route) and `other` on top go as before, and ask for nothing.
    func testOnlyASureLanguageGoesToSpeechAnalyzer() {
        let analyzer = SpeechAnalyzerLanguages(supported: ["ru", "uk", "en"], installed: ["ru", "uk", "en"])
        XCTAssertEqual(self.decide(["ru": 0.45, "uk": 0.40, "en": 0.15], analyzer: analyzer), MessageTranscriber.Route(route: .pack(self.enru, languages: ["ru", "uk", "en"]), usual: .pack(self.enru, languages: ["ru", "uk", "en"]), server: nil, install: nil))
        XCTAssertEqual(self.decide(nil, analyzer: analyzer), MessageTranscriber.Route(route: .pack(self.enru, languages: ["en"]), usual: .pack(self.enru, languages: ["en"]), server: nil, install: nil))
        XCTAssertEqual(self.decide(["other": 0.9, "ru": 0.1], analyzer: analyzer), MessageTranscriber.Route(route: nil, usual: nil, server: .otherLanguage("other"), install: nil))
    }

    /// The transcriber with SpeechAnalyzer forced (fakes for tinylid and Apple): Apple's text and word times are the
    /// message's; Apple writing nothing leaves it to the pack; not installed asks for the model and runs the pack.
    func testSpeechAnalyzerWritesTheMessage() throws {
        let words = DictationTranscript(finalized: "привет мир", volatile: "", segments: [
            DictationTranscript.Segment(range: NSRange(location: 0, length: 6), start: 0.2, end: 0.6),
            DictationTranscript.Segment(range: NSRange(location: 7, length: 3), start: 0.7, end: 1.0)
        ])
        let fake = FakeMessageAnalyzer(languages: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]), result: words)
        let run = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["ru": 0.95, "uk": 0.05] }
        }, analyzer: fake.value)
        XCTAssertEqual(run.outcome, .transcribed(language: "ru", text: "привет мир", words: [TinyASRWord(text: "привет", start: 0.2, end: 0.6), TinyASRWord(text: "мир", start: 0.7, end: 1.0)]), "\(run.logs)")
        XCTAssertEqual(fake.transcribed, ["ru"])
        XCTAssertEqual(fake.requested, [])
        // The pack wasn't needed.
        XCTAssertFalse(run.needs.contains(.recognizer(TestResources.pack("en-ru-uk"))), "\(run.needs)")
    }

    func testSpeechAnalyzerWritingNothingLeavesTheMessageToThePack() {
        let fake = FakeMessageAnalyzer(languages: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]), result: nil)
        let run = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["ru": 0.95, "uk": 0.05] }
        }, analyzer: fake.value)
        guard case let .transcribed(language, text, _)? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertEqual(language, "ru")
        XCTAssertGreaterThan(MessageTranscriberTests.share(text, 0x0400 ... 0x04FF), 0.8, text)
        XCTAssertEqual(fake.transcribed, ["ru"])
    }

    func testSpeechAnalyzerNotInstalledAsksForTheModelAndRunsThePack() {
        let fake = FakeMessageAnalyzer(languages: SpeechAnalyzerLanguages(supported: ["ru"], installed: []), result: nil)
        let run = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["ru": 0.95, "uk": 0.05] }
        }, analyzer: fake.value)
        guard case .transcribed? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertEqual(fake.transcribed, [])
        XCTAssertEqual(fake.requested, ["ru"])
    }

    // MARK: - The review of Force SpeechAnalyzer (fix pass)

    /// I3: what Apple serves is read only after a sure verdict: an unsure message, one with `other` on top and one with
    /// too little speech for a verdict never ask SpeechAnalyzer anything.
    func testWhatAppleServesIsReadOnlyAfterASureVerdict() {
        let languages = SpeechAnalyzerLanguages(supported: ["ru", "uk", "en"], installed: ["ru", "uk", "en"])
        let unsure = FakeMessageAnalyzer(languages: languages, result: nil)
        let _ = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["ru": 0.45, "uk": 0.40, "en": 0.15] }
        }, analyzer: unsure.value)
        XCTAssertEqual(unsure.reads, 0)
        let other = FakeMessageAnalyzer(languages: languages, result: nil)
        let otherRun = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["other": 0.9, "ru": 0.1] }
        }, analyzer: other.value)
        XCTAssertEqual(otherRun.outcome, .server(.otherLanguage("other")))
        XCTAssertEqual(other.reads, 0)
        let short = FakeMessageAnalyzer(languages: languages, result: nil)
        let tone = (0 ..< 960).map { Float(0.2 * sin(Double($0) * 2.0 * Double.pi * 440.0 / 16000.0)) }
        let _ = self.transcribe(tone + [Float](repeating: 0.0, count: 32000), analyzer: short.value)
        XCTAssertEqual(short.reads, 0)
        let sure = FakeMessageAnalyzer(languages: languages, result: nil)
        let _ = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["ru": 0.95, "uk": 0.05] }
        }, analyzer: sure.value)
        XCTAssertEqual(sure.reads, 1)
    }

    /// I3: a read that never answers is given up on at `analyzerReadTimeout`: the message goes as with the flag off (its
    /// pack), and Apple writes nothing.
    func testAReadThatNeverAnswersGoesTheUsualWay() {
        let fake = FakeMessageAnalyzer(languages: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]), result: nil, answersLanguages: false)
        let run = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["ru": 0.95, "uk": 0.05] }
            configuration.analyzerReadTimeout = 0.3
        }, analyzer: fake.value, timeout: 20.0)
        guard case let .transcribed(language, text, _)? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertEqual(language, "ru")
        XCTAssertGreaterThan(MessageTranscriberTests.share(text, 0x0400 ... 0x04FF), 0.8, text)
        XCTAssertEqual(fake.reads, 1)
        XCTAssertEqual(fake.transcribed, [])
        XCTAssertTrue(run.logs.contains(where: { $0.contains("not read in 0.3 s") }), "\(run.logs)")
    }

    /// I3: the job cancelled while the read is out ends at once.
    func testACancelDuringTheReadEndsTheJob() {
        let fake = FakeMessageAnalyzer(languages: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]), result: nil, answersLanguages: false)
        let start = CFAbsoluteTimeGetCurrent()
        let run = self.transcribe(TestResources.clip("ru.wav"), cancelAfter: 0.3, configure: { configuration in
            configuration.identify = { _ in ["ru": 0.95, "uk": 0.05] }
            configuration.analyzerReadTimeout = 10.0
        }, analyzer: fake.value, timeout: 20.0)
        XCTAssertEqual(run.outcome, .cancelled)
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 5.0)
    }

    /// M5: the job cancelled during Apple's pass: cancelled, not left to the pack.
    func testACancelDuringApplesPassEndsTheJob() {
        let fake = FakeMessageAnalyzer(languages: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]), result: nil, waitsForCancel: true)
        let run = self.transcribe(TestResources.clip("ru.wav"), cancelAfter: 0.3, configure: { configuration in
            configuration.identify = { _ in ["ru": 0.95, "uk": 0.05] }
        }, analyzer: fake.value, timeout: 20.0)
        XCTAssertEqual(run.outcome, .cancelled)
        XCTAssertEqual(fake.transcribed, ["ru"])
        XCTAssertFalse(run.needs.contains(.recognizer(TestResources.pack("en-ru-uk"))), "\(run.needs)")
    }

    /// M5: a German message (no pack writes German) that Apple, its model installed, writes nothing for goes to the
    /// server, as without the flag.
    func testAGermanMessageAppleDoesntWriteGoesToTheServer() {
        let fake = FakeMessageAnalyzer(languages: SpeechAnalyzerLanguages(supported: ["de"], installed: ["de"]), result: nil)
        let run = self.transcribe(TestResources.clip("de.wav"), configure: { configuration in
            configuration.identify = { _ in ["de": 0.9, "en": 0.1] }
        }, analyzer: fake.value)
        XCTAssertEqual(run.outcome, .server(.otherLanguage("de")), "\(run.logs)")
        XCTAssertEqual(fake.transcribed, ["de"])
        XCTAssertEqual(fake.requested, [])
    }
}

/// Apple's SpeechAnalyzer for a message, faked: the languages it says it serves (`answersLanguages` false: the read
/// never answers), what it writes (nil: nothing; `waitsForCancel`: nothing until the job is cancelled), and what it was
/// asked. Called on the transcriber's queue.
private final class FakeMessageAnalyzer: @unchecked Sendable {
    private let lock = NSLock()
    private let languages: SpeechAnalyzerLanguages
    private let result: DictationTranscript?
    private let answersLanguages: Bool
    private let waitsForCancel: Bool
    private var _transcribed: [String] = []
    private var _requested: [String] = []
    private var _reads = 0

    init(languages: SpeechAnalyzerLanguages, result: DictationTranscript?, answersLanguages: Bool = true, waitsForCancel: Bool = false) {
        self.languages = languages
        self.result = result
        self.answersLanguages = answersLanguages
        self.waitsForCancel = waitsForCancel
    }

    /// How often what it serves was read.
    var reads: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self._reads
    }

    var transcribed: [String] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self._transcribed
    }

    var requested: [String] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self._requested
    }

    var value: MessageTranscriber.Analyzer {
        return MessageTranscriber.Analyzer(languages: { [self] completion in
            self.lock.lock()
            self._reads += 1
            self.lock.unlock()
            if self.answersLanguages {
                let languages = self.languages
                DispatchQueue.global().async {
                    completion(languages)
                }
            }
        }, transcribe: { [self] language, _, isCancelled in
            self.lock.lock()
            self._transcribed.append(language)
            self.lock.unlock()
            if self.waitsForCancel {
                while !isCancelled() {
                    usleep(10000)
                }
                return nil
            }
            return self.result
        }, requestModel: { [self] language in
            self.lock.lock()
            self._requested.append(language)
            self.lock.unlock()
        })
    }
}
