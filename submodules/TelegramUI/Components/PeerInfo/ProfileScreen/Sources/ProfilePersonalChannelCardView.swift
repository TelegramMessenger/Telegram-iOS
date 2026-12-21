import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import ChatListUI
import StoryContainerScreen
import PeerInfoData
import ProfileModel

/// The user's personal channel (today's `PeerInfoScreenPersonalChannelItem`): a section title with the subscriber count,
/// then a card hosting the channel's chat-list row (`ChatListItem`), laid out as today's (inset 4, the row's height + 8).
/// A tap opens the channel; a tap on the avatar opens its stories or its community instead, as today's.
final class ProfilePersonalChannelCardView: UIView, UIGestureRecognizerDelegate {
    struct Content {
        var context: AccountContext
        var data: PeerInfoPersonalChannelData
        var title: String
        var subscribers: String?
        var presentationData: PresentationData
        /// The theme the row draws with (`profileCardTheme`).
        var rowTheme: PresentationTheme
        var colors: ProfileInfoCardView.Colors
        /// The section title's colour (the title and the subscriber count), nil: the cards' label colour. White while the
        /// card is the first under a coloured header, over its colours (the user, 2026-11-26).
        var titleColor: UIColor? = nil
    }

    private static let titleFontSize: CGFloat = 13.0
    private static let titleVerticalInset: CGFloat = 7.0

    private let titleLabel = ProfileTintText()
    private let subscribersLabel = ProfileTintText()
    private let cardView = UIView()
    /// The card's colour down its height, animating on the look switch (`ProfileCardFill`).
    private let fill = ProfileCardFill()
    private let highlightView = UIView()
    private var itemNode: ListViewItemNode?
    private var content: Content?
    private var titleHeight: CGFloat = 0.0
    /// The card's top in the view, under its section title (the last `measure`'s).
    var cardMinY: CGFloat {
        return self.titleHeight
    }
    private var interaction: ChatListNodeInteraction?

    /// The card (not the avatar) was tapped.
    var onTap: (() -> Void)?
    /// The controller stories and the community open from.
    var parentController: (() -> ViewController?)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.titleLabel.isAccessibilityElement = false
        self.subscribersLabel.isAccessibilityElement = false
        self.addSubview(self.titleLabel)
        self.addSubview(self.subscribersLabel)
        self.fill.layer.cornerCurve = .continuous
        self.fill.layer.cornerRadius = ProfileInfoCardView.cornerRadius
        self.fill.layer.masksToBounds = true
        self.cardView.layer.addSublayer(self.fill.layer)
        self.highlightView.alpha = 0.0
        self.highlightView.isUserInteractionEnabled = false
        self.highlightView.layer.cornerCurve = .continuous
        self.highlightView.layer.cornerRadius = ProfileInfoCardView.cornerRadius
        self.cardView.addSubview(self.highlightView)
        self.cardView.clipsToBounds = true
        self.cardView.layer.cornerCurve = .continuous
        self.cardView.layer.cornerRadius = ProfileInfoCardView.cornerRadius
        self.addSubview(self.cardView)

