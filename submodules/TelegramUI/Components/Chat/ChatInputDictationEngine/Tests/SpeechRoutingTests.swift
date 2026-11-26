import Foundation
import XCTest
import ChatInputDictationEngine

/// The guide's routes (§6): the starting route with the sibling rule, `routeFor`, `routeAmong`, and when a route is
/// another one.
final class SpeechRoutingTests: XCTestCase {
    private let enru = TinyASRPack(name: "en-ru-uk", languages: ["en", "ru", "uk"])
    private let esitpt = TinyASRPack(name: "en-es-it-pt", languages: ["es", "it", "pt"])
    private let uz = TinyASRPack(name: "uz-v3", languages: ["uz"])

    private func routing(candidates: [String], packs: [TinyASRPack]? = nil, downloaded: Set<TinyASRPack> = [], system: Set<String> = [], siblingRule: Bool = true) -> SpeechRouting {
        return SpeechRouting(packs: packs ?? [self.enru, self.esitpt, self.uz], downloaded: downloaded, candidates: candidates, systemLanguages: system, siblingRule: siblingRule)
    }

    /// One language per tinyasr session or file (the user, 2026-11-24: "It is important that we pass only one language
    /// to tinyasr"; a session in en,ru sometimes lost one language's text): every route carries one language. The
    /// starting route is the first candidate's alone, on the pack holding most candidates; `routeAmong` takes the most
    /// likely language a pack can take. Another language of the same pack is another route (a replay in it).
    func testEveryRouteHasOneLanguage() {
        XCTAssertEqual(self.routing(candidates: ["en", "ru"]).startingRoute(), .pack(self.enru, languages: ["en"]))
        XCTAssertEqual(self.routing(candidates: ["ru", "uk", "en"]).startingRoute(), .pack(self.enru, languages: ["ru"]))
        XCTAssertEqual(self.routing(candidates: ["en", "ru"]).routeAmong(["ru": 0.5, "uk": 0.3, "en": 0.15], current: .pack(self.enru, languages: ["en"])), .pack(self.enru, languages: ["ru"]))
        XCTAssertTrue(SpeechRoute.pack(self.enru, languages: ["ru"]).differs(from: .pack(self.enru, languages: ["en"])))
        XCTAssertFalse(SpeechRoute.pack(self.enru, languages: ["ru"]).differs(from: .pack(self.enru, languages: ["ru"])))
    }

    /// An unsure verdict (`routeAmong`, the stop's last verdict) keeps the current language when it was confirmed (at the
    /// stop only `other`'s fallback can have been) and is nearly as likely as the most likely one (within
    /// `keepCurrentMargin`, 0.10) on the same pack: with one language per route, taking the most likely alone would replace
    /// the live text with a pass in a language tinylid wasn't sure of (en 0.40 over ru 0.35 overwrote a Russian dictation
    /// with an English pass). An unconfirmed starting language isn't kept (the review of the one-language change, finding 2:
    /// it protected a language tinylid never confirmed). Before, the current language was added to the route's and
    /// tinyasr chose.
    func testAnUnsureVerdictKeepsTheCurrentLanguage() {
        let routing = self.routing(candidates: ["en", "ru"])
        XCTAssertEqual(routing.routeAmong(["en": 0.40, "ru": 0.35, "uk": 0.15], current: .pack(self.enru, languages: ["ru"]), keepingCurrent: true), .pack(self.enru, languages: ["ru"]))
        // Not confirmed: the most likely one.
        XCTAssertEqual(routing.routeAmong(["en": 0.40, "ru": 0.35, "uk": 0.15], current: .pack(self.enru, languages: ["ru"]), keepingCurrent: false), .pack(self.enru, languages: ["en"]))
        // Far less likely or under the floor: the most likely one; on a pack not on the device and no candidate's: none.
        XCTAssertEqual(routing.routeAmong(["ru": 0.50, "uk": 0.30, "en": 0.15], current: .pack(self.enru, languages: ["en"]), keepingCurrent: true), .pack(self.enru, languages: ["ru"]))
        XCTAssertEqual(routing.routeAmong(["en": 0.60, "uk": 0.30], current: .pack(self.enru, languages: ["ru"]), keepingCurrent: true), .pack(self.enru, languages: ["en"]))
        XCTAssertNil(routing.routeAmong(["es": 0.50, "pt": 0.40, "ru": 0.05], current: .pack(self.enru, languages: ["ru"]), keepingCurrent: true))
        XCTAssertEqual(routing.routeAmong(["en": 0.40, "ru": 0.35], current: nil), .pack(self.enru, languages: ["en"]))
    }

