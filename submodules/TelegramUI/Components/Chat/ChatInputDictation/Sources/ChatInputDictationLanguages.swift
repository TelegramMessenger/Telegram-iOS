import Foundation
import ChatInputDictationEngine
import TelegramUIPreferences

/// The languages a dictation listens for (the guide of 2026-11-24, §7.1): the keyboards' only, the one up first. The
/// language tinylid was last sure of in the person's speech travels beside them (`remembered`) and starts the dictation
/// when a pack writes it; else the first candidate a pack writes; else the first downloaded pack. tinylid confirms or
/// switches it. Dictation is on-device only (the user's decision, 2026-11-17): only the languages the server's packs
/// list are written.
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
    /// The language tinylid was last sure of in the person's speech (`DictationLanguageUsage`), as a tinylid label: no
    /// candidate (the guide's §7.1), it starts the dictation when a pack writes it
    /// (`DictationCoordinator.Configuration.remembered`). Nil with Auto-Detect off (the checked languages' order has it
    /// first when it is checked: `enabledInOrder`) and for a picked language.
    public let remembered: String?

    public init(locales: [Locale], identifiesLanguage: Bool = true, currentKeyboard: String? = nil, keyboards: [String] = [], remembered: String? = nil) {
        self.locales = locales
        self.identifiesLanguage = identifiesLanguage
        self.currentKeyboard = currentKeyboard
        self.keyboards = keyboards
        self.remembered = remembered
    }

    /// The same, written in `locale` alone and not identified: a language picked from the live card's menu.
    public func picked(_ locale: Locale) -> ChatInputDictationLanguages {
        return ChatInputDictationLanguages(locales: [locale], identifiesLanguage: false, currentKeyboard: self.currentKeyboard, keyboards: self.keyboards)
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

    /// Whether a dictation identifies its language, and among which.
    public enum Identification: Equatable {
        /// The language is known: one language checked, or picked from the card.
        case none
        /// Auto-Detect: tinylid restricted to the person's languages: the keyboards', the system's and those of the
        /// models on the device (the user, 2026-11-26; `SpeechRouting.identifiableLanguages(keyboardLanguages:
        /// systemLanguage:)`, less the close folds).
        case any
        /// Auto-Detect off with several languages checked: tinylid among those alone (`tinylid_restrict`).
        case among([String])
    }

    /// One language per tinyasr session (the user, 2026-11-24): with Auto-Detect off and several languages checked, the
    /// dictation no longer hands tinyasr all of them at once (it decoded in each and kept the surest, and sometimes lost
    /// one's text), so tinylid chooses among them. `identifiesLanguage`: false for a language picked from the card.
    /// `enabledLanguages`: with Auto-Detect off, the checked languages a pack writes (the session's labels); none usable
    /// counts as Auto-Detect (an older build stored Auto-Detect off with an empty list while the model list was empty, and
    /// the candidates are then the person's: the review of the one-language change, 5b).
    public static func identification(autoDetect: Bool, identifiesLanguage: Bool, enabledLanguages: [String]) -> Identification {
        guard identifiesLanguage else {
            return .none
        }
        if autoDetect || enabledLanguages.isEmpty {
            return .any
        }
        return enabledLanguages.count >= 2 ? .among(enabledLanguages) : .none
    }

    /// Auto-Detect off: the checked languages, the first of the person's own that is checked going first (the guide's
    /// §7.1, "the first candidate that is enabled goes first, else the first enabled language"): the remembered language,
    /// the keyboard up, then the other keyboards. With one language per tinyasr session the first is where a dictation
    /// starts (the review of the one-language change, finding 2).
    public static func enabledInOrder(_ enabled: [String], remembered: String?, currentKeyboard: String?, keyboards: [String]) -> [String] {
        let own = ([remembered, currentKeyboard].compactMap { $0 } + keyboards).filter(ChatInputDictationLanguages.isLanguage).map { DictationLanguageLabel.label(forIdentifier: $0) }
        guard let first = own.first(where: { enabled.contains($0) }) else {
            return enabled
        }
        return [first] + enabled.filter { $0 != first }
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

    /// The guide of 2026-11-24, §7.1: the keyboard up, then the other enabled keyboards, past emoji and dictation. The
    /// app's language, the device's and the phone number's country's are no candidates (they aren't necessarily spoken;
    /// until 2026-11-25 they were, with the remembered language first). One locale per language, the most specific one
    /// given. A language nothing can transcribe is left out, when `transcribedLanguages` are known: it would take the
    /// place of one that can. Nothing left is no candidate at all (the dictation starts on the first downloaded pack:
    /// `SpeechRouting.startingRoute`). `remembered` (a locale identifier) travels beside them as a label, only with the
    /// keyboard down (the user, 2026-11-25: the language tinylid was last sure of starts the dictation "if the keyboard
    /// is not up"; with it up, its language leads).
    public static func candidates(currentKeyboard: String?, keyboards: [String], transcribedLanguages: [String] = [], remembered: String? = nil, keyboardIsUp: Bool = false) -> ChatInputDictationLanguages {
        func isTranscribed(_ identifier: String) -> Bool {
            let language = ChatInputDictationLanguages.languageCode(identifier)
            return transcribedLanguages.isEmpty || transcribedLanguages.contains(where: { ChatInputDictationLanguages.languageCode($0) == language })
        }
        var identifiers: [String] = []
        for identifier in [currentKeyboard].compactMap({ $0 }) + keyboards {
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
        let locales = identifiers.prefix(ChatInputDictationLanguages.maximumCount).map { Locale(identifier: $0) }
        let rememberedLabel = keyboardIsUp ? nil : remembered.flatMap { identifier in
            ChatInputDictationLanguages.isLanguage(identifier) ? DictationLanguageLabel.label(forIdentifier: identifier) : nil
        }
        return ChatInputDictationLanguages(locales: Array(locales), currentKeyboard: currentKeyboard, keyboards: keyboards, remembered: rememberedLabel)
    }

    /// The languages a close language without a keyboard folds onto (`SpeechRouting.closeFolds`, the user, 2026-11-26):
    /// the keyboard up, then every enabled keyboard (all of them, not the candidates' first `maximumCount`), past emoji
    /// and dictation, as tinylid labels, once each, only those in `written` (a pack writes them: a fold onto a language
    /// nothing writes would route nowhere).
    public static func keyboardLanguages(currentKeyboard: String?, keyboards: [String], written: Set<String>) -> [String] {
        var result: [String] = []
        for identifier in [currentKeyboard].compactMap({ $0 }) + keyboards {
            guard !identifier.isEmpty, identifier != "emoji", identifier != "dictation" else {
                continue
            }
            let label = DictationLanguageLabel.label(forIdentifier: identifier)
            if written.contains(label) && !result.contains(label) {
                result.append(label)
            }
        }
        return result
    }

    /// The keyboards dictation reads: the enabled input modes' languages (both of a two-language keyboard), then
    /// Telegram's own language as if it were a keyboard (the user, 2026-11-26), unless one of them is already in it.
    /// Everything that reads the keyboards takes it so: whether dictation is offered, the candidates, tinylid's list and
    /// the close folds, what `other` counts for.
    public static func dictationKeyboards(inputModes: [String], appLanguage: String?) -> [String] {
        guard let appLanguage, !appLanguage.isEmpty else {
            return inputModes
        }
        let code = ChatInputDictationLanguages.languageCode(appLanguage)
        if inputModes.contains(where: { ChatInputDictationLanguages.languageCode($0) == code }) {
            return inputModes
        }
        return inputModes + [appLanguage]
    }

    /// Whether dictation is offered (the user, 2026-11-26: "we should simply hide the dictation UI" when it can't write
    /// any of the person's languages): the system language or one of the keyboards' is transcribed (someone with an
    /// Uzbek phone, which nothing transcribes, can still dictate in Russian with a Russian keyboard), a language model is
    /// on the device, or, with Auto-Detect off, a checked language is transcribed (`checkedLanguages`; empty under
    /// Auto-Detect). Telegram's own language counts as a keyboard (`dictationKeyboards`); with none of these, tinylid's
    /// list would be empty (`SpeechRouting.dictationLanguageList`).
    public static func isOffered(systemLanguage: String?, keyboards: @autoclosure () -> [String], checkedLanguages: [String], transcribedLanguages: [String], hasDownloadedModel: @autoclosure () -> Bool) -> Bool {
        func isTranscribed(_ identifier: String) -> Bool {
            let language = ChatInputDictationLanguages.languageCode(identifier)
            return transcribedLanguages.contains(where: { ChatInputDictationLanguages.languageCode($0) == language })
        }
        if let systemLanguage, isTranscribed(systemLanguage) {
            return true
        }
        return keyboards().contains(where: isTranscribed) || checkedLanguages.contains(where: isTranscribed) || hasDownloadedModel()
    }

    /// What dictation can write: Apple's locales for every language but those of the listed packs (`listedPackLanguages`,
    /// refused ones included; `packLanguages` when nil), then the usable pack languages (sorted) when this device runs
    /// tinyasr (`DictationDeviceCapability`). Where it can't, they are not offered at all. The app passes no system
    /// locales (`system`): dictation is on-device only.
    public static func transcribedLanguages(system: [String], packLanguages: Set<String>, listedPackLanguages: Set<String>? = nil, supportsTinyASR: Bool) -> [String] {
        let notApples = packLanguages.union(listedPackLanguages ?? [])
        let apple = system.filter { !notApples.contains(ChatInputDictationLanguages.languageCode($0)) }
        return apple + (supportsTinyASR ? packLanguages.sorted() : [])
    }

    /// What dictation can write with `catalog`: the usable pack languages, when this device runs tinyasr. Never Apple's:
    /// dictation is on-device only, and Apple's recognizers only stand in while a pack downloads (the user removed
    /// "Force SpeechAnalyzer" on 2026-11-25).
    public static func transcribedLanguages(catalog: SpeechModelCatalog, supportsTinyASR: Bool = DictationDeviceCapability.supportsTinyASR) -> [String] {
        return ChatInputDictationLanguages.transcribedLanguages(system: [], packLanguages: catalog.packLanguages, listedPackLanguages: catalog.listedPackLanguages, supportsTinyASR: supportsTinyASR)
    }

    /// What dictation can write on this device, with the current account's list (the live card's language menu too).
    public static var transcribedLanguages: [String] {
        return ChatInputDictationLanguages.transcribedLanguages(catalog: ChatInputDictationModels.catalog)
    }

    /// The user's languages where group call captions start someone they know nothing of
    /// (`CallCaptionsEngine.Configuration.startLanguages`; Android's call route, `DictationLanguages.collect`): their last
    /// dictation language, the keyboards' (with Telegram's, `dictationKeyboards`), the system's; as labels, each once.
    public static func callCaptionStartLanguages(lastDictationLanguage: String?, keyboards: [String], systemLanguage: String?) -> [String] {
        var result: [String] = []
        for identifier in [lastDictationLanguage].compactMap({ $0 }) + keyboards + [systemLanguage].compactMap({ $0 }) where ChatInputDictationLanguages.isLanguage(identifier) {
            let label = DictationLanguageLabel.label(forIdentifier: identifier)
            if !result.contains(label) {
                result.append(label)
            }
        }
        return result
    }

    /// A dictation's candidates as the speech settings say: with Auto-Detect off, the enabled languages (the remembered
    /// one first when it is checked); otherwise `candidates(...)`, the keyboards', with the remembered language beside.
    public static func dictationCandidates(remembered: String?, currentKeyboard: String?, keyboardIsUp: Bool, keyboards: [String]) -> ChatInputDictationLanguages {
        let settings = ChatInputDictationModels.speechSettings
        if !settings.autoDetect && !settings.enabledLanguages.isEmpty {
            let enabled = ChatInputDictationLanguages.enabledInOrder(settings.enabledLanguages, remembered: remembered, currentKeyboard: currentKeyboard, keyboards: keyboards)
            return ChatInputDictationLanguages(locales: enabled.map { Locale(identifier: $0) }, currentKeyboard: currentKeyboard, keyboards: keyboards)
        }
        return ChatInputDictationLanguages.candidates(currentKeyboard: currentKeyboard, keyboards: keyboards, transcribedLanguages: ChatInputDictationLanguages.transcribedLanguages, remembered: remembered, keyboardIsUp: keyboardIsUp)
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
