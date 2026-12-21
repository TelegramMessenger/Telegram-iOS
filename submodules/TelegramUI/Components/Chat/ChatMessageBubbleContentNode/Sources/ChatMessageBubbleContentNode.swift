import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import TelegramUIPreferences
import TelegramPresentationData
import AccountContext
import ChatMessageBackground
import ChatControllerInteraction
import ChatHistoryEntry
import ChatMessageItem
import ChatMessageItemCommon
import SwiftSignalKit

public enum ChatMessageBubbleContentBackgroundHiding {
    case never
    case emptyWallpaper
    case always
}

public enum ChatMessageBubbleContentAlignment {
    case none
    case center
}

public struct ChatMessageBubbleContentProperties {
    public let hidesSimpleAuthorHeader: Bool
    public let headerSpacing: CGFloat
    public let hidesBackground: ChatMessageBubbleContentBackgroundHiding
    public let forceFullCorners: Bool
    public let forceAlignment: ChatMessageBubbleContentAlignment
    public let shareButtonOffset: CGPoint?
    public let hidesHeaders: Bool
    public let avatarOffset: CGFloat?
    public let isDetached: Bool
    public let wantsReactionsOutside: Bool
    /// One colour to paint the whole bubble in, instead of the theme's bubble background
    /// (`ChatMessageBubbleBackdrop.solidFill`): a message widget in a bubble with a gradient, sdk-v1 §5.1.
    public let bubbleFill: UIColor?

    public init(
        hidesSimpleAuthorHeader: Bool,
        headerSpacing: CGFloat,
        hidesBackground: ChatMessageBubbleContentBackgroundHiding,
        forceFullCorners: Bool,
        forceAlignment: ChatMessageBubbleContentAlignment,
        shareButtonOffset: CGPoint? = nil,
        hidesHeaders: Bool = false,
        avatarOffset: CGFloat? = nil,
        isDetached: Bool = false,
        wantsReactionsOutside: Bool = false,
        bubbleFill: UIColor? = nil
    ) {
        self.hidesSimpleAuthorHeader = hidesSimpleAuthorHeader
        self.headerSpacing = headerSpacing
        self.hidesBackground = hidesBackground
        self.forceFullCorners = forceFullCorners
        self.forceAlignment = forceAlignment
        self.shareButtonOffset = shareButtonOffset
        self.hidesHeaders = hidesHeaders
        self.avatarOffset = avatarOffset
        self.isDetached = isDetached
        self.wantsReactionsOutside = wantsReactionsOutside
        self.bubbleFill = bubbleFill
    }
}

public enum ChatMessageBubbleNoneMergeStatus {
    case Incoming
    case Outgoing
    case None
}

public enum ChatMessageBubbleMergeStatus {
    case None(ChatMessageBubbleNoneMergeStatus)
    case Left
    case Right
    case Both
}

public enum ChatMessageBubbleRelativePosition {
    public enum NeighbourType {
        case media
        case header
        case footer
        case text
        case reactions
    }
    
    public enum NeighbourSpacing {
        case `default`
        case condensed
        case overlap(CGFloat)
    }
    
    case None(ChatMessageBubbleMergeStatus)
    case BubbleNeighbour
    case Neighbour(Bool, NeighbourType, NeighbourSpacing)
}

public enum ChatMessageBubbleContentMosaicNeighbor {
    case merged
    case mergedBubble
    case none(tail: Bool)
}

public struct ChatMessageBubbleContentMosaicPosition {
    public let topLeft: ChatMessageBubbleContentMosaicNeighbor
    public let topRight: ChatMessageBubbleContentMosaicNeighbor
    public let bottomLeft: ChatMessageBubbleContentMosaicNeighbor
    public let bottomRight: ChatMessageBubbleContentMosaicNeighbor
    
    public init(topLeft: ChatMessageBubbleContentMosaicNeighbor, topRight: ChatMessageBubbleContentMosaicNeighbor, bottomLeft: ChatMessageBubbleContentMosaicNeighbor, bottomRight: ChatMessageBubbleContentMosaicNeighbor) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
    }
}

public enum ChatMessageBubbleContentPosition {
    case linear(top: ChatMessageBubbleRelativePosition, bottom: ChatMessageBubbleRelativePosition)
    case mosaic(position: ChatMessageBubbleContentMosaicPosition, wide: Bool)
}

public enum ChatMessageBubblePreparePosition {
    case linear(top: ChatMessageBubbleRelativePosition, bottom: ChatMessageBubbleRelativePosition)
    case mosaic(top: ChatMessageBubbleRelativePosition, bottom: ChatMessageBubbleRelativePosition, index: Int?)
}

public struct ChatMessageBubbleContentTapAction {
    public struct Url {
        public var url: String
        public var concealed: Bool
        public var allowInlineWebpageResolution: Bool
        