    /// With one language per route, `routeAmong` takes the most likely language a pack can take, then its pack (the
    /// current one when it writes it, else a downloaded one, else the server's first), no longer the pack holding most
    /// of the share (the review of the one-language change, finding 3: ru 0.42 lost to es 0.30 because es and pt summed
    /// 0.58).
    func testRouteAmongTakesTheMostLikelyLanguage() {
        let routing = self.routing(candidates: ["en", "ru"])
        XCTAssertEqual(routing.routeAmong(["ru": 0.42, "es": 0.30, "pt": 0.28], current: .pack(self.enru, languages: ["en"])), .pack(self.enru, languages: ["ru"]))
        // A language only a downloaded pack beside the server's first writes: the downloaded one.
        let other = TinyASRPack(name: "other-es", languages: ["es"])
        let withDownloaded = SpeechRouting(packs: [self.enru, self.esitpt, other], downloaded: [other], candidates: ["en"], systemLanguages: [], siblingRule: true)
        XCTAssertEqual(withDownloaded.routeAmong(["es": 0.40, "ru": 0.30], current: .pack(self.enru, languages: ["en"])), .pack(other, languages: ["es"]))
        // The current pack before the downloaded one and the server's first (the re-review, finding 4).
        let current = SpeechRouting(packs: [self.enru, self.esitpt, other], downloaded: [self.esitpt], candidates: ["es"], systemLanguages: [], siblingRule: true)
        XCTAssertEqual(current.routeAmong(["es": 0.40, "ru": 0.30], current: .pack(other, languages: ["es"])), .pack(other, languages: ["es"]))
    }

    /// The guide's §7.3: "a model that isn't downloaded counts only for a candidate language". An unsure verdict doesn't
    /// download a model for a language the person doesn't use (a voice message came out in Spanish, downloading it, where
    /// before en-ru-uk wrote it), nor pick one the stop's pass can't run (a dictation's file pass writes nothing with a
    /// pack not on the device): the re-review of the one-language fixes, finding 1.
    func testRouteAmongCountsAModelNotDownloadedOnlyForACandidate() {
        let candidates = ["ru", "en"]
        let enruDownloaded = SpeechRouting(packs: [self.enru, self.esitpt], downloaded: [self.enru], candidates: candidates, systemLanguages: [], siblingRule: true)
        XCTAssertEqual(enruDownloaded.routeAmong(["es": 0.34, "uk": 0.33, "ru": 0.25], current: nil), .pack(self.enru, languages: ["uk"]))
        let bothDownloaded = SpeechRouting(packs: [self.enru, self.esitpt], downloaded: [self.enru, self.esitpt], candidates: candidates, systemLanguages: [], siblingRule: true)
        XCTAssertEqual(bothDownloaded.routeAmong(["es": 0.34, "uk": 0.33, "ru": 0.25], current: nil), .pack(self.esitpt, languages: ["es"]))
        // Nothing downloaded: candidates only.
        let noneDownloaded = SpeechRouting(packs: [self.enru, self.esitpt], downloaded: [], candidates: candidates, systemLanguages: [], siblingRule: true)
        XCTAssertEqual(noneDownloaded.routeAmong(["pt": 0.30, "ru": 0.25, "uk": 0.20], current: nil), .pack(self.enru, languages: ["ru"]))
        XCTAssertNil(noneDownloaded.routeAmong(["es": 0.60, "pt": 0.30], current: nil))
    }

