import XCTest
@testable import ChatInputDictationEngine

/// What a group call's tap hands the captions engine: per speaker, the next 60 ms of their audio at every drain.
private final class TestCallAudio: @unchecked Sendable {
    private let lock = NSLock()
    private var queued: [UInt32: [Float]] = [:]
    private(set) var drains = 0
    static let chunk = 960

    /// Drains to skip a key for before its queued audio comes (a muted microphone: the tap writes nothing).
    private var gaps: [UInt32: Int] = [:]
    private var pendingAfterGap: [UInt32: [Float]] = [:]

    func play(_ samples: [Float], as key: UInt32) {
        self.lock.lock()
        if self.gaps[key] != nil {
            self.pendingAfterGap[key, default: []].append(contentsOf: samples)
        } else {
            self.queued[key, default: []].append(contentsOf: samples)
        }
        self.lock.unlock()
    }

    /// Nothing at all of `key` for `seconds` once its queued audio has been drained; what is played after comes then.
    func mute(_ key: UInt32, seconds: Double) {
        self.lock.lock()
        self.gaps[key] = Int((seconds / 0.06).rounded())
        self.lock.unlock()
    }

    var isEmpty: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.queued.values.allSatisfy(\.isEmpty) && self.pendingAfterGap.values.allSatisfy(\.isEmpty)
    }

    func drain() -> [UInt32: [Float]] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        self.drains += 1
        var result: [UInt32: [Float]] = [:]
        for (key, samples) in self.queued where !samples.isEmpty {
            let count = min(TestCallAudio.chunk, samples.count)
            result[key] = Array(samples.prefix(count))
            self.queued[key] = Array(samples.dropFirst(count))
        }
        for (key, gap) in self.gaps where result[key] == nil {
            if gap > 0 {
                self.gaps[key] = gap - 1
            } else {
                self.gaps[key] = nil
                self.queued[key, default: []].append(contentsOf: self.pendingAfterGap[key] ?? [])
                self.pendingAfterGap[key] = nil
            }
        }
        return result
    }

    /// The engine's clock in tests: the drained audio's time (60 ms a drain), so a key missing from the drains is
    /// silent for as long as the audio says.
    var clock: () -> Double {
        return { [unowned self] in
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return Double(self.drains) * 0.06
        }
    }
}

/// What a test records from a callback on any queue.
private final class Recorded<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []

    func add(_ item: T) {
        self.lock.lock()
        self.items.append(item)
        self.lock.unlock()
    }

    var all: [T] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.items
    }
}

/// Every caption the engine published, each as it last read (the engine drops a finished one 10 s after its last
/// change, so the captions it holds at the end are only the last few).
private final class CaptionHistory: @unchecked Sendable {
    private let lock = NSLock()
    private var byId: [Int64: CallCaption] = [:]

    func note(_ captions: [CallCaption]) {
        self.lock.lock()
        for caption in captions {
            self.byId[caption.id] = caption
        }
        self.lock.unlock()
    }

    func captions(key: UInt32) -> [CallCaption] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        // A caption a switch emptied and its sentence's end then removed was never shown finished: left out.
        return self.byId.values.filter { $0.key == key && !($0.finalized + $0.volatile).isEmpty }.sorted(by: { $0.id < $1.id })
    }
}

/// A pack the test hands over when it chooses: missing from the store until then, its download's completion held.
private final class HeldPack: @unchecked Sendable {
    private let lock = NSLock()
    private var arrivedPacks: Set<TinyASRPack> = []
    private var completions: [TinyASRPack: (Bool) -> Void] = [:]

    func hold(_ pack: TinyASRPack, completion: @escaping (Bool) -> Void) {
        self.lock.lock()
        self.completions[pack] = completion
        self.lock.unlock()
    }

    func arrived(_ pack: TinyASRPack) -> Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.arrivedPacks.contains(pack)
    }

    func arrive(_ pack: TinyASRPack) {
        self.lock.lock()
        self.arrivedPacks.insert(pack)
        let completion = self.completions.removeValue(forKey: pack)
        self.lock.unlock()
        completion?(true)
    }
}

/// tinylid as a test wants it: what each call heard is kept, and the calls are answered in turn, the last answer again
/// once they are used up.
private final class FakeIdentifier: DictationLanguageIdentifying, @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [Int] = []
    private let answers: [[String: Double]]

    init(scores: [String: Double]) {
        self.answers = [scores]
    }

    init(answers: [[String: Double]]) {
        self.answers = answers
    }

    func identify(_ samples: [Float], exact: Bool, completion: @escaping ([String: Double]?) -> Void) {
        self.lock.lock()
        let answer = self.answers[min(self.counts.count, self.answers.count - 1)]
        self.counts.append(samples.count)
        self.lock.unlock()
        completion(answer)
    }

    /// The samples each call heard, in order.
    var heard: [Int] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.counts
    }
}