        // A plain tap beside the hosted row's own gestures; the avatar keeps its own tap (stories, the community), as
        // today's card fails its tap there.
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = self
        self.cardView.addGestureRecognizer(recognizer)

        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else {
            return
        }
        // A brief highlight, then the channel opens.
        self.setHighlighted(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: { [weak self] in
            self?.setHighlighted(false)
        })
        self.onTap?()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        return !self.hasAvatarAction(at: touch.location(in: self.cardView))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }

    private func setHighlighted(_ isHighlighted: Bool) {
        if isHighlighted {
            self.highlightView.layer.removeAllAnimations()
            self.highlightView.alpha = 1.0
        } else if self.highlightView.alpha != 0.0 {
            self.highlightView.alpha = 0.0
            self.highlightView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25)
        }
    }

    private func hasAvatarAction(at point: CGPoint) -> Bool {
        guard let content = self.content, let itemNode = self.itemNode as? ChatListItemNode else {
            return false
        }
        let avatarFrame = itemNode.avatarNode.view.convert(itemNode.avatarNode.view.bounds, to: self.cardView)
        return avatarFrame.contains(point) && (content.data.peer.peer?.containerPeerId != nil || content.data.storyStats != nil)
    }

    /// Lays the title and the row out for `width` and returns the height (title, then the card). The title's colours and
    /// the highlight's animate through `transition` (the look switch).
    func measure(content: Content, width: CGFloat, transition: ComponentTransition) -> CGFloat {
        self.content = content
        let colors = content.colors
        let titleColor = content.titleColor ?? colors.label
        let font = Font.regular(ProfilePersonalChannelCardView.titleFontSize)
        let titleText = NSAttributedString(string: content.title, attributes: [.font: font, .foregroundColor: titleColor])
        let subscribersText = NSAttributedString(string: content.subscribers ?? "", attributes: [.font: font, .foregroundColor: titleColor])
        let inset = ProfileInfoCardView.horizontalInset
        let subscribersSize = ProfileTintText.labelSize(subscribersText, width: width / 2.0)
        let titleWidth = max(1.0, width - inset * 2.0 - subscribersSize.width - 8.0)
        let titleSize = ProfileTintText.labelSize(titleText, width: titleWidth)
        self.titleLabel.update(text: titleText, color: titleColor, transition: transition, maxWidth: titleWidth)
        self.subscribersLabel.update(text: subscribersText, color: titleColor, transition: transition, maxWidth: width / 2.0)
        let textHeight = ceil(max(titleSize.height, subscribersSize.height))
        // No title (a channel's direct messages card, slice 6d): the card alone.
        let hasTitle = !content.title.isEmpty || content.subscribers != nil
        self.titleLabel.isHidden = !hasTitle
        self.subscribersLabel.isHidden = !hasTitle
        self.titleHeight = hasTitle ? textHeight + ProfilePersonalChannelCardView.titleVerticalInset * 2.0 : 0.0
        self.titleLabel.frame = CGRect(x: inset, y: ProfilePersonalChannelCardView.titleVerticalInset, width: ceil(titleSize.width), height: textHeight)
        self.subscribersLabel.frame = CGRect(x: width - inset - ceil(subscribersSize.width), y: ProfilePersonalChannelCardView.titleVerticalInset, width: ceil(subscribersSize.width), height: textHeight)
        (self.highlightView.backgroundColor == nil ? .immediate : transition).setBackgroundColor(view: self.highlightView, color: colors.highlight)

        let rowHeight = self.updateItem(content: content, width: width, transition: transition)
        let cardHeight = rowHeight + 8.0
        self.cardView.frame = CGRect(x: 0.0, y: self.titleHeight, width: width, height: cardHeight)
        self.highlightView.frame = CGRect(origin: CGPoint(), size: self.cardView.bounds.size)

        let message = content.data.topMessages.first?.text ?? ""
        self.accessibilityLabel = content.data.peer.peer?.compactDisplayTitle ?? content.title
        self.accessibilityValue = [content.subscribers, message.isEmpty ? nil : message].compactMap { $0 }.joined(separator: ", ")
        let communityId = content.data.peer.peer?.containerPeerId
        switch profileChannelAvatarAction(hasCommunity: communityId != nil, hasStories: content.data.storyStats != nil) {
        case .community:
            self.accessibilityCustomActions = [UIAccessibilityCustomAction(name: content.presentationData.strings.Community_View_Title, actionHandler: { [weak self] _ in
                if let communityId {
                    self?.openCommunity(communityId)
                }
                return true
            })]
        case .stories:
            self.accessibilityCustomActions = [UIAccessibilityCustomAction(name: content.presentationData.strings.Chat_StoryMentionAction, actionHandler: { [weak self] _ in
                self?.openStories()
                return true
            })]
        case nil:
            self.accessibilityCustomActions = nil
        }
        return self.titleHeight + cardHeight
    }

    /// `background(y)` is the card's colour at `y` in this view's coordinates; a change animates through `transition`.
    func update(size: CGSize, background: (CGFloat) -> UIColor, transition: ComponentTransition) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.fill.layer.frame = CGRect(origin: CGPoint(), size: self.cardView.bounds.size)
        CATransaction.commit()
        self.updateBackground(background, transition: transition)
    }

    /// Re-samples the card's colour only (slice 2a: the card moves over the screen-fixed gradient as the page scrolls); a
    /// scroll's re-sample (immediate) re-aims a running switch (`ProfileCardFill`).
    func updateBackground(_ background: (CGFloat) -> UIColor, transition: ComponentTransition = .immediate, writer: ProfileMotionWriter? = nil) {
        let cardSize = self.fill.layer.bounds.size
        let sampleCount = 4
        var colors: [UIColor] = []
        var locations: [NSNumber] = []
        for i in 0 ..< sampleCount {
            let fraction = CGFloat(i) / CGFloat(sampleCount - 1)
            colors.append(background(self.titleHeight + fraction * cardSize.height))
            locations.append(NSNumber(value: Double(fraction)))
        }
        self.fill.update(colors: colors, locations: locations, transition: transition, writer: writer)
    }

    /// VoiceOver's activation opens the channel, as a tap on the card does.
    override func accessibilityActivate() -> Bool {
        guard let onTap = self.onTap else {
            return false
        }
        onTap()
        return true
    }

    /// The avatar's own action at `point` (this view's coordinates), for a host whose row takes the taps (a channel's
    /// direct messages card, slice 6d): its community, else its stories; nil off the avatar or without either.
    func avatarAction(at point: CGPoint) -> (() -> Void)? {
        guard let content = self.content else {
            return nil
        }
        let cardPoint = self.convert(point, to: self.cardView)
        guard self.hasAvatarAction(at: cardPoint) else {
            return nil
        }
        let communityId = content.data.peer.peer?.containerPeerId
        switch profileChannelAvatarAction(hasCommunity: communityId != nil, hasStories: content.data.storyStats != nil) {
        case .community:
            return { [weak self] in
                if let communityId {
                    self?.openCommunity(communityId)
                }
            }
        case .stories:
            return { [weak self] in
                self?.openStories()
            }
        case nil:
            return nil
        }
    }

    /// The avatar's community: its sheet, as today's.
    private func openCommunity(_ communityId: EnginePeer.Id) {
        guard let content = self.content, let controller = self.parentController?() else {
            return
        }
        controller.push(content.context.sharedContext.makeCommunityViewScreen(context: content.context, communityId: communityId, mode: .sheet))
    }

    private func openStories() {
        guard let content = self.content, let itemNode = self.itemNode as? ChatListItemNode, let controller = self.parentController?() else {
            return
        }
        StoryContainerScreen.openPeerStories(context: content.context, peerId: content.data.peer.peerId, parentController: controller, avatarNode: itemNode.avatarNode)
    }

    private func makeInteraction(context: AccountContext) -> ChatListNodeInteraction {
        // Only the avatar's two actions are live, as today's.
        return ChatListNodeInteraction(
            context: context,
            animationCache: context.animationCache,
            animationRenderer: context.animationRenderer,
            activateSearch: {
            },
            peerSelected: { _, _, _, _, _ in
            },
            disabledPeerSelected: { _, _, _ in
            },
            togglePeerSelected: { _, _ in
            },
            togglePeersSelection: { _, _ in
            },
            additionalCategorySelected: { _ in
            },
            messageSelected: { _, _, _, _ in
            },
            groupSelected: { _ in
            },
            addContact: { _ in
            },
            setPeerIdWithRevealedOptions: { _, _ in
            },
            setItemPinned: { _, _ in
            },
            setPeerMuted: { _, _ in
            },
            setPeerThreadMuted: { _, _, _ in
            },
            deletePeer: { _, _ in
            },
            deletePeerThread: { _, _ in
            },
            setPeerThreadStopped: { _, _, _ in
            },
            setPeerThreadPinned: { _, _, _ in
            },
            setPeerThreadHidden: { _, _, _ in
            },
            updatePeerGrouping: { _, _ in
            },
            togglePeerMarkedUnread: { _, _ in
            },
            toggleArchivedFolderHiddenByDefault: {
            },
            toggleThreadsSelection: { _, _ in
            },
            hidePsa: { _ in
            },
            activateChatPreview: nil,
            present: { _ in
            },
            openForumThread: { _, _ in
            },
            openStorageManagement: {
            },
            openPasswordSetup: {
            },
            openPremiumIntro: {
            },
            openPremiumGift: { _, _ in
            },
            openPremiumManagement: {
            },
            openActiveSessions: {
            },
            openBirthdaySetup: {
            },
            performActiveSessionAction: { _, _ in
            },
            performBotConnectionReviewAction: { _, _ in
            },
            openChatFolderUpdates: {
            },
            hideChatFolderUpdates: {
            },
            openStories: { [weak self] _, _ in
                self?.openStories()
            },
            openCommunity: { [weak self] communityId in
                self?.openCommunity(communityId)
            },
            openStarsTopup: { _ in
            },
            editPeer: { _ in
            },
            openWebApp: { _ in
            },
            openPhotoSetup: {
            },
            openAdInfo: { _, _ in
            },
            openAccountFreezeInfo: {
            },
            openUrl: { _ in
            }
        )
    }

    /// Today's row: `ChatListItem` with the channel's last message (or none while loading), no separator, a clear
    /// background; returns its height.
    private func updateItem(content: Content, width: CGFloat, transition: ComponentTransition) -> CGFloat {
        let interaction = self.interaction ?? self.makeInteraction(context: content.context)
        self.interaction = interaction
        let presentationData = content.presentationData
        let chatListPresentationData = ChatListPresentationData(
            theme: content.rowTheme,
            fontSize: presentationData.listsFontSize,
            strings: presentationData.strings,
            dateTimeFormat: presentationData.dateTimeFormat,
            nameSortOrder: presentationData.nameSortOrder,
            nameDisplayOrder: presentationData.nameDisplayOrder,
            disableAnimations: false
        )
        let data = content.data
        let isLoading = data.isLoading
        let index: EngineChatList.Item.Index
        let messages: [EngineMessage]
        if !isLoading, let first = data.topMessages.first {
            index = .chatList(EngineChatListIndex(pinningIndex: nil, messageIndex: first.index))
            messages = data.topMessages
        } else {
            index = .chatList(EngineChatListIndex(pinningIndex: nil, messageIndex: EngineMessage.Index(id: EngineMessage.Id(peerId: data.peer.peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0)))
            messages = []
        }
        let item = ChatListItem(
            presentationData: chatListPresentationData,
            context: content.context,
            chatListLocation: .chatList(groupId: .root),
            filterData: nil,
            index: index,
            content: .peer(ChatListItemContent.PeerData(
                messages: messages,
                peer: data.peer,
                threadInfo: nil,
                combinedReadState: nil,
                isRemovedFromTotalUnreadCount: false,
                presence: nil,
                hasUnseenMentions: false,
                hasUnseenReactions: false,
                hasUnseenPollVotes: false,
                draftState: nil,
                mediaDraftContentType: nil,
                inputActivities: nil,
                promoInfo: nil,
                ignoreUnreadBadge: false,
                displayAsMessage: false,
                hasFailedMessages: false,
                forumTopicData: nil,
                topForumTopicItems: [],
                autoremoveTimeout: nil,
                storyState: data.storyStats.flatMap { ChatListItemContent.StoryState(stats: $0, hasUnseenCloseFriends: false) },
                requiresPremiumForMessaging: false,
                displayAsTopicList: false,
                tags: [],
                customMessageListData: ChatListItemContent.CustomMessageListData(
                    commandPrefix: nil,
                    searchQuery: nil,
                    messageCount: nil,
                    hideSeparator: true,
                    hideDate: isLoading,
                    hidePeerStatus: false
                )
            )),
            editing: false,
            hasActiveRevealControls: false,
            selected: false,
            header: nil,
            enabledContextActions: nil,
            hiddenOffset: false,
            interaction: interaction
        )
        // The row's title, message and date animate their colours on the look switch (no cross-fade); its avatar draws
        // in the base theme in both looks (no reload).
        item.tintsText = true
        item.baseTheme = content.presentationData.theme
        let params = ListViewItemLayoutParams(width: width - 4.0, leftInset: 0.0, rightInset: 0.0, availableHeight: 1000.0)
        var itemNode: ListViewItemNode?
        if let current = self.itemNode {
            itemNode = current
            (current as? ChatListItemNode)?.pendingTintTransition = transition
            item.updateNode(async: { f in f() }, node: {
                return current
            }, params: params, neighbors: .none, animation: .None, completion: { layout, apply in
                current.contentSize = layout.contentSize
                current.insets = layout.insets
                current.frame = CGRect(origin: current.frame.origin, size: layout.size)
                apply(ListViewItemApply())
            })
        } else {
            item.nodeConfiguredForParams(async: { f in f() }, params: params, synchronousLoads: true, neighbors: .none, completion: { node, apply in
                itemNode = node
                apply().1(ListViewItemApply())
            })
            if let itemNode {
                itemNode.isUserInteractionEnabled = true
                self.cardView.addSubview(itemNode.view)
                self.itemNode = itemNode
            }
        }
        let height = itemNode?.contentSize.height ?? 50.0
        itemNode?.frame = CGRect(x: 0.0, y: 4.0, width: width - 4.0, height: height)
        return height
    }
}

