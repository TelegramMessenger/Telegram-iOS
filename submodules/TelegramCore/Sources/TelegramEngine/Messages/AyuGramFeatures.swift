import Foundation

/// Persistent AyuGram feature switches.
///
/// These are stored locally on the device and are intentionally independent
/// from Telegram account settings. Feature behavior is wired into the relevant
/// Telegram pipelines; a switch must not be exposed until its behavior is wired.
public enum AyuGramFeature: String, CaseIterable {
    case ghostMode
}

public enum AyuGramFeatures {
    private static let keyPrefix = "ayugram.feature."

    public static func isEnabled(_ feature: AyuGramFeature) -> Bool {
        return UserDefaults.standard.bool(forKey: keyPrefix + feature.rawValue)
    }

    public static func setEnabled(_ enabled: Bool, for feature: AyuGramFeature) {
        UserDefaults.standard.set(enabled, forKey: keyPrefix + feature.rawValue)
    }
}
