import XCTest
import ChatInputDictation

/// Speech to Text's language rows: what they show of a model and what a tap does (the user's design of 2026-11-24, and
/// the review of it).
final class SpeechModelRowStateTests: XCTestCase {
    /// A download another request finished (a dictation, a screen left earlier) while the row was paused: the file is in.
    /// Before, the row stayed "paused" and its tap did nothing until the screen was opened again.
    func testAFinishedFileWinsOverAPause() {
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: true, isServed: true, download: nil, pause: ("ru", 0.3)), .downloaded)
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: true, isServed: true, download: ("ru", 0.9), pause: nil), .downloaded)
    }

    /// An older file of the line serves it (Uzbek's version 2 while version 3 waits for Wi-Fi): it works, so it shows as
    /// downloaded. Before, it showed "↓ size" and checking it downloaded nothing.
    func testAnOlderFileServingShowsDownloaded() {
        XCTAssertEqual(SpeechModelRowState.resolve(language: "uz", hasOwnFile: false, isServed: true, download: nil, pause: nil), .downloaded)
    }

    /// The newest file downloading over an older one shows its progress.
    func testARunningDownloadShowsItsProgress() {
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: false, isServed: true, download: ("ru", 0.4), pause: nil), .downloading(0.4))
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: false, isServed: false, download: ("ru", 0.4), pause: nil), .downloading(0.4))
    }

    func testAPausedOrMissingModel() {
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: false, isServed: false, download: nil, pause: ("ru", 0.3)), .paused(0.3))
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: false, isServed: false, download: nil, pause: nil), .notDownloaded)
    }

    /// One model writes several languages (en-ru-uk): only the row tapped shows its download or its pause (the user,
    /// 2026-11-24); the others show what their files say, and turn "Downloaded" when the file is in.
    func testOnlyTheRowThatStartedADownloadShowsIt() {
        XCTAssertEqual(SpeechModelRowState.resolve(language: "en", hasOwnFile: false, isServed: false, download: ("ru", 0.4), pause: nil), .notDownloaded)
        XCTAssertEqual(SpeechModelRowState.resolve(language: "uk", hasOwnFile: false, isServed: false, download: nil, pause: ("ru", 0.3)), .notDownloaded)
        XCTAssertEqual(SpeechModelRowState.resolve(language: "uz", hasOwnFile: false, isServed: true, download: ("uz-other", 0.4), pause: nil), .downloaded)
        XCTAssertEqual(SpeechModelRowState.resolve(language: "en", hasOwnFile: true, isServed: true, download: nil, pause: nil), .downloaded)
    }

    /// A running download pauses, a paused one of a checked language resumes, a language with variants opens its menu,
    /// anything else checks or unchecks.
    func testWhatATapDoes() {
        XCTAssertEqual(SpeechModelRowTap.action(state: .downloading(0.4), isChecked: true, hasVariants: true), .pause)
        XCTAssertEqual(SpeechModelRowTap.action(state: .downloading(0.4), isChecked: false, hasVariants: false), .pause)
        XCTAssertEqual(SpeechModelRowTap.action(state: .paused(0.3), isChecked: true, hasVariants: true), .resume)
        XCTAssertEqual(SpeechModelRowTap.action(state: .paused(0.3), isChecked: false, hasVariants: false), .toggle)
        XCTAssertEqual(SpeechModelRowTap.action(state: .paused(0.3), isChecked: false, hasVariants: true), .openVariants)
        XCTAssertEqual(SpeechModelRowTap.action(state: .notDownloaded, isChecked: false, hasVariants: true), .openVariants)
        XCTAssertEqual(SpeechModelRowTap.action(state: .downloaded, isChecked: true, hasVariants: false), .toggle)
        XCTAssertEqual(SpeechModelRowTap.action(state: .notDownloaded, isChecked: false, hasVariants: false), .toggle)
    }
}
