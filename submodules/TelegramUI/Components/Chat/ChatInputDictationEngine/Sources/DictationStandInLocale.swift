import Foundation

/// Which of Apple's locales the stand-in writes a language in (item 7, the user, 2026-11-18). A language found outside
/// the candidates has no region ("pt"), and Apple maps such a locale to one region (SpeechAnalyzer's
/// `supportedLocale(equivalentTo:)` gives pt_PT) whose model may not be on the phone while another of the language's is
/// (pt_BR). The same goes for es_MX/es_US against es_ES and en_GB against en_US. So when the given locale isn't on the
/// phone on one of Apple's paths, the app passes the locales of that path that are (`available`: SpeechAnalyzer's
/// installed ones, or `SFSpeechRecognizer`'s on-device ones) and this picks one of the same language: the candidate's
/// region first, then the device's, then the first by identifier (the same one every time).
public enum DictationStandInLocale {
    public enum Reason: String, Equatable {
        case candidateRegion = "the candidate's region"
        case deviceRegion = "the device's region"
        case anyOfTheLanguage = "the first of the language's"
    }

    public struct Choice: Equatable {
        public let locale: Locale
        public let reason: Reason

        public init(locale: Locale, reason: Reason) {
            self.locale = locale
            self.reason = reason
        }
    }

    /// `language`: a tinylid label (`DictationLanguageLabel`), as the stand-in is asked for. `candidate`: the locale
    /// the dictation has for it (with a region or not). `deviceRegion`: the phone's region code. Nil when none of
    /// `available` writes the language.
    public static func choose(language: String, candidate: Locale?, deviceRegion: String?, available: [Locale]) -> Choice? {
        let sameLanguage = available.filter { DictationLanguageLabel.label(forIdentifier: $0.identifier) == language }.sorted(by: { $0.identifier < $1.identifier })
        guard let first = sameLanguage.first else {
            return nil
        }
        if let candidate, DictationLanguageLabel.label(forIdentifier: candidate.identifier) == language, let region = DictationStandInLocale.region(of: candidate), let locale = sameLanguage.first(where: { DictationStandInLocale.region(of: $0) == region }) {
            return Choice(locale: locale, reason: .candidateRegion)
        }
        if let region = deviceRegion?.uppercased(), let locale = sameLanguage.first(where: { DictationStandInLocale.region(of: $0) == region }) {
            return Choice(locale: locale, reason: .deviceRegion)
        }
        return Choice(locale: first, reason: .anyOfTheLanguage)
    }

    /// The region of a locale identifier ("es-MX", "zh_Hant_TW", "es-419"), uppercased; nil without one.
    static func region(of locale: Locale) -> String? {
        let components = NSLocale.components(fromLocaleIdentifier: locale.identifier)
        return components[NSLocale.Key.countryCode.rawValue]?.uppercased()
    }
}
