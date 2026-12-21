import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import ComponentFlow
import AudioTranscriptionButtonComponent
import ChatMessageDateAndStatusNode
import ChatMessageBubbleContentNode
import ChatMessageItemCommon
import ChatMessageInteractiveFileNode
import ChatControllerInteraction

public class ChatMessageFileBubbleContentNode: ChatMessageBubbleContentNode {
    public let interactiveFileNode: ChatMessageInteractiveFileNode
    /// The edge the bubble keeps through the relayout its transcription asks for, set only while that request is made
    /// (`requestRelayoutKeepingTop`).
    private var transcriptionResizeAnchor: ListViewItemResizeAnchor?

    override public var resizeAnchor: ListViewItemResizeAnchor? {
        return self.transcriptionResizeAnchor
    }

    override public func resizeAnchor(updatingTo message: EngineRawMessage) -> ListViewItemResizeAnchor? {
        return self.interactiveFileNode.transcriptionResizeAnchor(updatingTo: message)
    }
    
    override public var visibility: ListViewItemNodeVisibility {
        didSet {
            var wasVisible = false
            if case .visible = oldValue {
                wasVisible = true
            }
            var isVisible = false
            if case .visible = self.visibility {
                isVisible = true
            }
            if wasVisible != isVisible {
                self.interactiveFileNode.visibility = isVisible
            }
        }
    }
    
    required public init() {
        self.interactiveFileNode = ChatMessageInteractiveFileNode()
        
        super.init()
        
        self.addSubnode(self.interactiveFileNode)
        
        self.interactiveFileNode.toggleSelection = { [weak self] value in
            if let strongSelf = self, let item = strongSelf.item {
                item.controllerInteraction.toggleMessagesSelection([item.message.id], value)
            }
        }
        
        self.interactiveFileNode.activateLocalContent = { [weak self] in
            if let strongSelf = self, let item = strongSelf.item {
                // Like a photo or video, a file that opens a preview ignores taps while media is being opened (an
                // image file's gallery waits for its first item), or each of them opens another preview on top.
                // Audio plays in place, so a tap on the next track always counts.
                var playsInPlace = false
                for media in item.message.media {
                    if let file = media as? TelegramMediaFile {
                        playsInPlace = file.isMusic || file.isVoice || file.isInstantVideo
                    } else if let poll = media as? TelegramMediaPoll, let file = poll.attachedMedia as? TelegramMediaFile {
                        playsInPlace = file.isMusic || file.isVoice || file.isInstantVideo
                    }
                }
                if !playsInPlace && item.controllerInteraction.isOpeningMedia {
                    return
                }
                let _ = item.controllerInteraction.openMessage(item.message, OpenMessageParams(mode: .default))
            }
        }
        
        // Only the transcription asks (its tap, its progress, its end).
        self.interactiveFileNode.requestUpdateLayout = { [weak self] _ in
            if let strongSelf = self, let item = strongSelf.item {
                strongSelf.requestRelayoutKeepingTop(item: item)
            }
        }
        
        self.interactiveFileNode.displayImportedTooltip = { [weak self] sourceNode in
            if let strongSelf = self, let item = strongSelf.item {
                let _ = item.controllerInteraction.displayImportedMessageTooltip(sourceNode)
            }
        }
        
        self.interactiveFileNode.dateAndStatusNode.reactionSelected = { [weak self] _, value, sourceView in
            guard let strongSelf = self, let item = strongSelf.item else {
                return
            }
            item.controllerInteraction.updateMessageReaction(item.topMessage, .reaction(value), false, sourceView)
        }
        
        self.interactiveFileNode.dateAndStatusNode.openReactionPreview = { [weak self] gesture, sourceNode, value in
            guard let strongSelf = self, let item = strongSelf.item else {
                gesture?.cancel()
                return
            }
            
            item.controllerInteraction.openMessageReactionContextMenu(item.topMessage, sourceNode, gesture, value)
        }
        
        self.interactiveFileNode.updateIsTextSelectionActive = { [weak self] value in
            self?.updateIsTextSelectionActive?(value)
        }
    }
        
