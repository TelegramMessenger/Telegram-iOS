import Foundation
import UIKit
import TelegramPresentationData

/// The theme a hosted chat-list row draws with inside a card: on a coloured page its title, message and date take the
/// card's colours (theme text would read dark on the coloured card); on the standard look it is the theme itself.
func profileCardTheme(base: PresentationTheme, colors: ProfileInfoCardView.Colors, isColored: Bool) -> PresentationTheme {
    guard isColored else {
        return base
    }
    let chatList = base.chatList.withUpdated(
        itemBackgroundColor: .clear,
        titleColor: colors.value,
        dateTextColor: colors.label,
        authorNameColor: colors.value,
        messageTextColor: colors.label,
        checkmarkColor: colors.label,
        muteIconColor: colors.label
    )
    return PresentationTheme(name: base.name, index: base.index, referenceTheme: base.referenceTheme, overallDarkAppearance: base.overallDarkAppearance, intro: base.intro, passcode: base.passcode, rootController: base.rootController, list: base.list, chatList: chatList, chat: base.chat, actionSheet: base.actionSheet, contextMenu: base.contextMenu, inAppNotification: base.inAppNotification, chart: base.chart, preview: base.preview)
}
