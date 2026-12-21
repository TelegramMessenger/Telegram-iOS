import Foundation
import UIKit
import CarPlay
import SwiftSignalKit
import Display
import TelegramCore
import AccountContext
import TelegramPresentationData
import LocalizedPeerData
import TelegramStringFormatting

/// A chat-list tab of the CarPlay scene: the active account's private chats and groups (Chats),
/// or its top peers (Frequent).
///
/// - Rows carry no message text. Picking one hands the chat's peer id to Siri as
///   `conversationIdentifier`, the same identifier the intents extension publishes on every
///   `INMessage`, so Siri reads that chat's messages and sends the reply to it.
/// - Channels are left out (a reply there is not something Siri can offer), and so are forums,
///   secret chats and Saved Messages, which Siri cannot reply to either.
/// - Chats starts with two Siri rows: New Message and Unread Messages (the intents extension reads
///   every unread message for it). New Message is a conversation row whose identifier names no
///   chat: Siri starts a reply to it with no recipient, the extension answers `needsValue`, and Siri
///   asks who the message is for. Measured on a car (2026-12-11), the other ways fail: a person row
///   (a name and an address) hands Siri a recipient, so `needsValue` becomes "couldn't find <name>",
///   and an empty address fails in Siri itself; a `CPMessageComposeBarButton` is not shown, since
///   a tab's list has no navigation bar on the car's screen.
/// - While Telegram is locked with a passcode, or no account is logged in, the list is empty and
///   says why: chat names never reach the car's screen in a locked app.
final class CarPlayChatListController {
    enum Mode {
        case chats
        case frequent
    }

    /// The Unread Messages row's `conversationIdentifier`. The intents extension's
    /// `carPlayUnreadConversationIdentifier` (`MessageSearchScope.swift`) must match it.
    private static let unreadConversationIdentifier = "unread"
    /// The New Message row's `conversationIdentifier`. The intents extension's
    /// `carPlayNewMessageConversationIdentifier` (`SiriSendMessageTarget.swift`) must match it.
    private static let newMessageConversationIdentifier = "new-message"
    private static let frequentCount = 10

    private struct Row: Equatable {
        let peer: EnginePeer
        let title: String
        let isUnread: Bool
        /// Lights the Unread Messages row: unread messages in a chat that is not muted. Siri reads
        /// muted chats' unread messages too (`unreadMessages` in `IntentMessages.swift`), but they
        /// alone do not call for the row's attention; a chat only marked as unread has nothing to read.
        let hasUnmutedUnread: Bool
        let isPinned: Bool
        let timestamp: Int32?
    }

    private enum Content: Equatable {
        case loading
        case locked
        case loggedOut
        case chats([Row])
    }

    let template: CPListTemplate
    private let mode: Mode

    /// CarPlay scales a trailing image to fill its slot, so the app's chat-list pin is drawn small
    /// and right-aligned on a transparent canvas the slot's size, in the disclosure chevron's color
    /// (`secondaryLabel`, alpha included: measured on a car's screen).
    private lazy var pinImage: UIImage? = {
        guard let icon = UIImage(bundleImageName: "Chat List/PeerPinnedIcon") else {
            return nil
        }
        let canvasSize = CPMaximumMessageItemImageSize
        let iconSide = floor(canvasSize.height * 0.5)
        return CarPlayImage.dynamic { traits in
            let color = UIColor.secondaryLabel.resolvedColor(with: traits)
            return CarPlayImage.render(size: canvasSize) { context in
                let rect = CGRect(x: canvasSize.width - iconSide, y: floor((canvasSize.height - iconSide) / 2.0), width: iconSide, height: iconSide)
                icon.draw(in: rect)
                // Keeps the icon's shape and multiplies in the color's alpha, which a plain tint drops.
                context.cgContext.setBlendMode(.sourceIn)
                context.cgContext.setFillColor(color.cgColor)
                context.cgContext.fill(rect)
            }
        }
    }()

    private static func actionImage(systemName: String) -> UIImage? {
        let canvasSize = CPMaximumMessageItemImageSize
        guard let symbol = UIImage(systemName: systemName, withConfiguration: UIImage.SymbolConfiguration(pointSize: floor(canvasSize.height * 0.4), weight: .medium)) else {
            return nil
        }
        return CarPlayImage.dynamic { traits in
            let background = UIColor.systemGray.resolvedColor(with: traits)
            return CarPlayImage.render(size: canvasSize) { context in
                context.cgContext.setFillColor(background.cgColor)
                context.cgContext.fillEllipse(in: CGRect(origin: CGPoint(), size: canvasSize))
                let tinted = symbol.withTintColor(.white, renderingMode: .alwaysOriginal)
                let symbolSize = tinted.size
                tinted.draw(in: CGRect(x: floor((canvasSize.width - symbolSize.width) / 2.0), y: floor((canvasSize.height - symbolSize.height) / 2.0), width: symbolSize.width, height: symbolSize.height))
            }
        }
    }

