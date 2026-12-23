import UIKit
import Display
import ComponentFlow
import TelegramCore
import AccountContext
import TelegramPresentationData
import ViewControllerComponent
import PeerListItemComponent
import MultilineTextComponent

// Shared renderer for the main grid and independently retained folder pages.
// Vertical scrolling and visible-item allocation remain owned by the sheet.
final class ShareScreenItemsView: UIView, UIScrollViewDelegate {
    let recommendations = UIScrollView()
    private let sectionTitle = ComponentView<Empty>()
    private let emptyLabel = ComponentView<Empty>()
    private let activity = UIActivityIndicatorView(style: .medium)
    // Avatar-grid placeholder shown while an embedded (Share Extension) screen waits for its
    // first peer list; fades out when the real items arrive.
    private var skeleton: UIView?
    private var skeletonRowKey: (width: CGFloat, columns: Int, color: UIColor)?
    var visibleItems: [String: ComponentView<Empty>] = [:]
    private(set) var contentHeight: CGFloat = 0.0
    private var component: ShareScreenContentComponent?
    private var environment: ViewControllerComponentContainer.Environment?
    private var visibleBounds: CGRect = .zero
    private var pagePeers: [EnginePeer] = []
    private var pageQuery: String?
    private var pageFilterId: Int32 = 0
    private var pageLoading = false
    private var isUpdating = false
    var recommendationsWillBeginDragging: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.recommendations)
        self.addSubview(self.activity)
        self.recommendations.delegate = self
        self.recommendations.alwaysBounceHorizontal = true
        self.recommendations.disablesInteractiveTransitionGestureRecognizer = true
        self.recommendations.showsVerticalScrollIndicator = false
        self.recommendations.showsHorizontalScrollIndicator = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !self.isUpdating, let component = self.component, let environment = self.environment else { return }
        self.update(component: component, environment: environment, availableWidth: self.bounds.width, visibleBounds: self.visibleBounds, peers: self.pagePeers, query: self.pageQuery ?? "", filterId: self.pageFilterId, isLoading: self.pageLoading, transition: .immediate)
    }

    // The next results shown start a new search session: they replace the previous session's without animation.
    func resetResults() {
        self.pageQuery = nil
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        self.recommendationsWillBeginDragging?()
    }

    // `query` is the one `peers` answer, which is the previous query while a new one runs.
    func update(component: ShareScreenContentComponent, environment: ViewControllerComponentContainer.Environment, availableWidth: CGFloat, visibleBounds: CGRect, peers: [EnginePeer], query: String, filterId: Int32, isLoading: Bool, transition: ComponentTransition) {
        self.isUpdating = true
        defer { self.isUpdating = false }
        let model = component.model
        let theme = environment.theme
        let strings = environment.strings
        self.component = component
        self.environment = environment
        self.visibleBounds = visibleBounds
        // New results (another query's, or the remote ones arriving late): rows that stay keep their views
        // and move to their new places, the others fade in and out (#144).
        let resultsChanged = self.pageQuery != nil && (self.pageQuery != query || self.pagePeers.map(\.id) != peers.map(\.id))
        let resultsTransition: ComponentTransition? = model.isSearching && transition.animation.isImmediate && resultsChanged ? .spring(duration: 0.4) : nil
        self.pagePeers = peers
        self.pageQuery = query
        self.pageFilterId = filterId
        self.pageLoading = isLoading
        let width = availableWidth
        guard width > 0.0 else { return }
        let columns = max(3, Int(floor(width / 72.0)))
        let cellWidth = (width - 20.0) / CGFloat(columns)
        var validIds = Set<String>()
        let visible = visibleBounds.insetBy(dx: 0.0, dy: -120.0)
        let synchronousLoad = transition.userData(PeerListItemComponent.TransitionHint.self)?.synchronousLoad ?? false
        func makeItemTransition(_ item: ComponentView<Empty>) -> ComponentTransition {
            let isNew = item.view == nil
            return (isNew ? .immediate : transition).withUserData(PeerListItemComponent.TransitionHint(synchronousLoad: synchronousLoad && isNew))
        }
        func gridItem(id: String, peer: EnginePeer?, story: Bool, frame: CGRect, parent: UIView) {
            validIds.insert(id)
            let item = self.visibleItems[id] ?? ComponentView<Empty>()
            let itemTransition = makeItemTransition(item)
            self.visibleItems[id] = item
            let communityChats: [EnginePeer]
            if let peer, case .community = peer {
                communityChats = model.selectedCommunityChats(peer.id)
            } else {
                communityChats = peer.flatMap { model.selection.topicPeers[$0.id] }.map { [$0] } ?? []
            }
            let title: String
            if story { title = strings.Share_RepostToStory }
            else if peer?.id == model.context.account.peerId { title = strings.DialogList_SavedMessages }
            else if communityChats.count == 1 { title = communityChats[0].compactDisplayTitle }
            else if communityChats.count > 1 { title = strings.FolderLinkPreview_TextAddChatsCount(Int32(clamping: communityChats.count)) }
            else { title = peer.map { model.displayPeer($0).compactDisplayTitle } ?? "" }
            var online = false
            if let peer, let presence = model.presences[peer.id], case let .present(until) = presence.status {
                online = until > Int32(Date().timeIntervalSince1970)
            }
            let _ = item.update(transition: itemTransition, component: AnyComponent(ShareScreenPeerComponent(context: model.context, theme: theme, peer: peer, title: title, avatarPeer: peer.map { model.displayPeer($0) }, topicData: peer.flatMap { model.selection.topicData[$0.id] }, communityChats: Array(communityChats.prefix(3)), isStory: story, playsStoryAnimation: story && !model.didPlayRepostAnimation, selected: !communityChats.isEmpty || (peer.map { model.selection.contains($0.id) } ?? false), online: online, requirement: peer.map { model.messagingRequirement(for: $0) } ?? ShareScreenMessagingRequirement(), action: { [weak self] in
                guard let self, let component = self.component else { return }
                if story { component.story?() } else if let peer { component.select(peer) }
            })), environment: {}, containerSize: frame.size)
            if story {
                model.didPlayRepostAnimation = true
            }
            if let view = item.view {
                let isNew = view.superview == nil
                if view.superview !== parent { parent.addSubview(view) }
                itemTransition.setFrame(view: view, frame: frame)
                if isNew, parent === self, let start = model.appearanceAnimationStart {
                    let now = CACurrentMediaTime()
                    if now - start < 1.0 {
                        let row = max(0.0, floor((frame.minY - 8.0) / 100.0))
                        let delay = max(0.0, start + 0.12 + row * 0.055 - now)
                        view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25, delay: delay)
                        view.layer.animatePosition(from: CGPoint(x: 0.0, y: 26.0), to: .zero, duration: 0.4, delay: delay, mediaTimingFunction: CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.3, 1.0), additive: true)
                    }
                }

            }
        }
        var y: CGFloat = 8.0
        if model.isSearching {
            y = 4.0
            let showsRecents = query.isEmpty && filterId == 0
            if resultsTransition != nil && self.recommendations.isHidden == showsRecents {
                // The recent chats header fades along with the rows instead of popping.
                for view in [self.recommendations, self.sectionTitle.view].compactMap({ $0 }) {
                    if showsRecents {
                        view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    } else if !view.isHidden, let snapshot = view.snapshotView(afterScreenUpdates: false) {
                        snapshot.frame = view.frame
                        snapshot.isUserInteractionEnabled = false
                        self.insertSubview(snapshot, at: 0)
                        snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak snapshot] _ in
                            snapshot?.removeFromSuperview()
                        })
                    }
                }
            }
            self.recommendations.isHidden = !showsRecents
            if !showsRecents { self.sectionTitle.view?.isHidden = true }
            if showsRecents {
                self.recommendations.frame = CGRect(x: 0.0, y: y, width: width, height: 106.0)
                let recommended = (model.recommendations.isEmpty ? Array(peers.prefix(8)) : model.recommendations).filter { $0.id != model.context.account.peerId }
                let recommendationBounds = self.recommendations.bounds.insetBy(dx: -84.0, dy: 0.0)
                let recommendedRange = visible.intersects(self.recommendations.frame) ? shareScreenVisibleItems(min: recommendationBounds.minX, max: recommendationBounds.maxX, origin: 0.0, stride: 84.0, count: recommended.count) : 0 ..< 0
                for index in recommendedRange {
                    let item = recommended[index]
                    gridItem(id: "recent-\(item.id)", peer: item, story: false, frame: CGRect(x: CGFloat(index) * 84.0, y: 0.0, width: 84.0, height: 100.0), parent: self.recommendations)
                }
                let recommendationsContentSize = CGSize(width: CGFloat(recommended.count) * 84.0, height: 106.0)
                if self.recommendations.contentSize != recommendationsContentSize {
                    self.recommendations.contentSize = recommendationsContentSize
                }
                y += 104.0
                shareScreenUpdateText(self.sectionTitle, parent: self, string: strings.ShareScreen_RecentChats, font: Font.semibold(17.0), color: theme.list.itemSecondaryTextColor, frame: CGRect(x: 16.0, y: y, width: width - 32.0, height: 30.0))
                y += 30.0
            }
            let visibleRange = shareScreenVisibleItems(min: visible.minY, max: visible.maxY, origin: y, stride: 60.0, count: peers.count)
            for index in visibleRange {
                let peer = peers[index]
                let frame = CGRect(x: 0.0, y: y + CGFloat(index) * 60.0, width: width, height: 60.0)
                let id = "list-\(peer.id)"
                validIds.insert(id)
                let item = self.visibleItems[id] ?? ComponentView<Empty>()
                let isNewItem = item.view == nil
                let itemTransition = makeItemTransition(item)
                let frameTransition = isNewItem ? itemTransition : resultsTransition ?? itemTransition
                self.visibleItems[id] = item
                let isCommunity: Bool
                if case .community = peer { isCommunity = true } else { isCommunity = false }
                var subtitle = model.participantCounts[peer.id].map { PeerListItemComponent.Subtitle(text: strings.Conversation_StatusMembers(Int32($0)), color: .neutral) }
                var presence = model.presences[peer.id]
                if case let .user(user) = peer, user.botInfo != nil, let username = user.addressName, !username.isEmpty {
                    subtitle = PeerListItemComponent.Subtitle(text: "@\(username)", color: .neutral)
                    presence = nil
                }
                if peer.id == model.context.account.peerId {
                    subtitle = nil
                    presence = nil
                }
                let _ = item.update(transition: itemTransition, component: AnyComponent(ShareScreenRestrictedRowComponent(content: AnyComponent(PeerListItemComponent(
                    context: model.context, theme: theme, strings: strings, style: .share, sideInset: 12.0,
                    title: peer.id == model.context.account.peerId ? strings.DialogList_SavedMessages : model.displayPeer(peer).displayTitle(strings: strings, displayOrder: model.context.sharedContext.currentPresentationData.with { $0.nameDisplayOrder }),
                    titleColor: peer.id.namespace == Namespaces.Peer.SecretChat ? theme.chatList.secretTitleColor : nil,
                    peer: peer, avatarPeer: model.displayPeer(peer), avatarOverrideImage: peer.id == model.context.account.peerId ? .savedMessagesIcon : nil, subtitle: subtitle, subtitleAccessory: .none, presence: presence,
                    rightAccessory: (isCommunity || peer._asPeer().isForumOrMonoForum) && !model.selection.contains(peer.id) ? .disclosure : .none,
                    selectionState: (isCommunity || peer._asPeer().isForumOrMonoForum) && !model.selection.contains(peer.id) || !query.isEmpty ? .none : .editing(isSelected: model.selection.contains(peer.id), isTinted: false), selectionPosition: .right, isEnabled: !model.messagingRequirement(for: peer).requiresPremium, hasNext: index != peers.count - 1,
                    action: { [weak self] peer, _, _ in self?.component?.select(peer) }
                )), theme: theme, requirement: model.messagingRequirement(for: peer))), environment: {}, containerSize: frame.size)
                if let view = item.view {
                    if view.superview == nil { self.addSubview(view) }
                    frameTransition.setFrame(view: view, frame: frame)
                    if isNewItem, resultsTransition != nil {
                        view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                    view.isAccessibilityElement = true
                    view.accessibilityLabel = peer.displayTitle(strings: strings, displayOrder: model.context.sharedContext.currentPresentationData.with { $0.nameDisplayOrder })
                    view.accessibilityTraits = model.selection.contains(peer.id) ? [.button, .selected] : .button

                }
            }
            y += CGFloat(peers.count) * 60.0
        } else {
            self.recommendations.isHidden = true
            self.sectionTitle.view?.isHidden = true
            var leadingPeers: [(EnginePeer?, Bool)] = []
            let showsLeadingItems = !model.defersItemsUntilFirstLoad || model.didCompleteFirstLoad
            if showsLeadingItems && component.story != nil { leadingPeers.append((nil, true)) }
            if showsLeadingItems, let peer = model.accountPeer { leadingPeers.append((peer, false)) }
            let itemCount = leadingPeers.count + peers.count
            let visibleRange = shareScreenVisibleItems(min: visible.minY, max: visible.maxY, origin: y, stride: 100.0, count: itemCount, columns: columns)
            for index in visibleRange {
                let item: (EnginePeer?, Bool) = index < leadingPeers.count ? leadingPeers[index] : (peers[index - leadingPeers.count], false)
                let frame = CGRect(x: 10.0 + CGFloat(index % columns) * cellWidth, y: y + CGFloat(index / columns) * 100.0, width: cellWidth, height: 100.0)
                if visible.intersects(frame) {
                    gridItem(id: "grid-\(item.0.map { String(describing: $0.id) } ?? "story")", peer: item.0, story: item.1, frame: frame, parent: self)
                }
            }
            let showsSkeleton = model.defersItemsUntilFirstLoad && !model.didCompleteFirstLoad
            self.updateSkeleton(isVisible: showsSkeleton, theme: theme, width: width, top: y, columns: columns, cellWidth: cellWidth)
            y += CGFloat((itemCount + columns - 1) / columns) * 100.0
        }
        if model.isSearching {
            self.updateSkeleton(isVisible: false, theme: theme, width: width, top: y, columns: columns, cellWidth: cellWidth)
        }
        self.activity.center = CGPoint(x: width * 0.5, y: shareScreenActivityCenterY(contentBottom: y, visibleBounds: visibleBounds, bottomInset: component.bottomInset))
        self.activity.color = theme.list.itemSecondaryTextColor
        if isLoading && peers.isEmpty && model.isSearching { self.activity.startAnimating() } else { self.activity.stopAnimating() }
        let emptyLabelWasHidden = self.emptyLabel.view?.isHidden ?? true
        shareScreenUpdateText(self.emptyLabel, parent: self, string: strings.ChatList_Search_NoResults, font: Font.regular(17.0), color: theme.list.itemSecondaryTextColor, alignment: .center, maximumNumberOfLines: 0, frame: CGRect(x: 24.0, y: y + 24.0, width: width - 48.0, height: 60.0), isHidden: !peers.isEmpty || isLoading)
        if resultsTransition != nil, emptyLabelWasHidden, let view = self.emptyLabel.view, !view.isHidden {
            view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        }
        self.contentHeight = y + 16.0 + component.bottomInset
        self.bounds.size = CGSize(width: width, height: max(y + 100.0, self.contentHeight))

        for id in Array(self.visibleItems.keys) where !validIds.contains(id) {
            guard let view = self.visibleItems.removeValue(forKey: id)?.view else { continue }
            if resultsTransition != nil && view.superview === self {
                view.isUserInteractionEnabled = false
                view.accessibilityElementsHidden = true
                view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak view] _ in
                    view?.removeFromSuperview()
                })
            } else {
                view.removeFromSuperview()
            }
        }
    }
}

