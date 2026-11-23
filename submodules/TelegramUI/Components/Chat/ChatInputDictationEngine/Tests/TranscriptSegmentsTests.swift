import Foundation
import XCTest
import ChatInputDictationEngine

/// Checks a transcript's word segments: each one's range is a word of the text (the text's words are exactly the
/// segments, in order), and the times are ordered and within `duration` seconds of audio.
func assertWordSegments(_ transcript: DictationTranscript, duration: Double, file: StaticString = #filePath, line: UInt = #line) {
    let text = transcript.text as NSString
    let segments = transcript.segments
    XCTAssertFalse(segments.isEmpty, "no segments for \"\(transcript.text)\"", file: file, line: line)
    var words: [String] = []
    var previous: DictationTranscript.Segment?
    for segment in segments {
        guard segment.range.location >= 0, NSMaxRange(segment.range) <= text.length, segment.range.length > 0 else {
            XCTFail("segment \(segment) outside \"\(transcript.text)\"", file: file, line: line)
            return
        }
        let word = text.substring(with: segment.range)
        XCTAssertNil(word.rangeOfCharacter(from: .whitespacesAndNewlines), "segment \"\(word)\" holds a space", file: file, line: line)
        words.append(word)
        XCTAssertLessThanOrEqual(segment.start, segment.end, "\(segment)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(segment.start, 0.0, "\(segment)", file: file, line: line)
        XCTAssertLessThanOrEqual(segment.end, duration + 0.05, "\(segment) past \(duration) s", file: file, line: line)
        if let previous {
            XCTAssertLessThanOrEqual(NSMaxRange(previous.range), segment.range.location, "\(previous) then \(segment)", file: file, line: line)
            XCTAssertLessThanOrEqual(previous.start, segment.start, "times out of order: \(previous) then \(segment)", file: file, line: line)
            XCTAssertLessThanOrEqual(previous.end, segment.end, "times out of order: \(previous) then \(segment)", file: file, line: line)
        }
        previous = segment
    }
    let textWords = transcript.text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init)
    XCTAssertEqual(words, textWords, file: file, line: line)
}

/// `transcript` of `count` copies of a clip in a row, against `reference` (the clip alone): each copy's first word starts
/// where the clip's does, that many clip lengths later, and the last word ends where the clip's last does in the last
/// copy. Times that restarted per piece or per commit would fail it.
func assertRepeatedClipTimes(_ transcript: DictationTranscript, reference: DictationTranscript, clipSeconds: Double, count: Int, file: StaticString = #filePath, line: UInt = #line) {
    guard let referenceFirst = reference.segments.first, let referenceLast = reference.segments.last, let last = transcript.segments.last else {
        XCTFail("no segments", file: file, line: line)
        return
    }
    for copy in 0 ..< count {
        let expected = Double(copy) * clipSeconds + referenceFirst.start
        let nearest = transcript.segments.map { abs($0.start - expected) }.min() ?? .infinity
        XCTAssertLessThanOrEqual(nearest, 0.4, "no word starts near \(expected) s (copy \(copy))", file: file, line: line)
    }
    XCTAssertEqual(last.end, Double(count - 1) * clipSeconds + referenceLast.end, accuracy: 0.6, file: file, line: line)
}

/// Where each word of a dictation was said (`DictationTranscript.segments`): what the live card's trim handles cut
/// words by. Times are seconds from the first sample the recognizer was given.
final class TranscriptSegmentsTests: XCTestCase {
    private typealias Segment = DictationTranscript.Segment

    private func w(_ text: String, _ start: Double, _ end: Double, joins: Bool = false) -> TinyASRWord {
        return TinyASRWord(text: text, start: start, end: end, joinsPrevious: joins)
    }

    private static func silence(_ seconds: Double) -> [Float] {
        return [Float](repeating: 0.0, count: Int(seconds * 16000.0))
    }

