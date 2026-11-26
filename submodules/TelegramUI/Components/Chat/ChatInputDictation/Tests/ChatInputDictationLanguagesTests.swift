import XCTest
@testable import ChatInputDictation
import ChatInputDictationEngine
import TelegramUIPreferences

final class ChatInputDictationLanguagesTests: XCTestCase {
    private func identifiers(_ languages: ChatInputDictationLanguages) -> [String] {
        return languages.locales.map { $0.identifier }
    }

    /// The guide's order (§6.1): the app's language, then the keyboards (the one up first).
    /// The guide of 2026-11-24, §7.1: the keyboard's languages only, the one up first, then the other enabled ones. The
    /// app's language, the device's and the phone number's country's are no candidates (they aren't necessarily spoken).
    func testTheCandidatesAreTheKeyboardsOnly() {
        let languages = ChatInputDictationLanguages.candidates(currentKeyboard: "en-US", keyboards: ["ru-RU", "en-US", "de-DE"])
        XCTAssertEqual(languages.locales.map(\.identifier), ["en-US", "ru-RU", "de-DE"])
        XCTAssertEqual(ChatInputDictationLanguages.candidates(currentKeyboard: nil, keyboards: []).locales, [])
    }

    /// The keyboard languages a close language folds onto (`SpeechRouting.closeFolds`, the user, 2026-11-26): the
    /// keyboard up, then every enabled keyboard (not capped at the candidates' 4), as labels, once each, only those a
    /// pack writes (a Belarusian keyboard can't take Ukrainian onto a language nothing writes).
    func testTheKeyboardLanguagesAreAllKeyboardsAPackWrites() {
        let languages = ChatInputDictationLanguages.keyboardLanguages(currentKeyboard: "ru-RU", keyboards: ["en-US", "emoji", "be-BY", "ru-RU", "es-ES", "fr-FR", "de-DE"], written: ["en", "ru", "uk", "es", "fr", "de"])
        XCTAssertEqual(languages, ["ru", "en", "es", "fr", "de"])
        XCTAssertEqual(ChatInputDictationLanguages.keyboardLanguages(currentKeyboard: nil, keyboards: ["dictation", ""], written: ["en"]), [])
    }

    /// The user, 2026-11-25: the remembered language starts the dictation only when the keyboard isn't up; with it up,
    /// its language leads (the first candidate) and nothing is remembered for this one.
    func testTheRememberedLanguageLeadsOnlyWithTheKeyboardDown() {
        let down = ChatInputDictationLanguages.candidates(currentKeyboard: "en-US", keyboards: ["en-US", "ru-RU"], remembered: "ru-RU", keyboardIsUp: false)
        XCTAssertEqual(down.remembered, "ru")
        let up = ChatInputDictationLanguages.candidates(currentKeyboard: "en-US", keyboards: ["en-US", "ru-RU"], remembered: "ru-RU", keyboardIsUp: true)
        XCTAssertNil(up.remembered)
        XCTAssertEqual(up.locales.first?.identifier, "en-US")
    }

    /// The remembered language is no candidate: it travels beside them, and starts the dictation (`route(for:)`).
    func testTheRememberedLanguageTravelsBesideTheCandidates() {
        let languages = ChatInputDictationLanguages.candidates(currentKeyboard: "en-US", keyboards: ["en-US"], remembered: "ru-RU")
        XCTAssertEqual(languages.locales.map(\.identifier), ["en-US"])
        XCTAssertEqual(languages.remembered, "ru")
    }

