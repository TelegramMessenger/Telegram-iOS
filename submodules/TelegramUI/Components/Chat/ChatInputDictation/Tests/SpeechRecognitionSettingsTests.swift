import XCTest
import TelegramCore
import TelegramUIPreferences

/// The speech settings (Settings ▸ Data and Storage ▸ Speech to Text; the integration guide's §8).
final class SpeechRecognitionSettingsTests: XCTestCase {
    private let packLanguages = ["en", "ru", "uk", "es", "it", "pt", "uz"]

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

    /// Live Text While Recording (the composer's dictation) is on by default.
    func testLiveTextIsOnByDefault() {
        XCTAssertTrue(SpeechRecognitionSettings.defaultSettings.liveText)
        XCTAssertEqual(SpeechRecognitionSettings.defaultSettings.variants, [:])
    }

    // MARK: - The language list (Auto-Detect and the languages as one checkmark list)

    /// Under Auto-Detect a language's tap chooses it alone.
    func testTappingALanguageUnderAutoDetectChoosesItAlone() {
        let settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("ru", packLanguages: self.packLanguages)
        XCTAssertFalse(settings.autoDetect)
        XCTAssertEqual(settings.enabledLanguages, ["ru"])
        XCTAssertTrue(settings.isChecked("ru"))
        XCTAssertFalse(settings.isChecked("en"))
    }

    /// Further taps add and remove languages, kept in the screen's order.
    func testTappingAddsAndRemovesLanguagesInTheScreensOrder() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("ru", packLanguages: self.packLanguages)
        settings = settings.tappingLanguage("es", packLanguages: self.packLanguages)
        settings = settings.tappingLanguage("en", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["en", "ru", "es"])
        settings = settings.tappingLanguage("ru", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["en", "es"])
        XCTAssertFalse(settings.autoDetect)
    }

    /// Unchecking the last language goes back to Auto-Detect.
    func testUncheckingTheLastLanguageReturnsToAutoDetect() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("ru", packLanguages: self.packLanguages)
        settings = settings.tappingLanguage("ru", packLanguages: self.packLanguages)
        XCTAssertTrue(settings.autoDetect)
        XCTAssertEqual(settings.enabledLanguages, [])
        XCTAssertFalse(settings.isChecked("ru"))
    }

    /// Auto-Detect's tap checks it and nothing else.
    func testChoosingAutoDetect() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("ru", packLanguages: self.packLanguages)
        settings = settings.tappingLanguage("en", packLanguages: self.packLanguages)
        settings = settings.choosingAutoDetect()
        XCTAssertTrue(settings.autoDetect)
        XCTAssertEqual(settings.enabledLanguages, [])
        XCTAssertFalse(settings.isChecked("ru"))
        XCTAssertFalse(settings.isChecked("en"))
    }

    // MARK: - Variants (a language a pack writes in several codes: Uzbek's scripts)

    /// Under Auto-Detect a picked variant is only stored.
    func testPickingAVariantUnderAutoDetectOnlyStoresIt() {
        let settings = SpeechRecognitionSettings.defaultSettings.choosingVariant("uz-Cyrl", of: "uz", packLanguages: self.packLanguages)
        XCTAssertTrue(settings.autoDetect)
        XCTAssertEqual(settings.enabledLanguages, [])
        XCTAssertEqual(settings.variants, ["uz": "uz-Cyrl"])
    }

    /// The plain entry (by keyboard, else Latin) forgets the stored choice.
    func testPickingTheAutomaticVariantForgetsTheChoice() {
        var settings = SpeechRecognitionSettings.defaultSettings.choosingVariant("uz-Cyrl", of: "uz", packLanguages: self.packLanguages)
        settings = settings.choosingVariant(nil, of: "uz", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.variants, [:])
        XCTAssertTrue(settings.autoDetect)
    }

    /// With Auto-Detect off, a picked variant also checks its language.
    func testPickingAVariantWithAutoDetectOffChecksTheLanguage() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("en", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Cyrl", of: "uz", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["en", "uz"])
        XCTAssertEqual(settings.variants, ["uz": "uz-Cyrl"])
    }

    /// Picking the checked variant of a checked language again unchecks the language, as iOS's dictation menus do; the
    /// variant stays stored.
    func testPickingTheCheckedVariantAgainUnchecksTheLanguage() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("en", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Cyrl", of: "uz", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Cyrl", of: "uz", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["en"])
        XCTAssertEqual(settings.variants, ["uz": "uz-Cyrl"])
    }

    /// Another variant of a checked language keeps it checked.
    func testPickingAnotherVariantOfACheckedLanguageKeepsItChecked() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("en", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Cyrl", of: "uz", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Latn", of: "uz", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["en", "uz"])
        XCTAssertEqual(settings.variants, ["uz": "uz-Latn"])
    }

    /// The automatic entry picked again on a checked language unchecks it too; the last one goes back to Auto-Detect.
    func testPickingTheCheckedAutomaticVariantAgainUnchecksTheLanguage() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("uz", packLanguages: self.packLanguages)
        settings = settings.choosingVariant(nil, of: "uz", packLanguages: self.packLanguages)
        XCTAssertTrue(settings.autoDetect)
        XCTAssertEqual(settings.enabledLanguages, [])
    }

    // MARK: - Storage

    func testDecodesWithoutNewFields() throws {
        let decoded = try JSONDecoder().decode(SpeechRecognitionSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded, SpeechRecognitionSettings.defaultSettings)
        XCTAssertTrue(decoded.liveText)
    }

    /// The settings are stored through Postbox's adapted coder (`SharedPreferencesEntry`), which can't decode a
    /// dictionary (its keyed container has no `allKeys`: reading one traps). Everything must come back through it,
    /// the variants included.
    func testEverythingIsKeptThroughTheStoredEntry() throws {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("ru", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Cyrl", of: "uz", packLanguages: self.packLanguages)
        settings.liveText = false
        let entry = try XCTUnwrap(SharedPreferencesEntry(settings))
        let decoded = try XCTUnwrap(entry.get(SpeechRecognitionSettings.self))
        XCTAssertEqual(decoded, settings)
        XCTAssertEqual(decoded.variants, ["uz": "uz-Cyrl"])
        let plain = try XCTUnwrap(SharedPreferencesEntry(SpeechRecognitionSettings.defaultSettings))
        XCTAssertEqual(plain.get(SpeechRecognitionSettings.self), SpeechRecognitionSettings.defaultSettings)
    }

    func testEverythingIsKeptAcrossASaveAndALoad() throws {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("ru", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Latin-Russian", of: "uz", packLanguages: self.packLanguages)
        settings.liveText = false
        let roundTrip = try JSONDecoder().decode(SpeechRecognitionSettings.self, from: try JSONEncoder().encode(settings))
        XCTAssertEqual(roundTrip, settings)
        XCTAssertEqual(roundTrip.enabledLanguages, ["ru", "uz"])
        XCTAssertEqual(roundTrip.variants, ["uz": "uz-Latin-Russian"])
        XCTAssertFalse(roundTrip.liveText)
        XCTAssertFalse(roundTrip.autoDetect)
    }
}
