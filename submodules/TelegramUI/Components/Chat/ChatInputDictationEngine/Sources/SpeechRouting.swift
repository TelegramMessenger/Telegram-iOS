import Foundation

/// What writes the speech (the integration guide, §6): a tinyasr pack with the languages passed to it, the most likely
/// first, or a system recognizer in one language. Values only.
public enum SpeechRoute: Equatable {
    case pack(TinyASRPack, languages: [String])
    case system(String)

    public var languages: [String] {
        switch self {
        case let .pack(_, languages):
            return languages
        case let .system(language):
            return [language]
        }
    }

    public var firstLanguage: String {
        return self.languages.first ?? ""
    }

    /// Whether moving here means a new recognizer: another kind, another pack, or a first language the current route
    /// doesn't recognize. The same pack with the language already among its languages is the same route (the
    /// language is merely confirmed).
    public func differs(from current: SpeechRoute) -> Bool {
        switch (self, current) {
        case let (.pack(pack, _), .pack(currentPack, currentLanguages)):
            return pack != currentPack || !currentLanguages.contains(self.firstLanguage)
        case let (.system(language), .system(currentLanguage)):
            return language != currentLanguage
        default:
            return true
        }
    }
}

/// SpeechAnalyzer forced (the user, 2026-11-18, "Force SpeechAnalyzer"): the languages (tinylid labels) Apple's
/// `DictationTranscriber` supports on the phone, and those whose Apple model is installed there. Values only.
public struct SpeechAnalyzerLanguages: Equatable, Sendable {
    public let supported: Set<String>
    /// Apple's model is installed (always among `supported`).
    public let installed: Set<String>

    public init(supported: Set<String>, installed: Set<String>) {
        self.supported = supported.union(installed)
        self.installed = installed
    }
}

/// The guide's three ways to a route, over the packs the server lists (`languages` as each record lists them):
/// the starting route from the candidates, `routeFor` a language tinylid is sure of, and `routeAmong` its probabilities
/// when it isn't. `systemLanguages`: those a system recognizer may take (the fallback; empty when it is off, and for
/// messages). `siblingRule`: live dictation recognizes a pack's other language only as a candidate (§6.4).
/// `prefersSystem` (SpeechAnalyzer forced, `preferringSystem`): `systemLanguages` are Apple's installed ones, taken
/// before any pack, even one that writes them. Values only.
public struct SpeechRouting {
    public static let amongFloor = 0.10

    public let packs: [TinyASRPack]
    public let downloaded: Set<TinyASRPack>
    public let candidates: [String]
    public let systemLanguages: Set<String>
    public let siblingRule: Bool
    public let prefersSystem: Bool

    /// What a pack writes for routing: its record's languages, and English, which every pack writes (the guide §6.1:
    /// "English is in all of them"; the server lists it only on en-ru-uk).
    public static func languages(of pack: TinyASRPack) -> [String] {
        return pack.languages.contains("en") ? pack.languages : pack.languages + ["en"]
    }

    public init(packs: [TinyASRPack], downloaded: Set<TinyASRPack>, candidates: [String], systemLanguages: Set<String>, siblingRule: Bool, prefersSystem: Bool = false) {
        self.packs = packs
        self.downloaded = downloaded
        self.candidates = candidates
        self.systemLanguages = systemLanguages
        self.siblingRule = siblingRule
        self.prefersSystem = prefersSystem
    }

    /// SpeechAnalyzer forced: the same packs and candidates, with `languages` (Apple's installed ones) as the system
    /// languages, preferred over any pack.
    public func preferringSystem(_ languages: Set<String>) -> SpeechRouting {
        return SpeechRouting(packs: self.packs, downloaded: self.downloaded, candidates: self.candidates, systemLanguages: languages, siblingRule: self.siblingRule, prefersSystem: true)
    }

    /// A decision with SpeechAnalyzer forced: `route` is `decide` with Apple's installed languages preferred;
    /// `install`, the language `decide` would have given Apple had every supported language's model been installed,
    /// when its model isn't (iOS is asked for it; the dictation or message goes on without it).
    public func withSpeechAnalyzer(_ analyzer: SpeechAnalyzerLanguages, decide: (SpeechRouting) -> SpeechRoute?) -> (route: SpeechRoute?, install: String?) {
        let route = decide(self.preferringSystem(analyzer.installed))
        var install: String?
        if case let .system(language)? = decide(self.preferringSystem(analyzer.supported)), !analyzer.installed.contains(language) {
            install = language
        }
        return (route, install)
    }

    /// Some pack writes `language`.
    private func packWrites(_ language: String) -> Bool {
        return self.packs.contains(where: { SpeechRouting.languages(of: $0).contains(language) })
    }

