import Foundation
import TelegramCore
import SwiftSignalKit

/// The on-device speech settings (Settings ▸ Data and Storage ▸ Speech to Text; the integration guide's §8,
/// `docs/superpowers/specs/2026-11-17-speech-guide-alignment-design.md`). Device-wide, as the models are.
public struct SpeechRecognitionSettings: Codable, Equatable {
    /// Dictation finds the language among the person's (on by default); off, it recognizes `enabledLanguages`.
    public var autoDetect: Bool
    /// With Auto-Detect off: the languages dictation recognizes, in the screen's order (packs as the server lists them).
    public var enabledLanguages: [String]
    /// Transcribe voice and video messages on the device; nil: the default, on without Premium (no server
    /// transcription), off with it.
    public var localTranscription: Bool?
    /// A system recognizer (Apple's) writes the languages no pack has.
    public var systemFallback: Bool
    /// "Live Text While Recording": a voice recording in the composer can turn into dictation (on by default; it
    /// replaced Debug Settings ▸ "Chat: voice dictation", the user, 2026-11-24).
    public var liveText: Bool
    /// The variant picked for a language a pack writes in several codes (label → pack code: "uz" → "uz-Cyrl"); a
    /// language not here follows the keyboard rule (`ChatInputDictationLanguages.preferredPackCodes`).
    public var variants: [String: String]

    public static var defaultSettings: SpeechRecognitionSettings {
        return SpeechRecognitionSettings(autoDetect: true, enabledLanguages: [], localTranscription: nil, systemFallback: true)
    }

    public init(autoDetect: Bool, enabledLanguages: [String], localTranscription: Bool?, systemFallback: Bool, liveText: Bool = true, variants: [String: String] = [:]) {
        self.autoDetect = autoDetect
        self.enabledLanguages = enabledLanguages
        self.localTranscription = localTranscription
        self.systemFallback = systemFallback
        self.liveText = liveText
        self.variants = variants
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.autoDetect = try container.decodeIfPresent(Bool.self, forKey: "autoDetect") ?? true
        self.enabledLanguages = try container.decodeIfPresent([String].self, forKey: "enabledLanguages") ?? []
        self.localTranscription = try container.decodeIfPresent(Bool.self, forKey: "localTranscription")
        self.systemFallback = try container.decodeIfPresent(Bool.self, forKey: "systemFallback") ?? true
        self.liveText = try container.decodeIfPresent(Bool.self, forKey: "liveText") ?? true
        // Two lists, not a dictionary: Postbox's adapted coder (the shared preferences) traps on a dictionary, both
        // ways. The key "variants", which a build of 2026-11-24 wrote as one, is never read.
        let variantLanguages = try container.decodeIfPresent([String].self, forKey: "variantLanguages") ?? []
        let variantCodes = try container.decodeIfPresent([String].self, forKey: "variantCodes") ?? []
        var variants: [String: String] = [:]
        for (language, code) in zip(variantLanguages, variantCodes) {
            variants[language] = code
        }
        self.variants = variants
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.autoDetect, forKey: "autoDetect")
        try container.encode(self.enabledLanguages, forKey: "enabledLanguages")
        try container.encodeIfPresent(self.localTranscription, forKey: "localTranscription")
        try container.encode(self.systemFallback, forKey: "systemFallback")
        try container.encode(self.liveText, forKey: "liveText")
        let variants = self.variants.sorted(by: { $0.key < $1.key })
        try container.encode(variants.map(\.key), forKey: "variantLanguages")
        try container.encode(variants.map(\.value), forKey: "variantCodes")
    }

    public func transcribesLocally(isPremium: Bool) -> Bool {
        return self.localTranscription ?? !isPremium
    }

    // Speech to Text's language list is one checkmark list (the user, 2026-11-24): Auto-Detect, or the languages checked.

    /// Whether `language` shows checked: Auto-Detect off and the language enabled.
    public func isChecked(_ language: String) -> Bool {
        return !self.autoDetect && self.enabledLanguages.contains(language)
    }

    /// Auto-Detect's row tapped: it alone is checked.
    public func choosingAutoDetect() -> SpeechRecognitionSettings {
        var result = self
        result.autoDetect = true
        result.enabledLanguages = []
        return result
    }

    /// A language's row tapped: under Auto-Detect it is chosen alone; otherwise checked or unchecked, in the screen's
    /// order (`packLanguages`, then any other in the order kept), and unchecking the last one goes back to Auto-Detect.
    public func tappingLanguage(_ language: String, packLanguages: [String]) -> SpeechRecognitionSettings {
        var result = self
        if self.autoDetect {
            result.autoDetect = false
            result.enabledLanguages = [language]
            return result
        }
        var enabled = self.enabledLanguages
        if let index = enabled.firstIndex(of: language) {
            enabled.remove(at: index)
        } else {
            enabled.append(language)
        }
        if enabled.isEmpty {
            return self.choosingAutoDetect()
        }
        result.enabledLanguages = packLanguages.filter { enabled.contains($0) } + enabled.filter { !packLanguages.contains($0) }
        return result
    }

    /// A variant picked in a language's menu (`code` nil: the plain entry, the keyboard rule). It is stored; with
    /// Auto-Detect off it also checks the language, and the variant already picked, picked again on a checked language,
    /// unchecks it (as iOS's dictation-language menus do).
    public func choosingVariant(_ code: String?, of language: String, packLanguages: [String]) -> SpeechRecognitionSettings {
        var result = self
        let previous = self.variants[language]
        if let code {
            result.variants[language] = code
        } else {
            result.variants.removeValue(forKey: language)
        }
        if self.autoDetect {
            return result
        }
        if self.enabledLanguages.contains(language) && previous != code {
            return result
        }
        return result.tappingLanguage(language, packLanguages: packLanguages)
    }
}

public func updateSpeechRecognitionSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (SpeechRecognitionSettings) -> SpeechRecognitionSettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(ApplicationSpecificSharedDataKeys.speechRecognitionSettings, { entry in
            let current = entry?.get(SpeechRecognitionSettings.self) ?? SpeechRecognitionSettings.defaultSettings
            return SharedPreferencesEntry(f(current))
        })
    }
}