final class CallCaptionsEngineTests: XCTestCase {
    private static let silence = TestResources.scaled(TestResources.whiteNoise(count: 16000), toDecibels: -55.0)

    private static func silence(seconds: Double) -> [Float] {
        var result: [Float] = []
        while Double(result.count) < seconds * 16000.0 {
            result.append(contentsOf: CallCaptionsEngineTests.silence)
        }
        return Array(result.prefix(Int(seconds * 16000.0)))
    }

    private static func store() -> DictationModelStore {
        var packs: [TinyASRPack: URL] = [:]
        for pack in TestResources.allPacks {
            packs[pack] = TestResources.modelURL(pack.name + ".tzf")
        }
        return DictationModelStore(locations: DictationModelStore.Locations(languageIdentifier: TestResources.tinylidModelURL, voiceActivity: TestResources.voiceActivityModelURL, packs: packs), maximumPacks: 2)
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) {
            self.lock.lock()
            self.lines.append(line)
            self.lock.unlock()
        }
        var all: [String] {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.lines
        }
    }

    private func makeEngine(audio: TestCallAudio, packs: [String], userLanguage: String? = nil, store: DictationModelStore? = nil, identifier: DictationLanguageIdentifying? = nil, prepare: @escaping (CallCaptionsEngine.Need, @escaping (Bool) -> Void) -> Void = { _, completion in completion(false) }, clock: (() -> Double)? = nil, tapStatistics: (() -> String?)? = nil, statuses: Recorded<CallCaptionsEngine.Status>? = nil, log: Log? = nil, history: CaptionHistory? = nil, remembered: ((UInt32) -> String?)? = nil, found: Recorded<String>? = nil, startLanguages: [String] = []) -> CallCaptionsEngine {
        let store = store ?? CallCaptionsEngineTests.store()
        let routingPacks = packs.map { TestResources.pack($0) }
        var configuration = CallCaptionsEngine.Configuration(routing: {
            return MessageTranscriber.routing(packs: routingPacks, downloaded: store.availablePacks.intersection(routingPacks))
        })
        configuration.userLanguage = userLanguage
        configuration.tapStatistics = tapStatistics
        configuration.rememberedLanguage = remembered
        configuration.startLanguages = startLanguages
        if let found {
            configuration.languageFound = { key, language in
                found.add("\(key) \(language)")
            }
        }
        return CallCaptionsEngine(configuration: configuration, store: store, identifier: identifier ?? TinyLIDIdentifier(store: store), drain: {
            return audio.drain()
        }, prepare: prepare, clock: clock ?? audio.clock, captionsChanged: { captions in
            history?.note(captions)
        }, status: { status in
            statuses?.add(status)
        }, log: { line in
            log?.add(line)
        })
    }

    /// A store whose packs are `present`, and those of `held` once the test hands them over.
    private static func store(present: [String], held: HeldPack? = nil, heldPacks: [String] = [], languageIdentifier: Bool = true) -> DictationModelStore {
        return DictationModelStore(locations: {
            var packs: [TinyASRPack: URL] = [:]
            for name in present {
                packs[TestResources.pack(name)] = TestResources.modelURL(name + ".tzf")
            }
            for name in heldPacks where held?.arrived(TestResources.pack(name)) == true {
                packs[TestResources.pack(name)] = TestResources.modelURL(name + ".tzf")
            }
            return DictationModelStore.Locations(languageIdentifier: languageIdentifier ? TestResources.tinylidModelURL : nil, voiceActivity: TestResources.voiceActivityModelURL, packs: packs)
        }, maximumPacks: 2)
    }

    /// Runs what the engine queued on the main queue (its status and captions callbacks).
    private func runMainQueue() {
        let done = self.expectation(description: "main queue")
        DispatchQueue.main.async {
            done.fulfill()
        }
        self.wait(for: [done], timeout: 10.0)
    }

    private static func hasLatin(_ text: String) -> Bool {
        return text.unicodeScalars.contains(where: { ("a" ... "z").contains($0) || ("A" ... "Z").contains($0) })
    }

    private static func hasCyrillic(_ text: String) -> Bool {
        return text.unicodeScalars.contains(where: { (0x0400 ... 0x04FF).contains($0.value) })
    }

    private static func text(of captions: [CallCaption], key: UInt32) -> String {
        return captions.filter { $0.key == key }.map { $0.finalized + $0.volatile }.joined(separator: " ")
    }

    func testTwoSpeakersAreCaptionedInTheirLanguages() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-talk.wav"), as: 11)
        audio.play(TestResources.clip("ru-talk.wav"), as: 22)
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"])
        engine.flushForTesting()
        let captions = engine.captionsForTesting
        XCTAssertTrue(CallCaptionsEngineTests.hasLatin(CallCaptionsEngineTests.text(of: captions, key: 11)))
        XCTAssertTrue(CallCaptionsEngineTests.hasCyrillic(CallCaptionsEngineTests.text(of: captions, key: 22)))
        XCTAssertFalse(CallCaptionsEngineTests.hasCyrillic(CallCaptionsEngineTests.text(of: captions, key: 11)))
        XCTAssertEqual(captions.last(where: { $0.key == 11 })?.language, "en")
        XCTAssertEqual(captions.last(where: { $0.key == 22 })?.language, "ru")
        engine.stop()
    }

    func testSilenceOpensNothing() {
        let audio = TestCallAudio()
        audio.play(CallCaptionsEngineTests.silence(seconds: 10.0), as: 5)
        let store = CallCaptionsEngineTests.store()
        var loads = 0
        store.willLoad = { _ in
            loads += 1
        }
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], store: store)
        engine.flushForTesting()
        XCTAssertTrue(engine.captionsForTesting.isEmpty)
        XCTAssertEqual(loads, 0)
        engine.stop()
    }

    func testAtMostFourSpeakersAreCaptionedAtOnce() {
        let audio = TestCallAudio()
        let phrase = TestResources.clip("en-phrase.wav")
        for key: UInt32 in 1 ... 5 {
            audio.play(phrase, as: key)
        }
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"])
        engine.flushForTesting()
        let speakers = Set(engine.captionsForTesting.map(\.key))
        XCTAssertEqual(speakers.count, 4)
        // Everyone is silent for 7 s: the sessions close, and the fifth speaker's next phrase is captioned.
        let left = Set<UInt32>(1 ... 5).subtracting(speakers)
        XCTAssertEqual(left.count, 1)
        for key: UInt32 in 1 ... 5 {
            audio.play(CallCaptionsEngineTests.silence(seconds: 7.0), as: key)
        }
        engine.flushForTesting()
        if let fifth = left.first {
            audio.play(phrase, as: fifth)
            engine.flushForTesting()
            XCTAssertFalse(CallCaptionsEngineTests.text(of: engine.captionsForTesting, key: fifth).isEmpty)
        }
        engine.stop()
    }

    func testATalkIsSplitIntoSentences() {
        for clip in ["en-talk.wav", "ru-talk.wav"] {
            let audio = TestCallAudio()
            audio.play(TestResources.clip(clip), as: 3)
            audio.play(CallCaptionsEngineTests.silence(seconds: 7.0), as: 3)
            let history = CaptionHistory()
            let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], history: history)
            engine.flushForTesting()
            self.runMainQueue()
            let captions = history.captions(key: 3)
            XCTAssertGreaterThan(captions.count, 1, clip)
            XCTAssertTrue(captions.allSatisfy(\.isFinished), clip)
            // Each ends whole, only once none of its words is open (Android's rule): the four sentences tinyasr ends in
            // the first 13 s (ends of turn above 0.5 at about 2, 6, 9 and 13 s), then the rest of the talk, where its
            // pauses are too short for tinyasr to end the utterance, as one caption past 180 characters.
            let lengths = captions.map { $0.finalized.utf16.count }
            print("captions of \(clip): \(lengths.count), longest \(lengths.max() ?? 0), lengths \(lengths)")
            XCTAssertEqual(lengths.count, 5, clip)
            XCTAssertTrue(lengths.prefix(4).allSatisfy { $0 <= CallCaptionSentence.maximumCharacters }, clip)
            XCTAssertGreaterThan(lengths.last ?? 0, CallCaptionSentence.maximumCharacters, clip)
            engine.stop()
        }
    }

    func testASpeakerInAnotherLanguageMovesToItsRoute() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru-talk.wav"), as: 0)
        let engine = self.makeEngine(audio: audio, packs: ["en-es-it-pt", "en-ru-uk"], userLanguage: "es")
        engine.flushForTesting()
        let captions = engine.captionsForTesting.filter { $0.key == 0 }
        XCTAssertEqual(captions.last?.language, "ru")
        XCTAssertTrue(CallCaptionsEngineTests.hasCyrillic(CallCaptionsEngineTests.text(of: captions, key: 0)))
        engine.stop()
    }

    func testAMissingPackIsDownloaded() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru-talk.wav"), as: 7)
        var asked: [CallCaptionsEngine.Need] = []
        let lock = NSLock()
        // Only en-es-it-pt is on the device; en-ru-uk is listed and must be asked for once tinylid is sure of Russian.
        var packs: [TinyASRPack: URL] = [:]
        packs[TestResources.pack("en-es-it-pt")] = TestResources.modelURL("en-es-it-pt.tzf")
        let store = DictationModelStore(locations: DictationModelStore.Locations(languageIdentifier: TestResources.tinylidModelURL, voiceActivity: TestResources.voiceActivityModelURL, packs: packs), maximumPacks: 2)
        // The download never ends here: asked for once while it runs.
        let engine = self.makeEngine(audio: audio, packs: ["en-es-it-pt", "en-ru-uk"], store: store, prepare: { need, _ in
            lock.lock()
            asked.append(need)
            lock.unlock()
        })
        engine.flushForTesting()
        lock.lock()
        let needs = asked
        lock.unlock()
        XCTAssertEqual(needs.filter { $0 == .recognizer(TestResources.pack("en-ru-uk")) }.count, 1)
        engine.stop()
    }

    func testStopEndsEverything() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-talk.wav"), as: 1)
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"])
        engine.start()
        Thread.sleep(forTimeInterval: 0.5)
        engine.stop()
        let drains = audio.drains
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(audio.drains, drains)
    }

    func testNoTextReachesTheLog() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-talk.wav"), as: 11)
        let log = Log()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], log: log)
        engine.flushForTesting()
        // Any three words in a row of a caption (a single word may also be the log's own: "speaker", "closed").
        var phrases = Set<String>()
        for caption in engine.captionsForTesting where caption.key == 11 {
            let words = caption.finalized.lowercased().split(separator: " ").map(String.init)
            if words.count >= 3 {
                for index in 0 ... words.count - 3 {
                    phrases.insert(words[index ..< index + 3].joined(separator: " "))
                }
            }
        }
        XCTAssertFalse(phrases.isEmpty)
        XCTAssertFalse(log.all.isEmpty)
        for line in log.all {
            let lowered = line.lowercased()
            for phrase in phrases {
                XCTAssertFalse(lowered.contains(phrase), "a caption's words in the log")
            }
        }
        engine.stop()
    }

    // MARK: - A speaker's audio that stops

    /// The tap writes nothing for a muted microphone, or for a channel the custom engine removed: the speaker's caption
    /// still ends and their session closes, as after silence.
    func testASpeakerWhoseAudioStopsIsFinishedAndClosed() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-short.wav"), as: 4)
        let log = Log()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], clock: audio.clock, log: log)
        engine.flushForTesting(untilClosed: true, timeout: 60.0)
        let captions = engine.captionsForTesting.filter { $0.key == 4 }
        XCTAssertFalse(captions.isEmpty)
        XCTAssertTrue(captions.allSatisfy(\.isFinished))
        XCTAssertEqual(log.all.filter { $0.contains("speaker 4 closed") }.count, 1)
        engine.stop()
    }

    /// Muted for 2.5 s mid-talk (nothing of them drained, as Android skips a muted microphone): the speech after it is
    /// captioned in the same session, and everything is finished when it closes.
    func testAMutedSpeakerGoesOnInTheSameSession() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-short.wav"), as: 0)
        audio.mute(0, seconds: 2.5)
        audio.play(TestResources.clip("en.wav"), as: 0)
        let log = Log()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], userLanguage: "en", clock: audio.clock, log: log)
        engine.flushForTesting(untilClosed: true, timeout: 60.0)
        let captions = engine.captionsForTesting.filter { $0.key == 0 }
        let text = CallCaptionsEngineTests.text(of: captions, key: 0)
        XCTAssertTrue(text.contains("Hello"))
        XCTAssertTrue(text.contains("London"))
        XCTAssertTrue(captions.allSatisfy(\.isFinished))
        print("captions of the muted speaker: \(captions.count)")
        XCTAssertEqual(log.all.filter { $0.contains("speaker 0 opened") }.count, 1)
        XCTAssertEqual(log.all.filter { $0.contains("speaker 0 closed") }.count, 1)
        engine.stop()
    }

    /// A pack that never comes: the session still closes after the silence.
    func testASpeakerWithNoPackStillCloses() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-short.wav"), as: 6)
        let log = Log()
        let store = CallCaptionsEngineTests.store(present: [])
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], store: store, prepare: { _, _ in }, clock: audio.clock, log: log)
        engine.flushForTesting(untilClosed: true, timeout: 60.0)
        XCTAssertEqual(log.all.filter { $0.contains("speaker 6 closed") }.count, 1)
        engine.stop()
    }

    // MARK: - Languages

    /// tinylid hears the session's speech only (`SpeechTrim`, as dictation, messages and Android's captions do): 4 s of
    /// room noise mid-session are not in what it hears. Never sure here, so it is asked every 0.5 s of audio to the end.
    func testTinyLIDHearsOnlyTheSpeech() {
        let audio = TestCallAudio()
        let ru = TestResources.clip("ru.wav")
        let played = ru + CallCaptionsEngineTests.silence(seconds: 4.0) + ru
        audio.play(played, as: 9)
        let identifier = FakeIdentifier(scores: ["ru": 0.40, "uk": 0.30, "en": 0.30])
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], identifier: identifier, clock: audio.clock)
        engine.flushForTesting()
        engine.stop()
        let heard = identifier.heard
        let kept = SpeechTrim.keptRanges(of: played).reduce(0) { $0 + $1.count }
        print("tinylid heard \(heard.map { String(format: "%.2f", Double($0) / 16000.0) }) s; the clip keeps \(String(format: "%.2f", Double(kept) / 16000.0)) s of \(String(format: "%.2f", Double(played.count) / 16000.0)) s")
        XCTAssertGreaterThan(heard.count, 5)
        // The noise is left out (its margins aside): the last calls hear about the clip's speech, not the 4 s between.
        XCTAssertLessThan(heard.max() ?? 0, played.count - 3 * 16000)
        XCTAssertGreaterThan(heard.max() ?? 0, kept - 16000)
    }

    /// Each verdict is judged after as much speech as tinylid heard (the bars' clock, Android's `speechMs`), not the
    /// chunks loud enough to open a session.
    func testAVerdictCountsTheSpeechTinyLIDHeard() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru-talk.wav").prefix(20 * 16000).map { $0 }, as: 9)
        let identifier = FakeIdentifier(scores: ["ru": 0.80, "uk": 0.20])
        let log = Log()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], identifier: identifier, clock: audio.clock, log: log)
        engine.flushForTesting()
        engine.stop()
        let heard = identifier.heard.map { String(format: "%.1f", Double($0) / 16000.0) }
        let counted = log.all.filter { $0.contains("speaker 9 verdict") }.compactMap { line -> String? in
            guard let after = line.range(of: " after ") else {
                return nil
            }
            return line[after.upperBound...].components(separatedBy: " ").first
        }
        print("tinylid heard \(heard) s; the verdicts counted \(counted) s")
        XCTAssertFalse(heard.isEmpty)
        XCTAssertEqual(counted, heard)
        // ru 0.80 is unsure under 2 s of speech (0.85) and sure from 2 s (0.75).
        XCTAssertTrue(log.all.contains(where: { $0.contains("verdict ru 0.80 sure") }))
    }

    /// A sure language no pack writes is not theirs (Android's `routeForCaptions` null: stay): it isn't rated, so a
    /// sure verdict for their real language needs no switch bar, and tinylid hears them again 0.5 s later as after an
    /// unsure verdict. (pt.wav reads sk 0.86 sure at 1.9 s.)
    func testASureLanguageNoPackWritesIsIgnored() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru-talk.wav").prefix(12 * 16000).map { $0 }, as: 9)
        let identifier = FakeIdentifier(answers: [["sk": 0.95, "ru": 0.05], ["ru": 0.78, "uk": 0.22]])
        let log = Log()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], identifier: identifier, clock: audio.clock, log: log)
        engine.flushForTesting()
        engine.stop()
        let heard = identifier.heard.map { String(format: "%.1f", Double($0) / 16000.0) }
        print("tinylid heard \(heard) s; \(log.all.filter { $0.contains("verdict") || $0.contains(" on ") })")
        // ru 0.78 is sure at 2 s (0.75) unless sk were their language (0.80 to leave it).
        XCTAssertTrue(log.all.contains(where: { $0.contains("speaker 9 on ru") }))
        XCTAssertFalse(log.all.contains(where: { $0.contains("verdict sk") && $0.contains(" sure") && !$0.contains("no pack") }))
        // Checked again before the 2 s checkpoint.
        XCTAssertGreaterThanOrEqual(identifier.heard.count, 3)
        if identifier.heard.count >= 2 {
            XCTAssertLessThan(identifier.heard[1], 2 * 16000)
        }
    }

    // MARK: - A speaker's language from before

    /// The speaker lines of the log, in order: a stream's route ("on ru") and what was remembered.
    private static func routes(_ log: Log, key: UInt32) -> [String] {
        return log.all.compactMap { line -> String? in
            guard let range = line.range(of: "speaker \(key) on ") else {
                return nil
            }
            return line[range.upperBound...].components(separatedBy: " ").first
        }
    }

    /// Who they are brings their language from an earlier session or call: their speech starts in it (no stream in the
    /// call's language first, no replay), on the real models too.
    func testARememberedLanguageStartsTheirSpeech() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru.wav"), as: 9)
        let log = Log()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], clock: audio.clock, log: log, remembered: { key in
            return key == 9 ? "ru" : nil
        })
        engine.flushForTesting()
        let captions = engine.captionsForTesting.filter { $0.key == 9 }
        engine.stop()
        XCTAssertEqual(CallCaptionsEngineTests.routes(log, key: 9), ["ru"])
        XCTAssertTrue(log.all.contains("captions: speaker 9 remembered in ru"))
        XCTAssertEqual(captions.first?.language, "ru")
        XCTAssertTrue(CallCaptionsEngineTests.hasCyrillic(CallCaptionsEngineTests.text(of: captions, key: 9)))
    }

    /// A remembered language holds against one misheard second (ru-talk's first second reads uk 0.92 sure): it counts
    /// as 6 s of their speech, so a rival needs 1.5 s of sure speech. The rival is never reported.
    func testARememberedLanguageHoldsAgainstOneMisheardSecond() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru-talk.wav").prefix(12 * 16000).map { $0 }, as: 9)
        let identifier = FakeIdentifier(answers: [["uk": 0.92, "ru": 0.08], ["ru": 0.59, "uk": 0.41], ["ru": 0.84, "uk": 0.16]])
        let log = Log()
        let found = Recorded<String>()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], identifier: identifier, clock: audio.clock, log: log, remembered: { _ in
            return "ru"
        }, found: found)
        engine.flushForTesting()
        engine.stop()
        print("routes \(CallCaptionsEngineTests.routes(log, key: 9)), found \(found.all)")
        XCTAssertEqual(CallCaptionsEngineTests.routes(log, key: 9), ["ru"])
        XCTAssertFalse(found.all.contains("9 uk"))
        XCTAssertTrue(found.all.contains("9 ru"))
    }

    /// One that is wrong this time gives way to two sure verdicts for another language (1 s, then 2 s of speech), and
    /// that one is reported.
    func testAWrongRememberedLanguageGivesWay() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru-talk.wav").prefix(12 * 16000).map { $0 }, as: 9)
        let identifier = FakeIdentifier(answers: [["ru": 0.92, "uk": 0.08], ["ru": 0.90, "uk": 0.10]])
        let log = Log()
        let found = Recorded<String>()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], identifier: identifier, clock: audio.clock, log: log, remembered: { _ in
            return "en"
        }, found: found)
        engine.flushForTesting()
        engine.stop()
        let verdicts = log.all.filter { $0.contains("speaker 9 verdict") || $0.contains("speaker 9 on ") }
        print("\(verdicts), found \(found.all)")
        XCTAssertEqual(CallCaptionsEngineTests.routes(log, key: 9), ["en", "ru"])
        // The switch follows the second sure verdict, not the first.
        let switchIndex = verdicts.firstIndex(where: { $0.contains("speaker 9 on ru") }) ?? 0
        XCTAssertEqual(verdicts[..<switchIndex].filter { $0.contains("verdict ru") }.count, 2)
        XCTAssertEqual(found.all.first, "9 ru")
    }

    /// Who a speaker is may be known only after they began (the call learns an SSRC's peer later): their stream then
    /// moves to the remembered language, the sentence replayed.
    func testALanguageRememberedLateMovesTheirStream() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru-talk.wav").prefix(8 * 16000).map { $0 }, as: 9)
        let identifier = FakeIdentifier(scores: ["ru": 0.40, "uk": 0.30, "en": 0.30])
        let log = Log()
        let asked = Recorded<UInt32>()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], identifier: identifier, clock: audio.clock, log: log, remembered: { key in
            asked.add(key)
            return asked.all.count > 40 ? "ru" : nil
        })
        engine.flushForTesting()
        engine.stop()
        XCTAssertEqual(CallCaptionsEngineTests.routes(log, key: 9), ["en", "ru"])
        XCTAssertTrue(log.all.contains(where: { $0.contains("speaker 9 on ru") && $0.contains("sentence replayed") }))
    }

    /// The user's own speech (key 0) starts in what captions remembered of them before their last dictation language.
    func testTheUsersRememberedLanguageComesBeforeTheirDictationLanguage() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru.wav"), as: 0)
        let identifier = FakeIdentifier(scores: ["ru": 0.40, "uk": 0.30, "en": 0.30])
        let log = Log()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], userLanguage: "en", identifier: identifier, clock: audio.clock, log: log, remembered: { key in
            return key == 0 ? "ru" : nil
        })
        engine.flushForTesting()
        engine.stop()
        XCTAssertEqual(CallCaptionsEngineTests.routes(log, key: 0), ["ru"])
    }

    /// What one session found, the next starts in (captions stop whenever the call screen hides or the app leaves the
    /// front: a new engine each time).
    func testTheNextSessionStartsInTheLanguageFound() {
        let memory = Recorded<String>()
        let first = TestCallAudio()
        first.play(TestResources.clip("ru.wav"), as: 9)
        let firstLog = Log()
        let firstEngine = self.makeEngine(audio: first, packs: ["en-ru-uk"], clock: first.clock, log: firstLog, found: memory)
        firstEngine.flushForTesting()
        firstEngine.stop()
        XCTAssertEqual(CallCaptionsEngineTests.routes(firstLog, key: 9), ["en", "ru"])
        XCTAssertEqual(memory.all.last, "9 ru")

        let second = TestCallAudio()
        second.play(TestResources.clip("ru.wav"), as: 9)
        let secondLog = Log()
        let secondEngine = self.makeEngine(audio: second, packs: ["en-ru-uk"], clock: second.clock, log: secondLog, remembered: { key in
            return memory.all.last(where: { $0.hasPrefix("\(key) ") }).map { String($0.dropFirst("\(key) ".count)) }
        })
        secondEngine.flushForTesting()
        secondEngine.stop()
        XCTAssertEqual(CallCaptionsEngineTests.routes(secondLog, key: 9), ["ru"])
    }

    // MARK: - The user's languages

    /// Someone captions know nothing of starts in the user's language (Android's call route: the user's languages),
    /// not in the first language of the first pack here (en-ru-uk's English).
    func testSomeoneUnknownStartsInTheUsersLanguage() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru.wav"), as: 9)
        let identifier = FakeIdentifier(scores: ["ru": 0.40, "uk": 0.30, "en": 0.30])
        let log = Log()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], identifier: identifier, clock: audio.clock, log: log, startLanguages: ["ru", "en"])
        engine.flushForTesting()
        engine.stop()
        XCTAssertEqual(CallCaptionsEngineTests.routes(log, key: 9), ["ru"])
    }

    /// With a pack here, the user's first language whose pack is here: none downloads for a language nobody may speak.
    func testTheUsersLanguagesStartOnlyOnAPackHere() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-short.wav"), as: 9)
        let identifier = FakeIdentifier(scores: ["ru": 0.40, "pt": 0.30, "en": 0.30])
        let asked = Recorded<CallCaptionsEngine.Need>()
        let log = Log()
        let store = CallCaptionsEngineTests.store(present: ["en-es-it-pt"])
        let engine = self.makeEngine(audio: audio, packs: ["en-es-it-pt", "en-ru-uk"], store: store, identifier: identifier, prepare: { need, completion in
            asked.add(need)
            completion(false)
        }, clock: audio.clock, log: log, startLanguages: ["ru", "pt"])
        engine.flushForTesting()
        engine.stop()
        // Not the pack's first language (es).
        XCTAssertEqual(CallCaptionsEngineTests.routes(log, key: 9), ["pt"])
        XCTAssertFalse(asked.all.contains(.recognizer(TestResources.pack("en-ru-uk"))))
    }

    /// With no pack here, the pack that downloads first is the user's language's, not the server's first.
    func testWithNoPackHereTheUsersLanguagesPackDownloads() {
        let audio = TestCallAudio()
        let asked = Recorded<CallCaptionsEngine.Need>()
        let store = CallCaptionsEngineTests.store(present: [])
        let engine = self.makeEngine(audio: audio, packs: ["en-es-it-pt", "en-ru-uk"], store: store, prepare: { need, completion in
            asked.add(need)
            completion(false)
        }, clock: audio.clock, startLanguages: ["ru"])
        engine.flushForTesting()
        engine.stop()
        XCTAssertEqual(asked.all, [.recognizer(TestResources.pack("en-ru-uk"))])
    }

    // MARK: - Downloads

    func testTheLanguageIdentifierIsAskedForWhenMissing() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-short.wav"), as: 1)
        let asked = Recorded<CallCaptionsEngine.Need>()
        let store = CallCaptionsEngineTests.store(present: ["en-ru-uk"], languageIdentifier: false)
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], store: store, prepare: { need, completion in
            asked.add(need)
            completion(false)
        }, clock: audio.clock)
        engine.flushForTesting(untilClosed: true, timeout: 60.0)
        XCTAssertEqual(asked.all.filter { $0 == .languageIdentifier }.count, 1)
        engine.stop()
    }

    /// The starting pack is asked for when the captions start, before anyone speaks; the status says it downloads until
    /// it is there.
    func testTheStatusIsDownloadingUntilTheStartingPackArrives() {
        let audio = TestCallAudio()
        let asked = Recorded<CallCaptionsEngine.Need>()
        let statuses = Recorded<CallCaptionsEngine.Status>()
        let held = HeldPack()
        let pack = TestResources.pack("en-ru-uk")
        let store = CallCaptionsEngineTests.store(present: [], held: held, heldPacks: ["en-ru-uk"])
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], store: store, prepare: { need, completion in
            asked.add(need)
            if need == .recognizer(pack) {
                held.hold(pack, completion: completion)
            } else {
                completion(false)
            }
        }, clock: audio.clock, statuses: statuses)
        engine.flushForTesting()
        self.runMainQueue()
        XCTAssertEqual(asked.all, [.recognizer(pack)])
        XCTAssertEqual(statuses.all.last, .downloading(percent: nil))
        held.arrive(pack)
        engine.flushForTesting()
        self.runMainQueue()
        XCTAssertEqual(statuses.all.last, .running)
        engine.stop()
    }

    /// Another speaker's pack downloading doesn't make the captions say they download: the call's own pack is here.
    func testASpeakersDownloadLeavesTheStatusRunning() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru.wav"), as: 7)
        let statuses = Recorded<CallCaptionsEngine.Status>()
        let asked = Recorded<CallCaptionsEngine.Need>()
        let store = CallCaptionsEngineTests.store(present: ["en-es-it-pt"])
        let engine = self.makeEngine(audio: audio, packs: ["en-es-it-pt", "en-ru-uk"], store: store, prepare: { need, _ in
            asked.add(need)
        }, statuses: statuses)
        engine.flushForTesting()
        self.runMainQueue()
        XCTAssertEqual(asked.all.filter { $0 == .recognizer(TestResources.pack("en-ru-uk")) }.count, 1)
        XCTAssertEqual(statuses.all.last, .running)
        engine.stop()
    }

    /// A speaker waiting for their language's pack moves to it as soon as it lands, with the sentence replayed, not at
    /// a verdict that may never come again (tinylid's checks end at 20 s of speech).
    func testASpeakerMovesToTheirPackWhenItArrives() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("ru-talk.wav"), as: 7)
        let held = HeldPack()
        let pack = TestResources.pack("en-ru-uk")
        let store = CallCaptionsEngineTests.store(present: ["en-es-it-pt"], held: held, heldPacks: ["en-ru-uk"])
        let log = Log()
        let engine = self.makeEngine(audio: audio, packs: ["en-es-it-pt", "en-ru-uk"], store: store, prepare: { need, completion in
            if need == .recognizer(pack) {
                held.hold(pack, completion: completion)
            } else {
                completion(false)
            }
        }, log: log)
        engine.flushForTesting()
        XCTAssertNotEqual(engine.captionsForTesting.last(where: { $0.key == 7 })?.language, "ru")
        held.arrive(pack)
        audio.play(TestResources.clip("ru.wav"), as: 7)
        engine.flushForTesting()
        XCTAssertTrue(log.all.contains(where: { $0.contains("speaker 7 on ru") && $0.contains("sentence replayed") }))
        let last = engine.captionsForTesting.last(where: { $0.key == 7 })
        XCTAssertEqual(last?.language, "ru")
        XCTAssertTrue(CallCaptionsEngineTests.hasCyrillic((last?.finalized ?? "") + (last?.volatile ?? "")))
        engine.stop()
    }

    /// A download that failed is not asked for again at every step: once while the speaker talks for 8 s, and the
    /// status says the captions can't run.
    func testAFailedPackIsNotAskedForAgainAtOnce() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-short.wav"), as: 1)
        let asked = Recorded<CallCaptionsEngine.Need>()
        let statuses = Recorded<CallCaptionsEngine.Status>()
        let store = CallCaptionsEngineTests.store(present: [])
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], store: store, prepare: { need, completion in
            asked.add(need)
            completion(false)
        }, clock: audio.clock, statuses: statuses)
        engine.flushForTesting(untilClosed: true, timeout: 60.0)
        self.runMainQueue()
        XCTAssertEqual(asked.all.filter { $0 == .recognizer(TestResources.pack("en-ru-uk")) }.count, 1)
        XCTAssertEqual(statuses.all.last, .unavailable)
        engine.stop()
    }

    /// …and asked for again 30 s after it failed, when a speaker still needs it.
    func testAFailedPackIsAskedForAgainLater() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-talk.wav"), as: 1)
        let asked = Recorded<CallCaptionsEngine.Need>()
        let store = CallCaptionsEngineTests.store(present: [])
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], store: store, prepare: { need, completion in
            asked.add(need)
            completion(false)
        }, clock: audio.clock)
        engine.flushForTesting(untilClosed: true, timeout: 60.0)
        // 58 s of talk and 6 s of silence: at the start, after 30 s, and after 60 s if the session is still open.
        let asks = asked.all.filter { $0 == .recognizer(TestResources.pack("en-ru-uk")) }.count
        XCTAssertTrue((2 ... 3).contains(asks), "asked \(asks) times")
        engine.stop()
    }

    // MARK: - The log

    func testTheLogHasTheRealTimeFactorAndTheTapsCounts() {
        let audio = TestCallAudio()
        audio.play(TestResources.clip("en-short.wav"), as: 2)
        let log = Log()
        let engine = self.makeEngine(audio: audio, packs: ["en-ru-uk"], clock: audio.clock, tapStatistics: {
            return "rings claimed 3, frames dropped 0"
        }, log: log)
        engine.flushForTesting(untilClosed: true, timeout: 60.0)
        engine.stop()
        XCTAssertTrue(log.all.contains(where: { $0.contains("speaker 2 closed") && $0.contains("real-time factor") }))
        XCTAssertTrue(log.all.contains(where: { $0.contains("rings claimed 3") }))
    }
}