extension ShareScreenItemsView {
    // One row of placeholder cells, tiled down by a pattern colour: the view can then be far taller
    // than any screen for free, so it reaches the bottom whatever height the sheet settles at.
    fileprivate func updateSkeleton(isVisible: Bool, theme: PresentationTheme, width: CGFloat, top: CGFloat, columns: Int, cellWidth: CGFloat) {
        guard isVisible else {
            if let skeleton = self.skeleton {
                self.skeleton = nil
                self.skeletonRowKey = nil
                skeleton.layer.animateAlpha(from: skeleton.alpha, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { [weak skeleton] _ in
                    skeleton?.removeFromSuperview()
                })
            }
            return
        }
        let skeleton: UIView
        if let current = self.skeleton {
            skeleton = current
        } else {
            skeleton = UIView()
            skeleton.isUserInteractionEnabled = false
            skeleton.isAccessibilityElement = false
            skeleton.accessibilityElementsHidden = true
            self.skeleton = skeleton
            self.insertSubview(skeleton, at: 0)
        }
        let color = theme.list.mediaPlaceholderColor
        if let key = self.skeletonRowKey, key.width == width, key.columns == columns, key.color.isEqual(color) {
        } else {
            self.skeletonRowKey = (width, columns, color)
            // Same cell geometry as ShareScreenPeerComponent: a 60pt avatar 4pt from the top and a
            // one-line 11pt title 4pt below it.
            let diameter = min(60.0, cellWidth - 10.0)
            let titleHeight: CGFloat = 10.0
            let titleWidth = min(48.0, cellWidth - 16.0)
            let rowImage = generateImage(CGSize(width: width, height: 100.0), rotatedContext: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                context.setFillColor(color.cgColor)
                for column in 0 ..< columns {
                    let cellX = 10.0 + CGFloat(column) * cellWidth
                    let avatarFrame = CGRect(x: cellX + floor((cellWidth - diameter) * 0.5), y: 4.0, width: diameter, height: diameter)
                    context.fillEllipse(in: avatarFrame)
                    let titleFrame = CGRect(x: cellX + floor((cellWidth - titleWidth) * 0.5), y: avatarFrame.maxY + 8.0, width: titleWidth, height: titleHeight)
                    context.addPath(UIBezierPath(roundedRect: titleFrame, cornerRadius: titleHeight * 0.5).cgPath)
                    context.fillPath()
                }
            })
            skeleton.backgroundColor = rowImage.flatMap { UIColor(patternImage: $0) }
        }
        skeleton.frame = CGRect(x: 0.0, y: top, width: width, height: 3000.0)
    }
}

func shareScreenUpdateText(_ text: ComponentView<Empty>, parent: UIView, string: String, font: UIFont, color: UIColor, alignment: NSTextAlignment = .natural, maximumNumberOfLines: Int = 1, frame: CGRect, isHidden: Bool = false) {
    let size = text.update(
        transition: .immediate,
        component: AnyComponent(MultilineTextComponent(
            text: .plain(NSAttributedString(string: string, font: font, textColor: color)),
            horizontalAlignment: alignment,
            truncationType: .end,
            maximumNumberOfLines: maximumNumberOfLines
        )),
        environment: {},
        containerSize: frame.size
    )
    guard let view = text.view else { return }
    if view.superview !== parent {
        view.isUserInteractionEnabled = false
        parent.addSubview(view)
    }
    view.isHidden = isHidden
    let x: CGFloat
    switch alignment {
    case .center:
        x = frame.minX + floorToScreenPixels((frame.width - size.width) * 0.5)
    case .right:
        x = frame.maxX - size.width
    default:
        x = frame.minX
    }
    view.frame = CGRect(x: x, y: frame.minY + floorToScreenPixels((frame.height - size.height) * 0.5), width: size.width, height: size.height)
}