    /// An unsure verdict doesn't fall to a language weaker than one it may not take: none when a language whose pack
    /// isn't on the device (and isn't a candidate's) is likelier than everything the chosen pack writes at the floor (the
    /// review of b71bb46562, finding 2: `other` 0.6, es 0.3, en 0.1 ran an English pass over a Russian dictation, where
    /// the absent pack's pass had written nothing and the live text stayed). Nil: the stop keeps its live text. The
    /// pack's whole share counts: es 0.34 beside uk 0.33 and ru 0.25 goes to en-ru-uk
    /// (`testRouteAmongCountsAModelNotDownloadedOnlyForACandidate`).
    func testAnUnsureVerdictDoesntFallToAWeakerLanguage() {
        let routing = SpeechRouting(packs: [self.enru, self.esitpt], downloaded: [self.enru], candidates: ["en", "ru"], systemLanguages: [], siblingRule: true)
        XCTAssertNil(routing.routeAmong(["other": 0.6, "es": 0.3, "en": 0.1], current: .pack(self.enru, languages: ["ru"]), keepingCurrent: true))
        XCTAssertNil(routing.routeAmong(["es": 0.59, "uk": 0.2], current: nil))
        XCTAssertTrue(routing.writesAtFloor(["other": 0.6, "es": 0.3]))
        XCTAssertFalse(routing.writesAtFloor(["other": 0.8, "es": 0.05, "de": 0.15]))
    }

    /// The current pack runs, so its languages count as on the device whatever the routing's `downloaded` says (it is
    /// read once, as a dictation starts; the review of b71bb46562, finding 3: a pack that downloaded during the first
    /// dictation counted as absent at its stop).
    func testTheCurrentPacksLanguagesCount() {
        let routing = SpeechRouting(packs: [self.enru, self.esitpt], downloaded: [], candidates: ["en"], systemLanguages: [], siblingRule: true)
        XCTAssertEqual(routing.routeAmong(["uk": 0.55, "ru": 0.40], current: .pack(self.enru, languages: ["en"])), .pack(self.enru, languages: ["uk"]))
    }

    /// The current language is kept only against a language of its own pack (the re-review, finding 2: the margin kept
    /// it against another pack's, which undid "routeAmong first" for a Portuguese phrase after `other` confirmed
    /// Russian).
    func testTheCurrentLanguageIsKeptOnlyAgainstItsOwnPack() {
        let routing = SpeechRouting(packs: [self.enru, self.esitpt], downloaded: [self.enru, self.esitpt], candidates: ["en", "ru"], systemLanguages: [], siblingRule: true)
        XCTAssertEqual(routing.routeAmong(["es": 0.45, "ru": 0.40], current: .pack(self.enru, languages: ["ru"]), keepingCurrent: true), .pack(self.esitpt, languages: ["es"]))
        XCTAssertEqual(routing.routeAmong(["en": 0.45, "ru": 0.40], current: .pack(self.enru, languages: ["ru"]), keepingCurrent: true), .pack(self.enru, languages: ["ru"]))
    }

    /// The guide's §7.1: the language tinylid was last sure of in the person's speech starts the next dictation, through
    /// `route(for:)` (it isn't a candidate any more): a downloaded pack with it first, else one to download.
    func testTheRememberedLanguageStartsTheDictation() {
        let routing = self.routing(candidates: ["en"])
        XCTAssertEqual(routing.startingRoute(remembered: "ru"), .pack(self.enru, languages: ["ru"]))
        XCTAssertEqual(routing.startingRoute(remembered: "es"), .pack(self.esitpt, languages: ["es"]))
        // One no pack writes: the candidates as before.
        XCTAssertEqual(routing.startingRoute(remembered: "pl"), .pack(self.enru, languages: ["en"]))
    }

    /// The guide's §7.1: no candidate any pack writes (a Polish keyboard alone): the first downloaded pack, else the
    /// first listed, in its first language (one language per route), where tinylid takes it from there. Before, there
    /// was no route.
    func testWithNoKnownCandidateTheFirstPackStarts() {
        XCTAssertEqual(self.routing(candidates: ["pl"]).startingRoute(), .pack(self.enru, languages: ["en"]))
        XCTAssertEqual(self.routing(candidates: [], downloaded: [self.esitpt]).startingRoute(), .pack(self.esitpt, languages: ["es"]))
        XCTAssertNil(self.routing(candidates: ["pl"], packs: []).startingRoute())
    }

