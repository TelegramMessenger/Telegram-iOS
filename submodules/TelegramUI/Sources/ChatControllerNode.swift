import Foundation
import CoreList
import UIKit
import AsyncDisplayKit
import Postbox
import SwiftSignalKit
import Display
import SideColumnLayout
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TextFormat
import AccountContext
import TelegramNotices
import TelegramUniversalVideoContent
import ChatInterfaceState
import FastBlur
import ConfettiEffect
import WallpaperBackgroundNode
import GridMessageSelectionNode
import SparseItemGrid
import ChatPresentationInterfaceState
import ChatInputPanelContainer
import PremiumUI
import ChatTitleView
import ChatInputNode
import ChatEntityKeyboardInputNode
import ChatControllerInteraction
import ChatAvatarNavigationNode
import AccessoryPanelNode
import ForwardAccessoryPanelNode
import ChatOverscrollControl
import ChatInputPanelNode
import ChatInputContextPanelNode
import ChatSendMessageActionUI
import TextSelectionNode
import ReplyAccessoryPanelNode
import SuggestPostAccessoryPanelNode
import ChatMessageItemView
import ChatMessageItemCommon
import ChatMessageBubbleItemNode
import ChatMessageSelectionNode
import ManagedDiceAnimationNode
import ChatMessageTransitionNode
import TextFieldComponent
import ChatLoadingNode
import ChatRecentActionsController
import UIKitRuntimeUtils
import ChatInlineSearchResultsListComponent
import ComponentDisplayAdapters
import ComponentFlow
import ChatEmptyNode
import SpaceWarpView
import ChatSideTopicsPanel
import GlassBackgroundComponent
import ChatThemeScreen
import ChatTextInputPanelNode
import ChatInputAccessoryPanel
import ChatMessageTextBubbleContentNode
import ChatMessagePollBubbleContentNode
import HeaderPanelContainerComponent
import MediaPlaybackHeaderPanelComponent
import LiveLocationHeaderPanelComponent
import TranslateHeaderPanelComponent
import AdPanelHeaderPanelComponent
import MessageFeeHeaderPanelComponent
import LegacyChatHeaderPanelComponent
import ChatSearchNavigationContentNode
import GroupCallHeaderPanelComponent
import PresentationDataUtils
import TextProcessingScreen
import Pasteboard
import UndoUI
import BrowserUI
import RichTextAttachmentScreen
import RichTextEditorCore
import RichTextEditorUIKit
import RichTextEditorMediaView
import InstantPageUI
import ChatRichTextEditorComposer
import ChatHistoryListViewBackend
import MessageWidget
import ChatCompanion
import CompanionSettingsScreen
import TabBarLayout

final class VideoNavigationControllerDropContentItem: NavigationControllerDropContentItem {
    let itemNode: OverlayMediaItemNode
    
    init(itemNode: OverlayMediaItemNode) {
        self.itemNode = itemNode
    }
}

private final class ChatControllerNodeView: UITracingLayerView, WindowInputAccessoryHeightProvider {
    weak var node: ChatControllerNode?
    var inputAccessoryHeight: (() -> CGFloat)?
    var hitTestImpl: ((CGPoint, UIEvent?) -> UIView?)?
    
    func getWindowInputAccessoryHeight() -> CGFloat {
        return self.inputAccessoryHeight?() ?? 0.0
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let result = self.hitTestImpl?(point, event) {
            return result
        }
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        if let node = self.node {
            if result === node.historyNodeContainer.view {
                if node.historyNode.alpha == 0.0 {
                    return nil
                }
            }
        }
        return result
    }
}

/// A loading placeholder waiting for the loaded rows to be shown (`ChatControllerNode.handOffLoadingPlaceholder`).
private final class PendingLoadingPlaceholderHandOff {
    let node: ChatLoadingPlaceholderNode
    let startTime: Double
    var link: SharedDisplayLinkDriver.Link?
    
    init(node: ChatLoadingPlaceholderNode, startTime: Double) {
        self.node = node
        self.startTime = startTime
    }
}

private final class ScrollContainerNode: ASScrollNode {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if super.hitTest(point, with: event) == self.view {
            return nil
        }
        
        return super.hitTest(point, with: event)
    }
}

private struct ChatControllerNodeDerivedLayoutState {
    var inputContextPanelsFrame: CGRect
    var inputContextPanelsOverMainPanelFrame: CGRect
    var inputNodeHeight: CGFloat?
    var inputNodeAdditionalHeight: CGFloat?
    var upperInputPositionBound: CGFloat?
}

class ChatNodeContainer: ASDisplayNode {
    var contentNode: ASDisplayNode {
        return self
    }
    
    override init() {
        super.init()
    }
}

class HistoryNodeContainer: ASDisplayNode {
    var isSecret: Bool {
        didSet {
            if self.isSecret != oldValue {
                setLayerDisableScreenshots(self.layer, self.isSecret)
            }
        }
    }
    
    var contentNode: ASDisplayNode {
        return self
    }
    
    init(isSecret: Bool) {
        self.isSecret = isSecret
        
        super.init()
        
        if self.isSecret {
            setLayerDisableScreenshots(self.layer, self.isSecret)
        }
    }
}

private final class PendingSwitchToChatLocation {
    let historyNode: ChatHistoryListNodeImpl
    let animationDirection: ChatControllerAnimateInnerChatSwitchDirection?
    
    init(
        historyNode: ChatHistoryListNodeImpl,
        animationDirection: ChatControllerAnimateInnerChatSwitchDirection?
    ) {
        self.historyNode = historyNode
        self.animationDirection = animationDirection
    }
}

class ChatControllerNode: ASDisplayNode, ASScrollViewDelegate {
    let context: AccountContext
    private(set) var chatLocation: ChatLocation
    private var chatLocationContextHolder: Atomic<ChatLocationContextHolder?>
    let controllerInteraction: ChatControllerInteraction
    private weak var controller: ChatControllerImpl?
    
    let navigationBar: NavigationBar?
    let statusBar: StatusBar?
    
    private var backgroundEffectNode: ASDisplayNode?
    private var containerBackgroundNode: ASImageNode?
    private var scrollContainerNode: ScrollContainerNode?
    private var containerNode: ASDisplayNode?
    private var overlayNavigationBar: ChatOverlayNavigationBar?
    private var contextTransitionContainer: UIView?
    
    var overlayTitle: String? {
        didSet {
            self.overlayNavigationBar?.title = self.overlayTitle
        }
    }

    var overlayTitleContent: ChatTitleContent? {
        didSet {
            self.overlayNavigationBar?.titleContent = self.overlayTitleContent
        }
    }

    var overlayTitleActivities: ChatTitleComponent.Activities? {
        didSet {
            self.overlayNavigationBar?.titleActivities = self.overlayTitleActivities
        }
    }
    
    let wrappingNode: SpaceWarpNode
    let contentContainerNode: ChatNodeContainer
    let contentDimNode: ASDisplayNode
    let backgroundNode: WallpaperBackgroundNode
    /// False for a wallpaper its host owns (`ChatExternalWallpaper`, a profile's chat tabs): the chat only reads it
    /// (bubble and service backgrounds, content stats) and never inserts, lays out, retints, fades or animates it.
    private let ownsBackgroundNode: Bool
    var historyNode: ChatHistoryListNodeImpl
    var blurredHistoryNode: ASImageNode?
    let historyNodeContainer: HistoryNodeContainer
    private(set) var loadingNode: ChatLoadingNode
    
    private var isLoadingValue: Bool = false
    private var isLoadingEarlier: Bool = false
    private(set) var loadingPlaceholderNode: ChatLoadingPlaceholderNode?
    private var pendingLoadingPlaceholderHandOff: PendingLoadingPlaceholderHandOff?
    
    var alwaysShowSearchResultsAsList: Bool = false
    var includeSavedPeersInSearchResults: Bool = false
    var showListEmptyResults: Bool = false
    
    private var skippedShowSearchResultsAsListAnimationOnce: Bool = false
    var inlineSearchResults: ComponentView<Empty>?
    private var inlineSearchResultsReadyDisposable: Disposable?
    private var inlineSearchResultsReady: Bool = false
    private var inlineSearchResultsScrollingState: (domain: ChatSearchDomain, query: String, state: ChatInlineSearchResultsListComponent.ScrollingState)?
    
    var isScrollingLockedAtTop: Bool = false
    /// The lock as applied to the history over time, with the chat's own hold (`ScrollChainLockState`).
    private var historyLockState = ScrollChainLockState()

    /// The chat holds its history's scrolling off by itself: a poll's add-option field is focused.
    var historyScrollIsHeld: Bool {
        return self.chatPresentationInterfaceState.focusedPollAddOptionMessageId != nil
    }
    
    private var emptyNode: ChatEmptyNode?
    private(set) var emptyType: ChatHistoryNodeLoadState.EmptyType?
    private var didDisplayEmptyGreeting = false
    private var validEmptyNodeLayout: (CGSize, UIEdgeInsets, CGFloat, CGFloat)?
    var restrictedNode: ChatRecentActionsEmptyNode?
    
    private(set) var validLayout: (ContainerViewLayout, CGFloat)?
    private var visibleAreaInset = UIEdgeInsets()
    private var loadingNodeInsets = UIEdgeInsets()
    private var currentListViewLayout: (size: CGSize, insets: UIEdgeInsets, scrollIndicatorInsets: UIEdgeInsets)?
    
    private(set) var searchNavigationNode: ChatSearchNavigationContentNode?
    
    private var navigationModalFrame: NavigationModalFrame?
    
    let inputPanelContainerNode: ChatInputPanelContainer
    private let inputPanelOverlayNode: SparseNode
    private let inputPanelClippingNode: SparseNode
    let inputPanelBackgroundNode: NavigationBackgroundNode
    
    private var intrinsicInputPanelBackgroundNodeSize: CGSize?
    private var inputPanelBottomBackgroundSeparatorBaseOffset: CGFloat = 0.0
    private var plainInputSeparatorAlpha: CGFloat?
    private var usePlainInputSeparator: Bool
    
    var adPanelMessage: Message? {
        guard let headerPanelsComponentView = self.headerPanelsView?.view as? HeaderPanelContainerComponent.View else {
            return nil
        }
        guard let adPanelView = headerPanelsComponentView.panel(forKey: AnyHashable("ad")) as? AdPanelHeaderPanelComponent.View else {
            return nil
        }
        return adPanelView.message?._asMessage()
    }
    
    private let titleAccessoryPanelContainer: ChatControllerTitlePanelNodeContainer
    private var currentTitleAccessoryPanelNode: ChatTitleAccessoryPanelNode?
    private var currentManagingBotTitlePanelNode: ChatManagingBotTitlePanelNode?
    
    private var floatingTopicsPanelContainer: ChatControllerTitlePanelNodeContainer
    private var floatingTopicsPanel: (view: ComponentView<ChatSidePanelEnvironment>, component: ChatFloatingTopicsPanel)?
    private var headerPanelsView: ComponentView<Empty>?
    private var footerPanelsView: ComponentView<Empty>?
    
    private var topBackgroundEdgeEffectNode: WallpaperEdgeEffectNode?
    private var bottomBackgroundEdgeEffectNode: WallpaperEdgeEffectNode?
    /// Where the bottom fade was lifted to for a recording written out over the input field.
    private var raisedBottomEdgeEffectTop: CGFloat?
    
    private(set) var inputPanelNode: ChatInputPanelNode?
    private weak var currentDismissedInputPanelNode: ChatInputPanelNode?
    private(set) var secondaryInputPanelNode: ChatInputPanelNode?
    private(set) var accessoryPanelNode: AccessoryPanelNode?
    private var inputContextPanelNode: ChatInputContextPanelNode?
    var supportTemplatesPanel: SupportTemplatesChatInputContextPanelNode?
    let inputContextPanelContainer: ChatControllerTitlePanelNodeContainer
    private let inputContextOverTextPanelContainer: ChatControllerTitlePanelNodeContainer
    private var overlayContextPanelNode: ChatInputContextPanelNode?
    
    private(set) var inputNode: ChatInputNode?
    private var disappearingNode: ChatInputNode?
    
    private(set) var textInputPanelNode: ChatTextInputPanelNode?
    
    private var inputMediaNodeData: ChatEntityKeyboardInputNode.InputData?
    private var inputMediaNodeDataPromise = Promise<ChatEntityKeyboardInputNode.InputData>()
    private var didInitializeInputMediaNodeDataPromise: Bool = false
    private var inputMediaNodeDataDisposable: Disposable?
    private var inputMediaNodeStateContext = ChatEntityKeyboardInputNode.StateContext()
        
    let navigateButtons: ChatHistoryNavigationButtons
    /// The chat companion, created on the first layout of an eligible chat (`isCompanionEligible`).
    private(set) var companionView: ChatCompanionView?
    /// The companion's look in this chat (`CompanionSettings`), as the bundle can show it.
    private(set) var companionLook: CompanionLook?
    private var companionSettingsDisposable: Disposable?
    private var companionKey = ""
    var companionIsVisible = false {
        didSet {
            self.companionView?.setIsVisible(self.companionIsVisible)
        }
    }

    /// Off for now (2026-11-19): no chat shows the companion, its Debug Settings switch is hidden and
    /// `CompanionResources.bundle` is not shipped (`submodules/CompanionRenderer/BUILD`). Turning it back on means
    /// all three.
    private static let isCompanionAvailable: Bool = false

    /// The companion lives in private chats with people: no bots, Saved Messages or secret chats.
    private var isCompanionEligible: Bool {
        guard ChatControllerNode.isCompanionAvailable else { return false }
        guard self.context.sharedContext.immediateExperimentalUISettings.chatCompanion else { return false }
        guard case .standard(.default) = self.chatPresentationInterfaceState.mode else { return false }
        guard case let .peer(peerId) = self.chatLocation, peerId.namespace == Namespaces.Peer.CloudUser, peerId != self.context.account.peerId else { return false }
        guard let user = self.chatPresentationInterfaceState.renderedPeer?.peer as? TelegramUser, user.botInfo == nil else { return false }
        // Not with service accounts (notifications, replies, codes) or support.
        guard !isServicePeer(user), !user.flags.contains(.isSupport) else { return false }
        return true
    }

    func companionHandle(_ event: CompanionEvent) {
        self.companionView?.handle(event)
    }

    /// Utyan's look screen, opened by a long press on him; he flies into it and back.
    private func openCompanionSettings() {
        guard let controller = self.controller, let companionView = self.companionView, let look = self.companionLook,
              let screen = CompanionSettingsScreen(context: self.context, initialLook: look, lookKey: self.companionKey, source: companionView) else {
            return
        }
        self.view.endEditing(true)
        controller.push(screen)
    }

    /// Where the composer's caret is, in the companion's coordinates, while the composer is focused.
    private func companionCaretTarget() -> CGPoint? {
        guard let companionView = self.companionView, let textInputPanelNode = self.textInputPanelNode, textInputPanelNode.isFocused else { return nil }
        return textInputPanelNode.currentCaretRect(in: companionView).map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    /// Points the companion's typing looks at the composer's caret and at the header's status line.
    func updateCompanionTypingTargets() {
        guard let companionView = self.companionView else { return }
        companionView.setUserTypingTarget(self.companionCaretTarget())
        // The status line is centred under the title, in the lower part of the title's pill.
        if let titleView = self.controller?.chatTitleView, let pill = titleView.glassPillFrame {
            let status = titleView.convert(pill, to: companionView)
            companionView.setPeerTypingTarget(CGPoint(x: status.midX, y: status.minY + status.height * 0.7))
        } else {
            companionView.setPeerTypingTarget(nil)
        }
    }
    
    private var ignoreUpdateHeight = false
    var supportSendStaysInChat = false
    private var overrideUpdateTextInputHeightTransition: ContainedViewLayoutTransition?
    
    private var animateInAsOverlayCompletion: (() -> Void)?
    private var dismissAsOverlayCompletion: (() -> Void)?
    private var dismissedAsOverlay = false
    private var scheduledAnimateInAsOverlayFromNode: ASDisplayNode?
    private var dismissAsOverlayLayout: ContainerViewLayout?
    
    lazy var hapticFeedback = { HapticFeedback() }()
    private var scrollViewDismissStatus = false
    
    var chatPresentationInterfaceState: ChatPresentationInterfaceState
    var automaticMediaDownloadSettings: MediaAutoDownloadSettings
    
    var interactiveEmojis: InteractiveEmojiConfiguration?
    private var interactiveEmojisDisposable: Disposable?
    
    private let selectedMessagesPromise = Promise<Set<MessageId>?>(nil)
    var selectedMessages: Set<MessageId>? {
        didSet {
            if self.selectedMessages != oldValue {
                self.selectedMessagesPromise.set(.single(self.selectedMessages))
            }
        }
    }
    
    private let updatingMessageMediaPromise = Promise<[MessageId: ChatUpdatingMessageMedia]>([:])
    var updatingMessageMedia: [MessageId: ChatUpdatingMessageMedia] = [:] {
        didSet {
            if self.updatingMessageMedia != oldValue {
                self.updatingMessageMediaPromise.set(.single(self.updatingMessageMedia))
            }
        }
    }
    
    var requestUpdateChatInterfaceState: (ContainedViewLayoutTransition, Bool, (ChatInterfaceState) -> ChatInterfaceState) -> Void = { _, _, _ in }
    var requestUpdateInterfaceState: (ContainedViewLayoutTransition, Bool, (ChatPresentationInterfaceState) -> ChatPresentationInterfaceState) -> Void = { _, _, _ in }
    /// Hands the messages over to be sent: false when the chat refused them, nothing enqueued (slow mode's one message at a
    /// time, a business link's one message, nowhere to send them).
    var sendMessages: ([EnqueueMessage], Bool?, Int32?, Int32?, Bool, Bool, Bool) -> Bool = { _, _, _, _, _, _, _ in return false }
    var displayAttachmentMenu: () -> Void = { }
    var paste: (ChatTextInputPanelPasteData) -> Void = { _ in }
    var updateTypingActivity: (Bool) -> Void = { _ in }
    var dismissUrlPreview: () -> Void = { }
    var setupSendActionOnViewUpdate: (@escaping () -> Void, Int64?) -> Void = { _, _ in }
    var requestLayout: (ContainedViewLayoutTransition) -> Void = { _ in }
    var dismissAsOverlay: () -> Void = { }
    
    var interfaceInteraction: ChatPanelInterfaceInteraction?
        
    private var expandedInputDimNode: ASDisplayNode?
    
    private var dropDimNode: ASDisplayNode?

    var messageTransitionNode: ChatMessageTransitionNodeImpl

    private let presentationContextMarker = ASDisplayNode()
    
    private var containerLayoutAndNavigationBarHeight: (ContainerViewLayout, CGFloat)?
    
    private var scheduledLayoutTransitionRequestId: Int = 0
    private var scheduledLayoutTransitionRequest: (Int, ContainedViewLayoutTransition)?
    
    private var panRecognizer: WindowPanRecognizer?
    private let keyboardGestureRecognizerDelegate = WindowKeyboardGestureRecognizerDelegate()
    private var upperInputPositionBound: CGFloat?
    private var keyboardGestureBeginLocation: CGPoint?
    private var keyboardGestureAccessoryHeight: CGFloat?
    // The entity-keyboard half of `dismissedInputByCurrentGesture` (the system-keyboard half lives on
    // `WindowHost`, because `Window1` owns that gesture). Written only from the WindowPanRecognizer
    // touch-delivery closures below: cleared when a touch sequence begins, set when that sequence's
    // release dismisses the input node.
    private var dismissedInputNodeByCurrentGestureValue = false
    
    private var derivedLayoutState: ChatControllerNodeDerivedLayoutState?
    
    private var loadMoreSearchResultsDisposable: Disposable?
    
    let adMessagesContext: AdMessagesHistoryContext?
    
    private var pendingSwitchToChatLocation: PendingSwitchToChatLocation?
    
    private func updateIsLoading(isLoading: Bool, earlier: Bool, animated: Bool, awaitsRows: Bool = false) {
        var useLoadingPlaceholder = self.chatLocation.peerId?.namespace != Namespaces.Peer.CloudUser && self.chatLocation.peerId?.namespace != Namespaces.Peer.SecretChat
        if case let .replyThread(message) = self.chatLocation, message.peerId == self.context.account.peerId {
            useLoadingPlaceholder = true
        }
        
        // A placeholder still waiting for rows that will not come now (the chat turned out empty).
        if !isLoading, !awaitsRows, let pendingHandOff = self.pendingLoadingPlaceholderHandOff {
            if animated {
                let _ = self.tryHandOffLoadingPlaceholder(pendingHandOff.node, awaitsRows: false, waitedSeconds: 0.0)
            } else {
                self.cancelLoadingPlaceholderHandOff()
                if self.loadingPlaceholderNode === pendingHandOff.node {
                    self.loadingPlaceholderNode = nil
                    pendingHandOff.node.removeFromSupernode()
                    self.backgroundNode.updateIsLooping(false)
                }
            }
        }
        
        let updated = isLoading != self.isLoadingValue || (isLoading && earlier && !self.isLoadingEarlier)
        
        if updated {
            let updatedIsLoading = self.isLoadingValue != isLoading
            self.isLoadingValue = isLoading
            
            let updatedIsEarlier = self.isLoadingEarlier != earlier && !updatedIsLoading
            self.isLoadingEarlier = earlier
            
            if isLoading {
                self.cancelLoadingPlaceholderHandOff()
                if useLoadingPlaceholder {
                    let placeholderState: ChatLoadingPlaceholderState
                    if let current = self.loadingPlaceholderNode {
                        placeholderState = current.isHandingOver ? .handingOver : .shown
                    } else {
                        placeholderState = .none
                    }
                    // A replacement is shown again from the opacity the replaced one had reached (a fade, not a
                    // morph back: its bubbles start from their own layout), over the whole history, since the rows
                    // still on screen are those of the history that is reloading.
                    var replacedPlaceholderOpacity: CGFloat?
                    let action = chatLoadingPlaceholderActionOnLoading(placeholderState)
                    if case .replace = action, let current = self.loadingPlaceholderNode {
                        replacedPlaceholderOpacity = CGFloat(current.layer.presentation()?.opacity ?? 0.0)
                        self.loadingPlaceholderNode = nil
                        current.removeFromSupernode()
                    }
                    
                    let loadingPlaceholderNode: ChatLoadingPlaceholderNode
                    if case .keep = action, let current = self.loadingPlaceholderNode {
                        loadingPlaceholderNode = current
                        
                        if updatedIsEarlier {
                            loadingPlaceholderNode.setup(self.historyNode, updating: true)
                        }
                    } else {
                        loadingPlaceholderNode = ChatLoadingPlaceholderNode(context: self.context, theme: self.chatPresentationInterfaceState.theme, chatWallpaper: self.chatPresentationInterfaceState.chatWallpaper, bubbleCorners: self.chatPresentationInterfaceState.bubbleCorners, backgroundNode: self.backgroundNode)
                        loadingPlaceholderNode.updatePresentationInterfaceState(renderedPeer: self.chatPresentationInterfaceState.renderedPeer.flatMap(EngineRenderedPeer.init), chatLocation: self.chatLocation)
                        if self.ownsBackgroundNode {
                            self.backgroundNode.supernode?.insertSubnode(loadingPlaceholderNode, aboveSubnode: self.backgroundNode)
                        } else {
                            self.contentContainerNode.contentNode.insertSubnode(loadingPlaceholderNode, belowSubnode: self.historyNodeContainer)
                        }
                        
                        self.loadingPlaceholderNode = loadingPlaceholderNode
                     
                        loadingPlaceholderNode.setup(self.historyNode, updating: false, stacksAboveVisibleRows: replacedPlaceholderOpacity == nil || earlier)
                        
                        let contentBounds = self.loadingNode.frame
                        loadingPlaceholderNode.frame = contentBounds
                        if let loadingPlaceholderNode = self.loadingPlaceholderNode, let validLayout = self.validLayout {
                            var isSidebarOpen = false
                            if let floatingTopicsPanel = self.floatingTopicsPanel {
                                isSidebarOpen = floatingTopicsPanel.component.location == .side
                            }
                            loadingPlaceholderNode.updateLayout(size: contentBounds.size, isSidebarOpen: isSidebarOpen, insets: self.loadingNodeInsets, metrics: validLayout.0.metrics, transition: .immediate)
                            loadingPlaceholderNode.update(rect: contentBounds, within: contentBounds.size, transition: .immediate)
                        }
                    }
                    loadingPlaceholderNode.alpha = 1.0
                    loadingPlaceholderNode.isHidden = false
                    if let replacedPlaceholderOpacity {
                        loadingPlaceholderNode.layer.animateAlpha(from: replacedPlaceholderOpacity, to: 1.0, duration: 0.15)
                    }
                } else {
                    self.historyNodeContainer.supernode?.insertSubnode(self.loadingNode, belowSubnode: self.historyNodeContainer)
                    self.loadingNode.isHidden = false
                    self.loadingNode.layer.removeAllAnimations()
                    self.loadingNode.alpha = 1.0
                    if animated {
                        self.loadingNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
                    }
                }
            } else {
                if useLoadingPlaceholder {
                    if let loadingPlaceholderNode = self.loadingPlaceholderNode {
                        if animated {
                            self.handOffLoadingPlaceholder(loadingPlaceholderNode, awaitsRows: awaitsRows)
                        } else {
                            self.cancelLoadingPlaceholderHandOff()
                            self.loadingPlaceholderNode = nil
                            loadingPlaceholderNode.removeFromSupernode()
                            self.backgroundNode.updateIsLooping(false)
                        }
                    }
                } else {
                    self.loadingNode.alpha = 0.0
                    if animated {
                        self.loadingNode.layer.animateScale(from: 1.0, to: 0.1, duration: 0.3, removeOnCompletion: false)
                        self.loadingNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, completion: { [weak self] completed in
                            if let strongSelf = self {
                                strongSelf.loadingNode.layer.removeAllAnimations()
                                if completed {
                                    strongSelf.loadingNode.isHidden = true
                                }
                            }
                        })
                    } else {
                        self.loadingNode.isHidden = true
                    }
                }
            }
        }
    }
    
    /// Hands the loading placeholder over to the history: it morphs into the rows on screen and fades out
    /// (`ChatLoadingPlaceholderNode.animateOut`). Loaded messages can be reported before the list shows their rows; the
    /// placeholder then stays until they are shown (`chatLoadingPlaceholderMayHandOff`), so it is never gone with
    /// nothing in its place (issue #113). Meanwhile the history is held transparent: rows shown before the hand-off
    /// starts would otherwise stand over the placeholder for a frame and then drop to the morph's start.
    private func handOffLoadingPlaceholder(_ loadingPlaceholderNode: ChatLoadingPlaceholderNode, awaitsRows: Bool) {
        self.cancelLoadingPlaceholderHandOff()
        if self.tryHandOffLoadingPlaceholder(loadingPlaceholderNode, awaitsRows: awaitsRows, waitedSeconds: 0.0) {
            return
        }
        let pendingHandOff = PendingLoadingPlaceholderHandOff(node: loadingPlaceholderNode, startTime: CACurrentMediaTime())
        pendingHandOff.link = SharedDisplayLinkDriver.shared.add { [weak self] _ in
            guard let self, let pendingHandOff = self.pendingLoadingPlaceholderHandOff else {
                return
            }
            let _ = self.tryHandOffLoadingPlaceholder(pendingHandOff.node, awaitsRows: true, waitedSeconds: CACurrentMediaTime() - pendingHandOff.startTime)
        }
        self.pendingLoadingPlaceholderHandOff = pendingHandOff
        self.historyNodeContainer.alpha = 0.0
    }
    
    private func cancelLoadingPlaceholderHandOff() {
        if let pendingHandOff = self.pendingLoadingPlaceholderHandOff {
            self.pendingLoadingPlaceholderHandOff = nil
            pendingHandOff.link?.invalidate()
            pendingHandOff.link = nil
            self.historyNodeContainer.alpha = 1.0
        }
    }
    
    /// Returns false while the placeholder has to wait for the rows.
    private func tryHandOffLoadingPlaceholder(_ loadingPlaceholderNode: ChatLoadingPlaceholderNode, awaitsRows: Bool, waitedSeconds: Double) -> Bool {
        guard self.loadingPlaceholderNode === loadingPlaceholderNode else {
            self.cancelLoadingPlaceholderHandOff()
            return true
        }
        if !chatLoadingPlaceholderMayHandOff(awaitsRows: awaitsRows, displayedRowFrames: self.displayedHistoryRowFrames(), historyBounds: self.historyNode.bounds, waitedSeconds: waitedSeconds) {
            return false
        }
        // In the same pass as the morph, which starts the rows from transparent.
        self.cancelLoadingPlaceholderHandOff()
        // The rows draw their content asynchronously; drawn now, the placeholder fades into text rather than blank
        // bubbles.
        self.historyNode.forEachVisibleItemNode { itemNode in
            itemNode.recursivelyEnsureDisplaySynchronously(true)
        }
        self.historyNode.forEachItemHeaderNode { headerNode in
            headerNode.recursivelyEnsureDisplaySynchronously(true)
        }
        loadingPlaceholderNode.animateOut(self.historyNode, completion: { [weak self, weak loadingPlaceholderNode] in
            guard let self, let loadingPlaceholderNode else {
                return
            }
            // Only this placeholder: loading again meanwhile replaced it with a new one.
            loadingPlaceholderNode.removeFromSupernode()
            if self.loadingPlaceholderNode === loadingPlaceholderNode {
                self.loadingPlaceholderNode = nil
            }
        })
        return true
    }
    
    /// The frames, in the history's coordinates, of the history rows that are shown: none while the history or any
    /// node between it and this one is hidden. The hand-off's own hold on the history's transparency does not count.
    private func displayedHistoryRowFrames() -> [CGRect] {
        let heldLayer: CALayer? = self.pendingLoadingPlaceholderHandOff != nil ? self.historyNodeContainer.layer : nil
        func isShown(_ layer: CALayer) -> Bool {
            var current: CALayer? = layer
            while let currentLayer = current {
                if currentLayer.isHidden || (currentLayer !== heldLayer && currentLayer.opacity <= 0.0) {
                    return false
                }
                if currentLayer === self.layer {
                    return true
                }
                current = currentLayer.superlayer
            }
            return false
        }
        
        var frames: [CGRect] = []
        let historyView = self.historyNode.view
        self.historyNode.forEachVisibleItemNode { itemNode in
            if isShown(itemNode.layer) {
                frames.append(itemNode.view.convert(itemNode.bounds, to: historyView))
            }
        }
        return frames
    }
    
    private var lastSendTimestamp = 0.0
    
    private var openStickersBeginWithEmoji: Bool = false
    private var openStickersDisposable: Disposable?
    private var displayVideoUnmuteTipDisposable: Disposable?
    
    private var onLayoutCompletions: [(ContainedViewLayoutTransition) -> Void] = []

    init(context: AccountContext, chatLocation: ChatLocation, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>, subject: ChatControllerSubject?, controllerInteraction: ChatControllerInteraction, chatPresentationInterfaceState: ChatPresentationInterfaceState, automaticMediaDownloadSettings: MediaAutoDownloadSettings, navigationBar: NavigationBar?, statusBar: StatusBar?, backgroundNode: WallpaperBackgroundNode, ownsBackgroundNode: Bool = true, controller: ChatControllerImpl?) {
        self.context = context
        self.chatLocation = chatLocation
        self.chatLocationContextHolder = chatLocationContextHolder
        self.controllerInteraction = controllerInteraction
        self.chatPresentationInterfaceState = chatPresentationInterfaceState
        self.automaticMediaDownloadSettings = automaticMediaDownloadSettings
        self.navigationBar = navigationBar
        self.statusBar = statusBar
        self.controller = controller
        
        self.backgroundNode = backgroundNode
        self.ownsBackgroundNode = ownsBackgroundNode
        if case .standard(.embedded) = chatPresentationInterfaceState.mode {
            // A history embedded in a profile pane (Saved): the wallpaper is decoration there. The chat screen itself is
            // left as it is (its own pass).
            backgroundNode.accessibilityElementsHidden = true
        }
        
        self.wrappingNode = SpaceWarpNodeImpl()
        
        self.contentContainerNode = ChatNodeContainer()
        self.contentDimNode = ASDisplayNode()
        self.contentDimNode.isUserInteractionEnabled = false
        self.contentDimNode.backgroundColor = UIColor(white: 0.0, alpha: 0.2)
        self.contentDimNode.alpha = 0.0
        
        self.titleAccessoryPanelContainer = ChatControllerTitlePanelNodeContainer()
        self.titleAccessoryPanelContainer.clipsToBounds = true
        
        self.floatingTopicsPanelContainer = ChatControllerTitlePanelNodeContainer()
        
        setLayerDisableScreenshots(self.titleAccessoryPanelContainer.layer, chatLocation.peerId?.namespace == Namespaces.Peer.SecretChat)
        
        self.inputContextPanelContainer = ChatControllerTitlePanelNodeContainer()
        self.inputContextOverTextPanelContainer = ChatControllerTitlePanelNodeContainer()
        
        var source: ChatHistoryListSource
        if case let .messageOptions(_, messageIds, info) = subject {
            switch info {
            case let .forward(forward):
                let accountPeerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
                    if let peer {
                        return .single(peer)
                    } else {
                        return .never()
                    }
                }
                |> map { $0._asPeer() }
                let messages = combineLatest(context.account.postbox.messagesAtIds(messageIds), accountPeerSignal, forward.options)
                |> map { messages, accountPeer, options -> ([Message], Int32, Bool) in
                    var messages = messages
                    let forwardedMessageIds = Set(messages.map { $0.id })
                    messages.sort(by: { lhsMessage, rhsMessage in
                        return lhsMessage.index > rhsMessage.index
                    })
                    messages = messages.map { message in
                        var flags = message.flags
                        flags.remove(.Incoming)
                        flags.remove(.IsIncomingMask)
                        
                        var hideNames = options.hideNames
                        if message.id.peerId == accountPeer.id && message.forwardInfo == nil {
                            hideNames = true
                        }
                        
                        var attributes = message.attributes
                        attributes = attributes.filter({ attribute in
                            if attribute is EditedMessageAttribute {
                                return false
                            }
                            if let attribute = attribute as? ReplyMessageAttribute {
                                if attribute.quote != nil {
                                } else {
                                    if !forwardedMessageIds.contains(attribute.messageId) || hideNames {
                                        return false
                                    }
                                }
                            }
                            if attribute is ReplyMarkupMessageAttribute {
                                return false
                            }
                            if attribute is ReplyThreadMessageAttribute {
                                return false
                            }
                            if attribute is ViewCountMessageAttribute {
                                return false
                            }
                            if attribute is ForwardCountMessageAttribute {
                                return false
                            }
                            if attribute is ReactionsMessageAttribute {
                                return false
                            }
                            return true
                        })

                        var messageText = message.text
                        // widget-sandbox v0.2: a widget is previewed as the copy the forward makes (no queries, no chat
                        // state), as its local echo shows it.
                        var messageMedia = message.media.map { media -> Media in
                            return (media as? TelegramMediaWidget)?.forwardedCopy() ?? media
                        }
                        // Dice and widgets keep their sender under "hide sender names": the server keeps the header
                        // (widget-sandbox v0.2, tgw-format.md).
                        var keepsSender = false
                        
                        if hideNames || options.hideCaptions {
                            for media in message.media {
                                if options.hideCaptions {
                                    if media is TelegramMediaImage || media is TelegramMediaFile {
                                        messageText = ""
                                        break
                                    }
                                }
                                if let poll = media as? TelegramMediaPoll {
                                    var updatedMedia = message.media.filter { !($0 is TelegramMediaPoll) }
                                    updatedMedia.append(TelegramMediaPoll(pollId: poll.pollId, publicity: poll.publicity, kind: poll.kind, text: poll.text, textEntities: poll.textEntities, options: poll.options, correctAnswers: poll.correctAnswers, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: poll.pollHash))
                                    messageMedia = updatedMedia
                                }
                                if media is TelegramMediaDice || media is TelegramMediaWidget {
                                    keepsSender = true
                                }
                            }
                        }

                        let ephemeralParams = ephemeralForwardParams(message)
                        if ephemeralParams != nil {
                            if message.id.namespace == Namespaces.Message.EphemeralLocal || (hideNames && !keepsSender) {
                                attributes.removeAll(where: { $0 is InlineBotMessageAttribute })
                            } else if let inlineBotPeerId = ephemeralParams?.inlineBotPeerId, !attributes.contains(where: { $0 is InlineBotMessageAttribute }) {
                                attributes.append(InlineBotMessageAttribute(peerId: inlineBotPeerId, title: nil))
                            }
                        }
                        
                        var forwardInfo: MessageForwardInfo?
                        if let ephemeralParams {
                            forwardInfo = MessageForwardInfo(author: ephemeralParams.authorId.flatMap { message.peers[$0] }, source: ephemeralParams.sourceId.flatMap { message.peers[$0] }, sourceMessageId: nil, date: message.timestamp, authorSignature: nil, psaType: nil, flags: [])
                        } else if let existingForwardInfo = message.forwardInfo {
                            forwardInfo = MessageForwardInfo(author: existingForwardInfo.author, source: existingForwardInfo.source, sourceMessageId: nil, date: existingForwardInfo.date, authorSignature: existingForwardInfo.authorSignature, psaType: nil, flags: [])
                        } else {
                            forwardInfo = MessageForwardInfo(author: message.author, source: nil, sourceMessageId: nil, date: message.timestamp, authorSignature: nil, psaType: nil, flags: [])
                        }
                        if hideNames && !keepsSender {
                            forwardInfo = nil
                        }
                        
                        return message.withUpdatedFlags(flags).withUpdatedText(messageText).withUpdatedMedia(messageMedia).withUpdatedTimestamp(Int32(context.account.network.context.globalTime())).withUpdatedAttributes(attributes).withUpdatedAuthor(accountPeer).withUpdatedForwardInfo(forwardInfo)
                    }
                    
                    return (messages, Int32(messages.count), false)
                }
                source = .custom(messages: messages, messageId: MessageId(peerId: PeerId(0), namespace: 0, id: 0), quote: nil, isSavedMusic: false, canReorder: false, richMessageId: nil, loadMore: nil)
            case let .reply(reply):
                let replyAccountPeerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
                    if let peer {
                        return .single(peer)
                    } else {
                        return .never()
                    }
                }
                |> map { $0._asPeer() }
                let messages = combineLatest(context.account.postbox.messagesAtIds(messageIds), replyAccountPeerSignal)
                |> map { messages, accountPeer -> ([Message], Int32, Bool) in
                    var messages = messages
                    messages.sort(by: { lhsMessage, rhsMessage in
                        return lhsMessage.timestamp > rhsMessage.timestamp
                    })
                    messages = messages.map { message in
                        return message
                    }
                    
                    return (messages, Int32(messages.count), false)
                }
                source = .custom(messages: messages, messageId: messageIds.first ?? MessageId(peerId: PeerId(0), namespace: 0, id: 0), quote: reply.quote.flatMap { quote in ChatHistoryListSource.Quote(text: quote.text, offset: quote.offset) }, isSavedMusic: false, canReorder: false, richMessageId: nil, loadMore: nil)
            case let .link(link):
                let messages = link.options
                |> mapToSignal { options -> Signal<(ChatControllerSubject.LinkOptions, Peer, Message?, [StoryId: CodableEntry]), NoError> in
                    let stories: Signal<[StoryId: CodableEntry], NoError>
                    if case let .Loaded(content) = options.webpage.content, let story = content.story {
                        stories = context.account.postbox.transaction { transaction -> [StoryId: CodableEntry] in
                            var result: [StoryId: CodableEntry] = [:]
                            if let storyValue = transaction.getStory(id: story.storyId) {
                                result[story.storyId] = storyValue
                            }
                            return result
                        }
                    } else {
                        stories = .single([:])
                    }
                    
                    let linkAccountPeerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                    |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
                        if let peer {
                            return .single(peer)
                        } else {
                            return .never()
                        }
                    }
                    |> map { $0._asPeer() }
                    if let replyMessageId = options.replyMessageId {
                        return combineLatest(
                            context.account.postbox.messagesAtIds([replyMessageId]),
                            linkAccountPeerSignal,
                            stories
                        )
                        |> map { messages, peer, stories -> (ChatControllerSubject.LinkOptions, Peer, Message?, [StoryId: CodableEntry]) in
                            return (options, peer, messages.first, stories)
                        }
                    } else {
                        return combineLatest(
                            linkAccountPeerSignal,
                            stories
                        )
                        |> map { peer, stories -> (ChatControllerSubject.LinkOptions, Peer, Message?, [StoryId: CodableEntry]) in
                            return (options, peer, nil, stories)
                        }
                    }
                }
                |> map { options, accountPeer, replyMessage, stories -> ([Message], Int32, Bool) in
                    var peers = SimpleDictionary<PeerId, Peer>()
                    peers[accountPeer.id] = accountPeer
                    
                    let author: Peer
                    if link.isCentered {
                        author = TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(0)), accessHash: nil, firstName: "FirstName", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: .preset(.blue), backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                    } else {
                        author = accountPeer
                    }
                    
