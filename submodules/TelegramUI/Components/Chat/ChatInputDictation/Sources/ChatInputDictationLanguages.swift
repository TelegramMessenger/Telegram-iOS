import Foundation
import ChatInputDictationEngine
import TelegramUIPreferences

/// The languages a dictation listens for (the integration guide's §6.1): the remembered one, the app's, every
/// keyboard's, the device's and the phone number's country's. The dictation starts on the route of the first a pack
/// writes, and tinylid confirms or switches it; the language it was sure of leads the next dictation. Dictation is
/// on-device only (the user's decision, 2026-11-17): only the languages the server's packs list are written, and with
/// "Force SpeechAnalyzer" (the user, 2026-11-18) those Apple's SpeechAnalyzer supports on the phone.
public struct ChatInputDictationLanguages: Equatable {
    /// At most this many candidates.
    public static let maximumCount = 4

    /// tinyasr's languages: those some server pack lists (spec 2026-11-16, decision 8), when this device runs tinyasr.
    /// Apple's recognizers never write a pack language, not even where tinyasr can't run.
    public static var tinyASRLanguages: Set<String> {
        return DictationDeviceCapability.supportsTinyASR ? ChatInputDictationModels.catalog.packLanguages : []
    }

    /// The candidates, the leader (used when tinylid can't tell) first.
    public let locales: [Locale]
    /// Whether tinylid chooses among them (with Auto-Detect on). False for a language the person picked (the live
    /// card's language menu): it is written in that one, never switched away from.
    public let identifiesLanguage: Bool
    /// The keyboard up (`primaryLanguage`, else the chat's stored input language) and the enabled keyboards' languages in
    /// Settings order, as the composer saw them: what tinylid's `other` counts for comes from them (`otherFallback`).
    public let currentKeyboard: String?
    public let keyboards: [String]
    /// The person's dictation languages as tinylid labels, from the raw sources (the remembered one, the app's, the
    /// keyboards', the device's, the speech settings' enabled ones; `userLanguages(...)`), not the candidates (four at
    /// most, filtered by what is written, one after a menu pick): with "Force SpeechAnalyzer" an install never releases
    /// their Apple reservations (the review of "Force SpeechAnalyzer", I1).
    public let userLanguages: Set<String>

    public init(locales: [Locale], identifiesLanguage: Bool = true, currentKeyboard: String? = nil, keyboards: [String] = [], userLanguages: Set<String> = []) {
        self.locales = locales
        self.identifiesLanguage = identifiesLanguage
        self.currentKeyboard = currentKeyboard
        self.keyboards = keyboards
        self.userLanguages = userLanguages
    }

    /// The same, written in `locale` alone and not identified: a language picked from the live card's menu (the person's
    /// languages kept).
    public func picked(_ locale: Locale) -> ChatInputDictationLanguages {
        return ChatInputDictationLanguages(locales: [locale], identifiesLanguage: false, currentKeyboard: self.currentKeyboard, keyboards: self.keyboards, userLanguages: self.userLanguages)
    }

    /// The person's dictation languages (tinylid labels): the remembered one, the app's, the keyboard up, the other
    /// keyboards, the device's preferred languages and the speech settings' enabled languages (`enabledLanguages`, with
    /// Auto-Detect on too: they stay stored; the review of the flag's fix pass, M-c), every one that names a language,
    /// none left out (not capped, not filtered by what is written).
    public static func userLanguages(remembered: String?, appLanguage: String?, currentKeyboard: String?, keyboards: [String], deviceLanguages: [String], enabledLanguages: [String] = []) -> Set<String> {
        var labels = Set<String>()
        for identifier in [remembered, appLanguage, currentKeyboard].compactMap({ $0 }) + keyboards + deviceLanguages + enabledLanguages where ChatInputDictationLanguages.isLanguage(identifier) {
            labels.insert(DictationLanguageLabel.label(forIdentifier: identifier))
        }
        return labels
    }

    /// Where a dictation's `other` fallback came from (logged).
    public enum OtherFallbackSource: String {
        case currentKeyboard = "keyboard up"
        case firstKeyboard = "first keyboard"
        case system = "system language"
    }