    func testBuilderGivesEachWordItsRangeAndTimes() {
        var builder = TinyASRTranscriptBuilder()
        let first = builder.apply([.commit([w("Hello,", 0.5, 0.9), w("world.", 1.0, 1.4)]), .partial(open: [w("How", 1.6, 1.8)], tail: [w("are", 1.9, 2.0)])])
        XCTAssertEqual(first.text, "Hello, world. How are")
        XCTAssertEqual(first.segments, [
            Segment(range: NSRange(location: 0, length: 6), start: 0.5, end: 0.9),
            Segment(range: NSRange(location: 7, length: 6), start: 1.0, end: 1.4),
            Segment(range: NSRange(location: 14, length: 3), start: 1.6, end: 1.8),
            Segment(range: NSRange(location: 18, length: 3), start: 1.9, end: 2.0)
        ])
        // The partial is replaced: its words' segments go with it.
        let second = builder.apply([.commit([w("How", 1.6, 1.8), w("are", 1.9, 2.0), w("you?", 2.1, 2.5)]), .partial(open: [], tail: [])])
        XCTAssertEqual(second, DictationTranscript(finalized: "Hello, world. How are you?", volatile: "", segments: [
            Segment(range: NSRange(location: 0, length: 6), start: 0.5, end: 0.9),
            Segment(range: NSRange(location: 7, length: 6), start: 1.0, end: 1.4),
            Segment(range: NSRange(location: 14, length: 3), start: 1.6, end: 1.8),
            Segment(range: NSRange(location: 18, length: 3), start: 1.9, end: 2.0),
            Segment(range: NSRange(location: 22, length: 4), start: 2.1, end: 2.5)
        ]))
    }

    /// Ranges are UTF-16, as the panel reads them (`NSString`).
    func testRangesAreUTF16() {
        var builder = TinyASRTranscriptBuilder()
        let transcript = builder.apply([.commit([w("Привет,", 0.1, 0.5), w("𝟙", 0.6, 0.7), w("мир", 0.8, 1.0)])])
        let text = transcript.text as NSString
        XCTAssertEqual(transcript.segments.map { text.substring(with: $0.range) }, ["Привет,", "𝟙", "мир"])
        XCTAssertEqual(transcript.segments[2].range, NSRange(location: 11, length: 3))
    }

    /// A syllable written without a space before it (Khmer) is part of the word before: one segment for both, from the
    /// first's start to the last's end. Also across a commit and into the partial.
    func testJoinedSyllablesAreOneWord() {
        var builder = TinyASRTranscriptBuilder()
        let first = builder.apply([.commit([w("ក", 0.0, 0.1), w("ខ", 0.1, 0.2, joins: true), w("គ", 0.3, 0.4)])])
        XCTAssertEqual(first.segments, [
            Segment(range: NSRange(location: 0, length: 2), start: 0.0, end: 0.2),
            Segment(range: NSRange(location: 3, length: 1), start: 0.3, end: 0.4)
        ])
        let second = builder.apply([.commit([w("ឃ", 0.4, 0.5, joins: true)]), .partial(open: [w("ង", 0.5, 0.6, joins: true)], tail: [])])
        XCTAssertEqual(second.text, "កខ គឃង")
        XCTAssertEqual(second.segments, [
            Segment(range: NSRange(location: 0, length: 2), start: 0.0, end: 0.2),
            Segment(range: NSRange(location: 3, length: 3), start: 0.3, end: 0.6)
        ])
        // The final text keeps its own: the partial's syllable isn't final.
        let third = builder.apply([.partial(open: [], tail: [])])
        XCTAssertEqual(third.segments.last, Segment(range: NSRange(location: 3, length: 2), start: 0.3, end: 0.5))
    }

    /// The session moves a transcript's times to where its audio started in the recording.
    func testOffsettingMovesOnlyTheTimes() {
        let transcript = DictationTranscript(finalized: "a b", volatile: "", segments: [
            Segment(range: NSRange(location: 0, length: 1), start: 0.1, end: 0.2),
            Segment(range: NSRange(location: 2, length: 1), start: 0.3, end: 0.4)
        ])
        let moved = transcript.offsetting(by: 10.0)
        XCTAssertEqual(moved.text, "a b")
        XCTAssertEqual(moved.segments.map(\.range), transcript.segments.map(\.range))
        XCTAssertEqual(moved.segments.map(\.start), [10.1, 10.3])
        XCTAssertEqual(moved.segments.map(\.end), [10.2, 10.4])
        XCTAssertEqual(transcript.offsetting(by: 0.0), transcript)
    }

    // MARK: - The real models

    private final class Updates: @unchecked Sendable {
        let lock = NSLock()
        var last: DictationTranscript?
    }