/// A hosted chat-list row as a section row (slice 6d): a channel's direct messages card, today's personal-channel row
/// holding the monoforum, in a card of its own. The row takes the tap (the monoforum's chat); the avatar keeps its own
/// action (stories, the community).
final class ProfileChatRowContent: ProfileInfoRowCustomContent {
    let cardView = ProfilePersonalChannelCardView()
    var content: ProfilePersonalChannelCardView.Content?

    override init() {
        super.init()
        self.cardView.isAccessibilityElement = false
        self.view.addSubview(self.cardView)
    }

    override func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        guard let content = self.content else {
            return 0.0
        }
        let height = self.cardView.measure(content: content, width: width, transition: transition)
        self.cardView.frame = CGRect(x: 0.0, y: 0.0, width: width, height: height)
        // The section's card draws the background.
        self.cardView.update(size: self.cardView.bounds.size, background: { _ in .clear }, transition: transition)
        return height
    }

    override func control(at point: CGPoint) -> (() -> Void)? {
        return self.cardView.avatarAction(at: self.cardView.convert(point, from: self.view))
    }

    override var accessibilityValue: String? {
        return self.cardView.accessibilityValue
    }

    override var accessibilityActions: [UIAccessibilityCustomAction] {
        return self.cardView.accessibilityCustomActions ?? []
    }
}
