import Foundation
import TelegramUIPreferences

/// The language messages are most often sent in, which dictation starts in. Each text message sent adds its language
/// (the keyboard's, or the dictation's when it was dictated) with a weight that fades with every later send, so that
/// the last few dozen messages count and a change of habit shows within a day or two.
public enum ChatInputDictationLanguageUsage {
    /// Every weight is multiplied by this at each send.
    public static let decay: Double = 0.97
    /// No language is the frequent one before this many sends,
    public static let minimumCount: Int32 = 5
    /// nor without more than this share of the weight (above a half: of two languages used in turn, the last one
    /// sent always has a little more).
    public static let minimumShare: Double = 0.6
    /// A weight that has faded below this is dropped.
    private static let minimumWeight: Double = 0.01

    /// `usage` with a message sent in `language` (a keyboard's or a locale identifier) added; nil when the identifier
    /// names no language (the emoji keyboard, dictation's own input mode).
    public static func recording(_ language: String, in usage: DictationLanguageUsage) -> DictationLanguageUsage? {
        guard !language.isEmpty, language != "emoji", language != "dictation" else {
            return nil
        }
        let code = ChatInputDictationLanguages.languageCode(language)
        var entries: [DictationLanguageUsage.Entry] = []
        var found = false
        for var entry in usage.entries {
            entry.weight *= ChatInputDictationLanguageUsage.decay
            if entry.language == code {
                entry.weight += 1.0
                found = true
            }
            if entry.weight >= ChatInputDictationLanguageUsage.minimumWeight {
                entries.append(entry)
            }
        }
        if !found {
            entries.append(DictationLanguageUsage.Entry(language: code, weight: 1.0))
        }
        return DictationLanguageUsage(entries: entries, count: usage.count + 1, lastDictationLanguage: usage.lastDictationLanguage)
    }

    /// The language code messages are most often sent in, nil while none clearly is.
    public static func frequentLanguage(_ usage: DictationLanguageUsage) -> String? {
        let total = usage.entries.reduce(0.0, { $0 + $1.weight })
        guard usage.count >= ChatInputDictationLanguageUsage.minimumCount, total > 0.0, let best = usage.entries.max(by: { $0.weight < $1.weight }), best.weight / total > ChatInputDictationLanguageUsage.minimumShare else {
            return nil
        }
        return best.language
    }
}