    /// The guide's §7.1 and §3.3: of the packs writing the first candidate, the best for it first (`1000 × quality`),
    /// before the one holding more candidates or a downloaded one. A small uz-ru pack (a bare "uz", quality 2) and the
    /// Uzbek model (uz-Latn and uz-Cyrl, 5): Uzbek starts on the Uzbek model although uz-ru holds Russian too and is on
    /// the device.
    func testTheStartingRouteTakesTheBestModelOfTheLanguage() {
        let uzru = TinyASRPack(name: "uz-ru", languages: ["uz", "ru"])
        let qualities: [TinyASRPack: [String: Int]] = [uzru: ["uz": 2, "ru": 2], self.uz: ["uz": 5]]
        let routing = SpeechRouting(packs: [uzru, self.uz], downloaded: [uzru], candidates: ["uz", "ru"], systemLanguages: [], siblingRule: true, qualities: qualities)
        XCTAssertEqual(routing.startingRoute(), .pack(self.uz, languages: ["uz"]))
        // Equal quality: the rule as before (more candidates, then downloaded).
        let equal = SpeechRouting(packs: [uzru, self.uz], downloaded: [], candidates: ["uz", "ru"], systemLanguages: [], siblingRule: true, qualities: [uzru: ["uz": 2], self.uz: ["uz": 2]])
        XCTAssertEqual(equal.startingRoute(), .pack(uzru, languages: ["uz"]))
    }

    /// The guide's §7.2, step 3: a pack to download for a language is the model of it (the best for it, §3.3), not the
    /// server's first that writes it.
    func testAPackToDownloadIsTheBestModelOfTheLanguage() {
        let uzru = TinyASRPack(name: "uz-ru", languages: ["uz", "ru"])
        let qualities: [TinyASRPack: [String: Int]] = [uzru: ["uz": 2, "ru": 2], self.uz: ["uz": 5]]
        let routing = SpeechRouting(packs: [uzru, self.uz], downloaded: [], candidates: ["ru"], systemLanguages: [], siblingRule: true, qualities: qualities)
        XCTAssertEqual(routing.route(for: "uz", current: nil, isSure: true), .pack(self.uz, languages: ["uz"]))
        // On the device, a pack writing it still comes before a better one to download (§7.2, step 2).
        let downloaded = SpeechRouting(packs: [uzru, self.uz], downloaded: [uzru], candidates: ["ru"], systemLanguages: [], siblingRule: true, qualities: qualities)
        XCTAssertEqual(downloaded.route(for: "uz", current: nil, isSure: true), .pack(uzru, languages: ["uz"]))
    }

    /// The user, 2026-11-26 (not the guide's §7.2, which listed every language a listed model writes): tinylid hears the
    /// keyboards' languages, the system language and the languages of the models on the device, each only when a model
    /// writes it, once each, in that order.
    func testTinylidHearsTheKeyboardsTheSystemAndTheDownloadedModels() {
        let routing = self.routing(candidates: ["ru"], downloaded: [self.esitpt])
        XCTAssertEqual(routing.identifiableLanguages(keyboardLanguages: ["ru", "be"], systemLanguage: "en"), ["ru", "en", "es", "it", "pt"])
    }

    /// No keyboard language a model writes and nothing downloaded: the system language alone, or nothing (tinylid then
    /// answers only `other`).
    func testNothingDownloadedAndNoKeyboardAModelWritesLeavesTheSystemLanguage() {
        let routing = self.routing(candidates: [])
        XCTAssertEqual(routing.identifiableLanguages(keyboardLanguages: ["be"], systemLanguage: "en"), ["en"])
        XCTAssertEqual(routing.identifiableLanguages(keyboardLanguages: [], systemLanguage: "be"), [])
    }

    /// A downloaded model brings its other languages (en-ru-uk: English, Ukrainian), and the close fold still takes
    /// Ukrainian off for a Russian keyboard.
    func testADownloadedModelsCloseLanguageStillFolds() {
        let routing = self.routing(candidates: ["ru"], downloaded: [self.enru])
        let listed = routing.identifiableLanguages(keyboardLanguages: ["ru"], systemLanguage: nil)
        XCTAssertEqual(listed, ["ru", "en", "uk"])
        XCTAssertEqual(routing.closeFolds(among: listed, keyboardLanguages: ["ru"], closeLanguage: SpeechRoutingTests.close), ["uk": "ru"])
    }

