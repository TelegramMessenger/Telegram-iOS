import Foundation
import XCTest
import ChatInputDictationEngine

/// The guide's routes (§6): the starting route with the sibling rule, `routeFor`, `routeAmong`, and when a route is
/// another one.
final class SpeechRoutingTests: XCTestCase {
    private let enru = TinyASRPack(name: "en-ru-uk", languages: ["en", "ru", "uk"])
    private let esitpt = TinyASRPack(name: "en-es-it-pt", languages: ["es", "it", "pt"])
    private let uz = TinyASRPack(name: "en-ru-uz", languages: ["uz"])

    private func routing(candidates: [String], packs: [TinyASRPack]? = nil, downloaded: Set<TinyASRPack> = [], system: Set<String> = [], siblingRule: Bool = true) -> SpeechRouting {
        return SpeechRouting(packs: packs ?? [self.enru, self.esitpt, self.uz], downloaded: downloaded, candidates: candidates, systemLanguages: system, siblingRule: siblingRule)
    }

    func testStartingRouteSiblingRule() {
        XCTAssertEqual(self.routing(candidates: ["en", "ru"]).startingRoute(), .pack(self.enru, languages: ["en", "ru"]))
        // The pack of the first candidate any pack has.
        XCTAssertEqual(self.routing(candidates: ["de", "en"], system: ["de"]).startingRoute(), .pack(self.enru, languages: ["en"]))
        // Messages: no siblings.
        XCTAssertEqual(self.routing(candidates: ["en", "ru"], siblingRule: false).startingRoute(), .pack(self.enru, languages: ["en"]))
    }

    func testStartingRoutePrefersMostCandidatesThenDownloaded() {
        let a = TinyASRPack(name: "a", languages: ["en", "ru"])
        let b = TinyASRPack(name: "b", languages: ["en", "es"])
        XCTAssertEqual(self.routing(candidates: ["en", "es"], packs: [a, b]).startingRoute(), .pack(b, languages: ["en", "es"]))
        XCTAssertEqual(self.routing(candidates: ["en"], packs: [a, b], downloaded: [b]).startingRoute(), .pack(b, languages: ["en"]))
        XCTAssertEqual(self.routing(candidates: ["en"], packs: [a, b], downloaded: [a]).startingRoute(), .pack(a, languages: ["en"]))
        XCTAssertEqual(self.routing(candidates: ["en"], packs: [a, b]).startingRoute(), .pack(a, languages: ["en"]))
    }

