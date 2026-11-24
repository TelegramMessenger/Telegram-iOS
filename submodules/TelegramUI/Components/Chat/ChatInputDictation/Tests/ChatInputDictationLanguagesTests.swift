import XCTest
@testable import ChatInputDictation
import ChatInputDictationEngine
import TelegramUIPreferences

final class ChatInputDictationLanguagesTests: XCTestCase {
    private func identifiers(_ languages: ChatInputDictationLanguages) -> [String] {
        return languages.locales.map { $0.identifier }
    }

    /// The guide's order (§6.1): the app's language, then the keyboards (the one up first).
    func testAppLeadsThenTheKeyboards() {
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: "en-US", appLanguage: "ru", keyboards: ["en-US", "ru-RU", "de-DE"])
        XCTAssertEqual(self.identifiers(languages), ["ru-RU", "en-US", "de-DE"])
    }

    /// The remembered language, the app's, the keyboards, the device's, the phone number's country: four at most.
    func testCandidateOrder() {
        let languages = ChatInputDictationLanguages.candidates(remembered: "uk", currentKeyboard: nil, appLanguage: "en", keyboards: ["ru", "en"], deviceLanguages: ["de"], phoneRegion: "UZ")
        XCTAssertEqual(self.identifiers(languages), ["uk", "en", "ru", "de"])
        let short = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: nil, appLanguage: "en", keyboards: [], deviceLanguages: ["en-GB"], phoneRegion: "UZ")
        XCTAssertEqual(self.identifiers(short), ["en-GB", "uz"])
    }

    func testRegionLanguages() {
        XCTAssertEqual(ChatInputDictationRegionLanguages.language(forRegion: "RU"), "ru")
        XCTAssertEqual(ChatInputDictationRegionLanguages.language(forRegion: "BR"), "pt")
        XCTAssertEqual(ChatInputDictationRegionLanguages.language(forRegion: "ua"), "uk")
        XCTAssertNil(ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: nil, appLanguage: nil, keyboards: [], phoneRegion: "FR").locales.first.flatMap { $0.identifier == "fr" ? $0 : nil })
        XCTAssertNil(ChatInputDictationRegionLanguages.language(forRegion: "FR"))
    }

    /// With the system recognizer off, Apple's languages aren't transcribed.
    func testFallbackOffDropsAppleLanguages() {
        let on = ChatInputDictationLanguages.transcribedLanguages(system: ["de-DE", "en-US"], packLanguages: ["en", "ru"], supportsTinyASR: true)
        XCTAssertEqual(on, ["de-DE", "en", "ru"])
        let off = ChatInputDictationLanguages.transcribedLanguages(system: ["de-DE", "en-US"], packLanguages: ["en", "ru"], supportsTinyASR: true, systemFallback: false)
        XCTAssertEqual(off, ["en", "ru"])
    }

    /// Dictation is on-device only (the user's decision, 2026-11-17): it writes the packs' languages and never Apple's,
    /// whatever the speech settings' stored `systemFallback` (on by default, its row gone), so a sure German can't reach
    /// Apple's recognizer (and its servers), and a German keyboard alone offers no dictation.
    func testTheSessionsLanguagesAreThePacksOnly() {
        let records = [
            SpeechModelRecord(documentId: 1, languages: ["tinylid"], version: 1, size: 10, fileName: "tinylid.bin.gz"),
            SpeechModelRecord(documentId: 3, languages: ["en", "ru", "uk"], version: 1, size: 10, fileName: "en-ru-uk.tzf.gz")
        ]
        XCTAssertTrue(SpeechRecognitionSettings.defaultSettings.systemFallback)
        let transcribed = ChatInputDictationLanguages.transcribedLanguages(catalog: SpeechModelCatalog(records: records), supportsTinyASR: true)
        XCTAssertEqual(transcribed, ["en", "ru", "uk"])
        XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(catalog: SpeechModelCatalog(records: records), supportsTinyASR: false), [])
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(appLanguage: "de", keyboards: ["de-DE"], transcribedLanguages: transcribed))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "de", keyboards: ["de-DE", "ru-RU"], transcribedLanguages: transcribed))
    }

    /// "Force SpeechAnalyzer" (the user, 2026-11-18): the languages SpeechAnalyzer supports are written too (those of a
    /// language no listed pack writes; the packs' own stay as labels), so dictation is offered for a German app or
    /// keyboard alone, and a German or French candidate stays.
    func testWithSpeechAnalyzerItsLanguagesAreWrittenToo() {
        // tinylid and the VAD listed: every dictation needs both (Apple's languages count only then).
        let records = [
            SpeechModelRecord(documentId: 1, languages: ["tinylid"], version: 1, size: 10, fileName: "tinylid.bin.gz"),
            SpeechModelRecord(documentId: 2, languages: ["silero-vad"], version: 1, size: 10, fileName: "silero-vad.bin.gz"),
            SpeechModelRecord(documentId: 3, languages: ["en", "ru", "uk"], version: 1, size: 10, fileName: "en-ru-uk.tzf.gz")
        ]
        let catalog = SpeechModelCatalog(records: records)
        let transcribed = ChatInputDictationLanguages.transcribedLanguages(catalog: catalog, supportsTinyASR: true, speechAnalyzerLocales: ["de_DE", "en_US", "fr_FR"])
        XCTAssertEqual(transcribed, ["de_DE", "fr_FR", "en", "ru", "uk"])
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "de", keyboards: [], transcribedLanguages: transcribed))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "pl", keyboards: ["fr-FR"], transcribedLanguages: transcribed))
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(appLanguage: "pl", keyboards: ["pl-PL"], transcribedLanguages: transcribed))
        let candidates = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: nil, appLanguage: "de", keyboards: ["fr-FR", "pl-PL", "ru-RU"], transcribedLanguages: transcribed)
        XCTAssertEqual(self.identifiers(candidates), ["de", "fr-FR", "ru-RU"])
        // Not forced (no locales): as before.
        XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(catalog: catalog, supportsTinyASR: true, speechAnalyzerLocales: []), ["en", "ru", "uk"])
    }

    /// The review of Force SpeechAnalyzer, M3: Apple's languages never offer dictation without tinylid and the VAD in
    /// the list (every dictation needs both): an empty list, or one without the VAD, writes nothing of Apple's.
    func testAppleLanguagesNeedTinyLIDAndTheVAD() {
        let empty = ChatInputDictationLanguages.transcribedLanguages(catalog: SpeechModelCatalog(records: []), supportsTinyASR: true, speechAnalyzerLocales: ["de_DE", "fr_FR"])
        XCTAssertEqual(empty, [])
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(appLanguage: "de", keyboards: ["de-DE"], transcribedLanguages: empty))
        let noVAD = SpeechModelCatalog(records: [
            SpeechModelRecord(documentId: 1, languages: ["tinylid"], version: 1, size: 10, fileName: "tinylid.bin.gz"),
            SpeechModelRecord(documentId: 3, languages: ["en", "ru", "uk"], version: 1, size: 10, fileName: "en-ru-uk.tzf.gz")
        ])
        XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(catalog: noVAD, supportsTinyASR: true, speechAnalyzerLocales: ["de_DE"]), ["en", "ru", "uk"])
    }

    /// M3: the live card's menu lists a language only Apple writes only when its Apple model is installed (one picked
    /// there has no tinylid); the packs' languages as before.
    func testTheMenuListsOnlyInstalledAppleLanguages() {
        let catalog = SpeechModelCatalog(records: [
            SpeechModelRecord(documentId: 1, languages: ["tinylid"], version: 1, size: 10, fileName: "tinylid.bin.gz"),
            SpeechModelRecord(documentId: 2, languages: ["silero-vad"], version: 1, size: 10, fileName: "silero-vad.bin.gz"),
            SpeechModelRecord(documentId: 3, languages: ["en", "ru", "uk"], version: 1, size: 10, fileName: "en-ru-uk.tzf.gz")
        ])
        let menu = ChatInputDictationLanguages.transcribedLanguages(catalog: catalog, supportsTinyASR: true, speechAnalyzerLocales: ["de_DE", "en_US", "fr_FR"], speechAnalyzerInstalled: ["fr", "ru"])
        XCTAssertEqual(menu, ["fr_FR", "en", "ru", "uk"])
        XCTAssertEqual(ChatInputDictationLanguages.transcribedLanguages(catalog: catalog, supportsTinyASR: true, speechAnalyzerLocales: ["de_DE"], speechAnalyzerInstalled: []), ["en", "ru", "uk"])
    }

    /// The marks and installed languages a test works on, its own: the app's are process-wide, and a heal for a failure
    /// would otherwise stay in them for every later test of the process (the review of fix pass 3, finding 5).
    private func withOwnMarks(_ body: () -> Void) {
        let marks = ChatInputDictationSpeechAnalyzer.installMarks
        let installed = ChatInputDictationSpeechAnalyzer.installedLanguages
        defer {
            ChatInputDictationSpeechAnalyzer.installMarks = marks
            ChatInputDictationSpeechAnalyzer.installedLanguages = installed
        }
        ChatInputDictationSpeechAnalyzer.installMarks = SpeechAnalyzerInstallMarks()
        body()
    }

    /// The review of fix pass 2, M3 and I2: a language counted as installed only through a "nothing to install" mark
    /// whose model then didn't run leaves the installed languages the menu lists; one whose model reads installed (no
    /// mark) stays. After a definite failure, a later "nothing to install" answer doesn't mark it again in the launch.
    func testAHealedMarkLeavesTheMenusInstalledLanguages() {
        self.withOwnMarks {
            ChatInputDictationSpeechAnalyzer.installedLanguages = ["ko", "ja"]
            XCTAssertTrue(ChatInputDictationSpeechAnalyzer.markInstalled(Locale(identifier: "ko_KR")))
            ChatInputDictationSpeechAnalyzer.nothingToInstallFailed(language: "ko", why: "a test", miss: .failed)
            XCTAssertEqual(ChatInputDictationSpeechAnalyzer.installedLanguages, ["ja"])
            ChatInputDictationSpeechAnalyzer.nothingToInstallFailed(language: "ja", why: "a test", miss: .failed)
            XCTAssertEqual(ChatInputDictationSpeechAnalyzer.installedLanguages, ["ja"])
            XCTAssertFalse(ChatInputDictationSpeechAnalyzer.markInstalled(Locale(identifier: "ko_KR")))
            XCTAssertFalse(ChatInputDictationSpeechAnalyzer.installMarks.contains("ko_KR"))
        }
    }

    /// tinyasr 3's Uzbek pack writes Latin, Cyrillic or Mixed ("uz-Latn", "uz-Cyrl", "uz-Latin-Russian"), tinylid says
    /// only "uz". The user, 2026-11-21: "By keyboard, else Latin": the current keyboard if it is Uzbek, else the first
    /// enabled Uzbek one; Cyrillic when that keyboard is, else Latin.
    func testUzbekIsWrittenInTheKeyboardsScript() {
        XCTAssertEqual(ChatInputDictationLanguages.preferredPackCodes(currentKeyboard: "uz-Cyrl", keyboards: ["en-US", "uz-Cyrl"], chosen: [:]), ["uz": "uz-Cyrl"])
        XCTAssertEqual(ChatInputDictationLanguages.preferredPackCodes(currentKeyboard: "en-US", keyboards: ["en-US", "ru-RU", "uz-Cyrl-UZ"], chosen: [:]), ["uz": "uz-Cyrl"])
        XCTAssertEqual(ChatInputDictationLanguages.preferredPackCodes(currentKeyboard: "uz-Latn", keyboards: ["uz-Cyrl"], chosen: [:]), ["uz": "uz-Latn"])
        XCTAssertEqual(ChatInputDictationLanguages.preferredPackCodes(currentKeyboard: nil, keyboards: ["uz_UZ"], chosen: [:]), ["uz": "uz-Latn"])
        XCTAssertEqual(ChatInputDictationLanguages.preferredPackCodes(currentKeyboard: "ru-RU", keyboards: ["en-US", "ru-RU"], chosen: [:]), ["uz": "uz-Latn"])
    }

    /// A variant picked in Speech to Text (the user, 2026-11-24) wins over the keyboard rule, for any language.
    func testAPickedVariantWinsOverTheKeyboard() {
        XCTAssertEqual(ChatInputDictationLanguages.preferredPackCodes(currentKeyboard: "uz-Cyrl", keyboards: ["uz-Cyrl"], chosen: ["uz": "uz-Latin-Russian"]), ["uz": "uz-Latin-Russian"])
        XCTAssertEqual(ChatInputDictationLanguages.preferredPackCodes(currentKeyboard: nil, keyboards: [], chosen: ["uz": "uz-Cyrl", "xx": "xx-Yyyy"]), ["uz": "uz-Cyrl", "xx": "xx-Yyyy"])
    }

    /// Deferred minor 1 (the user, 2026-11-21: "Do the deferred minors"): a read of the installed languages that began
    /// before a heal leaves the healed language out of what it lands with (it saw the mark), so the menu doesn't offer it
    /// again until the next read; one marked again since stays.
    func testARunningReadLeavesOutALanguageHealedMeanwhile() {
        self.withOwnMarks {
            XCTAssertTrue(ChatInputDictationSpeechAnalyzer.markInstalled(Locale(identifier: "ko_KR")))
            XCTAssertTrue(ChatInputDictationSpeechAnalyzer.markInstalled(Locale(identifier: "pl_PL")))
            let atStart = ChatInputDictationSpeechAnalyzer.installMarks.unmarkCount
            ChatInputDictationSpeechAnalyzer.nothingToInstallFailed(language: "ko", why: "a test", miss: .failed)
            ChatInputDictationSpeechAnalyzer.nothingToInstallFailed(language: "pl", why: "a test", miss: .timedOut)
            XCTAssertTrue(ChatInputDictationSpeechAnalyzer.markInstalled(Locale(identifier: "pl_PL")))
            XCTAssertEqual(ChatInputDictationSpeechAnalyzer.installedAfterRead(["ko", "pl", "ja"], healsBeforeRead: atStart), ["pl", "ja"])
        }
    }

    /// Deferred minor 2: a pass that went without progress after it had written words ran (Apple's answer to the finish
    /// sometimes never comes after silence), so it heals nothing; one that wrote nothing heals as a timeout.
    func testAPassThatWroteBeforeItStalledHealsNothing() {
        XCTAssertNil(ChatInputDictationSpeechAnalyzer.missAfterNoProgress(wroteSomething: true))
        XCTAssertEqual(ChatInputDictationSpeechAnalyzer.missAfterNoProgress(wroteSomething: false), .timedOut)
    }

    /// The review of fix pass 3, finding 1 (the user, 2026-11-21): a timeout's heal leaves the menu and the asked-for
    /// installs as a failure's does, but the next "nothing to install" answer counts the language as installed again.
    func testATimedOutHealCountsTheLanguageAgainAtTheNextAnswer() {
        self.withOwnMarks {
            ChatInputDictationSpeechAnalyzer.installedLanguages = ["pl", "ja"]
            XCTAssertTrue(ChatInputDictationSpeechAnalyzer.markInstalled(Locale(identifier: "pl_PL")))
            ChatInputDictationSpeechAnalyzer.nothingToInstallFailed(language: "pl", why: "a test", miss: .timedOut)
            XCTAssertEqual(ChatInputDictationSpeechAnalyzer.installedLanguages, ["ja"])
            XCTAssertFalse(ChatInputDictationSpeechAnalyzer.installMarks.contains("pl_PL"))
            XCTAssertTrue(ChatInputDictationSpeechAnalyzer.markInstalled(Locale(identifier: "pl_PL")))
            XCTAssertTrue(ChatInputDictationSpeechAnalyzer.installMarks.contains("pl_PL"))
        }
    }

    /// I1: the person's dictation languages, from the raw sources (not the four candidates, not filtered by what is
    /// written): an install never releases their Apple reservations. A menu pick keeps them.
    func testThePersonsLanguagesComeFromTheRawSources() {
        let languages = ChatInputDictationLanguages.candidates(remembered: "uk", currentKeyboard: "pl-PL", appLanguage: "en", keyboards: ["ru-RU", "emoji", "de-DE", "fr-FR"], deviceLanguages: ["it-IT", "es"], phoneRegion: "UZ", transcribedLanguages: ["en", "ru", "uk"])
        XCTAssertEqual(self.identifiers(languages), ["uk", "en", "ru-RU"])
        XCTAssertEqual(languages.userLanguages, ["uk", "en", "pl", "ru", "de", "fr", "it", "es"])
        let picked = languages.picked(Locale(identifier: "de-DE"))
        XCTAssertEqual(self.identifiers(picked), ["de-DE"])
        XCTAssertFalse(picked.identifiesLanguage)
        XCTAssertEqual(picked.userLanguages, languages.userLanguages)
    }

    /// M-c (the review of the flag's fix pass): the speech settings' enabled languages are the person's too, with
    /// Auto-Detect on as well (they stay stored), so an install never releases their Apple reservations. They don't
    /// become candidates.
    func testThePersonsLanguagesIncludeTheEnabledOnes() {
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: "en-US", appLanguage: "en", keyboards: [], deviceLanguages: ["en"], transcribedLanguages: ["en", "ru", "uk"], enabledLanguages: ["uz", "es-ES"])
        XCTAssertEqual(self.identifiers(languages), ["en-US"])
        XCTAssertEqual(languages.userLanguages, ["en", "uz", "es"])
        XCTAssertEqual(ChatInputDictationLanguages.userLanguages(remembered: nil, appLanguage: nil, currentKeyboard: nil, keyboards: [], deviceLanguages: [], enabledLanguages: ["ru", "emoji"]), ["ru"])
    }

    /// A language picked from the live card's menu is written as it is: no language identification switches away.
    func testAPickedLanguageIsNotIdentified() {
        XCTAssertTrue(ChatInputDictationLanguages(locales: [Locale(identifier: "ru-RU")]).identifiesLanguage)
        let picked = ChatInputDictationLanguages(locales: [Locale(identifier: "ru-RU")], identifiesLanguage: false)
        XCTAssertFalse(picked.identifiesLanguage)
        XCTAssertNotEqual(picked, ChatInputDictationLanguages(locales: [Locale(identifier: "ru-RU")]))
    }

    func testDictationIsNotOfferedWithoutPackOrFallback() {
        let transcribed = ChatInputDictationLanguages.transcribedLanguages(system: ["de-DE"], packLanguages: ["en", "ru"], supportsTinyASR: true, systemFallback: false)
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(appLanguage: "de", keyboards: ["de-DE"], transcribedLanguages: transcribed))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "de", keyboards: ["de-DE", "ru-RU"], transcribedLanguages: transcribed))
    }

    func testRememberedLeads() {
        let languages = ChatInputDictationLanguages.candidates(remembered: "ru-RU", currentKeyboard: "en-US", appLanguage: "en", keyboards: ["en-US", "ru-RU"])
        XCTAssertEqual(self.identifiers(languages), ["ru-RU", "en-US"])
    }

    func testIdentifiedLanguageMatchesItsLocaleInAnyForm() {
        XCTAssertTrue(ChatInputDictationLanguages.isSameLanguage("ru_RU", "ru-RU"))
        XCTAssertTrue(ChatInputDictationLanguages.isSameLanguage("ru", "ru-RU"))
        XCTAssertFalse(ChatInputDictationLanguages.isSameLanguage("uk-UA", "ru-RU"))
    }

    func testEmojiAndDictationKeyboardsAreNotLanguages() {
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: "emoji", appLanguage: "en", keyboards: ["emoji", "dictation"])
        XCTAssertEqual(self.identifiers(languages), ["en"])
    }

    func testAtMostFourAtOnce() {
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: "en-US", appLanguage: "ru", keyboards: ["de-DE", "fr-FR", "es-ES", "it-IT"])
        XCTAssertEqual(languages.locales.count, ChatInputDictationLanguages.maximumCount)
    }

    func testOfferedInTheLanguagesTranscribed() {
        let transcribed = ["ru-RU", "pt_BR", "en-US"]
        // English is no longer offered regardless: only when something transcribes it.
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(appLanguage: "en", keyboards: [], transcribedLanguages: []))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "ru", keyboards: [], transcribedLanguages: transcribed))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "pt-br", keyboards: [], transcribedLanguages: transcribed))
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(appLanguage: "uz", keyboards: ["uz-UZ", "emoji"], transcribedLanguages: transcribed))
    }

    func testAnUzbekWithARussianKeyboardDictatesInRussian() {
        let transcribed = ["ru-RU", "en-US"]
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "uz", keyboards: ["uz-UZ", "ru-RU"], transcribedLanguages: transcribed))
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: "uz-UZ", appLanguage: "uz", keyboards: ["uz-UZ", "ru-RU"], transcribedLanguages: transcribed)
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
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "uz", keyboards: ["uz-UZ"], transcribedLanguages: transcribed))
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: "uz-UZ", appLanguage: "uz", keyboards: ["uz-UZ", "ru-RU"], transcribedLanguages: transcribed)
        XCTAssertEqual(languages.locales.map(\.identifier), ["uz-UZ", "ru-RU"])
    }

    func testEnglishOfferedOnlyWhenTranscribed() {
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(appLanguage: "en", keyboards: [], transcribedLanguages: ["de-DE"]))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "en", keyboards: [], transcribedLanguages: ["en"]))
    }

    func testNoFallbackToAnUntranscribedCurrentLocale() {
        // Nothing the person uses is transcribed: no candidates at all, never Locale.current's language behind the
        // rules' back.
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: nil, appLanguage: "uz", keyboards: ["uz-UZ"], transcribedLanguages: ["de-DE"])
        XCTAssertTrue(languages.locales.allSatisfy { ChatInputDictationLanguages.isSameLanguage($0.identifier, "de-DE") })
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
}