    /// Streams `samples` through a tinyasr recognizer in one append, as a replay hands them over, and returns its last
    /// transcript.
    private func stream(_ samples: [Float], language: String) throws -> DictationTranscript {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let updates = Updates()
        let done = self.expectation(description: "completed")
        let callbacks = DictationRecognizerCallbacks(queue: DispatchQueue(label: "TranscriptSegmentsTests"), update: { transcript in
            updates.lock.lock()
            updates.last = transcript
            updates.lock.unlock()
        }, completed: {
            done.fulfill()
        }, failed: {})
        let made = self.expectation(description: "made")
        var recognizer: DictationRecognizing?
        TinyASRRecognizer.make(languages: [language], pack: try XCTUnwrap(TestResources.pack(for: language)), store: store, beam: 4, callbacks: callbacks, completion: { result in
            if case let .success(value) = result {
                recognizer = value
            }
            made.fulfill()
        })
        self.wait(for: [made], timeout: 10.0)
        let tinyasr = try XCTUnwrap(recognizer)
        tinyasr.append(samples)
        tinyasr.finish()
        self.wait(for: [done], timeout: 60.0)
        updates.lock.lock()
        defer {
            updates.lock.unlock()
        }
        return try XCTUnwrap(updates.last)
    }

    /// A stream's words are where they were said, counted from its first sample: the same clip after 2 s of silence has
    /// every word 2 s later.
    func testStreamTimesCountFromTheFirstSample() throws {
        let clip = TestResources.clip("ru.wav")
        let plain = try self.stream(clip, language: "ru")
        assertWordSegments(plain, duration: Double(clip.count) / 16000.0)
        let lead = 2.0
        let led = try self.stream(TranscriptSegmentsTests.silence(lead) + clip, language: "ru")
        assertWordSegments(led, duration: lead + Double(clip.count) / 16000.0)
        print("SEGMENTS stream: \(plain.segments.prefix(3)) → \(led.segments.prefix(3))")
        let first = try XCTUnwrap(plain.segments.first)
        let ledFirst = try XCTUnwrap(led.segments.first)
        XCTAssertEqual(ledFirst.start, first.start + lead, accuracy: 0.3)
        XCTAssertGreaterThanOrEqual(ledFirst.start, lead - 0.2)
    }

    /// A long capture with pauses, in several pieces: the file pass's times run on from the first sample through every
    /// piece, not from each piece's start.
    func testFilePassTimesRunThroughALongCapture() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let clip = TestResources.clip("ru-long.wav")
        let clipSeconds = Double(clip.count) / 16000.0
        let reference = try XCTUnwrap(DictationFilePass.run(pack: TestResources.pack("en-ru-uk"), languages: ["ru"], samples: clip, store: store, beam: 4, isCancelled: { false }))
        let audio = clip + clip + clip
        let transcript = try XCTUnwrap(DictationFilePass.run(pack: TestResources.pack("en-ru-uk"), languages: ["ru"], samples: audio, store: store, beam: 4, isCancelled: { false }))
        assertWordSegments(transcript, duration: 3.0 * clipSeconds)
        assertRepeatedClipTimes(transcript, reference: reference, clipSeconds: clipSeconds, count: 3)
        print("SEGMENTS long file: \(transcript.segments.count) words, last \(String(describing: transcript.segments.last)) of \(3.0 * clipSeconds) s")
    }

    /// The stop's file pass over a capture: times from the capture's first sample too.
    func testFilePassTimesCountFromTheFirstSample() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let clip = TestResources.clip("ru.wav")
        let plain = try XCTUnwrap(DictationFilePass.run(pack: TestResources.pack("en-ru-uk"), languages: ["ru"], samples: clip, store: store, beam: 4, isCancelled: { false }))
        assertWordSegments(plain, duration: Double(clip.count) / 16000.0)
        let lead = 2.0
        let led = try XCTUnwrap(DictationFilePass.run(pack: TestResources.pack("en-ru-uk"), languages: ["ru"], samples: TranscriptSegmentsTests.silence(lead) + clip, store: store, beam: 4, isCancelled: { false }))
        assertWordSegments(led, duration: lead + Double(clip.count) / 16000.0)
        print("SEGMENTS file: \(plain.segments.prefix(3)) → \(led.segments.prefix(3))")
        let first = try XCTUnwrap(plain.segments.first)
        let ledFirst = try XCTUnwrap(led.segments.first)
        XCTAssertEqual(ledFirst.start, first.start + lead, accuracy: 0.3)
    }
}
