import Foundation

/// Persistent AyuGram feature switches.
///
/// These are stored locally on the device and are intentionally independent
/// from Telegram account settings. Feature behavior is wired into the relevant
/// Telegram pipelines; a switch must not be exposed until its behavior is wired.
public enum AyuGramFeature: String, CaseIterable {
    case ghostMode
    case antiRead
    case antiTyping
    case antiRecording
    case antiDelete
    case antiEdit
    case stealthStories
}

public enum AyuGramFeatures {
    private static let keyPrefix = "ayugram.feature."
    public static let settingsChanged = Notification.Name("AyuGramFeatures.settingsChanged")

    public static func isEnabled(_ feature: AyuGramFeature) -> Bool {
        return UserDefaults.standard.bool(forKey: keyPrefix + feature.rawValue)
    }

    public static func setEnabled(_ enabled: Bool, for feature: AyuGramFeature) {
        UserDefaults.standard.set(enabled, forKey: keyPrefix + feature.rawValue)
        NotificationCenter.default.post(name: settingsChanged, object: nil)
    }

    /// Ghost Mode composes the network privacy switches without overwriting the
    /// user's individual choices. Archiving is always a separate opt-in.
    public static func isEffective(_ feature: AyuGramFeature) -> Bool {
        switch feature {
        case .antiRead, .antiTyping, .antiRecording, .stealthStories:
            return isEnabled(.ghostMode) || isEnabled(feature)
        case .ghostMode, .antiDelete, .antiEdit:
            return isEnabled(feature)
        }
    }
}