    /// Relayouts the message for its transcription (opened, closed, its first text or its progress shown), keeping the
    /// bubble's top where it is on screen, as a message widget's top anchor does: the chat reads `resizeAnchor` while the
    /// request is made (`ChatHistoryListNodeImpl.requestMessageUpdate`), and its CoreList backend grows the bubble
    /// downward, or at the chat's bottom upward to the screen's top inset and then downward (`keepingEdge`). The text
    /// arriving later keeps it too (`resizeAnchor(updatingTo:)`).
    private func requestRelayoutKeepingTop(item: ChatMessageBubbleContentItem) {
        self.transcriptionResizeAnchor = .top
        let _ = item.controllerInteraction.requestMessageUpdate(item.message.id, false, nil)
        self.transcriptionResizeAnchor = nil
    }
    
    override public func updateSearchTextHighlightState(text: String?, messages: [EngineMessage.Index]?) {
        guard let item = self.item else {
            return
        }
        let currentResultId = item.controllerInteraction.searchCurrentResultId
        self.interactiveFileNode.updateSearchTextHighlightState(
            text: text,
            isResult: messages?.contains(item.message.index) ?? false,
            isCurrentResult: currentResultId == nil || currentResultId == item.message.id
        )
    }

    override public func accessibilityActivate() -> Bool {
        if let item = self.item {
            let _ = item.controllerInteraction.openMessage(item.message, OpenMessageParams(mode: .default))
        }
        return true
    }
    
    required public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override public func bubblelessLiftParts() -> [ChatMessageBubblelessLiftPart] {
        // Without bubbles a file keeps half a block gap above and below it, which the card leaves out.
        if let item = self.item, item.bubbleStyle.isBubbleless {
            return [.block(self.bounds.insetBy(dx: 0.0, dy: chatMessageBubblelessBlockGap * 0.5))]
        }
        return super.bubblelessLiftParts()
    }
    
