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
    /// doesn't recognize. Every route has one language since 2026-11-24 (the user: one language per tinyasr session), so
    /// another language of the same pack is another route (a replay in it); the same language only confirms.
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

/// What a dictation under Auto-Detect hears and starts in (`SpeechRouting.dictationLanguageList`).
public struct DictationLanguageList: Equatable {
    /// tinylid's list: the person's languages less the close folds.
    public var languages: [String]
    /// Close languages left out, each → the keyboard language its speech counts as.
    public var folds: [String: String]
    /// The remembered language, folded, when it is in the list.
    public var remembered: String?
    /// The candidates; with none, the list's first language (so the start is one of the person's languages).
    public var candidates: [String]
}

/// The guide's three ways to a route, over the packs the server lists (`languages` as each record lists them):
/// the starting route from the candidates, `routeFor` a language tinylid is sure of, and `routeAmong` its probabilities
/// when it isn't. `systemLanguages`: those a system recognizer may take (the fallback; empty when it is off, and for
/// messages). `siblingRule` no longer changes a route: every route has one language (the user, 2026-11-24). Values
/// only.
public struct SpeechRouting {
    public static let amongFloor = 0.10
    /// `routeAmong` keeps the current language when it is within this of the most likely one (ours, not the guide's:
    /// the guide passes them all to tinyasr, which one language per session no longer allows).
    public static let keepCurrentMargin = 0.10

    public let packs: [TinyASRPack]
    public let downloaded: Set<TinyASRPack>
    public let candidates: [String]
    public let systemLanguages: Set<String>
    public let siblingRule: Bool
    /// Each pack's quality for each language it writes (the guide's §3.3: `SpeechModelCatalog.packQualities`): the
    /// model of a language is the best for it. A language a pack's record doesn't list has its codes' quality all the
    /// same (`quality(of:for:)`: its loaded file's codes, else 2 for a code its name spells).
    public let qualities: [TinyASRPack: [String: Int]]
    /// The languages a downloaded pack's file named when it was loaded (the guide's §3.1: once loaded, the file's own list
    /// wins over the record's; `SpeechModelLibrary.fileLanguages`), as labels. The Uzbek model writes English, which its
    /// record and its name don't say.
    public let fileLanguages: [TinyASRPack: [String]]
    /// The same, as the files name them (codes), for their quality.
    private let fileCodes: [TinyASRPack: [String]]

    /// What a pack writes for routing: its record's languages (the server lists English only on en-ru-uk), and the
    /// languages its file's name spells ("en-es-it-pt", "en-fa": English too), as Android reads a model's name
    /// (`codesOfName`). Not every pack writes English since version 6 (the guide of 2026-11-24: fr-de, ar, id-ms; the
    /// 2026-11-17 guide's "English is in all of them" routed English to them, and the dictation failed: the review of
    /// phase 1, finding 1).
    public static func languages(of pack: TinyASRPack) -> [String] {
        var result = pack.languages
        for language in SpeechRouting.nameLanguages(pack.name) where !result.contains(language) {
            result.append(language)
        }
        return result
    }

    /// The languages a pack's file name spells: its parts when each is a two- or three-letter code ("en-es-it-pt"),
    /// else none ("uz-v3", "a"); a name joining codes with subtags by "+" ("uz-Latn+uz-Cyrl") reads as their labels.
    static func nameLanguages(_ name: String) -> [String] {
        if name.contains("+") {
            var result: [String] = []
            for code in name.split(separator: "+") where !result.contains(TinyASRLanguageCodes.label(of: String(code))) {
                result.append(TinyASRLanguageCodes.label(of: String(code)))
            }
            return result
        }
        let parts = name.split(separator: "-").map { String($0) }
        guard parts.allSatisfy({ (2 ... 3).contains($0.count) && $0.allSatisfy({ $0.isASCII && $0.isLowercase }) }) else {
            return []
        }
        return parts
    }

    public init(packs: [TinyASRPack], downloaded: Set<TinyASRPack>, candidates: [String], systemLanguages: Set<String>, siblingRule: Bool, qualities: [TinyASRPack: [String: Int]] = [:], fileLanguages: [TinyASRPack: [String]] = [:]) {
        self.packs = packs
        self.downloaded = downloaded
        self.candidates = candidates
        self.systemLanguages = systemLanguages
        self.siblingRule = siblingRule
        self.qualities = qualities
        self.fileCodes = fileLanguages
        // Codes ("uz-Latn", "uz-Cyrl") as labels, once each.
        self.fileLanguages = fileLanguages.mapValues { codes in
            var labels: [String] = []
            for label in codes.map(TinyASRLanguageCodes.label(of:)) where !labels.contains(label) {
                labels.append(label)
            }
            return labels
        }
    }

