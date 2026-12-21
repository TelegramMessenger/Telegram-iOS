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
    private func transcribe(_ samples: [Float], store: DictationModelStore? = nil, cancelAfterFirstUpdate: Bool = false, configure: (inout MessageTranscriber.Configuration) -> Void = { _ in }, prepare: ((MessageTranscriber.Need, (Double) -> Void) -> Bool)? = nil) -> Run {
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
        }, configuration: configuration, log: { line in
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
        self.wait(for: [done], timeout: 120.0)
        needsLock.lock()
        let asked = needs
        needsLock.unlock()
        return queue.sync {
            var result = run
            result.needs = asked
            return result
        }
    }

    // MARK: - Video captions: the route once, then pieces (the guide of 2026-11-24, §8.5)

    /// Without a verdict there is no route, unlike a message's starting one; an unsure or a sure verdict gives `decide`'s.
    func testIdentificationTakesNoRouteWithoutAVerdict() {
        let routing = MessageTranscriber.routing(packs: TestResources.allPacks, downloaded: Set(TestResources.allPacks))
        XCTAssertEqual(MessageTranscriber.identification(scores: nil, speechSeconds: 0.2, routing: routing, sureBar: 0.6), .noVerdict)
        XCTAssertEqual(MessageTranscriber.identification(scores: ["nospeech": 0.9], speechSeconds: 20.0, routing: routing, sureBar: 0.6), .noVerdict)
        XCTAssertNotNil(MessageTranscriber.decide(scores: nil, speechSeconds: 0.2, routing: routing, sureBar: 0.6).route)
        if case let .route(.pack(_, languages)) = MessageTranscriber.identification(scores: ["ru": 0.95, "en": 0.05], speechSeconds: 20.0, routing: routing, sureBar: 0.6) {
            XCTAssertEqual(languages, ["ru"])
        } else {
            XCTFail("no route for sure Russian")
        }
        XCTAssertEqual(MessageTranscriber.identification(scores: ["other": 0.95], speechSeconds: 20.0, routing: routing, sureBar: 0.6), .server(.otherLanguage("other")))
    }

    func testWholeWordsJoinPieces() {
        let words = [TinyASRWord(text: "a", start: 0.0, end: 0.1), TinyASRWord(text: "b", start: 0.1, end: 0.3, joinsPrevious: true), TinyASRWord(text: " ", start: 0.3, end: 0.4), TinyASRWord(text: "c", start: 0.5, end: 0.4)]
        XCTAssertEqual(TinyASRWord.wholeWords(words), [TinyASRWord(text: "ab", start: 0.0, end: 0.3), TinyASRWord(text: "c", start: 0.5, end: 0.5)])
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

    /// A long message decodes into one buffer sized from the file's length up front, not one that doubles as it grows
    /// (a 20-minute message is 73 MB of samples; growing, up to twice that sat in memory at once). 13 s: the converter's
    /// pieces (about 20,000 samples) make a doubled buffer overshoot there.
    func testTheDecoderSizesItsBufferFromTheFile() throws {
        let url = MessageTranscriberTests.temporaryURL("long.wav")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            // Written and closed (the file is finished when it goes) before it is read.
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000.0, channels: 1))
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000.0, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000 * 13))
            buffer.frameLength = 48000 * 13
            let data = try XCTUnwrap(buffer.floatChannelData?[0])
            for i in 0 ..< 48000 * 13 {
                data[i] = 0.5 * sin(2.0 * Float.pi * 440.0 * Float(i) / 48000.0)
            }
            try file.write(from: buffer)
        }
        let samples = try XCTUnwrap(MessageAudioDecoder.decode(url: url))
        XCTAssertEqual(Double(samples.count), 208000.0, accuracy: 2080.0)
        // The reserve is the file's length and one converter piece for the tail (about 20,000 samples), not a doubling
        // (327,672 here before).
        XCTAssertLessThan(samples.capacity, samples.count + 32000, "capacity \(samples.capacity) for \(samples.count)")
    }

    /// A voice message's Opus as FFmpeg decodes it (48 kHz mono 16-bit), resampled in memory: the samples the file
    /// decoder makes of the same audio, without `convertOpusToAAC`'s AAC file between (~300 ms of a 95 s message's 400 on
    /// the Duo, 2026-12-03).
    func testDecoderReadsPCMFromMemoryAsFromAFile() throws {
        let rate = 48000
        var pcm = [Int16](repeating: 0, count: rate)
        for i in 0 ..< rate {
            pcm[i] = Int16((0.5 * sin(2.0 * Double.pi * 440.0 * Double(i) / Double(rate)) * 32767.0).rounded())
        }
        let data = pcm.withUnsafeBufferPointer { Data(buffer: $0) }
        let url = MessageTranscriberTests.temporaryURL("pcm.wav")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate), channels: 1, interleaved: false))
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Double(rate), AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatInt16, interleaved: false)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)))
            buffer.frameLength = AVAudioFrameCount(rate)
            let channel = try XCTUnwrap(buffer.int16ChannelData?[0])
            for i in 0 ..< rate {
                channel[i] = pcm[i]
            }
            try file.write(from: buffer)
        }
        let fromFile = try XCTUnwrap(MessageAudioDecoder.decode(url: url))
        let fromMemory = try XCTUnwrap(MessageAudioDecoder.decode(pcm16: data, sampleRate: Double(rate)))
        XCTAssertEqual(Double(fromMemory.count), 16000.0, accuracy: 160.0)
        XCTAssertEqual(TestResources.rmsDecibels(fromMemory), -9.03, accuracy: 1.0)
        XCTAssertEqual(fromMemory.count, fromFile.count)
        let largest = zip(fromMemory, fromFile).map { abs($0 - $1) }.max() ?? 1.0
        XCTAssertLessThan(largest, 0.001)
    }

    /// At the tap, before the audio is decoded: the starting route's pack loads (the verdict waited for it before, then
    /// loaded it: ~110 ms of a cold run on the iPhone Duo, 2026-12-03).
    func testLoadAheadLoadsTheStartingPackBeforeTheAudio() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let routing = SpeechRouting(packs: TestResources.allPacks, downloaded: Set(TestResources.allPacks), candidates: [], systemLanguages: [], siblingRule: false)
        guard case let .pack(pack, _)? = routing.startingRoute() else {
            return XCTFail("no starting pack")
        }
        let transcriber = MessageTranscriber(store: store, routing: { routing }, prepare: { _, _ in true })
        XCTAssertTrue(store.loadedPacks.isEmpty)
        transcriber.loadAhead()
        // tinylid's queue is serial: this answers after its load; `loadedPacks` waits for the pack queue's.
        let drained = self.expectation(description: "drained")
        store.languageIdentifier { _ in
            drained.fulfill()
        }
        self.wait(for: [drained], timeout: 60.0)
        XCTAssertEqual(store.loadedPacks, [pack])
    }

    // MARK: - tinylid's host classifier (the GPU)

    /// Probabilities with `top` and `second` placed among 60 classes (any order), the rest spread over the others.
    private static func verdict(top: Float, second: Float) -> [Float] {
        var probabilities = [Float](repeating: max(0.0, (1.0 - top - second) / 58.0), count: 60)
        probabilities[7] = top
        probabilities[3] = second
        return probabilities
    }

    /// Only a clear-cut answer comes from the GPU: its top class at least `sureBar` + 0.02 and leading the second by at
    /// least 0.04; anything else is classified again on the CPU, so the route never depends on the GPU.
    func testTheGuardTakesOnlyClearCutVerdicts() {
        XCTAssertTrue(MessageTranscriber.acceptsHostVerdict(MessageTranscriberTests.verdict(top: 0.62, second: 0.20), sureBar: 0.60))
        XCTAssertTrue(MessageTranscriber.acceptsHostVerdict(MessageTranscriberTests.verdict(top: 0.90, second: 0.05), sureBar: 0.60))
        XCTAssertFalse(MessageTranscriber.acceptsHostVerdict(MessageTranscriberTests.verdict(top: 0.61, second: 0.10), sureBar: 0.60))
        XCTAssertFalse(MessageTranscriber.acceptsHostVerdict(MessageTranscriberTests.verdict(top: 0.62, second: 0.59), sureBar: 0.60))
        XCTAssertFalse(MessageTranscriber.acceptsHostVerdict(MessageTranscriberTests.verdict(top: 0.40, second: 0.30), sureBar: 0.60))
    }

    func testAMessagesVerdictComesFromTheHostWhenClearCut() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let maker = CountingClassifierMaker(answer: CountingClassifier.answer("ru", share: 0.95))
        store.languageClassifierMaker = maker.make
        let run = self.transcribe(TestResources.clip("ru.wav"), store: store, configure: { $0.languageClassifier = .host })
        guard case let .transcribed(language, _, _)? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertEqual(language, "ru")
        XCTAssertEqual(maker.made.count, 1)
        XCTAssertEqual(maker.made.first?.calls, 1)
        XCTAssertTrue(run.logs.contains(where: { $0.hasPrefix("tinylid: ") && $0.hasSuffix(", gpu") }), "\(run.logs)")
        XCTAssertTrue(run.logs.contains(where: { $0.contains("route en-ru-uk [ru]") }), "\(run.logs)")
    }

    func testAHostThatRefusesLeavesTheSameWords() throws {
        let plain = self.transcribe(TestResources.clip("ru.wav"))
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let maker = CountingClassifierMaker(answer: { _ in nil })
        store.languageClassifierMaker = maker.make
        let refused = self.transcribe(TestResources.clip("ru.wav"), store: store, configure: { $0.languageClassifier = .host })
        guard case let .transcribed(_, plainText, _)? = plain.outcome, case let .transcribed(_, refusedText, _)? = refused.outcome else {
            return XCTFail("\(String(describing: plain.outcome)) \(String(describing: refused.outcome))")
        }
        XCTAssertEqual(refusedText, plainText)
        XCTAssertEqual(maker.made.first?.calls, 1)
        XCTAssertTrue(refused.logs.contains(where: { $0.hasPrefix("tinylid: ") && $0.contains(", cpu (") }), "\(refused.logs)")
    }

    /// At the tap, with the GPU asked for: the classifier is made with tinylid, while the audio still decodes.
    func testLoadAheadMakesTheLanguageClassifier() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let maker = CountingClassifierMaker(answer: { _ in nil })
        store.languageClassifierMaker = maker.make
        var configuration = MessageTranscriber.Configuration()
        configuration.languageClassifier = .host
        let routing = SpeechRouting(packs: TestResources.allPacks, downloaded: Set(TestResources.allPacks), candidates: [], systemLanguages: [], siblingRule: false)
        let transcriber = MessageTranscriber(store: store, routing: { routing }, prepare: { _, _ in true }, configuration: configuration)
        transcriber.loadAhead()
        let drained = self.expectation(description: "drained")
        store.languageIdentifier { _ in
            drained.fulfill()
        }
        self.wait(for: [drained], timeout: 60.0)
        XCTAssertEqual(maker.made.count, 1)
    }

    /// The GPU's classifier and the starting pack's encoder are made as `loadAhead` returns, so they build beside the
    /// models' loads (a shader-cache miss compiles the pipelines for ~250 ms on an A18 Pro).
    func testLoadAheadStartsTheHostBuildsAtOnce() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let classifiers = CountingClassifierMaker(answer: { _ in nil })
        let encoders = CountingEncoderMaker()
        store.languageClassifierMaker = classifiers.make
        store.hostEncoderMaker = encoders.make
        var configuration = MessageTranscriber.Configuration()
        configuration.languageClassifier = .host
        configuration.encoder = .host
        let routing = SpeechRouting(packs: TestResources.allPacks, downloaded: Set(TestResources.allPacks), candidates: [], systemLanguages: [], siblingRule: false)
        let transcriber = MessageTranscriber(store: store, routing: { routing }, prepare: { _, _ in true }, configuration: configuration)
        transcriber.loadAhead()
        XCTAssertEqual(classifiers.made.count, 1)
        XCTAssertEqual(encoders.made.count, 1)
    }

    /// A message's speech flags (the VAD) are made beside tinylid (`Configuration.speechAhead`, the default), not at the
    /// pass's start: the same words and times either way.
    func testTheSpeechFlagsMadeBesideTinylidWriteTheSameText() {
        let clip = TestResources.clip("ru-talk.wav")
        let ahead = self.transcribe(clip)
        let after = self.transcribe(clip, configure: { $0.speechAhead = false })
        guard case let .transcribed(language, text, words)? = ahead.outcome else {
            return XCTFail("\(String(describing: ahead.outcome)) \(ahead.logs)")
        }
        XCTAssertEqual(language, "ru")
        XCTAssertEqual(after.outcome, .transcribed(language: language, text: text, words: words))
        XCTAssertTrue(ahead.logs.contains(where: { $0.hasPrefix("speech flags: ") && $0.contains("beside tinylid") }), "\(ahead.logs)")
        XCTAssertFalse(after.logs.contains(where: { $0.hasPrefix("speech flags: ") }), "\(after.logs)")
    }

    /// A message's pass begins on the starting pack's encoder (made at the tap) as its audio arrives, so the encoder
    /// prepares its scratch while tinylid runs; that early pass ends with the transcription, the file's own inside it.
    func testThePassBeginsOnTheStartingEncoderAsTheAudioArrives() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let encoders = CountingEncoderMaker()
        store.hostEncoderMaker = encoders.make
        var configuration = MessageTranscriber.Configuration()
        configuration.encoder = .host
        configuration.beam = 4
        let routing = SpeechRouting(packs: TestResources.allPacks, downloaded: Set(TestResources.allPacks), candidates: [], systemLanguages: [], siblingRule: false)
        let transcriber = MessageTranscriber(store: store, routing: { routing }, prepare: { _, _ in true }, configuration: configuration)
        transcriber.loadAhead()
        let encoder = try XCTUnwrap(encoders.made.first)
        let done = self.expectation(description: "done")
        var outcome: MessageTranscriber.Outcome?
        transcriber.transcribe(TestResources.clip("ru.wav"), callbackQueue: DispatchQueue(label: "test"), downloadProgress: { _ in }, update: { _ in }, completion: {
            outcome = $0
            done.fulfill()
        })
        self.wait(for: [done], timeout: 60.0)
        guard case .transcribed? = outcome else {
            return XCTFail("\(String(describing: outcome))")
        }
        XCTAssertEqual(encoders.made.count, 1, "the encoder made at the tap")
        XCTAssertEqual(encoder.passes, 2, "the early pass and the file's")
        XCTAssertEqual(encoder.ends, 2, "both ended")
    }

    func testDecoderFailsOnPCMThatIsEmpty() {
        XCTAssertNil(MessageAudioDecoder.decode(pcm16: Data(), sampleRate: 48000.0))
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

    /// Two messages on one pack: one encoder, made for the loaded file at the first pass, serves both; each pass logs
    /// its line.
    func testAFilePassUsesThePacksEncoder() throws {
        let maker = CountingEncoderMaker()
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        store.hostEncoderMaker = maker.make
        var plain: MessageTranscriber.Outcome?
        for i in 0 ..< 2 {
            let run = self.transcribe(TestResources.clip("ru.wav"), store: store, configure: { $0.encoder = .host })
            guard case .transcribed? = run.outcome else {
                return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
            }
            XCTAssertTrue(run.logs.contains(where: { $0.hasPrefix("counting encoder:") }), "\(i): \(run.logs)")
            plain = run.outcome
        }
        XCTAssertEqual(maker.made.count, 1)
        // each file's pass, and the second transcription's early one (the encoder was made by then: it begins as the
        // audio arrives), every one ended
        XCTAssertEqual(maker.made.first?.passes, 3)
        XCTAssertEqual(maker.made.first?.ends, 3)
        XCTAssertGreaterThan(maker.made.first?.calls ?? 0, 0)
        // an encoder that declines every call leaves the words as tinyasr's own
        XCTAssertEqual(self.transcribe(TestResources.clip("ru.wav"), store: store).outcome, plain)
        XCTAssertEqual(maker.made.first?.passes, 3, "not asked for without the host encoder")
    }

    /// Asked for an encoder with no maker: the words as today, and the pass says why it ran on tinyasr's own.
    func testWithoutAMakerTheWordsAreAsToday() {
        let asked = self.transcribe(TestResources.clip("en.wav"), configure: { $0.encoder = .host })
        let plain = self.transcribe(TestResources.clip("en.wav"))
        XCTAssertNotNil(asked.outcome)
        XCTAssertEqual(asked.outcome, plain.outcome)
        XCTAssertTrue(asked.logs.contains("file pass: tinyasr's encoder (no host encoder for en-ru-uk)"), "\(asked.logs)")
    }

    /// Every pass says which encoder it ran on (the design's logging): tinyasr's own, with the app's reason.
    func testAPassOnTinyASRsOwnEncoderSaysWhy() {
        let run = self.transcribe(TestResources.clip("ru.wav"), configure: { $0.encoder = .own(reason: "the killswitch") })
        guard case .transcribed? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertTrue(run.logs.contains("file pass: tinyasr's encoder (the killswitch)"), "\(run.logs)")
    }

    /// A message cancelled mid-pass still logs its encoder's line (the pass ends as the file goes).
    func testACancelledPassLogsItsEncoderLine() {
        let maker = CountingEncoderMaker()
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        store.hostEncoderMaker = maker.make
        let run = self.transcribe(TestResources.clip("ru-talk.wav"), store: store, cancelAfterFirstUpdate: true, configure: { $0.encoder = .host; $0.updateInterval = 0 })
        XCTAssertEqual(run.outcome, .cancelled)
        XCTAssertTrue(run.logs.contains(where: { $0.hasPrefix("counting encoder:") }), "\(run.logs)")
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

    /// Arabic, which no pack of these five writes: tinylid `dc720ee` names it (v12 heard `other`).
    func testArabicMessageGoesToTheServer() {
        let run = self.transcribe(TestResources.clip("ar.wav"))
        XCTAssertEqual(run.outcome, .server(.otherLanguage("ar")), "\(run.logs)")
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

    /// tinylid unsure between ru and uk: `routeAmong`'s pack with its most likely language alone, ru, goes to tinyasr (one
    /// language per tinyasr file since 2026-11-24; before, both, and tinyasr kept the surest).
    func testUnsureUsesRouteAmong() {
        let run = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["ru": 0.45, "uk": 0.40, "en": 0.05] }
        })
        XCTAssertTrue(run.logs.contains(where: { $0.contains("route en-ru-uk [ru]") }), "\(run.logs)")
        guard case let .transcribed(language, text, _)? = run.outcome else {
            return XCTFail("\(String(describing: run.outcome)) \(run.logs)")
        }
        XCTAssertEqual(language, "ru")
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

    /// The guide of 2026-11-24, §8.3, replacing review I3 (made under the 2026-11-17 guide: `other` on top was unknown at
    /// any share): `other` on top is an unknown language only at 0.60; under it the verdict is unsure, and `routeAmong`
    /// takes the most likely language a model has.
    func testOtherOnTopUnderTheBarIsUnsure() {
        let run = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["other": 0.55, "fa": 0.20, "ru": 0.25] }
        })
        guard case let .transcribed(language, text, _)? = run.outcome else {
            XCTFail("\(String(describing: run.outcome)) \(run.logs)")
            return
        }
        XCTAssertEqual(language, "ru")
        XCTAssertFalse(text.isEmpty)
        let sure = self.transcribe(TestResources.clip("ru.wav"), configure: { configuration in
            configuration.identify = { _ in ["other": 0.65, "ru": 0.35] }
        })
        XCTAssertEqual(sure.outcome, .server(.otherLanguage("other")), "\(sure.logs)")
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

    // MARK: - The route

    private let enru = TinyASRPack(name: "en-ru-uk", languages: ["en", "ru", "uk"])
    private let esitpt = TinyASRPack(name: "en-es-it-pt", languages: ["es", "it", "pt"])

    private func decide(_ scores: [String: Double]?, speech: Double = 5.0) -> MessageTranscriber.Route {
        let routing = SpeechRouting(packs: [self.enru, self.esitpt], downloaded: [], candidates: ["en", "ru"], systemLanguages: [], siblingRule: false)
        return MessageTranscriber.decide(scores: scores, speechSeconds: speech, routing: routing, sureBar: 0.60)
    }

    /// Sure → `routeFor`; unsure → `routeAmong` (its pack's most likely language alone since 2026-11-24); no verdict →
    /// the default route; `other` on top, or a language no pack writes → the server.
    func testTheRoute() {
        XCTAssertEqual(self.decide(["ru": 0.9, "en": 0.1]), MessageTranscriber.Route(route: .pack(self.enru, languages: ["ru"]), server: nil))
        XCTAssertEqual(self.decide(["ru": 0.45, "uk": 0.40, "en": 0.15]), MessageTranscriber.Route(route: .pack(self.enru, languages: ["ru"]), server: nil))
        XCTAssertEqual(self.decide(["de": 0.9, "en": 0.1]), MessageTranscriber.Route(route: nil, server: .otherLanguage("de")))
        XCTAssertEqual(self.decide(["other": 0.9, "en": 0.1]), MessageTranscriber.Route(route: nil, server: .otherLanguage("other")))
        XCTAssertEqual(self.decide(nil), MessageTranscriber.Route(route: .pack(self.enru, languages: ["en"]), server: nil))
    }

    /// The guide of 2026-11-24, §8.3: a message is someone else's speech, so its routing has no candidates (never the
    /// keyboard's; the server's chat languages aren't asked, as on Android): with no verdict it starts on the first
    /// downloaded model, else the first listed, in its first language.
    func testAMessageStartsOnTheFirstDownloadedModel() {
        let downloaded = MessageTranscriber.routing(packs: [self.enru, self.esitpt], downloaded: [self.esitpt])
        XCTAssertEqual(downloaded.candidates, [])
        XCTAssertFalse(downloaded.siblingRule)
        XCTAssertEqual(MessageTranscriber.decide(scores: nil, speechSeconds: 5.0, routing: downloaded, sureBar: 0.60), MessageTranscriber.Route(route: .pack(self.esitpt, languages: ["es"]), server: nil))
        let none = MessageTranscriber.routing(packs: [self.enru, self.esitpt], downloaded: [])
        XCTAssertEqual(MessageTranscriber.decide(scores: nil, speechSeconds: 5.0, routing: none, sureBar: 0.60), MessageTranscriber.Route(route: .pack(self.enru, languages: ["en"]), server: nil))
    }

    /// §8.3: `other` on top is an unknown language only when sure (60%); under that the verdict is unsure (`routeAmong`,
    /// as any other); `nospeech` on top takes the starting route. Before, `other` on top was unknown at any share.
    func testOtherUnderTheBarIsUnsure() {
        // As the app routes a message (no candidates): with en-ru-uk on the device (the review of phase 4, finding 5: the
        // test's own candidates made it pass).
        let downloaded = MessageTranscriber.routing(packs: [self.enru, self.esitpt], downloaded: [self.enru])
        XCTAssertEqual(MessageTranscriber.decide(scores: ["other": 0.45, "ru": 0.35, "en": 0.20], speechSeconds: 5.0, routing: downloaded, sureBar: 0.60), MessageTranscriber.Route(route: .pack(self.enru, languages: ["ru"]), server: nil))
        XCTAssertEqual(self.decide(["other": 0.65, "ru": 0.35]), MessageTranscriber.Route(route: nil, server: .otherLanguage("other")))
        XCTAssertEqual(self.decide(["nospeech": 0.70, "ru": 0.30]), MessageTranscriber.Route(route: .pack(self.enru, languages: ["en"]), server: nil))
    }

    /// The review of phase 4, finding 5: an unsure verdict with no model of it on the device isn't transcribed (§7.3,
    /// §8.3), and the reason doesn't name a language a listed model writes ("Russian can't be transcribed on this phone
    /// yet" was false): an unknown language ("other"). A language no model writes keeps its name.
    func testAnUnsureVerdictWithNoModelHereIsAnUnknownLanguage() {
        let routing = MessageTranscriber.routing(packs: [self.enru, self.esitpt], downloaded: [])
        XCTAssertEqual(MessageTranscriber.decide(scores: ["ru": 0.55, "uk": 0.40, "en": 0.05], speechSeconds: 5.0, routing: routing, sureBar: 0.60), MessageTranscriber.Route(route: nil, server: .otherLanguage("other")))
        XCTAssertEqual(MessageTranscriber.decide(scores: ["de": 0.50, "en": 0.30, "ru": 0.20], speechSeconds: 5.0, routing: routing, sureBar: 0.60), MessageTranscriber.Route(route: nil, server: .otherLanguage("de")))
    }
}
