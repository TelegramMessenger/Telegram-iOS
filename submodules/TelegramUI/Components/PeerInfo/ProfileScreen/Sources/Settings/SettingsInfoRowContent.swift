import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramPresentationData
import ItemListUI

/// Settings' suggestion notice (today's `PeerInfoScreenInfoItem`): an `InfoListItem` (its title, its markdown text with
/// links, the warning style) hosted in a card row as the member rows host theirs. Its links take their own taps.
final class SettingsInfoRowContent: ProfileInfoRowCustomContent {
    struct State {
        var presentationData: PresentationData
        var title: String
        var text: InfoListItemText
        var isWarning: Bool
        var linkAction: ((InfoListItemLinkAction) -> Void)?
        /// Over a coloured look: the card's colours, the item's own background clear (as every v2 card row).
        var coloredText: (value: UIColor, label: UIColor, accent: UIColor)? = nil
    }

    var state: State?
    private var itemNode: ListViewItemNode?
    /// The coloured theme, kept while its base and colours are the same (items compare themes by identity).
    private var coloredTheme: (base: PresentationTheme, value: UIColor, label: UIColor, accent: UIColor, theme: PresentationTheme)?

    override var takesTouches: Bool {
        return true
    }

    override var accessibilityValue: String? {
        guard let state = self.state else {
            return nil
        }
        switch state.text {
        case let .plain(text), let .markdown(text):
            return text
        }
    }

    override func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        guard let state = self.state else {
            return 0.0
        }
        let linkAction = state.linkAction
        var presentationData = state.presentationData
        if let colored = state.coloredText {
            let theme = presentationData.theme
            if let cached = self.coloredTheme, cached.base === theme, cached.value == colored.value, cached.label == colored.label, cached.accent == colored.accent {
                presentationData = presentationData.withUpdated(theme: cached.theme)
            } else {
                let list = theme.list.withUpdated(itemPrimaryTextColor: colored.value, itemSecondaryTextColor: colored.label, itemAccentColor: colored.accent, itemBlocksBackgroundColor: .clear)
                let coloredTheme = PresentationTheme(name: theme.name, index: theme.index, referenceTheme: theme.referenceTheme, overallDarkAppearance: theme.overallDarkAppearance, intro: theme.intro, passcode: theme.passcode, rootController: theme.rootController, list: list, chatList: theme.chatList, chat: theme.chat, actionSheet: theme.actionSheet, contextMenu: theme.contextMenu, inAppNotification: theme.inAppNotification, chart: theme.chart, preview: theme.preview)
                self.coloredTheme = (theme, colored.value, colored.label, colored.accent, coloredTheme)
                presentationData = presentationData.withUpdated(theme: coloredTheme)
            }
        }
        let item = InfoListItem(presentationData: ItemListPresentationData(presentationData), systemStyle: .glass, title: state.title, text: state.text, style: .blocks, hasDecorations: false, isWarning: state.isWarning, linkAction: { link in
            linkAction?(link)
        }, closeAction: nil)
        let params = ListViewItemLayoutParams(width: width, leftInset: 0.0, rightInset: 0.0, availableHeight: 1000.0)
        if let current = self.itemNode {
            item.updateNode(async: { $0() }, node: {
                return current
            }, params: params, neighbors: .none, animation: .None, completion: { layout, apply in
                current.contentSize = layout.contentSize
                current.insets = layout.insets
                current.frame = CGRect(origin: CGPoint(), size: CGSize(width: width, height: layout.size.height))
                apply(ListViewItemApply())
            })
        } else {
            var created: ListViewItemNode?
            item.nodeConfiguredForParams(async: { $0() }, params: params, synchronousLoads: true, neighbors: .none, completion: { node, apply in
                created = node
                apply().1(ListViewItemApply())
            })
            if let created {
                self.view.addSubview(created.view)
                self.itemNode = created
            }
        }
        guard let itemNode = self.itemNode else {
            return 0.0
        }
        let height = itemNode.contentSize.height
        itemNode.frame = CGRect(x: 0.0, y: 0.0, width: width, height: height)
        return height
    }
}