        public init(
            url: String,
            concealed: Bool,
            allowInlineWebpageResolution: Bool = false
        ) {
            self.url = url
            self.concealed = concealed
            self.allowInlineWebpageResolution = allowInlineWebpageResolution
        }
    }
    
    public enum Content {
        case none
        case url(Url)
        case phone(String)
        case textMention(String)
        case peerMention(peerId: EnginePeer.Id, mention: String, openProfile: Bool)
        case botCommand(String)
        case hashtag(String?, String)
        case instantPage
        case wallpaper
        case theme
        case call(peerId: EnginePeer.Id, isVideo: Bool)
        case conferenceCall(message: EngineRawMessage)
        case openMessage
        case timecode(Double, String)
        case tooltip(String, ASDisplayNode?, CGRect?)
        case bankCard(String)
        case tonAddress(String)
        case ignore
        case openPollResults(Data)
        case copy(String)
        case date(Int32, String)
        case largeEmoji(String, String?, TelegramMediaFile)
        case customEmoji(TelegramMediaFile)
        case externalInstantPage(url: Url, webpageId: EngineMedia.Id, anchor: String?)
        case custom(() -> Void)
    }
    
    public var content: Content
    public var rects: [CGRect]?
    public var hasLongTapAction: Bool
    public var activate: (() -> Promise<Bool>?)?
    
    public init(content: Content, rects: [CGRect]? = nil, hasLongTapAction: Bool = true, activate: (() -> Promise<Bool>?)? = nil) {
        self.content = content
        self.rects = rects
        self.hasLongTapAction = hasLongTapAction
        self.activate = activate
    }
}

public final class ChatMessageBubbleContentItem {
    public let context: AccountContext
    public let controllerInteraction: ChatControllerInteraction
    public let message: EngineRawMessage
    public let topMessage: EngineRawMessage
    public let content: ChatMessageItemContent
    public let read: Bool
    public let chatLocation: ChatLocation
    public let presentationData: ChatPresentationData
    public let associatedData: ChatMessageItemAssociatedData
    public let attributes: ChatMessageEntryAttributes
    public let isItemPinned: Bool
    public let isItemEdited: Bool
    /// The item's style (`ChatMessageItem.bubbleStyle`): content nodes read it rather than deciding again.
    public let bubbleStyle: ChatMessageBubbleStyle
    
    public init(context: AccountContext, controllerInteraction: ChatControllerInteraction, message: EngineRawMessage, topMessage: EngineRawMessage, content: ChatMessageItemContent, read: Bool, chatLocation: ChatLocation, presentationData: ChatPresentationData, associatedData: ChatMessageItemAssociatedData, attributes: ChatMessageEntryAttributes, isItemPinned: Bool, isItemEdited: Bool, bubbleStyle: ChatMessageBubbleStyle = .bubble) {
        self.context = context
        self.controllerInteraction = controllerInteraction
        self.message = message
        self.topMessage = topMessage
        self.content = content
        self.read = read
        self.chatLocation = chatLocation
        self.presentationData = presentationData
        self.associatedData = associatedData
        self.attributes = attributes
        self.isItemPinned = isItemPinned
        self.isItemEdited = isItemEdited
        self.bubbleStyle = bubbleStyle
    }
}

open class ChatMessageBubbleContentNode: ASDisplayNode {
    open var supportsMosaic: Bool {
        return false
    }
    
    open var index: Int?
    
    public weak var itemNode: ChatMessageItemNodeProtocol?
    public weak var bubbleBackgroundNode: ChatMessageBackground?
    public weak var bubbleBackdropNode: ChatMessageBubbleBackdrop?
    
    open var visibility: ListViewItemNodeVisibility = .none
    
    public var item: ChatMessageBubbleContentItem?
    
    public var updateIsTextSelectionActive: ((Bool) -> Void)?
    public var requestInlineUpdate: (() -> Void)?
    public var requestFullUpdate: ((ControlledTransition?) -> Void)?
    /// Performs a message-button action on behalf of a content node. Wired by
    /// `ChatMessageBubbleItemNode`, which owns `performMessageButtonAction` — a content node cannot
    /// reach its item view directly, and the dispatch is not on `ControllerInteraction`.
    public var performRichTextButtonAction: ((ReplyMarkupButton, Promise<Bool>) -> Void)?
    /// Fires when a downloaded `.document` row in a rich message is tapped, with that exact file.
    public var openRichTextDocument: ((TelegramMediaFile) -> Void)?
    /// A secondary click the content took itself (a message widget's, whose touches are its own), at its point in the
    /// content node: the bubble opens the message's menu as for a secondary click of its own. Wired by
    /// `ChatMessageBubbleItemNode`.
    public var secondaryTap: ((CGPoint) -> Void)?
    
    open var disablesClipping: Bool {
        return false
    }
    

    required public override init() {

        super.init()
    }
    
