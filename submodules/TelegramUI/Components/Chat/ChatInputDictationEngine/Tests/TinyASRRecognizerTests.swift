import Foundation
import XCTest
import ChatInputDictationEngine

/// tinyasr as a dictation recognizer on a route (the guide, §7.1): several languages, the audio in pieces of at most
/// 320 ms so a replay's text grows, and the full-context file pass a dictation's stop may run.
final class TinyASRRecognizerTests: XCTestCase {
    private final class Updates: @unchecked Sendable {
        let lock = NSLock()
        var texts: [String] = []
        var languages: [String] = []
        /// Each `consumed` report.
        var consumed: [Int] = []
    }

    private func make(_ languages: [String], updates: Updates, completed: @escaping () -> Void) throws -> DictationRecognizing {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let callbacks = DictationRecognizerCallbacks(queue: DispatchQueue(label: "TinyASRRecognizerTests"), update: { transcript in
            updates.lock.lock()
            updates.texts.append(transcript.text)
            updates.lock.unlock()
        }, completed: completed, failed: {}, languageChanged: { language in
            updates.lock.lock()
            updates.languages.append(language)
            updates.lock.unlock()
        }, consumed: { count in
            updates.lock.lock()
            updates.consumed.append(count)
            updates.lock.unlock()
        })
        let made = self.expectation(description: "made")
        var recognizer: DictationRecognizing?
        TinyASRRecognizer.make(languages: languages, pack: TestResources.pack("en-ru-uk"), store: store, beam: 4, callbacks: callbacks, completion: { result in
            if case let .success(value) = result {
                recognizer = value
            }
            made.fulfill()
        })
        self.wait(for: [made], timeout: 10.0)
        return try XCTUnwrap(recognizer)
    }

    /// One append of the whole clip, as a replay hands it over: the text grows over several updates.
    func testReplayUpdatesGrow() throws {
        let updates = Updates()
        let done = self.expectation(description: "completed")
        let recognizer = try self.make(["ru"], updates: updates, completed: {
            done.fulfill()
        })
        recognizer.append(TestResources.clip("ru-long.wav"))
        recognizer.finish()
        self.wait(for: [done], timeout: 60.0)
        updates.lock.lock()
        let texts = updates.texts
        updates.lock.unlock()
        XCTAssertGreaterThanOrEqual(texts.count, 5)
        // Growing: no update is shorter than the one before, give or take a word the full-context pass rewrites.
        for index in 1 ..< texts.count {
            XCTAssertGreaterThanOrEqual(texts[index].count + 12, texts[index - 1].count, "\(texts[index - 1]) → \(texts[index])")
        }
        XCTAssertFalse(texts.last?.isEmpty ?? true)
    }

    /// How far it has got, after every piece, whatever its text does: speech, then 3 s of silence (in which its text
    /// stops changing) are all reported, piece by piece, so a hand-over's catch-up can end in a silence.
    func testConsumptionIsReportedAfterEveryPieceThroughSilence() throws {
        let updates = Updates()
        let done = self.expectation(description: "completed")
        let recognizer = try self.make(["ru"], updates: updates, completed: {
            done.fulfill()
        })
        let speech = TestResources.clip("ru.wav")
        recognizer.append(speech)
        let silence = [Float](repeating: 0.0, count: 3 * 16000)
        var offset = 0
        while offset < silence.count {
            recognizer.append(Array(silence[offset ..< offset + 1600]))
            offset += 1600
        }
        recognizer.finish()
        self.wait(for: [done], timeout: 60.0)
        updates.lock.lock()
        let consumed = updates.consumed
        let texts = updates.texts
        updates.lock.unlock()
        XCTAssertEqual(consumed.last, speech.count + silence.count)
        XCTAssertEqual(consumed, consumed.sorted())
        // The 30 silent appends each report, though the text stops changing in them.
        XCTAssertGreaterThanOrEqual(consumed.filter { $0 > speech.count }.count, 30)
        XCTAssertFalse(texts.isEmpty)
    }

    /// Two languages: the session may report the one it settled on; the text is Russian.
    func testTwoLanguagesReportLanguage() throws {
        let updates = Updates()
        let done = self.expectation(description: "completed")
        let recognizer = try self.make(["en", "ru"], updates: updates, completed: {
            done.fulfill()
        })
        XCTAssertEqual(recognizer.language, "en")
        recognizer.append(TestResources.clip("ru.wav"))
        recognizer.finish()
        self.wait(for: [done], timeout: 60.0)
        updates.lock.lock()
        let languages = updates.languages
        let text = updates.texts.last ?? ""
        updates.lock.unlock()
        XCTAssertTrue(languages.allSatisfy { $0 == "ru" }, "\(languages)")
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        let cyrillic = letters.filter { (0x0400 ... 0x04FF).contains($0.value) }
        XCTAssertGreaterThanOrEqual(Double(cyrillic.count) / Double(max(1, letters.count)), 0.8, text)
    }

    /// The stop's file pass writes what the whole-file mode writes.
    func testFilePassMatchesTheFileText() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let samples = TestResources.clip("ru.wav")
        let transcript = try XCTUnwrap(DictationFilePass.run(pack: TestResources.pack("en-ru-uk"), languages: ["ru"], samples: samples, store: store, beam: 4, isCancelled: { false }))
        let models = try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL))
        let file = try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: ["ru"], beam: 4))
        var words: [TinyASRWord] = []
        while let piece = file.next() {
            words += piece
        }
        XCTAssertEqual(transcript.text, TinyASRWord.joinedText(words))
        XCTAssertEqual(transcript.volatile, "")
        XCTAssertNil(DictationFilePass.run(pack: TestResources.pack("en-ru-uk"), languages: ["ru"], samples: samples, store: store, beam: 4, isCancelled: { true }))
    }
}
