import Foundation
import NaturalLanguage

// Language identification for translation: one place every "what language is this text in" goes through.
//
// The device's recognizer (`NLLanguageRecognizer`) is reliable on a sentence, but not on what chats are full of. On
// one or two words it is often confidently wrong among the Cyrillic languages ("Да" reads as Bulgarian at 0.91,
// "Кек" as Kazakh, "Завтра" as Ukrainian), and a link turns a Russian message into Portuguese. So:
// - a text is cleaned before it is recognized (links, mentions, hashtags, code, emoji, digits and punctuation out);
// - a sample with too few letters is marked unreliable, and callers weigh or overrule it;
// - a Cyrillic language whose alphabet cannot have written the sample is ruled out (`ruledOutCyrillicLanguages`).
//
// `languageHints` is deliberately not used: the recognizer takes a hint as near-certainty, and a hint of Russian
// turns plain Kazakh, Bulgarian and Ukrainian sentences into Russian.

/// Below this many letters a sample is too short to tell the related languages apart.
let translationLanguageMinimumReliableLetterCount = 15

/// Languages the recognizer confuses with one another on a short text: when the user reads one of them, a short text
/// recognized as another is taken as theirs (`translationLanguageResolvingShortConfusion`).
let translationConfusableLanguageGroups: [Set<String>] = [
    ["ru", "uk", "be", "bg", "mk", "sr", "kk", "ky", "tg", "mn", "tt", "ba"]
]

/// What the recognizer makes of a sample.
public struct TranslationLanguageHypotheses: Equatable {
    /// Normalized language code (`normalizeTranslationLanguage`) to probability; sums to 1, or empty when nothing in the
    /// sample could be recognized.
    public let probabilities: [String: Double]
    /// Letters in the sample.
    public let letterCount: Int

    public static let empty = TranslationLanguageHypotheses(probabilities: [:], letterCount: 0)

    public init(probabilities: [String: Double], letterCount: Int) {
        self.probabilities = probabilities
        self.letterCount = letterCount
    }

    /// Whether the sample is long enough for its best hypothesis to be trusted on its own.
    public var isReliable: Bool {
        return self.letterCount >= translationLanguageMinimumReliableLetterCount
    }

    /// The most probable language, among `languages` when given.
    public func best(among languages: Set<String>? = nil) -> (code: String, probability: Double)? {
        var result: (code: String, probability: Double)?
        for (code, probability) in self.probabilities {
            if let languages, !languages.contains(code) {
                continue
            }
            if let current = result, current.probability > probability || (current.probability == probability && current.code < code) {
                continue
            }
            result = (code, probability)
        }
        return result
    }
}

private let urlLikeExpression = try! NSRegularExpression(pattern: "(?:https?://|www\\.)\\S*|\\S+@\\S+\\.\\S+|\\b[\\w.-]+\\.(?:[a-z]{2,})/\\S*|[@#$/][\\w.]+", options: [.caseInsensitive])

private let apostrophes: Set<Character> = ["'", "’", "ʼ"]

/// A text as the recognizer should see it: the UTF-16 ranges in `removing` (a message's entities' ranges) left out, and
/// then links, mentions, hashtags and commands, then everything that is not a letter (emoji, digits, punctuation).
/// Apostrophes inside a word stay (Ukrainian "м'ята"). At most `maxLength` characters.
public func translationLanguageSample(text: String, removing ranges: [Range<Int>] = [], maxLength: Int = 256) -> String {
    let string = NSMutableString(string: text)
    for range in ranges.sorted(by: { $0.lowerBound > $1.lowerBound }) {
        if range.lowerBound >= 0 && range.upperBound <= string.length && !range.isEmpty {
            string.replaceCharacters(in: NSRange(location: range.lowerBound, length: range.count), with: " ")
        }
    }
    // Enough raw text for `maxLength` letters in nearly every message, without cleaning a whole long post.
    if string.length > maxLength * 2 {
        string.deleteCharacters(in: NSRange(location: maxLength * 2, length: string.length - maxLength * 2))
    }
    urlLikeExpression.replaceMatches(in: string, options: [], range: NSRange(location: 0, length: string.length), withTemplate: " ")

    let characters = Array(string as String)
    var result = ""
    var count = 0
    var pendingSpace = false
    for i in 0 ..< characters.count {
        let character = characters[i]
        let keep: Bool
        if character.isLetter && !character.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) {
            keep = true
        } else if apostrophes.contains(character), i > 0, i + 1 < characters.count, characters[i - 1].isLetter, characters[i + 1].isLetter {
            keep = true
        } else {
            keep = false
        }
        if keep {
            if pendingSpace && !result.isEmpty {
                result.append(" ")
                count += 1
            }
            pendingSpace = false
            result.append(character)
            count += 1
            if count >= maxLength {
                break
            }
        } else {
            pendingSpace = true
        }
    }
    return result
}

