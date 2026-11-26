import Foundation
import ChatInputDictationEngine

/// A language a model writes in several codes (tinyasr 6: Uzbek's scripts, `uz-Latn`, `uz-Cyrl`, `uz-Latin-Russian`;
/// Arabic and its dialects, `ar`, `ar-EG`, `ar-Levantine`, …): Speech to Text's variant menu, its order and its names,
/// and the variant in use (the guide of 2026-11-24, §3.2; the user: "Follow the guide"). Values only.
public enum SpeechModelVariants {
    /// The codes of `language` in `codes` (a record's or a model's) when there are several, in the menu's order: the
    /// model's default first (`TinyASRLanguageCodes.defaultCode`), then the codes the system names (each subtag a script
    /// or a region), then the rest, each group in the given order. None when there are fewer than two.
    public static func codes(of language: String, in codes: [String]) -> [String] {
        let own = codes.filter { TinyASRLanguageCodes.label(of: $0) == language }
        guard own.count > 1, let first = TinyASRLanguageCodes.defaultCode(for: language, in: own) else {
            return []
        }
        let rest = own.filter { $0 != first }
        let named = rest.filter { SpeechModelVariants.systemSubtagNames(of: $0, locale: SpeechModelVariants.english) != nil }
        return [first] + named + rest.filter { !named.contains($0) }
    }

    /// The variant in use: the one picked (`SpeechRecognitionSettings.variants`), if the model has it (whatever its
    /// case), else the model's default; in the spelling of `codes`. Nil for a language written in one code, or none.
    public static func current(of language: String, in codes: [String], picked: [String: String]) -> String? {
        guard !SpeechModelVariants.codes(of: language, in: codes).isEmpty else {
            return nil
        }
        return TinyASRLanguageCodes.code(for: language, in: codes, preferred: picked)
    }

    /// A variant's name (the guide's §3.2), `languageTitle` with its label: our own string for a known combination of
    /// subtags (Uzbek's Latin with Russian words: the user's "Mixed", `mixed`); else the system's names when it knows
    /// every subtag (a script, "Cyrillic"; a region, "Egypt"); else the subtags as written, capitalized ("Levantine").
    /// The language's own code is its plain name.
    public static func title(of code: String, languageTitle: String, locale: Locale, mixed: (String) -> String) -> String {
        let subtags = SpeechModelVariants.subtags(of: code)
        if subtags.isEmpty {
            return languageTitle
        }
        if subtags.map({ $0.lowercased() }) == ["latin", "russian"] {
            return mixed(languageTitle)
        }
        if let names = SpeechModelVariants.systemSubtagNames(of: code, locale: locale) {
            return "\(languageTitle) (\(names.joined(separator: ", ")))"
        }
        let written = subtags.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return "\(languageTitle) (\(written.joined(separator: ", ")))"
    }

    private static let english = Locale(identifier: "en")

    private static func subtags(of code: String) -> [String] {
        return code.split(whereSeparator: { $0 == "-" || $0 == "_" }).dropFirst().map { String($0) }
    }

    /// The system's names of every subtag of `code` (a four-letter script, a two-letter or three-digit region), or nil
    /// when it doesn't know one of them ("Gulf" is four letters but no script).
    private static func systemSubtagNames(of code: String, locale: Locale) -> [String]? {
        var names: [String] = []
        for subtag in SpeechModelVariants.subtags(of: code) {
            let name: String?
            if subtag.count == 4 && subtag.allSatisfy(\.isLetter) {
                name = locale.localizedString(forScriptCode: subtag.prefix(1).uppercased() + subtag.dropFirst().lowercased())
            } else if (subtag.count == 2 && subtag.allSatisfy(\.isLetter)) || (subtag.count == 3 && subtag.allSatisfy(\.isNumber)) {
                name = locale.localizedString(forRegionCode: subtag.uppercased())
            } else {
                name = nil
            }
            guard let name else {
                return nil
            }
            names.append(name)
        }
        return names
    }
}
