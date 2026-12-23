import Foundation

/// The language the message Translation sheet translates a text in `sourceLanguage` into when it opens.
///
/// The language last picked in the sheet's "To" menu (`TranslationSettings.translateToLanguage`) if the menu offers it
/// and the text is not already in it. Otherwise the app's language (`baseLanguage`), or, for a text already in the app's
/// language, another one: English, or for an English text a language from "Do not translate" (`ignoredLanguages`,
/// empty when never set, then the app's and the system's languages) or the device's preferred ones.
public func translationTargetLanguage(
    storedLanguage: String?,
    sourceLanguage: String,
    baseLanguage: String,
    ignoredLanguages: [String],
    systemLanguages: [String],
    preferredLanguages: [String],
    supportedLanguages: [String] = supportedTranslationLanguages
) -> String {
    if let storedLanguage, !storedLanguage.isEmpty, supportedLanguages.contains(storedLanguage), normalizeTranslationLanguage(storedLanguage) != normalizeTranslationLanguage(sourceLanguage) {
        return storedLanguage
    }

    var baseLang = baseLanguage
    let rawSuffix = "-raw"
    if baseLang.hasSuffix(rawSuffix) {
        baseLang = String(baseLang.dropLast(rawSuffix.count))
    }
    var toLanguage = baseLang

    let fromLanguage = sourceLanguage
    if toLanguage == fromLanguage {
        if fromLanguage == "en" {
            var dontTranslateLanguages = Set<String>()
            if !ignoredLanguages.isEmpty {
                dontTranslateLanguages = Set(ignoredLanguages)
            } else {
                dontTranslateLanguages.insert(baseLang)
                for language in systemLanguages {
                    dontTranslateLanguages.insert(language)
                }
            }
            toLanguage = dontTranslateLanguages.first(where: { $0 != "en" }) ?? "en"
        } else {
            toLanguage = "en"
        }
        if toLanguage == "en" && fromLanguage == "en" {
            if let anyOtherLanguage = preferredLanguages.first(where: { !$0.hasPrefix("en-") }) {
                toLanguage = anyOtherLanguage
            }
        }
    }
    return toLanguage
}