                    var associatedMessages = SimpleDictionary<MessageId, Message>()
                    
                    var media: [Media] = []
                    if case let .Loaded(content) = options.webpage.content {
                        media.append(TelegramMediaWebpage(webpageId: options.webpage.webpageId, content: .Loaded(content)))
                    }
                    
                    let associatedStories: [StoryId: CodableEntry] = stories
                    
                    var attributes: [MessageAttribute] = []
                    
                    attributes.append(TextEntitiesMessageAttribute(entities: options.messageEntities))
                    attributes.append(WebpagePreviewMessageAttribute(leadingPreview: !options.linkBelowText, forceLargeMedia: options.largeMedia, isManuallyAdded: true, isSafe: false))
                    
                    if let replyMessage {
                        associatedMessages[replyMessage.id] = replyMessage
                        
                        var mappedQuote: EngineMessageReplyQuote?
                        if let quote = options.replyQuote {
                            mappedQuote = EngineMessageReplyQuote(text: quote, offset: nil, entities: [], media: nil)
                        }
                        
                        attributes.append(ReplyMessageAttribute(messageId: replyMessage.id, threadMessageId: nil, quote: mappedQuote, isQuote: mappedQuote != nil, innerSubject: nil))
                    }
                    
                    let message = Message(
                        stableId: 1,
                        stableVersion: 1,
                        id: MessageId(peerId: accountPeer.id, namespace: 0, id: 1),
                        globallyUniqueId: nil,
                        groupingKey: nil,
                        groupInfo: nil,
                        threadId: nil,
                        timestamp: Int32(Date().timeIntervalSince1970),
                        flags: [],
                        tags: [],
                        globalTags: [],
                        localTags: [],
                        customTags: [],
                        forwardInfo: nil,
                        author: author,
                        text: options.messageText,
                        attributes: attributes,
                        media: media,
                        peers: peers,
                        associatedMessages: associatedMessages,
                        associatedMessageIds: [],
                        associatedMedia: [:],
                        associatedThreadInfo: nil,
                        associatedStories: associatedStories
                    )
                    
