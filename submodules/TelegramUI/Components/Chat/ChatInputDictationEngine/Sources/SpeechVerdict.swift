import Foundation

/// tinylid's verdict on some speech (the integration guide, §5): its top class, sure when it is a language and its
/// probability reaches the bar for the speech heard; once a language was sure, another needs `switchBar` (without it
/// ru/uk keep flipping). Values only.
public struct SpeechVerdict: Equatable {
    public let language: String
    public let probability: Double
    public let isSure: Bool
    /// tinylid's top class was `other`, which stands for the dictation's fallback here (`judge`'s `otherFallback`):
    /// `language` is the fallback, `probability` is `other`'s.
    public let isOther: Bool

    public init(language: String, probability: Double, isSure: Bool, isOther: Bool = false) {
        self.language = language
        self.probability = probability
        self.isSure = isSure
        self.isOther = isOther
    }

    public static let switchBar = 0.80
    /// tinylid's catch-all classes: never a language.
    public static let catchAll: Set<String> = ["other", "nospeech"]

    /// The probability the top class needs after `speechSeconds` of speech; nil (never sure) under 1 s.
    public static func bar(speechSeconds: Double) -> Double? {
        if speechSeconds < 1.0 {
            return nil
        } else if speechSeconds < 2.0 {
            return 0.85
        } else if speechSeconds < 5.0 {
            return 0.75
        } else if speechSeconds < 10.0 {
            return 0.60
        } else {
            return 0.50
        }
    }

    /// The top class and whether it is sure; nil without scores. `confirmed`: the language last found sure, which a
    /// different one must beat at `switchBar` too.
    ///
    /// `otherFallback` (dictation only; the user's words, 2026-11-18: "When the language detected is 'other', we should
    /// use the keyboard language (if available), then system language"): when `other` is the top class, the verdict is
    /// this language's, at `other`'s probability, judged by the same bars (`isOther`). Only then: a real language on top
    /// is judged as if there were no fallback, and `other`'s share is never added to anything, the fallback's own class
    /// included. Nil or empty: `other` stays `other`, never sure.
    public static func judge(_ scores: [String: Double], speechSeconds: Double, confirmed: String?, otherFallback: String? = nil) -> SpeechVerdict? {
        // Ties by label, so the verdict doesn't depend on the dictionary's order.
        guard let top = scores.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) else {
            return nil
        }
        var language = top.key
        var isOther = false
        if top.key == "other", let otherFallback, !otherFallback.isEmpty {
            language = otherFallback
            isOther = true
        }
        var isSure = false
        if !SpeechVerdict.catchAll.contains(language), var bar = SpeechVerdict.bar(speechSeconds: speechSeconds) {
            if let confirmed, confirmed != language {
                bar = max(bar, SpeechVerdict.switchBar)
            }
            isSure = top.value >= bar
        }
        return SpeechVerdict(language: language, probability: top.value, isSure: isSure, isOther: isOther)
    }
}