    /// What `pack` writes for routing: its loaded file's own languages once it was loaded, else its record's and its
    /// name's (`languages(of:)`).
    private func written(by pack: TinyASRPack) -> [String] {
        return self.fileLanguages[pack] ?? SpeechRouting.languages(of: pack)
    }

    /// Some pack writes `language`, on the device or listed.
    public func hasModel(for language: String) -> Bool {
        return self.packWrites(language)
    }

    /// Some pack writes `language`.
    private func packWrites(_ language: String) -> Bool {
        return self.packs.contains(where: { self.written(by: $0).contains(language) })
    }

    /// The languages tinylid is restricted to in dictation under Auto-Detect (`tinylid_restrict`; the user, 2026-11-26,
    /// where the guide's §7.2 listed every language a listed model writes): the keyboards' languages, then the system
    /// language, then the languages the models on the device write (in the packs' order), each only when a pack writes
    /// it, once each. A sure verdict is then always one of the person's languages or one already on the device, so a
    /// model downloads only for those. Speech in another language lands on its closest listed one, else on `other`. For
    /// the person's own speech only (never a message's).
    public func identifiableLanguages(keyboardLanguages: [String], systemLanguage: String?) -> [String] {
        let downloadedLanguages = self.packs.filter { self.downloaded.contains($0) }.flatMap { self.written(by: $0) }
        var result: [String] = []
        for language in keyboardLanguages + [systemLanguage].compactMap({ $0 }) + downloadedLanguages where !result.contains(language) && self.packWrites(language) {
            result.append(language)
        }
        return result
    }

    /// The user, 2026-11-26 (close languages only): under Auto-Detect, a language with no keyboard is left out of
    /// tinylid's list when tinylid counts it as close to a keyboard language that a model writing it also writes
    /// (`closeLanguage`: `TinyLIDModel.closeLanguage(of:among:)`, the model file's own groups). tinylid then gives its
    /// probability to that keyboard language, so Ukrainian speech with a Russian keyboard and no Ukrainian one is written
    /// in Russian (and Russian with only a Ukrainian keyboard in Ukrainian); Spanish with an English keyboard stays
    /// Spanish, though en-es-it-pt writes English: not close. Each folded language → its keyboard language.
    /// `languages`: tinylid's list (`identifiableLanguages(keyboardLanguages:systemLanguage:)`); `keyboardLanguages`: the
    /// person's keyboards' languages a pack writes.
    public func closeFolds(among languages: [String], keyboardLanguages: [String], closeLanguage: (_ language: String, _ among: [String]) -> String?) -> [String: String] {
        var folds: [String: String] = [:]
        for language in languages where !keyboardLanguages.contains(language) {
            let packs = self.packs.filter { self.written(by: $0).contains(language) }
            let sisters = keyboardLanguages.filter { keyboard in
                packs.contains(where: { self.written(by: $0).contains(keyboard) })
            }
            guard !sisters.isEmpty, let keyboard = closeLanguage(language, sisters), sisters.contains(keyboard) else {
                continue
            }
            folds[language] = keyboard
        }
        return folds
    }

    /// What a dictation under Auto-Detect hears and starts in (the user, 2026-11-26): tinylid's list
    /// (`identifiableLanguages(keyboardLanguages:systemLanguage:)`) less the close folds (`closeFolds`; none without
    /// `closeLanguage`, tinylid not loaded), the remembered language folded and kept only when it is in the list, and the
    /// candidates, or with none the list's first language. Nil when the list is empty (none of the person's languages has
    /// a model and none is on the device): the dictation is unavailable rather than tinylid with an empty list, which
    /// `tinylid_restrict` reads as no limit, or a start on whichever model the server lists first (the review of
    /// 0e6f2ae4ad).
    public func dictationLanguageList(keyboardLanguages: [String], systemLanguage: String?, remembered: String?, closeLanguage: ((_ language: String, _ among: [String]) -> String?)?) -> DictationLanguageList? {
        let listed = self.identifiableLanguages(keyboardLanguages: keyboardLanguages, systemLanguage: systemLanguage)
        let folds = closeLanguage.map { closeLanguage in
            self.closeFolds(among: listed, keyboardLanguages: keyboardLanguages, closeLanguage: closeLanguage)
        } ?? [:]
        let languages = listed.filter { folds[$0] == nil }
        guard let first = languages.first else {
            return nil
        }
        let folded = remembered.map { folds[$0] ?? $0 }
        return DictationLanguageList(languages: languages, folds: folds, remembered: folded.flatMap { languages.contains($0) ? $0 : nil }, candidates: self.candidates.isEmpty ? [first] : self.candidates)
    }