    private var updateDisposable: Disposable?
    private var currentContent: Content = .loading
    private var currentContext: AccountContext?

    private var items: [EnginePeer.Id: CPMessageListItem] = [:]
    private var itemOrder: [EnginePeer.Id] = []
    private var rowTimestamps: [EnginePeer.Id: Int32?] = [:]
    private let avatars = CarPlayAvatarLoader(size: CPMaximumMessageItemImageSize)

    private var newMessageItem: CPMessageListItem?
    private var unreadItem: CPMessageListItem?
    /// The strings the two Siri rows were made with.
    private var actionItemsStrings: PresentationStrings?

    init(mode: Mode, state: Signal<CarPlayAccountState, NoError>, strings: PresentationStrings) {
        self.mode = mode
        self.template = CPListTemplate(title: nil, sections: [])
        switch mode {
        case .chats:
            self.template.tabImage = UIImage(systemName: "message.fill")
        case .frequent:
            self.template.tabImage = UIImage(systemName: "star.fill")
        }
        // Set before the account loads, or the tab shows its icon until then.
        self.template.tabTitle = self.tabTitle(strings: strings)
        if #available(iOS 18.4, *) {
            self.template.showsSpinnerWhileEmpty = true
        }

        self.avatars.updated = { [weak self] peerId, image in
            guard let self, let item = self.items[peerId] else {
                return
            }
            let current = item.leadingConfiguration
            item.leadingConfiguration = CPMessageListItemLeadingConfiguration(leadingItem: current.leadingItem, leadingImage: image, unread: current.isUnread)
        }

