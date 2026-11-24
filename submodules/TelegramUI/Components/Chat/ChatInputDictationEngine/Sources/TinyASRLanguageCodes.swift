import Foundation

/// tinylid's labels (the dictation's languages, "uz") and a pack's own codes. Since tinyasr 3 a pack names its languages
/// ("en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"; `TinyASRModels.languages`), and the library knows none of its own,
/// so the app's label must become one of the pack's codes before a session or file starts, and a code it reports (a
/// language event, the current language) reads back as its label.
public enum TinyASRLanguageCodes {
    /// The pack's code for `label`: the label itself where the pack has it ("ru"); else, of the pack's codes for that
    /// language, the one `preferred` names for it (the person's keyboard: "uz-Cyrl"; the user, 2026-11-21: "By keyboard,
    /// else Latin"), else its Latin one ("uz-Latn"), else its first. Nil where the pack has no code for the language.
    public static func code(for label: String, in packLanguages: [String], preferred: [String: String]) -> String? {
        if packLanguages.contains(label) {
            return label
        }
        let codes = packLanguages.filter { TinyASRLanguageCodes.label(of: $0) == label }
        // Whatever its case: the server's records list the Uzbek codes in lower case ("uz-cyrl"), the pack names them
        // "uz-Cyrl", and a variant picked in Speech to Text comes from the record. The pack's own spelling is returned.
        if let wanted = preferred[label], let code = codes.first(where: { $0.caseInsensitiveCompare(wanted) == .orderedSame }) {
            return code
        }
        if let latin = codes.first(where: { TinyASRLanguageCodes.script(of: $0) == "Latn" }) {
            return latin
        }
        return codes.first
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