    /// `pack`'s quality for `language` (the guide's §3.3, from codes): its loaded file's codes once it was loaded (§3.1),
    /// else its record's (`qualities`), else 2 for a bare code its file's name spells (English on en-es-it-pt: the server
    /// lists English only on en-ru-uk; 0 there made English start on en-ru-uk whatever else the person types, the review
    /// of phase 3, finding 1). 0 when it doesn't write it.
    private func quality(of pack: TinyASRPack, for language: String) -> Int {
        if let codes = self.fileCodes[pack] {
            return SpeechModelCatalog.quality(codes: codes, for: language)
        }
        if let quality = self.qualities[pack]?[language] {
            return quality
        }
        return SpeechRouting.nameLanguages(pack.name).contains(language) ? 2 : 0
    }

    /// The model of `language` (the guide's §3.3): of the packs writing it, the best for it, the server's first among
    /// equals.
    private func model(of language: String) -> TinyASRPack? {
        var best: TinyASRPack?
        var bestQuality = -1
        for pack in self.packs where self.written(by: pack).contains(language) {
            let quality = self.quality(of: pack, for: language)
            if quality > bestQuality {
                best = pack
                bestQuality = quality
            }
        }
        return best
    }

    /// The guide of 2026-11-24, §7.1. `remembered` (the language tinylid was last sure of in the person's speech, no
    /// candidate) starts it when a pack writes it, through `route(for:)`. Else the pack of the first candidate any pack
    /// has (of several, the one with the most other candidates, a downloaded one first, then the server's order), with
    /// that language alone (one language per tinyasr session, the user, 2026-11-24). With no candidate in any pack, the
    /// system recognizer in the first candidate it takes (the app passes none); else, when `fallsBack` (tinylid runs: the
    /// coordinator has an identifier), the first downloaded pack, else the first listed, in its first language (tinylid
    /// takes it from there; before 2026-11-25, no route). Nil with no pack, and with no known candidate and no tinylid
    /// (nothing would correct the language: the review of phase 3, finding 2).
    public func startingRoute(remembered: String? = nil, fallsBack: Bool = true) -> SpeechRoute? {
        if let remembered, self.packWrites(remembered), let route = self.route(for: remembered, current: nil, isSure: true) {
            return route
        }
        guard let first = self.candidates.first(where: { candidate in self.packWrites(candidate) }) else {
            if let language = self.candidates.first(where: { self.systemLanguages.contains($0) }) {
                return .system(language)
            }
            guard fallsBack, let pack = self.packs.first(where: { self.downloaded.contains($0) }) ?? self.packs.first, let language = self.written(by: pack).first else {
                return nil
            }
            return .pack(pack, languages: [language])
        }
        let others = self.candidates.filter { $0 != first }
        // The guide's score, `1000 × quality + 10 × other candidates + 1 if downloaded`, as its order: the best model of
        // the language first, then the most other candidates, then a downloaded one, then the server's order.
        var best: TinyASRPack?
        var bestScore = (-1, -1, -1)
        for pack in self.packs where self.written(by: pack).contains(first) {
            let score = (self.quality(of: pack, for: first), others.filter { self.written(by: pack).contains($0) }.count, self.downloaded.contains(pack) ? 1 : 0)
            if score > bestScore {
                best = pack
                bestScore = score
            }
        }
        guard let pack = best else {
            return nil
        }
        // One language per tinyasr session (the user, 2026-11-24): the first candidate alone. The pack holding most
        // candidates still wins, so a sure verdict for another of them switches language without another download.
        return .pack(pack, languages: [first])
    }

    /// §6.2: tinylid is sure of `language` (or it is a candidate): the current pack when it has it, else a downloaded
    /// pack with it, else one to download (only for a candidate or a sure language); with no pack, the system
    /// recognizer when it takes it. Nil: stay on the current route.
    public func route(for language: String, current: SpeechRoute?, isSure: Bool) -> SpeechRoute? {
        if case let .pack(pack, _)? = current, self.written(by: pack).contains(language) {
            return .pack(pack, languages: [language])
        }
        if let pack = self.packs.first(where: { self.downloaded.contains($0) && self.written(by: $0).contains(language) }) {
            return .pack(pack, languages: [language])
        }
        if isSure || self.candidates.contains(language), let pack = self.model(of: language) {
            return .pack(pack, languages: [language])
        }
        if self.systemLanguages.contains(language) {
            return .system(language)
        }
        return nil
    }

