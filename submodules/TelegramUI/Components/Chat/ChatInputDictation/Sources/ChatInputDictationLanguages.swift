import Foundation
import Speech

/// The languages a dictation listens for: the app's and every keyboard's, since the keyboard up says little about the
/// language spoken. They are all heard at once until one of them is clearly the one (`ChatInputDictationLanguageRace`);
/// the one chosen leads the next dictation, which checks it again.
public struct ChatInputDictationLanguages: Equatable {
    /// At most this many recognizers run at once.
    public static let maximumCount = 4

    /// The candidates, the one whose words are shown until the choice is made first.
    public let locales: [Locale]
    /// Seconds of the audio after which the choice is made.
    public static let decisionDelay: Double = 2.0

    public init(locales: [Locale]) {
        self.locales = locales
    }

    /// `remembered`: the language the last dictation was found to be in (`DictationLanguageUsage`), if any. It leads,
    /// then `frequent`, the language messages are most often sent in (`ChatInputDictationLanguageUsage`), the keyboard
    /// up, the app's language and the other keyboards; one locale per language, the most specific one given. A language the system can't transcribe is left out, when
    /// `transcribedLanguages` are known: it would take the place of one it can.
    public static func candidates(remembered: String?, frequent: String? = nil, currentKeyboard: String?, appLanguage: String?, keyboards: [String], transcribedLanguages: [String] = []) -> ChatInputDictationLanguages {
        var identifiers: [String] = []
        for identifier in [remembered, frequent, currentKeyboard, appLanguage].compactMap({ $0 }) + keyboards {
            guard !identifier.isEmpty, identifier != "emoji", identifier != "dictation" else {
                continue
            }
            let language = ChatInputDictationLanguages.languageCode(identifier)
            if !transcribedLanguages.isEmpty && !transcribedLanguages.contains(where: { ChatInputDictationLanguages.languageCode($0) == language }) {
                continue
            }
            if let index = identifiers.firstIndex(where: { ChatInputDictationLanguages.languageCode($0) == language }) {
                // "ru" from the app and "ru-RU" from a keyboard are the same language; the region helps the recognizer.
                if !ChatInputDictationLanguages.hasRegion(identifiers[index]) && ChatInputDictationLanguages.hasRegion(identifier) {
                    identifiers[index] = identifier
                }
            } else {
                identifiers.append(identifier)
            }
        }
        if identifiers.isEmpty {
            identifiers.append(Locale.current.identifier)
        }
        let locales = identifiers.prefix(ChatInputDictationLanguages.maximumCount).map { Locale(identifier: $0) }
        return ChatInputDictationLanguages(locales: Array(locales))
    }

    /// Whether dictation is offered: the app is in English or in a language the system can transcribe, or one of the
    /// keyboards is (someone using the app in Uzbek, which it can't, can still dictate in Russian).
    public static func isOffered(appLanguage: String, keyboards: @autoclosure () -> [String], transcribedLanguages: [String]) -> Bool {
        func isTranscribed(_ identifier: String) -> Bool {
            let language = ChatInputDictationLanguages.languageCode(identifier)
            return transcribedLanguages.contains(where: { ChatInputDictationLanguages.languageCode($0) == language })
        }
        return ChatInputDictationLanguages.languageCode(appLanguage) == "en" || isTranscribed(appLanguage) || keyboards().contains(where: isTranscribed)
    }

    /// The locales the system can transcribe, with its servers or on the device.
    public static let systemTranscribedLanguages: [String] = SFSpeechRecognizer.supportedLocales().map(\.identifier)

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

/// How well a recognizer for one language is hearing the speech so far.
public struct ChatInputDictationLanguageEvidence: Equatable {
    /// How far into the audio its results go, in seconds.
    public var heardUntil: Double
    /// The confidence of each character it has written, added up, and how many those are.
    public var confidenceTotal: Double
    public var characterCount: Int
    /// Every character it has written, with a confidence or without (a volatile result has none).
    public var textCount: Int

    public init(heardUntil: Double = 0.0, confidenceTotal: Double = 0.0, characterCount: Int = 0, textCount: Int? = nil) {
        self.heardUntil = heardUntil
        self.confidenceTotal = confidenceTotal
        self.characterCount = characterCount
        self.textCount = textCount ?? characterCount
    }

    /// Its mean confidence, 0...1; nil before it has written anything.
    public var confidence: Double? {
        return self.characterCount > 0 ? self.confidenceTotal / Double(self.characterCount) : nil
    }

    /// It has written words, but none with a confidence yet: how sure it is will only be known once they are final.
    public var isAwaitingConfidence: Bool {
        return self.textCount > 0 && self.characterCount == 0
    }
}

/// Which of the languages heard at once is the one spoken, decided from values alone so that it can be tested.
public enum ChatInputDictationLanguageRace {
    /// The leader keeps its place unless another is this much more confident.
    public static let margin: Double = 0.05
    /// From this confidence a recognizer is taken to be writing the language spoken.
    public static let clearConfidence: Double = 0.7
    /// What words without a confidence count as when the choice can't wait for it: as likely right as wrong.
    public static let unmeasuredConfidence: Double = 0.5

    /// Whether this recognizer is clearly writing the language spoken.
    public static func isHeardClearly(_ evidence: ChatInputDictationLanguageEvidence) -> Bool {
        return (evidence.confidence ?? 0.0) >= ChatInputDictationLanguageRace.clearConfidence
    }

    /// Whether the choice can be made: every recognizer still running has heard `delay` seconds of the audio, none
    /// has words whose confidence is still to come, and something was said in it.
    public static func isReady(_ evidence: [ChatInputDictationLanguageEvidence], delay: Double) -> Bool {
        guard !evidence.isEmpty, evidence.allSatisfy({ $0.heardUntil >= delay && !$0.isAwaitingConfidence }) else {
            return false
        }
        return evidence.contains(where: { $0.characterCount > 0 })
    }

    /// The index of the language spoken, `leader` unless another is clearly more confident. One that heard nothing
    /// while another heard words counts as not confident at all; one whose words have no confidence yet, as
    /// `unmeasuredConfidence`.
    public static func choose(_ evidence: [ChatInputDictationLanguageEvidence], leader: Int) -> Int {
        func score(_ index: Int) -> Double {
            if evidence[index].isAwaitingConfidence {
                return ChatInputDictationLanguageRace.unmeasuredConfidence
            }
            return evidence[index].confidence ?? 0.0
        }
        var best = leader
        for index in evidence.indices where index != leader {
            if score(index) > score(leader) + ChatInputDictationLanguageRace.margin && score(index) > score(best) {
                best = index
            }
        }
        return best
    }
}
