import Foundation

/// A word tinyasr wrote, with its punctuation and capitalization, and where it is in the audio (seconds).
/// `joinsPrevious`: written without a space before it (tinyasr's `join`: Khmer is cut into syllables, each with its
/// own times).
public struct TinyASRWord: Equatable {
    public var text: String
    public var start: Double
    public var end: Double
    public var joinsPrevious: Bool

    public init(text: String, start: Double, end: Double, joinsPrevious: Bool = false) {
        self.text = text
        self.start = start
        self.end = end
        self.joinsPrevious = joinsPrevious
    }

    /// The words as text: a space before each, except before one that joins the previous.
    public static func joinedText(_ words: [TinyASRWord]) -> String {
        return TinyASRWord.append(words, to: "")
    }

    /// Whole words: a piece that joins the previous one (Khmer syllables) extends it; empty ones are dropped.
    public static func wholeWords(_ words: [TinyASRWord]) -> [TinyASRWord] {
        var result: [TinyASRWord] = []
        for word in words {
            if word.joinsPrevious, var last = result.last {
                last.text += word.text
                last.end = max(last.end, word.end)
                result[result.count - 1] = last
            } else {
                let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    result.append(TinyASRWord(text: text, start: word.start, end: max(word.start, word.end)))
                }
            }
        }
        return result
    }

    /// `words` after `text`, spaced the same way (no space at the very start).
    public static func append(_ words: [TinyASRWord], to text: String) -> String {
        var result = text
        for word in words where !word.text.isEmpty {
            if !result.isEmpty && !word.joinsPrevious {
                result += " "
            }
            result += word.text
        }
        return result
    }
}

/// What a tinyasr stream reports after each push (`include/tinyasr.h`).
public enum TinyASREvent: Equatable {
    /// Final words, after all earlier ones; they never change.
    case commit([TinyASRWord])
    /// The words not final yet, replacing the previous partial: `open` from the full-context re-decode, `tail` from
    /// the streaming pass after it.
    case partial(open: [TinyASRWord], tail: [TinyASRWord])
    /// With several languages allowed, the recognizer switched to this one. The dictation fixes one, so it only logs it.
    case language(String)
    /// The end-of-turn head at a pause: the time and how likely the speaker has finished. Logged only.
    case endOfTurn(at: Double, probability: Double)

    /// The events of one JSON array. Types it doesn't know are skipped; JSON it can't read gives none.
    public static func parse(_ json: String) -> [TinyASREvent] {
        guard let data = json.data(using: .utf8), let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return []
        }
        var events: [TinyASREvent] = []
        for object in array {
            switch object["type"] as? String {
            case "commit":
                events.append(.commit(TinyASREvent.words(object["words"])))
            case "partial":
                events.append(.partial(open: TinyASREvent.words(object["open"]), tail: TinyASREvent.words(object["tail"])))
            case "language":
                // The pack's code ("uz-Cyrl"), read as the dictation's label ("uz").
                if let language = object["lang"] as? String {
                    events.append(.language(TinyASRLanguageCodes.label(of: language)))
                }
            case "eou":
                if let at = (object["at"] as? NSNumber)?.doubleValue, let probability = (object["p"] as? NSNumber)?.doubleValue {
                    events.append(.endOfTurn(at: at, probability: probability))
                }
            default:
                break
            }
        }
        return events
    }

    private static func words(_ value: Any?) -> [TinyASRWord] {
        guard let array = value as? [[String: Any]] else {
            return []
        }
        return array.compactMap { object in
            guard let text = object["text"] as? String else {
                return nil
            }
            return TinyASRWord(text: text, start: (object["start"] as? NSNumber)?.doubleValue ?? 0.0, end: (object["end"] as? NSNumber)?.doubleValue ?? 0.0, joinsPrevious: (object["join"] as? Bool) ?? false)
        }
    }
}