    /// The review of 0e6f2ae4ad: none of the person's languages has a model and none is on the device — the dictation is
    /// unavailable, not tinylid with an empty list (`tinylid_restrict` reads an empty list as no limit) or a start on
    /// whichever model the server lists first.
    func testNoneOfThePersonsLanguagesHasAModelIsUnavailable() {
        let routing = self.routing(candidates: [])
        XCTAssertNil(routing.dictationLanguageList(keyboardLanguages: [], systemLanguage: "be", remembered: nil, closeLanguage: nil))
    }

    /// No keyboard language a model writes, the system language one: the dictation starts in it (not on the first model
    /// the server lists).
    func testWithNoCandidateTheDictationStartsInTheListsFirstLanguage() {
        let list = self.routing(candidates: []).dictationLanguageList(keyboardLanguages: [], systemLanguage: "es", remembered: nil, closeLanguage: nil)
        XCTAssertEqual(list?.languages, ["es"])
        XCTAssertEqual(list?.candidates, ["es"])
    }

    /// A remembered language is folded first, then kept only when it is in the list; the candidates stay the keyboards'.
    func testTheRememberedLanguageIsFoldedThenKeptOnlyInTheList() {
        let routing = self.routing(candidates: ["ru"], downloaded: [self.enru])
        let folded = routing.dictationLanguageList(keyboardLanguages: ["ru"], systemLanguage: nil, remembered: "uk", closeLanguage: SpeechRoutingTests.close)
        XCTAssertEqual(folded?.languages, ["ru", "en"])
        XCTAssertEqual(folded?.folds, ["uk": "ru"])
        XCTAssertEqual(folded?.remembered, "ru")
        XCTAssertEqual(folded?.candidates, ["ru"])
        let outside = routing.dictationLanguageList(keyboardLanguages: ["ru"], systemLanguage: nil, remembered: "es", closeLanguage: SpeechRoutingTests.close)
        XCTAssertNil(outside?.remembered)
        XCTAssertNotNil(outside)
    }

    /// tinylid's close groups, as far as these tests need them: Ukrainian and Russian.
    private static func close(_ language: String, among languages: [String]) -> String? {
        guard let sister = ["uk": "ru", "ru": "uk"][language], languages.contains(sister) else {
            return nil
        }
        return sister
    }

    /// The user, 2026-11-26: Ukrainian with a Russian keyboard and no Ukrainian one is left out of tinylid's list (it
    /// counts as Russian); Spanish, on a model with English but not close to it, stays.
    func testUkrainianFoldsOntoARussianKeyboard() {
        let routing = self.routing(candidates: ["en", "ru"], downloaded: [self.enru, self.esitpt])
        let listed = routing.identifiableLanguages(keyboardLanguages: ["en", "ru"], systemLanguage: nil)
        let folds = routing.closeFolds(among: listed, keyboardLanguages: ["en", "ru"], closeLanguage: SpeechRoutingTests.close)
        XCTAssertEqual(folds, ["uk": "ru"])
        XCTAssertEqual(listed.filter { folds[$0] == nil }, ["en", "ru", "es", "it", "pt"])
    }

    /// The rule is the same both ways: with only a Ukrainian keyboard, Russian counts as Ukrainian.
    func testRussianFoldsOntoAUkrainianKeyboard() {
        let routing = self.routing(candidates: ["uk"], downloaded: [self.enru])
        let listed = routing.identifiableLanguages(keyboardLanguages: ["uk"], systemLanguage: nil)
        XCTAssertEqual(routing.closeFolds(among: listed, keyboardLanguages: ["uk"], closeLanguage: SpeechRoutingTests.close), ["ru": "uk"])
    }

    func testBothKeyboardsFoldNothing() {
        let routing = self.routing(candidates: ["ru", "uk"], downloaded: [self.enru])
        let listed = routing.identifiableLanguages(keyboardLanguages: ["ru", "uk"], systemLanguage: nil)
        XCTAssertEqual(routing.closeFolds(among: listed, keyboardLanguages: ["ru", "uk"], closeLanguage: SpeechRoutingTests.close), [:])
    }

