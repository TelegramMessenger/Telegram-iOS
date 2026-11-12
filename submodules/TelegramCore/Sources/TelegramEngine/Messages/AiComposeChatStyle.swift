import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// The AI composer's parameters a chat keeps on the server (layer 234, `aicompose.setChatStyle`): the tone, the language
/// to translate to and the emoji choice. Private to the user; it reaches the other devices on drafts (`ai_style` of a
/// `draftMessage` or a `draftMessageEmpty`), and lives apart from the draft: sending, saving or clearing a draft keeps it.
/// It is the input form, so it goes back into `messages.composeMessageWithAI` field by field.
public struct AiComposeChatStyle: Codable, Equatable {
    public enum Tone: Equatable {
        /// A default tone (`inputAiComposeToneDefault`).
        case standard(String)
        /// A cloud tone (`inputAiComposeToneID`).
        case custom(id: Int64, accessHash: Int64)
        /// A cloud tone by its link (`inputAiComposeToneSlug`): this client never sets one, another one may have.
        case slug(String)
    }

    public var tone: Tone?
    public var toLanguage: String?
    public var emojify: Bool
    public var proofread: Bool

    // Flat fields: the Postbox coder keeps no nested containers.
    private enum CodingKeys: String, CodingKey {
        case toneKind = "tk"
        case toneText = "tt"
        case toneId = "ti"
        case toneAccessHash = "th"
        case toLanguage = "l"
        case emojify = "e"
        case proofread = "p"
    }

    public init(tone: Tone?, toLanguage: String?, emojify: Bool, proofread: Bool = false) {
        self.tone = tone
        self.toLanguage = toLanguage
        self.emojify = emojify
        self.proofread = proofread
    }

    /// Nothing set: the server's reset (no `style`, or an empty one).
    public var isEmpty: Bool {
        return self.tone == nil && (self.toLanguage ?? "").isEmpty && !self.emojify && !self.proofread
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Int32.self, forKey: .toneKind) {
        case 1:
            self.tone = .standard(try container.decode(String.self, forKey: .toneText))
        case 2:
            self.tone = .custom(id: try container.decode(Int64.self, forKey: .toneId), accessHash: try container.decode(Int64.self, forKey: .toneAccessHash))
        case 3:
            self.tone = .slug(try container.decode(String.self, forKey: .toneText))
        default:
            self.tone = nil
        }
        self.toLanguage = try container.decodeIfPresent(String.self, forKey: .toLanguage)
        self.emojify = try container.decode(Bool.self, forKey: .emojify)
        self.proofread = try container.decodeIfPresent(Bool.self, forKey: .proofread) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self.tone {
        case .none:
            try container.encode(0 as Int32, forKey: .toneKind)
        case let .standard(type):
            try container.encode(1 as Int32, forKey: .toneKind)
            try container.encode(type, forKey: .toneText)
        case let .custom(id, accessHash):
            try container.encode(2 as Int32, forKey: .toneKind)
            try container.encode(id, forKey: .toneId)
            try container.encode(accessHash, forKey: .toneAccessHash)
        case let .slug(slug):
            try container.encode(3 as Int32, forKey: .toneKind)
            try container.encode(slug, forKey: .toneText)
        }
        try container.encodeIfPresent(self.toLanguage, forKey: .toLanguage)
        try container.encode(self.emojify, forKey: .emojify)
        try container.encode(self.proofread, forKey: .proofread)
    }
}

extension AiComposeChatStyle {
    /// Nil for an empty style. A single-use tone (a prompt) cannot be saved, so a style never carries one; were it to,
    /// the style is read without a tone.
    init?(apiStyle: Api.InputAiComposeStyle) {
        switch apiStyle {
        case let .inputAiComposeStyle(data):
            var tone: Tone?
            switch data.tone {
            case let .inputAiComposeToneDefault(toneData):
                tone = .standard(toneData.tone)
            case let .inputAiComposeToneID(toneData):
                tone = .custom(id: toneData.id, accessHash: toneData.accessHash)
            case let .inputAiComposeToneSlug(toneData):
                tone = .slug(toneData.slug)
            case .inputAiComposeToneSingleUse, .none:
                tone = nil
            }
            self.init(tone: tone, toLanguage: data.toLang, emojify: (data.flags & (1 << 2)) != 0, proofread: (data.flags & (1 << 3)) != 0)
            if self.isEmpty {
                return nil
            }
        }
    }

    var apiStyle: Api.InputAiComposeStyle {
        var flags: Int32 = 0
        var apiTone: Api.InputAiComposeTone?
        switch self.tone {
        case .none:
            break
        case let .standard(type):
            apiTone = .inputAiComposeToneDefault(Api.InputAiComposeTone.Cons_inputAiComposeToneDefault(tone: type))
        case let .custom(id, accessHash):
            apiTone = .inputAiComposeToneID(Api.InputAiComposeTone.Cons_inputAiComposeToneID(id: id, accessHash: accessHash))
        case let .slug(slug):
            apiTone = .inputAiComposeToneSlug(Api.InputAiComposeTone.Cons_inputAiComposeToneSlug(slug: slug))
        }
        if apiTone != nil {
            flags |= 1 << 0
        }
        let toLanguage = self.toLanguage.flatMap { $0.isEmpty ? nil : $0 }
        if toLanguage != nil {
            flags |= 1 << 1
        }
        if self.emojify {
            flags |= 1 << 2
        }
        if self.proofread {
            flags |= 1 << 3
        }
        return .inputAiComposeStyle(Api.InputAiComposeStyle.Cons_inputAiComposeStyle(flags: flags, tone: apiTone, toLang: toLanguage))
    }
}

