import Foundation

/// The edge of a widget's bubble that stays put on screen when its height changes (`TelegramWidget.setResizeAnchor`,
/// sdk-v1 §5.6, widget-sandbox v0.1.3): `top`, the default, grows the bubble downward; `bottom` upward.
public enum MessageWidgetResizeAnchor: Equatable {
    case top
    case bottom
}

extension MessageWidgetResizeAnchor: Codable {}