    /// Only a language on a model that writes a keyboard language is asked about: with an English keyboard, those of
    /// en-ru-uk and en-es-it-pt, not Uzbek (uz-v3 doesn't write English here).
    func testALanguageNotSharingAPackIsNotAskedAbout() {
        var asked: [String] = []
        let routing = self.routing(candidates: ["en"], downloaded: [self.enru, self.esitpt, self.uz])
        let listed = routing.identifiableLanguages(keyboardLanguages: ["en"], systemLanguage: nil)
        let folds = routing.closeFolds(among: listed, keyboardLanguages: ["en"], closeLanguage: { language, among in
            asked.append(language)
            XCTAssertEqual(among, ["en"])
            return nil
        })
        XCTAssertEqual(folds, [:])
        XCTAssertEqual(asked, ["ru", "uk", "es", "it", "pt"])
    }

    /// The guide's §3.1: once a model is loaded, its file's own languages win over its record's. The Uzbek model writes
    /// English, which its record ("uz") and its name ("uz-v3") don't say: on it, English is a language of its own (no
    /// download of en-ru-uk), and a file without a language its record lists no longer gets it.
    func testALoadedFilesOwnLanguagesWinOverItsRecords() {
        let packs = [self.enru, self.esitpt, self.uz]
        let onUzbek = SpeechRoute.pack(self.uz, languages: ["uz"])
        let byRecord = SpeechRouting(packs: packs, downloaded: [self.uz], candidates: ["uz"], systemLanguages: [], siblingRule: true)
        XCTAssertEqual(byRecord.route(for: "en", current: onUzbek, isSure: true), .pack(self.enru, languages: ["en"]))
        let byFile = SpeechRouting(packs: packs, downloaded: [self.uz], candidates: ["uz"], systemLanguages: [], siblingRule: true, fileLanguages: [self.uz: ["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"]])
        XCTAssertEqual(byFile.route(for: "en", current: onUzbek, isSure: true), .pack(self.uz, languages: ["en"]))
        XCTAssertEqual(byFile.route(for: "uz", current: nil, isSure: true), .pack(self.uz, languages: ["uz"]))
        // Wins, not adds: a file that doesn't write Italian (a made-up one) isn't routed Italian however its record reads.
        let onSpanish = SpeechRoute.pack(self.esitpt, languages: ["es"])
        let withoutItalian = SpeechRouting(packs: packs, downloaded: [self.esitpt], candidates: ["es"], systemLanguages: [], siblingRule: true, fileLanguages: [self.esitpt: ["en", "es", "pt"]])
        XCTAssertNil(withoutItalian.route(for: "it", current: onSpanish, isSure: true))
    }

    /// The review of phase 3, finding 1: a language a pack writes by its file's name (English on en-es-it-pt; the server
    /// lists English only on en-ru-uk) or by its loaded file's list has its codes' quality (§3.3: a bare code is 2), not
    /// 0. English with a Spanish keyboard starts on en-es-it-pt, which writes both, as before the quality order; on a
    /// loaded Uzbek model English stays on it.
    func testALanguageAPackWritesByNameOrFileHasItsCodesQuality() {
        let qualities: [TinyASRPack: [String: Int]] = [self.enru: ["en": 2, "ru": 2, "uk": 2], self.esitpt: ["es": 2, "it": 2, "pt": 2], self.uz: ["uz": 7]]
        let byName = SpeechRouting(packs: [self.enru, self.esitpt], downloaded: [self.esitpt], candidates: ["en", "es"], systemLanguages: [], siblingRule: true, qualities: qualities)
        XCTAssertEqual(byName.startingRoute(), .pack(self.esitpt, languages: ["en"]))
        let byFile = SpeechRouting(packs: [self.enru, self.uz], downloaded: [self.uz], candidates: ["en", "uz"], systemLanguages: [], siblingRule: true, qualities: qualities, fileLanguages: [self.uz: ["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"]])
        XCTAssertEqual(byFile.startingRoute(), .pack(self.uz, languages: ["en"]))
        // The file's codes win for its quality too: three Uzbek variants, 7; a bare "uz" record beside it stays 2.
        let uzru = TinyASRPack(name: "uz-ru", languages: ["uz", "ru"])
        let loaded = SpeechRouting(packs: [uzru, self.uz], downloaded: [uzru, self.uz], candidates: ["uz", "ru"], systemLanguages: [], siblingRule: true, qualities: [uzru: ["uz": 2, "ru": 2], self.uz: ["uz": 2]], fileLanguages: [self.uz: ["uz-Latn", "uz-Latin-Russian", "uz-Cyrl"]])
        XCTAssertEqual(loaded.startingRoute(), .pack(self.uz, languages: ["uz"]))
    }

