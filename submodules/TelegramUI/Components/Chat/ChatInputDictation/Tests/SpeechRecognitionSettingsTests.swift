import XCTest
import TelegramCore
import TelegramUIPreferences

/// The speech settings (Settings ▸ Data and Storage ▸ Transcription; the integration guide's §8).
final class SpeechRecognitionSettingsTests: XCTestCase {
    private let packLanguages = ["en", "ru", "uk", "es", "it", "pt", "uz"]

    /// Local transcription is on by default without Premium (no server transcription), off with it.
    func testDefaultsByPremium() {
        let settings = SpeechRecognitionSettings.defaultSettings
        XCTAssertFalse(settings.transcribesLocally(isPremium: true))
        XCTAssertTrue(settings.transcribesLocally(isPremium: false))
        XCTAssertTrue(settings.autoDetect)
    }

    /// The guide of 2026-11-24, §8.3: one stored value for Premium (off by default) and one without (on), so buying or
    /// losing Premium switches to the other's. Voice Message Transcription's choice sets the value of the state it is
    /// made in only.
    func testTheChoiceIsKeptForPremiumAndWithoutApart() throws {
        var settings = try XCTUnwrap(SpeechRecognitionSettings.defaultSettings.choosingVoiceMessageTranscription(onDevice: true, isPremium: true))
        XCTAssertTrue(settings.transcribesLocally(isPremium: true))
        XCTAssertTrue(settings.transcribesLocally(isPremium: false))
        settings = try XCTUnwrap(settings.choosingVoiceMessageTranscription(onDevice: false, isPremium: true))
        XCTAssertFalse(settings.transcribesLocally(isPremium: true))
        XCTAssertTrue(settings.transcribesLocally(isPremium: false))
    }

    /// Cloud-based needs Premium (the design of 2026-11-27): without it the choice changes nothing (the screen shows
    /// "Premium Required"). A value stored off without Premium (the switch before could) is kept until On Device is
    /// chosen, and the screen shows it as it is: Cloud-based checked.
    func testCloudBasedNeedsPremium() throws {
        XCTAssertNil(SpeechRecognitionSettings.defaultSettings.choosingVoiceMessageTranscription(onDevice: false, isPremium: false))
        let stored = SpeechRecognitionSettings(autoDetect: true, enabledLanguages: [], localTranscriptionFree: false)
        XCTAssertFalse(stored.transcribesLocally(isPremium: false))
        XCTAssertNil(stored.choosingVoiceMessageTranscription(onDevice: false, isPremium: false))
        let chosen = try XCTUnwrap(stored.choosingVoiceMessageTranscription(onDevice: true, isPremium: false))
        XCTAssertTrue(chosen.transcribesLocally(isPremium: false))
        XCTAssertFalse(chosen.transcribesLocally(isPremium: true))
    }

