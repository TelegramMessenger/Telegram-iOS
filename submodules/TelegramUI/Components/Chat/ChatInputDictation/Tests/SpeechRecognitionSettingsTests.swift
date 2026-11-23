import XCTest
import TelegramUIPreferences

/// The speech settings (Settings ▸ Language ▸ Speech Recognition; the integration guide's §8).
final class SpeechRecognitionSettingsTests: XCTestCase {
    private let packLanguages = ["en", "ru", "uk", "es", "it", "pt"]

    /// Local transcription is on by default without Premium (no server transcription), off with it.
    func testDefaultsByPremium() {
        let settings = SpeechRecognitionSettings.defaultSettings
        XCTAssertFalse(settings.transcribesLocally(isPremium: true))
        XCTAssertTrue(settings.transcribesLocally(isPremium: false))
        var chosen = settings
        chosen.localTranscription = true
        XCTAssertTrue(chosen.transcribesLocally(isPremium: true))
        chosen.localTranscription = false
        XCTAssertFalse(chosen.transcribesLocally(isPremium: false))
        XCTAssertTrue(settings.autoDetect)
        XCTAssertTrue(settings.systemFallback)
    }

    /// Turning Auto-Detect off enables the person's languages that a pack has, in the screen's order.
    func testDisablingAutoDetectEnablesTheCandidatesPacksHave() {
        let settings = SpeechRecognitionSettings.defaultSettings.disablingAutoDetect(candidates: ["de", "ru", "en"], packLanguages: self.packLanguages)
        XCTAssertFalse(settings.autoDetect)
        XCTAssertEqual(settings.enabledLanguages, ["en", "ru"])
        // None of them: the first pack language.
        XCTAssertEqual(SpeechRecognitionSettings.defaultSettings.disablingAutoDetect(candidates: ["de"], packLanguages: self.packLanguages).enabledLanguages, ["en"])
    }

    func testTheLastLanguageStays() {
        var settings = SpeechRecognitionSettings.defaultSettings.disablingAutoDetect(candidates: ["ru"], packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["ru"])
        settings = settings.togglingLanguage("ru", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["ru"])
        settings = settings.togglingLanguage("es", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["ru", "es"])
        settings = settings.togglingLanguage("en", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["en", "ru", "es"])
        settings = settings.togglingLanguage("ru", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["en", "es"])
    }

    func testDecodesWithoutNewFields() throws {
        let decoded = try JSONDecoder().decode(SpeechRecognitionSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded, SpeechRecognitionSettings.defaultSettings)
        let encoded = try JSONEncoder().encode(SpeechRecognitionSettings.defaultSettings.disablingAutoDetect(candidates: ["ru"], packLanguages: self.packLanguages))
        let roundTrip = try JSONDecoder().decode(SpeechRecognitionSettings.self, from: encoded)
        XCTAssertEqual(roundTrip.enabledLanguages, ["ru"])
        XCTAssertFalse(roundTrip.autoDetect)
    }
}