    override public func asyncLayoutContent() -> (_ item: ChatMessageBubbleContentItem, _ layoutConstants: ChatMessageItemLayoutConstants, _ preparePosition: ChatMessageBubblePreparePosition, _ messageSelection: Bool?, _ constrainedSize: CGSize, _ avatarInset: CGFloat) -> (ChatMessageBubbleContentProperties, CGSize?, CGFloat, (CGSize, ChatMessageBubbleContentPosition) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void))) {
        let interactiveFileLayout = self.interactiveFileNode.asyncLayout()
        
        return { [weak self] item, layoutConstants, preparePosition, selection, constrainedSize, _ in
            var selectedFile: TelegramMediaFile?
            for media in item.message.media {
                if let telegramFile = media as? TelegramMediaFile {
                    selectedFile = telegramFile
                } else if let poll = media as? TelegramMediaPoll, let telegramFile = poll.attachedMedia as? TelegramMediaFile {
                    selectedFile = telegramFile
                }
            }
            if let updatingMedia = item.attributes.updatingMedia, case let .update(media) = updatingMedia.media, let file = media.media as? TelegramMediaFile {
                selectedFile = file
            }
            
            var incoming = item.message.effectivelyIncoming(item.context.account.peerId)
            if let subject = item.associatedData.subject, case let .messageOptions(_, _, info) = subject, case .forward = info {
                incoming = false
            }
            let statusType: ChatMessageDateAndStatusType?
            if case .customChatContents = item.associatedData.subject {
                statusType = nil
            } else if item.message.timestamp == 0 {
                statusType = nil
            } else {
                switch preparePosition {
                case .linear(_, .None), .linear(_, .Neighbour(true, _, _)):
                    if incoming {
                        statusType = item.bubbleStyle.hidesIncomingStatus ? nil : .BubbleIncoming
                    } else {
                        if item.message.flags.contains(.Failed) {
                            statusType = .BubbleOutgoing(.Failed)
                        } else if (item.message.flags.isSending && !item.message.isSentOrAcknowledged) || item.attributes.updatingMedia != nil {
                            statusType = .BubbleOutgoing(.Sending)
                        } else {
                            statusType = .BubbleOutgoing(.Sent(read: item.read))
                        }
                    }
                default:
                    statusType = nil
                }
            }
            
            // Without bubbles a file sits on the page like text: on the text column, keeping half of the block gap above
            // and below it.
            let isBubbleless = item.bubbleStyle == .bubbleless
            var fileInsets = layoutConstants.file.bubbleInsets
            if isBubbleless {
                fileInsets = UIEdgeInsets(top: chatMessageBubblelessBlockGap * 0.5, left: 0.0, bottom: chatMessageBubblelessBlockGap * 0.5, right: 0.0)
            }
            // A voice message's 44pt play button starts 3pt above its 38pt row and hangs 3pt below it, which a bubble's
            // padding absorbs. Without one the block takes the button's extent, so the spacing is measured from it.
            let voiceButtonOverhang: CGFloat = (isBubbleless && selectedFile?.isVoice == true) ? chatMessageBubblelessVoiceButtonOverhang : 0.0
            let voiceRowHeight: CGFloat = 38.0
            
            let automaticDownload = shouldDownloadMediaAutomatically(settings: item.controllerInteraction.automaticMediaDownloadSettings, peerType: item.associatedData.automaticDownloadPeerType, networkType: item.associatedData.automaticDownloadNetworkType, authorPeerId: item.message.author?.id, contactsPeerIds: item.associatedData.contactsPeerIds, media: selectedFile.flatMap(EngineMedia.file))
            
            let (initialWidth, refineLayout) = interactiveFileLayout(ChatMessageInteractiveFileNode.Arguments(
                context: item.context,
                presentationData: item.presentationData,
                customTintColor: nil,
                message: item.message,
                topMessage: item.topMessage,
                associatedData: item.associatedData,
                chatLocation: item.chatLocation,
                attributes: item.attributes,
                isPinned: item.isItemPinned,
                forcedIsEdited: item.isItemEdited,
                file: selectedFile!,
                automaticDownload: automaticDownload,
                incoming: incoming,
                isRecentActions: item.associatedData.isRecentActions,
                forcedResourceStatus: item.associatedData.forcedResourceStatus,
                dateAndStatusType: statusType,
                displayReactions: true,
                messageSelection: item.message.groupingKey != nil ? selection : nil,
                isAttachedContentBlock: false,
                layoutConstants: layoutConstants,
                constrainedSize: CGSize(width: constrainedSize.width - fileInsets.left - fileInsets.right, height: constrainedSize.height),
                controllerInteraction: item.controllerInteraction,
                bubbleStyle: item.bubbleStyle
            ))
            
            let contentProperties = ChatMessageBubbleContentProperties(hidesSimpleAuthorHeader: false, headerSpacing: 0.0, hidesBackground: .never, forceFullCorners: false, forceAlignment: .none)
            
            return (contentProperties, nil, initialWidth + fileInsets.left + fileInsets.right, { [weak self] constrainedSize, position in
                // Under the author header a file starts as far under the name as in a bubble.
                var fileInsets = fileInsets
                var isUnderHeader = false
                if isBubbleless, case let .linear(top, _) = position, case .Neighbour(_, .header, _) = top {
                    isUnderHeader = true
                }
                fileInsets.top = chatMessageBubblelessFileTopInset(baseTop: fileInsets.top, underHeader: isUnderHeader, voiceButtonOverhang: voiceButtonOverhang)
                let (refinedWidth, finishLayout) = refineLayout(CGSize(width: constrainedSize.width - fileInsets.left - fileInsets.right, height: constrainedSize.height))
                
                return (refinedWidth + fileInsets.left + fileInsets.right, { [weak self] boundingWidth in
                    let (fileSize, fileApply) = finishLayout(boundingWidth - fileInsets.left - fileInsets.right)
                    
                    var bottomInset = fileInsets.bottom
                    // Only while nothing (a transcription) follows the row does the button hang past the layout.
                    if !voiceButtonOverhang.isZero {
                        bottomInset += max(0.0, voiceRowHeight + voiceButtonOverhang - fileSize.height)
                    }
                    
                    if !isBubbleless, case let .linear(_, bottom) = position {
                        if case .Neighbour(_, _, .condensed) = bottom {
                            if selectedFile?.isMusic ?? false {
                                bottomInset -= 14.0
                            } else {
                                bottomInset -= 7.0
                            }
                        }
                    }
                    
                    return (CGSize(width: fileSize.width + fileInsets.left + fileInsets.right, height: fileSize.height + fileInsets.top + bottomInset), { [weak self] animation, synchronousLoads, applyInfo in
                        if let strongSelf = self {
                            strongSelf.item = item
                            
                            strongSelf.interactiveFileNode.frame = CGRect(origin: CGPoint(x: fileInsets.left, y: fileInsets.top), size: fileSize)
                            
                            fileApply(synchronousLoads, animation, applyInfo)
                        }
                    })
                })
            })
        }
    }
    
    override public func transitionNode(messageId: EngineMessage.Id, media: EngineRawMedia, adjustRect: Bool) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        if self.item?.message.id == messageId {
            return self.interactiveFileNode.transitionNode(media: media)
        } else {
            return nil
        }
    }
    
    override public func updateHiddenMedia(_ media: [EngineRawMedia]?) -> Bool {
        return self.interactiveFileNode.updateHiddenMedia(media)
    }
    
    override public func animateInsertion(_ currentTimestamp: Double, duration: Double) {
        self.interactiveFileNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
    }
    
    override public func animateAdded(_ currentTimestamp: Double, duration: Double) {
        self.interactiveFileNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
    }
    
    override public func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.interactiveFileNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
    }
    
    override public func willUpdateIsExtractedToContextPreview(_ value: Bool) {
        self.interactiveFileNode.willUpdateIsExtractedToContextPreview(value)
    }
    
    override public func updateIsExtractedToContextPreview(_ value: Bool) {
        self.interactiveFileNode.updateIsExtractedToContextPreview(value)
    }
    
    override public func tapActionAtPoint(_ point: CGPoint, gesture: TapLongTapOrDoubleTapGesture, isEstimating: Bool) -> ChatMessageBubbleContentTapAction {
        if self.interactiveFileNode.dateAndStatusNode.supernode != nil, let _ = self.interactiveFileNode.dateAndStatusNode.hitTest(self.view.convert(point, to: self.interactiveFileNode.dateAndStatusNode.view), with: nil) {
            return ChatMessageBubbleContentTapAction(content: .ignore)
        }
        if self.interactiveFileNode.hasTapAction(at: self.view.convert(point, to: self.interactiveFileNode.view)) {
            return ChatMessageBubbleContentTapAction(content: .ignore)
        }
        return super.tapActionAtPoint(point, gesture: gesture, isEstimating: isEstimating)
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let result = self.interactiveFileNode.hitTest(self.view.convert(point, to: self.interactiveFileNode.view), with: event) {
            return result
        }
        return super.hitTest(point, with: event)
    }
    
    override public func reactionTargetView(value: MessageReaction.Reaction) -> UIView? {
        if !self.interactiveFileNode.dateAndStatusNode.isHidden {
            return self.interactiveFileNode.dateAndStatusNode.reactionView(value: value)
        }
        return nil
    }
    
    override public func messageEffectTargetView() -> UIView? {
        if !self.interactiveFileNode.dateAndStatusNode.isHidden {
            return self.interactiveFileNode.dateAndStatusNode.messageEffectTargetView()
        }
        return nil
    }
}
