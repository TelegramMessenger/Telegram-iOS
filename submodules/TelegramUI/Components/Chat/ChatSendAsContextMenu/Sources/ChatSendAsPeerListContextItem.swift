import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AppBundle
import ContextUI
import TelegramStringFormatting
import AvatarNode
import AccountContext
import UndoUI
import ContextControllerImpl

public final class ChatSendAsPeerListContextItem: ContextMenuCustomItem {
    let context: AccountContext
    let chatPeerId: EnginePeer.Id
    let peers: [SendAsPeer]
    let selectedPeerId: EnginePeer.Id?
    let isPremium: Bool
    let maxHeight: CGFloat?
    let action: (EnginePeer) -> Void
    let presentToast: (EnginePeer) -> Void
    
    /// `maxHeight`: the most the list may take, where the caller knows the menu's room better than the menu does (one
    /// that opens above its button with the keyboard up), as of when the menu opens; never less than one row.
    public init(context: AccountContext, chatPeerId: EnginePeer.Id, peers: [SendAsPeer], selectedPeerId: EnginePeer.Id?, isPremium: Bool, maxHeight: CGFloat? = nil, action: @escaping (EnginePeer) -> Void, presentToast: @escaping (EnginePeer) -> Void) {
        self.context = context
        self.chatPeerId = chatPeerId
        self.peers = peers
        self.selectedPeerId = selectedPeerId
        self.isPremium = isPremium
        self.maxHeight = maxHeight
        self.action = action
        self.presentToast = presentToast
    }
    
    public func node(presentationData: PresentationData, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) -> ContextMenuCustomNode {
        return ChatSendAsPeerListContextItemNode(presentationData: presentationData, item: self, getController: getController, actionSelected: actionSelected)
    }
}

// The peers as the glass menu's own rows (ContextControllerActionsListActionItemNode): no separators between them, the
// menu's pill highlight, in a list that scrolls inside the menu's glass with soft edges, as the gift store's attribute
// list does. A long press on the send-as button that slides to a peer and lifts selects it, as in the legacy menu.
private final class ChatSendAsPeerListContextItemNode: ASDisplayNode, ContextMenuCustomNodeWithRows, ASScrollViewDelegate {
    private let item: ChatSendAsPeerListContextItem
    private var presentationData: PresentationData
    private let getController: () -> ContextControllerProtocol?
    private let actionSelected: (ContextMenuActionResult) -> Void
    
    private let scrollNode: ASScrollNode
    private let scrollMaskView: UIImageView
    private let highlightBackgroundView: UIView
    private let actionNodes: [ContextControllerActionsListActionItemNode]
    private let selectedItemIndex: Int
    private var highlightedItemIndex: Int?
    private var initialized = false
    
    // The menu's 10pt below the list, its last item.
    let needsPadding: Bool = true
    