/// The chat's style a server draft carries: a `draftMessage`'s or a `draftMessageEmpty`'s `ai_style`. A chat without a
/// draft and without a style has none at all, so a missing draft reads as no style too.
func _internal_aiComposeChatStyle(apiDraft: Api.DraftMessage?) -> AiComposeChatStyle? {
    switch apiDraft {
    case let .draftMessage(data):
        return data.aiStyle.flatMap(AiComposeChatStyle.init(apiStyle:))
    case let .draftMessageEmpty(data):
        return data.aiStyle.flatMap(AiComposeChatStyle.init(apiStyle:))
    case .none:
        return nil
    }
}

/// Stores the chat's style (nil: none), as the server reported it or as this device set it.
func _internal_storeAiComposeChatStyle(transaction: Transaction, peerId: PeerId, style: AiComposeChatStyle?) {
    let key = PreferencesKeys.aiComposeChatStyle(peerId: peerId)
    let current = transaction.getPreferencesEntry(key: key)?.get(AiComposeChatStyle.self)
    if current == style {
        return
    }
    if let style {
        transaction.setPreferencesEntry(key: key, value: PreferencesEntry(style))
    } else {
        transaction.setPreferencesEntry(key: key, value: nil)
    }
}

public enum SetAiComposeChatStyleError {
    case generic
    case toneInvalid
    case languageInvalid
}

/// Saves the chat's style on the server (nil or an empty style resets it). The local copy changes at once and goes
/// back to what it was when the server refuses.
func _internal_setAiComposeChatStyle(account: Account, peerId: PeerId, style: AiComposeChatStyle?) -> Signal<Never, SetAiComposeChatStyleError> {
    let style = style.flatMap { $0.isEmpty ? nil : $0 }
    return account.postbox.transaction { transaction -> (Api.InputPeer, AiComposeChatStyle?)? in
        guard let inputPeer = transaction.getPeer(peerId).flatMap(apiInputPeer) else {
            return nil
        }
        let previous = transaction.getPreferencesEntry(key: PreferencesKeys.aiComposeChatStyle(peerId: peerId))?.get(AiComposeChatStyle.self)
        _internal_storeAiComposeChatStyle(transaction: transaction, peerId: peerId, style: style)
        return (inputPeer, previous)
    }
    |> castError(SetAiComposeChatStyleError.self)
    |> mapToSignal { data -> Signal<Never, SetAiComposeChatStyleError> in
        guard let (inputPeer, previous) = data else {
            return .fail(.generic)
        }
        var flags: Int32 = 0
        if style != nil {
            flags |= 1 << 0
        }
        return account.network.request(Api.functions.aicompose.setChatStyle(flags: flags, peer: inputPeer, style: style?.apiStyle))
        |> mapError { error -> SetAiComposeChatStyleError in
            if error.errorDescription == "AICOMPOSE_TONE_INVALID" {
                return .toneInvalid
            } else if error.errorDescription == "AICOMPOSE_STYLE_LANG_INVALID" {
                return .languageInvalid
            }
            return .generic
        }
        |> `catch` { error -> Signal<Api.Bool, SetAiComposeChatStyleError> in
            return account.postbox.transaction { transaction -> Void in
                // Only this request's own value goes back: a newer one (another set, or the server's) stays.
                let key = PreferencesKeys.aiComposeChatStyle(peerId: peerId)
                if transaction.getPreferencesEntry(key: key)?.get(AiComposeChatStyle.self) == style {
                    _internal_storeAiComposeChatStyle(transaction: transaction, peerId: peerId, style: previous)
                }
            }
            |> castError(SetAiComposeChatStyleError.self)
            |> mapToSignal { _ -> Signal<Api.Bool, SetAiComposeChatStyleError> in
                return .fail(error)
            }
        }
        |> ignoreValues
    }
}

public extension TelegramEngine.EngineData.Item.Peer {
    /// The chat's AI composer style ("Always use in this chat"); nil when it has none.
    struct AiComposeStyle: TelegramEngineDataItem, PostboxViewDataItem {
        public typealias Result = AiComposeChatStyle?

        fileprivate let id: EnginePeer.Id

        public init(id: EnginePeer.Id) {
            self.id = id
        }

        var key: PostboxViewKey {
            return .preferences(keys: Set([PreferencesKeys.aiComposeChatStyle(peerId: self.id)]))
        }

        func extract(view: PostboxView) -> Result {
            guard let view = view as? PreferencesView else {
                preconditionFailure()
            }
            return view.values[PreferencesKeys.aiComposeChatStyle(peerId: self.id)]?.get(AiComposeChatStyle.self)
        }
    }
}