    /// What tinylid's `other` counts for in a dictation (the user's call, 2026-11-18; `DictationCoordinator`'s
    /// `otherFallback`), as a tinylid label: the first of these whose language a pack writes (`written`, tinylid labels:
    /// downloaded or downloadable, as `SpeechRouting.route(for:)` sees packs). The keyboard up's (`currentKeyboard`);
    /// the first enabled keyboard's in Settings order (`keyboards`, past emoji, dictation and anything that isn't a
    /// language; that one only: the user's choice); the system's (`systemLanguage`). One no pack writes moves on to the
    /// next. Nil when none: `other` counts for nothing.
    public static func otherFallback(currentKeyboard: String?, keyboards: [String], systemLanguage: String?, written: Set<String>) -> (label: String, source: OtherFallbackSource)? {
        func writtenLabel(_ identifier: String?) -> String? {
            guard let identifier, ChatInputDictationLanguages.isLanguage(identifier) else {
                return nil
            }
            let label = DictationLanguageLabel.label(forIdentifier: identifier)
            return written.contains(label) ? label : nil
        }
        if let label = writtenLabel(currentKeyboard) {
            return (label, .currentKeyboard)
        }
        if let label = writtenLabel(keyboards.first(where: ChatInputDictationLanguages.isLanguage)) {
            return (label, .firstKeyboard)
        }
        if let label = writtenLabel(systemLanguage) {
            return (label, .system)
        }
        return nil
    }