/// What the letters of `sample` say about its Cyrillic language.
struct CyrillicLetterEvidence {
    /// Languages whose alphabet cannot have written the sample.
    var ruledOut: Set<String> = []
    /// A language only its alphabet could have written, which the recognizer does not know: Belarusian (it reads as
    /// Ukrainian or Russian).
    var certain: String?
}

/// A letter rules a language out once it is more than a stray quoted word: at least one in 40 Cyrillic letters (and
/// at least one). The Turkic languages, Tajik and Mongolian are ruled out when 20 or more Cyrillic letters have none
/// of their own letters. "ў", or "і" with "ы", is Belarusian unless "и", "щ" or a Kazakh letter is there too (Uzbek
/// has "ў" and "и"; Kazakh has "і" and "ы").
func cyrillicLetterEvidence(sample: String) -> CyrillicLetterEvidence {
    var evidence = CyrillicLetterEvidence()
    evidence.ruledOut = ruledOutCyrillicLanguages(sample: sample)
    if !evidence.ruledOut.contains("be") {
        let lowercased = sample.lowercased()
        let hasOwnLetters = lowercased.contains("ў") || (lowercased.contains("і") && lowercased.contains("ы"))
        let hasOthersLetters = lowercased.contains(where: { "ищәғқңөұүһ".contains($0) })
        if hasOwnLetters && !hasOthersLetters {
            evidence.certain = "be"
        }
    }
    return evidence
}

func ruledOutCyrillicLanguages(sample: String) -> Set<String> {
    var counts: [Character: Int] = [:]
    var cyrillicCount = 0
    for character in sample.lowercased() {
        guard let scalar = character.unicodeScalars.first, (0x0400 ... 0x052F).contains(scalar.value) else {
            continue
        }
        cyrillicCount += 1
        counts[character, default: 0] += 1
    }
    if cyrillicCount == 0 {
        return []
    }
    let threshold = max(1, cyrillicCount / 40)
    func has(_ letters: String) -> Bool {
        return letters.reduce(0, { $0 + (counts[$1] ?? 0) }) >= threshold
    }
    func hasAny(_ letters: String) -> Bool {
        return letters.contains(where: { (counts[$0] ?? 0) > 0 })
    }

    var result = Set<String>()
    if has("ыэё") {
        result.formUnion(["uk", "bg", "mk", "sr"])
    }
    if has("ъ") {
        result.formUnion(["uk", "be", "mk", "sr"])
    }
    if has("ищ") {
        result.insert("be")
    }
    if has("йщ") {
        result.formUnion(["mk", "sr"])
    }
    if cyrillicCount >= 20 {
        let ownLetters: [(String, String)] = [
            ("kk", "әғқңөұүһі"),
            ("ky", "ңөү"),
            ("tt", "әөүҗңһ"),
            ("ba", "ғҙҡңөҫүһә"),
            ("tg", "ғӣқӯҳҷ"),
            ("mn", "өү")
        ]
        for (language, letters) in ownLetters where !hasAny(letters) {
            result.insert(language)
        }
    }
    return result
}