    func testTheSessionsLanguagesAreThePacksOnly() {
        let records = [
            SpeechModelRecord(documentId: 1, languages: ["tinylid"], version: 1, size: 10, fileName: "tinylid.bin.gz"),
            SpeechModelRecord(documentId: 3, languages: ["en", "ru", "uk"], version: 1, size: 10, fileName: "en-ru-uk.tzf.gz")
        ]
        let transcribed = ChatInputDictationLanguages.transcribedLanguages(catalog: SpeechModelCatalog(records: records), supportsTinyASR: true)
        XCTAssertEqual(transcribed, ["en", "ru", "uk"])
        XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(catalog: SpeechModelCatalog(records: records), supportsTinyASR: false), [])
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(systemLanguage: "de", keyboards: ["de-DE"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "de", keyboards: ["de-DE", "ru-RU"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
    }

    /// A menu pick is written alone and not identified; the keyboards (what `other` counts for) stay.
    func testAMenuPickKeepsTheKeyboards() {
        let languages = ChatInputDictationLanguages.candidates(currentKeyboard: "pl-PL", keyboards: ["ru-RU", "emoji", "de-DE", "fr-FR"], transcribedLanguages: ["en", "ru", "uk"], remembered: "uk")
        XCTAssertEqual(self.identifiers(languages), ["ru-RU"])
        let picked = languages.picked(Locale(identifier: "de-DE"))
        XCTAssertEqual(self.identifiers(picked), ["de-DE"])
        XCTAssertFalse(picked.identifiesLanguage)
        XCTAssertEqual(picked.currentKeyboard, "pl-PL")
        XCTAssertEqual(picked.keyboards, languages.keyboards)
    }

    /// A language picked from the live card's menu is written as it is: no language identification switches away.
    func testAPickedLanguageIsNotIdentified() {
        XCTAssertTrue(ChatInputDictationLanguages(locales: [Locale(identifier: "ru-RU")]).identifiesLanguage)
        let picked = ChatInputDictationLanguages(locales: [Locale(identifier: "ru-RU")], identifiesLanguage: false)
        XCTAssertFalse(picked.identifiesLanguage)
        XCTAssertNotEqual(picked, ChatInputDictationLanguages(locales: [Locale(identifier: "ru-RU")]))
    }

    func testDictationIsNotOfferedWithoutPackOrFallback() {
        let transcribed = ChatInputDictationLanguages.transcribedLanguages(system: [], packLanguages: ["en", "ru"], supportsTinyASR: true)
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(systemLanguage: "de", keyboards: ["de-DE"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "de", keyboards: ["de-DE", "ru-RU"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
    }

    func testIdentifiedLanguageMatchesItsLocaleInAnyForm() {
        XCTAssertTrue(ChatInputDictationLanguages.isSameLanguage("ru_RU", "ru-RU"))
        XCTAssertTrue(ChatInputDictationLanguages.isSameLanguage("ru", "ru-RU"))
        XCTAssertFalse(ChatInputDictationLanguages.isSameLanguage("uk-UA", "ru-RU"))
    }

    func testEmojiAndDictationKeyboardsAreNotLanguages() {
        let languages = ChatInputDictationLanguages.candidates(currentKeyboard: "emoji", keyboards: ["emoji", "dictation"])
        XCTAssertEqual(self.identifiers(languages), [])
    }

    func testAtMostFourAtOnce() {
        let languages = ChatInputDictationLanguages.candidates(currentKeyboard: "en-US", keyboards: ["de-DE", "fr-FR", "es-ES", "it-IT"])
        XCTAssertEqual(languages.locales.count, ChatInputDictationLanguages.maximumCount)
    }

    func testOfferedInTheLanguagesTranscribed() {
        let transcribed = ["ru-RU", "pt_BR", "en-US"]
        // English is no longer offered regardless: only when something transcribes it.
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(systemLanguage: "en", keyboards: [], checkedLanguages: [], transcribedLanguages: [], hasDownloadedModel: false))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "ru", keyboards: [], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "pt-br", keyboards: [], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(systemLanguage: "uz", keyboards: ["uz-UZ", "emoji"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
    }

    /// The user, 2026-11-26: "we should simply hide the dictation UI" when it can't write any of the person's languages
    /// (tinylid's list would be empty: `SpeechRouting.dictationLanguageList`). Telegram's own language doesn't count; a
    /// model on the device does, and with Auto-Detect off a checked language that a model writes.
    func testDictationIsHiddenWhenNoneOfThePersonsLanguagesHasAModel() {
        let transcribed = ["en", "ru", "uk"]
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(systemLanguage: "pl-PL", keyboards: ["pl-PL", "emoji"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "pl-PL", keyboards: ["pl-PL"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: true))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "ru-RU", keyboards: ["pl-PL"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "pl-PL", keyboards: ["pl-PL", "uk-UA"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "pl-PL", keyboards: ["pl-PL"], checkedLanguages: ["ru"], transcribedLanguages: transcribed, hasDownloadedModel: false))
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(systemLanguage: nil, keyboards: [], checkedLanguages: ["pl"], transcribedLanguages: transcribed, hasDownloadedModel: false))
    }

    /// The user, 2026-11-26: "Telegram's own app language should be considered one of the dictation languages, as if it
    /// were a keyboard": after the keyboards, unless one of them is already in that language.
    func testTelegramsLanguageCountsAsAKeyboard() {
        XCTAssertEqual(ChatInputDictationLanguages.dictationKeyboards(inputModes: ["ru-RU", "en-US", "emoji"], appLanguage: "pt-br"), ["ru-RU", "en-US", "emoji", "pt-br"])
        XCTAssertEqual(ChatInputDictationLanguages.dictationKeyboards(inputModes: ["en-US"], appLanguage: "en"), ["en-US"])
        XCTAssertEqual(ChatInputDictationLanguages.dictationKeyboards(inputModes: [], appLanguage: "uk"), ["uk"])
        XCTAssertEqual(ChatInputDictationLanguages.dictationKeyboards(inputModes: ["ru-RU"], appLanguage: nil), ["ru-RU"])
        // A Polish phone, no English keyboard, Telegram in English: dictation is offered, in English.
        let keyboards = ChatInputDictationLanguages.dictationKeyboards(inputModes: ["pl-PL"], appLanguage: "en")
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "pl-PL", keyboards: keyboards, checkedLanguages: [], transcribedLanguages: ["en", "ru"], hasDownloadedModel: false))
    }

    func testAnUzbekWithARussianKeyboardDictatesInRussian() {
        let transcribed = ["ru-RU", "en-US"]
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "uz", keyboards: ["uz-UZ", "ru-RU"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
        let languages = ChatInputDictationLanguages.candidates(currentKeyboard: "uz-UZ", keyboards: ["uz-UZ", "ru-RU"], transcribedLanguages: transcribed)
        XCTAssertEqual(languages.locales.map(\.identifier), ["ru-RU"])
    }

    func testTinyASRLanguagesAreNeverApples() {
        let six: Set<String> = ["en", "ru", "uk", "es", "it", "pt"]
        XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(system: ["ru-RU", "de-DE", "en-US"], packLanguages: six, supportsTinyASR: false), ["de-DE"])
        XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(system: ["ru-RU", "de-DE"], packLanguages: six, supportsTinyASR: true), ["de-DE", "en", "es", "it", "pt", "ru", "uk"])
    }

    /// A refused pack's languages are offered by nobody, Apple included (spec 2026-11-16; final review, Important #2).
    func testARefusedPacksLanguagesAreNotApples() {
        let transcribed = ChatInputDictationLanguages.transcribedLanguages(system: ["ru-RU", "de-DE", "en-US"], packLanguages: ["es", "it", "pt"], listedPackLanguages: ["en", "ru", "uk", "es", "it", "pt"], supportsTinyASR: true)
        XCTAssertEqual(transcribed, ["de-DE", "es", "it", "pt"])
    }

    /// The languages are whatever the server's packs list (spec 2026-11-16, decision 8); Apple keeps the rest.
    func testTranscribedLanguagesFollowThePacks() {
        let packs: Set<String> = ["en", "ru", "uz"]
        XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(system: ["en-US", "de-DE", "ar-SA"], packLanguages: packs, supportsTinyASR: true), ["de-DE", "ar-SA", "en", "ru", "uz"])
        XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(system: ["en-US", "de-DE", "ar-SA"], packLanguages: packs, supportsTinyASR: false), ["de-DE", "ar-SA"])
    }

    /// Nothing transcribed Uzbek before the server's packs; now an Uzbek keyboard makes it a candidate.
    func testUzbekIsACandidateWhenAPackListsIt() {
        let transcribed = ChatInputDictationLanguages.transcribedLanguages(system: ["ru-RU", "en-US"], packLanguages: ["en", "ru", "uk", "uz"], supportsTinyASR: true)
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "uz", keyboards: ["uz-UZ"], checkedLanguages: [], transcribedLanguages: transcribed, hasDownloadedModel: false))
        let languages = ChatInputDictationLanguages.candidates(currentKeyboard: "uz-UZ", keyboards: ["uz-UZ", "ru-RU"], transcribedLanguages: transcribed)
        XCTAssertEqual(languages.locales.map(\.identifier), ["uz-UZ", "ru-RU"])
    }

    func testEnglishOfferedOnlyWhenTranscribed() {
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(systemLanguage: "en", keyboards: [], checkedLanguages: [], transcribedLanguages: ["de-DE"], hasDownloadedModel: false))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(systemLanguage: "en", keyboards: [], checkedLanguages: [], transcribedLanguages: ["en"], hasDownloadedModel: false))
    }

    func testNoFallbackToTheCurrentLocale() {
        // No keyboard language is transcribed: no candidates at all, never Locale.current's (the dictation starts on the
        // first downloaded pack instead: `SpeechRouting.startingRoute`, the guide's §7.1).
        let languages = ChatInputDictationLanguages.candidates(currentKeyboard: nil, keyboards: ["uz-UZ"], transcribedLanguages: ["de-DE"])
        XCTAssertEqual(languages.locales, [])
    }

    /// A dictation that finds a language outside the person's candidates (spec decision 15) needs a locale for it:
    /// the device's region, else the language's own country, else the first that writes it.
    func testLocaleForALanguageFoundOutsideTheCandidates() {
        let transcribed = ["de-AT", "de-DE", "fr-CA", "fr-FR", "zh-CN", "zh-HK", "ja-JP", "en", "pt"]
        XCTAssertEqual(ChatInputDictationLanguages.locale(forLabel: "de", transcribed: transcribed, region: "US"), "de-DE")
        XCTAssertEqual(ChatInputDictationLanguages.locale(forLabel: "de", transcribed: transcribed, region: "AT"), "de-AT")
        XCTAssertEqual(ChatInputDictationLanguages.locale(forLabel: "fr", transcribed: transcribed, region: nil), "fr-FR")
        // tinylid v12's labels: Cantonese is "yue", Apple's locale "zh-HK"; Mandarin stays "zh".
        XCTAssertEqual(ChatInputDictationLanguages.locale(forLabel: "yue", transcribed: transcribed, region: nil), "zh-HK")
        XCTAssertEqual(ChatInputDictationLanguages.locale(forLabel: "zh", transcribed: transcribed, region: nil), "zh-CN")
        XCTAssertEqual(ChatInputDictationLanguages.locale(forLabel: "ja", transcribed: transcribed, region: nil), "ja-JP")
        XCTAssertEqual(ChatInputDictationLanguages.locale(forLabel: "pt", transcribed: transcribed, region: "BR"), "pt")
        XCTAssertNil(ChatInputDictationLanguages.locale(forLabel: "zz", transcribed: transcribed, region: nil))
    }

    /// The user's call (2026-11-18): tinylid's `other` counts for the keyboard up's language, else the first enabled
    /// keyboard's (Settings order, past emoji and anything that isn't a language; that one only, the user's choice), else
    /// the system's: the first a pack writes, as a tinylid label. None: `other` counts for nothing.
    func testOtherFallsBackToTheKeyboardUpThenTheFirstKeyboardThenTheSystem() {
        let written: Set<String> = ["en", "ru", "uk", "es", "it", "pt"]
        func fallback(_ current: String?, _ keyboards: [String], _ system: String?) -> String? {
            guard let found = ChatInputDictationLanguages.otherFallback(currentKeyboard: current, keyboards: keyboards, systemLanguage: system, written: written) else {
                return nil
            }
            return "\(found.label) \(found.source.rawValue)"
        }
        XCTAssertEqual(fallback("ru-RU", ["en-US", "ru-RU"], "en-US"), "ru keyboard up")
        // The keyboard up is one no pack writes (Japanese), or the emoji keyboard: the first enabled keyboard.
        XCTAssertEqual(fallback("ja-JP", ["uk-UA", "en-US"], "en-US"), "uk first keyboard")
        XCTAssertEqual(fallback("emoji", ["emoji", "pt_BR", "en-US"], "en-US"), "pt first keyboard")
        XCTAssertEqual(fallback(nil, ["dictation", "it-IT"], "en-US"), "it first keyboard")
        // The first enabled keyboard is one no pack writes: not the second keyboard, the system's language.
        XCTAssertEqual(fallback(nil, ["ja-JP", "ru-RU"], "es-MX"), "es system language")
        XCTAssertEqual(fallback("zh-Hans", [], "uk"), "uk system language")
        // None of the three written.
        XCTAssertNil(fallback("ja-JP", ["ja-JP", "ko-KR"], "zh-Hans-CN"))
        XCTAssertNil(fallback(nil, ["emoji"], nil))
    }

    /// Whether a dictation identifies its language, and among which (the user, 2026-11-24: one language per tinyasr
    /// session, so a dictation in several languages needs tinylid to choose): Auto-Detect, every class; Auto-Detect off
    /// with several languages checked, those alone (`tinylid_restrict`); one checked, or a language picked from the
    /// card, none.
    func testIdentificationFollowsTheSettings() {
        XCTAssertEqual(ChatInputDictationLanguages.identification(autoDetect: true, identifiesLanguage: true, enabledLanguages: []), .any)
        XCTAssertEqual(ChatInputDictationLanguages.identification(autoDetect: false, identifiesLanguage: true, enabledLanguages: ["ru", "en"]), .among(["ru", "en"]))
        XCTAssertEqual(ChatInputDictationLanguages.identification(autoDetect: false, identifiesLanguage: true, enabledLanguages: ["ru"]), .none)
        XCTAssertEqual(ChatInputDictationLanguages.identification(autoDetect: true, identifiesLanguage: false, enabledLanguages: []), .none)
        XCTAssertEqual(ChatInputDictationLanguages.identification(autoDetect: false, identifiesLanguage: false, enabledLanguages: ["ru", "en"]), .none)
        // Auto-Detect off with none usable (an older build stored that with an empty model list): the candidates are
        // the person's, as under Auto-Detect, and so is the identification (the review of the one-language change, 5b).
        XCTAssertEqual(ChatInputDictationLanguages.identification(autoDetect: false, identifiesLanguage: true, enabledLanguages: []), .any)
    }

    /// Auto-Detect off: the checked languages, the first of the person's own that is checked going first (the guide's
    /// §7.1: "the first candidate that is enabled goes first, else the first enabled language"): the remembered one,
    /// the keyboard up, the other keyboards. One language per tinyasr session makes the first one the dictation's start
    /// (the review of the one-language change, finding 2: a Russian speaker with en and ru checked started in English
    /// every time, and replayed).
    func testTheCheckedLanguagesStartWithThePersonsOwn() {
        XCTAssertEqual(ChatInputDictationLanguages.enabledInOrder(["en", "ru"], remembered: "ru", currentKeyboard: "en-US", keyboards: ["en-US"]), ["ru", "en"])
        XCTAssertEqual(ChatInputDictationLanguages.enabledInOrder(["en", "ru"], remembered: nil, currentKeyboard: "ru-RU", keyboards: ["en-US", "ru-RU"]), ["ru", "en"])
        XCTAssertEqual(ChatInputDictationLanguages.enabledInOrder(["en", "ru", "uk"], remembered: nil, currentKeyboard: "emoji", keyboards: ["uk-UA", "en-US"]), ["uk", "en", "ru"])
        XCTAssertEqual(ChatInputDictationLanguages.enabledInOrder(["en", "ru"], remembered: nil, currentKeyboard: "de-DE", keyboards: ["de-DE"]), ["en", "ru"])
    }
}