    /// The pack codes a dictation or a message asks tinyasr for where one language has several (`TinyASRLanguageCodes`):
    /// tinyasr 3's Uzbek pack writes "uz-Latn", "uz-Cyrl" or "uz-Latin-Russian" for tinylid's "uz". By keyboard, else
    /// Latin (the user, 2026-11-21): the current keyboard if it is Uzbek, else the first enabled Uzbek one, Cyrillic when
    /// that keyboard is (a "Cyrl" script subtag), else Latin. `currentKeyboard`: the focused field's (nil for messages).
    /// `chosen`, the variants picked in Speech to Text (`SpeechRecognitionSettings.variants`), wins over that rule.
    public static func preferredPackCodes(currentKeyboard: String?, keyboards: [String], chosen: [String: String]) -> [String: String] {
        let uzbek = ([currentKeyboard].compactMap { $0 } + keyboards).first(where: { DictationLanguageLabel.label(forIdentifier: $0) == "uz" })
        let isCyrillic = uzbek.map { identifier in
            identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).dropFirst().contains(where: { $0.lowercased() == "cyrl" })
        } ?? false
        var result = ["uz": isCyrillic ? "uz-Cyrl" : "uz-Latn"]
        // A variant picked in Speech to Text wins (the user, 2026-11-24).
        for (language, code) in chosen {
            result[language] = code
        }
        return result
    }

    /// Whether a keyboard's `primaryLanguage` (or a preferred language) names a language: a two- or three-letter
    /// language code, not "emoji" or "dictation", nor the codes for no particular language.
    private static func isLanguage(_ identifier: String) -> Bool {
        let code = ChatInputDictationLanguages.languageCode(identifier)
        guard (2 ... 3).contains(code.count), code.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            return false
        }
        return !["mul", "und", "zxx", "mis"].contains(code)
    }

    /// In order: `remembered`, the language tinylid was last sure of in the person's speech (`DictationLanguageUsage`);
    /// the app's language; the keyboard up, then the other keyboards; the device's preferred languages; the language of
    /// the phone number's country (`phoneRegion`, `ChatInputDictationRegionLanguages`). One locale per language, the most
    /// specific one given. A language nothing can transcribe is left out, when `transcribedLanguages` are known: it
    /// would take the place of one that can. When nothing is left, `Locale.current` stands in only if its language is
    /// transcribed. `enabledLanguages` (the speech settings') are never candidates here, only the person's languages
    /// (`userLanguages`).
    public static func candidates(remembered: String?, currentKeyboard: String?, appLanguage: String?, keyboards: [String], deviceLanguages: [String] = [], phoneRegion: String? = nil, transcribedLanguages: [String] = [], enabledLanguages: [String] = []) -> ChatInputDictationLanguages {
        func isTranscribed(_ identifier: String) -> Bool {
            let language = ChatInputDictationLanguages.languageCode(identifier)
            return transcribedLanguages.isEmpty || transcribedLanguages.contains(where: { ChatInputDictationLanguages.languageCode($0) == language })
        }
        var identifiers: [String] = []
        let regionLanguage = phoneRegion.flatMap(ChatInputDictationRegionLanguages.language(forRegion:))
        for identifier in [remembered, appLanguage, currentKeyboard].compactMap({ $0 }) + keyboards + deviceLanguages + [regionLanguage].compactMap({ $0 }) {
            guard !identifier.isEmpty, identifier != "emoji", identifier != "dictation" else {
                continue
            }
            if !isTranscribed(identifier) {
                continue
            }
            let language = ChatInputDictationLanguages.languageCode(identifier)
            if let index = identifiers.firstIndex(where: { ChatInputDictationLanguages.languageCode($0) == language }) {
                // "ru" from the app and "ru-RU" from a keyboard are the same language; the region helps the recognizer.
                if !ChatInputDictationLanguages.hasRegion(identifiers[index]) && ChatInputDictationLanguages.hasRegion(identifier) {
                    identifiers[index] = identifier
                }
            } else {
                identifiers.append(identifier)
            }
        }
        if identifiers.isEmpty && isTranscribed(Locale.current.identifier) {
            identifiers.append(Locale.current.identifier)
        }
        let locales = identifiers.prefix(ChatInputDictationLanguages.maximumCount).map { Locale(identifier: $0) }
        let userLanguages = ChatInputDictationLanguages.userLanguages(remembered: remembered, appLanguage: appLanguage, currentKeyboard: currentKeyboard, keyboards: keyboards, deviceLanguages: deviceLanguages, enabledLanguages: enabledLanguages)
        return ChatInputDictationLanguages(locales: Array(locales), currentKeyboard: currentKeyboard, keyboards: keyboards, userLanguages: userLanguages)
    }

    /// Whether dictation is offered: the app's language or one of the keyboards' is transcribed (someone using the app
    /// in Uzbek, which nothing transcribes, can still dictate in Russian).
    public static func isOffered(appLanguage: String, keyboards: @autoclosure () -> [String], transcribedLanguages: [String]) -> Bool {
        func isTranscribed(_ identifier: String) -> Bool {
            let language = ChatInputDictationLanguages.languageCode(identifier)
            return transcribedLanguages.contains(where: { ChatInputDictationLanguages.languageCode($0) == language })
        }
        return isTranscribed(appLanguage) || keyboards().contains(where: isTranscribed)
    }

    /// What dictation can write: Apple's locales for every language but those of the listed packs (`listedPackLanguages`,
    /// refused ones included; `packLanguages` when nil), then the usable pack languages (sorted) when this device runs
    /// tinyasr (`DictationDeviceCapability`). Where it can't, they are not offered at all.
    /// `systemFallback` off (the speech settings): Apple's languages are out.
    public static func transcribedLanguages(system: [String], packLanguages: Set<String>, listedPackLanguages: Set<String>? = nil, supportsTinyASR: Bool, systemFallback: Bool = true) -> [String] {
        let notApples = packLanguages.union(listedPackLanguages ?? [])
        let apple = systemFallback ? system.filter { !notApples.contains(ChatInputDictationLanguages.languageCode($0)) } : []
        return apple + (supportsTinyASR ? packLanguages.sorted() : [])
    }

    /// What dictation can write with `catalog`: the usable pack languages, when this device runs tinyasr. Apple's only
    /// with SpeechAnalyzer forced (`speechAnalyzerLocales`: the locales its `DictationTranscriber` supports, those of a
    /// language no listed pack writes; the user, 2026-11-18): otherwise dictation is on-device only, and the speech
    /// settings' stored `systemFallback` (its row is gone) is not read. Apple's count only when the list has tinylid and
    /// the VAD (`offersLanguageChoice`), which every dictation needs: they never offer dictation with an empty list (the
    /// review of "Force SpeechAnalyzer", M3). `speechAnalyzerInstalled` (the live card's menu): only the locales of these
    /// languages (tinylid labels; their Apple model installed), since a language picked there has no tinylid.
    public static func transcribedLanguages(catalog: SpeechModelCatalog, supportsTinyASR: Bool = DictationDeviceCapability.supportsTinyASR, speechAnalyzerLocales: [String] = [], speechAnalyzerInstalled: Set<String>? = nil) -> [String] {
        var apple = catalog.offersLanguageChoice ? speechAnalyzerLocales : []
        if let installed = speechAnalyzerInstalled {
            apple = apple.filter { installed.contains(DictationLanguageLabel.label(forIdentifier: $0)) }
        }
        return ChatInputDictationLanguages.transcribedLanguages(system: apple, packLanguages: catalog.packLanguages, listedPackLanguages: catalog.listedPackLanguages, supportsTinyASR: supportsTinyASR, systemFallback: !apple.isEmpty)
    }

    /// What dictation can write on this device, with the current account's list. `speechAnalyzer`: forced
    /// (`ChatInputDictationModels.isSpeechAnalyzerForced`), so SpeechAnalyzer's supported locales as last read count
    /// too (`ChatInputDictationSpeechAnalyzer.supportedIdentifiers`; none before the first read ends).
    public static func transcribedLanguages(speechAnalyzer: Bool) -> [String] {
        return ChatInputDictationLanguages.transcribedLanguages(catalog: ChatInputDictationModels.catalog, speechAnalyzerLocales: speechAnalyzer ? ChatInputDictationSpeechAnalyzer.supportedIdentifiers : [])
    }

    /// The live card's language menu: as `transcribedLanguages(speechAnalyzer:)`, but a language only Apple writes only
    /// when its model was installed at the last read (`ChatInputDictationSpeechAnalyzer.installedLanguages`; the review
    /// of "Force SpeechAnalyzer", M3).
    public static func menuLanguages(speechAnalyzer: Bool) -> [String] {
        return ChatInputDictationLanguages.transcribedLanguages(catalog: ChatInputDictationModels.catalog, speechAnalyzerLocales: speechAnalyzer ? ChatInputDictationSpeechAnalyzer.supportedIdentifiers : [], speechAnalyzerInstalled: ChatInputDictationSpeechAnalyzer.installedLanguages)
    }

    /// What dictation can write on this device, with the current account's list, SpeechAnalyzer not forced.
    public static var transcribedLanguages: [String] {
        return ChatInputDictationLanguages.transcribedLanguages(speechAnalyzer: false)
    }

    /// A dictation's candidates as the speech settings say: with Auto-Detect off, the enabled languages; otherwise
    /// `candidates(...)` with the device's languages and the phone number's country. `speechAnalyzer`: forced, so a
    /// language SpeechAnalyzer supports is a candidate too.
    public static func dictationCandidates(remembered: String?, currentKeyboard: String?, appLanguage: String?, keyboards: [String], speechAnalyzer: Bool = false) -> ChatInputDictationLanguages {
        let settings = ChatInputDictationModels.speechSettings
        if !settings.autoDetect && !settings.enabledLanguages.isEmpty {
            let userLanguages = ChatInputDictationLanguages.userLanguages(remembered: remembered, appLanguage: appLanguage, currentKeyboard: currentKeyboard, keyboards: keyboards, deviceLanguages: Locale.preferredLanguages, enabledLanguages: settings.enabledLanguages)
            return ChatInputDictationLanguages(locales: settings.enabledLanguages.map { Locale(identifier: $0) }, currentKeyboard: currentKeyboard, keyboards: keyboards, userLanguages: userLanguages)
        }
        return ChatInputDictationLanguages.candidates(remembered: remembered, currentKeyboard: currentKeyboard, appLanguage: appLanguage, keyboards: keyboards, deviceLanguages: Locale.preferredLanguages, phoneRegion: ChatInputDictationModels.phoneRegion, transcribedLanguages: ChatInputDictationLanguages.transcribedLanguages(speechAnalyzer: speechAnalyzer), enabledLanguages: settings.enabledLanguages)
    }

    /// A locale for a language a dictation found outside the person's candidates (a tinylid label; spec decision 15),
    /// among the `transcribed` ones: the device's `region`, else the language's own country ("de-DE"), else the first
    /// that writes it. Nil when nothing does.
    public static func locale(forLabel label: String, transcribed: [String], region: String?) -> String? {
        let matching = transcribed.filter { DictationLanguageLabel.label(forIdentifier: $0) == label }
        func regionCode(of identifier: String) -> String? {
            let parts = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" })
            return parts.count > 1 ? String(parts[parts.count - 1]).uppercased() : nil
        }
        if let region = region?.uppercased(), let identifier = matching.first(where: { regionCode(of: $0) == region }) {
            return identifier
        }
        if let identifier = matching.first(where: { regionCode(of: $0) == ChatInputDictationLanguages.languageCode($0).uppercased() }) {
            return identifier
        }
        return matching.first
    }

    /// Whether two locale identifiers ("ru-RU", "ru_RU", "ru") name the same language.
    public static func isSameLanguage(_ lhs: String, _ rhs: String) -> Bool {
        return ChatInputDictationLanguages.languageCode(lhs) == ChatInputDictationLanguages.languageCode(rhs)
    }

    private static func hasRegion(_ identifier: String) -> Bool {
        return identifier.contains("-") || identifier.contains("_")
    }

    static func languageCode(_ identifier: String) -> String {
        return identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() } ?? identifier
    }
}
