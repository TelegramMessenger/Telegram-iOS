import Foundation

/// The `speech_to_text` app config key (the guide of 2026-11-24, §2.1): whether any on-device speech is offered, with the
/// server's list holding at least one tinyasr model (`SpeechModelCatalog.offersSpeech`). Values only.
public enum SpeechToTextGate: Equatable {
    /// Everyone.
    case enabled
    /// Premium users only.
    case premium
    case disabled

    public static let appConfigKey = "speech_to_text"

    /// The key's value: "enabled", "premium" or "disabled"; or a boolean or a number, true or not 0 enabled, false or 0
    /// disabled (the user, 2026-11-25: false hides everything about speech to text); absent, enabled; any other value,
    /// disabled.
    public init(appConfigValue: Any?) {
        guard let appConfigValue else {
            self = .enabled
            return
        }
        if !(appConfigValue is String), let number = appConfigValue as? NSNumber {
            self = number.boolValue ? .enabled : .disabled
            return
        }
        switch appConfigValue as? String {
        case "enabled":
            self = .enabled
        case "premium":
            self = .premium
        default:
            self = .disabled
        }
    }

    public func allows(isPremium: Bool) -> Bool {
        switch self {
        case .enabled:
            return true
        case .premium:
            return isPremium
        case .disabled:
            return false
        }
    }
}

/// When the app asks for the model list again (the guide's §2.3), beyond TelegramCore's schedule. Values only.
public enum SpeechModelListCheck {
    /// Before tinylid is used (a dictation, a voice message): the list once an hour at most, so a newer tinylid, which
    /// knows newer languages, is seen and downloaded at once.
    public static func isDueBeforeLanguageIdentification(fetchedAt: Int32?, now: Int32) -> Bool {
        guard let fetchedAt else {
            return true
        }
        return now - fetchedAt >= 60 * 60
    }
}