                    return ([message], 1, false)
                }
                source = .custom(messages: messages, messageId: MessageId(peerId: PeerId(0), namespace: 0, id: 0), quote: nil, isSavedMusic: false, canReorder: false, richMessageId: nil, loadMore: nil)
            }
        } else if case .customChatContents = chatLocation {
            if case let .customChatContents(customChatContents) = subject {
                source = .customView(historyView: customChatContents.historyView)
            } else {
                source = .custom(messages: .single(([], 0, false)), messageId: nil, quote: nil, isSavedMusic: false, canReorder: false, richMessageId: nil, loadMore: nil)
            }
        } else {
            source = .default
        }
        
        var historyNodeRotated = true
        var isChatPreview = false
        switch chatPresentationInterfaceState.mode {
        case let .standard(standardMode):
            if case .embedded(true) = standardMode {
                // A profile tab's embedded chat (Saved, Polls): top-down, on CoreList's backend so it joins the page's
                // scroll chain (`historyForcesCoreListBackend`).
                historyNodeRotated = false
            } else if case .previewing = standardMode {
                isChatPreview = true
            }
        default:
            break
        }
        
        self.controllerInteraction.chatIsRotated = historyNodeRotated
        
        var displayAdPeer: PeerId?
        var tag: MessageTags?
        if !isChatPreview {
            switch subject {
            case let .tag(tagValue):
                tag = tagValue
            case .none, .message:
                if case let .peer(peerId) = chatLocation {
                    displayAdPeer = peerId
                }
            default:
                break
            }
        }
        if let displayAdPeer {
            self.adMessagesContext = context.engine.messages.adMessages(peerId: displayAdPeer, activateManually: true)
        } else {
            self.adMessagesContext = nil
        }

        var getMessageTransitionNode: (() -> ChatMessageTransitionNodeImpl?)?
        self.historyNode = ChatHistoryListNodeImpl(context: context, updatedPresentationData: controller?.updatedPresentationData ?? (context.sharedContext.currentPresentationData.with({ $0 }), context.sharedContext.presentationData), chatLocation: chatLocation, chatLocationContextHolder: chatLocationContextHolder, adMessagesContext: self.adMessagesContext, tag: tag.flatMap { .tag($0) }, source: source, subject: subject, controllerInteraction: controllerInteraction, selectedMessages: self.selectedMessagesPromise.get(), rotated: historyNodeRotated, forcesCoreListBackend: ChatControllerNode.historyForcesCoreListBackend(chatPresentationInterfaceState.mode), isChatPreview: isChatPreview, messageTransitionNode: {
            return getMessageTransitionNode?()
        })

        self.historyNodeContainer = HistoryNodeContainer(isSecret: chatLocation.peerId?.namespace == Namespaces.Peer.SecretChat)
        
        self.historyNodeContainer.contentNode.addSubnode(self.historyNode)

        var getContentAreaInScreenSpaceImpl: (() -> CGRect)?
        var onTransitionEventImpl: ((ContainedViewLayoutTransition) -> Void)?
        self.messageTransitionNode = ChatMessageTransitionNodeImpl(listNode: self.historyNode, animationParameters: context.sharedContext.immediateExperimentalUISettings.springSendAnimation ? .spring : .bezier, getContentAreaInScreenSpace: {
            return getContentAreaInScreenSpaceImpl?() ?? CGRect()
        }, onTransitionEvent: { transition in
            onTransitionEventImpl?(transition)
        })
        
        self.loadingNode = ChatLoadingNode(context: context, theme: self.chatPresentationInterfaceState.theme, chatWallpaper: self.chatPresentationInterfaceState.chatWallpaper, bubbleCorners: self.chatPresentationInterfaceState.bubbleCorners)
                
        self.inputPanelContainerNode = ChatInputPanelContainer()
        self.inputPanelOverlayNode = SparseNode()
        self.inputPanelClippingNode = SparseNode()
        
        if case let .color(color) = self.chatPresentationInterfaceState.chatWallpaper, UIColor(rgb: color).isEqual(self.chatPresentationInterfaceState.theme.chat.inputPanel.panelBackgroundColorNoWallpaper) {
            self.inputPanelBackgroundNode = NavigationBackgroundNode(color: .clear)
            self.usePlainInputSeparator = true
        } else {
            self.inputPanelBackgroundNode = NavigationBackgroundNode(color: .clear)
            self.usePlainInputSeparator = false
            self.plainInputSeparatorAlpha = nil
        }
        self.inputPanelBackgroundNode.isUserInteractionEnabled = false
        
        self.navigateButtons = ChatHistoryNavigationButtons(theme: self.chatPresentationInterfaceState.theme, strings: self.chatPresentationInterfaceState.strings, preferClearGlass: self.chatPresentationInterfaceState.preferredGlassType == .clear, dateTimeFormat: self.chatPresentationInterfaceState.dateTimeFormat, backgroundNode: self.backgroundNode, isChatRotated: historyNodeRotated)
        
        super.init()

        getContentAreaInScreenSpaceImpl = { [weak self] in
            guard let strongSelf = self else {
                return CGRect()
            }

            return strongSelf.sendTransitionContentAreaInScreenSpace()
        }

        onTransitionEventImpl = { [weak self] transition in
            guard let strongSelf = self else {
                return
            }
            if (strongSelf.context.sharedContext.currentPresentationData.with({ $0 })).reduceMotion {
                return
            }
            if strongSelf.context.sharedContext.energyUsageSettings.fullTranslucency {
                if strongSelf.ownsBackgroundNode {
                    strongSelf.backgroundNode.animateEvent(transition: transition, extendAnimation: false)
                }
            }
        }

        getMessageTransitionNode = { [weak self] in
            return self?.messageTransitionNode
        }
        
        self.controller?.presentationContext.topLevelSubview = { [weak self] in
            guard let strongSelf = self else {
                return nil
            }
            return strongSelf.presentationContextMarker.view
        }
        
        self.setViewBlock({
            return ChatControllerNodeView()
        })
        
        (self.view as? ChatControllerNodeView)?.node = self
        
        (self.view as? ChatControllerNodeView)?.inputAccessoryHeight = { [weak self] in
            if let strongSelf = self {
                return strongSelf.getWindowInputAccessoryHeight()
            } else {
                return 0.0
            }
        }
        
        (self.view as? ChatControllerNodeView)?.hitTestImpl = { [weak self] point, event in
            return self?.hitTest(point, with: event)
        }
        
        assert(Queue.mainQueue().isCurrent())
        
        self.setupHistoryNode()
        
        self.interactiveEmojisDisposable = (self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.appConfiguration))
        |> map { preferencesView -> InteractiveEmojiConfiguration in
            let appConfiguration: AppConfiguration = preferencesView?.get(AppConfiguration.self) ?? .defaultValue
            return InteractiveEmojiConfiguration.with(appConfiguration: appConfiguration)
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] emojis in
            if let strongSelf = self {
                strongSelf.interactiveEmojis = emojis
            }
        })
    
        self.addSubnode(self.wrappingNode)
        self.wrappingNode.contentNode.addSubnode(self.contentContainerNode)
        // VoiceOver: this container holds the history, the navigation bar and its accessory panels, which all start at
        // the top of the screen, so ASDK's frame-sorted collector reads the navigation bar after the history. Keep
        // UIKit's own order here until the chat screen gets its own VoiceOver pass.
        self.contentContainerNode.accessibilityUsesViewElements = true
        if self.ownsBackgroundNode {
            self.contentContainerNode.contentNode.addSubnode(self.backgroundNode)
        }
        self.contentContainerNode.contentNode.addSubnode(self.historyNodeContainer)
        
        self.contentContainerNode.contentNode.addSubnode(self.messageTransitionNode)
        
        self.contentContainerNode.contentNode.addSubnode(self.floatingTopicsPanelContainer)
        
        if let navigationBar = self.navigationBar {
            self.contentContainerNode.contentNode.addSubnode(navigationBar)
        }
        self.updateNavigationBarPassthroughTouches()
        
        self.inputPanelContainerNode.expansionUpdated = { [weak self] transition in
            guard let strongSelf = self else {
                return
            }

            if transition.isAnimated {
                strongSelf.scheduleLayoutTransitionRequest(transition)
            } else {
                strongSelf.requestLayout(transition)
            }
        }
        
        self.wrappingNode.contentNode.addSubnode(self.inputContextPanelContainer)
        self.wrappingNode.contentNode.addSubnode(self.inputPanelContainerNode)
        self.wrappingNode.contentNode.addSubnode(self.inputContextOverTextPanelContainer)
        
        self.inputPanelContainerNode.addSubnode(self.inputPanelClippingNode)
        self.inputPanelContainerNode.addSubnode(self.inputPanelOverlayNode)
        self.inputPanelClippingNode.addSubnode(self.inputPanelBackgroundNode)
        
        self.wrappingNode.contentNode.addSubnode(self.messageTransitionNode.overlayContainerNode)

        self.contentContainerNode.contentNode.addSubnode(self.navigateButtons)
        self.wrappingNode.contentNode.addSubnode(self.presentationContextMarker)
        self.contentContainerNode.contentNode.addSubnode(self.contentDimNode)
        
        self.navigationBar?.additionalContentNode.addSubnode(self.titleAccessoryPanelContainer)

        // The companion's look is stored per chat; a change reaches the chat's duck at once.
        let companionKey = CompanionSettings.key(accountPeerId: context.account.peerId.id._internalGetInt64Value(), peerId: chatLocation.peerId?.id._internalGetInt64Value() ?? 0)
        self.companionKey = companionKey
        self.companionSettingsDisposable = (context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.companionSettings])
            |> map { sharedData -> CompanionSettings in
                return sharedData.entries[ApplicationSpecificSharedDataKeys.companionSettings]?.get(CompanionSettings.self) ?? .defaultSettings
            }
            |> distinctUntilChanged
            |> deliverOnMainQueue).startStrict(next: { [weak self] settings in
                guard let self, let catalog = CompanionLookCatalog.bundled() else { return }
                let stored = settings.look(for: companionKey)
                let look = catalog.resolve(figure: stored.figure, hair: stored.hair)
                self.companionLook = look
                self.companionView?.setLook(look)
            })
        
        self.textInputPanelNode = ChatTextInputPanelNode(context: context, presentationInterfaceState: chatPresentationInterfaceState, presentationContext: ChatPresentationContext(context: context, backgroundNode: backgroundNode), presentController: { [weak self] controller in
            self?.interfaceInteraction?.presentController(controller, nil)
        })
        self.textInputPanelNode?.mediaItemViewFactory = { items, existing in
            // In-place update: reuse the existing container (surviving photo/video cells keep their bound fetch,
            // no re-flash) across add-more / delete-one; else build a fresh one.
            if let view = existing as? MediaItemNodeView {
                view.updateResolvedItems(items)
                return view
            }
            // Theme an audio row to the composer's accent/text scheme (same `chat.inputPanel.*` sources the
            // editor's text/quote/table use); ignored for image/map media.
            let theme = context.sharedContext.currentPresentationData.with { $0 }.theme
            let audioColors = InstantPageAudioColorOverride(
                control: theme.chat.inputPanel.panelControlAccentColor,
                controlForeground: theme.chat.inputPanel.actionControlForegroundColor,
                title: theme.chat.inputPanel.primaryTextColor,
                description: theme.chat.inputPanel.secondaryTextColor
            )
            return MediaItemNodeView(context: context, items: items, audioColorOverride: audioColors, cornerRadius: 4.0, showsControls: false)
        }
        self.textInputPanelNode?.formulaRenderer = chatInputFormulaRenderResult
        if let data = self.context.currentAppConfiguration.with({ $0 }).data, let value = data["ios_disable_ai_chat"] as? Double, value == 1.0 {
        } else if let peerId = self.chatPresentationInterfaceState.chatLocation.peerId, peerId.namespace != Namespaces.Peer.SecretChat {
            self.textInputPanelNode?.isAIEnabled = true
        }
        self.textInputPanelNode?.textInputAccessoryPanel = textInputAccessoryPanel
        self.textInputPanelNode?.textInputContextPanel = textInputContextPanel
        self.textInputPanelNode?.storedInputLanguage = chatPresentationInterfaceState.interfaceState.inputLanguage
        self.textInputPanelNode?.updateHeight = { [weak self] animated in
            if let strongSelf = self, let _ = strongSelf.inputPanelNode as? ChatTextInputPanelNode, !strongSelf.ignoreUpdateHeight {
                if strongSelf.scheduledLayoutTransitionRequest == nil {
                    let transition: ContainedViewLayoutTransition
                    if !animated {
                        transition = .immediate
                    } else if let overrideUpdateTextInputHeightTransition = strongSelf.overrideUpdateTextInputHeightTransition {
                        transition = overrideUpdateTextInputHeightTransition
                    } else {
                        transition = .animated(duration: 0.1, curve: .easeInOut)
                    }
                    strongSelf.scheduleLayoutTransitionRequest(transition)
                }
            }
        }
        
        self.textInputPanelNode?.sendMessage = { [weak self] in
            if let self, let controller = self.controller {
                if case .scheduledMessages = self.chatPresentationInterfaceState.subject, self.chatPresentationInterfaceState.editMessageState == nil {
                    self.controllerInteraction.scheduleCurrentMessage(nil)
                } else {
                    let handleSupportSwitch = !self.supportSendStaysInChat
                    self.maybeSendEphemeralMessage { [weak self] in
                        guard let self else {
                            return
                        }
                        if let _ = self.chatPresentationInterfaceState.sendPaidMessageStars {
                            var count: Int32
                            if let forwardedCount = self.chatPresentationInterfaceState.interfaceState.forwardMessageIds?.count, forwardedCount > 0 {
                                count = Int32(forwardedCount)
                                if !self.chatPresentationInterfaceState.interfaceState.effectiveInputState.isEmpty {
                                    count += 1
                                }
                            } else {
                                count = Int32(ceil(CGFloat(self.chatPresentationInterfaceState.interfaceState.effectiveInputState.inputText.length) / 4096.0))
                            }
                            controller.presentPaidMessageAlertIfNeeded(count: count, completion: { [weak self] postpone in
                                self?.sendCurrentMessage(postpone: postpone, handleSupportSwitch: handleSupportSwitch)
                            })
                        } else {
                            self.sendCurrentMessage(handleSupportSwitch: handleSupportSwitch)
                        }
                    }
                }
            }
        }
        
        self.textInputPanelNode?.paste = { [weak self] data in
            self?.paste(data)
        }
        self.textInputPanelNode?.pastedMarkdownParser = { context, text in
            return chatInputContentFromPastedMarkdown(context: context, plainText: text, entityExpressibleOptions: [])
        }
        self.textInputPanelNode?.displayAttachmentMenu = { [weak self] in
            self?.displayAttachmentMenu()
        }
        self.textInputPanelNode?.updateActivity = { [weak self] in
            self?.updateTypingActivity(true)
        }
        self.textInputPanelNode?.toggleExpandMediaInput = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.inputPanelContainerNode.toggleIfEnabled()
        }
        
        self.textInputPanelNode?.dismissInput = { [weak self] in
            self?.dismissInput()
        }
        
        self.textInputPanelNode?.switchToTextInputIfNeeded = { [weak self] in
            guard let strongSelf = self, let interfaceInteraction = strongSelf.interfaceInteraction else {
                return
            }
            
            if let inputNode = strongSelf.inputNode as? ChatEntityKeyboardInputNode, !inputNode.canSwitchToTextInputAutomatically {
                return
            }
            
            interfaceInteraction.updateInputModeAndDismissedButtonKeyboardMessageId({ state in
                switch state.inputMode {
                case .media:
                    return (.text, state.keyboardButtonsMessage?.id)
                default:
                    return (state.inputMode, state.keyboardButtonsMessage?.id)
                }
            })
        }
        
        self.inputMediaNodeDataDisposable = (self.inputMediaNodeDataPromise.get()
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let strongSelf = self else {
                return
            }
            strongSelf.inputMediaNodeData = value
        })
    }
    
    deinit {
        self.companionSettingsDisposable?.dispose()
        self.interactiveEmojisDisposable?.dispose()
        self.openStickersDisposable?.dispose()
        self.displayVideoUnmuteTipDisposable?.dispose()
        self.inputMediaNodeDataDisposable?.dispose()
        self.inlineSearchResultsReadyDisposable?.dispose()
        self.loadMoreSearchResultsDisposable?.dispose()
    }
    
    override func didLoad() {
        super.didLoad()
        
        let recognizer = WindowPanRecognizer(target: nil, action: nil)
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        recognizer.delegate = self.keyboardGestureRecognizerDelegate
        recognizer.began = { [weak self] point in
            guard let strongSelf = self else {
                return
            }
            strongSelf.panGestureBegan(location: point)
        }
        recognizer.moved = { [weak self] point in
            guard let strongSelf = self else {
                return
            }
            strongSelf.panGestureMoved(location: point)
        }
        recognizer.ended = { [weak self] point, velocity in
            guard let strongSelf = self else {
                return
            }
            strongSelf.panGestureEnded(location: point, velocity: velocity)
        }
        self.panRecognizer = recognizer
        self.view.addGestureRecognizer(recognizer)
        // While a message widget's control is held, a finger anywhere else in the chat does nothing until it lifts.
        self.view.addGestureRecognizer(MessageWidgetChatLockRecognizer())
        
        self.view.disablesInteractiveTransitionGestureRecognizerNow = { [weak self] in
            guard let strongSelf = self else {
                return false
            }
            // With the side list open a right swipe closes the list, not the chat.
            if strongSelf.sideListOffset > 0.0 {
                return true
            }
            if let _ = strongSelf.chatPresentationInterfaceState.inputTextPanelState.mediaRecordingState {
                return true
            }
            var hasChatThemeScreen = false
            strongSelf.controller?.window?.forEachController { c in
                if c is ChatThemeScreen {
                    hasChatThemeScreen = true
                }
            }
            if hasChatThemeScreen {
                return true
            }
            
            return false
        }
    }
    
    private func updateIsEmpty(_ emptyType: ChatHistoryNodeLoadState.EmptyType?, wasLoading: Bool, animated: Bool) {
        self.emptyType = emptyType
        if let emptyType = emptyType, self.emptyNode == nil {
            let emptyNode = ChatEmptyNode(context: self.context, interaction: self.interfaceInteraction)
            emptyNode.isHidden = self.restrictedNode != nil
            self.emptyNode = emptyNode
            
            if let inlineSearchResultsView = self.inlineSearchResults?.view {
                self.contentContainerNode.contentNode.view.insertSubview(emptyNode.view, belowSubview: inlineSearchResultsView)
            } else {
                self.contentContainerNode.contentNode.insertSubnode(emptyNode, aboveSubnode: self.historyNodeContainer)
            }
            
            if let (size, insets, leftInset, rightInset) = self.validEmptyNodeLayout {
                let mappedType: ChatEmptyNode.Subject.EmptyType
                switch emptyType {
                case .generic:
                    mappedType = .generic
                case .joined:
                    mappedType = .joined
                case .clearedHistory:
                    mappedType = .clearedHistory
                case .topic:
                    mappedType = .topic
                case .botInfo:
                    mappedType = .botInfo
                }
                emptyNode.updateLayout(interfaceState: self.chatPresentationInterfaceState, subject: .emptyChat(mappedType), loadingNode: wasLoading && self.loadingNode.supernode != nil ? self.loadingNode : nil, backgroundNode: self.backgroundNode, size: size, insets: insets, leftInset: leftInset, rightInset: rightInset, transition: .immediate)
                emptyNode.frame = CGRect(origin: CGPoint(), size: size)
            }
            if animated {
                emptyNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            }
        } else if let emptyNode = self.emptyNode {
            self.emptyNode = nil
            if animated {
                emptyNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak emptyNode] _ in
                    emptyNode?.removeFromSupernode()
                })
            } else {
                emptyNode.removeFromSupernode()
            }
        }
    }
    
    private var isInFocus: Bool = false
    func inFocusUpdated(isInFocus: Bool) {
        self.isInFocus = isInFocus
        self.historyNode.isCoveredByAnotherScreen = !isInFocus
        
        if let inputNode = self.inputNode as? ChatEntityKeyboardInputNode {
            inputNode.simulateUpdateLayout(isVisible: isInFocus)
        }
    }
    
    func preferredContentSizeForLayout(_ layout: ContainerViewLayout) -> CGSize? {
        var height = self.historyNode.contentHeight
        height += 3.0
        height = min(height, layout.size.height)
        return CGSize(width: layout.size.width, height: height)
    }
    
    /// How far the chat is moved left for the side list (`ChatSideListPanelNode`); the panel itself is the controller's.
    private(set) var sideListOffset: CGFloat = 0.0

    /// Dims the chat while the side list is out (the strip of it left on screen).
    private var sideListDimNode: ASDisplayNode?

    func updateSideListOffset(_ offset: CGFloat, dimAlpha: CGFloat, transition: ContainedViewLayoutTransition, completion: (() -> Void)? = nil) {
        self.sideListOffset = offset
        guard let (layout, _) = self.validLayout else {
            completion?()
            return
        }
        if dimAlpha > 0.0 || self.sideListDimNode != nil {
            let dimNode: ASDisplayNode
            if let current = self.sideListDimNode {
                dimNode = current
            } else {
                dimNode = ASDisplayNode()
                dimNode.backgroundColor = .black
                dimNode.alpha = 0.0
                dimNode.isUserInteractionEnabled = false
                self.sideListDimNode = dimNode
            }
            // Over everything of the chat, panels it inserted later included; inside the card, so it keeps its corners.
            if dimNode.supernode !== self.wrappingNode.contentNode || self.wrappingNode.contentNode.subnodes?.last !== dimNode {
                self.wrappingNode.contentNode.addSubnode(dimNode)
            }
            dimNode.frame = CGRect(origin: CGPoint(), size: layout.size)
            transition.updateAlpha(node: dimNode, alpha: dimAlpha, completion: { [weak self, weak dimNode] _ in
                guard let self, let dimNode, self.sideListOffset == 0.0, self.sideListDimNode === dimNode else {
                    return
                }
                self.sideListDimNode = nil
                dimNode.removeFromSupernode()
            })
        }
        // Moved aside, the chat is a card: its right corners take the screen's radius over the list's background.
        if offset > 0.0 {
            self.wrappingNode.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            self.wrappingNode.clipsToBounds = true
            transition.updateCornerRadius(node: self.wrappingNode, cornerRadius: layout.deviceMetrics.screenCornerRadius)
        } else {
            transition.updateCornerRadius(node: self.wrappingNode, cornerRadius: 0.0, completion: { [weak self] _ in
                guard let self, self.sideListOffset == 0.0 else {
                    return
                }
                self.wrappingNode.clipsToBounds = false
            })
        }
        transition.updateFrame(node: self.wrappingNode, frame: CGRect(origin: CGPoint(x: -offset, y: 0.0), size: layout.size), completion: { _ in
            completion?()
        })
    }

    /// Stops the side list's slide where it is (`updateSideListOffset` follows at the on-screen offset).
    func removeSideListAnimations() {
        for layer in [self.wrappingNode.layer, self.sideListDimNode?.layer].compactMap({ $0 }) {
            layer.removeAnimation(forKey: "position")
            layer.removeAnimation(forKey: "bounds")
            layer.removeAnimation(forKey: "cornerRadius")
            layer.removeAnimation(forKey: "opacity")
        }
    }

    func forceUpdateWarpContents() {
        guard let (layout, _) = self.validLayout else {
            return
        }
        self.wrappingNode.update(size: layout.size, cornerRadius: layout.deviceMetrics.screenCornerRadius, transition: .immediate)
    }
    
    func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition protoTransition: ContainedViewLayoutTransition, listViewTransaction: (ListViewUpdateSizeAndInsets, CGFloat, Bool, @escaping () -> Void) -> Void, updateExtraNavigationBarBackgroundHeight: (CGFloat, CGFloat, ContainedViewLayoutTransition) -> Void) {
        let transition: ContainedViewLayoutTransition
        if let _ = self.scheduledAnimateInAsOverlayFromNode {
            transition = .immediate
        } else {
            transition = protoTransition
        }
        
        transition.updateFrame(node: self.wrappingNode, frame: CGRect(origin: CGPoint(x: -self.sideListOffset, y: 0.0), size: layout.size))
        self.wrappingNode.update(size: layout.size, cornerRadius: layout.deviceMetrics.screenCornerRadius, transition: ComponentTransition(transition))
        
        if let statusBar = self.statusBar {
            switch self.chatPresentationInterfaceState.mode {
            case .standard:
                if self.inputPanelContainerNode.expansionFraction > 0.3 {
                    statusBar.updateStatusBarStyle(.White, animated: true)
                } else {
                    let statusBarStyle: StatusBarStyle
                    if let contentStats = self.backgroundNode.contentStats {
                        if contentStats.isDark {
                            statusBarStyle = .White
                        } else {
                            statusBarStyle = .Black
                        }
                    } else {
                        statusBarStyle = self.chatPresentationInterfaceState.theme.rootController.statusBarStyle.style
                    }
                    
                    statusBar.updateStatusBarStyle(statusBarStyle, animated: true)
                }
                self.controller?.deferScreenEdgeGestures = []
            case .overlay:
                self.controller?.deferScreenEdgeGestures = [.top]
            case .inline:
                statusBar.statusBarStyle = .Ignore
            }
        }
        
        let isSecret = self.chatPresentationInterfaceState.copyProtectionEnabled || self.chatLocation.peerId?.namespace == Namespaces.Peer.SecretChat || self.chatLocation.peerId?.isVerificationCodes == true
        if self.historyNodeContainer.isSecret != isSecret {
            #if DEBUG
            self.historyNodeContainer.isSecret = false
            #else
            self.historyNodeContainer.isSecret = isSecret
            #endif
            setLayerDisableScreenshots(self.titleAccessoryPanelContainer.layer, isSecret)
        }

        var previousListBottomInset: CGFloat?
        if !self.historyNode.frame.isEmpty {
            previousListBottomInset = self.historyNode.insets.top
        }

        self.messageTransitionNode.frame = CGRect(origin: CGPoint(), size: layout.size)
        self.contentContainerNode.frame = CGRect(origin: CGPoint(), size: layout.size)
        
        let isOverlay: Bool
        switch self.chatPresentationInterfaceState.mode {
        case .overlay:
            isOverlay = true
        default:
            isOverlay = false
        }
        
        let visibleRootModalDismissProgress: CGFloat
        if isOverlay {
            visibleRootModalDismissProgress = 1.0
        } else {
            visibleRootModalDismissProgress = 1.0 - self.inputPanelContainerNode.expansionFraction
        }
        if !isOverlay && self.inputPanelContainerNode.expansionFraction != 0.0 {
            let navigationModalFrame: NavigationModalFrame
            var animateFromFraction: CGFloat?
            if let current = self.navigationModalFrame {
                navigationModalFrame = current
            } else {
                animateFromFraction = 1.0
                navigationModalFrame = NavigationModalFrame()
                self.navigationModalFrame = navigationModalFrame
                self.wrappingNode.contentNode.insertSubnode(navigationModalFrame, aboveSubnode: self.contentContainerNode)
            }
            if transition.isAnimated, let animateFromFraction = animateFromFraction, animateFromFraction != 1.0 - self.inputPanelContainerNode.expansionFraction {
                navigationModalFrame.update(layout: layout, transition: .immediate)
                navigationModalFrame.updateDismissal(transition: .immediate, progress: animateFromFraction, additionalProgress: 0.0, completion: {})
            }
            navigationModalFrame.update(layout: layout, transition: transition)
            navigationModalFrame.updateDismissal(transition: transition, progress: 1.0 - self.inputPanelContainerNode.expansionFraction, additionalProgress: 0.0, completion: {})
            
            self.inputPanelClippingNode.clipsToBounds = false
            transition.updateCornerRadius(node: self.inputPanelClippingNode, cornerRadius: self.inputPanelContainerNode.expansionFraction * 10.0)
        } else {
            if let navigationModalFrame = self.navigationModalFrame {
                self.navigationModalFrame = nil
                navigationModalFrame.updateDismissal(transition: transition, progress: 1.0, additionalProgress: 0.0, completion: { [weak navigationModalFrame] in
                    navigationModalFrame?.removeFromSupernode()
                })
            }
            self.inputPanelClippingNode.clipsToBounds = false
            transition.updateCornerRadius(node: self.inputPanelClippingNode, cornerRadius: 0.0, completion: { [weak self] completed in
                guard let strongSelf = self, completed else {
                    return
                }
                //strongSelf.inputPanelClippingNode.clipsToBounds = false
                let _ = strongSelf
                let _ = completed
            })
        }
        
        transition.updateAlpha(node: self.contentDimNode, alpha: self.inputPanelContainerNode.expansionFraction)
        
        var topInset: CGFloat = 0.0
        if let statusBarHeight = layout.statusBarHeight {
            topInset += statusBarHeight
        }
        
        let maxScale: CGFloat
        let maxOffset: CGFloat
        maxScale = (layout.size.width - 16.0 * 2.0) / layout.size.width
        maxOffset = (topInset - (layout.size.height - layout.size.height * maxScale) / 2.0)
        
        let scale = 1.0 * visibleRootModalDismissProgress + (1.0 - visibleRootModalDismissProgress) * maxScale
        let offset = (1.0 - visibleRootModalDismissProgress) * maxOffset
        transition.updateSublayerTransformScaleAndOffset(node: self.contentContainerNode, scale: scale, offset: CGPoint(x: 0.0, y: offset), beginWithCurrentState: true)
        
        if let navigationModalFrame = self.navigationModalFrame {
            navigationModalFrame.update(layout: layout, transition: transition)
        }
        
        self.scheduledLayoutTransitionRequest = nil
        if case .overlay = self.chatPresentationInterfaceState.mode {
            if self.backgroundEffectNode == nil {
                let backgroundEffectNode = ASDisplayNode()
                backgroundEffectNode.backgroundColor = self.chatPresentationInterfaceState.theme.chatList.backgroundColor.withAlphaComponent(0.8)
                self.wrappingNode.contentNode.insertSubnode(backgroundEffectNode, at: 0)
                self.backgroundEffectNode = backgroundEffectNode
                backgroundEffectNode.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.backgroundEffectTap(_:))))
            }
            if self.scrollContainerNode == nil {
                let scrollContainerNode = ScrollContainerNode()
                scrollContainerNode.view.delaysContentTouches = false
                scrollContainerNode.view.delegate = self.wrappedScrollViewDelegate
                scrollContainerNode.view.alwaysBounceVertical = true
                if #available(iOSApplicationExtension 11.0, iOS 11.0, *) {
                    scrollContainerNode.view.contentInsetAdjustmentBehavior = .never
                }
                self.wrappingNode.contentNode.insertSubnode(scrollContainerNode, aboveSubnode: self.backgroundEffectNode!)
                self.scrollContainerNode = scrollContainerNode
            }
            if self.containerBackgroundNode == nil {
                let containerBackgroundNode = ASImageNode()
                containerBackgroundNode.displaysAsynchronously = false
                containerBackgroundNode.displayWithoutProcessing = true
                containerBackgroundNode.image = PresentationResourcesRootController.inAppNotificationBackground(self.chatPresentationInterfaceState.theme)
                self.scrollContainerNode?.addSubnode(containerBackgroundNode)
                self.containerBackgroundNode = containerBackgroundNode
            }
            if self.containerNode == nil {
                let containerNode = ASDisplayNode()
                containerNode.clipsToBounds = true
                containerNode.cornerRadius = 26.0
                if self.ownsBackgroundNode {
                    containerNode.addSubnode(self.backgroundNode)
                }
                containerNode.addSubnode(self.historyNodeContainer)
                self.contentContainerNode.isHidden = true
                if let restrictedNode = self.restrictedNode {
                    containerNode.addSubnode(restrictedNode)
                }
                self.containerNode = containerNode
                self.scrollContainerNode?.addSubnode(containerNode)
                self.navigationBar?.isHidden = true
            }
            if self.overlayNavigationBar == nil {
                let overlayNavigationBar = ChatOverlayNavigationBar(context: self.context, theme: self.chatPresentationInterfaceState.theme, strings: self.chatPresentationInterfaceState.strings, dateTimeFormat: self.chatPresentationInterfaceState.dateTimeFormat, nameDisplayOrder: self.chatPresentationInterfaceState.nameDisplayOrder, tapped: { [weak self] in
                    if let strongSelf = self {
                        strongSelf.dismissAsOverlay()
                        if case let .peer(id) = strongSelf.chatPresentationInterfaceState.chatLocation {
                            strongSelf.interfaceInteraction?.navigateToChat(id)
                        }
                    }
                }, close: { [weak self] in
                    self?.dismissAsOverlay()
                })
                overlayNavigationBar.title = self.overlayTitle
                overlayNavigationBar.titleContent = self.overlayTitleContent
                overlayNavigationBar.titleActivities = self.overlayTitleActivities
                self.overlayNavigationBar = overlayNavigationBar
                self.containerNode?.addSubnode(overlayNavigationBar)
            }
        } else {
            if let backgroundEffectNode = self.backgroundEffectNode {
                backgroundEffectNode.removeFromSupernode()
                self.backgroundEffectNode = nil
            }
            if let scrollContainerNode = self.scrollContainerNode {
                scrollContainerNode.removeFromSupernode()
                self.scrollContainerNode = nil
            }
            if let containerNode = self.containerNode {
                self.containerNode = nil
                containerNode.removeFromSupernode()
                if self.ownsBackgroundNode {
                    self.contentContainerNode.contentNode.insertSubnode(self.backgroundNode, at: 0)
                    self.contentContainerNode.contentNode.insertSubnode(self.historyNodeContainer, aboveSubnode: self.backgroundNode)
                } else {
                    self.contentContainerNode.contentNode.insertSubnode(self.historyNodeContainer, at: 0)
                }
                if let restrictedNode = self.restrictedNode {
                    self.contentContainerNode.contentNode.insertSubnode(restrictedNode, aboveSubnode: self.historyNodeContainer)
                }
                self.navigationBar?.isHidden = false
            }
            if let overlayNavigationBar = self.overlayNavigationBar {
                overlayNavigationBar.removeFromSupernode()
                self.overlayNavigationBar = nil
            }
        }
        
        var dismissedInputByDragging = false
        if let (validLayout, _) = self.validLayout {
            var wasDraggingKeyboard = false
            if validLayout.inputHeight != nil && validLayout.inputHeightIsInteractivellyChanging {
                wasDraggingKeyboard = true
            }
            var wasDraggingInputNode = false
            if let derivedLayoutState = self.derivedLayoutState, let inputNodeHeight = derivedLayoutState.inputNodeHeight, !inputNodeHeight.isZero, let upperInputPositionBound = derivedLayoutState.upperInputPositionBound {
                let normalizedHeight = max(0.0, layout.size.height - upperInputPositionBound)
                if normalizedHeight < inputNodeHeight {
                    wasDraggingInputNode = true
                }
            }
            if wasDraggingKeyboard || wasDraggingInputNode {
                var isDraggingKeyboard = wasDraggingKeyboard
                if layout.inputHeight == 0.0 && validLayout.inputHeightIsInteractivellyChanging && !layout.inputHeightIsInteractivellyChanging {
                    isDraggingKeyboard = false
                }
                var isDraggingInputNode = false
                if self.upperInputPositionBound != nil {
                    isDraggingInputNode = true
                }
                if !isDraggingKeyboard && !isDraggingInputNode {
                    dismissedInputByDragging = true
                }
            }
        }
        
        self.validLayout = (layout, navigationBarHeight)
        
        let cleanInsets = layout.intrinsicInsets
        
        var previousInputHeight: CGFloat = 0.0
        if let (previousLayout, _) = self.containerLayoutAndNavigationBarHeight {
            previousInputHeight = previousLayout.insets(options: [.input]).bottom
        }
        if let inputNode = self.inputNode {
            previousInputHeight = inputNode.bounds.size.height
        }
        var previousInputPanelOrigin = CGPoint(x: 0.0, y: layout.size.height - previousInputHeight)
        if let inputPanelNode = self.inputPanelNode {
            previousInputPanelOrigin.y -= inputPanelNode.bounds.size.height
        }
        if let secondaryInputPanelNode = self.secondaryInputPanelNode {
            previousInputPanelOrigin.y -= 8.0
            previousInputPanelOrigin.y -= secondaryInputPanelNode.bounds.size.height
        }
        self.containerLayoutAndNavigationBarHeight = (layout, navigationBarHeight)
        
        var headerPanels: [HeaderPanelContainerComponent.Panel] = []
        var footerPanels: [HeaderPanelContainerComponent.Panel] = []
        let hideTopPanels = self.controller?.hideTopPanels ?? false
        
        if !hideTopPanels, self.chatPresentationInterfaceState.search == nil, let headerTopicsPanel = headerTopicsPanelForChatPresentationInterfaceState(self.chatPresentationInterfaceState, context: self.context, controllerInteraction: self.controllerInteraction, interfaceInteraction: self.interfaceInteraction, force: false, sideListActive: chatSideListKindForChatPresentationInterfaceState(self.chatPresentationInterfaceState, context: self.context) != nil) {
            let panel = HeaderPanelContainerComponent.Panel(
                key: "topics",
                orderIndex: 0,
                component: headerTopicsPanel
            )
            if self.chatPresentationInterfaceState.persistentData.topicListPanelLocation == .top {
                headerPanels.append(panel)
            } else {
                footerPanels.append(panel)
            }
        }
        if !hideTopPanels, self.chatPresentationInterfaceState.search == nil, let mediaPlayback = self.controller?.globalControlPanelsContextState?.mediaPlayback {
            if let playlistLocation = mediaPlayback.playlistLocation as? PeerMessagesPlaylistLocation, case let .custom(_, _, _, _, hidePanel) = playlistLocation, hidePanel {
                
            } else {
                headerPanels.append(HeaderPanelContainerComponent.Panel(
                    key: "media",
                    orderIndex: 1,
                    component: AnyComponent(MediaPlaybackHeaderPanelComponent(
                        context: self.context,
                        theme: self.chatPresentationInterfaceState.theme,
                        strings: self.chatPresentationInterfaceState.strings,
                        data: mediaPlayback,
                        controller: { [weak self] in
                            return self?.controller
                        },
                        shouldPerformAction: { [weak self] action in
                            guard let controller = self?.controller else {
                                action()
                                return
                            }
                            let _ = controller.presentVoiceMessageDiscardAlert(action: action)
                        }
                    )))
                )
            }
        }
        if !hideTopPanels, self.chatPresentationInterfaceState.search == nil, let liveLocation = self.controller?.globalControlPanelsContextState?.liveLocation {
            headerPanels.append(HeaderPanelContainerComponent.Panel(
                key: "liveLocation",
                orderIndex: 2,
                component: AnyComponent(LiveLocationHeaderPanelComponent(
                    context: self.context,
                    theme: self.chatPresentationInterfaceState.theme,
                    strings: self.chatPresentationInterfaceState.strings,
                    data: liveLocation,
                    controller: { [weak self] in
                        return self?.controller
                    }
                )))
            )
        }
        if !hideTopPanels, self.chatPresentationInterfaceState.search == nil, let groupCall = self.controller?.globalControlPanelsContextState?.groupCall {
            headerPanels.append(HeaderPanelContainerComponent.Panel(
                key: "groupCall",
                orderIndex: 3,
                component: AnyComponent(GroupCallHeaderPanelComponent(
                    context: self.context,
                    theme: self.chatPresentationInterfaceState.theme,
                    strings: self.chatPresentationInterfaceState.strings,
                    data: groupCall,
                    onTapAction: { [weak self] in
                        guard let self, let groupCall = self.controller?.globalControlPanelsContextState?.groupCall else {
                            return
                        }
                        self.controller?.joinGroupCall(
                            peerId: groupCall.peerId,
                            invite: nil,
                            activeCall: EngineGroupCallDescription(
                                id: groupCall.info.id,
                                accessHash: groupCall.info.accessHash,
                                title: groupCall.info.title,
                                scheduleTimestamp: groupCall.info.scheduleTimestamp,
                                subscribedToScheduled: groupCall.info.subscribedToScheduled,
                                isStream: groupCall.info.isStream
                            )
                        )
                    },
                    onNotifyScheduledTapAction: { [weak self] in
                        guard let self, let controller = self.controller, let groupCall = self.controller?.globalControlPanelsContextState?.groupCall else {
                            return
                        }
                        if groupCall.info.scheduleTimestamp != nil && !groupCall.info.subscribedToScheduled {
                            let _ = self.context.engine.calls.toggleScheduledGroupCallSubscription(peerId: groupCall.peerId, reference: .id(id: groupCall.info.id, accessHash: groupCall.info.accessHash), subscribe: true).startStandalone()
                            
                            controller.controllerInteraction?.displayUndo(
                                .universal(
                                    animation: "anim_set_notification",
                                    scale: 0.06,
                                    colors: [
                                        "Middle.Group 1.Fill 1": UIColor.white,
                                        "Top.Group 1.Fill 1": UIColor.white,
                                        "Bottom.Group 1.Fill 1": UIColor.white,
                                        "EXAMPLE.Group 1.Fill 1": UIColor.white,
                                        "Line.Group 1.Stroke 1": UIColor.white
                                    ],
                                    title: nil,
                                    text: controller.presentationData.strings.Chat_ToastSubscribedToScheduledLiveStream_Text,
                                    customUndoText: nil,
                                    timeout: nil
                                )
                            )
                        }
                    }
                )))
            )
        }
        
        var hasTranslationPanel = false
        if !hideTopPanels, let _ = self.chatPresentationInterfaceState.translationState, self.emptyType == nil {
            if case .overlay = self.chatPresentationInterfaceState.mode {
            } else if self.chatPresentationInterfaceState.renderedPeer?.peer?.restrictionText(platform: "ios", contentSettings: self.context.currentContentSettings.with { $0 }) != nil {
            } else if self.chatPresentationInterfaceState.search != nil {
            } else {
                hasTranslationPanel = true
            }
        }
        
        var displayAdPanel = false
        if !hideTopPanels, let _ = self.chatPresentationInterfaceState.adMessage {
            if let chatHistoryState = self.chatPresentationInterfaceState.chatHistoryState, case .loaded(false, _) = chatHistoryState {
                if let user = chatPresentationInterfaceState.renderedPeer?.peer as? TelegramUser, user.botInfo != nil && !self.chatPresentationInterfaceState.peerIsBlocked && self.chatPresentationInterfaceState.hasAtLeast3Messages {
                    displayAdPanel = true
                }
            }
        }
        if displayAdPanel, let adMessage = self.chatPresentationInterfaceState.adMessage {
            headerPanels.append(HeaderPanelContainerComponent.Panel(
                key: "ad",
                orderIndex: 2,
                component: AnyComponent(AdPanelHeaderPanelComponent(
                    context: self.context,
                    theme: self.chatPresentationInterfaceState.theme,
                    strings: self.chatPresentationInterfaceState.strings,
                    info: AdPanelHeaderPanelComponent.Info(
                        message: EngineMessage(adMessage)
                    ),
                    action: { [weak self] message in
                        guard let self else {
                            return
                        }
                        self.controllerInteraction.activateAdAction(message.id, nil, false, false)
                    },
                    contextAction: { [weak self] message, sourceNode, gesture in
                        guard let self else {
                            return
                        }
                        self.controllerInteraction.adContextAction(message._asMessage(), sourceNode, gesture)
                    },
                    close: { [weak self] in
                        guard let self, let adMessage = self.chatPresentationInterfaceState.adMessage else {
                            return
                        }
                        if self.context.isPremium, let adAttribute = adMessage.adAttribute {
                            self.controllerInteraction.removeAd(adAttribute.opaqueId)
                        } else {
                            self.controllerInteraction.openNoAdsDemo()
                        }
                    }
                )))
            )
        }
        
        var titleAccessoryPanelNode: ChatTitleAccessoryPanelNode?
        if !hideTopPanels {
            titleAccessoryPanelNode = titlePanelForChatPresentationInterfaceState(self.chatPresentationInterfaceState, context: self.context, currentPanel: self.currentTitleAccessoryPanelNode, controllerInteraction: self.controllerInteraction, interfaceInteraction: self.interfaceInteraction, force: false)
        }
        
        // The container lays panels out in append order (`orderIndex` only takes part in `Panel ==`),
        // so appending the bot bar before the title accessory panel is what puts it above the pinned bar.
        if !hideTopPanels, let managingBotPanelNode = managingBotTitlePanelForChatPresentationInterfaceState(self.chatPresentationInterfaceState, context: self.context, displayedTitlePanel: titleAccessoryPanelNode, currentPanel: self.currentManagingBotTitlePanelNode, interfaceInteraction: self.interfaceInteraction) {
            self.currentManagingBotTitlePanelNode = managingBotPanelNode
            headerPanels.append(HeaderPanelContainerComponent.Panel(
                key: "managingBot",
                orderIndex: 3,
                component: AnyComponent(LegacyChatHeaderPanelComponent(
                    panelNode: managingBotPanelNode,
                    interfaceState: self.chatPresentationInterfaceState
                )))
            )
        } else {
            self.currentManagingBotTitlePanelNode = nil
        }
        
        if let titleAccessoryPanelNode {
            self.currentTitleAccessoryPanelNode = titleAccessoryPanelNode
            let panelKey = "\(type(of: titleAccessoryPanelNode))"
            headerPanels.append(HeaderPanelContainerComponent.Panel(
                key: panelKey,
                orderIndex: 3,
                component: AnyComponent(LegacyChatHeaderPanelComponent(
                    panelNode: titleAccessoryPanelNode,
                    interfaceState: self.chatPresentationInterfaceState
                )))
            )
        } else {
            self.currentTitleAccessoryPanelNode = nil
        }
        
        var displayFeePanel: (value: Int64, peer: EnginePeer)?
        if !hideTopPanels, let chatHistoryState = self.chatPresentationInterfaceState.chatHistoryState, case .loaded(false, _) = chatHistoryState {
            if let user = self.chatPresentationInterfaceState.renderedPeer?.peer as? TelegramUser, user.botInfo == nil {
                if !self.chatPresentationInterfaceState.peerIsBlocked, let paidMessageStars = self.chatPresentationInterfaceState.contactStatus?.peerStatusSettings?.paidMessageStars, paidMessageStars.value > 0 {
                    displayFeePanel = (paidMessageStars.value, .user(user))
                }
            } else if let removePaidMessageFeeData = self.chatPresentationInterfaceState.removePaidMessageFeeData {
                displayFeePanel = (removePaidMessageFeeData.amount.value, removePaidMessageFeeData.peer)
            }
        }
        if let displayFeePanel {
            headerPanels.append(HeaderPanelContainerComponent.Panel(
                key: "fee",
                orderIndex: 4,
                component: AnyComponent(MessageFeeHeaderPanelComponent(
                    context: self.context,
                    theme: self.chatPresentationInterfaceState.theme,
                    strings: self.chatPresentationInterfaceState.strings,
                    info: MessageFeeHeaderPanelComponent.Info(
                        value: displayFeePanel.value,
                        peer: displayFeePanel.peer
                    ),
                    removeFee: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.controllerInteraction.openMessageFeeException()
                    },
                )))
            )
        }
        
        if !hideTopPanels, hasTranslationPanel, let translationState = self.chatPresentationInterfaceState.translationState {
            headerPanels.append(HeaderPanelContainerComponent.Panel(
                key: "translate",
                orderIndex: 5,
                component: AnyComponent(TranslateHeaderPanelComponent(
                    context: self.context,
                    theme: self.chatPresentationInterfaceState.theme,
                    strings: self.chatPresentationInterfaceState.strings,
                    info: TranslateHeaderPanelComponent.Info(
                        isPremium: self.chatPresentationInterfaceState.isPremium,
                        isActive: translationState.isEnabled,
                        fromLang: translationState.fromLang,
                        toLang: translationState.toLang,
                        peer: (self.chatPresentationInterfaceState.renderedPeer?.chatMainPeer).flatMap(EnginePeer.init)
                    ),
                    close: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.interfaceInteraction?.hideTranslationPanel()
                    },
                    toggle: { [weak self] in
                        guard let self, let translationState = self.chatPresentationInterfaceState.translationState else {
                            return
                        }
                        self.interfaceInteraction?.toggleTranslation(translationState.isEnabled ? .original : .translated)
                    },
                    changeLanguage: { [weak self] code in
                        guard let self else {
                            return
                        }
                        self.interfaceInteraction?.changeTranslationLanguage(code)
                    },
                    addDoNotTranslateLanguage: { [weak self] code in
                        guard let self else {
                            return
                        }
                        self.interfaceInteraction?.addDoNotTranslateLanguage(code)
                    },
                    controller: { [weak self] in
                        return self?.controller
                    }
                )))
            )
        }
        
        var floatingTopicsPanelInsets = UIEdgeInsets()
        
        var headerPanelsSize: CGSize?
        if !headerPanels.isEmpty {
            let headerPanelsView: ComponentView<Empty>
            var headerPanelsTransition = ComponentTransition(transition)
            if let current = self.headerPanelsView {
                headerPanelsView = current
            } else {
                headerPanelsTransition = headerPanelsTransition.withAnimation(.none)
                headerPanelsView = ComponentView()
                self.headerPanelsView = headerPanelsView
            }
            let headerPanelsSizeValue = headerPanelsView.update(
                transition: headerPanelsTransition,
                component: AnyComponent(HeaderPanelContainerComponent(
                    theme: self.chatPresentationInterfaceState.theme,
                    preferClearGlass: self.chatPresentationInterfaceState.preferredGlassType == .clear,
                    tabs: nil,
                    panels: headerPanels
                )),
                environment: {},
                containerSize: CGSize(width: layout.size.width - layout.safeInsets.left - layout.safeInsets.right, height: layout.size.height)
            )
            headerPanelsSize = headerPanelsSizeValue
            floatingTopicsPanelInsets.top += headerPanelsSizeValue.height
        } else if let headerPanelsView = self.headerPanelsView {
            self.headerPanelsView = nil
            if let headerPanelsComponentView = headerPanelsView.view {
                transition.updateTransformScale(layer: headerPanelsComponentView.layer, scale: 0.001)
                transition.updateAlpha(layer: headerPanelsComponentView.layer, alpha: 0.0, completion: { [weak headerPanelsComponentView] _ in
                    headerPanelsComponentView?.removeFromSuperview()
                })
            }
        }
        
        var dismissedFloatingTopicsPanel: (view: ComponentView<ChatSidePanelEnvironment>, component: ChatFloatingTopicsPanel)?
        var immediatelyLayoutFloatingTopicsNodeAndAnimateAppearance = false
        var didChangeFloatingTopicsPanel = false
        
        if let floatingTopicsPanelComponent = floatingTopicsPanelForChatPresentationInterfaceState(self.chatPresentationInterfaceState, context: self.context, controllerInteraction: self.controllerInteraction, interfaceInteraction: self.interfaceInteraction, force: false, sideListActive: chatSideListKindForChatPresentationInterfaceState(self.chatPresentationInterfaceState, context: self.context) != nil) {
            if self.floatingTopicsPanel == nil {
                self.floatingTopicsPanel = (ComponentView(), floatingTopicsPanelComponent)
                immediatelyLayoutFloatingTopicsNodeAndAnimateAppearance = true
                didChangeFloatingTopicsPanel = true
            } else {
                if self.floatingTopicsPanel?.component.location != floatingTopicsPanelComponent.location {
                    didChangeFloatingTopicsPanel = true
                }
                self.floatingTopicsPanel?.component = floatingTopicsPanelComponent
            }
            
            switch floatingTopicsPanelComponent.location {
            case .side:
                floatingTopicsPanelInsets.left += 72.0 + 10.0 + 10.0
            case .top, .bottom:
                floatingTopicsPanelInsets.top += 40.0 + 10.0
            }
        } else if let floatingTopicsPanel = self.floatingTopicsPanel {
            self.floatingTopicsPanel = nil
            dismissedFloatingTopicsPanel = floatingTopicsPanel
        }
        
        if floatingTopicsPanelInsets.top != 0.0 {
            floatingTopicsPanelInsets.top += 8.0
        }
        
        var isSidebarOpen = false
        if let floatingTopicsPanel = self.floatingTopicsPanel {
            isSidebarOpen = floatingTopicsPanel.component.location == .side
        }
        self.controllerInteraction.isSidePanelOpen = isSidebarOpen
        
        var inputPanelNodeBaseHeight: CGFloat = 0.0
        if let inputPanelNode = self.inputPanelNode {
            inputPanelNodeBaseHeight += inputPanelNode.minimalHeight(interfaceState: self.chatPresentationInterfaceState, metrics: layout.metrics)
        }
        if let secondaryInputPanelNode = self.secondaryInputPanelNode {
            inputPanelNodeBaseHeight += 8.0
            inputPanelNodeBaseHeight += secondaryInputPanelNode.minimalHeight(interfaceState: self.chatPresentationInterfaceState, metrics: layout.metrics)
        }
        
        let previewing: Bool
        if case .standard(.previewing) = self.chatPresentationInterfaceState.mode {
            previewing = true
        } else {
            previewing = false
        }
        
        let inputNodeForState = inputNodeForChatPresentationIntefaceState(self.chatPresentationInterfaceState, context: self.context, currentNode: self.inputNode, interfaceInteraction: self.interfaceInteraction, controllerInteraction: self.controllerInteraction, inputPanelNode: self.inputPanelNode, makeMediaInputNode: {
            return self.makeMediaInputNode()
        })
        
        // The gap between the bottom inset and the bottom panels.
        let inputPanelsInset: CGFloat = 8.0
        // The bottom inset with neither a keyboard nor an input node, the least the panels sit above.
        var restingBottomInset = cleanInsets.bottom
        // iPad: the bottom panels' row (a panel's default height, 40pt) rests centred on the tab bar in the master
        // pane beside the chat, while there is one (not beside a pushed master screen, such as a forum's topics).
        if case .tablet = layout.deviceMetrics.type, case .regular = layout.metrics.widthClass, layout.isBesideBottomTabBar, case .standard(.default) = self.chatPresentationInterfaceState.mode {
            restingBottomInset += tabBarAlignedRowBottomInsetOffset(bottomInset: restingBottomInset, rowSpacing: inputPanelsInset, rowHeight: 40.0)
        }
        var insets: UIEdgeInsets
        var inputPanelBottomInsetTerm: CGFloat = 0.0
        if let inputNodeForState = inputNodeForState {
            if !self.inputPanelContainerNode.stableIsExpanded && inputNodeForState.adjustLayoutForHiddenInput {
                inputNodeForState.hideInput = false
                inputNodeForState.adjustLayoutForHiddenInput = false
            }
            
            insets = layout.insets(options: [])
            insets.bottom = restingBottomInset
            inputPanelBottomInsetTerm = max(insets.bottom, layout.standardInputHeight)
        } else {
            insets = layout.insets(options: [.input])
            // A keyboard taller than the resting inset takes over from it continuously.
            insets.bottom = max(layout.inputHeight ?? 0.0, restingBottomInset)
        }

        switch self.chatPresentationInterfaceState.mode {
        case .standard(.embedded):
            break
        case .overlay:
            insets.top = ChatOverlayNavigationBar.height
        default:
            insets.top += navigationBarHeight
        }
        
        var inputPanelSize: CGSize?
        var immediatelyLayoutInputPanelAndAnimateAppearance = false
        var secondaryInputPanelSize: CGSize?
        var immediatelyLayoutSecondaryInputPanelAndAnimateAppearance = false
        var inputPanelNodeHandlesTransition = false
        
        var dismissedInputPanelNode: ChatInputPanelNode?
        var dismissedSecondaryInputPanelNode: ChatInputPanelNode?
        var dismissedAccessoryPanelNode: AccessoryPanelNode?
        var dismissedInputContextPanelNode: ChatInputContextPanelNode?
        var dismissedOverlayContextPanelNode: ChatInputContextPanelNode?
        
        let inputPanelNodes = inputPanelForChatPresentationIntefaceState(self.chatPresentationInterfaceState, context: self.context, currentPanel: self.inputPanelNode, currentSecondaryPanel: self.secondaryInputPanelNode, textInputPanelNode: self.textInputPanelNode, chatControllerInteraction: self.controllerInteraction, interfaceInteraction: self.interfaceInteraction)
        
        let inputPanelBottomInset = max(insets.bottom, inputPanelBottomInsetTerm)
        
        // iPhone Duo: the input panel's side insets for its band: it runs into the strip where the bottom corner has no
        // block, never under the bar's side column.
        let sideColumnExtent = self.controller?.navigationBarSideColumnExtent(layout: layout).map { (edge: $0.edge, maxY: $0.frame.maxY) }
        let inputPanelBandMaxY = layout.size.height - inputPanelBottomInset
        let inputPanelBandMinY = inputPanelBandMaxY - max(44.0, self.inputPanelNode?.frame.height ?? 0.0)
        let inputPanelSideInsets = sideColumnBandInsets(layout: layout, bandMinY: inputPanelBandMinY, bandMaxY: inputPanelBandMaxY, column: sideColumnExtent)
        
        if let inputPanelNode = inputPanelNodes.primary, !previewing {
            if inputPanelNode !== self.inputPanelNode {
                if let inputTextPanelNode = self.inputPanelNode as? ChatTextInputPanelNode {
                    if inputTextPanelNode.isFocused {
                        self.context.sharedContext.mainWindow?.simulateKeyboardDismiss(transition: .animated(duration: 0.5, curve: .spring))
                    }
                    let _ = inputTextPanelNode.updateLayout(width: layout.size.width, leftInset: inputPanelSideInsets.left, rightInset: inputPanelSideInsets.right, bottomInset: inputPanelBottomInset, additionalSideInsets: layout.additionalInsets, maxHeight: layout.size.height - insets.top - inputPanelBottomInset, maxOverlayHeight: layout.size.height - insets.top - inputPanelBottomInset, isSecondary: false, transition: transition, interfaceState: self.chatPresentationInterfaceState, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, isMediaInputExpanded: self.inputPanelContainerNode.expansionFraction == 1.0)
                }
                if let prevInputPanelNode = self.inputPanelNode, inputPanelNode.canHandleTransition(from: prevInputPanelNode) {
                    inputPanelNodeHandlesTransition = true
                    inputPanelNode.removeFromSupernode()
                    inputPanelNode.prevInputPanelNode = prevInputPanelNode
                    inputPanelNode.addSubnode(prevInputPanelNode)
                    
                    prevInputPanelNode.viewForOverlayContent?.removeFromSuperview()
                } else {
                    dismissedInputPanelNode = self.inputPanelNode
                }
                let inputPanelHeight = inputPanelNode.updateLayout(width: layout.size.width, leftInset: inputPanelSideInsets.left, rightInset: inputPanelSideInsets.right, bottomInset: inputPanelBottomInset, additionalSideInsets: layout.additionalInsets, maxHeight: layout.size.height - insets.top - inputPanelBottomInset, maxOverlayHeight: layout.size.height - insets.top - inputPanelBottomInset, isSecondary: false, transition: inputPanelNode.supernode !== self ? .immediate : transition, interfaceState: self.chatPresentationInterfaceState, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, isMediaInputExpanded: self.inputPanelContainerNode.expansionFraction == 1.0)
                inputPanelSize = CGSize(width: layout.size.width, height: inputPanelHeight)
                self.inputPanelNode = inputPanelNode
                if inputPanelNode.supernode !== self {
                    immediatelyLayoutInputPanelAndAnimateAppearance = true
                    self.inputPanelClippingNode.insertSubnode(inputPanelNode, aboveSubnode: self.inputPanelBackgroundNode)
                }
                if let viewForOverlayContent = inputPanelNode.viewForOverlayContent, viewForOverlayContent.superview == nil {
                    self.inputPanelOverlayNode.view.addSubview(viewForOverlayContent)
                }
            } else {
                let inputPanelHeight = inputPanelNode.updateLayout(width: layout.size.width, leftInset: inputPanelSideInsets.left, rightInset: inputPanelSideInsets.right, bottomInset: inputPanelBottomInset, additionalSideInsets: layout.additionalInsets, maxHeight: layout.size.height - insets.top - inputPanelBottomInset - 120.0, maxOverlayHeight: layout.size.height - insets.top - inputPanelBottomInset, isSecondary: false, transition: transition, interfaceState: self.chatPresentationInterfaceState, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, isMediaInputExpanded: self.inputPanelContainerNode.expansionFraction == 1.0)
                inputPanelSize = CGSize(width: layout.size.width, height: inputPanelHeight)
            }
        } else {
            dismissedInputPanelNode = self.inputPanelNode
            self.inputPanelNode = nil
        }
        
        if let secondaryInputPanelNode = inputPanelNodes.secondary, !previewing {
            if secondaryInputPanelNode !== self.secondaryInputPanelNode {
                dismissedSecondaryInputPanelNode = self.secondaryInputPanelNode
                let inputPanelHeight = secondaryInputPanelNode.updateLayout(width: layout.size.width, leftInset: inputPanelSideInsets.left, rightInset: inputPanelSideInsets.right, bottomInset: inputPanelBottomInset, additionalSideInsets: layout.additionalInsets, maxHeight: layout.size.height - insets.top - inputPanelBottomInset, maxOverlayHeight: layout.size.height - insets.top - inputPanelBottomInset, isSecondary: true, transition: .immediate, interfaceState: self.chatPresentationInterfaceState, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, isMediaInputExpanded: self.inputPanelContainerNode.expansionFraction == 1.0)
                secondaryInputPanelSize = CGSize(width: layout.size.width, height: inputPanelHeight)
                self.secondaryInputPanelNode = secondaryInputPanelNode
                if secondaryInputPanelNode.supernode == nil {
                    immediatelyLayoutSecondaryInputPanelAndAnimateAppearance = true
                    self.inputPanelClippingNode.insertSubnode(secondaryInputPanelNode, aboveSubnode: self.inputPanelBackgroundNode)
                }
                if let viewForOverlayContent = secondaryInputPanelNode.viewForOverlayContent, viewForOverlayContent.superview == nil {
                    self.inputPanelOverlayNode.view.addSubview(viewForOverlayContent)
                }
            } else {
                let inputPanelHeight = secondaryInputPanelNode.updateLayout(width: layout.size.width, leftInset: inputPanelSideInsets.left, rightInset: inputPanelSideInsets.right, bottomInset: inputPanelBottomInset, additionalSideInsets: layout.additionalInsets, maxHeight: layout.size.height - insets.top - inputPanelBottomInset, maxOverlayHeight: layout.size.height - insets.top - inputPanelBottomInset, isSecondary: true, transition: transition, interfaceState: self.chatPresentationInterfaceState, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, isMediaInputExpanded: self.inputPanelContainerNode.expansionFraction == 1.0)
                secondaryInputPanelSize = CGSize(width: layout.size.width, height: inputPanelHeight)
            }
        } else {
            dismissedSecondaryInputPanelNode = self.secondaryInputPanelNode
            self.secondaryInputPanelNode = nil
        }
        
        var accessoryPanelSize: CGSize?
        var immediatelyLayoutAccessoryPanelAndAnimateAppearance = false
        if let accessoryPanelNode = accessoryPanelForChatPresentationIntefaceState(self.chatPresentationInterfaceState, context: self.context, currentPanel: self.accessoryPanelNode, chatControllerInteraction: self.controllerInteraction, interfaceInteraction: self.interfaceInteraction) {
            accessoryPanelSize = accessoryPanelNode.measure(CGSize(width: layout.size.width, height: layout.size.height))
            
            accessoryPanelNode.updateState(size: layout.size, inset: layout.safeInsets.left, interfaceState: self.chatPresentationInterfaceState)
            
            if accessoryPanelNode !== self.accessoryPanelNode {
                dismissedAccessoryPanelNode = self.accessoryPanelNode
                self.accessoryPanelNode = accessoryPanelNode
                
                if let inputPanelNode = self.inputPanelNode {
                    self.inputPanelClippingNode.insertSubnode(accessoryPanelNode, belowSubnode: inputPanelNode)
                } else {
                    self.inputPanelClippingNode.insertSubnode(accessoryPanelNode, aboveSubnode: self.inputPanelBackgroundNode)
                }
                accessoryPanelNode.animateIn()
                
                accessoryPanelNode.dismiss = { [weak self, weak accessoryPanelNode] in
                    if let strongSelf = self, let accessoryPanelNode = accessoryPanelNode, strongSelf.accessoryPanelNode === accessoryPanelNode {
                        if let _ = accessoryPanelNode as? ReplyAccessoryPanelNode {
                            strongSelf.requestUpdateChatInterfaceState(.animated(duration: 0.4, curve: .spring), false, { $0.withUpdatedReplyMessageSubject(nil) })
                        } else if let _ = accessoryPanelNode as? ForwardAccessoryPanelNode {
                            strongSelf.requestUpdateChatInterfaceState(.animated(duration: 0.4, curve: .spring), false, { $0.withUpdatedForwardMessageIds(nil).withUpdatedForwardOptionsState(nil) })
                        } else if let _ = accessoryPanelNode as? EditAccessoryPanelNode {
                            strongSelf.interfaceInteraction?.setupEditMessage(nil, { _ in })
                        } else if let _ = accessoryPanelNode as? WebpagePreviewAccessoryPanelNode {
                            strongSelf.dismissUrlPreview()
                        } else if let _ = accessoryPanelNode as? SuggestPostAccessoryPanelNode {
                            strongSelf.requestUpdateChatInterfaceState(.animated(duration: 0.4, curve: .spring), false, { state in
                                var state = state
                                if let postSuggestionState = state.postSuggestionState {
                                    state = state.withUpdatedPostSuggestionState(nil)
                                    if postSuggestionState.editingOriginalMessageId != nil {
                                        state = state.withUpdatedEditMessage(nil)
                                    }
                                }
                                return state
                            })
                        }
                    }
                }
                
                immediatelyLayoutAccessoryPanelAndAnimateAppearance = true
            }
        } else if let accessoryPanelNode = self.accessoryPanelNode {
            dismissedAccessoryPanelNode = accessoryPanelNode
            self.accessoryPanelNode = nil
        }
        
        var maximumInputNodeHeight = layout.size.height - max(layout.statusBarHeight ?? 0.0, layout.safeInsets.top) - 10.0
        if let inputPanelSize = inputPanelSize {
            if let inputNode = self.inputNode, inputNode.hideInput, !inputNode.adjustLayoutForHiddenInput {
                maximumInputNodeHeight -= inputPanelNodeBaseHeight
            } else {
                maximumInputNodeHeight -= inputPanelSize.height
            }
        }
        if let secondaryInputPanelSize = secondaryInputPanelSize {
            maximumInputNodeHeight -= 8.0
            maximumInputNodeHeight -= secondaryInputPanelSize.height
        }
        if let accessoryPanelSize = accessoryPanelSize {
            maximumInputNodeHeight -= accessoryPanelSize.height
        }
        
        var dismissedInputNode: ChatInputNode?
        var dismissedInputNodeExternalTopPanelContainer: UIView?
        var immediatelyLayoutInputNodeAndAnimateAppearance = false
        var inputNodeHeightAndOverflow: (CGFloat, CGFloat)?
        if let inputNode = inputNodeForState {
            if self.inputNode != inputNode {
                inputNode.hideInputUpdated = { [weak self] transition in
                    guard let strongSelf = self else {
                        return
                    }
                    let applyAutocorrection = strongSelf.inputNode?.hideInput ?? false
                    
                    strongSelf.updateInputPanelBackgroundExpansion(transition: transition)
                    
                    if applyAutocorrection, let textInputPanelNode = strongSelf.textInputPanelNode {
                        if let richTextInputNode = textInputPanelNode.richTextInputNode, richTextInputNode.isInputFirstResponder {
                            richTextInputNode.applyAutocorrection()
                        }
                    }
                }
                if let inputNode = inputNode as? ChatEntityKeyboardInputNode {
                    inputNode.externalTopPanelContainerImpl = nil
                }
                
                dismissedInputNode = self.inputNode
                dismissedInputNodeExternalTopPanelContainer = self.inputNode?.externalTopPanelContainer
                self.inputNode = inputNode
                inputNode.alpha = 1.0
                inputNode.layer.removeAnimation(forKey: "opacity")
                immediatelyLayoutInputNodeAndAnimateAppearance = true
                
                self.inputPanelClippingNode.insertSubnode(inputNode, belowSubnode: self.inputPanelBackgroundNode)
                
                if let externalTopPanelContainer = inputNode.externalTopPanelContainer {
                    if let inputPanelNode = self.inputPanelNode, inputPanelNode.supernode != nil {
                        self.inputPanelClippingNode.view.insertSubview(externalTopPanelContainer, belowSubview: inputPanelNode.view)
                    } else {
                        self.inputPanelClippingNode.view.addSubview(externalTopPanelContainer)
                    }
                }
            }
            
            if inputNode.hideInput, inputNode.adjustLayoutForHiddenInput, let inputPanelSize = inputPanelSize {
                maximumInputNodeHeight += inputPanelSize.height
            }
            
            let inputHeight = layout.standardInputHeight + self.inputPanelContainerNode.expansionFraction * (maximumInputNodeHeight - layout.standardInputHeight)
            
            // iPhone Duo: the keyboard takes the side insets of its own rows, as the input panel above it does (#175),
            // its content still centred between them. Without corner blocks these are the safe insets.
            let inputNodeSideInsets = expandableBottomPanelSideInsets(layout: layout, height: inputHeight, expandedHeight: maximumInputNodeHeight, isExpanding: self.inputPanelContainerNode.expansionFraction > 0.0, column: sideColumnExtent)
            let heightAndOverflow = inputNode.updateLayout(width: layout.size.width, leftInset: inputNodeSideInsets.left, rightInset: inputNodeSideInsets.right, bottomInset: cleanInsets.bottom, standardInputHeight: inputHeight, inputHeight: layout.inputHeight ?? 0.0, maximumHeight: maximumInputNodeHeight, inputPanelHeight: inputPanelNodeBaseHeight, transition: immediatelyLayoutInputNodeAndAnimateAppearance ? .immediate : transition, interfaceState: self.chatPresentationInterfaceState, layoutMetrics: layout.metrics, deviceMetrics: layout.deviceMetrics, isVisible: self.isInFocus, isExpanded: self.inputPanelContainerNode.stableIsExpanded)
            
            let boundedHeight = inputNode.followsDefaultHeight ? min(heightAndOverflow.0, layout.standardInputHeight) : heightAndOverflow.0
            
            inputNodeHeightAndOverflow = (
                boundedHeight,
                inputNode.followsDefaultHeight ? max(0.0, inputHeight - boundedHeight) : 0.0
            )
        } else if let inputNode = self.inputNode {
            dismissedInputNode = inputNode
            dismissedInputNodeExternalTopPanelContainer = inputNode.externalTopPanelContainer
            self.inputNode = nil
        }
        
        var effectiveInputNodeHeight: CGFloat?
        if let inputNodeHeightAndOverflow = inputNodeHeightAndOverflow {
            if let upperInputPositionBound = self.upperInputPositionBound {
                effectiveInputNodeHeight = max(0.0, min(layout.size.height - max(0.0, upperInputPositionBound), inputNodeHeightAndOverflow.0))
            } else {
                effectiveInputNodeHeight = inputNodeHeightAndOverflow.0
            }
        }
        
        var bottomOverflowOffset: CGFloat = 0.0
        if let effectiveInputNodeHeight = effectiveInputNodeHeight, let inputNodeHeightAndOverflow = inputNodeHeightAndOverflow {
            insets.bottom = max(effectiveInputNodeHeight, insets.bottom)
            bottomOverflowOffset = inputNodeHeightAndOverflow.1
        }
        
        var wrappingInsets = UIEdgeInsets()
        if case .overlay = self.chatPresentationInterfaceState.mode {
            // Centered, or in the band beside a side strip (iPhone Duo).
            let placement = horizontalContainerFillingPlacementForLayout(layout: layout, margin: 8.0, includesSafeInsets: true)
            wrappingInsets.left = placement.left
            wrappingInsets.right = placement.right
            
            wrappingInsets.top = 8.0
            if let statusBarHeight = layout.statusBarHeight, CGFloat(40.0).isLess(than: statusBarHeight) {
                wrappingInsets.top += statusBarHeight
            }
        }
                
        transition.updateFrame(node: self.titleAccessoryPanelContainer, frame: CGRect(origin: CGPoint(x: 0.0, y: insets.top), size: CGSize(width: layout.size.width, height: 200.0)))
        self.titleAccessoryPanelContainer.hitTestExcludeInsets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 0.0)
        
        transition.updateFrame(node: self.inputContextPanelContainer, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: layout.size.width, height: layout.size.height)))
        transition.updateFrame(node: self.inputContextOverTextPanelContainer, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: layout.size.width, height: layout.size.height)))

        updateExtraNavigationBarBackgroundHeight(0.0, 0.0, transition)
        
        var sidePanelTopInset: CGFloat = insets.top - 4.0
        
        let contentBounds = CGRect(x: 0.0, y: 0.0, width: layout.size.width - wrappingInsets.left - wrappingInsets.right, height: layout.size.height - wrappingInsets.top - wrappingInsets.bottom)
        
        if let backgroundEffectNode = self.backgroundEffectNode {
            transition.updateFrame(node: backgroundEffectNode, frame: CGRect(origin: CGPoint(), size: layout.size))
        }
        
        let wallpaperBounds = CGRect(x: 0.0, y: 0.0, width: layout.size.width - wrappingInsets.left - wrappingInsets.right, height: layout.size.height)
        
        if self.ownsBackgroundNode {
            transition.updateFrame(node: self.backgroundNode, frame: wallpaperBounds)

            // Outside the chat screen (a profile pane, hashtag search, an overlay) the history covers only part of the
            // window, and a context menu lifts a message preview out of it: past a portal source the size of the
            // wallpaper, the bubble has no background. The sources reach over the whole screen around it instead.
            let bubbleBackgroundSourceOutsets: UIEdgeInsets
            if case .standard(.default) = self.chatPresentationInterfaceState.mode {
                bubbleBackgroundSourceOutsets = UIEdgeInsets()
            } else {
                let screenExtent = max(mainWindowScreenBounds.width, mainWindowScreenBounds.height)
                bubbleBackgroundSourceOutsets = UIEdgeInsets(top: screenExtent, left: screenExtent, bottom: screenExtent, right: screenExtent)
            }
            self.backgroundNode.updateBubbleBackgroundSourceOutsets(bubbleBackgroundSourceOutsets, transition: transition)

            var displayMode: WallpaperDisplayMode = .aspectFill
            if case .regular = layout.metrics.widthClass, let windowSize = layout.metrics.windowSize, windowSize.width > windowSize.height, layout.size.height == windowSize.height {
                displayMode = .aspectFit
            }
            self.backgroundNode.updateLayout(size: wallpaperBounds.size, displayMode: displayMode, transition: transition)
        }

        transition.updateBounds(node: self.historyNodeContainer, bounds: contentBounds)
        transition.updatePosition(node: self.historyNodeContainer, position: contentBounds.center)
        
        if let pendingSwitchToChatLocation = self.pendingSwitchToChatLocation {
            self.pendingSwitchToChatLocation = nil
            
            let previousHistoryNode = self.historyNode
            // Switching in place (another forum topic) does not go through viewWillDisappear.
            previousHistoryNode.readVisibleMessagesBeforeLeaving()
            // As in viewWillDisappear: the thread being left stops reading, though it may live on through an animated
            // switch (and a held read, e.g. while a tapped notification opens, must not land in it once released).
            previousHistoryNode.canReadHistory.set(.single(false))
            self.historyNode = pendingSwitchToChatLocation.historyNode
            // The new thread reads only while the chat is on screen, whatever the chat's state when its node was made:
            // it may have disappeared or appeared since, or a tapped notification's read hold may have found it covered.
            if let controller = self.controller {
                if controller.isOnScreen {
                    self.historyNode.canReadHistory.set(controller.computedCanReadHistoryPromise.get())
                } else {
                    self.historyNode.canReadHistory.set(.single(false))
                }
            }
            
            self.historyNode.position = previousHistoryNode.position
            self.historyNode.bounds = previousHistoryNode.bounds
            self.historyNode.transform = previousHistoryNode.transform
            
            self.historyNode.messageTransitionNode = { [weak self] in
                guard let self else {
                    return nil
                }
                return self.messageTransitionNode
            }
            
            transition.updateBounds(node: self.historyNode, bounds: CGRect(origin: CGPoint(), size: contentBounds.size))
            transition.updatePosition(node: self.historyNode, position: CGPoint(x: contentBounds.size.width / 2.0, y: contentBounds.size.height / 2.0))
            
            previousHistoryNode.supernode?.insertSubnode(self.historyNode, aboveSubnode: previousHistoryNode)
            
            let messageTransitionNode = ChatMessageTransitionNodeImpl(listNode: self.historyNode, animationParameters: self.messageTransitionNode.animationParameters, getContentAreaInScreenSpace: { [weak self] in
                guard let self else {
                    return CGRect()
                }
                return self.sendTransitionContentAreaInScreenSpace()
            }, onTransitionEvent: { [weak self] transition in
                guard let self else {
                    return
                }
                if (self.context.sharedContext.currentPresentationData.with({ $0 })).reduceMotion {
                    return
                }
                if self.context.sharedContext.energyUsageSettings.fullTranslucency {
                    if self.ownsBackgroundNode {
                        self.backgroundNode.animateEvent(transition: transition, extendAnimation: false)
                    }
                }
            })
            
            let previousMessageTransitionNode = self.messageTransitionNode
            self.messageTransitionNode = messageTransitionNode
            
            messageTransitionNode.position = previousMessageTransitionNode.position
            messageTransitionNode.bounds = previousMessageTransitionNode.bounds
            messageTransitionNode.transform = previousMessageTransitionNode.transform
            
            previousMessageTransitionNode.supernode?.insertSubnode(self.messageTransitionNode, aboveSubnode: previousMessageTransitionNode)
            previousMessageTransitionNode.overlayContainerNode.supernode?.insertSubnode( self.messageTransitionNode.overlayContainerNode, aboveSubnode: previousMessageTransitionNode.overlayContainerNode)
            
            self.emptyType = nil
            self.isLoadingValue = false
            self.isLoadingEarlier = false
            
            let previousLoadingNode = self.loadingNode
            self.backgroundNode.updateIsLooping(false)
            self.loadingNode = ChatLoadingNode(context: self.context, theme: self.chatPresentationInterfaceState.theme, chatWallpaper: self.chatPresentationInterfaceState.chatWallpaper, bubbleCorners: self.chatPresentationInterfaceState.bubbleCorners)
            self.loadingNode.frame = previousLoadingNode.frame
            self.loadingNode.isHidden = previousLoadingNode.isHidden
            self.loadingNode.alpha = previousLoadingNode.alpha
            previousLoadingNode.supernode?.insertSubnode(self.loadingNode, aboveSubnode: previousLoadingNode)
            
            let previousLoadingPlaceholderNode = self.loadingPlaceholderNode
            self.cancelLoadingPlaceholderHandOff()
            self.loadingPlaceholderNode = nil
            
            let previousEmptyNode = self.emptyNode
            self.emptyNode = nil
            
            self.setupHistoryNode()
            self.historyNode.loadStateUpdated?(self.historyNode.loadState ?? .messages, false)
            
            if let animationDirection = pendingSwitchToChatLocation.animationDirection {
                var offsetMultiplier = CGPoint()
                switch animationDirection {
                case .up:
                    offsetMultiplier.y = -1.0
                case .down:
                    offsetMultiplier.y = 1.0
                case .left:
                    offsetMultiplier.x = -1.0
                case .right:
                    offsetMultiplier.x = 1.0
                }
                
                previousHistoryNode.clipsToBounds = true
                self.historyNode.clipsToBounds = true
                
                transition.animatePosition(layer: self.historyNode.layer, from: CGPoint(x: offsetMultiplier.x * layout.size.width, y: offsetMultiplier.y * layout.size.height), to: CGPoint(), removeOnCompletion: true, additive: true, completion: { [weak self] _ in
                    guard let self else {
                        return
                    }
                    self.historyNode.clipsToBounds = false
                })
                transition.animatePosition(layer: previousHistoryNode.layer, from: CGPoint(), to: CGPoint(x: -offsetMultiplier.x * layout.size.width, y: -offsetMultiplier.y * layout.size.height), removeOnCompletion: false, additive: true, completion: { [weak previousHistoryNode] _ in
                    previousHistoryNode?.removeFromSupernode()
                })
                
                //transition.animatePosition(layer: self.messageTransitionNode.layer, from: CGPoint(x: offsetMultiplier.x * layout.size.width, y: offsetMultiplier.y * layout.size.height), to: CGPoint(), removeOnCompletion: true, additive: true)
                transition.animatePosition(layer: previousMessageTransitionNode.layer, from: CGPoint(), to: CGPoint(x: -offsetMultiplier.x * layout.size.width, y: -offsetMultiplier.y * layout.size.height), removeOnCompletion: false, additive: true, completion: { [weak previousMessageTransitionNode] _ in
                    previousMessageTransitionNode?.removeFromSupernode()
                })
                
                transition.animatePosition(layer: self.loadingNode.layer, from: CGPoint(x: offsetMultiplier.x * layout.size.width, y: offsetMultiplier.y * layout.size.height), to: CGPoint(), removeOnCompletion: true, additive: true)
                transition.animatePosition(layer: previousLoadingNode.layer, from: CGPoint(), to: CGPoint(x: -offsetMultiplier.x * layout.size.width, y: -offsetMultiplier.y * layout.size.height), removeOnCompletion: false, additive: true, completion: { [weak previousLoadingNode] _ in
                    previousLoadingNode?.removeFromSupernode()
                })
                
                if let loadingPlaceholderNode = self.loadingPlaceholderNode {
                    transition.animatePosition(layer: loadingPlaceholderNode.layer, from: CGPoint(x: offsetMultiplier.x * layout.size.width, y: offsetMultiplier.y * layout.size.height), to: CGPoint(), removeOnCompletion: true, additive: true)
                }
                if let previousLoadingPlaceholderNode {
                    transition.animatePosition(layer: previousLoadingPlaceholderNode.layer, from: CGPoint(), to: CGPoint(x: -offsetMultiplier.x * layout.size.width, y: -offsetMultiplier.y * layout.size.height), removeOnCompletion: false, additive: true, completion: { [weak previousLoadingPlaceholderNode] _ in
                        previousLoadingPlaceholderNode?.removeFromSupernode()
                    })
                }
                
                if let emptyNode = self.emptyNode {
                    transition.animatePosition(layer: emptyNode.layer, from: CGPoint(x: offsetMultiplier.x * layout.size.width, y: offsetMultiplier.y * layout.size.height), to: CGPoint(), removeOnCompletion: true, additive: true)
                }
                if let previousEmptyNode {
                    transition.animatePosition(layer: previousEmptyNode.layer, from: CGPoint(), to: CGPoint(x: -offsetMultiplier.x * layout.size.width, y: -offsetMultiplier.y * layout.size.height), removeOnCompletion: false, additive: true, completion: { [weak previousEmptyNode] _ in
                        previousEmptyNode?.removeFromSupernode()
                    })
                }
            } else {
                previousHistoryNode.removeFromSupernode()
                previousMessageTransitionNode.removeFromSupernode()
                previousLoadingNode.removeFromSupernode()
                previousLoadingPlaceholderNode?.removeFromSupernode()
                previousEmptyNode?.removeFromSupernode()
            }
        } else {
            transition.updateBounds(node: self.historyNode, bounds: CGRect(origin: CGPoint(), size: contentBounds.size))
            transition.updatePosition(node: self.historyNode, position: CGPoint(x: contentBounds.size.width / 2.0, y: contentBounds.size.height / 2.0))
        }
        
        if didChangeFloatingTopicsPanel || dismissedFloatingTopicsPanel != nil {
            if transition.isAnimated {
                self.historyNode.resetScrolledToItem()
                self.historyNode.enableUnreadAlignment = false
            }
        }
        
        if let blurredHistoryNode = self.blurredHistoryNode {
            transition.updateFrame(node: blurredHistoryNode, frame: contentBounds)
        }
        
        var isSelectionEnabled = true
        if previewing {
            isSelectionEnabled = false
        } else if case .pinnedMessages = self.chatPresentationInterfaceState.subject {
            isSelectionEnabled = false
        } else if self.chatPresentationInterfaceState.inputTextPanelState.mediaRecordingState != nil {
            isSelectionEnabled = false
        } else if case .customChatContents = self.chatLocation {
            isSelectionEnabled = false
        }
        self.historyNode.isSelectionGestureEnabled = isSelectionEnabled
        
        transition.updateFrame(node: self.loadingNode, frame: contentBounds)
        if let loadingPlaceholderNode = self.loadingPlaceholderNode {
            transition.updateFrame(node: loadingPlaceholderNode, frame: contentBounds)
        }
        
        if let restrictedNode = self.restrictedNode {
            transition.updateFrame(node: restrictedNode, frame: contentBounds)
            restrictedNode.update(rect: contentBounds, within: contentBounds.size, transition: transition)
            restrictedNode.updateLayout(presentationData: ChatPresentationData(theme: ChatPresentationThemeData(theme: self.chatPresentationInterfaceState.theme, wallpaper: self.chatPresentationInterfaceState.chatWallpaper), fontSize: self.chatPresentationInterfaceState.fontSize, strings: self.chatPresentationInterfaceState.strings, dateTimeFormat: self.chatPresentationInterfaceState.dateTimeFormat, nameDisplayOrder: self.chatPresentationInterfaceState.nameDisplayOrder, disableAnimations: false, largeEmoji: false, chatBubbleCorners: PresentationChatBubbleCorners(mainRadius: 0.0, auxiliaryRadius: 0.0, mergeBubbleCorners: false)), backgroundNode: self.backgroundNode, size: contentBounds.size, transition: transition)
        }
        
        let (duration, curve) = listViewAnimationDurationAndCurve(transition: transition)
        
        var immediatelyLayoutInputContextPanelAndAnimateAppearance = false
        if let inputContextPanelNode = self.supportTemplatesPanel ?? inputContextPanelForChatPresentationIntefaceState(self.chatPresentationInterfaceState, context: self.context, currentPanel: self.inputContextPanelNode, controllerInteraction: self.controllerInteraction, interfaceInteraction: self.interfaceInteraction, chatPresentationContext: self.controllerInteraction.presentationContext) {
            if inputContextPanelNode !== self.inputContextPanelNode {
                dismissedInputContextPanelNode = self.inputContextPanelNode
                self.inputContextPanelNode = inputContextPanelNode
                switch inputContextPanelNode.placement {
                case .overPanels:
                    self.inputContextPanelContainer.addSubnode(inputContextPanelNode)
                case .overTextInput:
                    inputContextPanelNode.view.disablesInteractiveKeyboardGestureRecognizer = true
                    self.inputContextOverTextPanelContainer.addSubnode(inputContextPanelNode)
                }
                immediatelyLayoutInputContextPanelAndAnimateAppearance = true
            }
        } else if let inputContextPanelNode = self.inputContextPanelNode {
            dismissedInputContextPanelNode = inputContextPanelNode
            self.inputContextPanelNode = nil
        }
        
        var immediatelyLayoutOverlayContextPanelAndAnimateAppearance = false
        if let overlayContextPanelNode = chatOverlayContextPanelForChatPresentationIntefaceState(self.chatPresentationInterfaceState, context: self.context, currentPanel: self.overlayContextPanelNode, interfaceInteraction: self.interfaceInteraction, chatPresentationContext: self.controllerInteraction.presentationContext) {
            if overlayContextPanelNode !== self.overlayContextPanelNode {
                dismissedOverlayContextPanelNode = self.overlayContextPanelNode
                self.overlayContextPanelNode = overlayContextPanelNode
                if let navigationBar = self.navigationBar {
                    self.contentContainerNode.contentNode.insertSubnode(overlayContextPanelNode, belowSubnode: navigationBar)
                } else {
                    self.contentContainerNode.contentNode.addSubnode(overlayContextPanelNode)
                }
                immediatelyLayoutOverlayContextPanelAndAnimateAppearance = true
            }
        } else if let overlayContextPanelNode = self.overlayContextPanelNode {
            dismissedOverlayContextPanelNode = overlayContextPanelNode
            self.overlayContextPanelNode = nil
        }
        
        let accessoryPanelsInset: CGFloat = 8.0
        var inputPanelsHeight: CGFloat = 0.0
        
        var inputPanelFrame: CGRect?
        var secondaryInputPanelFrame: CGRect?
        
        var inputPanelHideOffset: CGFloat = 0.0
        if let inputNode = self.inputNode, inputNode.hideInput {
            var additionalOffset: CGFloat = 0.0
            if case let .media(_, expanded, _) = self.chatPresentationInterfaceState.inputMode, expanded != nil {
                additionalOffset = 80.0
            }
            if let _ = inputPanelSize {
                inputPanelHideOffset += -56.0 - additionalOffset
            }
            if let accessoryPanelSize = accessoryPanelSize {
                inputPanelHideOffset += -accessoryPanelSize.height - additionalOffset
            }
        }
        
        if self.inputPanelNode != nil {
            inputPanelFrame = CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - insets.bottom - bottomOverflowOffset - inputPanelsHeight - inputPanelsInset - inputPanelSize!.height), size: CGSize(width: layout.size.width, height: inputPanelSize!.height))
            inputPanelFrame = inputPanelFrame!.offsetBy(dx: 0.0, dy: inputPanelHideOffset)
            if self.dismissedAsOverlay {
                inputPanelFrame!.origin.y = layout.size.height
            }
            inputPanelsHeight += inputPanelSize!.height
        }
        
        if self.secondaryInputPanelNode != nil {
            secondaryInputPanelFrame = CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - insets.bottom - bottomOverflowOffset - inputPanelsHeight - 8.0 - secondaryInputPanelSize!.height - 8.0), size: CGSize(width: layout.size.width, height: secondaryInputPanelSize!.height))
            if self.dismissedAsOverlay {
                secondaryInputPanelFrame!.origin.y = layout.size.height
            }
            inputPanelsHeight += 8.0 + secondaryInputPanelSize!.height
        }
        
        var accessoryPanelFrame: CGRect?
        if self.accessoryPanelNode != nil {
            assert(accessoryPanelSize != nil)
            accessoryPanelFrame = CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - bottomOverflowOffset - insets.bottom - inputPanelsInset - inputPanelsHeight - accessoryPanelsInset - accessoryPanelSize!.height), size: CGSize(width: layout.size.width, height: accessoryPanelSize!.height))
            accessoryPanelFrame = accessoryPanelFrame!.offsetBy(dx: 0.0, dy: inputPanelHideOffset)
            if self.dismissedAsOverlay {
                accessoryPanelFrame!.origin.y = layout.size.height
            }
            if let inputNode = self.inputNode, inputNode.hideInput {
            } else {
                inputPanelsHeight += accessoryPanelSize!.height
            }
        }
        
        var containerInsets = insets
        if let dismissAsOverlayLayout = self.dismissAsOverlayLayout {
            if let inputNodeHeightAndOverflow = inputNodeHeightAndOverflow {
                containerInsets = dismissAsOverlayLayout.insets(options: [])
                containerInsets.bottom = max(inputNodeHeightAndOverflow.0 + inputNodeHeightAndOverflow.1, insets.bottom)
            } else {
                containerInsets = dismissAsOverlayLayout.insets(options: [.input])
            }
        }
        
        var footerPanelsSize: CGSize?
        if !footerPanels.isEmpty {
            let footerPanelsView: ComponentView<Empty>
            var footerPanelsTransition = ComponentTransition(transition)
            if let current = self.footerPanelsView {
                footerPanelsView = current
            } else {
                footerPanelsTransition = footerPanelsTransition.withAnimation(.none)
                footerPanelsView = ComponentView()
                self.footerPanelsView = footerPanelsView
            }
            
            var footerPanelsWidth = layout.size.width - layout.safeInsets.left - layout.safeInsets.right + 16.0
            footerPanelsWidth -= 2.0 * chatBottomControlsCompactSideInset(bottomInset: containerInsets.bottom, deviceMetrics: layout.deviceMetrics)
            
            let footerPanelsSizeValue = footerPanelsView.update(
                transition: footerPanelsTransition,
                component: AnyComponent(HeaderPanelContainerComponent(
                    theme: self.chatPresentationInterfaceState.theme,
                    preferClearGlass: self.chatPresentationInterfaceState.preferredGlassType == .clear,
                    tabs: nil,
                    panels: footerPanels
                )),
                environment: {},
                containerSize: CGSize(width: footerPanelsWidth, height: layout.size.height)
            )
            footerPanelsSize = footerPanelsSizeValue
            floatingTopicsPanelInsets.bottom += footerPanelsSizeValue.height
        } else if let footerPanelsView = self.footerPanelsView {
            self.footerPanelsView = nil
            if let footerPanelsComponentView = footerPanelsView.view {
                transition.updateAlpha(layer: footerPanelsComponentView.layer, alpha: 0.0, completion: { [weak footerPanelsComponentView] _ in
                    footerPanelsComponentView?.removeFromSuperview()
                })
            }
        }
        
        if let footerPanelsSize {
            inputPanelsHeight += 12.0 + footerPanelsSize.height
        }
        
        if self.dismissedAsOverlay {
            inputPanelsHeight = 0.0
        }
        
        if let inputNode = self.inputNode {
            if inputNode.hideInput && inputNode.adjustLayoutForHiddenInput {
                inputPanelsHeight = 0.0
            }
        }
        
        var inputBackgroundFrame = CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - insets.bottom - bottomOverflowOffset - inputPanelsHeight - inputPanelsInset), size: CGSize(width: layout.size.width, height: inputPanelsHeight))
        if self.dismissedAsOverlay {
            inputBackgroundFrame.origin.y = layout.size.height
        }
        if case .standard(.embedded) = self.chatPresentationInterfaceState.mode {
            if self.inputPanelNode == nil {
                inputBackgroundFrame.origin.y = layout.size.height
            }
        }
        
        let edgeEffectAlpha: CGFloat
        if case .image = self.chatPresentationInterfaceState.chatWallpaper {
            edgeEffectAlpha = 0.7
        } else {
            edgeEffectAlpha = self.chatPresentationInterfaceState.chatWallpaper.singleColor != nil ? 0.85 : 0.75
        }
        
        var bottomBackgroundEdgeEffectNode: WallpaperEdgeEffectNode?
        if self.historyNode.rotated && !isOverlay {
            if let current = self.bottomBackgroundEdgeEffectNode {
                bottomBackgroundEdgeEffectNode = current
            } else {
                if let value = self.backgroundNode.makeEdgeEffectNode() {
                    bottomBackgroundEdgeEffectNode = value
                    self.bottomBackgroundEdgeEffectNode = value
                    value.isUserInteractionEnabled = false
                    self.historyNodeContainer.view.superview?.insertSubview(value.view, aboveSubview: self.messageTransitionNode.view)
                }
            }
        } else {
            if let bottomBackgroundEdgeEffectNode = self.bottomBackgroundEdgeEffectNode {
                self.bottomBackgroundEdgeEffectNode = nil
                bottomBackgroundEdgeEffectNode.view.removeFromSuperview()
            }
        }
        if let bottomBackgroundEdgeEffectNode {
            var blurFrame = inputBackgroundFrame
            blurFrame.origin.y -= 20.0
            // A recording written out over the input field lifts the fade to what it puts over the chat (the second
            // field, Enhance over it), so the messages give way under it as they do under the input field: from as far
            // above its top as above the field's.
            var raisedTop: CGFloat?
            if let inputPanelFrame, let textInputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode, let panelRaisedTop = textInputPanelNode.raisedEdgeEffectTop {
                let top = inputPanelFrame.minY + panelRaisedTop - 20.0
                if top < blurFrame.minY {
                    blurFrame.origin.y = top
                    raisedTop = top
                }
            }
            blurFrame.size.height = max(100.0, layout.size.height - blurFrame.origin.y)
            // It rises and settles with the second field when the chat changes with it (its way into the input field
            // and out of it), and on a curve of its own otherwise, not on the panel's quick height steps.
            var edgeTransition = transition
            if raisedTop != self.raisedBottomEdgeEffectTop {
                if case let .animated(duration, _) = transition, duration >= 0.4 {
                    edgeTransition = transition
                } else {
                    // With the second field as it grows a line or gets its controls' row: on its own curve.
                    edgeTransition = ChatTextInputPanelNode.raisedEdgeEffectTransition
                }
            }
            self.raisedBottomEdgeEffectTop = raisedTop
            edgeTransition.updateFrame(node: bottomBackgroundEdgeEffectNode, frame: blurFrame)
            bottomBackgroundEdgeEffectNode.update(
                rect: blurFrame,
                edge: WallpaperEdgeEffectEdge(edge: .bottom, size: min(60.0, blurFrame.height)),
                alpha: edgeEffectAlpha,
                blur: false,
                containerSize: wallpaperBounds.size,
                transition: edgeTransition
            )
        }
        
        let additionalScrollDistance: CGFloat = 0.0
        var scrollToTop = false
        if dismissedInputByDragging && self.historyNode.didInteractivelyDragFromTopOrigin {
            scrollToTop = true
        }
        
        var contentBottomInset: CGFloat = inputPanelsHeight + inputPanelsInset
        if previewing {
        } else {
            contentBottomInset += 11.0
        }
        
        if let scrollContainerNode = self.scrollContainerNode {
            transition.updateFrame(node: scrollContainerNode, frame: CGRect(origin: CGPoint(), size: layout.size))
        }
        
        let visibleAreaInset = UIEdgeInsets(top: containerInsets.top, left: 0.0, bottom: containerInsets.bottom + inputPanelsHeight + 8.0 + 8.0, right: 0.0)
        self.visibleAreaInset = visibleAreaInset
        
        var loadingNodeInsets = visibleAreaInset
        loadingNodeInsets.left = layout.safeInsets.left
        loadingNodeInsets.right = layout.safeInsets.right
        loadingNodeInsets.left += floatingTopicsPanelInsets.left
        self.loadingNodeInsets = loadingNodeInsets
        self.loadingNode.updateLayout(size: contentBounds.size, insets: loadingNodeInsets, transition: transition)
        
        if let loadingPlaceholderNode = self.loadingPlaceholderNode {
            loadingPlaceholderNode.updateLayout(size: contentBounds.size, isSidebarOpen: floatingTopicsPanelInsets.left != 0.0, insets: loadingNodeInsets, metrics: layout.metrics, transition: transition)
            loadingPlaceholderNode.update(rect: contentBounds, within: contentBounds.size, transition: transition)
        }
        
        if let containerNode = self.containerNode {
            var containerNodeFrame = CGRect(origin: CGPoint(x: wrappingInsets.left, y: wrappingInsets.top), size: CGSize(width: contentBounds.size.width, height: contentBounds.size.height - containerInsets.bottom - inputPanelsHeight - 8.0))
            if isOverlay {
                containerNodeFrame.size.height -= 8.0
            }
            transition.updateFrame(node: containerNode, frame: containerNodeFrame)
            
            if let containerBackgroundNode = self.containerBackgroundNode {
                transition.updateFrame(node: containerBackgroundNode, frame: CGRect(origin: CGPoint(x: containerNodeFrame.minX - 8.0 * 2.0, y: containerNodeFrame.minY - 8.0 * 2.0), size: CGSize(width: containerNodeFrame.size.width + 8.0 * 4.0, height: containerNodeFrame.size.height + 8.0 * 2.0 + 20.0)))
            }
        }
        
        if let overlayNavigationBar = self.overlayNavigationBar {
            let barFrame = CGRect(origin: CGPoint(), size: CGSize(width: contentBounds.size.width, height: ChatOverlayNavigationBar.height))
            transition.updateFrame(node: overlayNavigationBar, frame: barFrame)
            overlayNavigationBar.updateLayout(size: barFrame.size, transition: transition)
        }
        
        var listInsets = UIEdgeInsets(top: containerInsets.bottom + contentBottomInset, left: containerInsets.right, bottom: containerInsets.top, right: containerInsets.left)
        let listScrollIndicatorInsets = UIEdgeInsets(top: containerInsets.bottom + inputPanelsHeight, left: containerInsets.right, bottom: containerInsets.top, right: containerInsets.left)
        
        var childContentInsets: UIEdgeInsets = containerInsets
        childContentInsets.bottom += inputPanelsHeight
        
        if case .standard = self.chatPresentationInterfaceState.mode {
            listInsets.left += layout.safeInsets.left
            listInsets.right += layout.safeInsets.right
            
            childContentInsets.left += layout.safeInsets.left
            childContentInsets.right += layout.safeInsets.right
            
            if case .regular = layout.metrics.widthClass, case .regular = layout.metrics.heightClass {
                listInsets.left += 6.0
                listInsets.right += 6.0
                listInsets.top += 6.0
            }
        }
        
        if !self.historyNode.rotated {
            let current = listInsets
            listInsets.top = current.bottom
            listInsets.bottom = current.top
            listInsets.top += 8.0
        }
        
        listInsets.left += floatingTopicsPanelInsets.left
        listInsets.bottom += floatingTopicsPanelInsets.top
        
        childContentInsets.top = listInsets.bottom
        if !self.ownsBackgroundNode && !self.historyNode.rotated {
            // A profile's chat tab spans its pane, under the bar and the tab strip: the search results shown as a list
            // start below them, as the history does (the final review's I5).
            childContentInsets.top += insets.top
        }
        
        var emptyNodeInsets = insets
        emptyNodeInsets.bottom += inputPanelsHeight
        self.validEmptyNodeLayout = (contentBounds.size, emptyNodeInsets, listInsets.left, listInsets.right)
        if let emptyNode = self.emptyNode, let emptyType = self.emptyType {
            let mappedType: ChatEmptyNode.Subject.EmptyType
            switch emptyType {
            case .generic:
                mappedType = .generic
            case .joined:
                mappedType = .joined
            case .clearedHistory:
                mappedType = .clearedHistory
            case .topic:
                mappedType = .topic
            case .botInfo:
                mappedType = .botInfo
            }
            emptyNode.updateLayout(interfaceState: self.chatPresentationInterfaceState, subject: .emptyChat(mappedType), loadingNode: nil, backgroundNode: self.backgroundNode, size: contentBounds.size, insets: emptyNodeInsets, leftInset: listInsets.left, rightInset: listInsets.right, transition: transition)
            transition.updateFrame(node: emptyNode, frame: contentBounds)
            emptyNode.update(rect: contentBounds, within: contentBounds.size, transition: transition)
        }
        
        var displayTopDimNode = false
        let ensureTopInsetForOverlayHighlightedItems: CGFloat? = nil
        var expandTopDimNode = false
        if case let .media(_, expanded, _) = self.chatPresentationInterfaceState.inputMode, expanded != nil {
            displayTopDimNode = true
            expandTopDimNode = true
        }
        
        if displayTopDimNode {
            let inputPanelOrigin = layout.size.height - insets.bottom - bottomOverflowOffset - inputPanelsHeight
            
            if expandTopDimNode {
                let exandedFrame = CGRect(origin: CGPoint(x: 0.0, y: inputPanelOrigin - layout.size.height), size: CGSize(width: layout.size.width, height: layout.size.height))
                let expandedInputDimNode: ASDisplayNode
                if let current = self.expandedInputDimNode {
                    expandedInputDimNode = current
                    transition.updateFrame(node: expandedInputDimNode, frame: exandedFrame)
                } else {
                    expandedInputDimNode = ASDisplayNode()
                    expandedInputDimNode.backgroundColor = UIColor(white: 0.0, alpha: 0.5)
                    expandedInputDimNode.alpha = 0.0
                    self.expandedInputDimNode = expandedInputDimNode
                    self.contentContainerNode.contentNode.insertSubnode(expandedInputDimNode, aboveSubnode: self.historyNodeContainer)
                    transition.updateAlpha(node: expandedInputDimNode, alpha: 1.0)
                    expandedInputDimNode.frame = exandedFrame
                    transition.animatePositionAdditive(node: expandedInputDimNode, offset: CGPoint(x: 0.0, y: previousInputPanelOrigin.y - inputPanelOrigin))
                }
            } else {
                if let expandedInputDimNode = self.expandedInputDimNode {
                    self.expandedInputDimNode = nil
                    transition.animatePositionAdditive(node: expandedInputDimNode, offset: CGPoint(x: 0.0, y: previousInputPanelOrigin.y - inputPanelOrigin))
                    transition.updateAlpha(node: expandedInputDimNode, alpha: 0.0, completion: { [weak expandedInputDimNode] _ in
                        expandedInputDimNode?.removeFromSupernode()
                    })
                }
            }
        } else {
            if let expandedInputDimNode = self.expandedInputDimNode {
                self.expandedInputDimNode = nil
                let inputPanelOrigin = layout.size.height - insets.bottom - bottomOverflowOffset - inputPanelsHeight
                let exandedFrame = CGRect(origin: CGPoint(x: 0.0, y: inputPanelOrigin - layout.size.height), size: CGSize(width: layout.size.width, height: layout.size.height))
                transition.updateFrame(node: expandedInputDimNode, frame: exandedFrame)
                transition.updateAlpha(node: expandedInputDimNode, alpha: 0.0, completion: { [weak expandedInputDimNode] _ in
                    expandedInputDimNode?.removeFromSupernode()
                })
            }
        }
        
        var childrenLayout = layout
        if self.historyNode.rotated {
            childrenLayout.intrinsicInsets = UIEdgeInsets(top: listInsets.bottom, left: listInsets.right, bottom: listInsets.top, right: listInsets.left)
        } else {
            childrenLayout.intrinsicInsets = UIEdgeInsets(top: listInsets.top, left: listInsets.left, bottom: listInsets.bottom, right: listInsets.right)
        }
        self.controller?.presentationContext.containerLayoutUpdated(childrenLayout, transition: transition)
        self.controller?.galleryPresentationContext.containerLayoutUpdated(layout, transition: transition)
        
        var customListAnimationTransition: ControlledTransition?
        if case let .animated(duration, curve) = transition {
            if didChangeFloatingTopicsPanel || dismissedFloatingTopicsPanel != nil {
                customListAnimationTransition = ControlledTransition(duration: duration, curve: curve, interactive: false)
            }
        }
        
        self.currentListViewLayout = (contentBounds.size, insets: listInsets, scrollIndicatorInsets: listScrollIndicatorInsets)
        listViewTransaction(ListViewUpdateSizeAndInsets(size: contentBounds.size, insets: listInsets, scrollIndicatorInsets: listScrollIndicatorInsets, duration: duration, curve: curve, ensureTopInsetForOverlayHighlightedItems: ensureTopInsetForOverlayHighlightedItems, customAnimationTransition: customListAnimationTransition), additionalScrollDistance, scrollToTop, { [weak self] in
            if let strongSelf = self {
                strongSelf.notifyTransitionCompletionListeners(transition: transition)
            }
        })
        
        var topBackgroundEdgeEffectNode: WallpaperEdgeEffectNode?
        if self.historyNode.rotated && !isOverlay {
            if let current = self.topBackgroundEdgeEffectNode {
                topBackgroundEdgeEffectNode = current
            } else {
                if let value = self.backgroundNode.makeEdgeEffectNode() {
                    topBackgroundEdgeEffectNode = value
                    self.topBackgroundEdgeEffectNode = value
                    value.isUserInteractionEnabled = false
                    self.historyNodeContainer.view.superview?.insertSubview(value.view, aboveSubview: self.messageTransitionNode.view)
                }
            }
        } else {
            if let topBackgroundEdgeEffectNode = self.topBackgroundEdgeEffectNode {
                self.topBackgroundEdgeEffectNode = nil
                topBackgroundEdgeEffectNode.view.removeFromSuperview()
            }
        }
        if let topBackgroundEdgeEffectNode {
            let topExtent: CGFloat = 34.0
            var blurFrame = CGRect(origin: CGPoint(), size: CGSize(width: layout.size.width, height: max(100.0, listInsets.bottom + topExtent)))
            blurFrame.origin.y = listInsets.bottom + topExtent - blurFrame.height
            transition.updateFrame(node: topBackgroundEdgeEffectNode, frame: blurFrame)
            topBackgroundEdgeEffectNode.update(
                rect: blurFrame,
                edge: WallpaperEdgeEffectEdge(edge: .top, size: 80.0),
                alpha: edgeEffectAlpha,
                blur: true,
                containerSize: wallpaperBounds.size,
                transition: transition
            )
        }
        
        self.updateHistoryScrollLock()
        
        let navigateButtonsSize = self.navigateButtons.updateLayout(transition: transition)
        var navigateButtonsMinY = layout.size.height - containerInsets.bottom - inputPanelsHeight - navigateButtonsSize.height - 20.0
        if let inputPanelFrame, let textInputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode, let floatingControlFrame = textInputPanelNode.floatingControlFrame {
            // Level with a control floating over the input panel (dictation's Enhance): the scroll button sits at the
            // bottom of the buttons. Before the band below is read, which depends on where they are.
            navigateButtonsMinY = inputPanelFrame.minY + floatingControlFrame.maxY - navigateButtonsSize.height
        }
        // iPhone Duo: beside a free bottom corner the input panel runs into the strip; the buttons follow it
        // (and keep the strip beside the column). Without corner blocks this is the plain safe inset.
        let navigateButtonsRightInset = sideColumnBandInsets(layout: layout, bandMinY: navigateButtonsMinY, bandMaxY: navigateButtonsMinY + navigateButtonsSize.height, column: sideColumnExtent).right
        var navigateButtonsFrame = CGRect(origin: CGPoint(x: layout.size.width - navigateButtonsRightInset - navigateButtonsSize.width - 8.0, y: navigateButtonsMinY), size: navigateButtonsSize)
        // Over the panels' right edge on iPad, which does not step in there.
        navigateButtonsFrame.origin.x -= chatBottomControlsCompactSideInset(bottomInset: containerInsets.bottom, deviceMetrics: layout.deviceMetrics)
        if case .overlay = self.chatPresentationInterfaceState.mode {
            navigateButtonsFrame = navigateButtonsFrame.offsetBy(dx: -8.0, dy: -8.0)
        }
        
        
        var apparentInputPanelFrame = inputPanelFrame
        let apparentSecondaryInputPanelFrame = secondaryInputPanelFrame
        var apparentInputBackgroundFrame = inputBackgroundFrame
        var apparentNavigateButtonsFrame = navigateButtonsFrame
        if case let .media(_, maybeExpanded, _) = self.chatPresentationInterfaceState.inputMode, let expanded = maybeExpanded, case .search = expanded, let inputPanelFrame = inputPanelFrame {
            let verticalOffset = -inputPanelFrame.height - 34.0
            apparentInputPanelFrame = inputPanelFrame.offsetBy(dx: 0.0, dy: verticalOffset)
            apparentInputBackgroundFrame.size.height -= verticalOffset
            apparentInputBackgroundFrame.origin.y += verticalOffset
            apparentNavigateButtonsFrame.origin.y += verticalOffset
        }
        
        if layout.additionalInsets.right > 0.0 {
            apparentNavigateButtonsFrame.origin.y -= 16.0
        }
        
        if !self.historyNode.rotated {
            apparentNavigateButtonsFrame = CGRect(origin: CGPoint(x: layout.size.width - layout.safeInsets.right - navigateButtonsSize.width - 6.0, y: insets.top + 6.0), size: navigateButtonsSize)
        }
        
        var isInputExpansionEnabled = false
        if case .media = self.chatPresentationInterfaceState.inputMode, inputNodeForState != nil {
            isInputExpansionEnabled = true
        }
        
        let previousInputPanelBackgroundFrame = self.inputPanelBackgroundNode.frame
        transition.updateFrame(node: self.inputPanelContainerNode, frame: CGRect(origin: CGPoint(), size: layout.size))
        self.inputPanelContainerNode.update(size: layout.size, scrollableDistance: max(0.0, maximumInputNodeHeight - layout.standardInputHeight), isExpansionEnabled: isInputExpansionEnabled, transition: transition)
        transition.updatePosition(node: self.inputPanelClippingNode, position: CGRect(origin: apparentInputBackgroundFrame.origin, size: layout.size).center, beginWithCurrentState: true)
        transition.updateBounds(node: self.inputPanelClippingNode, bounds: CGRect(origin: CGPoint(x: 0.0, y: apparentInputBackgroundFrame.origin.y), size: layout.size), beginWithCurrentState: true)
        transition.updatePosition(node: self.inputPanelOverlayNode, position: CGRect(origin: apparentInputBackgroundFrame.origin, size: layout.size).center, beginWithCurrentState: true)
        transition.updateBounds(node: self.inputPanelOverlayNode, bounds: CGRect(origin: CGPoint(x: 0.0, y: apparentInputBackgroundFrame.origin.y), size: layout.size), beginWithCurrentState: true)
        transition.updateFrame(node: self.inputPanelBackgroundNode, frame: apparentInputBackgroundFrame, beginWithCurrentState: true)
        
        if let headerPanelsComponentView = self.headerPanelsView?.view, let headerPanelsSize {
            sidePanelTopInset += 8.0
            let headerPanelsFrame = CGRect(origin: CGPoint(x: layout.safeInsets.left, y: sidePanelTopInset), size: headerPanelsSize)
            var headerPanelsTransition = ComponentTransition(transition)
            if headerPanelsComponentView.superview == nil {
                headerPanelsTransition.animateAlpha(view: headerPanelsComponentView, from: 0.0, to: 1.0)
                headerPanelsTransition.animateScale(view: headerPanelsComponentView, from: 0.001, to: 1.0)
                headerPanelsTransition = headerPanelsTransition.withAnimation(.none)
                self.floatingTopicsPanelContainer.view.addSubview(headerPanelsComponentView)
            }
            headerPanelsTransition.setFrame(view: headerPanelsComponentView, frame: headerPanelsFrame)
            sidePanelTopInset += headerPanelsSize.height + 2.0
        }
        
        if let footerPanelsComponentView = self.footerPanelsView?.view, let footerPanelsSize {
            // Sized to the band between the side insets, so centred in it (they differ beside iPhone Duo's side strip).
            let footerPanelsFrame = CGRect(origin: CGPoint(x: layout.safeInsets.left + floor((layout.size.width - layout.safeInsets.left - layout.safeInsets.right - footerPanelsSize.width) * 0.5), y: layout.size.height - (containerInsets.bottom + inputPanelsHeight + 8.0)), size: footerPanelsSize)
            var footerPanelsTransition = ComponentTransition(transition)
            if footerPanelsComponentView.superview == nil {
                footerPanelsTransition.animateAlpha(view: footerPanelsComponentView, from: 0.0, to: 1.0)
                footerPanelsTransition = footerPanelsTransition.withAnimation(.none)
                self.floatingTopicsPanelContainer.view.addSubview(footerPanelsComponentView)
            }
            footerPanelsTransition.setFrame(view: footerPanelsComponentView, frame: footerPanelsFrame)
        }
        
        let floatingTopicsPanelContainerFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: 0.0, height: layout.size.height))
        transition.updateFrame(node: self.floatingTopicsPanelContainer, frame: floatingTopicsPanelContainerFrame)
        if let floatingTopicsPanel = self.floatingTopicsPanel {
            let floatingTopicsPanelSize = floatingTopicsPanel.view.update(
                transition: immediatelyLayoutFloatingTopicsNodeAndAnimateAppearance ? .immediate : ComponentTransition(transition),
                component: AnyComponent<ChatSidePanelEnvironment>(floatingTopicsPanel.component),
                environment: {
                    ChatSidePanelEnvironment(insets: UIEdgeInsets(
                        top: 0.0,
                        left: layout.safeInsets.left,
                        bottom: containerInsets.bottom + inputPanelsHeight + 8.0,
                        right: layout.safeInsets.right
                    ))
                },
                containerSize: CGSize(width: layout.size.width - layout.safeInsets.left - layout.safeInsets.right, height: layout.size.height - sidePanelTopInset)
            )
            
            let floatingTopicsPanelFrame = CGRect(origin: CGPoint(x: layout.safeInsets.left, y: sidePanelTopInset), size: floatingTopicsPanelSize)
            if let floatingTopicsPanelView = floatingTopicsPanel.view.view {
                if floatingTopicsPanelView.superview == nil {
                    self.floatingTopicsPanelContainer.view.addSubview(floatingTopicsPanelView)
                }
                if immediatelyLayoutFloatingTopicsNodeAndAnimateAppearance {
                    floatingTopicsPanelView.frame = floatingTopicsPanelFrame
                    transition.animatePositionAdditive(layer: floatingTopicsPanelView.layer, offset: CGPoint(x: -100.0 - floatingTopicsPanelFrame.minX, y: 0.0))
                } else {
                    transition.updateFrame(view: floatingTopicsPanelView, frame: floatingTopicsPanelFrame)
                }
            }
        }
        if let dismissedFloatingTopicsPanel, let dismissedFloatingTopicsPanelView = dismissedFloatingTopicsPanel.view.view {
            transition.updateFrame(view: dismissedFloatingTopicsPanelView, frame: dismissedFloatingTopicsPanelView.frame.offsetBy(dx: -dismissedFloatingTopicsPanelView.frame.minX - 100.0, dy: 0.0), completion: { [weak dismissedFloatingTopicsPanelView] _ in
                dismissedFloatingTopicsPanelView?.removeFromSuperview()
            })
        }
        
        transition.updateFrame(node: self.contentDimNode, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: layout.size.width, height: apparentInputBackgroundFrame.origin.y)))
        
        let intrinsicInputPanelBackgroundNodeSize = CGSize(width: apparentInputBackgroundFrame.size.width, height: apparentInputBackgroundFrame.size.height)
        self.intrinsicInputPanelBackgroundNodeSize = intrinsicInputPanelBackgroundNodeSize
        
        self.inputPanelBottomBackgroundSeparatorBaseOffset = intrinsicInputPanelBackgroundNodeSize.height
        
        transition.updateFrame(node: self.navigateButtons, frame: apparentNavigateButtonsFrame)
        self.navigateButtons.update(rect: apparentNavigateButtonsFrame, within: layout.size, transition: transition)

        if self.isCompanionEligible && self.historyNode.rotated {
            let companionSize = CGSize(width: 119.0, height: 119.0)
            // Top-right, below the navigation bar and the header panels (a pinned message); it follows them.
            let companionMinY = sidePanelTopInset + 4.0
            let companionRightInset = sideColumnBandInsets(layout: layout, bandMinY: companionMinY, bandMaxY: companionMinY + companionSize.height, column: sideColumnExtent).right
            // The character stands left of its frame's centre with margins around it; the frame runs past the edge
            // so the character itself keeps the header panels' right margin.
            // A wider figure keeps its right edge where the regular duck's is: its frame moves left by the extra half
            // width it draws (the regular duck draws about 0.8 of the frame).
            let companionWiden = max(0.0, (self.companionView?.characterWidthScale ?? 1.0) - 1.0) * companionSize.width * 0.4
            let companionFrame = CGRect(origin: CGPoint(x: layout.size.width - companionRightInset - companionSize.width * 0.88 - companionWiden, y: companionMinY), size: companionSize)
            let companionView: ChatCompanionView
            if let current = self.companionView {
                companionView = current
                transition.updateFrame(view: companionView, frame: companionFrame)
            } else {
                companionView = ChatCompanionView(frame: companionFrame, mode: .chat, look: self.companionLook)
                companionView.edge = .right
                // Its swipe tucks it away: the back swipe keeps to the screen's edge when a touch starts on it (only the
                // character takes touches, so the rest of its frame is not affected).
                companionView.disablesInteractiveTransitionGestureRecognizer = true
                companionView.userTypingTargetProvider = { [weak self] in
                    return self?.companionCaretTarget()
                }
                companionView.scrollSwayProvider = { [weak self] time in
                    return self?.historyNode.scrollSway?(time)
                }
                companionView.longPressed = { [weak self] in
                    self?.openCompanionSettings()
                }
                companionView.characterWidthScaleUpdated = { [weak self] animated in
                    self?.requestLayout(animated ? .animated(duration: 0.3, curve: .spring) : .immediate)
                }
                self.companionView = companionView
                self.contentContainerNode.contentNode.view.insertSubview(companionView, belowSubview: self.navigateButtons.view)
                companionView.setIsVisible(self.companionIsVisible)
            }
            self.updateCompanionTypingTargets()
        } else if let companionView = self.companionView {
            self.companionView = nil
            companionView.setIsVisible(false)
            companionView.removeFromSuperview()
        }
        
        if let secondaryInputPanelNode = self.secondaryInputPanelNode, let apparentSecondaryInputPanelFrame = apparentSecondaryInputPanelFrame, !secondaryInputPanelNode.frame.equalTo(apparentSecondaryInputPanelFrame) {
            if immediatelyLayoutSecondaryInputPanelAndAnimateAppearance {
                secondaryInputPanelNode.frame = apparentSecondaryInputPanelFrame.offsetBy(dx: 0.0, dy: apparentSecondaryInputPanelFrame.height + previousInputPanelBackgroundFrame.maxY - apparentSecondaryInputPanelFrame.maxY)
                secondaryInputPanelNode.alpha = 0.0
            }
            
            transition.updateFrame(node: secondaryInputPanelNode, frame: apparentSecondaryInputPanelFrame)
            transition.updateAlpha(node: secondaryInputPanelNode, alpha: 1.0)
            
            if let viewForOverlayContent = secondaryInputPanelNode.viewForOverlayContent {
                if inputPanelNodeHandlesTransition {
                    viewForOverlayContent.frame = apparentSecondaryInputPanelFrame
                } else {
                    transition.updateFrame(view: viewForOverlayContent, frame: apparentSecondaryInputPanelFrame)
                }
            }
        }
        
        if let accessoryPanelNode = self.accessoryPanelNode, let accessoryPanelFrame = accessoryPanelFrame, !accessoryPanelNode.frame.equalTo(accessoryPanelFrame) {
            if immediatelyLayoutAccessoryPanelAndAnimateAppearance {
                var startAccessoryPanelFrame = accessoryPanelFrame
                startAccessoryPanelFrame.origin.y = previousInputPanelOrigin.y
                accessoryPanelNode.frame = startAccessoryPanelFrame
                accessoryPanelNode.alpha = 0.0
            }
            
            transition.updateFrame(node: accessoryPanelNode, frame: accessoryPanelFrame)
            transition.updateAlpha(node: accessoryPanelNode, alpha: 1.0)
        }
        
        let inputContextPanelsFrame = CGRect(origin: CGPoint(x: 0.0, y: insets.top), size: CGSize(width: layout.size.width, height: max(0.0, layout.size.height - insets.top)))
        let inputContextPanelsOverMainPanelFrame = CGRect(origin: CGPoint(x: 0.0, y: insets.top), size: CGSize(width: layout.size.width, height: max(0.0, layout.size.height - insets.bottom - (inputPanelSize == nil ? CGFloat(0.0) : inputPanelSize!.height) - insets.top)))
        
        if let inputContextPanelNode = self.inputContextPanelNode {
            let panelFrame = inputContextPanelNode.placement == .overTextInput ? inputContextPanelsOverMainPanelFrame : inputContextPanelsFrame
            if immediatelyLayoutInputContextPanelAndAnimateAppearance {
                inputContextPanelNode.frame = panelFrame
                if let emojisPanelNode = inputContextPanelNode as? EmojisChatInputContextPanelNode {
                    emojisPanelNode.cursorAnchorX = self.textInputPanelNode?.currentCaretRect(in: emojisPanelNode.view)?.midX
                }
                inputContextPanelNode.coveredBottomInset = insets.bottom
                inputContextPanelNode.updateLayout(size: panelFrame.size, leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right, bottomInset: insets.bottom + inputPanelsHeight + 8.0, transition: .immediate, interfaceState: self.chatPresentationInterfaceState)
            }

            transition.updateFrame(node: inputContextPanelNode, frame: panelFrame)
            if let emojisPanelNode = inputContextPanelNode as? EmojisChatInputContextPanelNode {
                emojisPanelNode.cursorAnchorX = self.textInputPanelNode?.currentCaretRect(in: emojisPanelNode.view)?.midX
            }
            inputContextPanelNode.coveredBottomInset = insets.bottom
            inputContextPanelNode.updateLayout(size: panelFrame.size, leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right, bottomInset: insets.bottom + inputPanelsHeight + 8.0, transition: transition, interfaceState: self.chatPresentationInterfaceState)
        }
        
        if let overlayContextPanelNode = self.overlayContextPanelNode {
            let panelFrame = overlayContextPanelNode.placement == .overTextInput ? inputContextPanelsOverMainPanelFrame : inputContextPanelsFrame
            if immediatelyLayoutOverlayContextPanelAndAnimateAppearance {
                overlayContextPanelNode.frame = panelFrame
                overlayContextPanelNode.updateLayout(size: panelFrame.size, leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right, bottomInset: 0.0, transition: .immediate, interfaceState: self.chatPresentationInterfaceState)
            } else if !overlayContextPanelNode.frame.equalTo(panelFrame) {
                transition.updateFrame(node: overlayContextPanelNode, frame: panelFrame)
                overlayContextPanelNode.updateLayout(size: panelFrame.size, leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right, bottomInset: 0.0, transition: transition, interfaceState: self.chatPresentationInterfaceState)
            }
        }
        
        if let inputNode = self.inputNode, let effectiveInputNodeHeight = effectiveInputNodeHeight, let inputNodeHeightAndOverflow = inputNodeHeightAndOverflow {
            let inputNodeHeight = effectiveInputNodeHeight + inputNodeHeightAndOverflow.1
            let inputNodeFrame = CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - inputNodeHeight), size: CGSize(width: layout.size.width, height: inputNodeHeight))
            if immediatelyLayoutInputNodeAndAnimateAppearance {
                var adjustedForPreviousInputHeightFrame = inputNodeFrame
                let heightDifference = inputNodeHeight
                adjustedForPreviousInputHeightFrame.origin.y += heightDifference
                inputNode.frame = adjustedForPreviousInputHeightFrame
                transition.updateFrame(node: inputNode, frame: inputNodeFrame)
                
                inputNode.updateAbsoluteRect(inputNodeFrame, within: layout.size, transition: transition)
                
                if let externalTopPanelContainer = inputNode.externalTopPanelContainer {
                    externalTopPanelContainer.frame = CGRect(origin: adjustedForPreviousInputHeightFrame.offsetBy(dx: 0.0, dy: 0.0).origin, size: CGSize(width: adjustedForPreviousInputHeightFrame.width, height: 0.0))
                    transition.updateFrame(view: externalTopPanelContainer, frame: CGRect(origin: inputNodeFrame.origin, size: CGSize(width: inputNodeFrame.width, height: 0.0)))
                }
            } else {
                transition.updateFrame(node: inputNode, frame: inputNodeFrame)
                if let externalTopPanelContainer = inputNode.externalTopPanelContainer {
                    transition.updateFrame(view: externalTopPanelContainer, frame: CGRect(origin: inputNodeFrame.origin, size: CGSize(width: inputNodeFrame.width, height: 0.0)))
                }
            }
        }
        
        if let inputPanelNode = self.inputPanelNode, let apparentInputPanelFrame = apparentInputPanelFrame, !inputPanelNode.frame.equalTo(apparentInputPanelFrame) {
            if immediatelyLayoutInputPanelAndAnimateAppearance {
                inputPanelNode.frame = apparentInputPanelFrame.offsetBy(dx: 0.0, dy: apparentInputPanelFrame.height + previousInputPanelBackgroundFrame.maxY - apparentInputBackgroundFrame.maxY)
                inputPanelNode.alpha = 0.0
            }
            if !transition.isAnimated {
                inputPanelNode.layer.removeAllAnimations()
            }
            if inputPanelNodeHandlesTransition {
                inputPanelNode.frame = apparentInputPanelFrame
                inputPanelNode.alpha = 1.0
                inputPanelNode.updateAbsoluteRect(apparentInputPanelFrame, within: layout.size, transition: .immediate)
            } else {
                transition.updateFrame(node: inputPanelNode, frame: apparentInputPanelFrame)
                transition.updateAlpha(node: inputPanelNode, alpha: 1.0)
                inputPanelNode.updateAbsoluteRect(apparentInputPanelFrame, within: layout.size, transition: transition)
            }
            
            if let viewForOverlayContent = inputPanelNode.viewForOverlayContent {
                if inputPanelNodeHandlesTransition {
                    viewForOverlayContent.frame = apparentInputPanelFrame
                } else {
                    transition.updateFrame(view: viewForOverlayContent, frame: apparentInputPanelFrame)
                }
            }
        }
        
        if let dismissedInputPanelNode = dismissedInputPanelNode, dismissedInputPanelNode !== self.secondaryInputPanelNode {
            var frameCompleted = false
            var alphaCompleted = false
            self.currentDismissedInputPanelNode = dismissedInputPanelNode
            let completed = { [weak self, weak dismissedInputPanelNode] in
                guard let strongSelf = self, let dismissedInputPanelNode = dismissedInputPanelNode else {
                    return
                }
                if strongSelf.currentDismissedInputPanelNode === dismissedInputPanelNode {
                    strongSelf.currentDismissedInputPanelNode = nil
                }
                if strongSelf.inputPanelNode === dismissedInputPanelNode {
                    return
                }
                if frameCompleted && alphaCompleted {
                    dismissedInputPanelNode.removeFromSupernode()
                }
            }
            let transitionTargetY = layout.size.height - insets.bottom
            transition.updateFrame(node: dismissedInputPanelNode, frame: CGRect(origin: CGPoint(x: 0.0, y: transitionTargetY), size: dismissedInputPanelNode.frame.size), completion: { _ in
                frameCompleted = true
                completed()
            })
            
            transition.updateAlpha(node: dismissedInputPanelNode, alpha: 0.0, completion: { _ in
                alphaCompleted = true
                completed()
            })
            
            dismissedInputPanelNode.viewForOverlayContent?.removeFromSuperview()
        }
        
        if let dismissedSecondaryInputPanelNode = dismissedSecondaryInputPanelNode, dismissedSecondaryInputPanelNode !== self.inputPanelNode {
            var frameCompleted = false
            var alphaCompleted = false
            let completed = { [weak self, weak dismissedSecondaryInputPanelNode] in
                if let strongSelf = self, let dismissedSecondaryInputPanelNode = dismissedSecondaryInputPanelNode, strongSelf.secondaryInputPanelNode === dismissedSecondaryInputPanelNode {
                    return
                }
                if frameCompleted && alphaCompleted {
                    dismissedSecondaryInputPanelNode?.removeFromSupernode()
                }
            }
            let transitionTargetY = layout.size.height - insets.bottom
            transition.updateFrame(node: dismissedSecondaryInputPanelNode, frame: CGRect(origin: CGPoint(x: 0.0, y: transitionTargetY), size: dismissedSecondaryInputPanelNode.frame.size), completion: { _ in
                frameCompleted = true
                completed()
            })
            
            transition.updateAlpha(node: dismissedSecondaryInputPanelNode, alpha: 0.0, completion: { _ in
                alphaCompleted = true
                completed()
            })
            
            dismissedSecondaryInputPanelNode.viewForOverlayContent?.removeFromSuperview()
        }
        
        if let dismissedAccessoryPanelNode = dismissedAccessoryPanelNode {
            var frameCompleted = false
            var alphaCompleted = false
            let completed = { [weak dismissedAccessoryPanelNode] in
                if frameCompleted && alphaCompleted {
                    dismissedAccessoryPanelNode?.removeFromSupernode()
                }
            }
            var transitionTargetY = layout.size.height - insets.bottom
            if let inputPanelFrame = inputPanelFrame {
                transitionTargetY = inputPanelFrame.minY
            }

            dismissedAccessoryPanelNode.animateOut()
            dismissedAccessoryPanelNode.originalFrameBeforeDismissed = dismissedAccessoryPanelNode.frame

            transition.updateFrame(node: dismissedAccessoryPanelNode, frame: CGRect(origin: CGPoint(x: 0.0, y: transitionTargetY), size: dismissedAccessoryPanelNode.frame.size), completion: { _ in
                frameCompleted = true
                completed()
            })
            
            transition.updateAlpha(node: dismissedAccessoryPanelNode, alpha: 0.0, completion: { _ in
                alphaCompleted = true
                completed()
            })
        }
        
        if let dismissedInputContextPanelNode = dismissedInputContextPanelNode {
            var frameCompleted = false
            var animationCompleted = false
            let completed = { [weak dismissedInputContextPanelNode] in
                if let dismissedInputContextPanelNode = dismissedInputContextPanelNode, frameCompleted, animationCompleted {
                    dismissedInputContextPanelNode.removeFromSupernode()
                }
            }
            let panelFrame = dismissedInputContextPanelNode.placement == .overTextInput ? inputContextPanelsOverMainPanelFrame : inputContextPanelsFrame
            if !dismissedInputContextPanelNode.frame.equalTo(panelFrame) {
                dismissedInputContextPanelNode.updateLayout(size: panelFrame.size, leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right, bottomInset: 0.0, transition: transition, interfaceState: self.chatPresentationInterfaceState)
                transition.updateFrame(node: dismissedInputContextPanelNode, frame: panelFrame, completion: { _ in
                    frameCompleted = true
                    completed()
                })
            } else {
                frameCompleted = true
            }
            
            dismissedInputContextPanelNode.animateOut(completion: {
                animationCompleted = true
                completed()
            })
        }
        
        if let dismissedOverlayContextPanelNode = dismissedOverlayContextPanelNode {
            var frameCompleted = false
            var animationCompleted = false
            let completed = { [weak dismissedOverlayContextPanelNode] in
                if let dismissedOverlayContextPanelNode = dismissedOverlayContextPanelNode, frameCompleted, animationCompleted {
                    dismissedOverlayContextPanelNode.removeFromSupernode()
                }
            }
            let panelFrame = inputContextPanelsFrame
            if false && !dismissedOverlayContextPanelNode.frame.equalTo(panelFrame) {
                transition.updateFrame(node: dismissedOverlayContextPanelNode, frame: panelFrame, completion: { _ in
                    frameCompleted = true
                    completed()
                })
            } else {
                frameCompleted = true
            }
            
            dismissedOverlayContextPanelNode.animateOut(completion: {
                animationCompleted = true
                completed()
            })
        }
        
        if let disappearingNode = self.disappearingNode {
            let targetY: CGFloat
            if restingBottomInset.isLess(than: insets.bottom) {
                targetY = layout.size.height - insets.bottom
            } else {
                targetY = layout.size.height
            }
            transition.updateFrame(node: disappearingNode, frame: CGRect(origin: CGPoint(x: 0.0, y: targetY), size: CGSize(width: layout.size.width, height: max(insets.bottom, disappearingNode.bounds.size.height))))
        }
        if let dismissedInputNode = dismissedInputNode {
            self.disappearingNode = dismissedInputNode
            let targetY = layout.size.height
            
            if let dismissedInputNodeExternalTopPanelContainer = dismissedInputNodeExternalTopPanelContainer {
                transition.updateFrame(view: dismissedInputNodeExternalTopPanelContainer, frame: CGRect(origin: CGPoint(x: 0.0, y: targetY), size: CGSize(width: layout.size.width, height: 0.0)), force: true, completion: { [weak self, weak dismissedInputNodeExternalTopPanelContainer] completed in
                    if let strongSelf = self, let dismissedInputNodeExternalTopPanelContainer = dismissedInputNodeExternalTopPanelContainer {
                        if strongSelf.inputNode?.externalTopPanelContainer !== dismissedInputNodeExternalTopPanelContainer {
                            dismissedInputNodeExternalTopPanelContainer.alpha = 0.0
                            dismissedInputNodeExternalTopPanelContainer.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, completion: { [weak dismissedInputNodeExternalTopPanelContainer] completed in
                                if completed, let strongSelf = self, let dismissedInputNodeExternalTopPanelContainer = dismissedInputNodeExternalTopPanelContainer {
                                    if strongSelf.inputNode?.externalTopPanelContainer !== dismissedInputNodeExternalTopPanelContainer {
                                        dismissedInputNodeExternalTopPanelContainer.removeFromSuperview()
                                    }
                                }
                            })
                        }
                    }
                })
            }
            
            transition.updateFrame(node: dismissedInputNode, frame: CGRect(origin: CGPoint(x: 0.0, y: targetY), size: CGSize(width: layout.size.width, height: max(insets.bottom, dismissedInputNode.bounds.size.height))), force: true, completion: { [weak self, weak dismissedInputNode] completed in
                if let dismissedInputNode = dismissedInputNode {
                    if let strongSelf = self {
                        if strongSelf.disappearingNode === dismissedInputNode {
                            strongSelf.disappearingNode = nil
                        }
                        if strongSelf.inputNode !== dismissedInputNode {
                            dismissedInputNode.alpha = 0.0
                            dismissedInputNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, completion: { [weak dismissedInputNode] completed in
                                if completed, let strongSelf = self, let dismissedInputNode = dismissedInputNode {
                                    if strongSelf.inputNode !== dismissedInputNode {
                                        dismissedInputNode.removeFromSupernode()
                                    }
                                }
                            })
                        }
                    } else {
                        dismissedInputNode.removeFromSupernode()
                    }
                }
            })
        }
        
        if let dismissAsOverlayCompletion = self.dismissAsOverlayCompletion {
            self.dismissAsOverlayCompletion = nil
            transition.updateBounds(node: self.navigateButtons, bounds: self.navigateButtons.bounds, force: true, completion: { _ in
                dismissAsOverlayCompletion()
            })
        }
        
        if let scheduledAnimateInAsOverlayFromNode = self.scheduledAnimateInAsOverlayFromNode {
            self.scheduledAnimateInAsOverlayFromNode = nil
            self.bounds = CGRect(origin: CGPoint(), size: self.bounds.size)
            let animatedTransition: ContainedViewLayoutTransition
            if case .animated = protoTransition {
                animatedTransition = protoTransition
            } else {
                animatedTransition = .animated(duration: 0.4, curve: .spring)
            }
            self.performAnimateInAsOverlay(from: scheduledAnimateInAsOverlayFromNode, transition: animatedTransition)
        }
        
        self.updatePlainInputSeparator(transition: transition)
        
        var displayInlineSearch = false
        if self.chatPresentationInterfaceState.displayHistoryFilterAsList {
            if self.chatPresentationInterfaceState.historyFilter != nil || self.chatPresentationInterfaceState.search?.resultsState != nil {
                displayInlineSearch = true
            }
            if self.alwaysShowSearchResultsAsList {
                displayInlineSearch = true
            }
            if case .peer(self.context.account.peerId) = self.chatPresentationInterfaceState.chatLocation {
                displayInlineSearch = true
            }
        }
        if self.chatLocation.threadId == nil, let channel = self.chatPresentationInterfaceState.renderedPeer?.peer as? TelegramChannel, channel.isMonoForum, let linkedMonoforumId = channel.linkedMonoforumId, let mainChannel = self.chatPresentationInterfaceState.renderedPeer?.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
            if self.chatPresentationInterfaceState.search != nil {
                displayInlineSearch = true
            }
        }
        
        var showNavigateButtons = true
        if let _ = self.chatPresentationInterfaceState.inputTextPanelState.mediaRecordingState {
            showNavigateButtons = false
        }
        if self.chatPresentationInterfaceState.displayHistoryFilterAsList {
            showNavigateButtons = false
        }
        if let _ = self.chatPresentationInterfaceState.focusedPollAddOptionMessageId {
            showNavigateButtons = false
        }
        
        if let inlineSearchResultsScrollingState = self.inlineSearchResultsScrollingState {
            if let search = self.chatPresentationInterfaceState.search {
                if search.domain != inlineSearchResultsScrollingState.domain || search.query != inlineSearchResultsScrollingState.query {
                    self.inlineSearchResultsScrollingState = nil
                }
            } else {
                self.inlineSearchResultsScrollingState = nil
            }
        }
        
        if displayInlineSearch {
            let peerId = self.chatPresentationInterfaceState.chatLocation.peerId
            
            let inlineSearchResults: ComponentView<Empty>
            var inlineSearchResultsTransition = ComponentTransition(transition)
            if let current = self.inlineSearchResults {
                inlineSearchResults = current
            } else {
                inlineSearchResultsTransition = inlineSearchResultsTransition.withAnimation(.none)
                inlineSearchResults = ComponentView()
                self.inlineSearchResults = inlineSearchResults
            }
            
            let mappedContents: ChatInlineSearchResultsListComponent.Contents
            if let _ = self.chatPresentationInterfaceState.search?.resultsState {
                mappedContents = .search(query: self.chatPresentationInterfaceState.search?.query ?? "", includeSavedPeers: self.alwaysShowSearchResultsAsList && self.includeSavedPeersInSearchResults)
            } else if let historyFilter = self.chatPresentationInterfaceState.historyFilter {
                mappedContents = .tag(historyFilter.customTag)
            } else if let search = self.chatPresentationInterfaceState.search, self.alwaysShowSearchResultsAsList {
                if !search.query.isEmpty {
                    mappedContents = .search(query: search.query, includeSavedPeers: self.alwaysShowSearchResultsAsList && self.includeSavedPeersInSearchResults)
                } else {
                    mappedContents = .empty
                }
            } else if self.chatLocation.threadId == nil, let channel = self.chatPresentationInterfaceState.renderedPeer?.peer as? TelegramChannel, channel.isMonoForum, let linkedMonoforumId = channel.linkedMonoforumId, let mainChannel = self.chatPresentationInterfaceState.renderedPeer?.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
                mappedContents = .monoforumChats(query: self.chatPresentationInterfaceState.search?.query ?? "")
            } else if case .peer(self.context.account.peerId) = self.chatPresentationInterfaceState.chatLocation {
                mappedContents = .tag(MemoryBuffer())
            } else {
                mappedContents = .empty
            }
            
            if case .empty = mappedContents {
            } else {
                showNavigateButtons = false
            }
            
            let context = self.context
            let chatLocation = self.chatLocation
            
            var supportGroupsResultsByChat = false
            if context.supportContext != nil, case let .customChatContents(contents) = self.chatPresentationInterfaceState.subject, case .hashTagSearch(publicPosts: false) = contents.kind {
                supportGroupsResultsByChat = true
            }
            
            let _ = inlineSearchResults.update(
                transition: inlineSearchResultsTransition,
                component: AnyComponent(ChatInlineSearchResultsListComponent(
                    context: self.context,
                    presentation: ChatInlineSearchResultsListComponent.Presentation(
                        theme: self.chatPresentationInterfaceState.theme,
                        strings: self.chatPresentationInterfaceState.strings,
                        chatListFontSize: self.chatPresentationInterfaceState.fontSize,
                        dateTimeFormat: self.chatPresentationInterfaceState.dateTimeFormat,
                        nameSortOrder: self.chatPresentationInterfaceState.nameDisplayOrder,
                        nameDisplayOrder: self.chatPresentationInterfaceState.nameDisplayOrder
                    ),
                    peerId: peerId,
                    contents: mappedContents,
                    insets: childContentInsets,
                    inputHeight: layout.inputHeight ?? 0.0,
                    showEmptyResults: self.showListEmptyResults,
                    supportGroupsResultsByChat: supportGroupsResultsByChat,
                    initialScrollingState: self.inlineSearchResultsScrollingState?.state,
                    messageSelected: { [weak self] message in
                        guard let self else {
                            return
                        }
                        
                        if case let .customChatContents(contents) = self.chatPresentationInterfaceState.subject, case .hashTagSearch = contents.kind {
                            self.controller?.navigateToMessage(
                                from: message.id,
                                to: .index(message.index),
                                scrollPosition: .center(.bottom),
                                rememberInStack: false,
                                forceInCurrentChat: false,
                                forceNew: true,
                                animated: true
                            )
                        } else if let historyFilter = self.chatPresentationInterfaceState.historyFilter, let reaction = ReactionsMessageAttribute.reactionFromMessageTag(tag: historyFilter.customTag), let peerId = self.chatLocation.peerId, historyFilter.isActive {
                            let _ = (self.context.engine.messages.searchMessages(
                                location: .peer(peerId: peerId, fromId: nil, tags: nil, reactions: [reaction], threadId: self.chatLocation.threadId, minDate: nil, maxDate: nil),
                                query: "",
                                state: nil,
                                centerId: message.id
                            )
                            |> take(1)
                            |> deliverOnMainQueue).startStandalone(next: { [weak self] results, searchState in
                                guard let self else {
                                    return
                                }
                                
                                let messageIndices = results.messages.map({ $0.index }).sorted()
                                var currentIndex = messageIndices.last
                                for index in messageIndices {
                                    if index.id >= message.id {
                                        currentIndex = index
                                        break
                                    }
                                }
                                
                                self.controller?.updateChatPresentationInterfaceState(animated: false, interactive: false, { state in
                                    guard var filter = state.historyFilter, let reaction = ReactionsMessageAttribute.reactionFromMessageTag(tag: filter.customTag) else {
                                        return state
                                    }
                                    filter.isActive = false
                                    return state.updatedHistoryFilter(filter).updatedSearch(ChatSearchData(
                                        query: "",
                                        domain: .tag(reaction),
                                        domainSuggestionContext: .none,
                                        resultsState: ChatSearchResultsState(
                                            messageIndices: messageIndices,
                                            currentId: currentIndex?.id,
                                            state: searchState,
                                            totalCount: results.totalCount,
                                            completed: results.completed
                                        )
                                    ))
                                })
                                
                                let _ = (self.historyNode.isReady
                                |> filter { $0 }
                                |> take(1)
                                |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
                                    guard let self else {
                                        return
                                    }
                                    
                                    self.controller?.navigateToMessage(
                                        from: nil,
                                        to: .index(message.index),
                                        scrollPosition: .center(.bottom),
                                        rememberInStack: false,
                                        forceInCurrentChat: true,
                                        animated: true
                                    )
                                    self.controller?.alwaysShowSearchResultsAsList = false
                                    self.alwaysShowSearchResultsAsList = false
                                    self.controller?.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                                        return state.updatedDisplayHistoryFilterAsList(false)
                                    })
                                })
                            })
                        } else {
                            self.controller?.navigateToMessage(
                                from: nil,
                                to: .index(message.index),
                                scrollPosition: .center(.bottom),
                                rememberInStack: false,
                                forceInCurrentChat: true,
                                animated: true
                            )
                            self.controller?.alwaysShowSearchResultsAsList = false
                            self.alwaysShowSearchResultsAsList = false
                            self.controller?.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                                var state = state
                                state = state.updatedDisplayHistoryFilterAsList(false)
                                if let search = state.search, let resultsState = search.resultsState, let currentId = chatSearchResultsCurrentId(selecting: message.id, in: resultsState.messageIndices) {
                                    state = state.updatedSearch(search.withUpdatedResultsState(ChatSearchResultsState(messageIndices: resultsState.messageIndices, currentId: currentId, state: resultsState.state, totalCount: resultsState.totalCount, completed: resultsState.completed)))
                                }
                                if let channel = state.renderedPeer?.peer as? TelegramChannel, channel.isMonoForum, let linkedMonoforumId = channel.linkedMonoforumId, let mainChannel = self.chatPresentationInterfaceState.renderedPeer?.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
                                    state = state.updatedSearch(nil)
                                }
                                return state
                            })
                        }
                    },
                    peerSelected: { [weak self] peer in
                        guard let self else {
                            return
                        }
                        
                        if let channel = self.chatPresentationInterfaceState.renderedPeer?.peer as? TelegramChannel, channel.isMonoForum {
                            self.interfaceInteraction?.updateChatLocationThread(peer.id.toInt64(), nil)
                            
                            self.controller?.updateChatPresentationInterfaceState(animated: true, interactive: true, { current in
                                return current.updatedSearch(nil)
                            })
                        } else {
                            guard let navigationController = self.controller?.navigationController as? NavigationController else {
                                return
                            }
                            self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                                navigationController: navigationController,
                                context: self.context,
                                chatLocation: .replyThread(ChatReplyThreadMessage(
                                    peerId: self.context.account.peerId,
                                    threadId: peer.id.toInt64(),
                                    channelMessageId: nil,
                                    isChannelPost: false,
                                    isForumPost: false,
                                    isMonoforumPost: false,
                                    maxMessage: nil,
                                    maxReadIncomingMessageId: nil,
                                    maxReadOutgoingMessageId: nil,
                                    unreadCount: 0,
                                    initialFilledHoles: IndexSet(),
                                    initialAnchor: .automatic,
                                    isNotAvailable: false
                                )),
                                subject: nil,
                                keepStack: .always
                            ))
                        }
                    },
                    loadTagMessages: { tag, index in
                        let input: ChatHistoryLocationInput
                        if let index {
                            input = ChatHistoryLocationInput(
                                content: .Navigation(
                                    index: .message(index),
                                    anchorIndex: .message(index),
                                    count: 45,
                                    highlight: false
                                ),
                                id: 0
                            )
                        } else {
                            input = ChatHistoryLocationInput(
                                content: .Initial(count: 45),
                                id: 0
                            )
                        }
                        
                        return chatHistoryViewForLocation(
                            input,
                            ignoreMessagesInTimestampRange: nil,
                            ignoreMessageIds: Set(),
                            context: context,
                            chatLocation: chatLocation,
                            chatLocationContextHolder: Atomic(value: nil),
                            scheduled: false,
                            fixedCombinedReadStates: nil,
                            tag: tag.length == 0 ? nil : .customTag(tag, nil),
                            appendMessagesFromTheSameGroup: false,
                            additionalData: []
                        )
                        |> mapToSignal { viewUpdate -> Signal<MessageHistoryView, NoError> in
                            switch viewUpdate {
                            case .Loading:
                                return .complete()
                            case let .HistoryView(view, _, _, _, _, _, _):
                                return .single(view)
                            }
                        }
                    },
                    getSearchResult: { [weak self] in
                        guard let self, let controller = self.controller else {
                            return nil
                        }
                        return controller.searchResult.get()
                        |> map { result in
                            return result?.0
                        }
                    },
                    getSavedPeers: { [weak self] query in
                        guard let self else {
                            return nil
                        }
                        let strings = self.chatPresentationInterfaceState.strings
                        let foundLocalPeers = context.engine.messages.searchLocalSavedMessagesPeers(peerId: context.account.peerId, query: query.lowercased(), indexNameMapping: [
                            context.account.peerId: [
                                PeerIndexNameRepresentation.title(title: strings.DialogList_MyNotes.lowercased(), addressNames: []),
                                PeerIndexNameRepresentation.title(title: "my notes".lowercased(), addressNames: [])
                            ],
                            PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2666000)): [
                                PeerIndexNameRepresentation.title(title: strings.ChatList_AuthorHidden.lowercased(), addressNames: [])
                            ]
                        ])
                        |> map { peers -> [(EnginePeer, MessageIndex?)] in
                            return peers.map { peer in
                                return (peer, nil)
                            }
                        }
                        return foundLocalPeers
                    },
                    getChats: { [weak self] query in
                        guard let self else {
                            return nil
                        }
                        guard let peer = self.chatPresentationInterfaceState.renderedPeer?.peer else {
                            return nil
                        }
                        if !peer.isForumOrMonoForum {
                            return nil
                        }
                        
                        let threadListSignal: Signal<EngineChatList, NoError> = context.sharedContext.subscribeChatListData(context: self.context, location: peer.isMonoForum ? .savedMessagesChats(peerId: peer.id) : .forum(peerId: peer.id))
                        
                        return threadListSignal |> map(Optional.init)
                    },
                    loadMoreSearchResults: { [weak self] in
                        guard let self, let controller = self.controller else {
                            return
                        }
                        
                        if case let .customChatContents(contents) = self.chatPresentationInterfaceState.subject {
                            contents.loadMore()
                        } else {
                            guard let currentSearchState = controller.searchState, let currentResultsState = controller.presentationInterfaceState.search?.resultsState else {
                                return
                            }
                            
                            self.loadMoreSearchResultsDisposable?.dispose()
                            self.loadMoreSearchResultsDisposable = (self.context.engine.messages.searchMessages(location: currentSearchState.location, query: currentSearchState.query, state: currentResultsState.state)
                            |> deliverOnMainQueue).startStrict(next: { [weak self] results, updatedState in
                                guard let self, let controller = self.controller else {
                                    return
                                }
                                
                                controller.searchResult.set(.single((results, updatedState, currentSearchState.location)))
                                
                                var navigateIndex: MessageIndex?
                                controller.updateChatPresentationInterfaceState(animated: true, interactive: true, { current in
                                    if let data = current.search {
                                        let messageIndices = results.messages.map({ $0.index }).sorted()
                                        var currentIndex = messageIndices.last
                                        if let previousResultId = data.resultsState?.currentId {
                                            for index in messageIndices {
                                                if index.id >= previousResultId {
                                                    currentIndex = index
                                                    break
                                                }
                                            }
                                        }
                                        navigateIndex = currentIndex
                                        return current.updatedSearch(data.withUpdatedResultsState(ChatSearchResultsState(messageIndices: messageIndices, currentId: currentIndex?.id, state: updatedState, totalCount: results.totalCount, completed: results.completed)))
                                    } else {
                                        return current
                                    }
                                })
                                if let navigateIndex = navigateIndex {
                                    switch controller.chatLocation {
                                    case .peer, .replyThread, .customChatContents:
                                        controller.navigateToMessage(from: nil, to: .index(navigateIndex), forceInCurrentChat: true)
                                    }
                                }
                                controller.updateItemNodesSearchTextHighlightStates()
                            })
                        }
                    },
                    present: { [weak self] controller in
                        self?.controller?.presentInGlobalOverlay(controller)
                    }
                )),
                environment: {},
                containerSize: layout.size
            )
            self.inlineSearchResultsScrollingState = nil
            if let inlineSearchResultsView = inlineSearchResults.view as? ChatInlineSearchResultsListComponent.View {
                var animateIn = false
                if inlineSearchResultsView.superview == nil {
                    animateIn = true
                    if !self.alwaysShowSearchResultsAsList || self.skippedShowSearchResultsAsListAnimationOnce {
                        inlineSearchResultsView.alpha = 0.0
                    }
                    self.skippedShowSearchResultsAsListAnimationOnce = true
                    inlineSearchResultsView.layer.allowsGroupOpacity = true
                    if let emptyNode = self.emptyNode {
                        self.contentContainerNode.contentNode.view.insertSubview(inlineSearchResultsView, aboveSubview: emptyNode.view)
                    } else if let bottomBackgroundEdgeEffectNode = self.bottomBackgroundEdgeEffectNode {
                        self.contentContainerNode.contentNode.view.insertSubview(inlineSearchResultsView, aboveSubview: bottomBackgroundEdgeEffectNode.view)
                    } else {
                        self.contentContainerNode.contentNode.view.insertSubview(inlineSearchResultsView, aboveSubview: self.historyNodeContainer.view)
                    }
                }
                inlineSearchResultsTransition.setFrame(view: inlineSearchResultsView, frame: CGRect(origin: CGPoint(), size: layout.size))
                
                if animateIn {
                    self.inlineSearchResultsReadyDisposable = (inlineSearchResultsView.isReady
                    |> filter { $0 }
                    |> take(1)
                    |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                        guard let self else {
                            return
                        }
                        guard let inlineSearchResultsView = self.inlineSearchResults?.view as? ChatInlineSearchResultsListComponent.View else {
                            return
                        }
                        if inlineSearchResultsView.alpha == 0.0 {
                            inlineSearchResultsView.alpha = 1.0
                        
                            inlineSearchResultsView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                            inlineSearchResultsView.animateIn()
                            
                            transition.updateSublayerTransformScale(node: self.historyNodeContainer, scale: CGPoint(x: 0.95, y: 0.95))
                        }
                    })
                }
            }
            
            if self.alwaysShowSearchResultsAsList {
                transition.updateAlpha(node: self.historyNode, alpha: 0.0)
                if self.ownsBackgroundNode {
                    transition.updateAlpha(node: self.backgroundNode, alpha: 0.0)
                }
            } else {
                transition.updateAlpha(node: self.historyNode, alpha: 1.0)
                if self.ownsBackgroundNode {
                    transition.updateAlpha(node: self.backgroundNode, alpha: 1.0)
                }
            }
        } else {
            if let inlineSearchResults = self.inlineSearchResults {
                self.inlineSearchResults = nil
                if let inlineSearchResultsView = inlineSearchResults.view as? ChatInlineSearchResultsListComponent.View {
                    
                    if let search = self.chatPresentationInterfaceState.search, let scrollingState = inlineSearchResultsView.scrollingState() {
                        self.inlineSearchResultsScrollingState = (search.domain, search.query, scrollingState)
                    }
                    
                    transition.updateAlpha(layer: inlineSearchResultsView.layer, alpha: 0.0, completion: { [weak inlineSearchResultsView] _ in
                        inlineSearchResultsView?.removeFromSuperview()
                    })
                    inlineSearchResultsView.animateOut()
                }
                transition.updateSublayerTransformScale(node: self.historyNodeContainer, scale: CGPoint(x: 1.0, y: 1.0))
            }
            if let inlineSearchResultsReadyDisposable = self.inlineSearchResultsReadyDisposable {
                self.inlineSearchResultsReadyDisposable = nil
                inlineSearchResultsReadyDisposable.dispose()
            }
            self.inlineSearchResultsReady = false
            
            transition.updateAlpha(node: self.historyNode, alpha: 1.0)
            if self.ownsBackgroundNode {
                transition.updateAlpha(node: self.backgroundNode, alpha: 1.0)
            }
        }
        
        transition.updateAlpha(node: self.navigateButtons, alpha: showNavigateButtons ? 1.0 : 0.0)

        let listBottomInset = self.historyNode.insets.top
        if let previousListBottomInset = previousListBottomInset, listBottomInset != previousListBottomInset {
            if abs(listBottomInset - previousListBottomInset) > 80.0 {
                if (self.context.sharedContext.currentPresentationData.with({ $0 })).reduceMotion {
                    return
                }
                // A swipe-dismissal is the one inset jump that must NOT drive the wallpaper. The event is
                // expensive at its start — it synthesizes the gradient tween and recomposes the pattern —
                // and here that lands in the very runloop turn that commits the dismissal, so the chat
                // lurches behind the keyboard.
                //
                // Only CoreList reaches this at all. `ListViewImpl` installs its insets one
                // `Queue.mainQueue().async` hop later (ListView.swift, the `.LowLatency`/`.Synchronous`
                // branch feeding `replayOperations`), so `listBottomInset` still reads the pre-pass value
                // here and the delta is exactly zero; `CoreListChatHistoryBackend` installs them inline.
                // Hence the backend gate: this suppresses a behavior that only exists under CoreList
                // rather than removing one ListViewImpl has.
                //
                // `dismissedInputByDragging` (computed at the top of this pass) is the right question and
                // is already settled by now: it means the PREVIOUS layout was interactively changing the
                // input height and this one is not — i.e. this is the release pass, the same pass that
                // carries the >80pt jump. Tap-to-dismiss and keyboard-open still animate.
                let isSwipeDismissal = self.historyNode.usesCoreListBackend && dismissedInputByDragging
                if self.context.sharedContext.energyUsageSettings.fullTranslucency && !isSwipeDismissal {
                    if self.ownsBackgroundNode {
                        self.backgroundNode.animateEvent(transition: transition, extendAnimation: false)
                    }
                }
            }
            //self.historyNode.didScrollWithOffset?(listBottomInset - previousListBottomInset, transition, nil)
        }

        self.derivedLayoutState = ChatControllerNodeDerivedLayoutState(inputContextPanelsFrame: inputContextPanelsFrame, inputContextPanelsOverMainPanelFrame: inputContextPanelsOverMainPanelFrame, inputNodeHeight: inputNodeHeightAndOverflow?.0, inputNodeAdditionalHeight: inputNodeHeightAndOverflow?.1, upperInputPositionBound: inputNodeHeightAndOverflow?.0 != nil ? self.upperInputPositionBound : nil)

        if let contextTransitionContainer = self.contextTransitionContainer {
            contextTransitionContainer.frame = self.view.convert(self.frameForVisibleArea(), to: self.contentContainerNode.contentNode.view)
        }

        //self.notifyTransitionCompletionListeners(transition: transition)
    }
    
    private var storedHideInputExpanded: Bool?
    
    private func updateInputPanelBackgroundExpansion(transition: ContainedViewLayoutTransition) {
        if let inputNode = self.inputNode {
            if inputNode.hideInput && inputNode.adjustLayoutForHiddenInput {
                self.storedHideInputExpanded = self.inputPanelContainerNode.expansionFraction == 1.0
                self.inputPanelContainerNode.expand()
            } else {
                if let storedHideInputExpanded = self.storedHideInputExpanded {
                    self.storedHideInputExpanded = nil
                    if !storedHideInputExpanded {
                        self.inputPanelContainerNode.collapse()
                    }
                }
            }
        }
        
        self.requestLayout(transition)
    }
    
    private func notifyTransitionCompletionListeners(transition: ContainedViewLayoutTransition) {
        if !self.onLayoutCompletions.isEmpty {
            let onLayoutCompletions = self.onLayoutCompletions
            self.onLayoutCompletions = []
            for completion in onLayoutCompletions {
                completion(transition)
            }
        }
    }
    
    private func chatPresentationInterfaceStateRequiresInputFocus(_ state: ChatPresentationInterfaceState) -> Bool {
        switch state.inputMode {
        case .text:
            if state.interfaceState.selectionState != nil {
                return false
            } else {
                return true
            }
        case .media:
            return true
        default:
            return false
        }
    }
        
    // `EmptyInputView` is exported publicly by both ChatEntityKeyboardInputNode and
    // TextFieldComponent, and both module names are also type names here, so neither can be used as
    // a disambiguating qualifier. The class is trivial, so keep a private one.
    private final class EmptyKeyboardInputView: UIView, UIInputViewAudioFeedback {
        var enableInputClicksWhenVisible: Bool {
            return true
        }
    }

    private let emptyInputView = EmptyKeyboardInputView()
    private func chatPresentationInterfaceStateInputView(_ state: ChatPresentationInterfaceState) -> UIView? {
        switch state.inputMode {
        case .text:
            return nil
        case .media:
            return self.emptyInputView
        default:
            return nil
        }
    }
        
    func chatPresentationInterfaceStateTextFieldView(_ state: ChatPresentationInterfaceState) -> TextFieldComponent.View? {
        var result: TextFieldComponent.View?
        if let focusedPollAddOptionMessageId = state.focusedPollAddOptionMessageId {
            self.historyNode.forEachItemNode { itemNode in
                if let itemNode = itemNode as? ChatMessageBubbleItemNode, itemNode.item?.message.id == focusedPollAddOptionMessageId {
                    for contentNode in itemNode.contentNodes {
                        if let contentNode = contentNode as? ChatMessagePollBubbleContentNode {
                            result = contentNode.newOptionInputTextFieldView()
                        }
                    }
                }
            }
        }
        return result
    }
    
    func updateChatPresentationInterfaceState(_ chatPresentationInterfaceState: ChatPresentationInterfaceState, transition: ContainedViewLayoutTransition, interactive: Bool, forceLayout: Bool, completion: @escaping (ContainedViewLayoutTransition) -> Void) {
        self.selectedMessages = chatPresentationInterfaceState.interfaceState.selectionState?.selectedIds
        
        var textStateUpdated = false
        if let textInputPanelNode = self.textInputPanelNode {
            let wasEmpty = self.chatPresentationInterfaceState.interfaceState.effectiveInputState.inputText.length != 0
            let isEmpty = chatPresentationInterfaceState.interfaceState.effectiveInputState.inputText.length != 0
            if wasEmpty != isEmpty {
                textStateUpdated = true
            }
            
            self.chatPresentationInterfaceState = self.chatPresentationInterfaceState.updatedInterfaceState { $0.withUpdatedEffectiveInputState(textInputPanelNode.inputTextState) }
        }
        
        let presentationReadyUpdated = self.chatPresentationInterfaceState.presentationReady != chatPresentationInterfaceState.presentationReady
        
        if (self.chatPresentationInterfaceState != chatPresentationInterfaceState && chatPresentationInterfaceState.presentationReady) || textStateUpdated || forceLayout {
            self.onLayoutCompletions.append(completion)
            
            let themeUpdated = presentationReadyUpdated || (self.chatPresentationInterfaceState.theme !== chatPresentationInterfaceState.theme)
            
            if self.ownsBackgroundNode {
                self.backgroundNode.update(wallpaper: chatPresentationInterfaceState.chatWallpaper, starGift: chatPresentationInterfaceState.theme.starGift, animated: true)
            }
            
            self.historyNode.verticalScrollIndicatorColor = UIColor(white: 0.5, alpha: 0.8)
            if self.pendingSwitchToChatLocation == nil {
                self.loadingPlaceholderNode?.updatePresentationInterfaceState(renderedPeer: chatPresentationInterfaceState.renderedPeer.flatMap(EngineRenderedPeer.init), chatLocation: self.chatLocation)
            }
            
            var updatedInputFocus = self.chatPresentationInterfaceStateRequiresInputFocus(self.chatPresentationInterfaceState) != self.chatPresentationInterfaceStateRequiresInputFocus(chatPresentationInterfaceState)
            if self.chatPresentationInterfaceStateInputView(self.chatPresentationInterfaceState) !== self.chatPresentationInterfaceStateInputView(chatPresentationInterfaceState) {
                updatedInputFocus = true
            }
            
            if self.chatPresentationInterfaceState.focusedPollAddOptionMessageId != chatPresentationInterfaceState.focusedPollAddOptionMessageId, let messageId = chatPresentationInterfaceState.focusedPollAddOptionMessageId {
                self.controller?.navigateToMessage(from: nil, to: .id(messageId, NavigateToMessageParams()), scrollPosition: .top(-18.0))
            }
            
            var focusedTextInputIsMedia = false
            if case .media = chatPresentationInterfaceState.inputMode {
                focusedTextInputIsMedia = true
            }
            self.controllerInteraction.focusedTextInputIsMedia = focusedTextInputIsMedia
            self.controllerInteraction.focusedPollAddOptionMessageId = chatPresentationInterfaceState.focusedPollAddOptionMessageId
            
            let historyScrollHoldUpdated = (self.chatPresentationInterfaceState.focusedPollAddOptionMessageId != nil) != (chatPresentationInterfaceState.focusedPollAddOptionMessageId != nil)
            let updateInputTextState = self.chatPresentationInterfaceState.interfaceState.effectiveInputState != chatPresentationInterfaceState.interfaceState.effectiveInputState
            self.chatPresentationInterfaceState = chatPresentationInterfaceState
            if historyScrollHoldUpdated {
                self.controller?.historyScrollIsHeldUpdated?()
            }
            self.updateNavigationBarPassthroughTouches()

            self.updateRichMediaPreuploadNeeds()
            
            self.navigateButtons.update(theme: chatPresentationInterfaceState.theme, strings: chatPresentationInterfaceState.strings, preferClearGlass: chatPresentationInterfaceState.preferredGlassType == .clear, dateTimeFormat: chatPresentationInterfaceState.dateTimeFormat, backgroundNode: self.backgroundNode)
            
            if themeUpdated {
                if case let .color(color) = self.chatPresentationInterfaceState.chatWallpaper, UIColor(rgb: color).isEqual(self.chatPresentationInterfaceState.theme.chat.inputPanel.panelBackgroundColorNoWallpaper) {
                    self.usePlainInputSeparator = true
                } else {
                    self.usePlainInputSeparator = false
                    self.plainInputSeparatorAlpha = nil
                }
                                
                self.updatePlainInputSeparator(transition: .immediate)

                if self.ownsBackgroundNode {
                    self.backgroundNode.updateBubbleTheme(bubbleTheme: chatPresentationInterfaceState.theme, bubbleCorners: chatPresentationInterfaceState.bubbleCorners)
                }
                self.loadingNode.updatePresentation(context: self.context, theme: chatPresentationInterfaceState.theme, chatWallpaper: chatPresentationInterfaceState.chatWallpaper)
            }
            
            let keepSendButtonEnabled = chatPresentationInterfaceState.interfaceState.forwardMessageIds != nil || chatPresentationInterfaceState.interfaceState.editMessage != nil
            var extendedSearchLayout = false
            loop: for (_, result) in chatPresentationInterfaceState.inputQueryResults {
                if case let .contextRequestResult(peer, _) = result, peer != nil {
                    extendedSearchLayout = true
                    break loop
                }
            }
            
            if let textInputPanelNode = self.textInputPanelNode, updateInputTextState {
                let previous = self.overrideUpdateTextInputHeightTransition
                self.overrideUpdateTextInputHeightTransition = transition
                textInputPanelNode.updateInputTextState(chatPresentationInterfaceState.interfaceState.effectiveInputState, keepSendButtonEnabled: keepSendButtonEnabled, extendedSearchLayout: extendedSearchLayout, accessoryItems: chatPresentationInterfaceState.inputTextPanelState.accessoryItems, animated: transition.isAnimated)
                self.overrideUpdateTextInputHeightTransition = previous
            } else {
                self.textInputPanelNode?.updateKeepSendButtonEnabled(keepSendButtonEnabled: keepSendButtonEnabled, extendedSearchLayout: extendedSearchLayout, animated: transition.isAnimated)
            }
            
            var restrictionText: String?
            if let peer = chatPresentationInterfaceState.renderedPeer?.peer, let restrictionTextValue = peer.restrictionText(platform: "ios", contentSettings: self.context.currentContentSettings.with { $0 }), !restrictionTextValue.isEmpty {
                restrictionText = restrictionTextValue
            } else if chatPresentationInterfaceState.isNotAccessible {
                if canJoinInaccessibleCommunityChat(chatPresentationInterfaceState) {
                    restrictionText = chatPresentationInterfaceState.strings.Community_Chat_JoinToView
                } else if case .replyThread = self.chatLocation {
                    restrictionText = chatPresentationInterfaceState.strings.CommentsGroup_ErrorAccessDenied
                } else if let peer = chatPresentationInterfaceState.renderedPeer?.peer as? TelegramChannel, case .broadcast = peer.info {
                    restrictionText = chatPresentationInterfaceState.strings.Channel_ErrorAccessDenied
                } else {
                    restrictionText = chatPresentationInterfaceState.strings.Group_ErrorAccessDenied
                }
            }
            
            if let restrictionText = restrictionText {
                if self.restrictedNode == nil {
                    let restrictedNode = ChatRecentActionsEmptyNode(theme: chatPresentationInterfaceState.theme, chatWallpaper: chatPresentationInterfaceState.chatWallpaper, chatBubbleCorners: chatPresentationInterfaceState.bubbleCorners, hasIcon: false)
                    self.historyNodeContainer.supernode?.insertSubnode(restrictedNode, aboveSubnode: self.historyNodeContainer)
                    self.restrictedNode = restrictedNode
                }
                self.restrictedNode?.setup(title: "", text: processedPeerRestrictionText(restrictionText))
                self.historyNodeContainer.isHidden = true
                self.navigateButtons.isHidden = true
                self.loadingNode.isHidden = true
                self.loadingPlaceholderNode?.isHidden = true
                self.emptyNode?.isHidden = true
                self.updateIsLoading(isLoading: false, earlier: false, animated: false)
            } else if let restrictedNode = self.restrictedNode {
                self.restrictedNode = nil
                restrictedNode.removeFromSupernode()
                self.historyNodeContainer.isHidden = false
                self.navigateButtons.isHidden = false
                self.loadingNode.isHidden = false
                self.emptyNode?.isHidden = false
            }
            
            if let openStickersDisposable = self.openStickersDisposable {
                if case .media = chatPresentationInterfaceState.inputMode {
                } else {
                    openStickersDisposable.dispose()
                    self.openStickersDisposable = nil
                }
            }
            
            let layoutTransition: ContainedViewLayoutTransition = transition
            
            let transitionIsAnimated: Bool
            if case .immediate = transition {
                transitionIsAnimated = false
            } else {
                transitionIsAnimated = true
            }
            
            if let _ = self.chatPresentationInterfaceState.search, let interfaceInteraction = self.interfaceInteraction {
                var activate = false
                if self.searchNavigationNode == nil {
                    if !self.chatPresentationInterfaceState.hasSearchTags {
                        activate = true
                    }
                    self.searchNavigationNode = ChatSearchNavigationContentNode(context: self.context, theme: self.chatPresentationInterfaceState.theme, strings: self.chatPresentationInterfaceState.strings, chatLocation: self.chatPresentationInterfaceState.chatLocation, interaction: interfaceInteraction, presentationInterfaceState: self.chatPresentationInterfaceState)
                }
                if let navigationBar = self.navigationBar {
                    navigationBar.setContentNode(self.searchNavigationNode, animated: transitionIsAnimated)
                } else {
                    self.controller?.customNavigationBarContentNode = self.searchNavigationNode
                }
                self.searchNavigationNode?.update(presentationInterfaceState: self.chatPresentationInterfaceState)
                
                if case let .customChatContents(contents) = self.chatPresentationInterfaceState.subject, case .hashTagSearch = contents.kind {
                    activate = false
                }
                if activate {
                    self.searchNavigationNode?.activate()
                }
            } else if let _ = self.searchNavigationNode {
                self.searchNavigationNode = nil
                self.controller?.customNavigationBarContentNode = nil
                self.navigationBar?.setContentNode(nil, animated: transitionIsAnimated)
            }
                        
            var waitForKeyboardLayout = false
            let customTextView = self.chatPresentationInterfaceStateTextFieldView(chatPresentationInterfaceState)
            if let richTextInputNode = self.textInputPanelNode?.richTextInputNode {
                let updatedInputView = self.chatPresentationInterfaceStateInputView(chatPresentationInterfaceState)
                if let customTextView {
                    if customTextView.isActive {
                        if self.chatPresentationInterfaceStateRequiresInputFocus(chatPresentationInterfaceState), let validLayout = self.validLayout {
                            if case .compact = validLayout.0.metrics.widthClass {
                                waitForKeyboardLayout = true
                            } else if let inputHeight = validLayout.0.inputHeight, inputHeight > 100.0 {
                                waitForKeyboardLayout = true
                            }
                        }
                    }
                } else {
                    if richTextInputNode.keyboardInputView !== updatedInputView {
                        richTextInputNode.keyboardInputView = updatedInputView
                        if richTextInputNode.isInputFirstResponder {
                            if self.chatPresentationInterfaceStateRequiresInputFocus(chatPresentationInterfaceState), let validLayout = self.validLayout {
                                if case .compact = validLayout.0.metrics.widthClass {
                                    waitForKeyboardLayout = true
                                } else if let inputHeight = validLayout.0.inputHeight, inputHeight > 100.0 {
                                    waitForKeyboardLayout = true
                                }
                            }
                            richTextInputNode.reloadInputViews()
                        }
                    }
                }
            }
            
            if updatedInputFocus {
                if !self.ignoreUpdateHeight && !waitForKeyboardLayout {
                    self.scheduleLayoutTransitionRequest(layoutTransition)
                }
                
                if self.chatPresentationInterfaceStateRequiresInputFocus(chatPresentationInterfaceState) {
                    if let customTextView {
                        customTextView.activateInput()
                    } else {
                        self.ensureInputViewFocused()
                    }
                } else {
                    if let customTextView, customTextView.isFirstResponder {
                        self.context.sharedContext.mainWindow?.simulateKeyboardDismiss(transition: .animated(duration: 0.5, curve: .spring))
                    } else if let inputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode {
                        if inputPanelNode.isFocused {
                            inputPanelNode.skipPresentationInterfaceStateUpdate = true
                            self.context.sharedContext.mainWindow?.simulateKeyboardDismiss(transition: .animated(duration: 0.5, curve: .spring))
                            inputPanelNode.skipPresentationInterfaceStateUpdate = false
                        }
                    }
                }
            } else {
                if !self.ignoreUpdateHeight {
                    if interactive {
                        if let scheduledLayoutTransitionRequest = self.scheduledLayoutTransitionRequest {
                            switch scheduledLayoutTransitionRequest.1 {
                                case .immediate:
                                    self.scheduleLayoutTransitionRequest(layoutTransition)
                                default:
                                    break
                            }
                        } else {
                            self.scheduleLayoutTransitionRequest(layoutTransition)
                        }
                    } else {
                        if let scheduledLayoutTransitionRequest = self.scheduledLayoutTransitionRequest {
                            switch scheduledLayoutTransitionRequest.1 {
                                case .immediate:
                                    self.requestLayout(layoutTransition)
                                case .animated:
                                    self.scheduleLayoutTransitionRequest(scheduledLayoutTransitionRequest.1)
                            }
                        } else {
                            self.requestLayout(layoutTransition)
                        }
                    }
                }
            }
        } else {
            completion(.immediate)
        }
    }
    
    func updateAutomaticMediaDownloadSettings(_ settings: MediaAutoDownloadSettings) {
        self.historyNode.forEachItemNode { itemNode in
            if let itemNode = itemNode as? ChatMessageItemView {
                itemNode.updateAutomaticMediaDownloadSettings()
            }
        }
        self.historyNode.prefetchManager.updateAutoDownloadSettings(settings)
    }
    
    func updateStickerSettings(_ settings: ChatInterfaceStickerSettings, forceStopAnimations: Bool) {
        self.historyNode.forEachItemNode { itemNode in
            if let itemNode = itemNode as? ChatMessageItemView {
                itemNode.updateStickerSettings(forceStopAnimations: forceStopAnimations)
            }
        }
    }
    
    var isInputViewFocused: Bool {
        if let inputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode {
            return inputPanelNode.isFocused
        } else {
            return false
        }
    }
    
    @discardableResult func ensureInputViewFocused() -> Bool {
        if let inputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode {
            inputPanelNode.ensureFocused()
            return true
        } else {
            return false
        }
    }
    
    @objc func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if recognizer.state == .ended {
            if case .standard(.previewing) = self.chatPresentationInterfaceState.mode {
                self.controller?.animateFromPreviewing()
            } else {
                self.dismissInput(view: self.view, location: recognizer.location(in: self.contentContainerNode.view))
            }
        }
    }
    
    func dismissInput(view: UIView? = nil, location: CGPoint? = nil) {
        if self.context.sharedContext.immediateExperimentalUISettings.debugRipple {
            if let view, let location {
                self.wrappingNode.triggerRipple(at: view.convert(location, to: self.view))
            }
        }
        
        if let _ = self.chatPresentationInterfaceState.inputTextPanelState.mediaRecordingState {
            return
        }
        
        switch self.chatPresentationInterfaceState.inputMode {
        case .none:
            break
        case .inputButtons:
            if let peer = self.chatPresentationInterfaceState.renderedPeer?.peer as? TelegramUser, peer.botInfo != nil, self.chatPresentationInterfaceState.keyboardButtonsMessage?.visibleButtonKeyboardMarkup?.flags.contains(.persistent) == true {
            } else if chatDisplaysBotStartButton(self.chatPresentationInterfaceState) {
                // The reply keyboard is hidden behind Start (a blocked bot), not shown: keep it for when Start goes.
            } else {
                self.interfaceInteraction?.updateInputModeAndDismissedButtonKeyboardMessageId({ state in
                    return (.none, state.keyboardButtonsMessage?.id ?? state.interfaceState.messageActionsState.closedButtonKeyboardMessageId)
                })
            }
        default:
            self.interfaceInteraction?.updateInputModeAndDismissedButtonKeyboardMessageId({ state in
                return (.none, state.interfaceState.messageActionsState.closedButtonKeyboardMessageId)
            })
        }
        self.searchNavigationNode?.deactivate()
        
        if let firstResponder = self.view.window?.findFirstResponder() {
            firstResponder.resignFirstResponder()
        }
    }
    
    func dismissTextInput() {
        if let firstResponder = self.view.window?.findFirstResponder() {
            firstResponder.resignFirstResponder()
        }
    }
    
    func collapseInput() {
        if self.inputPanelContainerNode.expansionFraction != 0.0 {
            self.inputPanelContainerNode.collapse()
            if let inputNode = self.inputNode {
                inputNode.hideInput = false
                inputNode.adjustLayoutForHiddenInput = false
                if let inputNode = inputNode as? ChatEntityKeyboardInputNode {
                    inputNode.markInputCollapsed()
                }
            }
        }
    }
    
    private func scheduleLayoutTransitionRequest(_ transition: ContainedViewLayoutTransition) {
        let requestId = self.scheduledLayoutTransitionRequestId
        self.scheduledLayoutTransitionRequestId += 1
        self.scheduledLayoutTransitionRequest = (requestId, transition)
        (self.view as? UITracingLayerView)?.schedule(layout: { [weak self] in
            if let strongSelf = self {
                if let (currentRequestId, currentRequestTransition) = strongSelf.scheduledLayoutTransitionRequest, currentRequestId == requestId {
                    strongSelf.scheduledLayoutTransitionRequest = nil
                    strongSelf.requestLayout(currentRequestTransition)
                }
            }
        })
        self.setNeedsLayout()
    }
    
    private func makeMediaInputNode() -> ChatInputNode? {
        guard let inputMediaNodeData = self.inputMediaNodeData else {
            return nil
        }
        
        var peerId: PeerId?
        if case let .peer(id) = self.chatPresentationInterfaceState.chatLocation {
            peerId = id
        }
        
        guard let interfaceInteraction = self.interfaceInteraction else {
            return nil
        }
        
        let inputNode = ChatEntityKeyboardInputNode(
            context: self.context,
            currentInputData: inputMediaNodeData,
            updatedInputData: self.inputMediaNodeDataPromise.get(),
            defaultToEmojiTab: !self.chatPresentationInterfaceState.interfaceState.effectiveInputState.isEmpty || self.chatPresentationInterfaceState.interfaceState.forwardMessageIds != nil || self.openStickersBeginWithEmoji || self.chatPresentationInterfaceState.focusedPollAddOptionMessageId != nil,
            interaction: ChatEntityKeyboardInputNode.Interaction(chatControllerInteraction: self.controllerInteraction, panelInteraction: interfaceInteraction),
            chatPeerId: peerId,
            stateContext: self.inputMediaNodeStateContext,
            displayBottomPanel: self.chatPresentationInterfaceState.focusedPollAddOptionMessageId == nil
        )
        self.openStickersBeginWithEmoji = false
        
        return inputNode
    }
    
    func loadInputPanels(theme: PresentationTheme, strings: PresentationStrings, fontSize: PresentationFontSize) {
        if !self.didInitializeInputMediaNodeDataPromise {
            self.didInitializeInputMediaNodeDataPromise = true
                        
            self.inputMediaNodeDataPromise.set(
                ChatEntityKeyboardInputNode.inputData(
                    context: self.context,
                    chatPeerId: self.chatLocation.peerId,
                    areCustomEmojiEnabled: self.chatPresentationInterfaceState.customEmojiAvailable,
                    hasEdit: true,
                    hideBackground: true,
                    maskEdge: .clip,
                    sendGif: { [weak self] fileReference, sourceView, sourceRect, silentPosting, schedule in
                        if let self {
                            return self.controllerInteraction.sendGif(fileReference, sourceView, sourceRect, silentPosting, schedule)
                        } else {
                            return false
                        }
                    }
                )
            )
        }
        
        self.textInputPanelNode?.loadTextInputNodeIfNeeded()
    }
    
    func currentInputPanelFrame() -> CGRect? {
        return self.inputPanelNode?.frame
    }
    
    func sendButtonFrame() -> CGRect? {
        // The send button is usually in the input field's glass, not in the panel itself: converted from its own view.
        if let sendActionButtons = self.textInputPanelNode?.sendActionButtons, sendActionButtons.isNodeLoaded {
            return sendActionButtons.view.convert(sendActionButtons.bounds, to: self.view)
        } else {
            return nil
        }
    }
    
    func textInputView() -> ChatSendMessageContextScreenTextInputSource? {
        guard let richTextInputNode = self.textInputPanelNode?.richTextInputNode else { return nil }
        return ChatRichTextInputMorphSource(richTextInputNode)
    }
    
    func updateRecordedMediaDeleted(_ isDeleted: Bool) {
        self.textInputPanelNode?.isMediaDeleted = isDeleted
    }
    
    func ensureContextTransitionContainer() -> UIView? {
        // Frames are expressed in self.view coords by frameForVisibleArea(), but the
        // container lives inside self.contentContainerNode.contentNode.view (the
        // direct parent of historyNodeContainer) so chat-side ancestor clipping
        // applies and chrome above contentContainerNode (input panel, nav, etc.)
        // renders over it. Convert at the boundary.
        //
        // In overlay chat mode (self.containerNode != nil) historyNodeContainer is
        // reparented out of contentContainerNode (see line ~1299), making the
        // `aboveSubview: historyNodeContainer.view` insertion invalid. Return nil
        // so callers fall back to CCEPN's clipping path — portal-style transitions
        // are not supported in overlay mode.
        guard self.containerNode == nil else { return nil }
        let parent = self.contentContainerNode.contentNode.view
        let frame = self.view.convert(self.frameForVisibleArea(), to: parent)
        if let existing = self.contextTransitionContainer {
            existing.frame = frame
            return existing
        }
        let container = UIView()
        // No clipsToBounds: the source-side wrapper is faded out via alpha during the
        // crossfade, so we don't rely on clipping to hide it. Clipping the wrapper
        // would also clip the iOS portal mirror (which reflects ancestor clipping),
        // producing visibly clipped pixels in the clone at intermediate positions.
        container.isUserInteractionEnabled = false
        container.frame = frame
        parent.insertSubview(container, aboveSubview: self.historyNodeContainer.view)
        self.contextTransitionContainer = container
        return container
    }

    func frameForVisibleArea() -> CGRect {
        var rect = CGRect(origin: CGPoint(x: self.visibleAreaInset.left, y: self.visibleAreaInset.top), size: CGSize(width: self.bounds.size.width - self.visibleAreaInset.left - self.visibleAreaInset.right, height: self.bounds.size.height - self.visibleAreaInset.top - self.visibleAreaInset.bottom))
        if let inputContextPanelNode = self.inputContextPanelNode, let topItemFrame = inputContextPanelNode.topItemFrame {
            rect.size.height = topItemFrame.minY
        }
        if let containerNode = self.containerNode {
            return containerNode.view.convert(rect, to: self.view)
        } else {
            return rect
        }
    }
    
    /// The area a message sent in this chat flies into, in window coordinates. The send transition clips the message
    /// at its top edge, which is below the header panels floating under the navigation bar (pinned message,
    /// translation, the topics strip, …) while there are any.
    private func sendTransitionContentAreaInScreenSpace() -> CGRect {
        var contentArea = self.view.convert(self.frameForVisibleArea(), to: nil)
        if let headerPanelsComponentView = self.headerPanelsView?.view, headerPanelsComponentView.superview != nil {
            let headerPanelsMaxY = headerPanelsComponentView.convert(headerPanelsComponentView.bounds, to: nil).maxY
            if headerPanelsMaxY > contentArea.minY {
                contentArea.size.height = max(0.0, contentArea.maxY - headerPanelsMaxY)
                contentArea.origin.y = headerPanelsMaxY
            }
        }
        return contentArea
    }
    
    func frameForInputPanelAccessoryButton(_ item: ChatTextInputAccessoryItem) -> CGRect? {
        if let textInputPanelNode = self.textInputPanelNode, self.inputPanelNode === textInputPanelNode {
            return textInputPanelNode.frameForAccessoryButton(item).flatMap {
                return $0.offsetBy(dx: textInputPanelNode.frame.minX, dy: textInputPanelNode.frame.minY)
            }
        }
        return nil
    }
    
    func frameForInputActionButton() -> CGRect? {
        if let textInputPanelNode = self.textInputPanelNode, self.inputPanelNode === textInputPanelNode {
            return textInputPanelNode.frameForInputActionButton().flatMap { rect in
                return self.view.convert(rect, from: textInputPanelNode.view)
            }
        }
        return nil
    }
    
    func frameForAttachmentButton() -> CGRect? {
        if let textInputPanelNode = self.textInputPanelNode, self.inputPanelNode === textInputPanelNode {
            return textInputPanelNode.frameForAttachmentButton().flatMap {
                return $0.offsetBy(dx: textInputPanelNode.frame.minX, dy: textInputPanelNode.frame.minY)
            }
        }
        return nil
    }
    
    func getAttachmentButton() -> UIView? {
        if let textInputPanelNode = self.textInputPanelNode, self.inputPanelNode === textInputPanelNode {
            return textInputPanelNode.getAttachmentButton()
        }
        return nil
    }
    
    func frameForMenuButton() -> CGRect? {
        if let textInputPanelNode = self.textInputPanelNode, self.inputPanelNode === textInputPanelNode {
            return textInputPanelNode.frameForMenuButton().flatMap {
                return $0.offsetBy(dx: textInputPanelNode.frame.minX, dy: textInputPanelNode.frame.minY)
            }
        }
        return nil
    }
    
    func frameForStickersButton() -> CGRect? {
        if let textInputPanelNode = self.textInputPanelNode, self.inputPanelNode === textInputPanelNode {
            return textInputPanelNode.frameForStickersButton().flatMap {
                return $0.offsetBy(dx: textInputPanelNode.frame.minX, dy: textInputPanelNode.frame.minY)
            }
        }
        return nil
    }
    
    func frameForEmojiButton() -> CGRect? {
        if let textInputPanelNode = self.textInputPanelNode, self.inputPanelNode === textInputPanelNode {
            return textInputPanelNode.frameForEmojiButton().flatMap {
                return $0.offsetBy(dx: textInputPanelNode.frame.minX, dy: textInputPanelNode.frame.minY)
            }
        }
        return nil
    }
    
    func frameForGiftButton() -> CGRect? {
        if let textInputPanelNode = self.textInputPanelNode, self.inputPanelNode === textInputPanelNode {
            return textInputPanelNode.frameForGiftButton().flatMap {
                return $0.offsetBy(dx: textInputPanelNode.frame.minX, dy: textInputPanelNode.frame.minY)
            }
        }
        return nil
    }
    
    var isTextInputPanelActive: Bool {
        return self.inputPanelNode is ChatTextInputPanelNode
    }
    
    var currentTextInputLanguage: String? {
        return self.textInputPanelNode?.effectiveInputLanguage
    }
    
    func getWindowInputAccessoryHeight() -> CGFloat {
        var height = self.inputPanelBackgroundNode.bounds.size.height
        if case .overlay = self.chatPresentationInterfaceState.mode {
            height += 8.0
        }
        return height
    }
    
    func animateInAsOverlay(from fromNode: ASDisplayNode?, completion: @escaping () -> Void) {
        if let inputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode, let fromNode = fromNode {
            if inputPanelNode.isFocused {
                self.performAnimateInAsOverlay(from: fromNode, transition: .animated(duration: 0.4, curve: .spring))
                completion()
            } else {
                self.animateInAsOverlayCompletion = completion
                self.bounds = CGRect(origin: CGPoint(x: -self.bounds.size.width * 2.0, y: 0.0), size: self.bounds.size)
                self.scheduledAnimateInAsOverlayFromNode = fromNode
                self.scheduleLayoutTransitionRequest(.immediate)
                inputPanelNode.ensureFocused()
            }
        } else {
            self.performAnimateInAsOverlay(from: fromNode, transition: .animated(duration: 0.4, curve: .spring))
            completion()
        }
    }
    
    private func performAnimateInAsOverlay(from fromNode: ASDisplayNode?, transition: ContainedViewLayoutTransition) {
        if let containerBackgroundNode = self.containerBackgroundNode, let fromNode = fromNode {
            let fromFrame = fromNode.view.convert(fromNode.bounds, to: self.view)
            containerBackgroundNode.supernode?.insertSubnode(fromNode, aboveSubnode: containerBackgroundNode)
            fromNode.frame = fromFrame
            
            fromNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { [weak fromNode] _ in
                fromNode?.removeFromSupernode()
            })
            
            transition.animateFrame(node: containerBackgroundNode, from: CGRect(origin: fromFrame.origin.offsetBy(dx: -8.0, dy: -8.0), size: CGSize(width: fromFrame.size.width + 8.0 * 2.0, height: fromFrame.size.height + 8.0 + 20.0)))
            containerBackgroundNode.layer.animateSpring(from: 0.99 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, initialVelocity: 1.0, damping: 10.0, removeOnCompletion: true, additive: false, completion: nil)
            
            if let containerNode = self.containerNode {
                containerNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                transition.animateFrame(node: containerNode, from: fromFrame)
                transition.animatePositionAdditive(node: self.backgroundNode, offset: CGPoint(x: 0.0, y: -containerNode.bounds.size.height))
                transition.animatePositionAdditive(node: self.historyNodeContainer, offset: CGPoint(x: 0.0, y: -containerNode.bounds.size.height))
                
                transition.updateFrame(node: fromNode, frame: CGRect(origin: containerNode.frame.origin, size: fromNode.frame.size))
            }
            
            self.backgroundEffectNode?.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            
            let inputPanelsOffset = self.bounds.size.height - self.inputPanelBackgroundNode.frame.minY
            transition.animateFrame(node: self.inputPanelBackgroundNode, from: self.inputPanelBackgroundNode.frame.offsetBy(dx: 0.0, dy: inputPanelsOffset))
            if let inputPanelNode = self.inputPanelNode {
                transition.animateFrame(node: inputPanelNode, from: inputPanelNode.frame.offsetBy(dx: 0.0, dy: inputPanelsOffset))
            }
            if let accessoryPanelNode = self.accessoryPanelNode {
                transition.animateFrame(node: accessoryPanelNode, from: accessoryPanelNode.frame.offsetBy(dx: 0.0, dy: inputPanelsOffset))
            }
            
            if let _ = self.scrollContainerNode {
                containerBackgroundNode.layer.animateSpring(from: 0.99 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.8, initialVelocity: 100.0, damping: 80.0, removeOnCompletion: true, additive: false, completion: nil)
                self.containerNode?.layer.animateSpring(from: 0.99 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.8, initialVelocity: 100.0, damping: 80.0, removeOnCompletion: true, additive: false, completion: nil)
            }
            
            self.navigateButtons.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
        } else {
            self.backgroundEffectNode?.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            if let containerNode = self.containerNode {
                containerNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            }
        }
        
        if let animateInAsOverlayCompletion = self.animateInAsOverlayCompletion {
            self.animateInAsOverlayCompletion = nil
            animateInAsOverlayCompletion()
        }
    }
    
    func animateDismissAsOverlay(completion: @escaping () -> Void) {
        if let containerNode = self.containerNode {
            self.dismissedAsOverlay = true
            self.dismissAsOverlayLayout = self.validLayout?.0
            
            self.backgroundEffectNode?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.27, removeOnCompletion: false)
            
            self.containerBackgroundNode?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.27, removeOnCompletion: false)
            self.containerBackgroundNode?.layer.animateScale(from: 1.0, to: 0.6, duration: 0.29, removeOnCompletion: false)
            
            containerNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.27, removeOnCompletion: false)
            containerNode.layer.animateScale(from: 1.0, to: 0.6, duration: 0.29, removeOnCompletion: false)
            
            self.navigateButtons.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false)
            
            self.dismissAsOverlayCompletion = completion
            self.scheduleLayoutTransitionRequest(.animated(duration: 0.4, curve: .spring))
            self.dismissInput()
        } else {
            completion()
        }
    }
    
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if let scrollContainerNode = self.scrollContainerNode, scrollView === scrollContainerNode.view {
            if abs(scrollView.contentOffset.y) > 50.0 {
                scrollView.isScrollEnabled = false
                self.dismissAsOverlay()
            }
        }
    }
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if let scrollContainerNode = self.scrollContainerNode, scrollView === scrollContainerNode.view {
            self.hapticFeedback.prepareImpact()
        }
    }
    
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if let scrollContainerNode = self.scrollContainerNode, scrollView === scrollContainerNode.view {
            let dismissStatus = abs(scrollView.contentOffset.y) > 50.0
            if dismissStatus != self.scrollViewDismissStatus {
                self.scrollViewDismissStatus = dismissStatus
                if !self.dismissedAsOverlay {
                    self.hapticFeedback.impact()
                }
            }
        }
    }
        
    private func updateNavigationBarPassthroughTouches() {
        guard let navigationBar = self.navigationBar else {
            return
        }
        // The chat's navigation bar is drawn in the glass style: apart from the button pills it is
        // transparent, and the history scrolls underneath it. Letting it pass touches through would
        // deliver taps and long presses made on that visually empty header to the message behind it,
        // opening media or showing a context menu. Make the bar absorb them, matching the system bars.
        //
        // Only the standard chat opts in. Previewing must keep the passthrough, because hitTest(_:with:)
        // below routes those touches to the preview's own scroll host. The remaining modes have no
        // visible bar to absorb with - .inline and .standard(.embedded) are built without one, .overlay
        // hides it - but that is their business, so state the opt-in positively rather than inheriting
        // it by default.
        if case .standard(.default) = self.chatPresentationInterfaceState.mode {
            navigationBar.passthroughTouches = false
        } else {
            navigationBar.passthroughTouches = true
        }
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        switch self.chatPresentationInterfaceState.mode {
        case .standard(.previewing):
            if let subject = self.controller?.subject, case let .messageOptions(_, _, info) = subject, case .reply = info {
                if let controller = self.controller {
                    if let result = controller.presentationContext.hitTest(view: self.view, point: point, with: event) {
                        return result
                    }
                }
                
                if let result = self.historyNode.view.hitTest(self.view.convert(point, to: self.historyNode.view), with: event), let node = result.asyncdisplaykit_node {
                    if node is TextSelectionNode {
                        return result
                    }
                }
            } else if let subject = self.controller?.subject, case let .messageOptions(_, _, info) = subject, case .link = info {
                if let controller = self.controller {
                    if let result = controller.presentationContext.hitTest(view: self.view, point: point, with: event) {
                        return result
                    }
                }
                
                if let result = self.historyNode.view.hitTest(self.view.convert(point, to: self.historyNode.view), with: event), let node = result.asyncdisplaykit_node {
                    if let textNode = node as? TextAccessibilityOverlayNode {
                        let _ = textNode
                        return result
                    } else if let _ = node as? LinkHighlightingNode {
                        return result
                    } else if let _ = node as? ChatMessageTextBubbleContentNode.ContainerNode {
                        return result
                    }
                }
            }
            if let navigationBar = self.navigationBar, let result = navigationBar.view.hitTest(self.view.convert(point, to: navigationBar.view), with: nil) {
                return result
            }
            if let result = self.historyNode.view.hitTest(self.view.convert(point, to: self.historyNode.view), with: event), let node = result.asyncdisplaykit_node, node is ChatMessageSelectionNode || node is GridMessageSelectionNode {
                return result
            }
            if let result = self.navigateButtons.hitTest(self.view.convert(point, to: self.navigateButtons.view), with: event) {
                return result
            }
            if self.bounds.contains(point) {
                return self.historyNode.scrollGestureHostView
            }
        default:
            break
        }
        
        var maybeDismissOverlayContent = true
        if let inputNode = self.inputNode {
            if let result = inputNode.view.hitTest(self.view.convert(point, to: inputNode.view), with: event) {
                return result
            }
            if inputNode.bounds.contains(self.view.convert(point, to: inputNode.view)) {
                if let externalTopPanelContainer = inputNode.externalTopPanelContainer {
                    if externalTopPanelContainer.hitTest(self.view.convert(point, to: externalTopPanelContainer), with: nil) != nil {
                        maybeDismissOverlayContent = true
                    } else {
                        maybeDismissOverlayContent = false
                    }
                } else {
                    maybeDismissOverlayContent = false
                }
            }
        }
        
        if let inputPanelNode = self.inputPanelNode, let viewForOverlayContent = inputPanelNode.viewForOverlayContent {
            if let result = viewForOverlayContent.hitTest(self.view.convert(point, to: viewForOverlayContent), with: event) {
                return result
            }
            if maybeDismissOverlayContent {
                viewForOverlayContent.maybeDismissContent(point: self.view.convert(point, to: viewForOverlayContent))
            }
        }
        
        if let secondaryInputPanelNode = self.secondaryInputPanelNode, let viewForOverlayContent = secondaryInputPanelNode.viewForOverlayContent {
            if let result = viewForOverlayContent.hitTest(self.view.convert(point, to: viewForOverlayContent), with: event) {
                return result
            }
            if maybeDismissOverlayContent {
                viewForOverlayContent.maybeDismissContent(point: self.view.convert(point, to: viewForOverlayContent))
            }
        }
        
        return nil
    }
    
    @objc func topDimNodeTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.interfaceInteraction?.updateInputModeAndDismissedButtonKeyboardMessageId { state in
                if case let .media(mode, expanded, focused) = state.inputMode, expanded != nil {
                    return (.media(mode: mode, expanded: nil, focused: focused), nil)
                } else {
                    return (state.inputMode, nil)
                }
            }
        }
    }
    
    func scrollToTop() {
        if case let .media(_, maybeExpanded, _) = self.chatPresentationInterfaceState.inputMode, maybeExpanded != nil {
            self.interfaceInteraction?.updateInputModeAndDismissedButtonKeyboardMessageId { state in
                if case let .media(mode, expanded, focused) = state.inputMode, expanded != nil {
                    return (.media(mode: mode, expanded: expanded, focused: focused), nil)
                } else {
                    return (state.inputMode, nil)
                }
            }
        } else {
            if let inlineSearchResultsView = self.inlineSearchResults?.view as? ChatInlineSearchResultsListComponent.View {
                inlineSearchResultsView.scrollToTop()
            } else {
                self.historyNode.scrollScreenToTop()
            }
        }
    }
    
    @objc func backgroundEffectTap(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.dismissAsOverlay()
        }
    }
    
    func updateDropInteraction(isActive: Bool) {
        if isActive {
            if self.dropDimNode == nil {
                let dropDimNode = ASDisplayNode()
                dropDimNode.backgroundColor = self.chatPresentationInterfaceState.theme.chatList.backgroundColor.withAlphaComponent(0.35)
                self.dropDimNode = dropDimNode
                self.contentContainerNode.contentNode.addSubnode(dropDimNode)
                if let (layout, _) = self.validLayout {
                    dropDimNode.frame = CGRect(origin: CGPoint(), size: layout.size)
                    dropDimNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                }
            }
        } else if let dropDimNode = self.dropDimNode {
            self.dropDimNode = nil
            dropDimNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { [weak dropDimNode] _ in
                dropDimNode?.removeFromSupernode()
            })
        }
    }
    
    private func updateLayoutInternal(transition: ContainedViewLayoutTransition) {
        if let (layout, navigationHeight) = self.validLayout {
            self.containerLayoutUpdated(layout, navigationBarHeight: navigationHeight, transition: transition, listViewTransaction: { updateSizeAndInsets, additionalScrollDistance, scrollToTop, completion in
                self.historyNode.updateLayout(transition: transition, updateSizeAndInsets: updateSizeAndInsets, additionalScrollDistance: additionalScrollDistance, scrollToTop: scrollToTop, completion: completion)
            }, updateExtraNavigationBarBackgroundHeight: { _, _, _ in
            })
        }
    }
    
    private func panGestureBegan(location: CGPoint) {
        // A new touch sequence: whatever the previous one did to the input node is no longer "current".
        // Cleared BEFORE the guards below, so a sequence that never becomes an input-node drag still
        // clears a `true` left by the one before it.
        self.dismissedInputNodeByCurrentGestureValue = false
        
        guard let derivedLayoutState = self.derivedLayoutState, let (validLayout, _) = self.validLayout else {
            return
        }
        if self.upperInputPositionBound != nil {
            return
        }
        if let inputHeight = validLayout.inputHeight {
            if !inputHeight.isZero {
                return
            }
        }
        
        let keyboardGestureBeginLocation = location
        let accessoryHeight = self.getWindowInputAccessoryHeight()
        if let inputHeight = derivedLayoutState.inputNodeHeight, !inputHeight.isZero, keyboardGestureBeginLocation.y < validLayout.size.height - inputHeight - accessoryHeight, !self.inputPanelContainerNode.stableIsExpanded {
            var enableGesture = true
            if let view = self.view.hitTest(location, with: nil) {
                if doesViewTreeDisableInteractiveTransitionGestureRecognizer(view) {
                    enableGesture = false
                }
            }
            
            if let peer = self.chatPresentationInterfaceState.renderedPeer?.peer as? TelegramUser, peer.botInfo != nil, case .inputButtons = self.chatPresentationInterfaceState.inputMode, self.chatPresentationInterfaceState.keyboardButtonsMessage?.visibleButtonKeyboardMarkup?.flags.contains(.persistent) == true {
                enableGesture = false
            }
            
            if enableGesture {
                self.keyboardGestureBeginLocation = keyboardGestureBeginLocation
                self.keyboardGestureAccessoryHeight = accessoryHeight
            }
        }
    }
    
    private func panGestureMoved(location: CGPoint) {
        if let keyboardGestureBeginLocation = self.keyboardGestureBeginLocation {
            let currentLocation = location
            let deltaY = keyboardGestureBeginLocation.y - location.y
            if deltaY * deltaY >= 3.0 * 3.0 || self.upperInputPositionBound != nil {
                self.upperInputPositionBound = currentLocation.y + (self.keyboardGestureAccessoryHeight ?? 0.0)
                self.updateLayoutInternal(transition: .immediate)
            }
        }
    }
    
    private func panGestureEnded(location: CGPoint, velocity: CGPoint?) {
        guard let derivedLayoutState = self.derivedLayoutState, let (validLayout, _) = self.validLayout else {
            return
        }
        if self.keyboardGestureBeginLocation == nil {
            return
        }
        
        self.keyboardGestureBeginLocation = nil
        let currentLocation = location
        
        let accessoryHeight = (self.keyboardGestureAccessoryHeight ?? 0.0)
        
        var canDismiss = false
        if let upperInputPositionBound = self.upperInputPositionBound, upperInputPositionBound >= validLayout.size.height - accessoryHeight {
            canDismiss = true
        } else if let velocity = velocity, velocity.y > 100.0 {
            canDismiss = true
        }
        
        if canDismiss, let inputHeight = derivedLayoutState.inputNodeHeight, currentLocation.y + (self.keyboardGestureAccessoryHeight ?? 0.0) > validLayout.size.height - inputHeight {
            // This release spent the finger's downward motion on the entity keyboard. Published for the
            // rest of the touch sequence so the history list — dragged by the SAME finger, and told of
            // its own release later, in gesture action dispatch — can decline to also fling.
            self.dismissedInputNodeByCurrentGestureValue = true
            self.upperInputPositionBound = nil
            self.dismissInput()
        } else {
            self.upperInputPositionBound = nil
            self.updateLayoutInternal(transition: .animated(duration: 0.25, curve: .spring))
        }
    }
    
    /// Whether the touch sequence currently being delivered has already had its downward motion claimed
    /// by an interactive input dismissal — the entity keyboard (this node's own `WindowPanRecognizer`)
    /// or the system keyboard (`Window1`'s).
    ///
    /// Both dismissals are decided in touch DELIVERY, which precedes the gesture action dispatch where a
    /// scroll backend reports its release, so this is already settled by the time the history list asks.
    /// It is NOT the same question as `dismissedInputByDragging` in `containerLayoutUpdated`: that one is
    /// derived from a completed layout pass, which happens after the release and would answer too late.
    var dismissedInputByCurrentGesture: Bool {
        if self.dismissedInputNodeByCurrentGestureValue {
            return true
        }
        return self.view.windowHost?.dismissedKeyboardByCurrentGesture ?? false
    }
    
    func cancelInteractiveKeyboardGestures() {
        self.dismissedInputNodeByCurrentGestureValue = false
        self.panRecognizer?.isEnabled = false
        self.panRecognizer?.isEnabled = true
        
        if self.upperInputPositionBound != nil {
            self.updateLayoutInternal(transition: .animated(duration: 0.25, curve: .spring))
        }
        
        if self.keyboardGestureBeginLocation != nil {
            self.keyboardGestureBeginLocation = nil
        }
    }
    
    func openStickers(beginWithEmoji: Bool) {
        self.openStickersBeginWithEmoji = beginWithEmoji
        
        if self.openStickersDisposable == nil {
            self.openStickersDisposable = (self.inputMediaNodeDataPromise.get()
            |> take(1)
            |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                guard let strongSelf = self else {
                    return
                }
                
                strongSelf.interfaceInteraction?.updateInputModeAndDismissedButtonKeyboardMessageId({ state in
                    return (.media(mode: .other, expanded: nil, focused: false), state.interfaceState.messageActionsState.closedButtonKeyboardMessageId)
                })
                
                if let emojiPackTooltipController = strongSelf.controller?.emojiPackTooltipController {
                    strongSelf.controller?.emojiPackTooltipController = nil
                    emojiPackTooltipController.dismiss()
                    
                    Queue.mainQueue().after(0.1) {
                        if let inputNode = strongSelf.inputNode as? ChatEntityKeyboardInputNode {
                            inputNode.scrollToGroupEmoji()
                        }
                    }
                }
            })
        }
    }
    
    func openExpandedInput() {
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            
            guard let textInputPanelNode = self.textInputPanelNode else {
                return
            }
            
            // The composer's chat input STATE is the single source of truth for this handoff (both
            // directions flow through `ChatInputContent`, not a direct node poke), so undo / drafts / send /
            // state-observers all see one consistent value. OUT: convert the live composer content →
            // `(Document, media, emojiFiles)` to seed the expanded editor. IN: convert the editor's
            // `(document, media, emojiFiles)` → a `ChatTextInputState` and apply it through the canonical
            // interface-state mutation (the panel SET path then lands it on the node). Media AND custom-emoji
            // files ride the `ChatInputContent` converters — the emoji files are required so a custom emoji
            // round-trips (the editor `Document` carries only fileIds; the file must be re-attached to render).
            let (seedDocument, seedMedia, seedEmojiFiles) = await documentMediaAndEmojiAsync(engine: self.context.engine, fromChatInputContent: textInputPanelNode.inputTextState.content)
            let isSecretChat = self.chatLocation.peerId?.namespace == Namespaces.Peer.SecretChat
            let editorScreen = RichTextAttachmentScreen(
                context: self.context,
                mode: .edit(initialDocument: seedDocument, media: seedMedia, emojiFiles: seedEmojiFiles),
                sendMessage: { [weak self] document, media, emojiFiles, sendWithoutFormatting in
                    guard let self else {
                        return
                    }
                    let content = chatInputContent(fromDocument: document, media: media, emojiFiles: emojiFiles)
                    self.controller?.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                        return state.updatedInterfaceState { interfaceState in
                            return interfaceState.withUpdatedEffectiveInputState(ChatTextInputState(content: content, selectionRange: content.length ..< content.length))
                        }
                    }, completion: { [weak self] _ in
                        guard let self else {
                            return
                        }
                        self.sendCurrentMessage(sendWithoutFormatting: sendWithoutFormatting)
                    })
                },
                syncContent: { [weak self] document, media, emojiFiles in
                    guard let self else {
                        return
                    }
                    let content = chatInputContent(fromDocument: document, media: media, emojiFiles: emojiFiles)
                    self.controller?.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                        return state.updatedInterfaceState { interfaceState in
                            return interfaceState.withUpdatedEffectiveInputState(ChatTextInputState(content: content, selectionRange: content.length ..< content.length))
                        }
                    })
                },
                sendContextActions: (!isSecretChat && self.chatPresentationInterfaceState.interfaceState.editMessage == nil ? self.chatLocation.peerId.flatMap { peerId in
                    return RichTextAttachmentScreenSendContextActions(
                        peerId: peerId,
                        send: { [weak self] document, media, emojiFiles, sendWithoutFormatting, mode, parameters in
                            guard let self else {
                                return
                            }
                            let content = chatInputContent(fromDocument: document, media: media, emojiFiles: emojiFiles)
                            self.controller?.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                                return state.updatedInterfaceState { interfaceState in
                                    return interfaceState.withUpdatedEffectiveInputState(ChatTextInputState(content: content, selectionRange: content.length ..< content.length))
                                }
                            }, completion: { [weak self] _ in
                                guard let self else {
                                    return
                                }
                                let messageEffect = parameters?.effect.flatMap(ChatSendMessageEffect.init)
                                switch mode {
                                case .generic:
                                    self.sendCurrentMessage(messageEffect: messageEffect, sendWithoutFormatting: sendWithoutFormatting)
                                case .silently:
                                    self.sendCurrentMessage(silentPosting: true, messageEffect: messageEffect, sendWithoutFormatting: sendWithoutFormatting)
                                case .whenOnline:
                                    self.sendCurrentMessage(scheduleTime: scheduleWhenOnlineTimestamp, messageEffect: messageEffect, sendWithoutFormatting: sendWithoutFormatting, completion: { [weak self] in
                                        guard let self, let controller = self.controller else {
                                            return
                                        }
                                        controller.updateChatPresentationInterfaceState(animated: true, interactive: false, saveInterfaceState: controller.presentationInterfaceState.subject != .scheduledMessages, {
                                            $0.updatedInterfaceState { $0.withUpdatedReplyMessageSubject(nil).withUpdatedSendMessageEffect(nil).withUpdatedPostSuggestionState(nil).withUpdatedForwardMessageIds(nil).withUpdatedForwardOptionsState(nil).withUpdatedComposeInputState(ChatTextInputState(inputText: NSAttributedString(string: ""))) }
                                        })
                                        controller.openScheduledMessages()
                                    })
                                }
                            })
                        },
                        schedule: { [weak self] document, media, emojiFiles, _, parameters in
                            guard let self else {
                                return
                            }
                            let content = chatInputContent(fromDocument: document, media: media, emojiFiles: emojiFiles)
                            self.controller?.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                                return state.updatedInterfaceState { interfaceState in
                                    return interfaceState.withUpdatedEffectiveInputState(ChatTextInputState(content: content, selectionRange: content.length ..< content.length))
                                }
                            })
                            self.controller?.controllerInteraction?.scheduleCurrentMessage(parameters)
                        }
                    )
                } : nil),
                preuploadPeerId: self.chatLocation.peerId,
                presentAttachmentMenu: isSecretChat ? nil : { [weak self] request, completion in
                    guard let self else {
                        return
                    }
                    self.controller?.presentRichTextAttachmentMenu(request: request, completion: completion)
                },
                presentFormulaEditor: { [weak self] initialValue, completion in
                    guard let self else {
                        return
                    }
                    self.controller?.presentFormulaEditor(initialValue: initialValue, completion: completion)
                },
                pastedMarkdownParser: { context, text in
                    return chatInputContentFromPastedMarkdown(context: context, plainText: text, entityExpressibleOptions: [])
                }
            )
            editorScreen.navigationPresentation = .modal
            self.controller?.push(editorScreen)
        }
    }

    /// Keeps rich-draft media uploading across the gap between the expanded editor closing and the
    /// draft-sync operation picking the draft up. The DURABLE holder is the persisted draft
    /// (ManagedSynchronizeChatInputStateOperations); this only covers the handoff.
    private var richMediaPreuploadNeeds: MediaPreuploadNeeds?

    private func updateRichMediaPreuploadNeeds() {
        guard let peerId = self.chatLocation.peerId else {
            return
        }
        let media = self.chatPresentationInterfaceState.interfaceState.composeInputState.content.allMedia
        // Keeps a plain-text chat, which never touches rich media, from allocating anything.
        if media.isEmpty && self.richMediaPreuploadNeeds == nil {
            return
        }
        let needs: MediaPreuploadNeeds
        if let existing = self.richMediaPreuploadNeeds {
            needs = existing
        } else {
            needs = self.context.engine.messages.makeMediaPreuploadNeeds()
            self.richMediaPreuploadNeeds = needs
        }
        needs.update(peerId: peerId, media: media)
    }

    func openAICompose() {
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            
            var effectivePresentationInterfaceState = self.chatPresentationInterfaceState
            
            if let textInputPanelNode = self.textInputPanelNode {
                effectivePresentationInterfaceState = effectivePresentationInterfaceState.updatedInterfaceState { $0.withUpdatedEffectiveInputState(textInputPanelNode.inputTextState) }
            }
            
            let effectiveInputContent: ChatInputContent
            var isEdit = false
            if effectivePresentationInterfaceState.interfaceState.editMessage != nil {
                isEdit = true
                effectiveInputContent = effectivePresentationInterfaceState.interfaceState.effectiveInputState.content
            } else {
                effectiveInputContent = effectivePresentationInterfaceState.interfaceState.composeInputState.content
            }
            
            if effectiveInputContent.isEmpty {
                return
            }
            
            let composedInputText: ComposedRichMessage
            if effectiveInputContent.isEntityExpressible() {
                let effectiveInputText = expandedInputStateAttributedString(attributedString(from: effectiveInputContent))
                if effectiveInputText.length == 0 {
                    return
                }
                let inputText = trimChatInputText(effectiveInputText)
                var entities: [MessageTextEntity] = []
                if inputText.length != 0 {
                    if case let .customChatContents(customChatContents) = self.chatPresentationInterfaceState.subject, case .businessLinkSetup = customChatContents.kind {
                        entities = generateChatInputTextEntities(inputText, generateLinks: false)
                    } else {
                        entities = generateTextEntities(inputText.string, enabledTypes: .all, currentEntities: generateChatInputTextEntities(inputText, maxAnimatedEmojisInText: 0))
                    }
                }
                composedInputText = .plain(text: inputText.string, entities: entities)
            } else {
                // Mirrors the send path (ChatControllerNode ~4982): structured content that entities
                // can't express goes to the AI as a rich InstantPage; no trim, matching send.
                composedInputText = .rich(instantPage: instantPage(from: effectiveInputContent))
            }
            
            self.controller?.push(await TextProcessingScreen(
                context: self.context,
                mode: .edit(
                    saveRestoreStateId: self.chatLocation.peerId,
                    completion: { [weak self] text in
                        guard let self, let controller = self.controller else {
                            return
                        }
                        let inputState = chatTextInputState(fromComposedRichMessage: text)
                        controller.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                            return state.updatedInterfaceState { interfaceState in
                                return interfaceState.withUpdatedEffectiveInputState(inputState)
                            }.updatedInputMode({ _ in return .text })
                        })
                        // The text is already rewritten: with "Always use in this chat" just turned on, sending it
                        // unchanged must not rewrite it once more.
                        self.textInputPanelNode?.skipAlwaysAIRewrite(forText: inputState.content.plainText)
                    },
                    send: { [weak self] text in
                        guard let self, let controller = self.controller else {
                            return
                        }
                        controller.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                            return state.updatedInterfaceState { interfaceState in
                                return interfaceState.withUpdatedEffectiveInputState(chatTextInputState(fromComposedRichMessage: text))
                            }
                        })
                        self.sendCurrentMessage()
                    },
                    sendContextActions: isEdit ? nil : self.chatLocation.peerId.flatMap { peerId in return TextProcessingScreen.SendContextActions(
                            peerId: peerId,
                            send: { [weak self] text, mode, parameters in
                                guard let self, let controller = self.controller else {
                                    return
                                }
                                controller.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                                    return state.updatedInterfaceState { interfaceState in
                                        return interfaceState.withUpdatedEffectiveInputState(chatTextInputState(fromComposedRichMessage: text))
                                    }
                                })
                                switch mode {
                                case .generic:
                                    controller.controllerInteraction?.sendCurrentMessage(false, parameters?.effect.flatMap(ChatSendMessageEffect.init))
                                case .silently:
                                    controller.controllerInteraction?.sendCurrentMessage(true, parameters?.effect.flatMap(ChatSendMessageEffect.init))
                                case .whenOnline:
                                    controller.chatDisplayNode.sendCurrentMessage(scheduleTime: scheduleWhenOnlineTimestamp, messageEffect: parameters?.effect.flatMap(ChatSendMessageEffect.init)) { [weak self] in
                                        guard let self, let controller = self.controller else {
                                            return
                                        }
                                        controller.updateChatPresentationInterfaceState(animated: true, interactive: false, saveInterfaceState: controller.presentationInterfaceState.subject != .scheduledMessages, {
                                            $0.updatedInterfaceState { $0.withUpdatedReplyMessageSubject(nil).withUpdatedSendMessageEffect(nil).withUpdatedPostSuggestionState(nil).withUpdatedForwardMessageIds(nil).withUpdatedForwardOptionsState(nil).withUpdatedComposeInputState(ChatTextInputState(inputText: NSAttributedString(string: ""))) }
                                        })
                                        controller.openScheduledMessages()
                                    }
                                }
                            },
                            schedule: { [weak self] text, params in
                                guard let self, let controller = self.controller else {
                                    return
                                }
                                controller.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                                    return state.updatedInterfaceState { interfaceState in
                                        return interfaceState.withUpdatedEffectiveInputState(chatTextInputState(fromComposedRichMessage: text))
                                    }
                                })
                                controller.controllerInteraction?.scheduleCurrentMessage(params)
                            }
                        )
                    }
                ),
                inputText: composedInputText,
                copyResult: { [weak self] text in
                    guard let self, let controller = self.controller else {
                        return
                    }
                    storeComposedRichMessageInPasteboard(text)

                    let infoText = controller.presentationData.strings.Conversation_TextCopied
                    controller.present(UndoOverlayController(presentationData: controller.presentationData, content: .copy(text: infoText), elevatedLayout: false, animateInAsReplacement: false, action: { _ in
                            return true
                    }), in: .current)
                },
                translateChat: nil
            ))
        }
    }
    
    func maybeSendEphemeralMessage(sendNormally: @escaping () -> Void) {
        var isScheduledMessages = false
        if case .scheduledMessages = self.chatPresentationInterfaceState.subject {
            isScheduledMessages = true
        }

        let interfaceState = self.chatPresentationInterfaceState.interfaceState
        let inputText = interfaceState.effectiveInputState.inputText.string
        if !isScheduledMessages, interfaceState.editMessage == nil, interfaceState.postSuggestionState == nil, interfaceState.forwardMessageIds == nil, let peerId = self.chatLocation.peerId, mayContainTypedEphemeralBotCommand(inputText) {
            let _ = (self.context.engine.peers.peerCommands(id: peerId)
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] peerCommands in
                guard let self else {
                    return
                }

                if let resolved = resolveEphemeralBotCommand(text: inputText, peerCommands: peerCommands) {
                    let replyMessageSubject = self.chatPresentationInterfaceState.interfaceState.replyMessageSubject
                    self.setupSendActionOnViewUpdate({ [weak self] in
                        guard let strongSelf = self else {
                            return
                        }
                        strongSelf.collapseInput()

                        strongSelf.controller?.updateChatPresentationInterfaceState(animated: true, interactive: false, {
                            $0.updatedInterfaceState { $0.withUpdatedReplyMessageSubject(nil).withUpdatedSendMessageEffect(nil).withUpdatedPostSuggestionState(nil).withUpdatedComposeInputState(ChatTextInputState(inputText: NSAttributedString(string: ""))).withUpdatedComposeDisableUrlPreviews([]) }
                        })
                    }, nil)

                    var attributes: [MessageAttribute] = [
                        EphemeralOutgoingMessageAttribute(botPeerId: resolved.botPeerId, randomId: 0, state: .sending)
                    ]
                    if !resolved.entities.isEmpty {
                        attributes.append(TextEntitiesMessageAttribute(entities: resolved.entities))
                    }
                    let _ = self.sendMessages([.message(text: resolved.text, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: self.chatLocation.threadId, replyToMessageId: replyMessageSubject?.subjectModel, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])], nil, nil, nil, false, false, false)
                } else {
                    sendNormally()
                }
            })
        } else {
            sendNormally()
        }
    }

    func sendCurrentMessage(silentPosting: Bool? = nil, scheduleTime: Int32? = nil, repeatPeriod: Int32? = nil, postpone: Bool = false, messageEffect: ChatSendMessageEffect? = nil, sendWithoutFormatting: Bool = false, handleSupportSwitch: Bool = false, supportContact: TelegramMediaContact? = nil, completion: @escaping () -> Void = {}) {
        guard let textInputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode else {
            return
        }
        self.historyNode.justSentTextMessage = true
        
        if let richTextInputNode = textInputPanelNode.richTextInputNode, richTextInputNode.isInputFirstResponder {
            richTextInputNode.applyAutocorrection()
        }
        
        var effectivePresentationInterfaceState = self.chatPresentationInterfaceState
        
        if let textInputPanelNode = self.textInputPanelNode {
            effectivePresentationInterfaceState = effectivePresentationInterfaceState.updatedInterfaceState { $0.withUpdatedEffectiveInputState(textInputPanelNode.inputTextState) }
        }
        
        if let _ = effectivePresentationInterfaceState.interfaceState.editMessage, effectivePresentationInterfaceState.interfaceState.postSuggestionState == nil {
            self.interfaceInteraction?.editMessage()
        } else {
            var isScheduledMessages = false
            if case .scheduledMessages = effectivePresentationInterfaceState.subject {
                isScheduledMessages = true
            }
            
            if let _ = effectivePresentationInterfaceState.slowmodeState, !isScheduledMessages && scheduleTime == nil {
                if let rect = self.frameForInputActionButton() {
                    self.interfaceInteraction?.displaySlowmodeTooltip(self.view, rect)
                }
                return
            }
            
            var messages: [EnqueueMessage] = []
            
            let effectiveInputText: NSAttributedString
            let composeContent = effectivePresentationInterfaceState.interfaceState.composeInputState.content
            let isNewMessage = effectivePresentationInterfaceState.interfaceState.editMessage == nil
            let isSecretChat = effectivePresentationInterfaceState.chatLocation.peerId?.namespace == Namespaces.Peer.SecretChat
            let requiresRichContent = isNewMessage && !composeContent.isEmpty && !composeContent.isEntityExpressible(options: [])
            let peerSpecificEmojiPack = (self.controller?.contentData?.state.peerView?.cachedData as? CachedChannelData)?.emojiPack

            if requiresRichContent && (isSecretChat || !self.context.isRichTextUnlocked) && !sendWithoutFormatting {
                if let controller = self.controller {
                    let strings = controller.presentationData.strings
                    var actions: [TextAlertAction] = []
                    if !isSecretChat {
                        actions.append(TextAlertAction(type: .defaultAction, title: strings.RichText_SubscribeToPremium, action: { [weak self] in
                            guard let self else {
                                return
                            }
                            let premiumController = self.context.sharedContext.makePremiumIntroController(context: self.context, source: .richText, forceDark: false, dismissed: nil)
                            self.controller?.push(premiumController)
                        }))
                    }
                    actions.append(contentsOf: [
                        TextAlertAction(type: .genericAction, title: strings.RichText_SendWithoutFormatting, action: { [weak self] in
                            self?.sendCurrentMessage(silentPosting: silentPosting, scheduleTime: scheduleTime, repeatPeriod: repeatPeriod, postpone: postpone, messageEffect: messageEffect, sendWithoutFormatting: true, handleSupportSwitch: handleSupportSwitch, supportContact: supportContact, completion: completion)
                        }),
                        TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {})
                    ])
                    let explanation = isSecretChat ? "Secret Chats can send text and inline formatting from this message." : strings.RichText_RemoveFormattingText //TODOLANG
                    controller.present(textAlertController(context: self.context, title: strings.RichText_RemoveFormattingTitle, text: explanation, actions: actions, actionLayout: .vertical), in: .window(.root))
                }
                return
            }
            
            if sendWithoutFormatting {
                effectiveInputText = entityPreservingFallbackAttributedString(from: composeContent, preserveCustomEmoji: { [weak self] _, file in
                    guard let self else {
                        return false
                    }
                    if self.context.isPremium {
                        return true
                    }
                    guard let file else {
                        return false
                    }
                    if !file.isPremiumEmoji {
                        return true
                    }
                    for attribute in file.attributes {
                        if case let .CustomEmoji(_, _, _, packReference) = attribute, case let .id(id, _) = packReference {
                            return id == peerSpecificEmojiPack?.id.id
                        }
                    }
                    return false
                })
            } else if effectivePresentationInterfaceState.interfaceState.editMessage != nil && effectivePresentationInterfaceState.interfaceState.postSuggestionState != nil {
                effectiveInputText = expandedInputStateAttributedString(effectivePresentationInterfaceState.interfaceState.effectiveInputState.inputText)
            } else {
                effectiveInputText = expandedInputStateAttributedString(effectivePresentationInterfaceState.interfaceState.composeInputState.inputText)
            }

            if isSecretChat && sendWithoutFormatting && trimChatInputText(effectiveInputText).length == 0 {
                return
            }

            // Rich-message routing: new messages only (editMessage == nil), structural content the entity
            // set can't express (heading/list/table/media), and non-empty. Entity-expressible content
            // (text/quote/code/collapsed-quote/mention/date/custom-emoji-in-body) keeps the text+entities path.
            // `chatComposerSendRoute` (TextFormat), shared with the composer harness's send-path oracle.
            let sendAsRichMessage = !isSecretChat && chatComposerSendRoute(
                content: composeContent,
                isNewMessage: effectivePresentationInterfaceState.interfaceState.editMessage == nil,
                sendWithoutFormatting: sendWithoutFormatting) == .rich
            
            var inlineStickers: [MediaId: Media] = [:]
            var firstLockedPremiumEmoji: TelegramMediaFile?
            var bubbleUpEmojiOrStickersetsById: [Int64: ItemCollectionId] = [:]
            effectiveInputText.enumerateAttribute(ChatTextInputAttributes.customEmoji, in: NSRange(location: 0, length: effectiveInputText.length), using: { value, _, _ in
                if let value = value as? ChatTextInputTextCustomEmojiAttribute {
                    if let file = value.file {
                        inlineStickers[file.fileId] = file
                        if let packId = value.interactivelySelectedFromPackId {
                            bubbleUpEmojiOrStickersetsById[file.fileId.id] = packId
                        }
                        
                        var isPeerSpecific = false
                        for attribute in file.attributes {
                            if case let .CustomEmoji(_, _, _, packReference) = attribute, case let .id(id, _) = packReference {
                                isPeerSpecific = id == peerSpecificEmojiPack?.id.id
                            }
                        }
                        
                        if file.isPremiumEmoji && !self.chatPresentationInterfaceState.isPremium && self.chatPresentationInterfaceState.chatLocation.peerId != self.context.account.peerId && !isPeerSpecific {
                            if firstLockedPremiumEmoji == nil {
                                firstLockedPremiumEmoji = file
                            }
                        }
                    }
                }
            })
            
            if let firstLockedPremiumEmoji = firstLockedPremiumEmoji {
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                self.controllerInteraction.displayUndo(.sticker(context: context, file: firstLockedPremiumEmoji, loop: true, title: nil, text: presentationData.strings.EmojiInput_PremiumEmojiToast_Text, undoText: presentationData.strings.EmojiInput_PremiumEmojiToast_Action, customAction: { [weak self] in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.dismissTextInput()
                    
                    var replaceImpl: ((ViewController) -> Void)?
                    let controller = PremiumDemoScreen(context: strongSelf.context, subject: .animatedEmoji, action: {
                        let controller = PremiumIntroScreen(context: strongSelf.context, source: .animatedEmoji)
                        replaceImpl?(controller)
                    })
                    replaceImpl = { [weak controller] c in
                        controller?.replace(with: c)
                    }
                    strongSelf.controller?.present(controller, in: .window(.root), with: nil)
                }))
                
                return
            }
            
            if let replyMessageSubject = self.chatPresentationInterfaceState.interfaceState.replyMessageSubject, let quote = replyMessageSubject.quote {
                if let replyMessage = self.chatPresentationInterfaceState.replyMessage {
                    let nsText = replyMessage.text as NSString
                    var startIndex = 0
                    var found = false
                    if let richText = quote.richText {
                        // A rich quote is checked by the server's own rule against the page it was cut
                        // from; a page still partial (before Show more) is checked as far as it goes.
                        if let attribute = replyMessage.richText {
                            let page = attribute.fullInstantPage ?? attribute.instantPage
                            found = richReplyQuoteMatches(richText, nodes: page.quotableNodes, isPartialPage: !page.isComplete, offset: quote.offset)
                        }
                    } else {
                        while true {
                            let range = nsText.range(of: quote.text, range: NSRange(location: startIndex, length: nsText.length - startIndex))
                            if range.location != NSNotFound {
                                let subEntities = messageTextEntitiesInRange(entities: replyMessage.textEntitiesAttribute?.entities ?? [], range: range, onlyQuoteable: true)
                                if subEntities == quote.entities {
                                    found = true
                                    break
                                }

                                startIndex = range.upperBound
                            } else {
                                break
                            }
                        }
                    }

                    if !found, let controller = self.controller {
                        let authorName: String = (replyMessage.author.flatMap(EnginePeer.init))?.compactDisplayTitle ?? ""
                        let errorTextData =  self.chatPresentationInterfaceState.strings.Chat_ErrorQuoteOutdatedText(authorName)
                        let errorText = errorTextData.string
                        controller.present(textAlertController(context: self.context, title: self.chatPresentationInterfaceState.strings.Chat_ErrorQuoteOutdatedTitle, text: errorText, actions: [
                            TextAlertAction(type: .genericAction, title: self.chatPresentationInterfaceState.strings.Common_Cancel, action: {}),
                            TextAlertAction(type: .defaultAction, title: self.chatPresentationInterfaceState.strings.Chat_ErrorQuoteOutdatedActionEdit, action: { [weak self] in
                                guard let self, let controller = self.controller else {
                                    return
                                }
                                controller.updateChatPresentationInterfaceState(interactive: false, { presentationInterfaceState in
                                    return presentationInterfaceState.updatedInterfaceState { interfaceState in
                                        guard var replyMessageSubject = interfaceState.replyMessageSubject else {
                                            return interfaceState
                                        }
                                        replyMessageSubject.quote = nil
                                        return interfaceState.withUpdatedReplyMessageSubject(replyMessageSubject)
                                    }
                                })
                                presentChatLinkOptions(selfController: controller, sourceView: controller.displayNode.view)
                            }),
                        ], parseMarkdown: true), in: .window(.root))
                        
                        return
                    }
                }
            }
            
            let timestamp = CACurrentMediaTime()
            if self.lastSendTimestamp + 0.15 > timestamp {
                return
            }
            self.lastSendTimestamp = timestamp
            
            self.updateTypingActivity(false)
            
            let trimmedInputText = effectiveInputText.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let peerId = effectivePresentationInterfaceState.chatLocation.peerId
            if peerId?.namespace != Namespaces.Peer.SecretChat, let interactiveEmojis = self.interactiveEmojis, interactiveEmojis.emojis.contains(trimmedInputText), effectiveInputText.attribute(ChatTextInputAttributes.customEmoji, at: 0, effectiveRange: nil) == nil {
                messages.append(.message(text: "", attributes: [], inlineStickers: [:], mediaReference: AnyMediaReference.standalone(media: TelegramMediaDice(emoji: trimmedInputText)), threadId: self.chatLocation.threadId, replyToMessageId: self.chatPresentationInterfaceState.interfaceState.replyMessageSubject?.subjectModel, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))
            } else {
                
                var mediaReference: AnyMediaReference?
                var webpage: TelegramMediaWebpage?
                if let urlPreview = self.chatPresentationInterfaceState.urlPreview {
                    if self.chatPresentationInterfaceState.interfaceState.composeDisableUrlPreviews.contains(urlPreview.url) {
                    } else {
                        webpage = urlPreview.webPage
                    }
                }
                mediaReference = webpage.flatMap(AnyMediaReference.standalone)
                
                if let postSuggestionState = effectivePresentationInterfaceState.interfaceState.postSuggestionState, let editingOriginalMessageId = postSuggestionState.editingOriginalMessageId {
                    if let editMessageState = effectivePresentationInterfaceState.editMessageState, let mediaReferenceValue = editMessageState.mediaReference {
                        mediaReference = mediaReferenceValue
                    } else {
                        if let message = self.historyNode.messageInCurrentHistoryView(editingOriginalMessageId)?._asMessage() {
                            for media in message.effectiveMedia {
                                if media is TelegramMediaFile || media is TelegramMediaImage {
                                    mediaReference = .message(message: MessageReference(message), media: media)
                                }
                            }
                        }
                    }
                }
                
                if sendAsRichMessage {
                    var attributes: [MessageAttribute] = [RichTextMessageAttribute(instantPage: instantPage(from: composeContent), fullInstantPage: nil)]

                    // url-preview attribute parity (duplicated, not shared, to keep the text loop byte-identical)
                    if let urlPreview = self.chatPresentationInterfaceState.urlPreview {
                        if self.chatPresentationInterfaceState.interfaceState.composeDisableUrlPreviews.contains(urlPreview.url) {
                            attributes.append(OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews]))
                        } else {
                            attributes.append(WebpagePreviewMessageAttribute(leadingPreview: !urlPreview.positionBelowText, forceLargeMedia: urlPreview.largeMedia, isManuallyAdded: true, isSafe: false))
                        }
                    }

                    // bubble-up parity: same harvested source + dedupe + ">1 → clear" rule as the text loop,
                    // applied to this single rich message.
                    var bubbleUpEmojiOrStickersets: [ItemCollectionId] = []
                    for packId in bubbleUpEmojiOrStickersetsById.values {
                        if !bubbleUpEmojiOrStickersets.contains(packId) {
                            bubbleUpEmojiOrStickersets.append(packId)
                        }
                    }
                    if bubbleUpEmojiOrStickersets.count > 1 {
                        bubbleUpEmojiOrStickersets.removeAll()
                    }

                    messages.append(.message(text: "", attributes: attributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: self.chatLocation.threadId, replyToMessageId: self.chatPresentationInterfaceState.interfaceState.replyMessageSubject?.subjectModel, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets))
                } else {
                do {
                    var isBusinessLinkSetup = false
                    if case let .customChatContents(customChatContents) = self.chatPresentationInterfaceState.subject, case .businessLinkSetup = customChatContents.kind {
                        isBusinessLinkSetup = true
                    }
                    // Markdown conversion, trim, the 4096 split and each piece's entities:
                    // `chatComposerTextMessages` (TextFormat), shared with the composer harness's send-path oracle.
                    let textMessages = chatComposerTextMessages(effectiveInputText: effectiveInputText, businessLinkSetup: isBusinessLinkSetup)
                    for (text, entities) in textMessages.pieces {
                        do {
                            var attributes: [MessageAttribute] = []
                            if !entities.isEmpty {
                                attributes.append(TextEntitiesMessageAttribute(entities: entities))
                            }
                            
                            if let urlPreview = self.chatPresentationInterfaceState.urlPreview {
                                if self.chatPresentationInterfaceState.interfaceState.composeDisableUrlPreviews.contains(urlPreview.url) {
                                    attributes.append(OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews]))
                                } else {
                                    attributes.append(WebpagePreviewMessageAttribute(leadingPreview: !urlPreview.positionBelowText, forceLargeMedia: urlPreview.largeMedia, isManuallyAdded: true, isSafe: false))
                                }
                            }
                            
                            var bubbleUpEmojiOrStickersets: [ItemCollectionId] = []
                            for entity in entities {
                                if case let .CustomEmoji(_, fileId) = entity.type {
                                    if let packId = bubbleUpEmojiOrStickersetsById[fileId] {
                                        if !bubbleUpEmojiOrStickersets.contains(packId) {
                                            bubbleUpEmojiOrStickersets.append(packId)
                                        }
                                    }
                                }
                            }
                            
                            if bubbleUpEmojiOrStickersets.count > 1 {
                                bubbleUpEmojiOrStickersets.removeAll()
                            }
                            
                            messages.append(.message(text: text.string, attributes: attributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: self.chatLocation.threadId, replyToMessageId: self.chatPresentationInterfaceState.interfaceState.replyMessageSubject?.subjectModel, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets))
                            mediaReference = nil
                        }
                    }
                }
                
                if let mediaReferenceValue = mediaReference {
                    mediaReference = nil
                    messages.append(.message(text: "", attributes: [], inlineStickers: inlineStickers, mediaReference: mediaReferenceValue, threadId: self.chatLocation.threadId, replyToMessageId: self.chatPresentationInterfaceState.interfaceState.replyMessageSubject?.subjectModel, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))
                }
                }

                var forwardingToSameChat = false
                if case let .peer(id) = self.chatPresentationInterfaceState.chatLocation, id.namespace == Namespaces.Peer.CloudUser, id != self.context.account.peerId, let forwardMessageIds = self.chatPresentationInterfaceState.interfaceState.forwardMessageIds, forwardMessageIds.count == 1 {
                    for messageId in forwardMessageIds {
                        if messageId.peerId == id {
                            forwardingToSameChat = true
                        }
                    }
                }
                if !messages.isEmpty && forwardingToSameChat {
                    self.controllerInteraction.displaySwipeToReplyHint()
                }
            }
            
            var postEmptyMessages = false
            if case let .customChatContents(customChatContents) = self.chatPresentationInterfaceState.subject {
                switch customChatContents.kind {
                case .hashTagSearch:
                    break
                case .quickReplyMessageInput:
                    break
                case .welcomeMessages:
                    break
                case .businessLinkSetup:
                    postEmptyMessages = true
                }
            }
            
            if !messages.isEmpty, let messageEffect {
                messages[0] = messages[0].withUpdatedAttributes { attributes in
                    var attributes = attributes
                    attributes.append(EffectMessageAttribute(id: messageEffect.id))
                    return attributes
                }
            }
            
            // The text carries the reply, as on TDesktop; a contact sent alone keeps it.
            let supportContactMessage: EnqueueMessage? = supportContact.flatMap { contact in
                return .message(text: "", attributes: [], inlineStickers: [:], mediaReference: AnyMediaReference.standalone(media: contact), threadId: self.chatLocation.threadId, replyToMessageId: messages.isEmpty ? self.chatPresentationInterfaceState.interfaceState.replyMessageSubject?.subjectModel : nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
            }
            
            if !messages.isEmpty || postEmptyMessages || self.chatPresentationInterfaceState.interfaceState.forwardMessageIds != nil || supportContactMessage != nil {
                if let forwardMessageIds = self.chatPresentationInterfaceState.interfaceState.forwardMessageIds {
                    var attributes: [MessageAttribute] = []
                    attributes.append(ForwardOptionsMessageAttribute(hideNames: self.chatPresentationInterfaceState.interfaceState.forwardOptionsState?.hideNames == true, hideCaptions: self.chatPresentationInterfaceState.interfaceState.forwardOptionsState?.hideCaptions == true))

                    var replyThreadId: Int64?
                    if case let .replyThread(replyThreadMessage) = self.chatPresentationInterfaceState.chatLocation {
                        replyThreadId = replyThreadMessage.threadId
                    }
                    
                    for id in forwardMessageIds.sorted() {
                        messages.append(.forward(source: id, threadId: replyThreadId, grouping: .auto, attributes: attributes, correlationId: nil))
                    }
                }
                
                let doSend: (Int64?) -> Void = { [weak self] overrideThreadId in
                    guard let self else {
                        return
                    }
                    
                    var messages = messages
                    if let overrideThreadId {
                        messages = messages.map { message in
                            return message.withUpdatedThreadId(overrideThreadId)
                        }
                    }
                    
                    var usedCorrelationId: Int64?
                    if !messages.isEmpty, case .message = messages[messages.count - 1] {
                        let correlationId = Int64.random(in: 0 ..< Int64.max)
                        messages[messages.count - 1] = messages[messages.count - 1].withUpdatedCorrelationId(correlationId)
                        
                        var replyPanel: ChatInputAccessoryPanelView?
                        if self.shouldAnimateMessageTransition, let inputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode, let textInput = inputPanelNode.makeSnapshotForTransition() {
                            replyPanel = inputPanelNode.accessoryPanelView
                            
                            usedCorrelationId = correlationId
                            let source: ChatMessageTransitionNodeImpl.Source = .textInput(textInput: ChatMessageTransitionNodeImpl.Source.TextInput(
                                backgroundView: textInput.backgroundView,
                                contentView: textInput.contentView,
                                sourceRect: textInput.sourceRect,
                                scrollOffset: textInput.scrollOffset
                            ), replyPanel: replyPanel)
                            self.messageTransitionNode.add(correlationId: correlationId, source: source, initiated: {
                            })
                        }
                    }
                    
                    // After the correlation id, so the send animation stays on the text.
                    if let supportContactMessage {
                        messages.append(overrideThreadId.flatMap { supportContactMessage.withUpdatedThreadId($0) } ?? supportContactMessage)
                    }
                    
                    self.setupSendActionOnViewUpdate({ [weak self] in
                        guard let self, let textInputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode else {
                            return
                        }
                        self.collapseInput()
                        
                        self.ignoreUpdateHeight = true
                        textInputPanelNode.text = ""
                        self.requestUpdateChatInterfaceState(.immediate, overrideThreadId == nil, { state in
                            var state = state
                            state = state.withUpdatedReplyMessageSubject(nil)
                            state = state.withUpdatedSendMessageEffect(nil)
                            
                            if state.postSuggestionState != nil {
                                state = state.withUpdatedPostSuggestionState(nil)
                                state = state.withUpdatedEditMessage(nil)
                            }
                            
                            state = state.withUpdatedForwardMessageIds(nil)
                            state = state.withUpdatedForwardOptionsState(nil)
                            state = state.withUpdatedComposeDisableUrlPreviews([])
                            return state
                        })
                        self.ignoreUpdateHeight = false
                        
                        // An agent answers at length: the keyboard (or the emoji and sticker panel) goes once the message
                        // is sent, so the answer has the screen.
                        if chatIsAgentChat(appConfiguration: self.context.currentAppConfiguration.with { $0 }, peerId: self.chatPresentationInterfaceState.renderedPeer?.peerId) {
                            self.dismissInput()
                        }
                    }, usedCorrelationId)
                    completion()

                    let textInputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode
                    let isAccepted = self.sendMessages(messages, silentPosting, scheduleTime, repeatPeriod, messages.count > 1, postpone, handleSupportSwitch)
                    // Dictation tells a send that went (the field empties on the history's next update) from one the chat
                    // refused (the text stays) by this.
                    if isAccepted {
                        textInputPanelNode?.textMessageEnqueued()
                    } else if textInputPanelNode?.textMessageRefused() == true {
                        // Dictation holds a voice behind this text: the field keeps it, with its reply and forward. The
                        // clear set up above would otherwise fire on the history's next update of any kind when the send
                        // has no correlation id (a forward last, Reduce Motion, scrolled up, commands shown).
                        self.historyNode.layoutActionOnViewTransition = nil
                        self.controller?.layoutActionOnViewTransitionAction = nil
                    }
                }
                
                var targetThreadId: Int64?
                var clearMainThreadForward = false
                if self.chatLocation.threadId == nil, let user = self.chatPresentationInterfaceState.renderedPeer?.peer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum), botInfo.flags.contains(.forumManagedByUser) {
                    if let message = messages.first {
                        switch message {
                        case let .message(_, _, _, _, _, replyToMessageId, _, _, _, _):
                            if let _ = replyToMessageId {
                                if let replyMessage = self.chatPresentationInterfaceState.replyMessage {
                                    targetThreadId = replyMessage.threadId
                                }
                            } else {
                                targetThreadId = EngineMessage.newTopicThreadId
                            }
                        case let .forward(_, threadId, _, _, _):
                            if let threadId {
                                targetThreadId = threadId
                            } else {
                                targetThreadId = EngineMessage.newTopicThreadId
                                clearMainThreadForward = true
                            }
                        }
                    }
                }
                
                if let targetThreadId {
                    self.historyNode.stopHistoryUpdates()
                    self.controller?.updateChatLocationThread(threadId: targetThreadId, animationDirection: .right, transferInputState: true, completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        doSend(targetThreadId)
                        if clearMainThreadForward, let peerId {
                            let _ = ChatInterfaceState.update(engine: self.context.engine, peerId: peerId, threadId: nil, { current in
                                return current.withUpdatedForwardMessageIds(nil)
                            }).startStandalone()
                        }
                    })
                } else {
                    doSend(nil)
                }
            }
        }
    }
    
    func animateIn(completion: (() -> Void)? = nil) {
        self.layer.animatePosition(from: CGPoint(x: self.layer.position.x, y: self.layer.position.y + self.layer.bounds.size.height), to: self.layer.position, duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring, completion: { _ in
            completion?()
        })
    }
    
    func animateOut(completion: (() -> Void)? = nil) {
        self.layer.animatePosition(from: self.layer.position, to: CGPoint(x: self.layer.position.x, y: self.layer.position.y + self.layer.bounds.size.height), duration: 0.2, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: false, completion: { _ in
            completion?()
        })
    }
    
    func setEnablePredictiveTextInput(_ value: Bool) {
        self.textInputPanelNode?.enablePredictiveInput = value
    }
    
    func updatePlainInputSeparatorAlpha(_ value: CGFloat, transition: ContainedViewLayoutTransition) {
        if self.plainInputSeparatorAlpha != value {
            let immediate = self.plainInputSeparatorAlpha == nil
            self.plainInputSeparatorAlpha = value
            self.updatePlainInputSeparator(transition: immediate ? .immediate : transition)
        }
    }
    
    func updatePlainInputSeparator(transition: ContainedViewLayoutTransition) {
        var resolvedValue: CGFloat
        if self.accessoryPanelNode != nil {
            resolvedValue = 1.0
        } else if self.usePlainInputSeparator {
            resolvedValue = self.plainInputSeparatorAlpha ?? 0.0
        } else {
            resolvedValue = 1.0
        }
        
        resolvedValue = resolvedValue * (1.0 - self.inputPanelContainerNode.expansionFraction)
    }
    
    private var previousConfettiAnimationTimestamp: Double?
    func playConfettiAnimation() {
        guard self.view.bounds.width > 0.0 else {
            return
        }
        let currentTime = CACurrentMediaTime()
        if let previousConfettiAnimationTimestamp = self.previousConfettiAnimationTimestamp, abs(currentTime - previousConfettiAnimationTimestamp) < 0.1 {
            return
        }
        self.previousConfettiAnimationTimestamp = currentTime
        
        self.view.insertSubview(ConfettiView(frame: self.view.bounds), aboveSubview: self.historyNode.view)
    }
    
    func willNavigateAway() {
    }
    
    func updateIsBlurred(_ isBlurred: Bool) {
        if isBlurred {
            if self.blurredHistoryNode == nil {
                let unscaledSize = self.historyNode.frame.size
                let image = generateImage(CGSize(width: floor(unscaledSize.width), height: floor(unscaledSize.height)), opaque: true, scale: 1.0, rotatedContext: { size, context in
                    context.clear(CGRect(origin: CGPoint(), size: size))
                    
                    UIGraphicsPushContext(context)
                    
                    let backgroundFrame = self.backgroundNode.view.convert(self.backgroundNode.bounds, to: self.historyNode.supernode?.view)
                    self.backgroundNode.view.drawHierarchy(in: backgroundFrame, afterScreenUpdates: false)
                    
                    context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
                    context.scaleBy(x: -1.0, y: -1.0)
                    context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
                    
                    self.historyNode.view.drawHierarchy(in: CGRect(origin: CGPoint(), size: unscaledSize), afterScreenUpdates: false)
                    
                    context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
                    context.scaleBy(x: -1.0, y: -1.0)
                    context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
                    
                    if let emptyNode = self.emptyNode {
                        emptyNode.view.drawHierarchy(in: CGRect(origin: CGPoint(), size: unscaledSize), afterScreenUpdates: false)
                    }
                    
                    UIGraphicsPopContext()
                }).flatMap(applyScreenshotEffectToImage)
                let blurredHistoryNode = ASImageNode()
                blurredHistoryNode.image = image
                blurredHistoryNode.frame = self.historyNode.frame
                self.blurredHistoryNode = blurredHistoryNode
                if let emptyNode = self.emptyNode {
                    emptyNode.supernode?.insertSubnode(blurredHistoryNode, aboveSubnode: emptyNode)
                } else {
                    self.historyNode.supernode?.insertSubnode(blurredHistoryNode, aboveSubnode: self.historyNode)
                }
            }
        } else {
            if let blurredHistoryNode = self.blurredHistoryNode {
                self.blurredHistoryNode = nil
                blurredHistoryNode.removeFromSupernode()
            }
        }
        self.historyNode.isHidden = isBlurred
    }

    var shouldAnimateMessageTransition: Bool {
        if (self.context.sharedContext.currentPresentationData.with({ $0 })).reduceMotion {
            return false
        }
        
        if self.chatPresentationInterfaceState.showCommands {
            return false
        }

        var hasAd = false
        self.historyNode.forEachVisibleItemNode { itemNode in
            if let itemNode = itemNode as? ChatMessageItemView {
                if let _ = itemNode.item?.message.adAttribute {
                    hasAd = true
                }
            }
        }

        if hasAd {
            return false
        }

        switch self.historyNode.visibleContentOffset() {
        case let .known(value) where value < 20.0:
            return true
        case .none:
            return true
        default:
            return false
        }
    }

    var shouldUseFastMessageSendAnimation: Bool {
        var hasAd = false
        self.historyNode.forEachVisibleItemNode { itemNode in
            if let itemNode = itemNode as? ChatMessageItemView {
                if let _ = itemNode.item?.message.adAttribute {
                    hasAd = true
                }
            }
        }

        if hasAd {
            return false
        }

        return true
    }

    var shouldAllowOverscrollActions: Bool {
        if let inputHeight = self.validLayout?.0.inputHeight, inputHeight > 0.0, self.context.supportContext == nil {
            return false
        }
        if self.chatPresentationInterfaceState.inputTextPanelState.mediaRecordingState != nil {
            return false
        }
        if self.chatPresentationInterfaceState.interfaceState.mediaDraftState != nil {
            return false
        }
        if let inputPanelNode = self.inputPanelNode as? ChatTextInputPanelNode {
            // Support chats keep the composer focused, so the swipe to the next chat stays available with it.
            if inputPanelNode.isFocused && self.context.supportContext == nil {
                return false
            }
            if !inputPanelNode.text.isEmpty {
                return false
            }
        }
        return true
    }

    final class SnapshotState {
        let backgroundNode: WallpaperBackgroundNode
        fileprivate let historySnapshotState: ChatHistoryListNodeImpl.SnapshotState
        let titleViewSnapshotState: ChatTitleView.SnapshotState?
        let avatarSnapshotState: ChatAvatarNavigationNode.SnapshotState?
        let navigationButtonsSnapshotState: ChatHistoryNavigationButtons.SnapshotState
        let titleAccessoryPanelSnapshot: UIView?
        let inputPanelNodeSnapshot: UIView?
        let inputPanelOverscrollIslandHandOver: ((UIView) -> Void)?

        fileprivate init(
            backgroundNode: WallpaperBackgroundNode,
            historySnapshotState: ChatHistoryListNodeImpl.SnapshotState,
            titleViewSnapshotState: ChatTitleView.SnapshotState?,
            avatarSnapshotState: ChatAvatarNavigationNode.SnapshotState?,
            navigationButtonsSnapshotState: ChatHistoryNavigationButtons.SnapshotState,
            titleAccessoryPanelSnapshot: UIView?,
            inputPanelNodeSnapshot: UIView?,
            inputPanelOverscrollIslandHandOver: ((UIView) -> Void)?
        ) {
            self.backgroundNode = backgroundNode
            self.historySnapshotState = historySnapshotState
            self.titleViewSnapshotState = titleViewSnapshotState
            self.avatarSnapshotState = avatarSnapshotState
            self.navigationButtonsSnapshotState = navigationButtonsSnapshotState
            self.titleAccessoryPanelSnapshot = titleAccessoryPanelSnapshot
            self.inputPanelNodeSnapshot = inputPanelNodeSnapshot
            self.inputPanelOverscrollIslandHandOver = inputPanelOverscrollIslandHandOver
        }
    }

    func prepareSnapshotState(
        titleViewSnapshotState: ChatTitleView.SnapshotState?,
        avatarSnapshotState: ChatAvatarNavigationNode.SnapshotState?
    ) -> SnapshotState {
        let titleAccessoryPanelSnapshot: UIView? = nil
        var inputPanelNodeSnapshot: UIView?
        var inputPanelOverscrollIslandHandOver: ((UIView) -> Void)?
        if let inputPanelNode = self.inputPanelNode, let snapshot = inputPanelNode.view.snapshotView(afterScreenUpdates: false) {
            snapshot.frame = inputPanelNode.frame
            inputPanelNodeSnapshot = snapshot
            // Bubble-free mode: a "next channel" island leaves with the panel's snapshot (nil without one).
            inputPanelOverscrollIslandHandOver = inputPanelNode.overscrollIslandHandOver()
        }
        return SnapshotState(
            backgroundNode: self.backgroundNode,
            historySnapshotState: self.historyNode.prepareSnapshotState(),
            titleViewSnapshotState: titleViewSnapshotState,
            avatarSnapshotState: avatarSnapshotState,
            navigationButtonsSnapshotState: self.navigateButtons.prepareSnapshotState(),
            titleAccessoryPanelSnapshot: titleAccessoryPanelSnapshot,
            inputPanelNodeSnapshot: inputPanelNodeSnapshot,
            inputPanelOverscrollIslandHandOver: inputPanelOverscrollIslandHandOver
        )
    }

    func animateFromSnapshot(_ snapshotState: SnapshotState, completion: @escaping () -> Void) {
        let previousBackgroundNode = snapshotState.backgroundNode
        self.backgroundNode.supernode?.insertSubnode(previousBackgroundNode, belowSubnode: self.backgroundNode)
        
        self.historyNode.animateFromSnapshot(snapshotState.historySnapshotState, completion: { [weak previousBackgroundNode] in
            previousBackgroundNode?.removeFromSupernode()
            
            completion()
        })
        self.navigateButtons.animateFromSnapshot(snapshotState.navigationButtonsSnapshotState)

        if let titleAccessoryPanelSnapshot = snapshotState.titleAccessoryPanelSnapshot {
            self.titleAccessoryPanelContainer.view.addSubview(titleAccessoryPanelSnapshot)
            titleAccessoryPanelSnapshot.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: -titleAccessoryPanelSnapshot.bounds.height), duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, additive: true, completion: { [weak titleAccessoryPanelSnapshot] _ in
                titleAccessoryPanelSnapshot?.removeFromSuperview()
            })
        }

        if let inputPanelNode = self.inputPanelNode, let inputPanelNodeSnapshot = snapshotState.inputPanelNodeSnapshot {
            inputPanelNode.view.superview?.insertSubview(inputPanelNodeSnapshot, belowSubview: inputPanelNode.view)
            snapshotState.inputPanelOverscrollIslandHandOver?(inputPanelNodeSnapshot)

            inputPanelNodeSnapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { [weak inputPanelNodeSnapshot] _ in
                inputPanelNodeSnapshot?.removeFromSuperview()
            })
            inputPanelNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
        }
    }
    
    private func setupHistoryNode() {
        var backgroundColors: [UInt32] = []
        switch self.chatPresentationInterfaceState.chatWallpaper {
        case let .file(file):
            if file.isPattern {
                backgroundColors = file.settings.colors
            }
        case let .gradient(gradient):
            backgroundColors = gradient.colors
        case let .color(color):
            backgroundColors = [color]
        default:
            break
        }
        if !backgroundColors.isEmpty {
            let averageColor = UIColor.average(of: backgroundColors.map(UIColor.init(rgb:)))
            if averageColor.hsb.b >= 0.3 {
                self.historyNode.verticalScrollIndicatorColor = UIColor(white: 0.0, alpha: 0.3)
            } else {
                self.historyNode.verticalScrollIndicatorColor = UIColor(white: 1.0, alpha: 0.3)
            }
        } else {
            self.historyNode.verticalScrollIndicatorColor = UIColor(white: 0.5, alpha: 0.8)
        }
        self.historyNode.enableExtractedBackgrounds = true
        
        let chatLocation = self.chatLocation
        self.historyNode.setLoadStateUpdated { [weak self] loadState, animated in
            guard let strongSelf = self else {
                return
            }
            let wasLoading = strongSelf.isLoadingValue
            if case let .loading(earlier) = loadState {
                strongSelf.updateIsLoading(isLoading: true, earlier: earlier, animated: animated)
            } else if case .messages = loadState {
                strongSelf.updateIsLoading(isLoading: false, earlier: false, animated: animated, awaitsRows: true)
            } else {
                strongSelf.updateIsLoading(isLoading: false, earlier: false, animated: animated)
            }
            
            var emptyType: ChatHistoryNodeLoadState.EmptyType?
            if case let .empty(type) = loadState {
                if case .botInfo = type {
                } else {
                    emptyType = type
                    if case .joined = type {
                        if strongSelf.didDisplayEmptyGreeting {
                            emptyType = .generic
                        } else {
                            strongSelf.didDisplayEmptyGreeting = true
                        }
                    }
                }
            } else if case .messages = loadState {
                strongSelf.didDisplayEmptyGreeting = true
            }
            if chatLocation.threadId == EngineMessage.newTopicThreadId {
                emptyType = nil
            }
            strongSelf.updateIsEmpty(emptyType, wasLoading: wasLoading, animated: animated)
        }
        
        self.historyNode.addContentGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
        
        self.displayVideoUnmuteTipDisposable?.dispose()
        self.displayVideoUnmuteTipDisposable = (combineLatest(queue: Queue.mainQueue(), ApplicationSpecificNotice.getVolumeButtonToUnmute(accountManager: self.context.sharedContext.accountManager), self.historyNode.hasVisiblePlayableItemNodes, self.historyNode.isInteractivelyScrolling)
        |> mapToSignal { notice, hasVisiblePlayableItemNodes, isInteractivelyScrolling -> Signal<Bool, NoError> in
            let display = !notice && hasVisiblePlayableItemNodes && !isInteractivelyScrolling
            if display {
                return .complete()
                |> delay(2.5, queue: Queue.mainQueue())
                |> then(
                    .single(display)
                )
            } else {
                return .single(display)
            }
        }).startStrict(next: { [weak self] display in
            if let strongSelf = self, let interfaceInteraction = strongSelf.interfaceInteraction {
                if display {
                    var nodes: [(CGFloat, ChatMessageItemView, ASDisplayNode)] = []
                    var skip = false
                    strongSelf.historyNode.forEachVisibleItemNode { itemNode in
                        if let itemNode = itemNode as? ChatMessageItemView, let (_, soundEnabled, isVideoMessage, _, badgeNode) = itemNode.playMediaWithSound(), let node = badgeNode {
                            if soundEnabled {
                                skip = true
                            } else if !skip && !isVideoMessage, case let .visible(fraction, _) = itemNode.visibility {
                                nodes.insert((fraction, itemNode, node), at: 0)
                            }
                        }
                    }
                    for (fraction, _, badgeNode) in nodes {
                        if fraction > 0.7 {
                            interfaceInteraction.displayVideoUnmuteTip(badgeNode.view.convert(badgeNode.view.bounds, to: strongSelf.view).origin.offsetBy(dx: 42.0, dy: -1.0))
                            break
                        }
                    }
                } else {
                    interfaceInteraction.displayVideoUnmuteTip(nil)
                }
            }
        })
    }
    
    func chatLocationTabSwitchDirection(from fromLocation: Int64?, to toLocation: Int64?) -> Bool? {
        var leftIndex: Int?
        var rightIndex: Int?
        if let floatingTopicsPanelView = self.floatingTopicsPanel?.view.view as? ChatFloatingTopicsPanel.View {
            leftIndex = floatingTopicsPanelView.topicIndex(threadId: fromLocation)
            rightIndex = floatingTopicsPanelView.topicIndex(threadId: toLocation)
        }
        if leftIndex == nil || rightIndex == nil {
            if let headerPanelsComponentView = self.headerPanelsView?.view as? HeaderPanelContainerComponent.View, let topicsPanelView = headerPanelsComponentView.panel(forKey: AnyHashable("topics")) as? ChatTopicsHeaderPanelComponent.View {
                leftIndex = topicsPanelView.topicIndex(threadId: fromLocation)
                rightIndex = topicsPanelView.topicIndex(threadId: toLocation)
            } else if let footerPanelsComponentView = self.footerPanelsView?.view as? HeaderPanelContainerComponent.View, let topicsPanelView = footerPanelsComponentView.panel(forKey: AnyHashable("topics")) as? ChatTopicsHeaderPanelComponent.View {
                leftIndex = topicsPanelView.topicIndex(threadId: fromLocation)
                rightIndex = topicsPanelView.topicIndex(threadId: toLocation)
            }
        }
        guard let leftIndex, let rightIndex else {
            return nil
        }
        return leftIndex < rightIndex
    }
    
    /// The host's lock (a profile tab with the page below the pin) by the scroll chain's rule (`ScrollChainLockState`):
    /// unchained, the history goes back to its top and its scrolling is off; on the page's chain the chain keeps it at
    /// its top below the pin, and the lock only returns a history left scrolled at rest as the lock begins or as the
    /// history rejoins the chain, never blocking it (a blocked trailer would stall the page's drag). A focused add-option
    /// field holds it: off, and never moved by the lock (the jump to the poll stays while the page pins).
    private func updateHistoryScrollLock() {
        let isLocked = self.isScrollingLockedAtTop
        let engine = self.historyNode.scrollEngine
        if let engine {
            // Joining or leaving the page's chain re-applies the lock (set before the page linked the history).
            engine.onChainMembershipChanged = { [weak self] in
                self?.updateHistoryScrollLock()
            }
        }
        let isAtTop: Bool
        switch self.historyNode.visibleContentOffset() {
        case let .known(value) where value <= CGFloat.ulpOfOne:
            isAtTop = true
        case .none:
            isAtTop = true
        default:
            isAtTop = false
        }
        let decision = self.historyLockState.decide(isLocked: isLocked, isChained: engine?.isChainedTrailer ?? false, isHeld: self.historyScrollIsHeld, isMoving: engine?.isMoving ?? false, isAtTop: isAtTop)
        if decision.returnsToTop {
            self.historyNode.scrollToEndOfHistory()
        }
        self.historyNode.scrollEnabled = !decision.blocksScroll
    }

    /// A profile tab's embedded chat (`.embedded(true)`: the Saved and Polls tabs) is a top-down history on CoreList's
    /// backend, so its engine can join the page's scroll chain; every other non-rotated history keeps `ListViewImpl`.
    static func historyForcesCoreListBackend(_ mode: ChatControllerPresentationMode) -> Bool {
        if case .standard(.embedded(true)) = mode {
            return true
        }
        return false
    }

    // `subject` is the history node's own initial subject (e.g. `.message` opens the history at that message
    // with the highlight, exactly as a freshly pushed `ChatControllerImpl` with that subject would). It is NOT
    // the controller's `subject`, which stays as it was so that a later in-place thread switch still matches.
    func createHistoryNodeForChatLocation(chatLocation: ChatLocation, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>, subject: ChatControllerSubject? = nil) -> ChatHistoryListNodeImpl {
        let historyNode = ChatHistoryListNodeImpl(
            context: self.context,
            updatedPresentationData: self.controller?.updatedPresentationData ?? (self.context.sharedContext.currentPresentationData.with({ $0 }), self.context.sharedContext.presentationData),
            chatLocation: chatLocation,
            chatLocationContextHolder: chatLocationContextHolder,
            adMessagesContext: self.adMessagesContext,
            tag: nil,
            source: .default,
            subject: subject,
            controllerInteraction: self.controllerInteraction,
            selectedMessages: self.selectedMessagesPromise.get(),
            rotated: self.controllerInteraction.chatIsRotated,
            forcesCoreListBackend: ChatControllerNode.historyForcesCoreListBackend(self.chatPresentationInterfaceState.mode),
            isChatPreview: false,
            messageTransitionNode: {
                return nil
            }
        )
        
        historyNode.position = self.historyNode.position
        historyNode.bounds = self.historyNode.bounds
        historyNode.transform = self.historyNode.transform
        
        if let currentListViewLayout = self.currentListViewLayout {
            let updateSizeAndInsets = ListViewUpdateSizeAndInsets(size: currentListViewLayout.size, insets: currentListViewLayout.insets, scrollIndicatorInsets: currentListViewLayout.scrollIndicatorInsets, duration: 0.0, curve: .Default(duration: nil), ensureTopInsetForOverlayHighlightedItems: nil, customAnimationTransition: nil)
            historyNode.updateLayout(transition: .immediate, updateSizeAndInsets: updateSizeAndInsets, additionalScrollDistance: 0.0, scrollToTop: false, completion: {})
        }
        
        return historyNode
    }
    
    func prepareSwitchToChatLocation(chatLocation: ChatLocation, historyNode: ChatHistoryListNodeImpl, animationDirection: ChatControllerAnimateInnerChatSwitchDirection?) {
        self.chatLocation = chatLocation
        if historyNode === self.historyNode {
            historyNode.updateChatLocation(chatLocation: chatLocation)
        } else {
            self.pendingSwitchToChatLocation = PendingSwitchToChatLocation(
                historyNode: historyNode,
                animationDirection: animationDirection
            )
        }
    }
    
    func setVideoRecorder(backgroundView: UIView?) {
        if let backgroundView {
            self.wrappingNode.contentNode.view.insertSubview(backgroundView, belowSubview: self.inputPanelContainerNode.view)
        }
    }
}
