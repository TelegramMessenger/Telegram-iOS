import Foundation

/// tinylid's labels (the dictation's languages, "uz") and a pack's own codes. Since tinyasr 3 a pack names its languages
/// ("en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"; `TinyASRModels.languages`), and the library knows none of its own,
/// so the app's label must become one of the pack's codes before a session or file starts, and a code it reports (a
/// language event, the current language) reads back as its label.
public enum TinyASRLanguageCodes {
    /// The pack's code for `label` (the guide of 2026-11-24, §3.2; the user: "Follow the guide"): the variant `preferred`
    /// names for it (picked in Speech to Text), if the pack has it; else the model's default (`defaultCode`). No keyboard
    /// counts (until 2026-11-24 Uzbek was by keyboard, else Latin). Nil where the pack has no code for the language.
    public static func code(for label: String, in packLanguages: [String], preferred: [String: String]) -> String? {
        let codes = packLanguages.filter { TinyASRLanguageCodes.label(of: $0) == label }
        // Whatever its case: the server's records list the Uzbek codes in lower case ("uz-cyrl"), the pack names them
        // "uz-Cyrl", and a variant picked in Speech to Text comes from the record. The pack's own spelling is returned.
        if let wanted = preferred[label], let code = codes.first(where: { $0.caseInsensitiveCompare(wanted) == .orderedSame }) {
            return code
        }
        return TinyASRLanguageCodes.defaultCode(for: label, in: packLanguages)
    }

    /// The model's default code for `label` (the guide's §3.2): the language's own code ("ar", "ru"); else the one in its
    /// usual script with nothing more, by CLDR's likely subtags ("uz" → "uz-Latn", "sr" → "sr-Cyrl"); else the pack's
    /// first code for it. Nil where the pack has none. In the given spelling.
    public static func defaultCode(for label: String, in packLanguages: [String]) -> String? {
        let codes = packLanguages.filter { TinyASRLanguageCodes.label(of: $0) == label }
        if let own = codes.first(where: { $0.caseInsensitiveCompare(label) == .orderedSame }) {
            return own
        }
        if let script = TinyASRLanguageCodes.likelyScript(of: label), let code = codes.first(where: { $0.caseInsensitiveCompare("\(label)-\(script)") == .orderedSame }) {
            return code
        }
        return codes.first
    }

    /// A language's usual script by CLDR's likely subtags ("uz" → "Latn"): Foundation's maximal identifier, iOS 16 and
    /// later. Before, Latin (the rule until 2026-11-24): "the first code" would differ between the screen, which reads
    /// the server's record ("uz-cyrl" first), and the dictation, which reads the model's ("uz-Latn" first; the review of
    /// phase 1).
    static func likelyScript(of language: String) -> String? {
        if #available(iOS 16.0, macOS 13.0, *) {
            return TinyASRLanguageCodes.script(of: Locale.Language(identifier: language).maximalIdentifier)
        }
        return "Latn"
    }

    /// A code's label: its language ("uz-Cyrl" → "uz"), as `DictationLanguageLabel` reads a locale identifier.
    public static func label(of code: String) -> String {
        return DictationLanguageLabel.label(forIdentifier: code)
    }

    /// A code's script subtag ("uz-Latn" → "Latn"), if it has one: the first four-letter subtag after the language.
    static func script(of code: String) -> String? {
        let parts = code.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { String($0) }
        return parts.dropFirst().first(where: { $0.count == 4 && $0.allSatisfy(\.isLetter) })
    }
}