private let languageRecognizerLock = NSLock()
private let languageRecognizer = NLLanguageRecognizer()

/// The recognizer's hypotheses for an already cleaned `sample` (`translationLanguageSample`): codes normalized and
/// merged, Cyrillic languages the letters rule out dropped, the rest renormalized. Safe to call from any thread.
public func translationLanguageHypotheses(sample: String) -> TranslationLanguageHypotheses {
    let letterCount = sample.reduce(0, { $0 + ($1.isLetter ? 1 : 0) })
    if letterCount == 0 {
        return .empty
    }

    let evidence = cyrillicLetterEvidence(sample: sample)
    if let certain = evidence.certain {
        return TranslationLanguageHypotheses(probabilities: [certain: 1.0], letterCount: letterCount)
    }
    
    let raw: [NLLanguage: Double]
    languageRecognizerLock.lock()
    languageRecognizer.reset()
    languageRecognizer.processString(sample)
    raw = languageRecognizer.languageHypotheses(withMaximum: 8)
    languageRecognizer.reset()
    languageRecognizerLock.unlock()

    let ruledOut = evidence.ruledOut
    var probabilities: [String: Double] = [:]
    for (language, probability) in raw {
        let code = normalizeTranslationLanguage(language.rawValue)
        if ruledOut.contains(code) {
            continue
        }
        probabilities[code, default: 0.0] += probability
    }
    let total = probabilities.values.reduce(0.0, +)
    if total <= 0.0 {
        return TranslationLanguageHypotheses(probabilities: [:], letterCount: letterCount)
    }
    for (code, probability) in probabilities {
        probabilities[code] = probability / total
    }
    return TranslationLanguageHypotheses(probabilities: probabilities, letterCount: letterCount)
}

/// `translationLanguageHypotheses(sample:)` of `text` cleaned (`translationLanguageSample`). The recognizer's time grows
/// with the sample (on an M-series Mac about 0.9 ms for 256 letters, 0.45 ms for 64): a check made for every message
/// on screen passes a shorter `maxLength`.
public func translationLanguageHypotheses(text: String, removing ranges: [Range<Int>] = [], maxLength: Int = 256) -> TranslationLanguageHypotheses {
    return translationLanguageHypotheses(sample: translationLanguageSample(text: text, removing: ranges, maxLength: maxLength))
}

/// `language` as recognized in a sample that cannot be trusted on its own (`isReliable` false, or a best hypothesis
/// under 0.5): when the user reads a language the recognizer confuses with it (`translationConfusableLanguageGroups`),
/// that language — the text is far likelier to be theirs than the related one a word or two looked like.
public func translationLanguageResolvingShortConfusion(_ language: String, userLanguages: Set<String>) -> String {
    if userLanguages.contains(language) {
        return language
    }
    for group in translationConfusableLanguageGroups where group.contains(language) {
        if let own = group.intersection(userLanguages).sorted().first {
            return own
        }
    }
    return language
}

/// The language of a run of messages, from each one's hypotheses: probabilities summed, each message weighing its
/// letters (at most 256). Short messages count only when no message is long enough (`isReliable`), and then a language
/// that the user's own one is confused with resolves to theirs. Nil when nothing among `supported` was recognized.
public func aggregatedTranslationLanguage(_ samples: [TranslationLanguageHypotheses], supported: Set<String>, userLanguages: Set<String>) -> String? {
    let reliable = samples.filter(\.isReliable)
    let counted = reliable.isEmpty ? samples : reliable
    var scores: [String: Double] = [:]
    for sample in counted {
        let weight = Double(min(sample.letterCount, 256))
        for (code, probability) in sample.probabilities where supported.contains(code) {
            scores[code, default: 0.0] += probability * weight
        }
    }
    guard let best = TranslationLanguageHypotheses(probabilities: scores, letterCount: 0).best()?.code else {
        return nil
    }
    if reliable.isEmpty {
        return translationLanguageResolvingShortConfusion(best, userLanguages: userLanguages)
    }
    return best
}