    init(presentationData: PresentationData, item: ChatSendAsPeerListContextItem, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) {
        self.item = item
        self.presentationData = presentationData
        self.getController = getController
        self.actionSelected = actionSelected
        
        self.scrollNode = ASScrollNode()
        
        self.scrollMaskView = UIImageView()
        let gradientHeight: CGFloat = 12.0
        let maskHeight = gradientHeight * 2.0 + 1.0
        self.scrollMaskView.image = generateGradientImage(
            size: CGSize(width: 1.0, height: maskHeight),
            colors: [
                UIColor(white: 1.0, alpha: 0.0),
                UIColor(white: 1.0, alpha: 1.0),
                UIColor(white: 1.0, alpha: 1.0),
                UIColor(white: 1.0, alpha: 0.0)
            ],
            locations: [0.0, gradientHeight / maskHeight, (gradientHeight + 1.0) / maskHeight, 1.0]
        )?.resizableImage(withCapInsets: UIEdgeInsets(top: gradientHeight, left: 0.0, bottom: gradientHeight, right: 0.0), resizingMode: .stretch)
        
        self.highlightBackgroundView = UIView()
        self.highlightBackgroundView.isUserInteractionEnabled = false
        self.highlightBackgroundView.isAccessibilityElement = false
        self.highlightBackgroundView.alpha = 0.0
        
        let avatarSize = CGSize(width: 30.0, height: 30.0)
        
        var actionNodes: [ContextControllerActionsListActionItemNode] = []
        
        // Tinted once: the menu lays its rows out many times.
        let lockIcon = generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Accessory Panels/TextLockIcon"), color: presentationData.theme.contextMenu.badgeInactiveFillColor)
        
        var selectedItemIndex = 0
        var i = 0
        for peer in item.peers {
            var subtitle: String?
            if peer.peer.id.namespace == Namespaces.Peer.CloudUser {
                subtitle = presentationData.strings.VoiceChat_PersonalAccount
            } else if let subscribers = peer.subscribers {
                if case let .channel(channel) = peer.peer {
                    if case .broadcast = channel.info {
                        subtitle = presentationData.strings.Conversation_StatusSubscribers(subscribers)
                    } else {
                        subtitle = presentationData.strings.VoiceChat_DiscussionGroup
                    }
                } else {
                    subtitle = presentationData.strings.Conversation_StatusMembers(subscribers)
                }
            }

            let isSelected = peer.peer.id == item.selectedPeerId
            if isSelected {
                selectedItemIndex = i
            }
            let isForum: Bool
            if case let .channel(channel) = peer.peer {
                isForum = channel.isForumOrMonoForum
            } else {
                isForum = false
            }
            let extendedAvatarSize = CGSize(width: 35.0, height: 35.0)
            let avatarSignal = peerAvatarCompleteImage(account: item.context.account, peer: peer.peer, size: avatarSize, round: !isForum)
            |> map { image -> UIImage? in
                if isSelected || isForum, let image = image {
                    return generateImage(isSelected ? extendedAvatarSize : avatarSize, rotatedContext: { size, context in
                        let bounds = CGRect(origin: CGPoint(), size: size)
                        context.clear(bounds)
                        context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
                        context.scaleBy(x: 1.0, y: -1.0)
                        context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
                        let avatarFrame = CGRect(x: (size.width - avatarSize.width) / 2.0, y: (size.height - avatarSize.height) / 2.0, width: avatarSize.width, height: avatarSize.height)
                        let avatarCornerRadius = floor(avatarSize.width * 0.25)
                        context.saveGState()
                        if isForum {
                            context.addPath(UIBezierPath(roundedRect: avatarFrame, cornerRadius: avatarCornerRadius).cgPath)
                            context.clip()
                        }
                        context.draw(image.cgImage!, in: avatarFrame)
                        context.restoreGState()

                        if isSelected {
                            let lineWidth = 1.0 + UIScreenPixel
                            context.setLineWidth(lineWidth)
                            context.setStrokeColor(presentationData.theme.actionSheet.controlAccentColor.cgColor)
                            let borderFrame = bounds.insetBy(dx: lineWidth / 2.0, dy: lineWidth / 2.0)
                            if isForum {
                                let borderCornerRadius = avatarCornerRadius + avatarFrame.minX - lineWidth / 2.0
                                context.addPath(UIBezierPath(roundedRect: borderFrame, cornerRadius: borderCornerRadius).cgPath)
                                context.strokePath()
                            } else {
                                context.strokeEllipse(in: borderFrame)
                            }
                        }
                    })
                } else {
                    return image
                }
            }
            
            let action = ContextMenuActionItem(text: peer.peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder), textLayout: subtitle.flatMap { .secondLineWithValue($0) } ?? .singleLine, icon: { _ in nil }, iconSource: ContextMenuActionItemIconSource(size: isSelected ? extendedAvatarSize : avatarSize, signal: avatarSignal), textIcon: { theme in
                if !item.isPremium && peer.isPremiumRequired {
                    return theme === presentationData.theme ? lockIcon : generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Accessory Panels/TextLockIcon"), color: theme.contextMenu.badgeInactiveFillColor)
                } else {
                    return nil
                }
            }, action: { _, f in
                f(.default)

                if !item.isPremium && peer.isPremiumRequired {
                    item.presentToast(peer.peer)
                    return
                }
                
                if peer.peer.id != item.selectedPeerId {
                    item.action(peer.peer)
                }
            }, accessibilityIsSelected: isSelected)
            let actionNode = ContextControllerActionsListActionItemNode(context: item.context, getController: getController, requestDismiss: actionSelected, requestUpdateAction: { _, _ in }, item: action)
            actionNodes.append(actionNode)
            i += 1
        }
        self.actionNodes = actionNodes
        self.selectedItemIndex = selectedItemIndex
        
        super.init()
        
