import Foundation

/// tinylid's label for a locale identifier ("ru-RU", "ru_RU", "zh-Hans-CN" → "ru", "zh"): the language code, plus the
/// renames tinylid's label list needs. No model is needed, so candidates can be mapped before tinylid has loaded.
/// tinyasr's packs name their own codes, the label itself for most ("ru") but not all ("uz-Latn", "uz-Cyrl"):
/// `TinyASRLanguageCodes` maps between them.
public enum DictationLanguageLabel {
    /// tinylid v12's classes are ISO 639-1 codes, plus `yue` for Cantonese (`EngineValuesTests.testLabelsAreTheModels`
    /// checks the mapped labels against the real model). A language it has no class for keeps its own code; in a
    /// dictation `other` on top stands for the keyboard's or the system's language (`SpeechVerdict.judge`'s
    /// `otherFallback`).
    public static func label(forIdentifier identifier: String) -> String {
        let parts = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { String($0) }
        let code = parts.first?.lowercased() ?? identifier.lowercased()
        // Apple's Cantonese is zh-HK (and yue-CN); Chinese elsewhere is Mandarin.
        if code == "zh", parts.dropFirst().contains(where: { ["HK", "MO"].contains($0.uppercased()) }) {
            return "yue"
        }
        // Norway's keyboards and system language are Bokmål or Nynorsk; tinylid's class and tinyasr's pack
        // ("no-Bokmål", "no-Nynorsk") are Norwegian.
        if code == "nb" || code == "nn" {
            return "no"
        }
        return code
    }
}
