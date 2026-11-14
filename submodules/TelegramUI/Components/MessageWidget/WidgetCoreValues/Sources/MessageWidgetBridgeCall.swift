import Foundation

/// SDK v1 §2.5: a link the runtime checked and the press allowed. The host must confirm either before it opens.
/// §2.6: a haptic the runtime let through its rate limit: `impact` with a style, `notification` with a type, or
/// `selection` with none.
/// widget-sandbox v0.2 (sdk-v1 §2.13–§2.15): a request the runtime's gate admitted, to answer with
/// `completeRequest(id:outcome:)` exactly once (`wallet`, v0.5.0: it asks for the user's wallet card); a text to copy,
/// after a tap; whether the widget watches its shared state. v0.5.0 (§2.18): a wallet call the gate admitted, answered
/// the same way.
public enum MessageWidgetBridgeCall: Equatable {
    case openLink(String)
    case openTelegramLink(String)
    case haptic(kind: String, value: String?)
    case request(id: Int64, data: Data, wallet: Bool)
    case wallet(id: Int64, call: MessageWidgetWalletCall)
    case copyText(String)
    case watchPublicData(Bool)
}

extension MessageWidgetBridgeCall {
    /// The longest URL `openLink` hands the host, in UTF-8 bytes; a longer one is refused.
    public static let maximumLinkLength = 4096
}

extension MessageWidgetBridgeCall: Codable {}