    func testStartingRouteSystemWhenNoPack() {
        XCTAssertEqual(self.routing(candidates: ["de"], system: ["de"]).startingRoute(), .system("de"))
        XCTAssertNil(self.routing(candidates: ["de"]).startingRoute())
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

    func testRouteAmong() {
        let routing = self.routing(candidates: ["en"])
        XCTAssertEqual(routing.routeAmong(["ru": 0.5, "uk": 0.3, "de": 0.15, "other": 0.05], current: .pack(self.enru, languages: ["en"])), .pack(self.enru, languages: ["ru", "uk", "en"]))
        XCTAssertNil(routing.routeAmong(["de": 0.9, "other": 0.1], current: nil))
        XCTAssertEqual(routing.routeAmong(["es": 0.4, "pt": 0.35, "ru": 0.2], current: nil), .pack(self.esitpt, languages: ["es", "pt"]))
    }

    /// Review I4, the guide §6.1: English is in every pack, so en with es routes to en-es-it-pt in one session.
    func testEnglishIsInEveryPack() {
        let routing = self.routing(candidates: ["en", "es"])
        XCTAssertEqual(routing.startingRoute(), .pack(self.esitpt, languages: ["en", "es"]))
        XCTAssertEqual(routing.route(for: "en", current: .pack(self.esitpt, languages: ["es"]), isSure: true), .pack(self.esitpt, languages: ["en"]))
        // English alone: the server's first pack.
        XCTAssertEqual(self.routing(candidates: ["en"]).startingRoute(), .pack(self.enru, languages: ["en"]))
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

    // MARK: - SpeechAnalyzer forced (the user, 2026-11-18): Apple's installed languages before any pack

    private func preferring(_ installed: Set<String>, candidates: [String]) -> SpeechRouting {
        return self.routing(candidates: candidates).preferringSystem(installed)
    }

    /// The starting route: the first candidate a route writes; Apple's when its model is installed, even where a pack
    /// writes it (ru, which en-ru-uk writes).
    func testPreferredSystemStartingRoute() {
        XCTAssertEqual(self.preferring(["ru"], candidates: ["ru", "en"]).startingRoute(), .system("ru"))
        XCTAssertEqual(self.preferring(["de"], candidates: ["de", "en"]).startingRoute(), .system("de"))
        // A pack language first keeps its pack, with its siblings as before.
        XCTAssertEqual(self.preferring(["ru"], candidates: ["en", "ru"]).startingRoute(), .pack(self.enru, languages: ["en", "ru"]))
        // A candidate nothing writes is passed over.
        XCTAssertEqual(self.preferring(["en"], candidates: ["fr", "en"]).startingRoute(), .system("en"))
        // Not preferred (the flag off): as before, the system only when no pack has a candidate.
        XCTAssertEqual(self.routing(candidates: ["ru", "en"], system: ["ru"]).startingRoute(), .pack(self.enru, languages: ["ru", "en"]))
    }

    /// `route(for:)`: Apple's first for an installed language, before the current pack and any downloaded one.
    func testPreferredSystemRouteFor() {
        let routing = self.preferring(["ru", "de"], candidates: ["en", "ru"])
        let current = SpeechRoute.pack(self.enru, languages: ["en", "ru"])
        XCTAssertEqual(routing.route(for: "ru", current: current, isSure: true), .system("ru"))
        XCTAssertEqual(routing.route(for: "de", current: current, isSure: true), .system("de"))
        XCTAssertEqual(routing.route(for: "uk", current: current, isSure: true), .pack(self.enru, languages: ["uk"]))
        XCTAssertEqual(routing.route(for: "es", current: .system("ru"), isSure: true), .pack(self.esitpt, languages: ["es"]))
        XCTAssertNil(routing.route(for: "fr", current: current, isSure: true))
    }

    /// `routeAmong`: each installed language counts alone (Apple's recognizers write one) against each pack's share of
    /// the languages Apple doesn't take; a tie goes to Apple.
    func testPreferredSystemRouteAmong() {
        let routing = self.preferring(["ru", "en", "de"], candidates: ["en"])
        XCTAssertEqual(routing.routeAmong(["ru": 0.6, "uk": 0.3, "es": 0.1], current: nil), .system("ru"))
        // en 0.4 alone against es and pt's 0.6: the pack, writing all three.
        XCTAssertEqual(routing.routeAmong(["en": 0.4, "es": 0.35, "pt": 0.25], current: nil), .pack(self.esitpt, languages: ["en", "es", "pt"]))
        // German, which no pack writes, at 0.5 against es and pt's 0.5: Apple.
        XCTAssertEqual(routing.routeAmong(["de": 0.5, "es": 0.3, "pt": 0.2], current: nil), .system("de"))
        // Nothing installed among them: as before.
        XCTAssertEqual(routing.routeAmong(["es": 0.4, "pt": 0.35, "uk": 0.25], current: nil), .pack(self.esitpt, languages: ["es", "pt"]))
    }

    /// The route with the installed languages preferred, and the language to ask iOS for: the one the same decision
    /// would give Apple were every supported language's model installed, when its model isn't.
    func testWithSpeechAnalyzer() {
        let analyzer = SpeechAnalyzerLanguages(supported: ["de", "en", "ru", "es"], installed: ["en"])
        // German first: no pack, not installed: English's Apple, and German's model asked for.
        let start = self.routing(candidates: ["de", "en"]).withSpeechAnalyzer(analyzer, decide: { $0.startingRoute() })
        XCTAssertEqual(start.route, .system("en"))
        XCTAssertEqual(start.install, "de")
        // Russian first: its pack meanwhile, and its model asked for.
        let russian = self.routing(candidates: ["ru", "en"]).withSpeechAnalyzer(analyzer, decide: { $0.startingRoute() })
        XCTAssertEqual(russian.route, .pack(self.enru, languages: ["ru", "en"]))
        XCTAssertEqual(russian.install, "ru")
        // Installed: nothing to ask for.
        let english = self.routing(candidates: ["en"]).withSpeechAnalyzer(analyzer, decide: { $0.startingRoute() })
        XCTAssertEqual(english.route, .system("en"))
        XCTAssertNil(english.install)
        // Not supported: as before, nothing to ask for.
        let uzbek = self.routing(candidates: ["uz"]).withSpeechAnalyzer(analyzer, decide: { $0.route(for: "uz", current: nil, isSure: true) })
        XCTAssertEqual(uzbek.route, .pack(self.uz, languages: ["uz"]))
        XCTAssertNil(uzbek.install)
        // A sure language no pack writes and not installed: no route, its model asked for.
        let german = self.routing(candidates: ["en"]).withSpeechAnalyzer(analyzer, decide: { $0.route(for: "de", current: nil, isSure: true) })
        XCTAssertNil(german.route)
        XCTAssertEqual(german.install, "de")
    }
}
