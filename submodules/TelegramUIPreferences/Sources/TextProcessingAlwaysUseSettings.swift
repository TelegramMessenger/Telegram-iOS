import Foundation
import TelegramCore

/// The AI Editor's parameters a chat keeps with "Always use in this chat" on: what the editor was set to (its tab, and
/// the language, style and emoji choice of that tab), applied to every message sent there.
public struct TextProcessingAlwaysUseSettings: Codable, Equatable {
    public enum Kind: Int32 {
        case translate = 0
        case stylize = 1
        case fix = 2
    }

    public enum Style: Equatable {
        case neutral
        case prompt(String)
        case standard(String)
        case custom(id: Int64, accessHash: Int64)
    }

    public var kind: Kind
    public var language: String?
    public var emojify: Bool
    public var style: Style

    // Flat fields: the Postbox coder keeps no nested containers.
    private enum CodingKeys: String, CodingKey {
        case kind = "k"
        case language = "l"
        case emojify = "e"
        case styleKind = "sk"
        case styleText = "st"
        case styleId = "si"
        case styleAccessHash = "sh"
    }

    public init(kind: Kind, language: String?, emojify: Bool, style: Style) {
        self.kind = kind
        self.language = language
        self.emojify = emojify
        self.style = style
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = Kind(rawValue: try container.decode(Int32.self, forKey: .kind)) ?? .stylize
        self.language = try container.decodeIfPresent(String.self, forKey: .language)
        self.emojify = try container.decode(Bool.self, forKey: .emojify)
        switch try container.decode(Int32.self, forKey: .styleKind) {
        case 1:
            self.style = .prompt(try container.decodeIfPresent(String.self, forKey: .styleText) ?? "")
        case 2:
            self.style = .standard(try container.decodeIfPresent(String.self, forKey: .styleText) ?? "")
        case 3:
            self.style = .custom(id: try container.decode(Int64.self, forKey: .styleId), accessHash: try container.decode(Int64.self, forKey: .styleAccessHash))
        default:
            self.style = .neutral
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.kind.rawValue, forKey: .kind)
        try container.encodeIfPresent(self.language, forKey: .language)
        try container.encode(self.emojify, forKey: .emojify)
        switch self.style {
        case .neutral:
            try container.encode(0 as Int32, forKey: .styleKind)
        case let .prompt(text):
            try container.encode(1 as Int32, forKey: .styleKind)
            try container.encode(text, forKey: .styleText)
        case let .standard(type):
            try container.encode(2 as Int32, forKey: .styleKind)
            try container.encode(type, forKey: .styleText)
        case let .custom(id, accessHash):
            try container.encode(3 as Int32, forKey: .styleKind)
            try container.encode(id, forKey: .styleId)
            try container.encode(accessHash, forKey: .styleAccessHash)
        }
    }

    /// The editor's parameters; nil for generating, which does not rewrite a message.
    public init?(mode: TelegramComposeAIMessageMode) {
        switch mode {
        case let .translate(toLanguage, emojify, style):
            self.init(kind: .translate, language: toLanguage, emojify: emojify, style: Style(style))
        case let .stylize(emojify, style):
            self.init(kind: .stylize, language: nil, emojify: emojify, style: Style(style))
        case .proofread:
            self.init(kind: .fix, language: nil, emojify: false, style: .neutral)
        case .generate:
            return nil
        }
    }

    /// The request for the server; nil where it would leave the text as it is (a neutral style without emoji).
    public var mode: TelegramComposeAIMessageMode? {
        switch self.kind {
        case .translate:
            guard let language = self.language, !language.isEmpty else {
                return nil
            }
            return .translate(toLanguage: language, emojify: self.emojify, style: self.style.reference)
        case .stylize:
            if self.style == .neutral && !self.emojify {
                return nil
            }
            return .stylize(emojify: self.emojify, style: self.style.reference)
        case .fix:
            return .proofread
        }
    }

    public var styleReference: TelegramComposeAIMessageMode.StyleReference {
        return self.style.reference
    }
}

extension TextProcessingAlwaysUseSettings.Style {
    public init(_ reference: TelegramComposeAIMessageMode.StyleReference) {
        switch reference {
        case .neutral:
            self = .neutral
        case let .prompt(prompt):
            self = prompt.isEmpty ? .neutral : .prompt(prompt)
        case let .style(style):
            switch style {
            case let .standard(type):
                self = .standard(type)
            case let .custom(id, accessHash):
                self = .custom(id: id, accessHash: accessHash)
            }
        }
    }

    public var reference: TelegramComposeAIMessageMode.StyleReference {
        switch self {
        case .neutral:
            return .neutral
        case let .prompt(prompt):
            return .prompt(prompt)
        case let .standard(type):
            return .style(.standard(type))
        case let .custom(id, accessHash):
            return .style(.custom(id: id, accessHash: accessHash))
        }
    }
}
