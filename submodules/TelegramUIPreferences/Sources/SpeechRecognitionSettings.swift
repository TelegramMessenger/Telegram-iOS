import Foundation
import TelegramCore
import SwiftSignalKit

/// The on-device speech settings (Settings ▸ Data and Storage ▸ Transcription; the integration guide's §8,
/// `docs/superpowers/specs/2026-11-17-speech-guide-alignment-design.md`). Device-wide, as the models are.
public struct SpeechRecognitionSettings: Codable, Equatable {
    /// Dictation finds the language among the person's (on by default); off, it recognizes `enabledLanguages`.
    public var autoDetect: Bool
    /// With Auto-Detect off: the languages dictation recognizes, in the screen's order (packs as the server lists them).
    public var enabledLanguages: [String]
    /// Transcribe voice and video messages on the device, one value with Premium and one without (the guide of
    /// 2026-11-24, §8.3: buying or losing Premium switches to the other's); nil: the default, off with Premium (it has
    /// server transcription), on without. Read and set through `transcribesLocally` /
    /// `choosingVoiceMessageTranscription`.
    public var localTranscriptionPremium: Bool?
    public var localTranscriptionFree: Bool?
    /// "Transcribe While Recording" ("Live Text While Recording" until 2026-11-27): a voice recording in the composer
    /// can turn into dictation (on by default; it replaced Debug Settings ▸ "Chat: voice dictation", the user, 2026-11-24).
    public var liveText: Bool
    /// The variant picked for a language a pack writes in several codes (label → pack code: "uz" → "uz-Cyrl"); a
    /// language not here gets the model's default (`TinyASRLanguageCodes.defaultCode`: "uz-Latn", "ar"; the guide of
    /// 2026-11-24, §3.2), in dictation and messages alike.
    public var variants: [String: String]
    /// Live captions in the video player (off by default; the guide of 2026-11-24, §8.5).
    public var videoCaptions: Bool

    public static var defaultSettings: SpeechRecognitionSettings {
        return SpeechRecognitionSettings(autoDetect: true, enabledLanguages: [])
    }

    public init(autoDetect: Bool, enabledLanguages: [String], localTranscriptionPremium: Bool? = nil, localTranscriptionFree: Bool? = nil, liveText: Bool = true, variants: [String: String] = [:], videoCaptions: Bool = false) {
        self.autoDetect = autoDetect
        self.enabledLanguages = enabledLanguages
        self.localTranscriptionPremium = localTranscriptionPremium
        self.localTranscriptionFree = localTranscriptionFree
        self.liveText = liveText
        self.variants = variants
        self.videoCaptions = videoCaptions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.autoDetect = try container.decodeIfPresent(Bool.self, forKey: "autoDetect") ?? true
        self.enabledLanguages = try container.decodeIfPresent([String].self, forKey: "enabledLanguages") ?? []
        // One value before the two ("localTranscription", 2026-11-24): it seeds both. No longer written.
        let single = try container.decodeIfPresent(Bool.self, forKey: "localTranscription")
        self.localTranscriptionPremium = try container.decodeIfPresent(Bool.self, forKey: "localTranscriptionPremium") ?? single
        self.localTranscriptionFree = try container.decodeIfPresent(Bool.self, forKey: "localTranscriptionFree") ?? single
        // "systemFallback" (Apple's recognizer for the languages no pack has; its row long gone, removed 2026-11-25) may
        // still be stored: not read.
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
        self.videoCaptions = try container.decodeIfPresent(Bool.self, forKey: "videoCaptions") ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.autoDetect, forKey: "autoDetect")
        try container.encode(self.enabledLanguages, forKey: "enabledLanguages")
        try container.encodeIfPresent(self.localTranscriptionPremium, forKey: "localTranscriptionPremium")
        try container.encodeIfPresent(self.localTranscriptionFree, forKey: "localTranscriptionFree")
        try container.encode(self.liveText, forKey: "liveText")
        let variants = self.variants.sorted(by: { $0.key < $1.key })
        try container.encode(variants.map(\.key), forKey: "variantLanguages")
        try container.encode(variants.map(\.value), forKey: "variantCodes")
        try container.encode(self.videoCaptions, forKey: "videoCaptions")
    }

    /// Voice Message Transcription's row tapped (On Device or Cloud-based; the design of 2026-11-27): the value of the
    /// state it is tapped in, Premium's or the one without, only. Cloud-based needs Premium: nil without it (the screen
    /// shows "Premium Required"). A value stored off without Premium (the switch before 2026-11-27 could) stays until
    /// On Device is chosen.
    public func choosingVoiceMessageTranscription(onDevice: Bool, isPremium: Bool) -> SpeechRecognitionSettings? {
        if !onDevice && !isPremium {
            return nil
        }
        var result = self
        if isPremium {
            result.localTranscriptionPremium = onDevice
        } else {
            result.localTranscriptionFree = onDevice
        }
        return result
    }

    public func transcribesLocally(isPremium: Bool) -> Bool {
        if isPremium {
            return self.localTranscriptionPremium ?? false
        } else {
            return self.localTranscriptionFree ?? true
        }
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

    /// A variant picked in a language's menu. It is stored; with Auto-Detect off it also checks the language, and the
    /// variant in use (`inUse`: the one picked, else the model's default; `SpeechModelVariants.current`), picked again on
    /// a checked language, unchecks it (as iOS's dictation-language menus do). The menu has no plain entry since the
    /// guide of 2026-11-24 (the default is a variant like the others).
    public func choosingVariant(_ code: String, of language: String, inUse: String?, packLanguages: [String]) -> SpeechRecognitionSettings {
        var result = self
        result.variants[language] = code
        if self.autoDetect {
            return result
        }
        let pickedAgain = inUse.map { $0.caseInsensitiveCompare(code) == .orderedSame } ?? false
        if self.enabledLanguages.contains(language) && !pickedAgain {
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