    func testStartingRouteIsTheFirstCandidateAlone() {
        XCTAssertEqual(self.routing(candidates: ["en", "ru"]).startingRoute(), .pack(self.enru, languages: ["en"]))
        // The pack of the first candidate any pack has.
        XCTAssertEqual(self.routing(candidates: ["de", "en"], system: ["de"]).startingRoute(), .pack(self.enru, languages: ["en"]))
        // Messages: no siblings.
        XCTAssertEqual(self.routing(candidates: ["en", "ru"], siblingRule: false).startingRoute(), .pack(self.enru, languages: ["en"]))
    }

    func testStartingRoutePrefersMostCandidatesThenDownloaded() {
        let a = TinyASRPack(name: "a", languages: ["en", "ru"])
        let b = TinyASRPack(name: "b", languages: ["en", "es"])
        XCTAssertEqual(self.routing(candidates: ["en", "es"], packs: [a, b]).startingRoute(), .pack(b, languages: ["en"]))
        XCTAssertEqual(self.routing(candidates: ["en"], packs: [a, b], downloaded: [b]).startingRoute(), .pack(b, languages: ["en"]))
        XCTAssertEqual(self.routing(candidates: ["en"], packs: [a, b], downloaded: [a]).startingRoute(), .pack(a, languages: ["en"]))
        XCTAssertEqual(self.routing(candidates: ["en"], packs: [a, b]).startingRoute(), .pack(a, languages: ["en"]))
    }

    func testStartingRouteSystemWhenNoPack() {
        XCTAssertEqual(self.routing(candidates: ["de"], system: ["de"]).startingRoute(), .system("de"))
        // No system language and no candidate a pack writes: the first pack (the guide's §7.1; was nil).
        XCTAssertEqual(self.routing(candidates: ["de"]).startingRoute(), .pack(self.enru, languages: ["en"]))
        // No `dotprod`: no packs at all.
        XCTAssertEqual(self.routing(candidates: ["ru", "de"], packs: [], system: ["de"]).startingRoute(), .system("de"))
    }

    func testRouteForOrder() {
        let routing = self.routing(candidates: ["en", "ru"], system: ["de"])
        let current = SpeechRoute.pack(self.enru, languages: ["en", "ru"])
        XCTAssertEqual(routing.route(for: "uk", current: current, isSure: true), .pack(self.enru, languages: ["uk"]))
        XCTAssertNil(routing.route(for: "es", current: current, isSure: false))
        XCTAssertEqual(routing.route(for: "es", current: current, isSure: true), .pack(self.esitpt, languages: ["es"]))
        XCTAssertEqual(routing.route(for: "de", current: current, isSure: true), .system("de"))
        XCTAssertNil(self.routing(candidates: ["en", "ru"]).route(for: "de", current: current, isSure: true))
        // A downloaded pack before one to download.
        let other = TinyASRPack(name: "other-es", languages: ["es"])
        let withDownloaded = SpeechRouting(packs: [self.enru, self.esitpt, other], downloaded: [other], candidates: ["en"], systemLanguages: [], siblingRule: true)
        XCTAssertEqual(withDownloaded.route(for: "es", current: current, isSure: true), .pack(other, languages: ["es"]))
    }