    /// §6.3: tinylid isn't sure. One language per tinyasr session (the user, 2026-11-24): the most likely language at
    /// `amongFloor` or more that a pack can take, on its pack (the current one when it writes it, else a downloaded one,
    /// else the model of the language, `model(of:)`; `packRoute`). A pack that isn't downloaded counts only for a candidate (the guide's §7.3):
    /// an unsure verdict neither downloads a model for a language the person doesn't use nor picks one the stop's pass
    /// can't run (the re-review of the one-language fixes). Before, the pack holding most of their probability with them
    /// all and the current language, and tinyasr chose; its most likely one alone let es 0.30 beat ru 0.42 because es and
    /// pt summed 0.58. `keepingCurrent` (the current language was confirmed: at the stop only `other`'s fallback can have
    /// been): the current route when the most likely language is on its pack and the current one is within
    /// `keepCurrentMargin` of it, so an unsure verdict doesn't replace the live text with a pass in a language barely more
    /// likely. Nil when no such language exists.
    public func routeAmong(_ scores: [String: Double], current: SpeechRoute?, keepingCurrent: Bool = false) -> SpeechRoute? {
        let chosen = scores.filter { label, probability in
            probability >= SpeechRouting.amongFloor && !SpeechVerdict.catchAll.contains(label) && self.packWrites(label)
        }
        let ordered = chosen.sorted(by: { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) })
        // The most likely language this may take, on its pack; none when a language it may not take is likelier than
        // everything that pack writes at the floor (the review of b71bb46562: `other` 0.6, es 0.3, en 0.1 ran an
        // English pass over a Russian dictation, where the absent pack's pass had written nothing; es 0.34 beside uk
        // 0.33 and ru 0.25 still goes to en-ru-uk, which holds 0.58).
        guard let language = ordered.first(where: { self.packWrites($0.key) && self.amongTakes($0.key, current: current) }), let route = self.packRoute(for: language.key, current: current), case let .pack(routePack, _) = route else {
            return nil
        }
        let share = chosen.filter { self.written(by: routePack).contains($0.key) }.values.reduce(0.0, +)
        if let untaken = ordered.first(where: { self.packWrites($0.key) && !self.amongTakes($0.key, current: current) }), untaken.value > share {
            return nil
        }
        if keepingCurrent, case let .pack(pack, languages)? = current, case let .pack(routePack, _) = route, routePack == pack, let currentLanguage = languages.first, let currentScore = chosen[currentLanguage], language.value - currentScore <= SpeechRouting.keepCurrentMargin {
            return current
        }
        return route
    }

    /// Whether a real language (no catch-all) at `amongFloor` or more is one some pack writes, on the device or not: the
    /// user's rule of 2026-11-18 runs `other`'s fallback at the stop only when none is.
    public func writesAtFloor(_ scores: [String: Double]) -> Bool {
        return scores.contains { label, probability in
            probability >= SpeechRouting.amongFloor && !SpeechVerdict.catchAll.contains(label) && self.packWrites(label)
        }
    }

    /// A language `routeAmong` may take: one the current pack (it runs) or a downloaded pack writes, or a candidate some
    /// pack writes (§7.3).
    private func amongTakes(_ language: String, current: SpeechRoute?) -> Bool {
        if case let .pack(pack, _)? = current, self.written(by: pack).contains(language) {
            return true
        }
        if self.packs.contains(where: { self.downloaded.contains($0) && self.written(by: $0).contains(language) }) {
            return true
        }
        return self.candidates.contains(language) && self.packWrites(language)
    }

    /// `language` alone on the current pack when it writes it, else on a downloaded pack, else on the model of it.
    private func packRoute(for language: String, current: SpeechRoute?) -> SpeechRoute? {
        if case let .pack(pack, _)? = current, self.written(by: pack).contains(language) {
            return .pack(pack, languages: [language])
        }
        if let pack = self.packs.first(where: { self.downloaded.contains($0) && self.written(by: $0).contains(language) }) {
            return .pack(pack, languages: [language])
        }
        if let pack = self.model(of: language) {
            return .pack(pack, languages: [language])
        }
        return nil
    }
}