    /// A value stored before the two (one optional "localTranscription", 2026-11-24) seeds both; the two are written,
    /// and win over it.
    func testAnOldValueSeedsBoth() throws {
        let old = try JSONDecoder().decode(SpeechRecognitionSettings.self, from: Data("{\"localTranscription\": false}".utf8))
        XCTAssertFalse(old.transcribesLocally(isPremium: true))
        XCTAssertFalse(old.transcribesLocally(isPremium: false))
        let changed = try XCTUnwrap(old.choosingVoiceMessageTranscription(onDevice: true, isPremium: true))
        let encoded = try JSONEncoder().encode(changed)
        let decoded = try JSONDecoder().decode(SpeechRecognitionSettings.self, from: encoded)
        XCTAssertEqual(decoded, changed)
        XCTAssertTrue(decoded.transcribesLocally(isPremium: true))
        XCTAssertFalse(decoded.transcribesLocally(isPremium: false))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["localTranscription"])
    }

    /// Transcribe While Recording (the composer's dictation; Live Text While Recording until 2026-11-27) is on by default.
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

    // MARK: - Variants (a language a pack writes in several codes: Uzbek's scripts, Arabic's dialects)

    /// Under Auto-Detect a picked variant is only stored.
    func testPickingAVariantUnderAutoDetectOnlyStoresIt() {
        let settings = SpeechRecognitionSettings.defaultSettings.choosingVariant("uz-Cyrl", of: "uz", inUse: "uz-Latn", packLanguages: self.packLanguages)
        XCTAssertTrue(settings.autoDetect)
        XCTAssertEqual(settings.enabledLanguages, [])
        XCTAssertEqual(settings.variants, ["uz": "uz-Cyrl"])
    }

    /// With Auto-Detect off, a picked variant also checks its language.
    func testPickingAVariantWithAutoDetectOffChecksTheLanguage() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("en", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Cyrl", of: "uz", inUse: "uz-Latn", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["en", "uz"])
        XCTAssertEqual(settings.variants, ["uz": "uz-Cyrl"])
    }

    /// Picking the variant in use of a checked language again unchecks the language, as iOS's dictation menus do; the
    /// variant stays stored.
    func testPickingTheCheckedVariantAgainUnchecksTheLanguage() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("en", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Cyrl", of: "uz", inUse: "uz-Latn", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Cyrl", of: "uz", inUse: "uz-Cyrl", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["en"])
        XCTAssertEqual(settings.variants, ["uz": "uz-Cyrl"])
    }

    /// Another variant of a checked language keeps it checked.
    func testPickingAnotherVariantOfACheckedLanguageKeepsItChecked() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("en", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Cyrl", of: "uz", inUse: "uz-Latn", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Latn", of: "uz", inUse: "uz-Cyrl", packLanguages: self.packLanguages)
        XCTAssertEqual(settings.enabledLanguages, ["en", "uz"])
        XCTAssertEqual(settings.variants, ["uz": "uz-Latn"])
    }

    /// With nothing picked, the variant in use is the model's default (the guide of 2026-11-24; the menu has no plain
    /// entry any more): picking it on a checked language unchecks it too, whatever the case of its code, and the last
    /// one goes back to Auto-Detect.
    func testPickingTheDefaultInUseAgainUnchecksTheLanguage() {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("uz", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-latn", of: "uz", inUse: "uz-Latn", packLanguages: self.packLanguages)
        XCTAssertTrue(settings.autoDetect)
        XCTAssertEqual(settings.enabledLanguages, [])
    }

    // MARK: - Storage

    func testDecodesWithoutNewFields() throws {
        let decoded = try JSONDecoder().decode(SpeechRecognitionSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded, SpeechRecognitionSettings.defaultSettings)
        XCTAssertTrue(decoded.liveText)
    }

    /// `systemFallback`, which older builds stored (removed 2026-11-25), is ignored, and no longer written.
    func testAStoredSystemFallbackIsIgnored() throws {
        let decoded = try JSONDecoder().decode(SpeechRecognitionSettings.self, from: Data("{\"autoDetect\": false, \"enabledLanguages\": [\"ru\"], \"systemFallback\": false}".utf8))
        XCTAssertFalse(decoded.autoDetect)
        XCTAssertEqual(decoded.enabledLanguages, ["ru"])
        let encoded = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(decoded)) as? [String: Any]
        XCTAssertNil(encoded?["systemFallback"])
        XCTAssertNotNil(encoded?["autoDetect"])
    }

    /// The settings are stored through Postbox's adapted coder (`SharedPreferencesEntry`), which can't decode a
    /// dictionary (its keyed container has no `allKeys`: reading one traps). Everything must come back through it,
    /// the variants included.
    func testEverythingIsKeptThroughTheStoredEntry() throws {
        var settings = SpeechRecognitionSettings.defaultSettings.tappingLanguage("ru", packLanguages: self.packLanguages)
        settings = settings.choosingVariant("uz-Cyrl", of: "uz", inUse: "uz-Latn", packLanguages: self.packLanguages)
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
        settings = settings.choosingVariant("uz-Latin-Russian", of: "uz", inUse: "uz-Latn", packLanguages: self.packLanguages)
        settings.liveText = false
        let roundTrip = try JSONDecoder().decode(SpeechRecognitionSettings.self, from: try JSONEncoder().encode(settings))
        XCTAssertEqual(roundTrip, settings)
        XCTAssertEqual(roundTrip.enabledLanguages, ["ru", "uz"])
        XCTAssertEqual(roundTrip.variants, ["uz": "uz-Latin-Russian"])
        XCTAssertFalse(roundTrip.liveText)
        XCTAssertFalse(roundTrip.autoDetect)
    }
}
