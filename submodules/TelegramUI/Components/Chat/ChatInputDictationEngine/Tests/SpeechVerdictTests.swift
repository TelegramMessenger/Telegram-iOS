import Foundation
import XCTest
import ChatInputDictationEngine

/// The guide's verdict (§5): the top class, sure at the bar for the speech heard; 0.80 to leave a sure language.
final class SpeechVerdictTests: XCTestCase {
    func testBars() {
        XCTAssertNil(SpeechVerdict.bar(speechSeconds: 0.99))
        XCTAssertEqual(SpeechVerdict.bar(speechSeconds: 1.0), 0.85)
        XCTAssertEqual(SpeechVerdict.bar(speechSeconds: 1.99), 0.85)
        XCTAssertEqual(SpeechVerdict.bar(speechSeconds: 2.0), 0.75)
        XCTAssertEqual(SpeechVerdict.bar(speechSeconds: 5.0), 0.60)
        XCTAssertEqual(SpeechVerdict.bar(speechSeconds: 10.0), 0.50)
    }

    func testOtherIsNeverSure() {
        let verdict = SpeechVerdict.judge(["other": 0.95, "en": 0.05], speechSeconds: 12.0, confirmed: nil)
        XCTAssertEqual(verdict?.language, "other")
        XCTAssertEqual(verdict?.isSure, false)
        XCTAssertNil(SpeechVerdict.judge([:], speechSeconds: 12.0, confirmed: nil))
        XCTAssertEqual(SpeechVerdict.judge(["ru": 0.99], speechSeconds: 0.5, confirmed: nil)?.isSure, false)
    }

    func testSwitchBar() {
        XCTAssertEqual(SpeechVerdict.judge(["uk": 0.79, "ru": 0.21], speechSeconds: 12.0, confirmed: "ru")?.isSure, false)
        XCTAssertEqual(SpeechVerdict.judge(["uk": 0.80, "ru": 0.20], speechSeconds: 12.0, confirmed: "ru")?.isSure, true)
        XCTAssertEqual(SpeechVerdict.judge(["ru": 0.55, "uk": 0.45], speechSeconds: 12.0, confirmed: "ru")?.isSure, true)
        XCTAssertEqual(SpeechVerdict.judge(["uk": 0.79, "ru": 0.21], speechSeconds: 12.0, confirmed: nil)?.isSure, true)
    }

    /// The user's words (2026-11-18): "When the language detected is 'other', we should use the keyboard language (if
    /// available), then system language". Only `other` on top counts for the dictation's fallback: the verdict is the
    /// fallback's, with `other`'s probability, at the usual bars (the switch bar too, when another language is
    /// confirmed). Never summed with anything, the fallback's own class included; a real language on top is judged as if
    /// there were no fallback. No fallback: `other`, never sure.
    func testOtherCountsForTheFallbackOnlyOnTop() {
        func judge(_ scores: [String: Double], _ seconds: Double, confirmed: String? = nil, fallback: String?) -> SpeechVerdict? {
            return SpeechVerdict.judge(scores, speechSeconds: seconds, confirmed: confirmed, otherFallback: fallback)
        }
        XCTAssertEqual(judge(["other": 0.9, "en": 0.1], 2.5, fallback: "es"), SpeechVerdict(language: "es", probability: 0.9, isSure: true, isOther: true))
        // The fallback's own class isn't added: ru at other's 0.5, under the 2–5 s bar.
        XCTAssertEqual(judge(["other": 0.5, "ru": 0.4, "en": 0.1], 2.5, fallback: "ru"), SpeechVerdict(language: "ru", probability: 0.5, isSure: false, isOther: true))
        // A real language on top: other's share goes nowhere.
        XCTAssertEqual(judge(["ru": 0.7, "other": 0.25, "en": 0.05], 2.5, fallback: "ru"), SpeechVerdict(language: "ru", probability: 0.7, isSure: false))
        XCTAssertEqual(judge(["es": 0.45, "other": 0.35, "en": 0.2], 12.0, fallback: "en"), SpeechVerdict(language: "es", probability: 0.45, isSure: false))
        XCTAssertEqual(judge(["en": 0.8, "other": 0.2], 2.5, fallback: "ru"), SpeechVerdict(language: "en", probability: 0.8, isSure: true))
        // Leaving a confirmed language for the fallback takes the switch bar.
        XCTAssertEqual(judge(["other": 0.79, "uk": 0.21], 12.0, confirmed: "uk", fallback: "ru")?.isSure, false)
        XCTAssertEqual(judge(["other": 0.80, "uk": 0.20], 12.0, confirmed: "uk", fallback: "ru")?.isSure, true)
        XCTAssertEqual(judge(["other": 0.55, "ru": 0.45], 12.0, confirmed: "ru", fallback: "ru")?.isSure, true)
        // No fallback: other, never sure.
        XCTAssertEqual(judge(["other": 0.9, "en": 0.1], 2.5, fallback: nil), SpeechVerdict(language: "other", probability: 0.9, isSure: false))
        XCTAssertEqual(judge(["other": 0.9, "en": 0.1], 2.5, fallback: ""), SpeechVerdict(language: "other", probability: 0.9, isSure: false))
    }
}
