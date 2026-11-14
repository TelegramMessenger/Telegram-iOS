import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import ItemListUI
import ItemListPeerItem
import PeerInfoData

/// A member of a group's short list (slice 5a, M §3): today's row (`PeerInfoScreenMemberItem`), an `ItemListPeerItem`
/// with the member's avatar, presence and story ring, labelled with their rank, else Owner or Admin on today's pills,
/// else "Add rank" on the viewer's own row where ranks are editable. Hosted in a card row as the personal channel's
/// chat-list row is; the row takes the taps and the long press (the member menu, slice 5b), the avatar's story ring opens
/// the member's stories. No swipe options (the menu has the same actions; today's short list and Members tab disagree,
/// M §11 item 31).
final class ProfileMemberRowContent: ProfileInfoRowCustomContent {
    struct State {
        var context: AccountContext
        var presentationData: PresentationData
        /// The group, whose permissions decide "Add rank".
        var enclosingPeer: EnginePeer
        var member: PeerInfoMember
        var colors: ProfileInfoCardView.Colors
        var isColored: Bool
        /// The member's stories, from the avatar (today's `openStories`).
        var openStories: ((UIView) -> Void)?
    }

    var state: State?
    private var itemNode: ListViewItemNode?
    /// The coloured page's theme for the row, kept while its base and colours are the same: `ItemListPeerItem` compares
    /// themes by identity, and a new one would redraw its assets on every layout.
    private var coloredTheme: (base: PresentationTheme, value: UIColor, label: UIColor, accent: UIColor, theme: PresentationTheme)?

    /// Today's label: the rank, else Owner / Admin, else "Add rank" (accent) on the viewer's own row where allowed.
    static func label(member: PeerInfoMember, enclosingPeer: EnginePeer, accountPeerId: EnginePeer.Id, strings: PresentationStrings, accentColor: UIColor, secondaryColor: UIColor) -> ItemListPeerItemLabel {
        var labelColor = secondaryColor
        var labelBackground = false
        let label: String?
        if let rank = member.rank {
            label = rank
        } else {
            switch member.role {
            case .creator:
                label = strings.GroupInfo_LabelOwner
            case .admin:
                label = strings.GroupInfo_LabelAdmin
            case .member:
                var canEditRank = false
                if member.id == accountPeerId {
                    if case let .channel(channel) = enclosingPeer, channel.hasPermission(.editRank) {
                        canEditRank = true
                    } else if case let .legacyGroup(group) = enclosingPeer, !group.hasBannedPermission(.banEditRank) {
                        canEditRank = true
                    }
                }
                if canEditRank {
                    label = strings.GroupInfo_AddRank
                    labelColor = accentColor
                } else {
                    label = nil
                }
            }
        }
        switch member.role {
        case .creator:
            labelBackground = true
            labelColor = UIColor(rgb: 0x956ac8)
        case .admin:
            labelBackground = true
            labelColor = UIColor(rgb: 0x49a355)
        default:
            break
        }
        if let label {
            return .text(label, .standard, labelColor, labelBackground)
        }
        return .none
    }

    /// The avatar's story button (the item adds it while the member has stories) takes a tap on it: the item's own
    /// recognizers are off, so the button is fired here and opens the stories from the avatar.
    override func control(at point: CGPoint) -> (() -> Void)? {
        guard self.state?.member.storyStats != nil, let itemView = self.itemNode?.view else {
            return nil
        }
        func find(_ view: UIView) -> UIControl? {
            for subview in view.subviews {
                if let control = subview as? UIControl, !control.isHidden, control.convert(control.bounds, to: self.view).contains(point) {
                    return control
                }
                if let control = find(subview) {
                    return control
                }
            }
            return nil
        }
        guard let control = find(itemView) else {
            return nil
        }
        return { [weak control] in
            control?.sendActions(for: .touchUpInside)
        }
    }

    /// The row's VoiceOver text: the member's name, then the label.
    var accessibilityText: String {
        guard let state = self.state else {
            return ""
        }
        let name = state.member.peer.displayTitle(strings: state.presentationData.strings, displayOrder: state.presentationData.nameDisplayOrder)
        if case let .text(text, _, _, _) = ProfileMemberRowContent.label(member: state.member, enclosingPeer: state.enclosingPeer, accountPeerId: state.context.account.peerId, strings: state.presentationData.strings, accentColor: .clear, secondaryColor: .clear) {
            return "\(name), \(text)"
        }
        return name
    }

