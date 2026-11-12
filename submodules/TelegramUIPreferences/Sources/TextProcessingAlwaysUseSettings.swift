import Foundation
import TelegramCore

/// The AI Editor's parameters a chat keeps with "Always use in this chat" on: what the editor was set to (its tab, and
/// the language, style and emoji choice of that tab), applied to every message sent there. The chat keeps them on the
/// server as its `AiComposeChatStyle` (layer 234), which holds a tone, a language and the emoji choice: Fix and a
/// prompt style have no server form, so the editor offers the switch only where `chatStyle` is not nil.
public struct TextProcessingAlwaysUseSettings: Equatable {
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

    public init(kind: Kind, language: String?, emojify: Bool, style: Style) {
        self.kind = kind
        self.language = language
        self.emojify = emojify
        self.style = style
    }

    /// The chat's server style as the editor's parameters: Translate with a language, Stylize without. Nil for a tone
    /// given by its link (`slug`), which another client may have saved and this one cannot show or apply.
    public init?(chatStyle: AiComposeChatStyle) {
        let style: Style
        switch chatStyle.tone {
        case .none:
            style = .neutral
        case let .standard(type):
            style = .standard(type)
        case let .custom(id, accessHash):
            style = .custom(id: id, accessHash: accessHash)
        case .slug:
            return nil
        }
        if let language = chatStyle.toLanguage, !language.isEmpty {
            self.init(kind: .translate, language: language, emojify: chatStyle.emojify, style: style)
        } else {
            self.init(kind: .stylize, language: nil, emojify: chatStyle.emojify, style: style)
        }
    }

    /// The parameters in the server's form; nil where it has none (Fix, a prompt style) or where they would leave the
    /// text as it is (Stylize with no style and no emoji), which the server reads as no style.
    public var chatStyle: AiComposeChatStyle? {
        let tone: AiComposeChatStyle.Tone?
        switch self.style {
        case .neutral:
            tone = nil
        case .prompt:
            return nil
        case let .standard(type):
            tone = .standard(type)
        case let .custom(id, accessHash):
            tone = .custom(id: id, accessHash: accessHash)
        }
        let result: AiComposeChatStyle
        switch self.kind {
        case .translate:
            guard let language = self.language, !language.isEmpty else {
                return nil
            }
            result = AiComposeChatStyle(tone: tone, toLanguage: language, emojify: self.emojify)
        case .stylize:
            result = AiComposeChatStyle(tone: tone, toLanguage: nil, emojify: self.emojify)
        case .fix:
            return nil
        }
        return result.isEmpty ? nil : result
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
            case .slug:
                // A tone by its link: never picked in the editor, and the setting keeps no slugs.
                self = .neutral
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