    /// §6.1: the pack of the first candidate any pack has (of several, the one with the most other candidates, a
    /// downloaded one first, then the server's order), with that language and the other candidates it has. With no
    /// candidate in any pack, the system recognizer in the first candidate it takes; nil when nothing can. With
    /// `prefersSystem`, the first candidate either writes: Apple's when it takes it.
    public func startingRoute() -> SpeechRoute? {
        if self.prefersSystem, let first = self.candidates.first(where: { self.systemLanguages.contains($0) || self.packWrites($0) }), self.systemLanguages.contains(first) {
            return .system(first)
        }
        guard let first = self.candidates.first(where: { candidate in self.packWrites(candidate) }) else {
            if let language = self.candidates.first(where: { self.systemLanguages.contains($0) }) {
                return .system(language)
            }
            return nil
        }
        let others = self.candidates.filter { $0 != first }
        var best: TinyASRPack?
        var bestScore = (-1, false)
        for pack in self.packs where SpeechRouting.languages(of: pack).contains(first) {
            let score = (others.filter { SpeechRouting.languages(of: pack).contains($0) }.count, self.downloaded.contains(pack))
            if score.0 > bestScore.0 || (score.0 == bestScore.0 && score.1 && !bestScore.1) {
                best = pack
                bestScore = score
            }
        }
        guard let pack = best else {
            return nil
        }
        var languages = [first]
        if self.siblingRule {
            languages += others.filter { SpeechRouting.languages(of: pack).contains($0) }
        }
        return .pack(pack, languages: languages)
    }

    /// §6.2: tinylid is sure of `language` (or it is a candidate): the current pack when it has it, else a downloaded
    /// pack with it, else one to download (only for a candidate or a sure language); with no pack, the system
    /// recognizer when it takes it. With `prefersSystem`, Apple's first when it takes it. Nil: stay on the current route.
    public func route(for language: String, current: SpeechRoute?, isSure: Bool) -> SpeechRoute? {
        if self.prefersSystem && self.systemLanguages.contains(language) {
            return .system(language)
        }
        if case let .pack(pack, _)? = current, SpeechRouting.languages(of: pack).contains(language) {
            return .pack(pack, languages: [language])
        }
        if let pack = self.packs.first(where: { self.downloaded.contains($0) && SpeechRouting.languages(of: $0).contains(language) }) {
            return .pack(pack, languages: [language])
        }
        if isSure || self.candidates.contains(language), let pack = self.packs.first(where: { SpeechRouting.languages(of: $0).contains(language) }) {
            return .pack(pack, languages: [language])
        }
        if self.systemLanguages.contains(language) {
            return .system(language)
        }
        return nil
    }

    /// §6.3: tinylid isn't sure. The languages at `amongFloor` or more that some pack has; the pack holding most of their
    /// probability (ties: the current pack, then the server's order); those languages by probability, plus the current
    /// language when that pack has it. Nil when no such language exists. With `prefersSystem`, Apple's languages at the
    /// floor count too, each alone (its recognizers write one language), against each pack's share of the languages
    /// Apple doesn't take; the most likely of them wins at that share or more (a tie: Apple, the preference).
    public func routeAmong(_ scores: [String: Double], current: SpeechRoute?) -> SpeechRoute? {
        let chosen = scores.filter { label, probability in
            probability >= SpeechRouting.amongFloor && !SpeechVerdict.catchAll.contains(label) && (self.packWrites(label) || (self.prefersSystem && self.systemLanguages.contains(label)))
        }
        guard !chosen.isEmpty else {
            return nil
        }
        let packShares = self.prefersSystem ? chosen.filter { !self.systemLanguages.contains($0.key) } : chosen
        var currentPack: TinyASRPack?
        if case let .pack(pack, _)? = current {
            currentPack = pack
        }
        var best: TinyASRPack?
        var bestSum = -1.0
        for pack in self.packs {
            let sum = packShares.filter { SpeechRouting.languages(of: pack).contains($0.key) }.values.reduce(0.0, +)
            if sum > bestSum || (sum == bestSum && pack == currentPack) {
                best = pack
                bestSum = sum
            }
        }
        if self.prefersSystem, let system = chosen.filter({ self.systemLanguages.contains($0.key) }).max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }), system.value >= bestSum {
            return .system(system.key)
        }
        guard let pack = best else {
            return nil
        }
        var languages = chosen.filter { SpeechRouting.languages(of: pack).contains($0.key) }.sorted(by: { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }).map(\.key)
        if let current, SpeechRouting.languages(of: pack).contains(current.firstLanguage), !languages.contains(current.firstLanguage) {
            languages.append(current.firstLanguage)
        }
        return .pack(pack, languages: languages)
    }
}