        self.addSubnode(self.scrollNode)
        self.scrollNode.view.addSubview(self.highlightBackgroundView)
        for i in 0 ..< self.actionNodes.count {
            let actionNode = self.actionNodes[i]
            self.scrollNode.addSubnode(actionNode)
            
            let previous = actionNode.highligthedChanged
            actionNode.highligthedChanged = { [weak self] highlighted in
                previous(highlighted)
                guard let self else {
                    return
                }
                if highlighted {
                    self.updateHighlight(index: i)
                } else if self.highlightedItemIndex == i {
                    self.updateHighlight(index: nil)
                }
            }
        }
    }
    
    override func didLoad() {
        super.didLoad()

        self.scrollNode.view.delegate = self.wrappedScrollViewDelegate
        self.scrollNode.view.alwaysBounceVertical = false
        self.scrollNode.view.showsHorizontalScrollIndicator = false
        self.scrollNode.view.scrollIndicatorInsets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 5.0, right: 0.0)
        self.scrollNode.view.scrollsToTop = false
    }

    func updateLayout(constrainedWidth: CGFloat, constrainedHeight: CGFloat) -> (CGSize, (CGSize, ContainedViewLayoutTransition) -> Void) {
        let minActionsWidth: CGFloat = 250.0
        let maxActionsWidth: CGFloat = 300.0
        let constrainedWidth = min(constrainedWidth, maxActionsWidth)
        var maxWidth: CGFloat = 0.0
        var contentHeight: CGFloat = 0.0
        var heightsAndCompletions: [(CGFloat, (CGSize, ContainedViewLayoutTransition) -> Void)] = []
        for actionNode in self.actionNodes {
            let (minSize, complete) = actionNode.update(presentationData: self.presentationData, constrainedSize: CGSize(width: constrainedWidth, height: constrainedHeight))
            maxWidth = max(maxWidth, minSize.width)
            heightsAndCompletions.append((minSize.height, complete))
            contentHeight += minSize.height
        }
        
        maxWidth = max(maxWidth, minActionsWidth)
        
        var maxHeight: CGFloat = max(0.0, min(380.0, constrainedHeight - 108.0))
        if let itemMaxHeight = self.item.maxHeight {
            maxHeight = min(maxHeight, max(itemMaxHeight, heightsAndCompletions.first?.0 ?? 0.0))
        }
        
        return (CGSize(width: maxWidth, height: min(maxHeight, contentHeight)), { size, transition in
            var verticalOffset: CGFloat = 0.0
            for i in 0 ..< heightsAndCompletions.count {
                let itemNode = self.actionNodes[i]
                let (itemHeight, itemCompletion) = heightsAndCompletions[i]
                let itemSize = CGSize(width: size.width, height: itemHeight)
                transition.updateFrame(node: itemNode, frame: CGRect(origin: CGPoint(x: 0.0, y: verticalOffset), size: itemSize))
                itemCompletion(itemSize, transition)
                verticalOffset += itemHeight
            }
            transition.updateFrame(node: self.scrollNode, frame: CGRect(origin: CGPoint(), size: size))
            transition.updateFrame(view: self.scrollMaskView, frame: CGRect(origin: CGPoint(), size: size))
            // The soft edges only where the list scrolls; a list that fits keeps its first and last rows whole.
            self.view.mask = contentHeight > size.height ? self.scrollMaskView : nil
            self.scrollNode.view.contentSize = CGSize(width: size.width, height: contentHeight)
            
            if let highlightedItemIndex = self.highlightedItemIndex {
                self.highlightBackgroundView.frame = self.highlightFrame(itemFrame: self.actionNodes[highlightedItemIndex].frame)
            }
            
            if !self.initialized, !self.actionNodes.isEmpty {
                self.initialized = true
                
                let rect = self.actionNodes[self.selectedItemIndex].frame.insetBy(dx: 0.0, dy: -20.0)
                self.scrollNode.view.scrollRectToVisible(rect, animated: false)
            }
        })
    }
    
    // The standard menu's row highlight: a pill inset 10 from the menu's sides.
    private func highlightFrame(itemFrame: CGRect) -> CGRect {
        let sideInset: CGFloat = 10.0
        return CGRect(x: sideInset, y: itemFrame.minY, width: max(0.0, itemFrame.width - sideInset * 2.0), height: itemFrame.height)
    }
    
    private func updateHighlight(index: Int?) {
        self.highlightedItemIndex = index
        if let index {
            let color: UIColor = self.presentationData.theme.overallDarkAppearance ? .white : .black
            self.highlightBackgroundView.backgroundColor = color
            self.highlightBackgroundView.setMonochromaticEffect(tintColor: color)
            let highlightFrame = self.highlightFrame(itemFrame: self.actionNodes[index].frame)
            // From row to row (a press that slides) the pill moves, as the menu's own does.
            let frameTransition: ContainedViewLayoutTransition = self.highlightBackgroundView.alpha != 0.0 ? .animated(duration: 0.16, curve: .easeInOut) : .immediate
            frameTransition.updateFrame(view: self.highlightBackgroundView, frame: highlightFrame)
            self.highlightBackgroundView.layer.cornerRadius = min(20.0, highlightFrame.height * 0.5)
            self.highlightBackgroundView.layer.removeAnimation(forKey: "opacity")
            self.highlightBackgroundView.alpha = 0.1
        } else if self.highlightBackgroundView.alpha != 0.0 {
            let currentAlpha = self.highlightBackgroundView.alpha
            self.highlightBackgroundView.alpha = 0.0
            self.highlightBackgroundView.layer.animateAlpha(from: currentAlpha, to: 0.0, duration: 0.3)
        }
    }
    
    func updateTheme(presentationData: PresentationData) {
        self.presentationData = presentationData
    }
    
    func canBeHighlighted() -> Bool {
        return false
    }
    
    func updateIsHighlighted(isHighlighted: Bool) {
    }
    
    func performAction() {
    }
    
    func updateRowHighlight(at location: CGPoint?) -> Bool {
        var index: Int?
        if let location, self.bounds.contains(location) {
            let contentLocation = self.view.convert(location, to: self.scrollNode.view)
            index = self.actionNodes.firstIndex(where: { $0.frame.contains(contentLocation) })
        }
        if index == self.highlightedItemIndex {
            return false
        }
        self.updateHighlight(index: index)
        return true
    }
    
    func finishRowHighlight(performAction: Bool) {
        let index = self.highlightedItemIndex
        self.updateHighlight(index: nil)
        if performAction, let index {
            self.actionNodes[index].performAction()
        }
    }
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        self.updateHighlight(index: nil)
    }
}