    /// (Both packs downloaded: an unsure verdict counts a pack that isn't only for a candidate, the guide's §7.3.)
    func testRouteAmong() {
        let routing = self.routing(candidates: ["en"], downloaded: [self.enru, self.esitpt])
        XCTAssertEqual(routing.routeAmong(["ru": 0.5, "uk": 0.3, "de": 0.15, "other": 0.05], current: .pack(self.enru, languages: ["en"])), .pack(self.enru, languages: ["ru"]))
        XCTAssertNil(routing.routeAmong(["de": 0.9, "other": 0.1], current: nil))
        XCTAssertEqual(routing.routeAmong(["es": 0.4, "pt": 0.35, "ru": 0.2], current: nil), .pack(self.esitpt, languages: ["es"]))
    }

    /// Review I4: a pack whose name spells English writes it ("en-es-it-pt"), so en with es routes to en-es-it-pt in
    /// one session (until 2026-11-24 every pack was given English; `testAPackWithoutEnglishIsNeverRoutedEnglish`).
    func testEnglishIsInThePacksNamingIt() {
        let routing = self.routing(candidates: ["en", "es"])
        XCTAssertEqual(routing.startingRoute(), .pack(self.esitpt, languages: ["en"]))
        XCTAssertEqual(routing.route(for: "en", current: .pack(self.esitpt, languages: ["es"]), isSure: true), .pack(self.esitpt, languages: ["en"]))
        // English alone: the server's first pack.
        XCTAssertEqual(self.routing(candidates: ["en"]).startingRoute(), .pack(self.enru, languages: ["en"]))
    }

    /// Version 6's packs without English (the guide of 2026-11-24: "Not every model has English any more"; the review
    /// of phase 1, finding 1: every pack was given English, so a French keyboard with English routed English to fr-de,
    /// whose model can't write it, and the dictation failed). A pack writes its record's languages and the codes its
    /// file's name spells (Android's `codesOfName`): "en-es-it-pt" has English; "fr-de", "ar", "id-ms" and "uz-v3" don't.
    func testAPackWithoutEnglishIsNeverRoutedEnglish() {
        let frde = TinyASRPack(name: "fr-de", languages: ["fr", "de"])
        let ar = TinyASRPack(name: "ar", languages: ["ar"])
        XCTAssertEqual(SpeechRouting.languages(of: frde), ["fr", "de"])
        XCTAssertEqual(SpeechRouting.languages(of: ar), ["ar"])
        XCTAssertEqual(SpeechRouting.languages(of: TinyASRPack(name: "uz-v3", languages: ["uz"])), ["uz"])
        XCTAssertEqual(Set(SpeechRouting.languages(of: self.esitpt)), ["en", "es", "it", "pt"])
        let packs = [self.enru, self.esitpt, frde, ar]
        // A French keyboard with English: French on fr-de alone.
        XCTAssertEqual(self.routing(candidates: ["fr", "en"], packs: packs).startingRoute(), .pack(frde, languages: ["fr"]))
        XCTAssertEqual(self.routing(candidates: ["en", "fr"], packs: packs).startingRoute(), .pack(self.enru, languages: ["en"]))
        // A sure English on Arabic's pack goes to a pack that writes English.
        let routing = self.routing(candidates: ["ar", "en"], packs: packs)
        XCTAssertEqual(routing.route(for: "en", current: .pack(ar, languages: ["ar"]), isSure: true), .pack(self.enru, languages: ["en"]))
        XCTAssertEqual(routing.routeAmong(["en": 0.6, "ar": 0.3], current: .pack(ar, languages: ["ar"])), .pack(self.enru, languages: ["en"]))
    }

    func testDiffers() {
        let current = SpeechRoute.pack(self.enru, languages: ["en"])
        XCTAssertFalse(SpeechRoute.pack(self.enru, languages: ["en", "ru"]).differs(from: current))
        XCTAssertTrue(SpeechRoute.pack(self.enru, languages: ["uk"]).differs(from: current))
        XCTAssertTrue(SpeechRoute.pack(self.esitpt, languages: ["es"]).differs(from: current))
        XCTAssertTrue(SpeechRoute.system("en").differs(from: current))
        XCTAssertFalse(SpeechRoute.system("de").differs(from: .system("de")))
        XCTAssertEqual(SpeechRoute.pack(self.enru, languages: ["ru", "en"]).firstLanguage, "ru")
    }
}
