import Foundation
import UIKit
import Display
import TelegramCore

/// The inline button the pinned panel shows beside a pinned message: its reply markup when that is a single inline
/// button.
public struct ChatPinnedPanelActionButton: Equatable {
    public let title: String
    /// The custom emoji labelling the button (`ReplyMarkupButton.Style.iconFileId`), alone or before the title.
    public let iconFileId: Int64?
    public let isStarsPayment: Bool

    public init(title: String, iconFileId: Int64?, isStarsPayment: Bool) {
        self.title = title
        self.iconFileId = iconFileId
        self.isStarsPayment = isStarsPayment
    }
}

public func chatPinnedPanelActionButton(replyMarkup: ReplyMarkupMessageAttribute) -> ChatPinnedPanelActionButton? {
    guard replyMarkup.flags.contains(.inline), replyMarkup.rows.count == 1, replyMarkup.rows[0].buttons.count == 1 else {
        return nil
    }
    let button = replyMarkup.rows[0].buttons[0]
    var isStarsPayment = false
    if case .payment = button.action, button.title.contains("⭐️") {
        isStarsPayment = true
    }
    return ChatPinnedPanelActionButton(title: button.title, iconFileId: button.style?.iconFileId, isStarsPayment: isStarsPayment)
}

/// The pinned panel's action button, laid out in its own coordinates. A custom-emoji icon leads the title as on the
/// message's own button; with no title it is centred alone.
public struct ChatPinnedPanelActionButtonLayout: Equatable {
    public static let iconSize = CGSize(width: 20.0, height: 20.0)
    public static let iconSpacing: CGFloat = 4.0

    public let size: CGSize
    public let titleFrame: CGRect
    public let iconFrame: CGRect?
}

/// `titleSize` is `.zero` for a button without a title.
public func chatPinnedPanelActionButtonLayout(titleSize: CGSize, titleHasRTL: Bool, hasIcon: Bool) -> ChatPinnedPanelActionButtonLayout {
    let iconSize = ChatPinnedPanelActionButtonLayout.iconSize
    var contentWidth = titleSize.width
    if hasIcon {
        contentWidth += iconSize.width
        if titleSize.width > 0.0 {
            contentWidth += ChatPinnedPanelActionButtonLayout.iconSpacing
        }
    }
    let size = CGSize(width: max(contentWidth + 20.0, 40.0), height: 28.0)
    let contentX = floorToScreenPixels((size.width - contentWidth) / 2.0)

    var titleFrame = CGRect(origin: CGPoint(x: contentX, y: floorToScreenPixels((size.height - titleSize.height) / 2.0)), size: titleSize)
    var iconFrame: CGRect?
    if hasIcon {
        let iconY = floorToScreenPixels((size.height - iconSize.height) / 2.0)
        // The icon leads the title in reading order, so it follows the title visually in RTL.
        if titleHasRTL {
            iconFrame = CGRect(origin: CGPoint(x: contentX + contentWidth - iconSize.width, y: iconY), size: iconSize)
        } else {
            iconFrame = CGRect(origin: CGPoint(x: contentX, y: iconY), size: iconSize)
            titleFrame.origin.x = contentX + contentWidth - titleSize.width
        }
    }
    return ChatPinnedPanelActionButtonLayout(size: size, titleFrame: titleFrame, iconFrame: iconFrame)
}