    open func asyncLayoutContent() -> (_ item: ChatMessageBubbleContentItem, _ layoutConstants: ChatMessageItemLayoutConstants, _ preparePosition: ChatMessageBubblePreparePosition, _ messageSelection: Bool?, _ constrainedSize: CGSize, _ avatarInset: CGFloat) -> (ChatMessageBubbleContentProperties, unboundSize: CGSize?, maxWidth: CGFloat, layout: (CGSize, ChatMessageBubbleContentPosition) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void))) {
        preconditionFailure()
    }
    
    open func animateInsertion(_ currentTimestamp: Double, duration: Double) {
    }
    
    open func animateAdded(_ currentTimestamp: Double, duration: Double) {
    }
    
    open func animateRemoved(_ currentTimestamp: Double, duration: Double) {
    }
    
    open func animateInsertionIntoBubble(_ duration: Double) {
    }
    
    open func animateRemovalFromBubble(_ duration: Double, completion: @escaping () -> Void) {
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
            completion()
        })
    }
    
    open func transitionNode(messageId: EngineMessage.Id, media: EngineRawMedia, adjustRect: Bool) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        return nil
    }

    open func getAnchorRect(anchor: String) -> CGRect? {
        return nil
    }

    /// Rects, in this node's own coordinate space, that the host bubble should tear out of its
    /// background — so that content this node cannot render sits in a gap rather than on top of a
    /// bubble. Read after this node's apply closure has run.
    ///
    /// Plural because one message can hold two runs of unsupported blocks separated by supported
    /// content: a run collapses to one pill, but two runs stay two pills.
    open func unsupportedContentAreas() -> [CGRect] {
        return []
    }
    
    /// Without bubbles: what this node shows, in its own coordinates, for the card a pressed message lifts on (spec 5.9,
    /// 6.9). From frames the node already laid out; the default is the whole node as a block.
    open func bubblelessLiftParts() -> [ChatMessageBubblelessLiftPart] {
        return [.block(self.bounds)]
    }

    open func updateHiddenMedia(_ media: [EngineRawMedia]?) -> Bool {
        return false
    }
    
    open func updateSearchTextHighlightState(text: String?, messages: [EngineMessage.Index]?) {
    }
    
    open func updateAutomaticMediaDownloadSettings(_ settings: MediaAutoDownloadSettings) {
    }
        
    open func playMediaWithSound() -> ((Double?) -> Void, Bool, Bool, Bool, ASDisplayNode?)? {
        return nil
    }
    
    open func tapActionAtPoint(_ point: CGPoint, gesture: TapLongTapOrDoubleTapGesture, isEstimating: Bool) -> ChatMessageBubbleContentTapAction {
        return ChatMessageBubbleContentTapAction(content: .none)
    }

    /// Whether a horizontal drag starting at `point` (in the content node) is the content's own, so the bubble's swipe to
    /// reply leaves it alone. Asked when the swipe's touch begins.
    open func claimsHorizontalDrag(at point: CGPoint) -> Bool {
        return false
    }

    /// Whether `point` (in the content node) is on a spoiler its text still conceals, whose tap the text's own recognizer
    /// takes to reveal it. A host that handles the bubble's gestures (the News feed) leaves such a tap to the bubble.
    open func hasConcealedSpoiler(at point: CGPoint) -> Bool {
        return false
    }

    /// The edge of the bubble that stays put on screen when the content's next height change lands (a message widget's
    /// resize anchor), or nil for the list's own placement.
    open var resizeAnchor: ListViewItemResizeAnchor? {
        return nil
    }

    /// The edge of the bubble that stays put on screen when an update of the chat's history brings `message` (this
    /// content's message, changed) and changes its height (`ChatMessageItemView.resizeAnchor(updatingTo:)`), or nil for
    /// the list's own placement.
    open func resizeAnchor(updatingTo message: EngineRawMessage) -> ListViewItemResizeAnchor? {
        return nil
    }

    /// While this content's streamed text is still arriving or being revealed (`ChatMessageItemView.isStreamingContent`).
    open var isStreamingContent: Bool {
        return false
    }
    
    open func updateTouchesAtPoint(_ point: CGPoint?) {
    }
    
    open func updateHighlightedState(animated: Bool) -> Bool {
        return false
    }
    
    open func willUpdateIsExtractedToContextPreview(_ value: Bool) {
    }
    
    open func updateIsExtractedToContextPreview(_ value: Bool) {
    }

    /// Clears this node's text selection, if it has one: another content node of the bubble began one (a bubble shows one
    /// selection at a time).
    open func resignTextSelection() {
    }

    open func updateAbsoluteRect(_ rect: CGRect, within containerSize: CGSize) {
    }

    open func unreadMessageRangeUpdated() {
    }
    
    open func reactionTargetView(value: MessageReaction.Reaction) -> UIView? {
        return nil
    }
    
    open func messageEffectTargetView() -> UIView? {
        return nil
    }
    
    open func targetForStoryTransition(id: EngineStoryId) -> UIView? {
        return nil
    }
    
    open func getStatusNode() -> ASDisplayNode? {
        return nil
    }
}