    override func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        guard let state = self.state else {
            return 0.0
        }
        var presentationData = state.presentationData
        if state.isColored {
            // Over a coloured page the row's text takes the card's colours, as the other rows' does.
            let theme = presentationData.theme
            if let cached = self.coloredTheme, cached.base === theme, cached.value == state.colors.value, cached.label == state.colors.label, cached.accent == state.colors.accentAction {
                presentationData = presentationData.withUpdated(theme: cached.theme)
            } else {
                let list = theme.list.withUpdated(itemPrimaryTextColor: state.colors.value, itemSecondaryTextColor: state.colors.label, itemAccentColor: state.colors.accentAction)
                let colored = PresentationTheme(name: theme.name, index: theme.index, referenceTheme: theme.referenceTheme, overallDarkAppearance: theme.overallDarkAppearance, intro: theme.intro, passcode: theme.passcode, rootController: theme.rootController, list: list, chatList: theme.chatList, chat: theme.chat, actionSheet: theme.actionSheet, contextMenu: theme.contextMenu, inAppNotification: theme.inAppNotification, chart: theme.chart, preview: theme.preview)
                self.coloredTheme = (theme, state.colors.value, state.colors.label, state.colors.accentAction, colored)
                presentationData = presentationData.withUpdated(theme: colored)
            }
        }
        let label = ProfileMemberRowContent.label(member: state.member, enclosingPeer: state.enclosingPeer, accountPeerId: state.context.account.peerId, strings: presentationData.strings, accentColor: presentationData.theme.list.itemAccentColor, secondaryColor: presentationData.theme.list.itemSecondaryTextColor)
        var height: ItemListPeerItemHeight = .peerList
        var text: ItemListPeerItemText = .presence
        var synchronousLoads = false
        if case .account = state.member {
            height = .generic
            text = .none
            synchronousLoads = true
        }
        let item = ItemListPeerItem(presentationData: ItemListPresentationData(presentationData), systemStyle: .glass, dateTimeFormat: presentationData.dateTimeFormat, nameDisplayOrder: presentationData.nameDisplayOrder, context: state.context, peer: state.member.peer, height: height, presence: state.member.presence.flatMap(EnginePeer.Presence.init), text: text, label: label, editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: nil), revealOptions: nil, switchValue: nil, enabled: true, selectable: false, sectionId: 0, action: nil, setPeerIdWithRevealedOptions: { _, _ in
        }, removePeer: { _ in
        }, contextAction: nil, hasTopStripe: false, hasTopGroupInset: false, noInsets: true, noCorners: true, displayDecorations: false, storyStats: state.member.storyStats, openStories: state.openStories)
        // The text's colours (and the marks' accent) animate as layer properties on the look switch. The avatar keeps the
        // base theme in both looks (the coloured one differs only in the list's text colours, which it does not read), so
        // the switch does not reload its image.
        item.tintsText = true
        item.avatarTheme = state.presentationData.theme
        let params = ListViewItemLayoutParams(width: width, leftInset: 0.0, rightInset: 0.0, availableHeight: 1000.0)
        if let current = self.itemNode {
            (current as? ItemListPeerItemNode)?.pendingTintTransition = transition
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
            item.nodeConfiguredForParams(async: { $0() }, params: params, synchronousLoads: synchronousLoads, neighbors: .none, completion: { node, apply in
                created = node
                apply().1(ListViewItemApply())
            })
            if let created {
                // The row takes the taps (slice 5b); the item's own recognizers stay off.
                created.isUserInteractionEnabled = false
                self.view.addSubview(created.view)
                self.itemNode = created
            }
        }
        guard let itemNode = self.itemNode else {
            return 0.0
        }
        itemNode.visibility = .visible(1.0, .infinite)
        let height_ = itemNode.contentSize.height
        itemNode.frame = CGRect(x: 0.0, y: 0.0, width: width, height: height_)
        return height_
    }
}
