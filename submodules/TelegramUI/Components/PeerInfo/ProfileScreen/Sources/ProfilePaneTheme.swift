import Foundation
import UIKit
import TelegramPresentationData

/// The tabs' colours (the user's decisions of 2026-11-12). On a coloured profile whose tabs are below the bar, the tabs
/// have no background of their own: the screen-fixed gradient shows through them, and their text takes the info cards'
/// colours. `.standard`: the theme's own (a standard profile, the tabs pinned under the bar, and always for the chat
/// panes, `profilePaneUsesProfileColor`).
enum ProfilePaneLook: Equatable {
    case standard
    case colored(ProfilePaneColors)
}

struct ProfilePaneColors: Equatable {
    var value: UIColor
    var label: UIColor
    var accent: UIColor
    var destructive: UIColor
    var separator: UIColor
    var highlight: UIColor
    /// A list's island (Files, Voice, Music, Groups in Common; a plain gift's tile): the info cards' colour where the
    /// tabs lie, on the gradient's edge colour (the user's decision of 2026-11-12).
    var card: UIColor
}

func profilePanePresentationData(_ base: PresentationData, look: ProfilePaneLook) -> PresentationData {
    guard case let .colored(colors) = look else {
        return base
    }
    return base.withUpdated(theme: profilePaneTheme(base: base.theme, colors: colors))
}

/// The theme the tabs draw with on a coloured profile: the page's backgrounds clear (lists, the grid's gaps, the month
/// headers), islands in the info cards' colour, the cards' text and separator colours, a light placeholder for tiles
/// still loading.
func profilePaneTheme(base: PresentationTheme, colors: ProfilePaneColors) -> PresentationTheme {
    let list = base.list.withUpdated(
        blocksBackgroundColor: .clear,
        plainBackgroundColor: .clear,
        itemPrimaryTextColor: colors.value,
        itemSecondaryTextColor: colors.label,
        itemAccentColor: colors.accent,
        itemDestructiveColor: colors.destructive,
        itemPlaceholderTextColor: colors.label,
        itemBlocksBackgroundColor: colors.card,
        itemHighlightedBackgroundColor: colors.highlight,
        itemBlocksSeparatorColor: colors.separator,
        itemPlainSeparatorColor: colors.separator,
        disclosureArrowColor: colors.label,
        sectionHeaderTextColor: colors.label,
        freeTextColor: colors.label,
        itemCheckColors: base.list.itemCheckColors.withUpdated(fillColor: colors.accent, foregroundColor: colors.card),
        controlSecondaryColor: colors.label,
        mediaPlaceholderColor: colors.highlight
    )
    let chatList = base.chatList.withUpdated(
        backgroundColor: .clear,
        itemSeparatorColor: colors.separator,
        itemBackgroundColor: .clear,
        itemHighlightedBackgroundColor: colors.highlight,
        titleColor: colors.value,
        dateTextColor: colors.label,
        authorNameColor: colors.value,
        messageTextColor: colors.label,
        checkmarkColor: colors.label,
        muteIconColor: colors.label,
        sectionHeaderFillColor: colors.highlight,
        sectionHeaderTextColor: colors.label
    )
    // The tabs' strip (`HorizontalTabsComponent`) draws its titles in the input panel's control colour: white on the
    // profile's colour, as the header's titles and buttons (the user's decision of 2026-11-12).
    let chat = base.chat.withUpdated(inputPanel: base.chat.inputPanel.withUpdated(panelControlColor: .white))
    return PresentationTheme(name: base.name, index: base.index, referenceTheme: base.referenceTheme, overallDarkAppearance: base.overallDarkAppearance, intro: base.intro, passcode: base.passcode, rootController: base.rootController, list: list, chatList: chatList, chat: chat, actionSheet: base.actionSheet, contextMenu: base.contextMenu, inAppNotification: base.inAppNotification, chart: base.chart, preview: base.preview)
}