        self.updateDisposable = (state
        |> mapToSignal { state -> Signal<(Content, AccountContext?, PresentationData), NoError> in
            switch state.account {
            case .locked:
                return .single((.locked, nil, state.presentationData))
            case .loggedOut:
                return .single((.loggedOut, nil, state.presentationData))
            case let .context(context):
                let rows: Signal<[Row], NoError>
                switch mode {
                case .chats:
                    rows = CarPlayChatListController.chatRows(context: context, strings: state.presentationData.strings)
                case .frequent:
                    rows = CarPlayChatListController.frequentRows(context: context, strings: state.presentationData.strings)
                }
                return rows
                |> map { rows in
                    return (.chats(rows), context, state.presentationData)
                }
            }
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] content, context, presentationData in
            self?.apply(content: content, context: context, presentationData: presentationData)
        })
    }

    deinit {
        self.updateDisposable?.dispose()
    }

    private func tabTitle(strings: PresentationStrings) -> String {
        switch self.mode {
        case .chats:
            return strings.DialogList_Title
        case .frequent:
            return strings.CarPlay_Frequent
        }
    }

    private static func chatRows(context: AccountContext, strings: PresentationStrings) -> Signal<[Row], NoError> {
        let accountPeerId = context.account.peerId
        // The two Siri rows take their places in the list's limit.
        let maximumCount = Int(CPListTemplate.maximumItemCount) - 2
        // More than fit, since channels and forums are dropped after the fetch.
        return context.engine.messages.chatList(group: .root, count: maximumCount * 2 + 20)
        |> map { chatList -> [Row] in
            var rows: [Row] = []
            // The view lists chats in ascending order, pinned ones last.
            for item in chatList.items.reversed() {
                guard case .chatList = item.id, let peer = item.renderedPeer.peer, peer.id != accountPeerId, CarPlayChatListController.isListed(peer) else {
                    continue
                }
                var timestamp: Int32?
                var isPinned = false
                if case let .chatList(index) = item.index {
                    if index.messageIndex.timestamp != 0 {
                        timestamp = index.messageIndex.timestamp
                    }
                    isPinned = index.pinningIndex != nil
                }
                rows.append(Row(
                    peer: peer,
                    title: peer.displayTitle(strings: strings, displayOrder: .firstLast),
                    isUnread: item.readCounters?.isUnread ?? false,
                    hasUnmutedUnread: !item.isMuted && (item.readCounters?.count ?? 0) != 0,
                    isPinned: isPinned,
                    timestamp: timestamp
                ))
                if rows.count >= maximumCount {
                    break
                }
            }
            return rows
        }
        |> distinctUntilChanged
    }

    private static func frequentRows(context: AccountContext, strings: PresentationStrings) -> Signal<[Row], NoError> {
        let accountPeerId = context.account.peerId
        return context.engine.peers.recentPeers()
        |> map { recentPeers -> [Row] in
            guard case let .peers(peers) = recentPeers else {
                return []
            }
            var rows: [Row] = []
            for peer in peers.map({ EnginePeer($0) }) {
                guard peer.id != accountPeerId, CarPlayChatListController.isListed(peer) else {
                    continue
                }
                rows.append(Row(
                    peer: peer,
                    title: peer.displayTitle(strings: strings, displayOrder: .firstLast),
                    isUnread: false,
                    hasUnmutedUnread: false,
                    isPinned: false,
                    timestamp: nil
                ))
                if rows.count >= CarPlayChatListController.frequentCount {
                    break
                }
            }
            return rows
        }
        |> distinctUntilChanged
    }

    /// Private chats and groups Siri can reply to.
    private static func isListed(_ peer: EnginePeer) -> Bool {
        switch peer {
        case let .user(user):
            if let botInfo = user.botInfo, botInfo.flags.contains(.hasForum) {
                return false
            }
            return !user.isDeleted
        case .legacyGroup:
            return true
        case let .channel(channel):
            guard case .group = channel.info else {
                return false
            }
            return !channel.flags.contains(.isForum) && !channel.flags.contains(.isMonoforum)
        case .secretChat, .community:
            return false
        }
    }

    private func apply(content: Content, context: AccountContext?, presentationData: PresentationData) {
        if self.currentContext !== context {
            // Another account's rows: none of the current items or avatars carry over.
            self.resetItems()
            self.currentContext = context
            self.currentContent = .loading
        }

        let strings = presentationData.strings
        let tabTitle = self.tabTitle(strings: strings)
        if self.template.tabTitle != tabTitle {
            self.template.tabTitle = tabTitle
        }
        if #available(iOS 18.4, *) {
            self.template.showsSpinnerWhileEmpty = content == .loading
        }
        switch content {
        case .loading:
            self.template.emptyViewTitleVariants = []
            self.template.emptyViewSubtitleVariants = []
        case .locked:
            self.template.emptyViewTitleVariants = [strings.CarPlay_Locked_Title]
            self.template.emptyViewSubtitleVariants = [strings.CarPlay_Locked_Text]
        case .loggedOut:
            self.template.emptyViewTitleVariants = [strings.CarPlay_LoggedOut_Title]
            self.template.emptyViewSubtitleVariants = [strings.CarPlay_LoggedOut_Text]
        case .chats:
            self.template.emptyViewTitleVariants = [strings.CarPlay_Empty_Title]
            self.template.emptyViewSubtitleVariants = []
        }

        let now = Int32(Date().timeIntervalSince1970)
        if content == self.currentContent {
            // The time column is relative ("Yesterday"), so it is recomputed on every update.
            self.updateTrailingTexts(presentationData: presentationData, now: now)
            return
        }
        self.currentContent = content

        guard case let .chats(rows) = content, let context else {
            self.resetItems()
            self.template.updateSections([])
            return
        }

        var order: [EnginePeer.Id] = []
        var items: [EnginePeer.Id: CPMessageListItem] = [:]
        for row in rows {
            let peerId = row.peer.id
            order.append(peerId)

            let item: CPMessageListItem
            // The leading pin glyph would take the avatar's place, so a pinned chat's pin is a
            // small trailing image beside the time instead.
            let leadingConfiguration = CPMessageListItemLeadingConfiguration(leadingItem: .none, leadingImage: self.avatars.image(for: peerId), unread: row.isUnread)
            let trailingConfiguration = CPMessageListItemTrailingConfiguration(trailingItem: .none, trailingImage: row.isPinned ? self.pinImage : nil)
            let trailingText = row.timestamp.map { stringForRelativeTimestamp(strings: strings, relativeTimestamp: $0, relativeTo: now, dateTimeFormat: presentationData.dateTimeFormat) }
            if let current = self.items[peerId] {
                item = current
                // An item reloads on every assignment, so only what changed is assigned.
                if item.text != row.title {
                    item.text = row.title
                }
                if item.leadingConfiguration.leadingItem != leadingConfiguration.leadingItem || item.leadingConfiguration.isUnread != leadingConfiguration.isUnread || item.leadingConfiguration.leadingImage !== leadingConfiguration.leadingImage {
                    item.leadingConfiguration = leadingConfiguration
                }
                if item.trailingConfiguration?.trailingImage !== trailingConfiguration.trailingImage {
                    item.trailingConfiguration = trailingConfiguration
                }
                if item.trailingText != trailingText {
                    item.trailingText = trailingText
                }
            } else {
                item = CPMessageListItem(conversationIdentifier: "\(peerId.toInt64())", text: row.title, leadingConfiguration: leadingConfiguration, trailingConfiguration: trailingConfiguration, detailText: nil, trailingText: trailingText)
            }
            items[peerId] = item
        }

        var actionsChanged = false
        if case .chats = self.mode {
            actionsChanged = self.updateActionItems(strings: strings, hasUnread: rows.contains(where: { $0.hasUnmutedUnread }))
        }

        let orderChanged = order != self.itemOrder || order.contains(where: { items[$0] !== self.items[$0] })
        self.items = items
        self.itemOrder = order
        self.rowTimestamps = Dictionary(rows.map { ($0.peer.id, $0.timestamp) }, uniquingKeysWith: { first, _ in first })
        self.avatars.retain(only: Set(order))
        if orderChanged || actionsChanged {
            var sections: [CPListSection] = []
            if let newMessageItem = self.newMessageItem, let unreadItem = self.unreadItem {
                sections.append(CPListSection(items: [newMessageItem, unreadItem]))
            }
            sections.append(CPListSection(items: order.compactMap { items[$0] }))
            self.template.updateSections(sections)
        }

        // After the items are stored: a letters avatar (a peer without a photo) arrives
        // synchronously, and must find its item to land on it.
        for row in rows {
            self.avatars.load(context: context, peer: row.peer)
        }
    }

    /// Creates the two Siri rows, or updates Unread Messages: grayed out, with no unread dot, while
    /// no listed chat that is not muted has unread messages (`Row.hasUnmutedUnread`). Returns whether the rows
    /// were (re)created.
    private func updateActionItems(strings: PresentationStrings, hasUnread: Bool) -> Bool {
        var created = false
        if self.actionItemsStrings !== strings {
            self.actionItemsStrings = strings
            self.newMessageItem = nil
            self.unreadItem = nil
        }
        if self.newMessageItem == nil {
            // A conversation that is no chat: Siri starts a reply with no recipient and asks who it is for.
            self.newMessageItem = CPMessageListItem(conversationIdentifier: CarPlayChatListController.newMessageConversationIdentifier, text: strings.Compose_NewMessage, leadingConfiguration: CPMessageListItemLeadingConfiguration(leadingItem: .none, leadingImage: CarPlayChatListController.actionImage(systemName: "square.and.pencil"), unread: false), trailingConfiguration: nil, detailText: nil, trailingText: nil)
            created = true
        }
        let unreadLeading = CPMessageListItemLeadingConfiguration(leadingItem: .none, leadingImage: CarPlayChatListController.actionImage(systemName: "message.badge"), unread: hasUnread)
        if let unreadItem = self.unreadItem {
            if unreadItem.leadingConfiguration.isUnread != hasUnread {
                unreadItem.leadingConfiguration = unreadLeading
            }
            if unreadItem.isEnabled != hasUnread {
                unreadItem.isEnabled = hasUnread
            }
        } else {
            let unreadItem = CPMessageListItem(conversationIdentifier: CarPlayChatListController.unreadConversationIdentifier, text: strings.Conversation_UnreadMessages, leadingConfiguration: unreadLeading, trailingConfiguration: nil, detailText: nil, trailingText: nil)
            unreadItem.isEnabled = hasUnread
            self.unreadItem = unreadItem
            created = true
        }
        return created
    }

    private func updateTrailingTexts(presentationData: PresentationData, now: Int32) {
        for (peerId, item) in self.items {
            guard let timestamp = self.rowTimestamps[peerId] ?? nil else {
                continue
            }
            let text = stringForRelativeTimestamp(strings: presentationData.strings, relativeTimestamp: timestamp, relativeTo: now, dateTimeFormat: presentationData.dateTimeFormat)
            if item.trailingText != text {
                item.trailingText = text
            }
        }
    }

    private func resetItems() {
        self.avatars.reset()
        self.items = [:]
        self.itemOrder = []
        self.rowTimestamps = [:]
    }
}
