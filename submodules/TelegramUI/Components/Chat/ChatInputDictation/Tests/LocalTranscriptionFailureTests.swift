import XCTest
import TelegramCore
import ChatInputDictation
import ChatInputDictationEngine

/// Why the device didn't transcribe a message, kept on the message for its bubble: with on-device transcription on, the
/// server is never used (the user, 2026-11-24).
final class LocalTranscriptionFailureTests: XCTestCase {
    func testEachReasonIsWhatTheBubbleSays() {
        XCTAssertEqual(LocalTranscriptionFailure(reason: .noSpeech), .noSpeech)
        XCTAssertEqual(LocalTranscriptionFailure(reason: .otherLanguage("de")), .language("de"))
        XCTAssertEqual(LocalTranscriptionFailure(reason: .tooLong), .tooLong)
        XCTAssertEqual(LocalTranscriptionFailure(reason: .noModel), .failed)
        XCTAssertEqual(LocalTranscriptionFailure(reason: .failed), .failed)
    }

    /// Stored as message derived data through Postbox's adapted coder, which traps on a synthesized enum with a payload:
    /// every case comes back through it.
    func testEveryCaseIsKeptThroughTheStoredEntry() throws {
        for failure in [LocalTranscriptionFailure.noSpeech, .language("de"), .tooLong, .failed] {
            let entry = try XCTUnwrap(EngineCodableEntry(failure))
            XCTAssertEqual(entry.get(LocalTranscriptionFailure.self), failure)
        }
    }
}
