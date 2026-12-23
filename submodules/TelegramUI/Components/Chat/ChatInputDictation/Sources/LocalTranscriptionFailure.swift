import Foundation
import TelegramCore
import ChatInputDictationEngine

/// Why the device didn't transcribe a voice or video message (`MessageServerReason`), kept on the message
/// (`LocalMessageTranscription`) for its bubble to say. With on-device transcription on the server is never used (the
/// user, 2026-11-24), so this is all such a message gets.
public enum LocalTranscriptionFailure: Equatable, Codable {
    case noSpeech
    /// A language no pack on the device writes (tinylid's label; "other" when it can't name it).
    case language(String)
    case tooLong
    /// A model missing or not loading, a download, a decode or tinyasr failing.
    case failed

    public init(reason: MessageServerReason) {
        switch reason {
        case .noSpeech:
            self = .noSpeech
        case let .otherLanguage(language):
            self = .language(language)
        case .tooLong:
            self = .tooLong
        case .noModel, .failed:
            self = .failed
        }
    }

    // Flat, by hand: it is stored as message derived data through Postbox's adapted coder, which traps on the nested
    // container a synthesized enum with a payload uses.
    private enum Kind: Int32 {
        case noSpeech = 0
        case language = 1
        case tooLong = 2
        case failed = 3
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        let kind = Kind(rawValue: try container.decodeIfPresent(Int32.self, forKey: "k") ?? Kind.failed.rawValue) ?? .failed
        switch kind {
        case .noSpeech:
            self = .noSpeech
        case .language:
            self = .language(try container.decodeIfPresent(String.self, forKey: "l") ?? "other")
        case .tooLong:
            self = .tooLong
        case .failed:
            self = .failed
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        switch self {
        case .noSpeech:
            try container.encode(Kind.noSpeech.rawValue, forKey: "k")
        case let .language(language):
            try container.encode(Kind.language.rawValue, forKey: "k")
            try container.encode(language, forKey: "l")
        case .tooLong:
            try container.encode(Kind.tooLong.rawValue, forKey: "k")
        case .failed:
            try container.encode(Kind.failed.rawValue, forKey: "k")
        }
    }
}
