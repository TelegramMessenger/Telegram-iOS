import Foundation
import TelegramCore
import SwiftSignalKit

/// The on-device speech settings (Settings ▸ Language ▸ Speech Recognition; the integration guide's §8,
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

    public static var defaultSettings: SpeechRecognitionSettings {
        return SpeechRecognitionSettings(autoDetect: true, enabledLanguages: [], localTranscription: nil, systemFallback: true)
    }

    public init(autoDetect: Bool, enabledLanguages: [String], localTranscription: Bool?, systemFallback: Bool) {
        self.autoDetect = autoDetect
        self.enabledLanguages = enabledLanguages
        self.localTranscription = localTranscription
        self.systemFallback = systemFallback
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.autoDetect = try container.decodeIfPresent(Bool.self, forKey: "autoDetect") ?? true
        self.enabledLanguages = try container.decodeIfPresent([String].self, forKey: "enabledLanguages") ?? []
        self.localTranscription = try container.decodeIfPresent(Bool.self, forKey: "localTranscription")
        self.systemFallback = try container.decodeIfPresent(Bool.self, forKey: "systemFallback") ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.autoDetect, forKey: "autoDetect")
        try container.encode(self.enabledLanguages, forKey: "enabledLanguages")
        try container.encodeIfPresent(self.localTranscription, forKey: "localTranscription")
        try container.encode(self.systemFallback, forKey: "systemFallback")
    }

    public func transcribesLocally(isPremium: Bool) -> Bool {
        return self.localTranscription ?? !isPremium
    }

    /// Auto-Detect off: the candidates a pack has are enabled, in the screen's order (`packLanguages`), or the first pack
    /// language when none is.
    public func disablingAutoDetect(candidates: [String], packLanguages: [String]) -> SpeechRecognitionSettings {
        var result = self
        result.autoDetect = false
        let enabled = packLanguages.filter { candidates.contains($0) }
        result.enabledLanguages = enabled.isEmpty ? Array(packLanguages.prefix(1)) : enabled
        return result
    }

    /// `language` on or off, in the screen's order; the last enabled language stays.
    public func togglingLanguage(_ language: String, packLanguages: [String]) -> SpeechRecognitionSettings {
        var enabled = Set(self.enabledLanguages)
        if enabled.contains(language) {
            if enabled.count > 1 {
                enabled.remove(language)
            }
        } else {
            enabled.insert(language)
        }
        var result = self
        result.enabledLanguages = packLanguages.filter { enabled.contains($0) }
        return result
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
