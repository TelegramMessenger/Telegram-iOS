import Foundation
import UniformTypeIdentifiers
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramUIPreferences
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TextFormat
import AccountContext
import AgentConnectScreen
import TouchDownGesture
import ImageTransparency
import ActivityIndicator
import AnimationUI
import Speak
import ObjCRuntimeUtils
import AvatarNode
import ContextUI
import InvisibleInkDustNode
import TextInputMenu
import Pasteboard
import ChatPresentationInterfaceState
import ChatInterfaceState
import ManagedAnimationNode
import EditableChatTextNode
import EmojiTextAttachmentView
import LottieAnimationComponent
import ComponentFlow
import EmojiSuggestionsComponent
import AudioToolbox
import ChatControllerInteraction
import UndoUI
import PremiumUI
import StickerPeekUI
import LottieComponent
import SolidRoundedButtonNode
import TooltipUI
import ChatTextInputMediaRecordingButton
import ChatContextQuery
import ChatInputTextNode
import ChatInputDictation
import ChatInputPanelNode
import ChatRichTextEditorComposer
import TelegramNotices
import AnimatedCountLabelNode
import TelegramStringFormatting
import TextNodeWithEntities
import DeviceModel
import PhotoResources
import GlassBackgroundComponent
import ChatOverscrollIsland
import ComponentDisplayAdapters
import ChatInputAccessoryPanel
import ChatInputAutocompletePanel
import ChatTextInputSlowmodePlaceholderNode
import ChatTextInputActionButtonsNode
import ChatTextInputAudioRecordingTimeNode
import ChatTextInputAudioRecordingCancelIndicator
import ChatRecordingViewOnceButtonNode
import ChatRecordingPreviewInputPanelNode
import ChatInputContextPanelNode
import RasterizedCompositionComponent
import RichTextEditorUIKit
import RichTextEditorCore

/// The chat composer's inline custom-emoji view already exposes `dynamicColor` (forwarding to its backing
/// `InlineStickerItemLayer`), so it satisfies the editor's emoji-view contract as-is. Declared here (the one
/// module importing both) to keep `EmojiTextAttachmentView` free of a rich-text-editor dependency.
extension EmojiTextAttachmentView: @retroactive RichTextEmojiView {}

private let counterFont = Font.with(size: 14.0, design: .regular, traits: [.monospacedNumbers])

public let chatTextInputMinFontSize: CGFloat = 5.0

private let minInputFontSize = chatTextInputMinFontSize

/// Whether the panel's own recognizer takes a tap on the input field: before the input node loads (the tap loads and
/// focuses it), and while sending text is restricted, when the input node is disabled and the tap answers with the
/// boost-to-unrestrict sheet or the restriction tooltip. An enabled input node takes its own taps, and the touch-down
/// recognizer must then stay off: it conflicts with the Apple Intelligence gestures.
func textInputTapRecognizerIsEnabled(isInputNodeLoaded: Bool, sendingTextDisabled: Bool) -> Bool {
    return !isInputNodeLoaded || sendingTextDisabled
}

private func calclulateTextFieldMinHeight(_ presentationInterfaceState: ChatPresentationInterfaceState, metrics: LayoutMetrics) -> CGFloat {
    return chatTextInputFieldMinHeight(for: presentationInterfaceState.fontSize)
}

private func calculateTextFieldRealInsets(presentationInterfaceState: ChatPresentationInterfaceState, accessoryButtonsWidth: CGFloat, actionControlsWidth: CGFloat) -> UIEdgeInsets {
    var insets = chatTextInputFieldVerticalInsets(for: presentationInterfaceState.fontSize)
    insets.right += max(0.0, accessoryButtonsWidth - 14.0)
    if actionControlsWidth != 0.0 {
        insets.right += actionControlsWidth - 10.0
    }
    return insets
}

public enum ChatTextInputPanelPasteData {
    case images([UIImage])
    case video(Data)
    case gif(Data)
    case sticker(UIImage, Bool)
    case animatedSticker(Data)
}

final class ChatTextViewForOverlayContent: UIView, ChatInputPanelViewForOverlayContent {
    let ignoreHit: (UIView, CGPoint) -> Bool
    let dismissSuggestions: () -> Void
    
    init(ignoreHit: @escaping (UIView, CGPoint) -> Bool, dismissSuggestions: @escaping () -> Void) {
        self.ignoreHit = ignoreHit
        self.dismissSuggestions = dismissSuggestions
        
        super.init(frame: CGRect())
    }
    
    required init(coder: NSCoder) {
        preconditionFailure()
    }
    
    func maybeDismissContent(point: CGPoint) {
        for subview in self.subviews.reversed() {
            if let _ = subview.hitTest(self.convert(point, to: subview), with: nil) {
                return
            }
        }
        
        self.dismissSuggestions()
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        for subview in self.subviews.reversed() {
            if let result = subview.hitTest(self.convert(point, to: subview), with: event) {
                return result
            }
        }
        
        if event == nil || self.ignoreHit(self, point) {
            return nil
        }
        
        self.dismissSuggestions()
        return nil
    }
}

private func makeTextInputTheme(context: AccountContext, interfaceState: ChatPresentationInterfaceState) -> ChatInputTextView.Theme {
    let lineStyle: ChatInputTextView.Theme.Quote.LineStyle
    let authorNameColor: UIColor
    
    if let peer = interfaceState.renderedPeer?.peer as? TelegramChannel, case .broadcast = peer.info, let nameColor = peer.nameColor {
        let colors = context.peerNameColors.get(nameColor)
        authorNameColor = colors.main
        
        if let secondary = colors.secondary, let tertiary = colors.tertiary {
            lineStyle = .tripleDashed(mainColor: colors.main, secondaryColor: secondary, tertiaryColor: tertiary)
        } else if let secondary = colors.secondary {
            lineStyle = .doubleDashed(mainColor: colors.main, secondaryColor: secondary)
        } else {
            lineStyle = .solid(color: colors.main)
        }
    } else if let accountPeerColor = interfaceState.accountPeerColor {
        authorNameColor = interfaceState.theme.list.itemAccentColor
        
        switch accountPeerColor.style {
        case .solid:
            lineStyle = .solid(color: authorNameColor)
        case .doubleDashed:
            lineStyle = .doubleDashed(mainColor: authorNameColor, secondaryColor: .clear)
        case .tripleDashed:
            lineStyle = .tripleDashed(mainColor: authorNameColor, secondaryColor: .clear, tertiaryColor: .clear)
        }
    } else {
        lineStyle = .solid(color: interfaceState.theme.list.itemAccentColor)
        authorNameColor = interfaceState.theme.list.itemAccentColor
    }
    
    let codeBackgroundColor: UIColor
    if interfaceState.theme.overallDarkAppearance {
        codeBackgroundColor = UIColor(white: 1.0, alpha: 0.05)
    } else {
        codeBackgroundColor = UIColor(white: 0.0, alpha: 0.05)
    }
    
    return ChatInputTextView.Theme(
        quote: ChatInputTextView.Theme.Quote(
            background: authorNameColor.withMultipliedAlpha(interfaceState.theme.overallDarkAppearance ? 0.2 : 0.1),
            foreground: authorNameColor,
            lineStyle: lineStyle,
            codeBackground: codeBackgroundColor,
            codeForeground: authorNameColor
        )
    )
}

public class ChatTextInputPanelNode: ChatInputPanelNode, ASEditableTextNodeDelegate, ChatInputTextNodeDelegate {
    private enum AudioRecordingRemoveAnimationState {
        case recordingToAttachButton
        case previewToAttachButton
    }
    
    public let textPlaceholderNode: ImmediateTextNodeWithEntities
    
    let glassBackgroundContainer: GlassBackgroundContainerView
    
    public var textLockIconNode: ASImageNode?
    public var contextPlaceholderNode: TextNode?
    public var slowmodePlaceholderNode: ChatTextInputSlowmodePlaceholderNode?
    let textInputContainerBackgroundView: GlassBackgroundView
    // Bubble-free mode only: the "next channel" island growing out of the text field, while a topic is pulled up.
    private var overscrollIsland: ChatOverscrollIslandHost?
    private let accessoryPanelContainer: UIView
    public let textInputNodeClippingContainer: UIView
    public let textInputSeparator: GlassBackgroundView.ContentColorView
    public private(set) var richTextInputNode: ChatRichTextInputNode?
    private var textInputNodeLayout: (frame: CGRect, insets: UIEdgeInsets)?
    
    public let textInputBackgroundNode: ASImageNode
    public var textInputBackgroundTapRecognizer: TouchDownGestureRecognizer?
    public let mediaActionButtons: ChatTextInputActionButtonsNode
    public let sendActionButtons: ChatTextInputActionButtonsNode
    private let slowModeButton: BoostSlowModeButton
    public var mediaRecordingAccessibilityArea: AccessibilityAreaNode?
    private let counterTextNode: ImmediateTextNode
    
    // The AI (compose) button now lives inside the attachment button's glass background (top slot of the
    // capsule), not in the text field. See the 3-line capsule geometry in updateLayout.
    private var attachmentAIButton: (button: HighlightTrackingButton, icon: UIImageView)?
    private struct ThreeLineHeightCacheEntry { let width: CGFloat; let baseFontSize: CGFloat; let value: CGFloat }
    private var threeLineHeightCache: ThreeLineHeightCacheEntry?

    private var expandButton: (button: HighlightTrackingButton, icon: UIImageView)?
    private var heightDependentExpandButtonAlpha: CGFloat = 0.0
    private var isExpandButtonHiddenForDictation = false

    public let menuButton: HighlightTrackingButtonNode
    private let menuButtonBackgroundView: GlassBackgroundView
    private let menuButtonClippingNode: ASDisplayNode
    private let menuButtonIconNode: MenuIconNode
    private let menuButtonTextNode: ImmediateTextNode
    
    private let startButton: SolidRoundedButtonNode
    
    public let sendAsAvatarButtonNode: HighlightableButtonNode
    public let sendAsAvatarReferenceNode: ContextReferenceContentNode
    public let sendAsAvatarContainerNode: ContextControllerSourceNode
    private let sendAsAvatarNode: AvatarNode
    private let sendAsCloseIconView: UIImageView
    
    public let attachmentButton: HighlightTrackingButton
    public let attachmentButtonBackground: GlassBackgroundView
    let attachmentButtonIcon: UIImageView
    private var commentsButtonIcon: RasterizedCompositionMonochromeLayer?
    private var commentsButtonCenterIcon: UIImageView?
    private var commentsButtonContentsLayer: RasterizedCompositionImageLayer?
    private var commentsButtonDotLayer: RasterizedCompositionImageLayer?
    private var attachmentButtonUnseenIcon: UIImageView?
    public let attachmentButtonDisabledNode: HighlightableButtonNode
    
    public var attachmentImageNode: TransformImageNode?
    
    public let searchLayoutClearButton: HighlightTrackingButton
    private let searchLayoutClearButtonIcon: GlassBackgroundView.ContentImageView
    private var searchActivityIndicator: ActivityIndicator?
    public var audioRecordingInfoContainerNode: ASDisplayNode?
    public var audioRecordingDotView: UIImageView?
    private var audioRecordingRemoveAnimationState: AudioRecordingRemoveAnimationState?
    /// A long press on the greyed mic in a chat that doesn't accept voice messages asked for a recording: it is pinned
    /// as soon as its recorder is up, also when the finger has already lifted (the user, 2026-11-26).
    private var locksRecordingOnStart = false
    public var audioRecordingTimeNode: ChatTextInputAudioRecordingTimeNode?
    public var audioRecordingCancelIndicator: ChatTextInputAudioRecordingCancelIndicator?
    
    public var viewOnce = false
    public let viewOnceButton: ChatRecordingViewOnceButtonNode
    public let recordMoreButton: ChatRecordingViewOnceButtonNode
    
    private var accessoryPanel: (component: AnyComponentWithIdentity<ChatInputAccessoryPanelEnvironment>, view: ComponentView<ChatInputAccessoryPanelEnvironment>)?
    private var accessoryPanelStack = ChatTextInputAccessoryPanelStack()
    public var accessoryPanelView: ChatInputAccessoryPanelView? {
        return self.accessoryPanel?.view.view as? ChatInputAccessoryPanelView
    }
    private var contextPanel: (container: UIView, mask: UIImageView, panel: ChatInputContextPanelNode)?
    private var mediaPreviewPanelNode: ChatRecordingPreviewInputPanelNodeImpl?
    
    private var accessoryItemButtons: [(ChatTextInputAccessoryItem, AccessoryItemIconButton)] = []
    
    private var isUpdating: Bool = false
    private var validLayout: (CGFloat, CGFloat, CGFloat, CGFloat, UIEdgeInsets, CGFloat, CGFloat, LayoutMetrics, Bool, Bool, DeviceMetrics)?
    private var leftMenuInset: CGFloat = 0.0
    private var rightSlowModeInset: CGFloat = 0.0
    private var currentTextInputBackgroundWidthOffset: CGFloat = 0.0
    /// How much wider the field's text is over a voice draft (its send button in the field, the bin in the attachment
    /// button's place) than it is now: a locked recording's text is laid out that wide from the start, so that it keeps
    /// its lines when the recording stops. 0 when the field is laid out as over a voice draft already.
    var voiceDraftTextWidthDelta: CGFloat = 0.0

    private var enableBounceAnimations: Bool = false
    // Rich-input configuration from the server flag `ios_rich_input_mode` (Double): 0 / absent (default) is the
    // dual-field switch — the composer defaults to the legacy field and latches to native only when content
    // becomes legacy-non-representable; 1 is always-native; 2 is legacy-only. The `useInputDecEngine` experimental
    // flag (Debug Settings ▸ "Input V3") forces always-native regardless of `ios_rich_input_mode`.
    // `enableRichTextInput` = native is permitted at all (false only in legacy-only mode);
    // `alwaysUseNativeInput` = native from the start (mode 1 or `useInputDecEngine`). See `desiredUseNative(for:)`.
    private var enableRichTextInput: Bool = false
    private var alwaysUseNativeInput: Bool = false
    // Which input backend a NATIVE composer is built for — orthogonal to the two flags above, which
    // decide WHETHER the native composer is used at all. Production stays `.legacy`; Debug Settings ▸
    // "Text Field v2: InputDec backend" (`inputDecTextBackend`) selects `.inputDecIfSupported`, which
    // itself falls back to legacy on a runtime the InputDec backend cannot drive.
    private var richTextInputBackendPreference: RichTextEditorInputBackendPreference = .legacy
    /// Debug Settings ▸ "Input V3". Selects the engine-backed editor
    /// rather than a backend of the legacy one — a different type, read once at panel setup.
    private var useInputDecEngineEditor: Bool = false
    
    public var displayAttachmentMenu: () -> Void = { }
    public var sendMessage: () -> Void = { }
    public var paste: (ChatTextInputPanelPasteData) -> Void = { _ in }
    public var updateHeight: (Bool) -> Void = { _ in }
    public var toggleExpandMediaInput: (() -> Void)?
    public var switchToTextInputIfNeeded: (() -> Void)?
    /// A tap on the panel's empty area, on none of its controls, dismisses input as a tap on the chat history does.
    public var dismissInput: (() -> Void)?
    private var emptyAreaTapRecognizer: UITapGestureRecognizer?
    /// Parses pasted plain text as markdown into a `ChatInputContent`, or nil when the text should paste
    /// as-is. Injected by the panel's owner (only the monolith can reach the BrowserUI-backed parser).
    /// Takes the context explicitly so the panel does not have to capture it.
    public var pastedMarkdownParser: ((AccountContext, String) -> ChatInputContent?)?
    public var textInputAccessoryPanel: ((_ context: AccountContext, _ chatPresentationInterfaceState: ChatPresentationInterfaceState, _ chatControllerInteraction: ChatControllerInteraction?, _ interfaceInteraction: ChatPanelInterfaceInteraction?) -> [ChatTextInputAccessoryPanelCandidate]?)?
    public var textInputContextPanel: ((_ context: AccountContext, _ chatPresentationInterfaceState: ChatPresentationInterfaceState, _ chatControllerInteraction: ChatControllerInteraction?, _ interfaceInteraction: ChatPanelInterfaceInteraction?, _ current: ChatInputContextPanelNode?) -> ChatInputContextPanelNode?)?
    
    public var updateActivity: () -> Void = { }
    
    private var updatingInputState = false
    
    private var currentPlaceholder: String?
    private var sendingTextDisabled: Bool = false
    
    // The agent composer (a chat with a bot from `agent_bot_ids`): one container holding the text and, below it, a
    // row with the attachment button, the model and speed chips, the emoji button and the mic/send button.
    private var isAgentLayout = false
    /// The agent composer without text and without focus is one row: the attachment button, the placeholder, the emoji
    /// button and the mic. The model and effort row comes with focus or text.
    private var isAgentCollapsed = false
    // Collapsed, the text starts after the attachment button (40pt, 5pt from the container's edge).
    private let agentCollapsedTextLeftOffset: CGFloat = 38.0
    // Measured from the design: the row is 47pt and its items sit on its centre line; the text row is 1.5pt shorter
    // than the regular field (the row overlaps its bottom padding) and its text starts 2pt lower and 4pt further in.
    private let agentToolbarHeight: CGFloat = 47.0
    private let agentToolbarOverlap: CGFloat = 1.5
    private let agentTextTopOffset: CGFloat = 2.0
    private let agentTextLeftOffset: CGFloat = 4.0
    // The container keeps a 34pt margin to the screen's sides and bottom, wider than the regular composer's.
    private let agentContainerExtraSideInset: CGFloat = 8.0
    private let agentContainerExtraBottomInset: CGFloat = 5.0
    private var agentToolbarView: AgentComposerToolbarView?
    /// The agent's settings (account-wide): its model and effort, which the chip shows and its menu changes. Kept fresh
    /// by the context while an agent chat is open.
    private var agentSettingsContext: AgentSettingsContext?
    private var agentSettings: EngineAgentSettings?
    /// The provider catalog: whether a provider's models are searched (a whole catalog, as OpenRouter's) or a short list.
    private var agentProviders: [EngineAgentProvider]?
    private let agentSettingsDisposable = MetaDisposable()
    /// The first page of the active provider's models, for the chip's menu.
    private var agentModels: (provider: String, page: EngineAgentModelsPage?)?
    private let agentModelsDisposable = MetaDisposable()
    private let agentSetModelDisposable = MetaDisposable()
    private let agentSetEffortDisposable = MetaDisposable()
    /// A pick shown before the server confirms it, so the chip has its new width as the menu folds back into it.
    private var agentPendingModel: EngineAgentModel?
    private var agentPendingEffort: EngineAgentEffort?
    // A chip's menu morphs out of it and back; closed too soon after opening, the morph glitches.
    private let agentMenuCooldown = ContextMenuCooldown()
    /// A chip's menu is up, or UIKit's morph still holds the chip it folded into: the composer's glass does not stretch
    /// meanwhile (see `openAgentMenu`).
    private var isAgentMenuActive = false
    private var agentMenuId = 0
    /// Whether the composer's glass was last laid out stretching under a finger.
    private var isTextInputGlassInteractive = true
    /// The last chip menu, which stays in the window until its close morph has let go of the chip.
    private weak var agentMenuController: ViewController?
    private var isAgentMenuOpenWaiting = false
    /// At Max, the glint the menu's landing sends around the field.
    private var agentFieldGlowView: AgentComposerContourGlowView?
    
    var presentationInterfaceState: ChatPresentationInterfaceState?
    private var initializedPlaceholder = false
    
    private var keepSendButtonEnabled = false
    private var extendedSearchLayout = false
    
    public var supportTemplatesAction: (() -> Void)?
    public var supportReturnAction: (() -> Bool)?
    public var supportHardwareTabAction: (() -> Void)?
    private var supportTemplatesButtonIsStacked = false
    public var supportTemplatesPanelIsOpen: Bool = false {
        didSet {
            for (_, button) in self.accessoryItemButtons {
                button.setSupportTemplatesIsOpen(self.supportTemplatesPanelIsOpen, animated: true)
            }
        }
    }
    public var supportDoneAction: (() -> Void)?
    public var supportDoneIsAvailable: () -> Bool = { false }
    public var supportHardwareReturnIsNewPress: (() -> Bool)?
    public var supportDoneChatIsUnread: Bool = false {
        didSet {
            if self.supportDoneChatIsUnread != oldValue {
                self.requestLayout()
            }
        }
    }
    
    public var isMediaDeleted: Bool = false
    private var recordingPaused = false
    
    private let inputMenu: TextInputMenu
    
    private var theme: PresentationTheme?
    private var strings: PresentationStrings?
    
    private let hapticFeedback = HapticFeedback()
    
    public var isAIEnabled: Bool = false

    /// A control floating over the panel (the dictation's Enhance control), in the panel: the chat lines its own
    /// floating buttons up with it.
    public var floatingControlFrame: CGRect? {
        return self.dictationStorage?.floatingControlFrame
    }

    /// While a locked recording is written out over the field: how high (in the panel) the chat's bottom fade should
    /// reach, so the messages give way under the text.
    public var raisedEdgeEffectTop: CGFloat? {
        return self.dictationStorage?.raisedEdgeEffectTop
    }

    /// How the chat's bottom fade moves with what is written out over the field as that grows and shrinks: on the very
    /// curve the second field moves on, so that the fade's edge keeps its distance from it.
    public static var raisedEdgeEffectTransition: ContainedViewLayoutTransition {
        return chatInputDictationLayoutTransition
    }

    private var dictationStorage: ChatTextInputPanelDictation?
    /// The chat whose "Always use in this chat" AI parameters are followed.
    private var alwaysAIPeerId: EnginePeer.Id?
    private let alwaysAIDisposable = MetaDisposable()
    var dictation: ChatTextInputPanelDictation {
        if let current = self.dictationStorage {
            return current
        }
        let dictation = ChatTextInputPanelDictation(panel: self)
        self.dictationStorage = dictation
        return dictation
    }
    // The placeholder the chat asks for, kept while dictation shows its own.
    private var basePlaceholder: (text: String, hasStar: Bool)?
    
    public var inputTextState: ChatTextInputState {
        if let richTextInputNode = self.richTextInputNode {
            let selectionRange: Range<Int> = richTextInputNode.selectedRange.location ..< (richTextInputNode.selectedRange.location + richTextInputNode.selectedRange.length)
            // The GET read-back passes the node's `ChatInputContent` DIRECTLY into the state (no `NSAttributedString`
            // round-trip): structural blocks (`.media`/`.table`/heading/list) only the native engine produces would
            // otherwise be flattened away by `attributedString(from:)`. For the legacy node the content is always flat,
            // so this is identical to the former `attributedString(from:)` round-trip (the conversion is round-trip
            // identity for flat content); `ChatTextInputState.==` is value-based so the freshly-built content doesn't
            // churn change-detection. This is the "no NSAttributedString storage in the pipeline" boundary.
            return ChatTextInputState(content: richTextInputNode.currentInputContent().content, selectionRange: selectionRange)
        } else {
            return ChatTextInputState()
        }
    }
    
    public var storedInputLanguage: String?
    public var effectiveInputLanguage: String? {
        if let richTextInputNode = self.richTextInputNode, richTextInputNode.isInputFirstResponder {
            return richTextInputNode.primaryLanguage
        } else {
            return self.storedInputLanguage
        }
    }
    
    public var enablePredictiveInput: Bool = true {
        didSet {
            if let richTextInputNode = self.richTextInputNode {
                richTextInputNode.autocorrectionType = self.enablePredictiveInput ? .default : .no
            }
        }
    }
    
    public var ignoreInputStateUpdates: Bool = false
    private var ignoreChatInputTextNodeDidUpdateText: Bool = false
    
    override public var context: AccountContext? {
        didSet {
            self.sendActionButtons.micButton.statusBarHost = self.context?.sharedContext.mainWindow?.statusBarHost
            self.mediaActionButtons.micButton.statusBarHost = self.context?.sharedContext.mainWindow?.statusBarHost
            if self.context !== oldValue {
                self.dictationLanguageUsage = nil
                if let context = self.context {
                    self.dictationLanguageUsageDisposable.set((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.dictationLanguageUsage))
                    |> deliverOnMainQueue).startStrict(next: { [weak self] entry in
                        self?.dictationLanguageUsage = entry?.get(DictationLanguageUsage.self) ?? .default
                    }))
                } else {
                    self.dictationLanguageUsageDisposable.set(nil)
                }
            }
        }
    }
    /// The languages messages were sent in from this account, read ahead so that dictation can start at once.
    private(set) var dictationLanguageUsage: DictationLanguageUsage?
    private let dictationLanguageUsageDisposable = MetaDisposable()

    public var micButton: ChatTextInputMediaRecordingButton? {
        return self.mediaActionButtons.micButton
    }
    
    private let statusDisposable = MetaDisposable()
    override public var interfaceInteraction: ChatPanelInterfaceInteraction? {
        didSet {
            if let statuses = self.interfaceInteraction?.statuses {
                self.statusDisposable.set((statuses.inlineSearch
                |> distinctUntilChanged
                |> deliverOnMainQueue).startStrict(next: { [weak self] value in
                    self?.updateIsProcessingInlineRequest(value)
                }).strict())
            }
        }
    }
    
    public enum LeftAction {
        case empty
        case toggleExpanded(isVisible: Bool, isExpanded: Bool, hasUnseen: Bool)
        case settings(isVisible: Bool, action: (UIView) -> Void)
    }
    
    public enum RightAction {
        case empty
        case stars(count: Int, isFilled: Bool, action: (UIView) -> Void, longPressAction: ((UIView) -> Void)?)
        case liveMicrophone(call: AnyObject?, action: (UIView) -> Void)
    }
    
    public var customPlaceholder: String?
    public var customIsDisabled: Bool = false
    public var customLeftAction: LeftAction?
    public var customSecondaryLeftAction: LeftAction?
    public var customRightAction: RightAction?
    public var customSecondaryRightAction: RightAction?
    public var customSendColor: UIColor?
    public var customSendIsDisabled: Bool = false
    public var customInputTextMaxLength: Int?
    public var customSwitchToKeyboard: (() -> Void)?
    public var allowConsecutiveNewlines = true
    
    private var starReactionButton: ComponentView<Empty>?
    private var liveMicrophoneButton: ComponentView<Empty>?
    private var settingsButton: ComponentView<Empty>?
    
    public func insertText(text: NSAttributedString) {
        guard let textInputState = self.presentationInterfaceState?.interfaceState.effectiveInputState else {
            return
        }
        
        let range = textInputState.selectionRange

        // The quote (`.block`) attribute used to be copied from the character at the range start onto the
        // replacement so inserted text inherited the quote. `replacingFlatRange` splices into the quote's
        // own content, so that is now automatic — see
        // `ChatInputContentInsertIntoQuoteTests.test_insertingInsideAQuote_staysQuotedWithoutAnyAttributeCopying`.
        let updatedState = textInputState.replacingFlatRange(
            NSRange(location: range.lowerBound, length: range.count),
            with: text
        )
        let content = updatedState.content
        // An inserted fragment can be legacy-non-representable (e.g. a collapsed quote). Convert the field to the
        // native backend BEFORE handing it the content: the legacy node lossily filters inside `setInputContent`,
        // and the `chatInputTextNodeDidUpdateText` echo below reads the content back from the (legacy) node, so a
        // later round-trip conversion would arrive after the structure was already dropped. Gated on an existing
        // node to preserve the prior no-op-when-unloaded behavior.
        if self.richTextInputNode != nil {
            self.ensureInputNodeKind(for: content)
        }

        if let richTextInputNode = self.richTextInputNode, let context = self.context {
            var textColor: UIColor = .black
            var primaryTextColor: UIColor = .black
            var accentTextColor: UIColor = .blue
            var baseFontSize: CGFloat = 17.0

            if let presentationInterfaceState = self.presentationInterfaceState {
                textColor = presentationInterfaceState.theme.chat.inputPanel.inputTextColor
                primaryTextColor = presentationInterfaceState.theme.chat.inputPanel.primaryTextColor
                accentTextColor = presentationInterfaceState.theme.chat.inputPanel.panelControlAccentColor
                baseFontSize = chatTextInputBaseFontSize(for: presentationInterfaceState.fontSize)
            }

            let selection = ChatInputSelection(nsRange: NSMakeRange(updatedState.selectionRange.lowerBound, updatedState.selectionRange.count), in: content)
            if !richTextInputNode.usesNativeRichTextEngine {
                richTextInputNode.applyRenderingConfig(context: context, baseFontSize: baseFontSize, textColor: textColor, primaryTextColor: primaryTextColor, accentTextColor: accentTextColor, spoilersRevealed: richTextInputNode.spoilersRevealed, availableEmojis: Set(context.animatedEmojiStickersValue.keys), emojiViewProvider: self.emojiViewProvider)
            }
            richTextInputNode.setInputContent(content, selection: selection)
            self.chatInputTextNodeDidUpdateText()
        }
    }
            
    public func updateInputTextState(_ state: ChatTextInputState, keepSendButtonEnabled: Bool, extendedSearchLayout: Bool, accessoryItems: [ChatTextInputAccessoryItem], animated: Bool) {
        if self.ignoreInputStateUpdates {
            return
        }
        
        self.ignoreChatInputTextNodeDidUpdateText = true
        defer {
            self.ignoreChatInputTextNodeDidUpdateText = false
        }
        
        if let currentState = self.presentationInterfaceState {
            var updateAccessoryButtons = false
            if accessoryItems.count == self.accessoryItemButtons.count {
                for i in 0 ..< accessoryItems.count {
                    if accessoryItems[i] != self.accessoryItemButtons[i].0 {
                        updateAccessoryButtons = true
                        break
                    }
                }
            } else {
                updateAccessoryButtons = true
            }
            
            if updateAccessoryButtons {
                var updatedButtons: [(ChatTextInputAccessoryItem, AccessoryItemIconButton)] = []
                for item in accessoryItems {
                    var itemAndButton: (ChatTextInputAccessoryItem, AccessoryItemIconButton)?
                    for i in 0 ..< self.accessoryItemButtons.count {
                        if self.accessoryItemButtons[i].0.key == item.key {
                            itemAndButton = self.accessoryItemButtons[i]
                            itemAndButton?.0 = item
                            self.accessoryItemButtons.remove(at: i)
                            break
                        }
                    }
                    if itemAndButton == nil {
                        let button = AccessoryItemIconButton(item: item, theme: currentState.theme, strings: currentState.strings)
                        button.addTarget(self, action: #selector(self.accessoryItemButtonPressed(_:)), for: .touchUpInside)
                        itemAndButton = (item, button)
                    }
                    updatedButtons.append(itemAndButton!)
                }
                for (_, button) in self.accessoryItemButtons {
                    button.removeFromSuperview()
                }
                self.accessoryItemButtons = updatedButtons
            }
        }
        
        if !state.isEmpty {
            self.ensureInputNodeKind(for: state.content)
        }
        
        if let richTextInputNode = self.richTextInputNode, let _ = self.presentationInterfaceState, let context = self.context {
            self.updatingInputState = true

            var textColor: UIColor = .black
            var primaryTextColor: UIColor = .black
            var accentTextColor: UIColor = .blue
            var baseFontSize: CGFloat = 17.0
            if let presentationInterfaceState = self.presentationInterfaceState {
                textColor = presentationInterfaceState.theme.chat.inputPanel.inputTextColor
                primaryTextColor = presentationInterfaceState.theme.chat.inputPanel.primaryTextColor
                accentTextColor = presentationInterfaceState.theme.chat.inputPanel.panelControlAccentColor
                baseFontSize = chatTextInputBaseFontSize(for: presentationInterfaceState.fontSize)
            }
            if richTextInputNode.usesNativeRichTextEngine {
                // Pass the model content DIRECTLY (not via `state.inputText`, which flattens structural blocks through
                // `NSAttributedString`) — see `inputTextState`. Flat for the legacy node, lossless for native.
                let content = state.content
                richTextInputNode.setInputContent(
                    content,
                    selection: ChatInputSelection(nsRange: NSMakeRange(state.selectionRange.lowerBound, state.selectionRange.count), in: content)
                )
            } else {
                richTextInputNode.applyRenderingConfig(context: context, baseFontSize: baseFontSize, textColor: textColor, primaryTextColor: primaryTextColor, accentTextColor: accentTextColor, spoilersRevealed: richTextInputNode.spoilersRevealed, availableEmojis: (self.context?.animatedEmojiStickersValue.keys).flatMap(Set.init) ?? Set(), emojiViewProvider: self.emojiViewProvider)
                // The node runs the in-place fix-up (`refreshTextInputAttributes`) inside `setInputContent` now,
                // using the config supplied by `applyRenderingConfig` above — so the panel no longer drives it.
                // Pass the model content DIRECTLY (not via `state.inputText`, which flattens structural blocks through
                // `NSAttributedString`) — see `inputTextState`. Flat for the legacy node, lossless for native.
                let content = state.content
                richTextInputNode.setInputContent(
                    content,
                    selection: ChatInputSelection(nsRange: NSMakeRange(state.selectionRange.lowerBound, state.selectionRange.count), in: content)
                )
            }

            self.updatingInputState = false
            self.keepSendButtonEnabled = keepSendButtonEnabled
            self.extendedSearchLayout = extendedSearchLayout
            self.updateTextNodeText(animated: animated)
            self.updateSpoiler()
        }
    }
    
    public func updateInputTextState(_ state: ChatTextInputState) {
        if self.ignoreInputStateUpdates {
            return
        }
        if !state.isEmpty {
            self.ensureInputNodeKind(for: state.content)
        }
        
        if let richTextInputNode = self.richTextInputNode, let _ = self.presentationInterfaceState, let context = self.context {
            self.updatingInputState = true

            var textColor: UIColor = .black
            var primaryTextColor: UIColor = .black
            var accentTextColor: UIColor = .blue
            var baseFontSize: CGFloat = 17.0
            if let presentationInterfaceState = self.presentationInterfaceState {
                textColor = presentationInterfaceState.theme.chat.inputPanel.inputTextColor
                primaryTextColor = presentationInterfaceState.theme.chat.inputPanel.primaryTextColor
                accentTextColor = presentationInterfaceState.theme.chat.inputPanel.panelControlAccentColor
                baseFontSize = chatTextInputBaseFontSize(for: presentationInterfaceState.fontSize)
            }
            if richTextInputNode.usesNativeRichTextEngine {
                // Pass the model content DIRECTLY (not via `state.inputText`, which flattens structural blocks through
                // `NSAttributedString`) — see `inputTextState`. Flat for the legacy node, lossless for native.
                let content = state.content
                richTextInputNode.setInputContent(
                    content,
                    selection: ChatInputSelection(nsRange: NSMakeRange(state.selectionRange.lowerBound, state.selectionRange.count), in: content)
                )
            } else {
                richTextInputNode.applyRenderingConfig(context: context, baseFontSize: baseFontSize, textColor: textColor, primaryTextColor: primaryTextColor, accentTextColor: accentTextColor, spoilersRevealed: richTextInputNode.spoilersRevealed, availableEmojis: (self.context?.animatedEmojiStickersValue.keys).flatMap(Set.init) ?? Set(), emojiViewProvider: self.emojiViewProvider)
                // The node runs the in-place fix-up (`refreshTextInputAttributes`) inside `setInputContent` now,
                // using the config supplied by `applyRenderingConfig` above — so the panel no longer drives it.
                // Pass the model content DIRECTLY (not via `state.inputText`, which flattens structural blocks through
                // `NSAttributedString`) — see `inputTextState`. Flat for the legacy node, lossless for native.
                let content = state.content
                richTextInputNode.setInputContent(
                    content,
                    selection: ChatInputSelection(nsRange: NSMakeRange(state.selectionRange.lowerBound, state.selectionRange.count), in: content)
                )
            }

            self.updatingInputState = false
            self.updateTextNodeText(animated: false)
            self.updateSpoiler()
        }
    }
    
    public func updateKeepSendButtonEnabled(keepSendButtonEnabled: Bool, extendedSearchLayout: Bool, animated: Bool) {
        if keepSendButtonEnabled != self.keepSendButtonEnabled || extendedSearchLayout != self.extendedSearchLayout {
            self.keepSendButtonEnabled = keepSendButtonEnabled
            self.extendedSearchLayout = extendedSearchLayout
            self.updateTextNodeText(animated: animated)
        }
    }
    
    public var text: String {
        get {
            return self.richTextInputNode?.attributedText?.string ?? ""
        } set(value) {
            if let richTextInputNode = self.richTextInputNode {
                var textColor: UIColor = .black
                var primaryTextColor: UIColor = .black
                var accentTextColor: UIColor = .blue
                var baseFontSize: CGFloat = 17.0
                if let presentationInterfaceState = self.presentationInterfaceState {
                    textColor = presentationInterfaceState.theme.chat.inputPanel.inputTextColor
                    primaryTextColor = presentationInterfaceState.theme.chat.inputPanel.primaryTextColor
                    accentTextColor = presentationInterfaceState.theme.chat.inputPanel.panelControlAccentColor
                    baseFontSize = chatTextInputBaseFontSize(for: presentationInterfaceState.fontSize)
                }
                // Route the plain-text set through the model so the node owns decoration (no baked font/color here).
                if let context = self.context {
                    richTextInputNode.applyRenderingConfig(context: context, baseFontSize: baseFontSize, textColor: textColor, primaryTextColor: primaryTextColor, accentTextColor: accentTextColor, spoilersRevealed: richTextInputNode.spoilersRevealed, availableEmojis: (self.context?.animatedEmojiStickersValue.keys).flatMap(Set.init) ?? Set(), emojiViewProvider: self.emojiViewProvider)
                }
                let content = chatInputContent(from: NSAttributedString(string: value))
                richTextInputNode.setInputContent(content, selection: ChatInputSelection(nsRange: NSMakeRange((value as NSString).length, 0), in: content))
                self.chatInputTextNodeDidUpdateText()
            }
        }
    }
    
    private let textInputViewInternalInsets: UIEdgeInsets
    private let accessoryButtonSpacing: CGFloat = 0.0
    private let accessoryButtonInset: CGFloat = 4.0

    private var animatingTransition = false
    // What the latest layout wanted and where it laid Start out: a morph into the menu button that ends after the bot
    // asked for Start again (blocked, then restarted) restores it rather than hiding it.
    private var wantsBotStartButton = false
    private var startButtonLayoutFrame: CGRect?
    private var isMorphingStartIntoMenu = false
    
    private var touchDownGestureRecognizer: TouchDownGestureRecognizer?
    
    public var emojiViewProvider: ((ChatTextInputTextCustomEmojiAttribute) -> UIView)?

    public var mediaItemViewFactory: ((_ items: [(media: EngineMedia, naturalSize: CGSize, isSpoiler: Bool, kind: MediaKind)], _ existing: (UIView & RichTextMediaItemView)?) -> (UIView & RichTextMediaItemView)?)? {
        didSet { self.richTextInputNode?.mediaItemViewFactory = self.mediaItemViewFactory }
    }

    public var formulaRenderer: ((RichTextFormulaRenderContext) -> RichTextFormulaRenderResult?)? {
        didSet { self.richTextInputNode?.formulaRenderer = self.formulaRenderer }
    }

    private let presentationContext: ChatPresentationContext?
    
    private var tooltipController: TooltipScreen?
    
    public init(context: AccountContext, presentationInterfaceState: ChatPresentationInterfaceState, presentationContext: ChatPresentationContext?, presentController: @escaping (ViewController) -> Void) {
        self.presentationInterfaceState = presentationInterfaceState
        self.presentationContext = presentationContext
        
        self.textInputViewInternalInsets = UIEdgeInsets(top: 5.0, left: 12.0, bottom: 4.0, right: 11.0)

        var hasSpoilers = true
        var hasQuotes = true
        if presentationInterfaceState.chatLocation.peerId?.namespace == Namespaces.Peer.SecretChat {
            hasSpoilers = false
            hasQuotes = false
        }
        self.inputMenu = TextInputMenu(hasSpoilers: hasSpoilers, hasQuotes: hasQuotes)
        
        self.glassBackgroundContainer = GlassBackgroundContainerView()
        self.glassBackgroundContainer.listsShownContentForAccessibility = true
        
        self.textInputContainerBackgroundView = GlassBackgroundView(frame: CGRect())
        self.textInputContainerBackgroundView.listsShownContentForAccessibility = true
        
        self.accessoryPanelContainer = UIView()
        self.accessoryPanelContainer.clipsToBounds = true
        
        self.textInputNodeClippingContainer = UIView()
        self.textInputNodeClippingContainer.clipsToBounds = true
        self.textInputNodeClippingContainer.layer.name = "textInputNodeClippingContainer"
        
        self.textInputSeparator = GlassBackgroundView.ContentColorView()
        //self.textInputContainerBackgroundView.contentView.addSubview(self.textInputSeparator)
        
        self.textInputBackgroundNode = ASImageNode()
        self.textInputBackgroundNode.displaysAsynchronously = false
        self.textInputBackgroundNode.displayWithoutProcessing = true
        
        self.textPlaceholderNode = ImmediateTextNodeWithEntities()
        self.textPlaceholderNode.arguments = TextNodeWithEntities.Arguments(
            context: context,
            cache: context.animationCache,
            renderer: context.animationRenderer,
            placeholderColor: .clear,
            attemptSynchronous: true
        )
        self.textPlaceholderNode.contentMode = .topLeft
        self.textPlaceholderNode.contentsScale = UIScreenScale
        self.textPlaceholderNode.maximumNumberOfLines = 1
        self.textPlaceholderNode.isUserInteractionEnabled = false

        self.menuButton = HighlightTrackingButtonNode()
        self.menuButton.clipsToBounds = true
        self.menuButton.cornerRadius = 16.0
        self.menuButton.accessibilityLabel = presentationInterfaceState.strings.Conversation_InputMenu
        self.menuButton.accessibilityTraits = [.button]
        self.menuButtonBackgroundView = GlassBackgroundView()
        self.menuButtonBackgroundView.listsShownContentForAccessibility = true
        self.menuButtonBackgroundView.isUserInteractionEnabled = false
        self.menuButtonClippingNode = ASDisplayNode()
        self.menuButtonClippingNode.clipsToBounds = true
        self.menuButtonClippingNode.isUserInteractionEnabled = false
        
        self.menuButtonIconNode = MenuIconNode()
        self.menuButtonIconNode.isUserInteractionEnabled = false
        self.menuButtonIconNode.customColor = presentationInterfaceState.theme.chat.inputPanel.actionControlForegroundColor
        self.menuButtonTextNode = ImmediateTextNode()
        
        self.startButton = SolidRoundedButtonNode(title: presentationInterfaceState.strings.Bot_Start, theme: SolidRoundedButtonTheme(theme: presentationInterfaceState.theme), glass: true, glassInset: true, height: 50.0, cornerRadius: 50.0 * 0.5, isShimmering: true)
        self.startButton.progressType = .embedded
        self.startButton.isHidden = true
        
        self.sendAsAvatarButtonNode = HighlightableButtonNode()
        self.sendAsAvatarReferenceNode = ContextReferenceContentNode()
        self.sendAsAvatarContainerNode = ContextControllerSourceNode()
        self.sendAsAvatarContainerNode.animateScale = false
        self.sendAsAvatarNode = AvatarNode(font: avatarPlaceholderFont(size: 16.0))
        self.sendAsCloseIconView = UIImageView()
        
        self.attachmentButton = HighlightTrackingButton()
        self.attachmentButton.accessibilityLabel = presentationInterfaceState.strings.VoiceOver_AttachMedia
        self.attachmentButton.accessibilityTraits = [.button]
        self.attachmentButton.isAccessibilityElement = true
        
        self.attachmentButtonBackground = GlassBackgroundView(frame: CGRect())
        self.attachmentButtonBackground.listsShownContentForAccessibility = true
        self.attachmentButtonBackground.contentView.addSubview(self.attachmentButton)
        
        self.attachmentButtonIcon = UIImageView()
        self.attachmentButtonIcon.isUserInteractionEnabled = false
        self.attachmentButtonIcon.contentMode = .center
        self.attachmentButtonBackground.contentView.addSubview(self.attachmentButtonIcon)
        
        self.attachmentButtonDisabledNode = HighlightableButtonNode()
        self.searchLayoutClearButton = HighlightTrackingButton()
        self.searchLayoutClearButtonIcon = GlassBackgroundView.ContentImageView()
        
        self.sendActionButtons = ChatTextInputActionButtonsNode(context: context, presentationInterfaceState: presentationInterfaceState, presentationContext: presentationContext, presentController: presentController)
        self.sendActionButtons.micButtonBackgroundView.alpha = 0.0
        self.sendActionButtons.micButton.alpha = 0.0
        self.sendActionButtons.micButtonTintMaskView.alpha = 0.0
        self.sendActionButtons.expandMediaInputButtonBackgroundView.alpha = 0.0
        self.sendActionButtons.stopButtonIcon.alpha = 0.0
        
        self.mediaActionButtons = ChatTextInputActionButtonsNode(context: context, presentationInterfaceState: presentationInterfaceState, presentationContext: presentationContext, presentController: presentController)
        self.mediaActionButtons.sendContainerNode.alpha = 0.0
        
        self.counterTextNode = ImmediateTextNode()
        self.counterTextNode.textAlignment = .center
        
        self.slowModeButton = BoostSlowModeButton()
        self.slowModeButton.alpha = 0.0
        
        self.viewOnceButton = ChatRecordingViewOnceButtonNode(icon: .viewOnce)
        self.recordMoreButton = ChatRecordingViewOnceButtonNode(icon: .recordMore)
        
        super.init()
        
        self.view.addSubview(self.glassBackgroundContainer)
        
        self.slowModeButton.requestUpdate = { [weak self] in
            self?.requestLayout(transition: .animated(duration: 0.2, curve: .easeInOut))
        }
        self.slowModeButton.addTarget(self, action: #selector(self.slowModeButtonPressed), forControlEvents: .touchUpInside)
        
        self.viewForOverlayContent = ChatTextViewForOverlayContent(
            ignoreHit: { [weak self] view, point in
                guard let strongSelf = self else {
                    return false
                }
                if strongSelf.view.hitTest(view.convert(point, to: strongSelf.view), with: nil) != nil {
                    return true
                }
                if view.convert(point, to: strongSelf.view).y > strongSelf.view.bounds.maxY {
                    return true
                }
                return false
            },
            dismissSuggestions: { [weak self] in
                guard let strongSelf = self, let currentEmojiSuggestion = strongSelf.currentEmojiSuggestion, let richTextInputNode = strongSelf.richTextInputNode else {
                    return
                }

                strongSelf.dismissedEmojiSuggestionPosition = currentEmojiSuggestion.position
                strongSelf.updateInputField(textInputFrame: richTextInputNode.textFieldFrame, transition: .immediate)
            }
        )
        
        self.context = context
        
        /*self.enableBounceAnimations = true
        if let data = context.currentAppConfiguration.with({ $0 }).data, data["ios_killswitch_input_bounce"] != nil {
            self.enableBounceAnimations = false
        }*/
        
        // `ios_rich_input_mode` (Double): 0 / absent = dual-field switch (legacy default, latch to native on
        // non-representable content); 1 = always native; 2 = legacy only. The `useInputDecEngine` experimental
        // flag, below, forces always-native (enableRichTextInput + alwaysUseNativeInput) with the engine editor.
        self.enableRichTextInput = true
        self.alwaysUseNativeInput = false
        if let data = self.context?.currentAppConfiguration.with({ $0 }).data, let mode = data["ios_rich_input_mode"] as? Double {
            if mode == 1.0 {
                self.alwaysUseNativeInput = true
            } else if mode == 2.0 {
                self.enableRichTextInput = false
            }
        }
        if context.sharedContext.immediateExperimentalUISettings.inputDecTextBackend {
            self.richTextInputBackendPreference = .inputDecIfSupported
        }
        // Below iOS 18.4 the engine editor cannot be built (`RichTextEditorChatInputNode` checks the
        // same availability), so the flag must change nothing there — not even force the composer
        // native, which is what setting the two flags below without the check did.
        if context.sharedContext.immediateExperimentalUISettings.useInputDecEngine, #available(iOS 18.4, *) {
            // Rich input must be on for the composer to build a rich node at all; the engine editor
            // is a choice WITHIN that, not an alternative to it.
            self.enableRichTextInput = true
            self.alwaysUseNativeInput = true
            self.useInputDecEngineEditor = true
        }
        
        self.sendAsAvatarContainerNode.activated = { [weak self] gesture, _ in
            guard let strongSelf = self else {
                return
            }
            strongSelf.interfaceInteraction?.openSendAsPeer(strongSelf.sendAsAvatarReferenceNode, gesture)
        }
        
        self.sendAsAvatarButtonNode.addTarget(self, action: #selector(self.sendAsAvatarButtonPressed), forControlEvents: .touchUpInside)
        self.sendAsAvatarButtonNode.highligthedChanged = { [weak self] highlighted in
            if let strongSelf = self {
                if highlighted {
                    let transition: ContainedViewLayoutTransition = .animated(duration: 0.3, curve: .spring)
                    transition.updateTransformScale(node: strongSelf.sendAsAvatarButtonNode, scale: 0.85)
                } else {
                    let transition: ContainedViewLayoutTransition = .animated(duration: 0.5, curve: .spring)
                    transition.updateTransformScale(node: strongSelf.sendAsAvatarButtonNode, scale: 1.0)
                }
            }
        }
        
        self.menuButton.addTarget(self, action: #selector(self.menuButtonPressed), forControlEvents: .touchUpInside)
        self.menuButton.highligthedChanged = { [weak self] highlighted in
            if let strongSelf = self {
                if highlighted {
                    let transition: ContainedViewLayoutTransition = .animated(duration: 0.3, curve: .spring)
                    transition.updateTransformScale(node: strongSelf.menuButton, scale: 0.85)
                } else {
                    let transition: ContainedViewLayoutTransition = .animated(duration: 0.5, curve: .spring)
                    transition.updateTransformScale(node: strongSelf.menuButton, scale: 1.0)
                }
            }
        }
        
        self.startButton.pressed = { [weak self] in
            guard let self, let presentationInterfaceState = self.presentationInterfaceState else {
                return
            }
            if presentationInterfaceState.peerIsBlocked {
                self.interfaceInteraction?.unblockPeer()
            } else {
                self.interfaceInteraction?.sendBotStart(presentationInterfaceState.botStartPayload)
            }
            
            if let tooltipController = self.tooltipController {
                self.tooltipController = nil
                tooltipController.dismiss()
            }
        }
        
        self.attachmentButton.addTarget(self, action: #selector(self.attachmentButtonPressed), for: .touchUpInside)
        self.attachmentButton.highligthedChanged = { [weak self] highlighted in
            if let self {
                // While dictating the button shows dictation's bin over the hidden paperclip.
                let icon: UIView = self.dictationStorage?.attachmentIconOverride ?? self.attachmentButtonIcon
                if highlighted {
                    icon.layer.removeAnimation(forKey: "opacity")
                    icon.alpha = 0.4
                } else {
                    icon.alpha = 1.0
                    icon.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                }
            }
        }
        self.attachmentButtonDisabledNode.addTarget(self, action: #selector(self.attachmentButtonPressed), forControlEvents: .touchUpInside)
  
        self.sendActionButtons.sendButtonLongPressed = { [weak self] node, gesture in
            self?.interfaceInteraction?.displaySendMessageOptions(node, gesture)
        }
        
        self.mediaActionButtons.micButton.recordingDisabled = { [weak self] in
            if let strongSelf = self {
                if strongSelf.presentationInterfaceState?.voiceMessagesAvailable == false {
                    self?.interfaceInteraction?.displayRestrictedInfo(.premiumVoiceMessages, .tooltip)
                } else {
                    self?.interfaceInteraction?.displayRestrictedInfo(.mediaRecording, .tooltip)
                }
            }
        }
        
        self.mediaActionButtons.micButton.beginRecording = { [weak self] in
            if let strongSelf = self, let presentationInterfaceState = strongSelf.presentationInterfaceState, let interfaceInteraction = strongSelf.interfaceInteraction {
                if !presentationInterfaceState.voiceMessagesAvailable {
                    // Only a long press where the composer can dictate gets here (`restrictsToDictation`): audio, whatever
                    // the button's mode, pinned once its recorder is up, for its words.
                    strongSelf.locksRecordingOnStart = true
                    interfaceInteraction.beginMediaRecording(false)
                    return
                }
                strongSelf.locksRecordingOnStart = false
                let isVideo: Bool
                switch presentationInterfaceState.interfaceState.mediaRecordingMode {
                    case .audio:
                        isVideo = false
                    case .video:
                        isVideo = true
                }
                interfaceInteraction.beginMediaRecording(isVideo)
            }
        }
        self.mediaActionButtons.micButton.endRecording = { [weak self] sendMedia in
            if let strongSelf = self, let interfaceState = strongSelf.presentationInterfaceState, let interfaceInteraction = strongSelf.interfaceInteraction {
                if let _ = interfaceState.inputTextPanelState.mediaRecordingState, sendMedia, !interfaceState.voiceMessagesAvailable {
                    // Never voice in a chat that doesn't accept it: the card's text is sent (the user, 2026-11-26).
                    strongSelf.dictation.forbiddenVoiceRecordingEnded(.send)
                } else if let _ = interfaceState.inputTextPanelState.mediaRecordingState {
                    // Sent as voice or thrown away: the live card goes with it.
                    strongSelf.dictationStorage?.liveRecordingWillFinish()
                    if sendMedia {
                        interfaceInteraction.finishMediaRecording(.send(viewOnce: strongSelf.viewOnce))
                    } else {
                        strongSelf.audioRecordingRemoveAnimationState = .recordingToAttachButton
                        interfaceInteraction.finishMediaRecording(.dismiss)
                    }
                } else {
//                    interfaceInteraction.finishMediaRecording(.dismiss)
                }
                strongSelf.viewOnce = false
                strongSelf.tooltipController?.dismiss()
            }
        }
        self.mediaActionButtons.micButton.offsetRecordingControls = { [weak self] in
            if let strongSelf = self, let presentationInterfaceState = strongSelf.presentationInterfaceState {
                if let (width, leftInset, rightInset, bottomInset, additionalSideInsets, maxHeight, maxOverlayHeight, metrics, isSecondary, isMediaInputExpanded, deviceMetrics) = strongSelf.validLayout {
                    let _ = strongSelf.updateLayout(width: width, leftInset: leftInset, rightInset: rightInset, bottomInset: bottomInset, additionalSideInsets: additionalSideInsets, maxHeight: maxHeight, maxOverlayHeight: maxOverlayHeight, isSecondary: isSecondary, transition: .immediate, interfaceState: presentationInterfaceState, metrics: metrics, deviceMetrics: deviceMetrics, isMediaInputExpanded: isMediaInputExpanded)
                }
            }
        }
        self.mediaActionButtons.micButton.updateCancelTranslation = { [weak self] in
            if let strongSelf = self, let presentationInterfaceState = strongSelf.presentationInterfaceState {
                if let (width, leftInset, rightInset, bottomInset, additionalSideInsets, maxHeight, maxOverlayHeight, metrics, isSecondary, isMediaInputExpanded, deviceMetrics) = strongSelf.validLayout {
                    let _ = strongSelf.updateLayout(width: width, leftInset: leftInset, rightInset: rightInset, bottomInset: bottomInset, additionalSideInsets: additionalSideInsets, maxHeight: maxHeight, maxOverlayHeight: maxOverlayHeight, isSecondary: isSecondary, transition: .immediate, interfaceState: presentationInterfaceState, metrics: metrics, deviceMetrics: deviceMetrics, isMediaInputExpanded: isMediaInputExpanded)
                }
            }
        }
        self.mediaActionButtons.micButton.stopRecording = { [weak self] in
            if let strongSelf = self, let interfaceInteraction = strongSelf.interfaceInteraction {
                if let interfaceState = strongSelf.presentationInterfaceState, !interfaceState.voiceMessagesAvailable, interfaceState.inputTextPanelState.mediaRecordingState != nil {
                    // No voice draft in a chat that doesn't accept voice: the card's text goes into the field and the
                    // audio is thrown away (the user, 2026-11-26).
                    strongSelf.dictation.forbiddenVoiceRecordingEnded(.stop)
                } else {
                    interfaceInteraction.stopMediaRecording()
                }
                
                strongSelf.tooltipController?.dismiss()
            }
        }
        self.mediaActionButtons.micButton.updateLocked = { [weak self] _ in
            if let strongSelf = self, let interfaceInteraction = strongSelf.interfaceInteraction {
                interfaceInteraction.lockMediaRecording()
            }
        }
        self.mediaActionButtons.micButton.switchMode = { [weak self] in
            if let strongSelf = self, let interfaceInteraction = strongSelf.interfaceInteraction {
                interfaceInteraction.switchMediaRecordingMode()
            }
        }
        self.sendActionButtons.sendButton.addTarget(self, action: #selector(self.sendButtonPressed), forControlEvents: .touchUpInside)
        self.sendActionButtons.sendContainerNode.alpha = 0.0
        self.sendActionButtons.updateAccessibility()
        self.mediaActionButtons.updateAccessibility()
        
        self.mediaActionButtons.expandMediaInputButton.addTarget(self, action: #selector(self.expandButtonPressed), for: .touchUpInside)
        self.mediaActionButtons.stopButton.addTarget(self, action: #selector(self.stopButtonPressed), for: .touchUpInside)
        self.mediaActionButtons.expandMediaInputButtonBackgroundView.alpha = 0.0
        
        self.searchLayoutClearButton.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            if highlighted {
                self.searchLayoutClearButtonIcon.alpha = 0.6
            } else {
                self.searchLayoutClearButtonIcon.alpha = 1.0
                let transition: ContainedViewLayoutTransition = .animated(duration: 0.2, curve: .easeInOut)
                transition.updateAlpha(layer: self.searchLayoutClearButtonIcon.layer, alpha: 1.0)
            }
        }
        self.searchLayoutClearButton.addTarget(self, action: #selector(self.searchLayoutClearButtonPressed), for: .touchUpInside)
        self.searchLayoutClearButton.alpha = 0.0
        self.searchLayoutClearButtonIcon.alpha = 0.0
        
        self.glassBackgroundContainer.contentView.addSubview(self.textInputBackgroundNode.view)
        
        self.glassBackgroundContainer.contentView.addSubview(self.textInputContainerBackgroundView)
        
        self.textInputContainerBackgroundView.contentView.addSubview(self.accessoryPanelContainer)
        self.textInputContainerBackgroundView.contentView.addSubview(self.textPlaceholderNode.view)
        self.textInputContainerBackgroundView.contentView.addSubview(self.textInputNodeClippingContainer)
        
        self.menuButton.view.addSubview(self.menuButtonBackgroundView)
        self.menuButton.addSubnode(self.menuButtonClippingNode)
        self.menuButtonClippingNode.addSubnode(self.menuButtonTextNode)
        self.menuButton.addSubnode(self.menuButtonIconNode)
        
        self.sendAsAvatarContainerNode.addSubnode(self.sendAsAvatarReferenceNode)
        self.sendAsAvatarReferenceNode.addSubnode(self.sendAsAvatarNode)
        self.sendAsAvatarReferenceNode.view.addSubview(self.sendAsCloseIconView)
        self.sendAsAvatarButtonNode.addSubnode(self.sendAsAvatarContainerNode)
        self.textInputContainerBackgroundView.contentView.addSubview(self.sendAsAvatarButtonNode.view)
        
        self.glassBackgroundContainer.contentView.addSubview(self.menuButton.view)
        self.glassBackgroundContainer.contentView.addSubview(self.attachmentButtonBackground)
        self.glassBackgroundContainer.contentView.addSubview(self.attachmentButtonDisabledNode.view)
        
        self.glassBackgroundContainer.contentView.addSubview(self.startButton.view)
          
        // The send button is in the field's glass (at its trailing end), so that it goes with the glass as that gives
        // under a finger (a drag on a voice draft's trim handles, a tap in the text); the layout moves bubble-free
        // mode's live glass one out of it.
        self.textInputContainerBackgroundView.contentView.addSubview(self.sendActionButtons.view)
        self.glassBackgroundContainer.contentView.addSubview(self.mediaActionButtons.view)
        self.textInputContainerBackgroundView.contentView.addSubview(self.counterTextNode.view)
        
        self.glassBackgroundContainer.contentView.addSubview(self.slowModeButton.view)
        
        self.textInputContainerBackgroundView.contentView.addSubview(self.searchLayoutClearButton)
        self.textInputContainerBackgroundView.contentView.addSubview(self.searchLayoutClearButtonIcon)
        self.textInputContainerBackgroundView.maskContentView.addSubview(self.searchLayoutClearButtonIcon.tintMask)
        
        self.textInputBackgroundNode.clipsToBounds = true
        let recognizer = TouchDownGestureRecognizer(target: self, action: #selector(self.textInputBackgroundViewTap(_:)))
        recognizer.touchDown = { [weak self] in
            if let strongSelf = self {
                if strongSelf.sendingTextDisabled {
                    guard let controller = (strongSelf.interfaceInteraction?.chatController() as? ChatController) else {
                        return
                    }
                    
                    if let boostsToUnrestrict = strongSelf.presentationInterfaceState?.boostsToUnrestrict, boostsToUnrestrict > 0 {
                        strongSelf.interfaceInteraction?.openBoostToUnrestrict()
                        return
                    }
                    
                    strongSelf.interfaceInteraction?.displayUndo(.universal(animation: "premium_unlock", scale: 1.0, colors: ["__allcolors__": UIColor(white: 1.0, alpha: 1.0)], title: nil, text: controller.restrictedSendingContentsText(), customUndoText: nil, timeout: nil))
                } else {
                    strongSelf.ensureFocused()
                }
            }
        }
        recognizer.waitForTouchUp = { [weak self] in
            guard let strongSelf = self, let richTextInputNode = strongSelf.richTextInputNode else {
                return true
            }

            if richTextInputNode.isInputFirstResponder {
                return true
            } else {
                return false
            }
        }
        self.textInputBackgroundTapRecognizer = recognizer
        self.textInputBackgroundNode.isUserInteractionEnabled = true
        // On the clipping container, not the background: the glass field and its content lie over the background
        // and take every touch, while the container covers the text and holds the input node.
        self.textInputNodeClippingContainer.addGestureRecognizer(recognizer)
        
        if let presentationContext = presentationContext {
            self.emojiViewProvider = { [weak self, weak presentationContext] emoji in
                guard let strongSelf = self, let presentationContext = presentationContext, let presentationInterfaceState = strongSelf.presentationInterfaceState, let context = strongSelf.context else {
                    return UIView()
                }
                
                let pointSize = floor(24.0 * 1.3)
                return EmojiTextAttachmentView(context: context, userLocation: .other, emoji: emoji, file: emoji.file, cache: presentationContext.animationCache, renderer: presentationContext.animationRenderer, placeholderColor: presentationInterfaceState.theme.chat.inputPanel.inputTextColor.withAlphaComponent(0.12), pointSize: CGSize(width: pointSize, height: pointSize))
            }
        }
        
        self.viewOnceButton.addTarget(self, action: #selector(self.viewOncePressed), forControlEvents: [.touchUpInside])
        self.recordMoreButton.addTarget(self, action: #selector(self.recordMorePressed), forControlEvents: [.touchUpInside])
        
        self.view.addSubview(self.recordMoreButton.view)
        
        if let viewForOverlayContent = self.viewForOverlayContent {
            viewForOverlayContent.addSubnode(self.viewOnceButton)
        }
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.statusDisposable.dispose()
        self.agentSettingsDisposable.dispose()
        self.agentModelsDisposable.dispose()
        self.agentSetModelDisposable.dispose()
        self.agentSetEffortDisposable.dispose()
        self.agentMenuCooldown.cancel()
        self.dictationLanguageUsageDisposable.dispose()
        self.alwaysAIDisposable.dispose()
        self.tooltipController?.dismiss()
        self.currentEmojiSuggestion?.disposable.dispose()
    }
    
    override public func didExitHierarchy() {
        super.didExitHierarchy()
        // The chat left the screen: dictation stops listening, what was heard stays.
        self.dictationStorage?.stopListening()
    }
    
    override public func didLoad() {
        super.didLoad()
        
        let emptyAreaTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.emptyAreaTap(_:)))
        emptyAreaTapRecognizer.delegate = self
        self.emptyAreaTapRecognizer = emptyAreaTapRecognizer
        self.view.addGestureRecognizer(emptyAreaTapRecognizer)
    }
    
    @objc private func emptyAreaTap(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.dismissInput?()
        }
    }
    
    /// The visible subviews (the controls, the input field among them), in the panel's coordinates.
    private func emptyAreaTapControlFrames() -> [CGRect] {
        var frames: [CGRect] = []
        let container = self.glassBackgroundContainer.contentView
        for subview in container.subviews where !subview.isHidden && subview.alpha > 0.0 {
            frames.append(container.convert(subview.frame, to: self.view))
        }
        for subview in self.view.subviews where subview !== self.glassBackgroundContainer && !subview.isHidden && subview.alpha > 0.0 {
            frames.append(subview.frame)
        }
        return frames
    }
    
    private func updateTextInputTapRecognizer() {
        self.textInputBackgroundTapRecognizer?.isEnabled = textInputTapRecognizerIsEnabled(isInputNodeLoaded: self.richTextInputNode != nil, sendingTextDisabled: self.sendingTextDisabled)
    }
    
    // Start can appear while the chat is off screen (the bot blocked from its profile): the panel then has no window to
    // measure against, and the tooltip presented then would point at the top of the screen. The chat still lays the
    // panel out and reports where (`updateAbsoluteRect`), so measure from that.
    private func startButtonTooltipLocation() -> CGRect {
        let buttonFrame = self.view.convert(self.startButton.bounds, from: self.startButton.view)
        let panelMinY: CGFloat
        if self.view.window == nil, let (absoluteRect, _) = self.absoluteRect {
            panelMinY = absoluteRect.minY
        } else {
            panelMinY = self.view.convert(self.bounds, to: nil).minY
        }
        return CGRect(origin: CGPoint(x: buttonFrame.midX, y: panelMinY + buttonFrame.minY - 1.0), size: CGSize())
    }
    
    public func loadTextInputNodeIfNeeded() {
        if self.richTextInputNode == nil {
            self.loadTextInputNode(useNative: self.alwaysUseNativeInput)
        }
    }

    /// Whether the composer's text is the native editor's, or before its node is made (a pushed chat makes it as it
    /// appears) will be: what dictation reads (it draws its words through the TextKit 1 text view), so the mic is right
    /// from the chat's first frame.
    var usesNativeTextInput: Bool {
        if let richTextInputNode = self.richTextInputNode {
            return richTextInputNode.usesNativeRichTextEngine
        }
        return self.desiredUseNative(for: self.inputTextState.content)
    }

    /// Decide which backend the given content requires. One-way latch: once the native rich-text backend is
    /// active it stays active for the panel's lifetime (never switches back to legacy). Legacy-only mode
    /// (`ios_rich_input_mode == 2`) always uses legacy; always-native mode (`ios_rich_input_mode == 1` or the
    /// `useInputDecEngine` experimental flag) always uses native; otherwise (dual-field switch) native is used
    /// only once the content is not representable in the legacy backend.
    private func desiredUseNative(for content: ChatInputContent) -> Bool {
        if self.richTextInputNode?.usesNativeRichTextEngine == true {
            return true
        }
        guard self.enableRichTextInput else {
            return false
        }
        if self.alwaysUseNativeInput {
            return true
        }
        return !content.isEntityExpressible()
    }

    /// Ensure the active input node is the right backend for `content`: create it (with the correct backend) if
    /// none exists yet, or replace the legacy node with a native one once `content` is no longer representable in
    /// the legacy backend. Never switches back to legacy (one-way latch).
    private func ensureInputNodeKind(for content: ChatInputContent) {
        let useNative = self.desiredUseNative(for: content)
        if self.richTextInputNode == nil {
            self.loadTextInputNode(useNative: useNative)
        } else if useNative && self.richTextInputNode?.usesNativeRichTextEngine == false {
            self.replaceLegacyWithNative()
        }
    }

    /// Replace the current legacy input node with a freshly-built native node, transferring first-responder
    /// status (become-new BEFORE resign-old, so the keyboard is not dismissed and re-presented). The caller sets
    /// content on the new node immediately afterwards.
    private func replaceLegacyWithNative() {
        guard let old = self.richTextInputNode, !old.usesNativeRichTextEngine else {
            return
        }
        let wasFirstResponder = old.isInputFirstResponder
        self.loadTextInputNode(useNative: true)
        guard let new = self.richTextInputNode, new !== old else {
            return
        }
        // The legacy node is discarded: its end of editing as it hands over is not the composer's, which would put the
        // chat's input mode to `.none` under a focused field (and, with the old field still focused, dismiss the
        // keyboard). The native node reports its own begin.
        old.inputDelegate = nil
        if wasFirstResponder {
            new.makeInputFirstResponder()
        }
        old.resignInputFirstResponder()
        old.asNode.removeFromSupernode()
    }

    private func loadTextInputNode(useNative: Bool = false) {
        let richTextInputNode: ChatRichTextInputNode
        if useNative {
            let nativeInputNode = RichTextEditorChatInputNode(strings: self.presentationInterfaceState?.strings ?? defaultPresentationStrings, inputBackend: self.richTextInputBackendPreference, useInputDecEngine: self.useInputDecEngineEditor)
            nativeInputNode.formatKeysNeedSelection = self.context?.supportContext != nil
            richTextInputNode = nativeInputNode
        } else {
            richTextInputNode = makeChatRichTextInputNode()
        }
        richTextInputNode.initialPrimaryLanguage = self.presentationInterfaceState?.interfaceState.inputLanguage
        var textColor: UIColor = .black
        var tintColor: UIColor = .blue
        var baseFontSize: CGFloat = 17.0
        var keyboardAppearance: UIKeyboardAppearance = UIKeyboardAppearance.default
        if let context = self.context, let presentationInterfaceState = self.presentationInterfaceState {
            richTextInputNode.inputTheme = makeTextInputTheme(context: context, interfaceState: presentationInterfaceState)
            richTextInputNode.applyRichTextTheme(self.makeRichTextThemeColors(presentationInterfaceState.theme))

            textColor = presentationInterfaceState.theme.chat.inputPanel.inputTextColor
            tintColor = presentationInterfaceState.theme.list.itemAccentColor
            baseFontSize = chatTextInputBaseFontSize(for: presentationInterfaceState.fontSize)
            keyboardAppearance = presentationInterfaceState.theme.rootController.keyboardColor.keyboardAppearance
        }
        
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 1.0
        paragraphStyle.lineHeightMultiple = 1.0
        paragraphStyle.paragraphSpacing = 1.0
        paragraphStyle.maximumLineHeight = 20.0
        paragraphStyle.minimumLineHeight = 20.0
        
        richTextInputNode.inputTypingAttributes = [NSAttributedString.Key.font: Font.regular(baseFontSize), NSAttributedString.Key.foregroundColor: textColor, NSAttributedString.Key.paragraphStyle: paragraphStyle]
        richTextInputNode.inputClipsToBounds = false
        richTextInputNode.inputDelegate = self
        if let textView = richTextInputNode.inputView as? ChatInputTextView {
            textView.shouldDeleteBackward = { [weak self] in
                guard let self else {
                    return true
                }
                return !self.unquoteParagraphOnBackspaceAtBlockStart()
            }
        }
        if #available(iOS 16.0, *) {
            richTextInputNode.contextMenuItemsProvider = { [weak self] defaultElements in
                return self?.buildRichTextContextMenuElements(defaultElements: defaultElements) ?? defaultElements
            }
        }
        richTextInputNode.canPasteMedia = { Self.pasteboardMayHoldMedia() }
        richTextInputNode.onPasteMedia = { [weak self] in self?.handlePastedMedia(perform: true) ?? false }
        richTextInputNode.pastedMarkdownFragmentParser = { [weak self] text in
            guard let self, let context = self.context, let content = self.pastedMarkdownParser?(context, text) else {
                return nil
            }
            return pasteFragmentDocument(fromChatInputContent: content)
        }
        richTextInputNode.onRequestTableStructuralMenu = { [weak self] request in
            guard let self, let context = self.context else { return }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            presentTableStructuralMenu(request, presentationData: presentationData) { [weak self] controller in
                self?.interfaceInteraction?.presentGlobalOverlayController(controller, nil)
            }
        }
        richTextInputNode.onRequestMediaControl = { [weak self] context in
            guard let self, let anchor = context.sourceView else { return }
            let presentationData = self.context?.sharedContext.currentPresentationData.with { $0 }
            guard let presentationData else { return }
            switch context.control {
            case .more:
                let items: [ContextMenuItem] = [
                    .action(ContextMenuActionItem(
                        text: context.isSpoiler ? presentationData.strings.Attachment_DisableSpoiler : presentationData.strings.Attachment_EnableSpoiler,
                        icon: { _ in nil },
                        iconAnimation: ContextMenuActionItem.IconAnimation(name: "anim_spoiler", loop: true),
                        action: { _, f in f(.default); context.toggleSpoiler() }
                    )),
                    .action(ContextMenuActionItem(
                        text: "Delete",
                        textColor: .destructive,
                        icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor) },
                        action: { _, f in f(.default); context.delete() }
                    ))
                ]
                presentMediaControlMenu(anchorView: anchor, items: items,
                                        presentationData: presentationData) { [weak self] controller in
                    self?.interfaceInteraction?.presentGlobalOverlayController(controller, nil)
                }
            case .add:
                break   // the "+" button is not built yet
            case .delete:
                context.delete()
            case .toggleLayout:
                break   // mosaic↔slideshow toggle is article-editor only; the composer is mosaic-only
            }
        }
        // Report "typing…" chat activity on a genuine text edit. The legacy backend gets this from
        // `chatInputTextNode(shouldChangeTextIn:)`; the native editor never calls that delegate, so it fires
        // this hook instead (and gates out caret moves / programmatic content sets — see the node).
        richTextInputNode.onTypingActivity = { [weak self] in self?.updateActivity() }
        richTextInputNode.inputHitTestSlop = UIEdgeInsets(top: -5.0, left: -12.0, bottom: -5.0, right: -5.0)
        richTextInputNode.keyboardAppearance = keyboardAppearance
        richTextInputNode.inputTintColor = tintColor
        richTextInputNode.setInputScrollIndicatorInsets(UIEdgeInsets(top: 9.0, left: 0.0, bottom: 9.0, right: -12.0))
        self.textInputNodeClippingContainer.addSubnode(richTextInputNode.asNode)
        richTextInputNode.inputView.disablesInteractiveTransitionGestureRecognizer = true
        richTextInputNode.inputIsUserInteractionEnabled = !self.sendingTextDisabled
        self.richTextInputNode = richTextInputNode
        richTextInputNode.emojiViewProvider = { [weak self] emoji in
            return self?.emojiViewProvider?(emoji)
        }
        richTextInputNode.mediaItemViewFactory = self.mediaItemViewFactory
        richTextInputNode.formulaRenderer = self.formulaRenderer

        var accessoryButtonsWidth: CGFloat = 0.0
        var firstButton = true
        for (item, button) in self.accessoryItemButtons {
            if self.supportTemplatesButtonIsStacked, item.key == .supportTemplates {
                continue
            }
            if firstButton {
                firstButton = false
                accessoryButtonsWidth += self.accessoryButtonInset
            } else {
                accessoryButtonsWidth += self.accessoryButtonSpacing
            }
            accessoryButtonsWidth += button.buttonWidth
        }
        
        if let presentationInterfaceState = self.presentationInterfaceState {
            richTextInputNode.refreshTextInputTypingAttributes(textColor: presentationInterfaceState.theme.chat.inputPanel.primaryTextColor, baseFontSize: baseFontSize)
            if self.isAgentLayout {
                richTextInputNode.textContainerInset = calculateTextFieldRealInsets(presentationInterfaceState: presentationInterfaceState, accessoryButtonsWidth: 0.0, actionControlsWidth: self.agentTextRightReserve)
            } else {
                richTextInputNode.textContainerInset = calculateTextFieldRealInsets(presentationInterfaceState: presentationInterfaceState, accessoryButtonsWidth: accessoryButtonsWidth, actionControlsWidth: self.sendActionButtons.frame.width)
            }
        }
        
        if let textInputNodeLayout = self.textInputNodeLayout, let richTextInputNode = self.richTextInputNode {
            // The rich node is a passive full-size container over the clipping container;
            // the editor child keeps its own frame within it (positioned by the panel below).
            richTextInputNode.asNode.frame = CGRect(origin: CGPoint(), size: self.textInputNodeClippingContainer.bounds.size)
            richTextInputNode.textContainerInset = textInputNodeLayout.insets
            richTextInputNode.textFieldFrame = textInputNodeLayout.frame
            // `.none`, deliberately: this re-applies the layout already committed, so it says nothing
            // new about the caret. The pass that decides a new field height is the one that asks.
            richTextInputNode.updateLayout(size: textInputNodeLayout.frame.size)
            richTextInputNode.inputView.layoutIfNeeded()
            self.updateSpoiler()
        }
        
        self.textInputBackgroundNode.isUserInteractionEnabled = !richTextInputNode.inputIsUserInteractionEnabled
        self.updateTextInputTapRecognizer()
        
        richTextInputNode.toggleQuoteCollapse = { [weak self] range in
            guard let self else {
                return
            }
            
            self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                let result = NSMutableAttributedString(attributedString: current.inputText)
                var selectionRange = current.selectionRange
                
                if let _ = result.attribute(ChatTextInputAttributes.block, at: range.lowerBound, effectiveRange: nil) as? ChatTextInputTextQuoteAttribute {
                    let blockString = NSMutableAttributedString(attributedString: result.attributedSubstring(from: range))
                    blockString.removeAttribute(ChatTextInputAttributes.block, range: NSRange(location: 0, length: blockString.length))
                    
                    result.replaceCharacters(in: range, with: "")
                    result.insert(NSAttributedString(string: " ", attributes: [
                        ChatTextInputAttributes.collapsedBlock: blockString
                    ]), at: range.lowerBound)
                    
                    if selectionRange.lowerBound >= range.lowerBound && selectionRange.upperBound < range.upperBound {
                        selectionRange = range.lowerBound ..< range.lowerBound
                    } else if selectionRange.lowerBound >= range.upperBound {
                        let deltaLength = 1 - range.length
                        selectionRange = (selectionRange.lowerBound + deltaLength) ..< (selectionRange.lowerBound + deltaLength)
                    }
                } else if let current = result.attribute(ChatTextInputAttributes.collapsedBlock, at: range.lowerBound, effectiveRange: nil) as? NSAttributedString {
                    result.replaceCharacters(in: range, with: "")
                    
                    let updatedBlockString = NSMutableAttributedString(attributedString: current)
                    updatedBlockString.addAttribute(ChatTextInputAttributes.block, value: ChatTextInputTextQuoteAttribute(kind: .quote, isCollapsed: false), range: NSRange(location: 0, length: updatedBlockString.length))
                    
                    result.insert(updatedBlockString, at: range.lowerBound)
                    
                    if selectionRange.lowerBound >= range.upperBound {
                        let deltaLength = updatedBlockString.length - 1
                        selectionRange = (selectionRange.lowerBound + deltaLength) ..< (selectionRange.lowerBound + deltaLength)
                    }
                }
                
                let stateResult = stateAttributedStringForText(result)
                if selectionRange.lowerBound < 0 {
                    selectionRange = 0 ..< selectionRange.upperBound
                }
                if selectionRange.upperBound > stateResult.length {
                    selectionRange = selectionRange.lowerBound ..< stateResult.length
                }
                
                return (ChatTextInputState(
                    inputText: stateResult,
                    selectionRange: selectionRange
                ), inputMode)
            }
        }
        
        let recognizer = TouchDownGestureRecognizer(target: self, action: #selector(self.textInputBackgroundViewTap(_:)))
        recognizer.touchDown = { [weak self] in
            if let strongSelf = self {
                if strongSelf.richTextInputNode?.isInputFirstResponder == true {
                    Queue.mainQueue().after(0.05) {
                        strongSelf.ensureFocusedOnTap()
                    }
                } else if strongSelf.richTextInputNode?.usesNativeRichTextEngine == true {
                    // The engine editor focuses ITSELF from its own text tap, and that tap must find
                    // the field unfocused. Focusing here first (this fires from `touchesEnded`, before
                    // UIKit's text multi-tap action) made that action see a first responder whose
                    // caret was already under the finger — a draft or seed leaves it at the end, where
                    // one taps to continue typing — and it could read the focusing tap as a tap ON the
                    // caret and raise Paste / Select / Select All. Deferring one turn was not enough:
                    // the multi-tap action arrives in a later event. So this only catches a tap the
                    // editor did not take.
                    Queue.mainQueue().after(0.3) {
                        if strongSelf.richTextInputNode?.isInputFirstResponder != true {
                            strongSelf.ensureFocusedOnTap()
                        }
                    }
                } else {
                    strongSelf.ensureFocusedOnTap()
                }
            }
        }
        recognizer.waitForTouchUp = {
            return true
        }
        // This focus-on-tap recognizer sits on the whole editor inputView. With the default
        // delaysTouchesEnded/cancelsTouchesInView it swallows the view's touchesEnded for the editor's OWN
        // interactive sub-controls — notably the rich editor's collapse-quote UIButton, which then gets
        // touchDown (highlights) but never .touchUpInside, so collapsing a quote did nothing in the composer
        // (the article editor adds no such recognizer, so it worked there). It still fires its own touch
        // callbacks for focus, so dropping the delay/cancel is safe.
        recognizer.delaysTouchesEnded = false
        recognizer.cancelsTouchesInView = false
        richTextInputNode.inputView.addGestureRecognizer(recognizer)
        self.touchDownGestureRecognizer = recognizer
        
        self.richTextInputNode?.inputAccessibilityHint = self.textPlaceholderNode.attributedText?.string
    }

    /// The live card's second field has landed in the field: the corner's expand button comes into focus in its corner.
    func updateCornerControlsAfterLiveMove() {
        guard let expandButton = self.expandButton else {
            return
        }
        let inputHasText = !(self.richTextInputNode?.inputContentIsEmptyWhitespaceTrimmed ?? true)
        let isDictating = self.dictationStorage?.isDictating ?? false
        let cornerAlpha: CGFloat = (inputHasText && !isDictating) ? self.heightDependentExpandButtonAlpha : 0.0
        guard cornerAlpha > 0.0, expandButton.icon.alpha == 0.0 else {
            return
        }
        let transition: ContainedViewLayoutTransition = .animated(duration: 0.22, curve: .easeInOut)
        chatInputDictationAnimateBlur(layer: expandButton.icon.layer, from: 6.0, to: 0.0, duration: 0.26)
        expandButton.icon.layer.animateScale(from: 0.7, to: 1.0, duration: 0.3)
        ComponentTransition(transition).setAlpha(view: expandButton.button, alpha: cornerAlpha)
        ComponentTransition(transition).setAlpha(view: expandButton.icon, alpha: cornerAlpha)
    }

    /// An accessory button that kept its icon on its way out of sight takes its item's once it is gone (while it stays
    /// out of sight; shown again, the layout gives it its item anyway).
    private func updateAccessoryIconOnceHidden(_ button: AccessoryItemIconButton, attempt: Int) {
        Queue.mainQueue().after(0.35, { [weak self, weak button] in
            guard let self, let button, button.alpha == 0.0, let current = self.accessoryItemButtons.first(where: { $0.1 === button }) else {
                return
            }
            if (button.layer.presentation()?.opacity ?? 0.0) > 0.01 {
                if attempt < 6 {
                    self.updateAccessoryIconOnceHidden(button, attempt: attempt + 1)
                }
                return
            }
            button.updateLayout(item: current.0, size: button.bounds.size)
        })
    }

    private func textFieldMaxHeight(_ maxHeight: CGFloat, metrics: LayoutMetrics, bottomInset: CGFloat) -> CGFloat {
        let textFieldInsets = self.textFieldInsets(metrics: metrics, bottomInset: bottomInset)
        return max(33.0, maxHeight - (textFieldInsets.top + textFieldInsets.bottom + self.textInputViewInternalInsets.top + self.textInputViewInternalInsets.bottom))
    }
    
    private func calculateTextFieldMetrics(width: CGFloat, sendActionControlsWidth: CGFloat, maxHeight: CGFloat, metrics: LayoutMetrics, bottomInset: CGFloat, interfaceState: ChatPresentationInterfaceState) -> (accessoryButtonsWidth: CGFloat, textFieldHeight: CGFloat, isOverflow: Bool) {
        let maxHeight = max(maxHeight, 40.0)
        
        let textFieldInsets = self.textFieldInsets(metrics: metrics, bottomInset: bottomInset)
        let fieldMaxHeight = self.textFieldMaxHeight(maxHeight, metrics: metrics, bottomInset: bottomInset)
        
        var accessoryButtonsWidth: CGFloat = 0.0
        var firstButton = true
        for (item, button) in self.accessoryItemButtons {
            if firstButton {
                firstButton = false
                accessoryButtonsWidth += self.accessoryButtonInset
            } else {
                accessoryButtonsWidth += self.accessoryButtonSpacing
            }
            accessoryButtonsWidth += button.buttonWidth
            switch item {
            case .input:
                accessoryButtonsWidth -= 2.0
            default:
                break
            }
        }
        var textFieldMinHeight: CGFloat = 35.0
        var textInputViewRealInsets = UIEdgeInsets()
        if let presentationInterfaceState = self.presentationInterfaceState {
            textFieldMinHeight = calclulateTextFieldMinHeight(presentationInterfaceState, metrics: metrics)
        }
        
        if let presentationInterfaceState = self.presentationInterfaceState {
            if self.isAgentLayout {
                textInputViewRealInsets = calculateTextFieldRealInsets(presentationInterfaceState: presentationInterfaceState, accessoryButtonsWidth: 0.0, actionControlsWidth: self.agentTextRightReserve)
            } else {
                textInputViewRealInsets = calculateTextFieldRealInsets(presentationInterfaceState: presentationInterfaceState, accessoryButtonsWidth: accessoryButtonsWidth, actionControlsWidth: sendActionControlsWidth)
            }
        }
        
        var hasSendAsButton = false
        if let sendAsPeers = interfaceState.sendAsPeers, !sendAsPeers.isEmpty && interfaceState.editMessageState == nil {
            hasSendAsButton = true
        }
        
        var actualTextInputViewInternalInsets = self.textInputViewInternalInsets
        if self.isAgentLayout {
            actualTextInputViewInternalInsets.left += self.isAgentCollapsed ? self.agentCollapsedTextLeftOffset : self.agentTextLeftOffset
        }
        if hasSendAsButton {
            actualTextInputViewInternalInsets.left += 31.0
        }
        
        var textFieldHeight: CGFloat
        var isOverflow = false
        if let richTextInputNode = self.richTextInputNode {
            let maxTextWidth = width - textFieldInsets.left - textFieldInsets.right - actualTextInputViewInternalInsets.left - actualTextInputViewInternalInsets.right
            var isSupportTemplatesButtonStacked = false
            var unstackedTextHeight: CGFloat = 0.0
            if let presentationInterfaceState = self.presentationInterfaceState, let index = self.accessoryItemButtons.firstIndex(where: { $0.0.key == .supportTemplates }), index + 1 < self.accessoryItemButtons.count {
                let stackedWidth = accessoryButtonsWidth - self.accessoryItemButtons[index].1.buttonWidth - self.accessoryButtonSpacing
                let stackedInsets = calculateTextFieldRealInsets(presentationInterfaceState: presentationInterfaceState, accessoryButtonsWidth: stackedWidth, actionControlsWidth: sendActionControlsWidth)
                unstackedTextHeight = ceil(richTextInputNode.textHeightForWidth(maxTextWidth, rightInset: textInputViewRealInsets.right))
                if unstackedTextHeight >= textFieldMinHeight + 10.0 {
                    isSupportTemplatesButtonStacked = true
                    accessoryButtonsWidth = stackedWidth
                    textInputViewRealInsets = stackedInsets
                }
            }
            self.supportTemplatesButtonIsStacked = isSupportTemplatesButtonStacked
            let measuredHeight = richTextInputNode.textHeightForWidth(maxTextWidth, rightInset: textInputViewRealInsets.right)
            
            var unboundTextFieldHeight = max(textFieldMinHeight, ceil(measuredHeight))
            if isSupportTemplatesButtonStacked && unboundTextFieldHeight < textFieldMinHeight + 10.0 {
                unboundTextFieldHeight = unstackedTextHeight
            }
            
            let maxNumberOfLines = max(1, min(12, (Int(fieldMaxHeight - 11.0) - 33) / 22))
            
            let updatedMaxHeight = (CGFloat(maxNumberOfLines) * (22.0 + 2.0) + 10.0)
            
            textFieldHeight = max(textFieldMinHeight, unboundTextFieldHeight)
            if let floor = self.dictationStorage?.textFieldHeightFloor {
                // Dictation is typing a new text in: the field keeps its height until the text needs more.
                textFieldHeight = max(textFieldHeight, floor)
            }
            isOverflow = textFieldHeight > updatedMaxHeight
            textFieldHeight = min(textFieldHeight, updatedMaxHeight)
        } else {
            textFieldHeight = textFieldMinHeight
        }
        
        return (accessoryButtonsWidth, textFieldHeight, isOverflow)
    }
    
    private func textFieldInsets(metrics: LayoutMetrics, bottomInset: CGFloat) -> UIEdgeInsets {
        var insets = UIEdgeInsets(top: 0.0, left: 8.0, bottom: 0.0, right: 8.0)
        if self.isAgentLayout {
            return insets
        }
        if let customLeftAction = self.customLeftAction, case let .toggleExpanded(isVisible, _, _) = customLeftAction, !isVisible {
        } else if let customLeftAction = self.customLeftAction, case .empty = customLeftAction {
        } else {
            insets.left += 40.0 + 6.0
        }
        if let customSecondaryLeftAction = self.customSecondaryLeftAction {
            if case let .settings(isVisible, _) = customSecondaryLeftAction, !isVisible {
            } else {
                insets.left += 40.0 + 6.0
            }
        }
        return insets
    }
    
    private func panelHeight(textFieldHeight: CGFloat, metrics: LayoutMetrics, bottomInset: CGFloat) -> CGFloat {
        let textFieldInsets = self.textFieldInsets(metrics: metrics, bottomInset: bottomInset)
        let result = textFieldHeight + textFieldInsets.top + textFieldInsets.bottom + self.textInputViewInternalInsets.top + self.textInputViewInternalInsets.bottom
        return result
    }
    
    override public func minimalHeight(interfaceState: ChatPresentationInterfaceState, metrics: LayoutMetrics) -> CGFloat {
        let textFieldMinHeight = calclulateTextFieldMinHeight(interfaceState, metrics: metrics)
        var minimalHeight: CGFloat = 14.0 + textFieldMinHeight
        // Collapsed, the agent composer is the regular one's size and stands as high.
        if self.resolveIsAgentLayout(interfaceState) && !self.resolveIsAgentCollapsed(interfaceState) {
            minimalHeight += self.agentContainerExtraBottomInset
            // While a voice or video message records the row is gone, so the panel is as tall as the regular one.
            if interfaceState.inputTextPanelState.mediaRecordingState == nil {
                minimalHeight += self.agentToolbarHeight - self.agentToolbarOverlap
            }
        }
        return minimalHeight
    }

    private func animateBotButtonInFromMenu(transition: ContainedViewLayoutTransition) {
        guard !self.animatingTransition else {
            return
        }
        guard let menuIconSnapshotView = self.menuButtonIconNode.view.snapshotView(afterScreenUpdates: false), let menuTextSnapshotView = self.menuButtonTextNode.view.snapshotView(afterScreenUpdates: false) else {
            self.startButton.highlightEnabled = true
            self.menuButton.isHidden = true
            return
        }
        if transition.isAnimated {
            self.animatingTransition = true
            self.startButton.highlightEnabled = false
        }
                
        self.menuButton.isHidden = true
        
        // The reverse of `animateBotButtonOutToMenu`: every layer drawing the button's shape starts at the menu button's
        // capsule and follows the frame to Start's on the same timing, and the button clips to that capsule meanwhile
        // (the glass chrome keeps its width, see `updateShape`). Animating the background alone left the chrome,
        // shimmer and border at Start's size from the first frame.
        let targetButtonSize = self.startButton.frame.size
        let targetButtonCornerRadius = self.startButton.buttonCornerRadius
        let sourceCornerRadius = self.menuButton.frame.height * 0.5
        self.startButton.updateShape(size: self.menuButton.frame.size, cornerRadius: sourceCornerRadius, transition: .immediate)
        self.startButton.updateShape(size: targetButtonSize, cornerRadius: targetButtonCornerRadius, transition: transition)
        self.startButton.clipsToBounds = true
        self.startButton.cornerRadius = sourceCornerRadius
        transition.updateCornerRadius(node: self.startButton, cornerRadius: targetButtonCornerRadius, completion: { [weak self] finished in
            // Interrupted by a morph back into the menu button, which takes the clipping over and ends it.
            guard let self, finished else {
                return
            }
            self.startButton.clipsToBounds = false
            self.startButton.cornerRadius = 0.0
        })
        transition.animateFrame(layer: self.startButton.layer, from: self.menuButton.frame)
        transition.animatePosition(node: self.startButton.titleNode, from: CGPoint(x: self.menuButton.frame.width / 2.0, y: self.menuButton.frame.height / 2.0))
        
        transition.animateTransformScale(node: self.startButton.titleNode, from: 0.4)
        self.startButton.titleNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        
        let menuContentDelta = (self.startButton.frame.width - self.menuButton.frame.width) / 2.0
        menuIconSnapshotView.frame = self.menuButtonIconNode.frame.offsetBy(dx: self.menuButton.frame.minX, dy: self.menuButton.frame.minY)
        self.glassBackgroundContainer.contentView.addSubview(menuIconSnapshotView)
        menuIconSnapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak menuIconSnapshotView] _ in
            menuIconSnapshotView?.removeFromSuperview()
        })
        transition.updatePosition(layer: menuIconSnapshotView.layer, position: CGPoint(x: menuIconSnapshotView.center.x + menuContentDelta, y: self.startButton.position.y))
        
        menuTextSnapshotView.frame = self.menuButtonTextNode.frame.offsetBy(dx: self.menuButton.frame.minX + 19.0, dy: self.menuButton.frame.minY)
        self.glassBackgroundContainer.contentView.addSubview(menuTextSnapshotView)
        menuTextSnapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak menuTextSnapshotView, weak self] _ in
            menuTextSnapshotView?.removeFromSuperview()
            self?.animatingTransition = false
            self?.startButton.highlightEnabled = true
        })
        transition.updatePosition(layer: menuTextSnapshotView.layer, position: CGPoint(x: menuTextSnapshotView.center.x + menuContentDelta, y: self.startButton.position.y))
    }
    
    func animateBotButtonOutToMenu(transition: ContainedViewLayoutTransition) {
        guard !self.animatingTransition else {
            return
        }
        
        guard let menuIconSnapshotView = self.menuButtonIconNode.view.snapshotView(afterScreenUpdates: false), let menuTextSnapshotView = self.menuButtonTextNode.view.snapshotView(afterScreenUpdates: false) else {
            self.startButton.highlightEnabled = true
            self.menuButton.isHidden = false
            return
        }
        
        if transition.isAnimated {
            self.animatingTransition = true
            self.isMorphingStartIntoMenu = true
            self.startButton.highlightEnabled = false
            // It lies over the menu button until it has faded out: taps must reach the menu button, not send /start again.
            self.startButton.isUserInteractionEnabled = false
        }
        
        let sourceButtonFrame = self.startButton.frame
        transition.updateFrame(node: self.startButton, frame: self.menuButton.frame)
        let sourceButtonTextPosition = self.startButton.titleNode.position
        transition.updatePosition(node: self.startButton.titleNode, position: CGPoint(x: self.menuButton.frame.width / 2.0, y: self.menuButton.frame.height / 2.0))
        
        let sourceButtonCornerRadius = self.startButton.buttonCornerRadius
        // The menu button draws a capsule (`menuButtonBackgroundView`), rounder than its node's clipping radius.
        let targetCornerRadius = self.menuButton.frame.height * 0.5
        // Every layer drawing the button's shape follows the frame on the same timing, its corner radius going from
        // Start's to the menu button's: the shape stays one capsule throughout, with no layer keeping its own corner.
        self.startButton.updateShape(size: self.menuButton.frame.size, cornerRadius: targetCornerRadius, transition: transition)
        // The glass chrome keeps its width (see `updateShape`): clip the button to the same capsule.
        self.startButton.clipsToBounds = true
        self.startButton.cornerRadius = sourceButtonCornerRadius
        transition.updateCornerRadius(node: self.startButton, cornerRadius: targetCornerRadius)
        transition.animateTransformScale(layer: self.startButton.titleNode.layer, from: CGPoint(x: 1.0, y: 1.0), to: CGPoint(x: 0.4, y: 0.4))
        if transition.isAnimated {
            // Not without an animation: the completion below has already run then, and this fade, held at its end,
            // would leave the title invisible.
            Queue.mainQueue().justDispatch {
                self.startButton.titleNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
            }
        }
        
        let menuContentDelta = (sourceButtonFrame.width - self.menuButton.frame.width) / 2.0
        var menuIconSnapshotViewFrame = self.menuButtonIconNode.frame.offsetBy(dx: self.menuButton.frame.minX + menuContentDelta, dy: self.menuButton.frame.minY)
        menuIconSnapshotViewFrame.origin.y = self.startButton.position.y - menuIconSnapshotViewFrame.height / 2.0
        menuIconSnapshotView.frame = menuIconSnapshotViewFrame
        self.glassBackgroundContainer.contentView.addSubview(menuIconSnapshotView)
        menuIconSnapshotView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        transition.updatePosition(layer: menuIconSnapshotView.layer, position: CGPoint(x: menuIconSnapshotView.center.x - menuContentDelta, y: self.menuButton.position.y))
        
        var menuTextSnapshotViewFrame = self.menuButtonTextNode.frame.offsetBy(dx: self.menuButton.frame.minX + 19.0 + menuContentDelta, dy: self.menuButton.frame.minY)
        menuTextSnapshotViewFrame.origin.y = self.startButton.position.y - menuTextSnapshotViewFrame.height / 2.0
        menuTextSnapshotView.frame = menuTextSnapshotViewFrame
        self.glassBackgroundContainer.contentView.addSubview(menuTextSnapshotView)
        menuTextSnapshotView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        transition.updatePosition(layer: menuTextSnapshotView.layer, position: CGPoint(x: menuTextSnapshotView.center.x - menuContentDelta, y: self.menuButton.position.y), completion: { [weak self, weak menuIconSnapshotView, weak menuTextSnapshotView] _ in
            guard let self else {
                return
            }
            let completion: () -> Void = {
                self.animatingTransition = false
                self.isMorphingStartIntoMenu = false
                
                menuIconSnapshotView?.removeFromSuperview()
                menuTextSnapshotView?.removeFromSuperview()
                
                self.startButton.isHidden = true
                self.startButton.layer.removeAnimation(forKey: "opacity")
                self.startButton.frame = sourceButtonFrame
                self.startButton.updateShape(size: sourceButtonFrame.size, cornerRadius: sourceButtonCornerRadius, transition: .immediate)
                self.startButton.titleNode.position = sourceButtonTextPosition
                self.startButton.titleNode.layer.removeAllAnimations()
                self.startButton.clipsToBounds = false
                self.startButton.cornerRadius = 0.0
                self.startButton.highlightEnabled = true
                self.startButton.isUserInteractionEnabled = true
                
                // The bot asked for Start again while it morphed (blocked, then restarted): it morphs back out of the
                // menu button to where the latest layout put it, instead of staying hidden until some later layout.
                if self.wantsBotStartButton {
                    let frame = self.startButtonLayoutFrame ?? sourceButtonFrame
                    let _ = self.startButton.updateLayout(width: frame.width, transition: .immediate)
                    self.startButton.frame = frame
                    self.startButton.updateShape(size: frame.size, cornerRadius: sourceButtonCornerRadius, transition: .immediate)
                    self.startButton.isHidden = false
                    self.animateBotButtonInFromMenu(transition: transition.isAnimated ? .animated(duration: 0.4, curve: .spring) : .immediate)
                }
            }
            
            // The morphed button is solid, the menu button glass: reveal the menu button underneath by fading the
            // morphed button out instead of swapping them in one frame. The snapshots carry the title until then.
            // Not when Start is wanted again by now: it morphs straight back out of the menu button (below).
            self.menuButton.isHidden = false
            if transition.isAnimated && !self.wantsBotStartButton {
                self.startButton.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                    completion()
                })
            } else {
                completion()
            }
        })
    }
    
    private var absoluteRect: (CGRect, CGSize)?
    override public func updateAbsoluteRect(_ rect: CGRect, within containerSize: CGSize, transition: ContainedViewLayoutTransition) {
        self.absoluteRect = (rect, containerSize)

        if !self.sendActionButtons.frame.width.isZero {
            let sendActionButtonsFrame = self.view.convert(self.sendActionButtons.frame, from: self.sendActionButtons.view.superview)
            self.sendActionButtons.updateAbsoluteRect(CGRect(origin: rect.origin.offsetBy(dx: sendActionButtonsFrame.minX, dy: sendActionButtonsFrame.minY), size: sendActionButtonsFrame.size), within: containerSize, transition: transition)
        }
        
        let absoluteFrame = self.startButton.view.convert(self.startButton.bounds, to: nil)
        let location = CGRect(origin: CGPoint(x: absoluteFrame.midX, y: absoluteFrame.minY - 1.0), size: CGSize())
            
        if let tooltipController = self.tooltipController, self.view.window != nil {
            tooltipController.location = .point(location, .bottom)
        }
    }
    
    /// Follows the chat's "Always use in this chat" AI parameters (the AI Editor's switch, kept on the server as the
    /// chat's `AiComposeChatStyle` and synced through drafts): with them, a send rewrites
    /// the message first. The dictation controller does that; it is made only once a chat has them.
    private func updateAlwaysAI(peerId: EnginePeer.Id?) {
        if self.alwaysAIPeerId == peerId {
            return
        }
        self.alwaysAIPeerId = peerId
        guard let peerId, let context = self.context else {
            self.alwaysAIDisposable.set(nil)
            self.dictationStorage?.alwaysAISettingsUpdated(nil, isInitial: true)
            return
        }
        // The first value is what the chat had when it opened; later ones are changes made while it is open.
        var isInitial = true
        self.alwaysAIDisposable.set((context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.AiComposeStyle(id: peerId)
        )
        |> map { style -> TextProcessingAlwaysUseSettings? in
            return style.flatMap(TextProcessingAlwaysUseSettings.init(chatStyle:))
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] settings in
            guard let self else {
                return
            }
            if settings != nil || self.dictationStorage != nil {
                self.dictation.alwaysAISettingsUpdated(settings, isInitial: isInitial)
            }
            isInitial = false
        }))
    }
    
    public func requestLayout(transition: ContainedViewLayoutTransition = .immediate) {
        if self.isUpdating {
            return
        }
        guard let presentationInterfaceState = self.presentationInterfaceState, let (width, leftInset, rightInset, bottomInset, additionalSideInsets, maxHeight, maxOverlayHeight, metrics, isSecondary, isMediaInputExpanded, deviceMetrics) = self.validLayout else {
            return
        }
        let _ = self.updateLayout(width: width, leftInset: leftInset, rightInset: rightInset, bottomInset: bottomInset, additionalSideInsets: additionalSideInsets, maxHeight: maxHeight, maxOverlayHeight: maxOverlayHeight, isSecondary: isSecondary, transition: transition, interfaceState: presentationInterfaceState, metrics: metrics, deviceMetrics: deviceMetrics, isMediaInputExpanded: isMediaInputExpanded)
    }
    
    override public func updateLayout(
        width: CGFloat,
        leftInset: CGFloat,
        rightInset: CGFloat,
        bottomInset: CGFloat,
        additionalSideInsets: UIEdgeInsets,
        maxHeight: CGFloat,
        maxOverlayHeight: CGFloat,
        isSecondary: Bool,
        transition: ContainedViewLayoutTransition,
        interfaceState: ChatPresentationInterfaceState,
        metrics: LayoutMetrics,
        deviceMetrics: DeviceMetrics,
        isMediaInputExpanded: Bool
    ) -> CGFloat {
        self.isUpdating = true
        defer {
            self.isUpdating = false
        }
        
        let isFirstTime = self.validLayout == nil
        
        let isAgentLayout = self.resolveIsAgentLayout(interfaceState)
        self.isAgentLayout = isAgentLayout
        let isAgentCollapsed = self.resolveIsAgentCollapsed(interfaceState)
        self.isAgentCollapsed = isAgentCollapsed
        self.updateAgentSettings(isAgentLayout: isAgentLayout)
        
        let previousAdditionalSideInsets = self.validLayout?.4
        self.validLayout = (width, leftInset, rightInset, bottomInset, additionalSideInsets, maxHeight, maxOverlayHeight, metrics, isSecondary, isMediaInputExpanded, deviceMetrics)
        
        let defaultGlassTintColor: GlassBackgroundView.TintColor
        let defaultGlassTintWithInnerColor: GlassBackgroundView.TintColor
        if case .clear = interfaceState.preferredGlassType {
            defaultGlassTintColor = .init(kind: .clear)
            defaultGlassTintWithInnerColor = .init(kind: .clear, innerColor: interfaceState.theme.list.itemCheckColors.fillColor)
        } else {
            defaultGlassTintColor = .init(kind: .panel)
            defaultGlassTintWithInnerColor = .init(kind: .panel, innerColor: interfaceState.theme.list.itemCheckColors.fillColor)
        }
        
        var leftInset = leftInset
        var rightInset = rightInset
        
        let compactBottomSideInset = self.compactBottomSideInset(bottomInset: bottomInset, deviceMetrics: deviceMetrics)
        leftInset += compactBottomSideInset
        rightInset += compactBottomSideInset
        
        let placeholderColor: UIColor = interfaceState.theme.chat.inputPanel.inputPlaceholderColor
        
        self.sendActionButtons.customSendColor = self.customSendColor
        self.sendActionButtons.isSendDisabled = self.customSendIsDisabled
    
        var transition = transition
        var additionalOffset: CGFloat = 0.0
        if let previousAdditionalSideInsets = previousAdditionalSideInsets, previousAdditionalSideInsets.right != additionalSideInsets.right {
            additionalOffset = (previousAdditionalSideInsets.right - additionalSideInsets.right) / 3.0
            
            if case .animated = transition {
                transition = .animated(duration: 0.2, curve: .easeInOut)
            }
        }
        
        let previousContextPanel = self.contextPanel
        
        var accessoryPanel: AnyComponentWithIdentity<ChatInputAccessoryPanelEnvironment>?
        var contextPanelNode: ChatInputContextPanelNode?
        if let context = self.context {
            let accessoryPanelCandidates = self.textInputAccessoryPanel?(
                context,
                interfaceState,
                self.chatControllerInteraction,
                self.interfaceInteraction
            )
            if let key = self.accessoryPanelStack.update(availableKeys: accessoryPanelCandidates?.map(\.key)) {
                accessoryPanel = accessoryPanelCandidates?.first(where: { $0.key == key })?.panel
            }
            contextPanelNode = self.textInputContextPanel?(
                context,
                interfaceState,
                self.chatControllerInteraction,
                self.interfaceInteraction,
                self.contextPanel?.panel
            )
        }
        
        var wasEditingMedia = false
        var hadMediaDraft = false
        if let interfaceState = self.presentationInterfaceState {
            if let editMessageState = interfaceState.editMessageState {
                if case let .media(value) = editMessageState.content {
                    wasEditingMedia = !value.isEmpty
                }
            }
            hadMediaDraft = interfaceState.interfaceState.mediaDraftState != nil
        }
                
        var isMediaEnabled = true
        var isEditingMedia = false
        var hasMediaDraft = false
        if let editMessageState = interfaceState.editMessageState {
            if case let .media(value) = editMessageState.content {
                isEditingMedia = !value.isEmpty
                isMediaEnabled = !value.isEmpty
                
                if interfaceState.interfaceState.postSuggestionState != nil {
                    if value.contains(.file) {
                        isEditingMedia = false
                        isMediaEnabled = false
                    }
                }
            } else {
                isMediaEnabled = true
            }
        }
        hasMediaDraft = interfaceState.interfaceState.mediaDraftState != nil
        
        let hasForward = interfaceState.interfaceState.forwardMessageIds != nil
        
        var isRecording = false
        if let _ = interfaceState.inputTextPanelState.mediaRecordingState {
            isRecording = true
        }
        
        var isScheduledMessages = false
        if case .scheduledMessages = interfaceState.subject {
            isScheduledMessages = true
        }
        
        var isSlowmodeActive = false
        if interfaceState.slowmodeState != nil && !isScheduledMessages {
            isSlowmodeActive = true
            if !isEditingMedia {
                isMediaEnabled = false
            }
        }
        
        var displayMediaButton = true
        if case let .customChatContents(customChatContents) = interfaceState.subject {
            switch customChatContents.kind {
            case .hashTagSearch:
                break
            case .quickReplyMessageInput, .welcomeMessages:
                break
            case .businessLinkSetup:
                displayMediaButton = false
            }
        }
        
        let attachmentButtonAlpha: CGFloat
        if displayMediaButton {
            attachmentButtonAlpha = isMediaEnabled ? 1.0 : 0.4
        } else {
            attachmentButtonAlpha = 0.0
        }
        
        transition.updateAlpha(layer: self.attachmentButtonBackground.layer, alpha: attachmentButtonAlpha)
        self.attachmentButton.isEnabled = isMediaEnabled && !isRecording
        self.attachmentButton.accessibilityTraits = (!isSlowmodeActive || isMediaEnabled) ? [.button] : [.button, .notEnabled]
        // With a recorded voice message under preview the button shows a trash can and deletes the recording.
        if self.customLeftAction == nil && interfaceState.interfaceState.mediaDraftState != nil {
            self.attachmentButton.accessibilityLabel = interfaceState.strings.VoiceOver_MessageContextDelete
        } else {
            self.attachmentButton.accessibilityLabel = interfaceState.strings.VoiceOver_AttachMedia
        }
        self.attachmentButtonDisabledNode.isHidden = !isSlowmodeActive || isMediaEnabled
        
        let canBypassRestrictions = canBypassRestrictions(chatPresentationInterfaceState: interfaceState)
        
        var sendingTextDisabled = false
        if interfaceState.interfaceState.editMessage == nil {
            if let peer = interfaceState.renderedPeer?.peer {
                if let channel = peer as? TelegramChannel, channel.hasBannedPermission(.banSendText, ignoreDefault: canBypassRestrictions) != nil {
                    sendingTextDisabled = true
                } else if let group = peer as? TelegramGroup, group.hasBannedPermission(.banSendText) {
                    sendingTextDisabled = true
                }
            }
        }
        if self.customIsDisabled {
            sendingTextDisabled = true
        }
        self.sendingTextDisabled = sendingTextDisabled
        
        self.richTextInputNode?.inputIsUserInteractionEnabled = !sendingTextDisabled
        self.updateTextInputTapRecognizer()
        
        let displayBotStartButton = chatDisplaysBotStartButton(interfaceState)
        
        let inputHasActualText = !isRecording && !(self.richTextInputNode?.inputContentIsEmpty ?? true)
        // While dictating the field is a text field with its send button, before any word has come in too.
        let isDictating = self.dictationStorage?.isDictating ?? false
        let inputHasText = !isRecording && (inputHasActualText || isDictating)
        
        // A drag from the microphone up and to the left turns a voice recording into dictation.
        let couldDictate = !sendingTextDisabled && self.dictation.canDictate(interfaceState: interfaceState)
        let canDictate = couldDictate && ChatInputDictationModels.isAvailable
        self.dictationStorage?.chatLocationUpdated(interfaceState.chatLocation)
        if canDictate {
            if self.mediaActionButtons.micButton.dictate == nil {
                self.mediaActionButtons.micButton.dictate = { [weak self] in
                    return self?.dictation.dictateRequested() ?? false
                }
            }
        } else {
            self.mediaActionButtons.micButton.dictate = nil
        }
        // Once a recording is locked its words are written out live over the chat (the drag-to-dictate target is off,
        // `ChatTextInputMediaRecordingButton.offersDictationDrag`), so a target would not stay.
        self.mediaActionButtons.micButton.transcribesWhenLocked = canDictate
        if case let .audio(recorder, isLocked) = interfaceState.inputTextPanelState.mediaRecordingState {
            if couldDictate {
                self.dictation.prepareLanguageModel(recorder: recorder)
            }
            self.dictation.recordingUpdated(recorder: recorder, isLocked: isLocked, canDictate: canDictate)
        } else {
            self.dictationStorage?.recordingUpdated(recorder: nil, isLocked: false, canDictate: false)
        }
        // After the recording: a recording resumed from a voice draft is told from a new one by the draft it had.
        var voiceDraftTrimRange: Range<Double>?
        var voiceDraftDuration: Double?
        if case let .audio(audio) = interfaceState.interfaceState.mediaDraftState {
            voiceDraftTrimRange = audio.trimRange
            voiceDraftDuration = audio.duration
        }
        self.dictationStorage?.voiceDraftUpdated(hasDraft: interfaceState.interfaceState.mediaDraftState != nil, trimRange: voiceDraftTrimRange, duration: voiceDraftDuration)
        
        var hasMenuButton = false
        var menuButtonExpanded = false
        
        var shouldDisplayMenuButton = false
        if interfaceState.hasBotCommands {
            shouldDisplayMenuButton = true
        } else if case .webView = interfaceState.botMenuButton {
            shouldDisplayMenuButton = true
        }
        
        var displaySendAsAvatarButton = false
        let mediaRecordingState = interfaceState.inputTextPanelState.mediaRecordingState
        if let sendAsPeers = interfaceState.sendAsPeers, !sendAsPeers.isEmpty && interfaceState.editMessageState == nil {
            menuButtonExpanded = false
            displaySendAsAvatarButton = true
            
            var currentPeer = sendAsPeers.first(where: { $0.peer.id == interfaceState.currentSendAsPeerId})?.peer
            if currentPeer == nil {
                currentPeer = sendAsPeers.first?.peer
            }
            if let context = self.context, let peer = currentPeer {
                self.sendAsAvatarNode.setPeer(context: context, theme: interfaceState.theme, peer: peer, emptyColor: interfaceState.theme.list.mediaPlaceholderColor)
            }
        } else if let peer = interfaceState.renderedPeer?.peer as? TelegramUser, let _ = peer.botInfo, shouldDisplayMenuButton && interfaceState.editMessageState == nil {
            hasMenuButton = true
            
            if !inputHasText {
                switch interfaceState.inputMode {
                case .none, .inputButtons:
                    menuButtonExpanded = true
                default:
                    break
                }
            }
        }
        if mediaRecordingState != nil || interfaceState.interfaceState.mediaDraftState != nil {
            hasMenuButton = false
        }
        if isAgentLayout {
            hasMenuButton = false
            displaySendAsAvatarButton = false
        }
        
        // While the Start button morphs into the menu button (`animateBotButtonOutToMenu`), its frame belongs to that
        // animation: any layout in the meantime (the chat updates as /start is sent) would stretch it back into a
        // full-width bar holding the menu button's title until the morph completes, and one asking for Start again
        // would show that bar for a moment as the morph ends. Such a layout only records where Start belongs; the
        // morph's completion applies it.
        let buttonInset: CGFloat = max(leftInset, 16.0)
        let maximumButtonWidth: CGFloat = min(430.0, width)
        let startButtonWidth = maximumButtonWidth - buttonInset * 2.0
        let startButtonMinX = leftInset + floor((width - leftInset - rightInset - startButtonWidth) / 2.0)
        if !self.isMorphingStartIntoMenu {
            let buttonHeight = self.startButton.updateLayout(width: startButtonWidth, transition: transition)
            let startButtonFrame = CGRect(origin: CGPoint(x: startButtonMinX, y: 6.0), size: CGSize(width: startButtonWidth, height: buttonHeight))
            self.startButton.frame = startButtonFrame
            self.startButtonLayoutFrame = startButtonFrame
        } else if let startButtonLayoutFrame = self.startButtonLayoutFrame {
            self.startButtonLayoutFrame = CGRect(origin: CGPoint(x: startButtonMinX, y: 6.0), size: CGSize(width: startButtonWidth, height: startButtonLayoutFrame.height))
        }
        self.wantsBotStartButton = displayBotStartButton
        
        var hideOffset: CGPoint = .zero
        if displayBotStartButton {
            if hasMenuButton {
                hideOffset = CGPoint(x: width, y: 0.0)
            } else {
                hideOffset = CGPoint(x: 0.0, y: 80.0 + 60.0)
            }
            if self.startButton.isHidden {
                self.startButton.isHidden = false
                if hasMenuButton {
                    self.animateBotButtonInFromMenu(transition: transition)
                } else {
                    transition.animatePosition(layer: self.startButton.layer, from: CGPoint(x: 0.0, y: 80.0), to: CGPoint(), additive: true)
                }
                if let context = self.context {
                    let location = self.startButtonTooltipLocation()
                    
                    if let tooltipController = self.tooltipController {
                        if self.view.window != nil {
                            tooltipController.location = .point(location, .bottom)
                        }
                    } else {
                        let controller = TooltipScreen(account: context.account, sharedContext: context.sharedContext, text: .plain(text: interfaceState.strings.Bot_TapToUse), icon: .downArrows, location: .point(location, .bottom), displayDuration: .infinite, shouldDismissOnTouch: { _, _ in
                            return .ignore
                        })
                        controller.alwaysVisible = true
                        self.tooltipController = controller
                        
                        let delay: Double
                        if case .regular = metrics.widthClass {
                            delay = 0.1
                        } else {
                            delay = 0.35
                        }
                        Queue.mainQueue().after(delay, { [weak self, weak tooltipController] in
                            guard let self, let tooltipController, self.tooltipController === tooltipController else {
                                return
                            }
                            controller.location = .point(self.startButtonTooltipLocation(), .bottom)
                            self.interfaceInteraction?.presentControllerInCurrent(controller, nil)
                        })
                    }
                }
            } else {
                if hasMenuButton && !self.animatingTransition {
                    self.menuButton.isHidden = true
                }
            }
        } else if !self.startButton.isHidden {
            if hasMenuButton {
                self.animateBotButtonOutToMenu(transition: transition)
            } else {
                transition.animatePosition(node: self.startButton, to: CGPoint(x: 0.0, y: 80.0), removeOnCompletion: false, additive: true, completion: { _ in
                    self.startButton.isHidden = true
                    self.startButton.layer.removeAllAnimations()
                })
            }
            
            if let tooltipController = self.tooltipController {
                self.tooltipController = nil
                tooltipController.dismiss()
            }
        }
        
        var updatedPlaceholder: String?
        var placeholderHasStar = false
        
        let themeUpdated = self.presentationInterfaceState?.theme !== interfaceState.theme
        // Text Size changes the placeholder font and the live text's decoration; neither is theme-keyed.
        // False on the first layout (no previous state): the placeholder is built by `initializedPlaceholder`
        // and the text decorated by the theme block below, so this must not decorate a second time.
        let fontSizeUpdated = self.presentationInterfaceState.map { $0.fontSize != interfaceState.fontSize } ?? false
        
        var buttonTitleUpdated = false
        var menuTextSize = self.menuButtonTextNode.frame.size
        if self.presentationInterfaceState != interfaceState || isFirstTime {
            let previousState = self.presentationInterfaceState
            self.presentationInterfaceState = interfaceState
            
            if case .webView = interfaceState.botMenuButton, self.menuButtonIconNode.iconState == .menu {
                self.menuButtonIconNode.enqueueState(.app, animated: false)
            } else if case .commands = interfaceState.botMenuButton, self.menuButtonIconNode.iconState == .app {
                self.menuButtonIconNode.enqueueState(.menu, animated: false)
            }
            if themeUpdated || isFirstTime {
                self.menuButtonIconNode.customColor = interfaceState.theme.chat.inputPanel.actionControlForegroundColor
                self.startButton.updateTheme(SolidRoundedButtonTheme(theme: interfaceState.theme))
                
                self.sendAsCloseIconView.image = generateImage(CGSize(width: 34.0, height: 34.0), rotatedContext: { size, context in
                    context.clear(CGRect(origin: CGPoint(), size: size))
                    context.setFillColor(interfaceState.theme.list.itemCheckColors.fillColor.cgColor)
                    context.fillEllipse(in: CGRect(origin: CGPoint(), size: size))
                    
                    context.setStrokeColor(interfaceState.theme.list.itemCheckColors.foregroundColor.cgColor)
                    context.setLineWidth(1.66)
                    context.setLineCap(.round)
                    context.move(to: CGPoint(x: 11.0, y: 11.0))
                    context.addLine(to: CGPoint(x: size.width - 11.0, y: size.height - 11.0))
                    context.move(to: CGPoint(x: size.width - 11.0, y: 11.0))
                    context.addLine(to: CGPoint(x: 11.0, y: size.height - 11.0))
                    context.strokePath()
                })
            }
            if case .webView = interfaceState.botMenuButton, let previousShowWebView = previousState?.showWebView, previousShowWebView != interfaceState.showWebView {
                if interfaceState.showWebView {
//                    self.menuButtonIconNode.enqueueState(.close, animated: true)
                } else {
                    self.menuButtonIconNode.enqueueState(.app, animated: true)
                }
            } else if let previousShowCommands = previousState?.showCommands, previousShowCommands != interfaceState.showCommands {
                if interfaceState.showCommands {
                    self.menuButtonIconNode.enqueueState(.close, animated: true)
                } else {
                    self.menuButtonIconNode.enqueueState(.menu, animated: true)
                }
            }
            
            let buttonTitle: String
            if case let .webView(title, _) = interfaceState.botMenuButton {
                buttonTitle = title
            } else {
                buttonTitle = interfaceState.strings.Conversation_InputMenu
            }
            
            buttonTitleUpdated = self.menuButtonTextNode.attributedText != nil && self.menuButtonTextNode.attributedText?.string != buttonTitle
            
            self.menuButtonTextNode.attributedText = NSAttributedString(string: buttonTitle, font: Font.with(size: 15.0, design: .round, weight: .semibold, traits: []), textColor: interfaceState.theme.chat.inputPanel.actionControlForegroundColor)
            self.menuButton.accessibilityLabel = self.menuButtonTextNode.attributedText?.string
            if #available(iOS 18.0, *) {
                // The commands list opens and closes under the button (`menuButtonPressed`); a web app button only opens
                // the app.
                if case .commands = interfaceState.botMenuButton, interfaceState.sendAsPeers?.isEmpty ?? true {
                    self.menuButton.view.accessibilityExpandedStatus = interfaceState.showCommands ? .expanded : .collapsed
                } else {
                    self.menuButton.view.accessibilityExpandedStatus = .unsupported
                }
            }
            
            if buttonTitleUpdated, let buttonTextSnapshotView = self.menuButtonTextNode.view.snapshotView(afterScreenUpdates: false) {
                buttonTextSnapshotView.frame = self.menuButtonTextNode.view.frame
                self.menuButtonTextNode.view.superview?.addSubview(buttonTextSnapshotView)
                buttonTextSnapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak buttonTextSnapshotView] _ in
                    buttonTextSnapshotView?.removeFromSuperview()
                })
                self.menuButtonTextNode.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            }
            menuTextSize = self.menuButtonTextNode.updateLayout(CGSize(width: width / 2.0 - 60.0, height: 40.0))
            
            var updateSendButtonIcon = false
            if (previousState?.interfaceState.editMessage != nil) != (interfaceState.interfaceState.editMessage != nil) {
                updateSendButtonIcon = true
            }
            if fontSizeUpdated, let richTextInputNode = self.richTextInputNode, let context = self.context {
                // Text Size changed under live content: re-decorate now so the typed text and the typing
                // attributes take the new size immediately rather than on the next keystroke.
                let fullTranslucency = context.sharedContext.energyUsageSettings.fullTranslucency
                richTextInputNode.decorateAfterTextChange(context: context, baseFontSize: chatTextInputBaseFontSize(for: interfaceState.fontSize), textColor: interfaceState.theme.chat.inputPanel.inputTextColor, primaryTextColor: interfaceState.theme.chat.inputPanel.primaryTextColor, accentTextColor: interfaceState.theme.chat.inputPanel.panelControlAccentColor, spoilersRevealed: richTextInputNode.spoilersRevealed, fullTranslucency: fullTranslucency, availableEmojis: (self.context?.animatedEmojiStickersValue.keys).flatMap(Set.init) ?? Set(), emojiViewProvider: self.emojiViewProvider)
            }
            if self.theme !== interfaceState.theme {
                updateSendButtonIcon = true
                
                if self.theme == nil || !self.theme!.chat.inputPanel.inputTextColor.isEqual(interfaceState.theme.chat.inputPanel.inputTextColor) {
                    let textColor = interfaceState.theme.chat.inputPanel.inputTextColor
                    let baseFontSize = chatTextInputBaseFontSize(for: interfaceState.fontSize)
                    
                    if let richTextInputNode = self.richTextInputNode, let context = self.context {
                        // Re-color through the node's decoration rather than a naive full-range `foregroundColor`
                        // rewrite. The old rewrite colored EVERY glyph — including custom-emoji and unrevealed-
                        // spoiler placeholders (which must stay `.clear` under their overlays) and mentions/urls/
                        // dates (which must stay the accent color) — so a theme change revealed the emoji/spoiler
                        // base glyphs (and dropped mention accents) until the next keystroke healed them.
                        // `decorateAfterTextChange` re-applies the correct per-attribute colors, matching the
                        // per-keystroke path (and re-rebuilds the emoji/spoiler overlays).
                        let primaryTextColor = interfaceState.theme.chat.inputPanel.primaryTextColor
                        let accentTextColor = interfaceState.theme.chat.inputPanel.panelControlAccentColor
                        let fullTranslucency = context.sharedContext.energyUsageSettings.fullTranslucency
                        richTextInputNode.decorateAfterTextChange(context: context, baseFontSize: baseFontSize, textColor: textColor, primaryTextColor: primaryTextColor, accentTextColor: accentTextColor, spoilersRevealed: richTextInputNode.spoilersRevealed, fullTranslucency: fullTranslucency, availableEmojis: (self.context?.animatedEmojiStickersValue.keys).flatMap(Set.init) ?? Set(), emojiViewProvider: self.emojiViewProvider)
                    }
                }
                
                let tintColor = interfaceState.theme.list.itemAccentColor
                if let richTextInputNode = self.richTextInputNode, tintColor != richTextInputNode.inputTintColor {
                    richTextInputNode.inputTintColor = tintColor
                    richTextInputNode.didChangeInputTintColor()
                }
                
                if let richTextInputNode = self.richTextInputNode, let context = self.context {
                    richTextInputNode.inputTheme = makeTextInputTheme(context: context, interfaceState: interfaceState)
                    richTextInputNode.applyRichTextTheme(self.makeRichTextThemeColors(interfaceState.theme))
                }

                let keyboardAppearance = interfaceState.theme.rootController.keyboardColor.keyboardAppearance
                if let richTextInputNode = self.richTextInputNode, richTextInputNode.keyboardAppearance != keyboardAppearance {
                    if richTextInputNode.isInputFirstResponder && richTextInputNode.isCurrentlyEmoji() {
                        richTextInputNode.initialPrimaryLanguage = "emoji"
                        richTextInputNode.resetInitialPrimaryLanguage()
                    }
                    richTextInputNode.keyboardAppearance = keyboardAppearance
                }
                
                self.theme = interfaceState.theme
                
                if let customLeftAction = self.customLeftAction {
                    switch customLeftAction {
                    case .empty, .toggleExpanded, .settings:
                        self.attachmentButtonIcon.image = nil
                        self.attachmentButtonIcon.tintColor = interfaceState.theme.chat.inputPanel.panelControlColor
                    }
                } else if interfaceState.interfaceState.mediaDraftState != nil {
                    self.attachmentButtonIcon.image = UIImage(bundleImageName: "Chat/Context Menu/Delete")?.withRenderingMode(.alwaysTemplate)
                    self.attachmentButtonIcon.tintColor = interfaceState.theme.chat.inputPanel.panelControlColor
                } else if isEditingMedia {
                    self.attachmentButtonIcon.image = PresentationResourcesChat.chatInputPanelEditAttachmentButtonImage(interfaceState.theme)
                    self.attachmentButtonIcon.tintColor = interfaceState.theme.chat.inputPanel.panelControlColor
                } else {
                    self.attachmentButtonIcon.image = PresentationResourcesChat.chatInputPanelAttachmentButtonImage(interfaceState.theme)
                    self.attachmentButtonIcon.tintColor = interfaceState.theme.chat.inputPanel.panelControlColor
                }
               
                self.sendActionButtons.updateTheme(theme: interfaceState.theme, wallpaper: interfaceState.chatWallpaper)
                self.mediaActionButtons.updateTheme(theme: interfaceState.theme, wallpaper: interfaceState.chatWallpaper)
                
                self.searchLayoutClearButtonIcon.image = PresentationResourcesChat.chatInputTextFieldClearImage(interfaceState.theme)
                self.searchLayoutClearButtonIcon.tintColor = interfaceState.theme.chat.inputPanel.inputControlColor
                
                self.audioRecordingTimeNode?.updateTheme(theme: interfaceState.theme)
                self.audioRecordingCancelIndicator?.updateTheme(theme: interfaceState.theme)
                
                for (_, button) in self.accessoryItemButtons {
                    button.updateThemeAndStrings(theme: interfaceState.theme, strings: interfaceState.strings)
                }
            } else {
                if self.strings !== interfaceState.strings {
                    self.strings = interfaceState.strings
                    self.inputMenu.updateStrings(interfaceState.strings)
                    
                    for (_, button) in self.accessoryItemButtons {
                        button.updateThemeAndStrings(theme: interfaceState.theme, strings: interfaceState.strings)
                    }
                }
                
                if wasEditingMedia != isEditingMedia || hadMediaDraft != hasMediaDraft || isFirstTime {
                    let previousAttachmentImage = self.attachmentButtonIcon.image
                    defer {
                        // Deleting a voice message plays the bin's own animation there instead.
                        if !isFirstTime, let previousAttachmentImage, self.attachmentButtonIcon.image !== previousAttachmentImage, self.audioRecordingRemoveAnimationState == nil {
                            self.animateAttachmentIconReplacement(previousImage: previousAttachmentImage)
                        }
                    }
                    if let customLeftAction = self.customLeftAction {
                        switch customLeftAction {
                        case .empty, .toggleExpanded, .settings:
                            self.attachmentButtonIcon.image = nil
                            self.attachmentButtonIcon.tintColor = interfaceState.theme.chat.inputPanel.panelControlColor
                        }
                    } else if interfaceState.interfaceState.mediaDraftState != nil {
                        self.attachmentButtonIcon.image = UIImage(bundleImageName: "Chat/Context Menu/Delete")?.withRenderingMode(.alwaysTemplate)
                        self.attachmentButtonIcon.tintColor = interfaceState.theme.chat.inputPanel.panelControlColor
                    } else if isEditingMedia {
                        self.attachmentButtonIcon.image = PresentationResourcesChat.chatInputPanelEditAttachmentButtonImage(interfaceState.theme)
                        self.attachmentButtonIcon.tintColor = interfaceState.theme.chat.inputPanel.panelControlColor
                    } else {
                        self.attachmentButtonIcon.image = PresentationResourcesChat.chatInputPanelAttachmentButtonImage(interfaceState.theme)
                        self.attachmentButtonIcon.tintColor = interfaceState.theme.chat.inputPanel.panelControlColor
                    }
                }
            }

            let dismissedButtonMessageUpdated = interfaceState.interfaceState.messageActionsState.dismissedButtonKeyboardMessageId != previousState?.interfaceState.messageActionsState.dismissedButtonKeyboardMessageId
            let replyMessageUpdated = interfaceState.interfaceState.replyMessageSubject != previousState?.interfaceState.replyMessageSubject
            
            var peerUpdated = false
            if let peer = interfaceState.renderedPeer?.peer, previousState?.renderedPeer?.peer == nil || !peer.isEqual(previousState!.renderedPeer!.peer!) {
                peerUpdated = true
            }
            
            if peerUpdated || previousState?.chatLocation != interfaceState.chatLocation || previousState?.interfaceState.silentPosting != interfaceState.interfaceState.silentPosting || themeUpdated || !self.initializedPlaceholder || previousState?.keyboardButtonsMessage?.id != interfaceState.keyboardButtonsMessage?.id || previousState?.keyboardButtonsMessage?.visibleReplyMarkupPlaceholder != interfaceState.keyboardButtonsMessage?.visibleReplyMarkupPlaceholder || dismissedButtonMessageUpdated || replyMessageUpdated || (previousState?.interfaceState.editMessage == nil) != (interfaceState.interfaceState.editMessage == nil) || previousState?.forumTopicData != interfaceState.forumTopicData || previousState?.replyMessage?.id != interfaceState.replyMessage?.id || previousState?.sendPaidMessageStars != interfaceState.sendPaidMessageStars {
                self.initializedPlaceholder = true
                
                var placeholder: String = ""
                
                if let peer = interfaceState.renderedPeer?.peer {
                    if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
                        if interfaceState.interfaceState.silentPosting {
                            placeholder = interfaceState.strings.Conversation_InputTextSilentBroadcastPlaceholder
                        } else {
                            placeholder = interfaceState.strings.Conversation_InputTextBroadcastPlaceholder
                        }
                    } else {
                        if sendingTextDisabled {
                            placeholder = interfaceState.strings.Chat_PlaceholderTextNotAllowed
                        } else {
                            if let channel = peer as? TelegramChannel, case .group = channel.info, channel.hasPermission(.canBeAnonymous) {
                                placeholder = interfaceState.strings.Conversation_InputTextAnonymousPlaceholder
                            } else if case let .replyThread(replyThreadMessage) = interfaceState.chatLocation, !replyThreadMessage.isForumPost, replyThreadMessage.peerId != self.context?.account.peerId {
                                if replyThreadMessage.isChannelPost {
                                    if let sendPaidMessageStars = interfaceState.sendPaidMessageStars, interfaceState.interfaceState.editMessage == nil {
                                        placeholder = interfaceState.strings.Chat_InputTextPaidCommentPlaceholder(" # \(presentationStringsFormattedNumber(Int32(sendPaidMessageStars.value), interfaceState.dateTimeFormat.groupingSeparator))").string
                                        placeholderHasStar = true
                                    } else {
                                        placeholder = interfaceState.strings.Conversation_InputTextPlaceholderComment
                                    }
                                } else {
                                    placeholder = interfaceState.strings.Conversation_InputTextPlaceholderReply
                                }
                            } else if let channel = peer as? TelegramChannel, channel.isForumOrMonoForum, let forumTopicData = interfaceState.forumTopicData {
                                if let replyMessage = interfaceState.replyMessage, let threadInfo = replyMessage.associatedThreadInfo {
                                    placeholder = interfaceState.strings.Chat_InputPlaceholderReplyInTopic(threadInfo.title).string
                                } else {
                                    placeholder = interfaceState.strings.Chat_InputPlaceholderMessageInTopic(forumTopicData.title).string
                                }
                            } else {
                                if let sendPaidMessageStars = interfaceState.sendPaidMessageStars, interfaceState.interfaceState.editMessage == nil {
                                    placeholder = interfaceState.strings.Chat_InputTextPaidMessagePlaceholder(" # \(presentationStringsFormattedNumber(Int32(sendPaidMessageStars.value), interfaceState.dateTimeFormat.groupingSeparator))").string
                                    placeholderHasStar = true
                                } else {
                                    placeholder = interfaceState.strings.Conversation_InputTextPlaceholder
                                }
                            }
                        }
                    }
                }
                if case let .customChatContents(customChatContents) = interfaceState.subject {
                    switch customChatContents.kind {
                    case .hashTagSearch:
                        placeholder = ""
                    case let .quickReplyMessageInput(_, shortcutType):
                        switch shortcutType {
                        case .generic:
                            placeholder = interfaceState.strings.Chat_Placeholder_QuickReply
                        case .greeting:
                            placeholder = interfaceState.strings.Chat_Placeholder_GreetingMessage
                        case .away:
                            placeholder = interfaceState.strings.Chat_Placeholder_AwayMessage
                        }
                    case .welcomeMessages:
                        placeholder = interfaceState.strings.Chat_Placeholder_WelcomeMessage
                    case .businessLinkSetup:
                        placeholder = interfaceState.strings.Chat_Placeholder_BusinessLinkPreset
                    }
                }

                if let keyboardButtonsMessage = interfaceState.keyboardButtonsMessage, interfaceState.interfaceState.messageActionsState.dismissedButtonKeyboardMessageId != keyboardButtonsMessage.id {
                    if keyboardButtonsMessage.requestsSetupReply && keyboardButtonsMessage.id != interfaceState.interfaceState.replyMessageSubject?.messageId {
                    } else {
                        if let placeholderValue = interfaceState.keyboardButtonsMessage?.visibleReplyMarkupPlaceholder, !placeholderValue.isEmpty {
                            placeholder = placeholderValue
                        }
                    }
                }
                
                if isAgentLayout && interfaceState.interfaceState.editMessage == nil {
                    placeholder = interfaceState.strings.Agent_InputPlaceholder
                }
                
                updatedPlaceholder = placeholder
                
                self.sendActionButtons.sendButtonLongPressEnabled = !isScheduledMessages
            }
            
            if let customPlaceholder = self.customPlaceholder {
                updatedPlaceholder = customPlaceholder
            }
            
            var sendButtonHasApplyIcon = interfaceState.interfaceState.editMessage != nil
            if let interfaceState = self.presentationInterfaceState {
                if case let .customChatContents(customChatContents) = interfaceState.subject {
                    switch customChatContents.kind {
                    case .hashTagSearch:
                        break
                    case .quickReplyMessageInput, .welcomeMessages:
                        break
                    case .businessLinkSetup:
                        sendButtonHasApplyIcon = true
                    }
                }
            }
            
            if updateSendButtonIcon {
                if !self.sendActionButtons.animatingSendButton {
                    let imageNode = self.sendActionButtons.sendButton.imageNode
                    
                    if transition.isAnimated && !self.sendActionButtons.sendContainerNode.alpha.isZero && self.sendActionButtons.sendButton.layer.animation(forKey: "opacity") == nil, let previousImage = imageNode.image {
                        let tempView = UIImageView(image: previousImage)
                        self.sendActionButtons.sendButton.view.addSubview(tempView)
                        tempView.frame = imageNode.frame
                        tempView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak tempView] _ in
                            tempView?.removeFromSuperview()
                        })
                        tempView.layer.animateScale(from: 1.0, to: 0.2, duration: 0.2, removeOnCompletion: false)
                        
                        imageNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                        imageNode.layer.animateScale(from: 0.2, to: 1.0, duration: 0.2)
                    }
                    self.sendActionButtons.sendButtonHasApplyIcon = sendButtonHasApplyIcon
                    if self.sendActionButtons.sendButtonHasApplyIcon {
                        self.sendActionButtons.sendButton.setImage(self.sendActionButtons.sendButtonGlassIcon(PresentationResourcesChat.chatInputPanelApplyIconImage(interfaceState.theme), interfaceState: interfaceState), for: [])
                    } else {
                        if isScheduledMessages {
                            if self.sendActionButtons.usesSendButtonGlass(interfaceState: interfaceState) {
                                // The glass is the button's disc: the clock alone, as the send glyph.
                                self.sendActionButtons.sendButton.setImage(self.sendActionButtons.sendButtonGlassIcon(PresentationResourcesChat.chatInputPanelScheduleIconImage(interfaceState.theme), interfaceState: interfaceState), for: [])
                            } else {
                                self.sendActionButtons.sendButton.setImage(PresentationResourcesChat.chatInputPanelScheduleButtonImage(interfaceState.theme), for: [])
                            }
                        } else {
                            self.sendActionButtons.sendButton.setImage(self.sendActionButtons.sendButtonGlassIcon(PresentationResourcesChat.chatInputPanelSendIconImage(interfaceState.theme), interfaceState: interfaceState), for: [])
                        }
                    }
                }
            }
        }
        
        if let customLeftAction = self.customLeftAction {
            switch customLeftAction {
            case .empty, .settings:
                break
            case let .toggleExpanded(_, isExpanded, hasUnseen):
                let commentsButtonIcon: RasterizedCompositionMonochromeLayer
                if let current = self.commentsButtonIcon {
                    commentsButtonIcon = current
                } else {
                    commentsButtonIcon = RasterizedCompositionMonochromeLayer()
                    self.commentsButtonIcon = commentsButtonIcon
                    self.attachmentButtonBackground.contentView.layer.addSublayer(commentsButtonIcon)
                }
                
                let commentsButtonCenterIcon: UIImageView
                if let current = self.commentsButtonCenterIcon {
                    commentsButtonCenterIcon = current
                } else {
                    commentsButtonCenterIcon = UIImageView()
                    self.commentsButtonCenterIcon = commentsButtonCenterIcon
                    self.attachmentButtonBackground.contentView.addSubview(commentsButtonCenterIcon)
                    commentsButtonCenterIcon.image = UIImage(bundleImageName: "Chat/Input/Text/CommensCross")?.withRenderingMode(.alwaysTemplate)
                }
                commentsButtonCenterIcon.tintColor = interfaceState.theme.chat.inputPanel.panelControlColor
                
                let commentsButtonContentsLayer: RasterizedCompositionImageLayer
                if let current = self.commentsButtonContentsLayer {
                    commentsButtonContentsLayer = current
                } else {
                    commentsButtonContentsLayer = RasterizedCompositionImageLayer()
                    self.commentsButtonContentsLayer = commentsButtonContentsLayer
                    commentsButtonIcon.contentsLayer.addSublayer(commentsButtonContentsLayer)
                    commentsButtonContentsLayer.image = generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Text/Comments"), color: .white)
                }
                
                let commentsButtonDotLayer: RasterizedCompositionImageLayer
                if let current = self.commentsButtonDotLayer {
                    commentsButtonDotLayer = current
                } else {
                    commentsButtonDotLayer = RasterizedCompositionImageLayer()
                    self.commentsButtonDotLayer = commentsButtonDotLayer
                    commentsButtonIcon.contentsLayer.addSublayer(commentsButtonDotLayer)
                    commentsButtonDotLayer.image = generateStretchableFilledCircleImage(diameter: 10.0 + 1.0 * 2.0, color: .black)
                }
                
                let iconFrame = CGRect(origin: CGPoint(), size: CGSize(width: 40.0, height: 40.0))
                commentsButtonIcon.position = iconFrame.center
                commentsButtonIcon.bounds = CGRect(origin: CGPoint(), size: iconFrame.size)
                
                commentsButtonCenterIcon.center = iconFrame.center
                if let image = commentsButtonCenterIcon.image {
                    commentsButtonCenterIcon.bounds = image.size.centered(in: iconFrame)
                }
                transition.updateTransformRotation(view: commentsButtonCenterIcon, angle: isExpanded ? (CGFloat.pi * 3.0 / 4.0) : 0.0)
                
                commentsButtonIcon.contentsLayer.position = CGRect(origin: CGPoint(), size: iconFrame.size).center
                commentsButtonIcon.contentsLayer.bounds = CGRect(origin: CGPoint(), size: iconFrame.size)
                
                commentsButtonIcon.maskedLayer.position = CGRect(origin: CGPoint(), size: iconFrame.size).center
                commentsButtonIcon.maskedLayer.bounds = CGRect(origin: CGPoint(), size: iconFrame.size)
                commentsButtonIcon.maskedLayer.backgroundColor = UIColor.white.cgColor
                
                if let image = commentsButtonContentsLayer.image {
                    commentsButtonContentsLayer.frame = image.size.centered(in: commentsButtonIcon.bounds)
                }
                
                let dotFrame = CGRect(origin: CGPoint(x: 40.0 - 7.0 - 10.0, y: 7.0), size: CGSize(width: 10.0, height: 10.0))
                if let image = commentsButtonDotLayer.image {
                    commentsButtonDotLayer.frame = image.size.centered(in: dotFrame)
                }
                
                if hasUnseen {
                    let attachmentButtonUnseenIcon: UIImageView
                    if let current = self.attachmentButtonUnseenIcon {
                        attachmentButtonUnseenIcon = current
                    } else {
                        attachmentButtonUnseenIcon = UIImageView()
                        self.attachmentButtonUnseenIcon = attachmentButtonUnseenIcon
                        self.attachmentButtonBackground.contentView.addSubview(attachmentButtonUnseenIcon)
                        attachmentButtonUnseenIcon.image = generateStretchableFilledCircleImage(diameter: 10.0, color: .white)?.withRenderingMode(.alwaysTemplate)
                    }
                    attachmentButtonUnseenIcon.tintColor = interfaceState.theme.list.itemAccentColor
                    attachmentButtonUnseenIcon.frame = dotFrame
                    commentsButtonDotLayer.isHidden = false
                } else {
                    if let attachmentButtonUnseenIcon = self.attachmentButtonUnseenIcon {
                        self.attachmentButtonUnseenIcon = nil
                        transition.updateTransformScale(layer: attachmentButtonUnseenIcon.layer, scale: 0.001)
                        transition.updateAlpha(layer: attachmentButtonUnseenIcon.layer, alpha: 0.0, completion: { [weak attachmentButtonUnseenIcon] _ in
                            attachmentButtonUnseenIcon?.removeFromSuperview()
                        })
                    }
                    commentsButtonDotLayer.isHidden = true
                }
            }
        } else {
            if let commentsButtonIcon = self.commentsButtonIcon {
                self.commentsButtonIcon = nil
                transition.updateTransformScale(layer: commentsButtonIcon, scale: 0.001)
                transition.updateAlpha(layer: commentsButtonIcon, alpha: 0.0, completion: { [weak commentsButtonIcon] _ in
                    commentsButtonIcon?.removeFromSuperlayer()
                })
            }
            if let _ = self.commentsButtonContentsLayer {
                self.commentsButtonContentsLayer = nil
            }
            if let _ = self.commentsButtonDotLayer {
                self.commentsButtonDotLayer = nil
            }
            if let attachmentButtonUnseenIcon = self.attachmentButtonUnseenIcon {
                self.attachmentButtonUnseenIcon = nil
                transition.updateTransformScale(layer: attachmentButtonUnseenIcon.layer, scale: 0.001)
                transition.updateAlpha(layer: attachmentButtonUnseenIcon.layer, alpha: 0.0, completion: { [weak attachmentButtonUnseenIcon] _ in
                    attachmentButtonUnseenIcon?.removeFromSuperview()
                })
            }
            if let commentsButtonCenterIcon = self.commentsButtonCenterIcon {
                self.commentsButtonCenterIcon = nil
                transition.updateTransformScale(layer: commentsButtonCenterIcon.layer, scale: 0.001)
                transition.updateAlpha(layer: commentsButtonCenterIcon.layer, alpha: 0.0, completion: { [weak commentsButtonCenterIcon] _ in
                    commentsButtonCenterIcon?.removeFromSuperview()
                })
            }
        }
        
        var textFieldMinHeight: CGFloat = 33.0
        if let presentationInterfaceState = self.presentationInterfaceState {
            textFieldMinHeight = calclulateTextFieldMinHeight(presentationInterfaceState, metrics: metrics)
        }
        let minimalHeight: CGFloat = self.textInputViewInternalInsets.top + self.textInputViewInternalInsets.bottom + textFieldMinHeight
        let minimalInputHeight: CGFloat = self.textInputViewInternalInsets.top + self.textInputViewInternalInsets.bottom + textFieldMinHeight
        
        var animatedTransition = true
        if case .immediate = transition {
            animatedTransition = false
        }
        
        var updateAccessoryButtons = false
        if self.presentationInterfaceState?.inputTextPanelState.accessoryItems.count == self.accessoryItemButtons.count {
            for i in 0 ..< interfaceState.inputTextPanelState.accessoryItems.count {
                if interfaceState.inputTextPanelState.accessoryItems[i] != self.accessoryItemButtons[i].0 {
                    updateAccessoryButtons = true
                    break
                }
            }
        } else {
            updateAccessoryButtons = true
        }
        
        var removeAccessoryButtons: [AccessoryItemIconButton]?
        if updateAccessoryButtons {
            var updatedButtons: [(ChatTextInputAccessoryItem, AccessoryItemIconButton)] = []
            for item in interfaceState.inputTextPanelState.accessoryItems {
                var itemAndButton: (ChatTextInputAccessoryItem, AccessoryItemIconButton)?
                for i in 0 ..< self.accessoryItemButtons.count {
                    if self.accessoryItemButtons[i].0.key == item.key {
                        itemAndButton = self.accessoryItemButtons[i]
                        itemAndButton?.0 = item
                        self.accessoryItemButtons.remove(at: i)
                        break
                    }
                }
                if itemAndButton == nil {
                    let button = AccessoryItemIconButton(item: item, theme: interfaceState.theme, strings: interfaceState.strings)
                    button.addTarget(self, action: #selector(self.accessoryItemButtonPressed(_:)), for: .touchUpInside)
                    itemAndButton = (item, button)
                }
                updatedButtons.append(itemAndButton!)
            }
            for (_, button) in self.accessoryItemButtons {
                if !updatedButtons.contains(where: { $0.1 === button }) {
                    if animatedTransition {
                        if removeAccessoryButtons == nil {
                            removeAccessoryButtons = []
                        }
                        removeAccessoryButtons!.append(button)
                    } else {
                        button.removeFromSuperview()
                    }
                }
            }
            self.accessoryItemButtons = updatedButtons
        }
                        
        let leftMenuInset: CGFloat
        let menuButtonHeight: CGFloat = 40.0
        let menuCollapsedButtonWidth: CGFloat = 40.0
        let menuButtonWidth = menuTextSize.width + 47.0
        if hasMenuButton {
            let menuButtonSpacing: CGFloat = 6.0
            if menuButtonExpanded {
                leftMenuInset = menuButtonWidth + menuButtonSpacing
            } else {
                leftMenuInset = menuCollapsedButtonWidth + menuButtonSpacing
            }
        } else {
            leftMenuInset = 0.0
        }
        self.leftMenuInset = leftMenuInset
        
        var rightSlowModeInset: CGFloat = 0.0
        var slowModeButtonSize: CGSize = .zero
        var hasSlowmodeButton = false
        if let presentationInterfaceState = self.presentationInterfaceState, (presentationInterfaceState.boostsToUnrestrict ?? 0) > 0, presentationInterfaceState.slowmodeState != nil {
            slowModeButtonSize = self.slowModeButton.update(size: CGSize(width: width, height: 40.0), interfaceState: presentationInterfaceState)
            rightSlowModeInset = max(0.0, slowModeButtonSize.width + 4.0)
            hasSlowmodeButton = true
        }
        self.rightSlowModeInset = rightSlowModeInset
        
        if buttonTitleUpdated && !transition.isAnimated {
            transition = .animated(duration: 0.3, curve: .easeInOut)
        }
        
        let textInputBackgroundWidthOffset: CGFloat = 0.0
        var attachmentButtonX: CGFloat = hideOffset.x + leftInset + leftMenuInset + 8.0
        
        var leftButtonsWidth: CGFloat = 40.0 + 6.0
        
        var settingsButtonSize: CGSize?
        if let customSecondaryLeftAction = self.customSecondaryLeftAction, case let .settings(_, action) = customSecondaryLeftAction {
            let settingsButton: ComponentView<Empty>
            var settingsButtonTransition = transition
            if let current = self.settingsButton {
                settingsButton = current
            } else {
                settingsButton = ComponentView()
                self.settingsButton = settingsButton
                settingsButtonTransition = .immediate
            }
            settingsButtonSize = settingsButton.update(
                transition: ComponentTransition(settingsButtonTransition),
                component: AnyComponent(InputIconButtonComponent(
                    theme: interfaceState.theme,
                    name: "Camera/Settings",
                    action: action
                )),
                environment: {},
                containerSize: CGSize(width: 40.0, height: 40.0)
            )
        } else if let settingsButton = self.settingsButton {
            self.settingsButton = nil
            if let settingsButtonView = settingsButton.view {
                transition.updateAlpha(layer: settingsButtonView.layer, alpha: 0.0, completion: { [weak settingsButtonView] _ in
                    settingsButtonView?.removeFromSuperview()
                })
                transition.updateTransformScale(layer: settingsButtonView.layer, scale: 0.001)
            }
        }
        
        if let settingsButtonSize {
            leftButtonsWidth += settingsButtonSize.width + 6.0
        }
        
        if !displayMediaButton || mediaRecordingState != nil {
            attachmentButtonX = -8.0 - leftButtonsWidth
        } else if let customLeftAction = self.customLeftAction, case let .toggleExpanded(isVisible, _, _) = customLeftAction, !isVisible {
            attachmentButtonX = -8.0 - leftButtonsWidth
        } else if let customLeftAction = self.customLeftAction, case .empty = customLeftAction {
            attachmentButtonX = -8.0 - leftButtonsWidth
        } else if isAgentLayout {
            attachmentButtonX = -8.0 - leftButtonsWidth
        }
        
        self.mediaActionButtons.micButton.updateMode(mode: interfaceState.interfaceState.mediaRecordingMode, animated: transition.isAnimated)
        let showsSupportDone = self.supportDoneChatIsUnread && self.supportDoneIsAvailable() && !inputHasText && !isRecording && !hasMediaDraft && !hasForward && !isEditingMedia && interfaceState.interfaceState.editMessage == nil
        self.mediaActionButtons.micButton.doneAction = showsSupportDone ? self.supportDoneAction : nil
        
        // The layout below reserves the send slot and scales the send button in on exactly this condition.
        let sendButtonIsLaidOut = inputHasText || hasMediaDraft || hasForward || isEditingMedia
        self.updateActionButtons(hasText: inputHasText, sendButtonIsLaidOut: sendButtonIsLaidOut, transition: transition)
        
        var mediaActionButtonsSize = CGSize(width: 40.0, height: 40.0)
        var sendActionButtonsSize = CGSize(width: 40.0, height: 40.0)
        if let presentationInterfaceState = self.presentationInterfaceState {
            var showTitle = false
            if !self.sendActionButtons.sendContainerNode.alpha.isZero {
                if let _ = presentationInterfaceState.sendPaidMessageStars {
                    showTitle = true
                } else if case let .customChatContents(customChatContents) = interfaceState.subject {
                    switch customChatContents.kind {
                    default:
                        break
                    }
                }
            }
            
            // Two instances of the same node class with different jobs, so two sizes:
            // - `sendActionButtons` sits INSIDE the field capsule and shows only the send button (its mic is
            //   alpha 0 in init). It follows the field's minimal height so the send capsule, inset 3pt, fits
            //   the field at every Text Size (34 tall at 17pt, 41 at 23pt); its corner is min(w, h) / 2.
            // - `mediaActionButtons` sits OUTSIDE the field beside the attachment button and shows the mic
            //   (its send container is alpha 0). It is a fixed 40pt circle like the attachment button; the
            //   two were only ever equal to `minimalHeight` while the field was pinned to 17pt, and sizing
            //   the mic from the field stretched it into a pill at every other step.
            // The agent composer's send capsule is 42x36 (the design's), not fitted to the field.
            self.sendActionButtons.sendButtonWidth = isAgentLayout ? 42.0 : 40.0
            sendActionButtonsSize = self.sendActionButtons.updateLayout(size: CGSize(width: 40.0, height: isAgentLayout ? 36.0 + 3.0 * 2.0 : minimalHeight), isMediaInputExpanded: isMediaInputExpanded, showTitle: showTitle, currentMessageEffectId: presentationInterfaceState.interfaceState.sendMessageEffect, transition: transition, interfaceState: presentationInterfaceState)
            self.mediaActionButtons.hidesMicBackground = isAgentLayout
            mediaActionButtonsSize = self.mediaActionButtons.updateLayout(size: CGSize(width: 40.0, height: 40.0), isMediaInputExpanded: isMediaInputExpanded, showTitle: false, currentMessageEffectId: presentationInterfaceState.interfaceState.sendMessageEffect, transition: transition, interfaceState: presentationInterfaceState)
        }
        
        var starReactionButtonSize: CGSize?
        if let customRightAction = self.customRightAction, case let .stars(count, isFilled, action, longPressAction) = customRightAction {
            let starReactionButton: ComponentView<Empty>
            var starReactionButtonTransition = transition
            if let current = self.starReactionButton {
                starReactionButton = current
            } else {
                starReactionButton = ComponentView()
                self.starReactionButton = starReactionButton
                starReactionButtonTransition = .immediate
            }
            starReactionButtonSize = starReactionButton.update(
                transition: ComponentTransition(starReactionButtonTransition),
                component: AnyComponent(StarReactionButtonComponent(
                    theme: interfaceState.theme,
                    count: count,
                    isFilled: isFilled,
                    action: action,
                    longPressAction: longPressAction
                )),
                environment: {},
                containerSize: CGSize(width: 40.0, height: 40.0)
            )
        } else if let starReactionButton = self.starReactionButton {
            self.starReactionButton = nil
            if let starReactionButtonView = starReactionButton.view {
                transition.updateAlpha(layer: starReactionButtonView.layer, alpha: 0.0, completion: { [weak starReactionButtonView] _ in
                    starReactionButtonView?.removeFromSuperview()
                })
                transition.updateTransformScale(layer: starReactionButtonView.layer, scale: 0.001)
            }
        }
        
        var liveMicrophoneButtonSize: CGSize?
        if let customSecondaryRightAction = self.customSecondaryRightAction, case let .liveMicrophone(call, _) = customSecondaryRightAction {
            let liveMicrophoneButton: ComponentView<Empty>
            var liveMicrophoneButtonTransition = transition
            if let current = self.liveMicrophoneButton {
                liveMicrophoneButton = current
            } else {
                liveMicrophoneButton = ComponentView()
                self.liveMicrophoneButton = liveMicrophoneButton
                liveMicrophoneButtonTransition = .immediate
            }
            liveMicrophoneButtonSize = liveMicrophoneButton.update(
                transition: ComponentTransition(liveMicrophoneButtonTransition),
                component: AnyComponent(LiveMicrophoneButtonComponent(
                    theme: interfaceState.theme,
                    strings: interfaceState.strings,
                    call: call
                )),
                environment: {},
                containerSize: CGSize(width: 40.0, height: 40.0)
            )
        } else if let liveMicrophoneButton = self.liveMicrophoneButton {
            self.liveMicrophoneButton = nil
            if let liveMicrophoneButtonView = liveMicrophoneButton.view {
                transition.updateAlpha(layer: liveMicrophoneButtonView.layer, alpha: 0.0, completion: { [weak liveMicrophoneButtonView] _ in
                    liveMicrophoneButtonView?.removeFromSuperview()
                })
                transition.updateTransformScale(layer: liveMicrophoneButtonView.layer, scale: 0.001)
            }
        }
        
        let baseWidth = width - leftInset - leftMenuInset - rightInset - rightSlowModeInset
        let (accessoryButtonsWidth, textFieldHeight, isTextFieldOverflow) = self.calculateTextFieldMetrics(width: baseWidth, sendActionControlsWidth: sendActionButtonsSize.width, maxHeight: maxHeight, metrics: metrics, bottomInset: bottomInset, interfaceState: interfaceState)
        var panelHeight = self.panelHeight(textFieldHeight: textFieldHeight, metrics: metrics, bottomInset: bottomInset)
        if displayBotStartButton {
            panelHeight += 27.0
        }
        
        var menuButtonOriginY: CGFloat
        if displayBotStartButton {
            menuButtonOriginY = floorToScreenPixels((minimalHeight - menuButtonHeight) / 2.0)
        } else {
            menuButtonOriginY = panelHeight - minimalHeight + floorToScreenPixels((minimalHeight - menuButtonHeight) / 2.0)
            if accessoryPanel != nil {
                menuButtonOriginY += 52.0
            }
        }
        
        let menuButtonFrame = CGRect(x: leftInset + 8.0, y: menuButtonOriginY, width: menuButtonExpanded ? menuButtonWidth : menuCollapsedButtonWidth, height: menuButtonHeight)
        transition.updateFrameAsPositionAndBounds(node: self.menuButton, frame: menuButtonFrame)
        transition.updateFrame(view: self.menuButtonBackgroundView, frame: CGRect(origin: CGPoint(), size: menuButtonFrame.size))
        self.menuButtonBackgroundView.update(size: menuButtonFrame.size, cornerRadius: menuButtonFrame.height * 0.5, isDark: interfaceState.theme.overallDarkAppearance, tintColor: defaultGlassTintWithInnerColor, transition: ComponentTransition(transition))
        transition.updateFrame(node: self.menuButtonClippingNode, frame: CGRect(origin: CGPoint(x: 19.0, y: 0.0), size: CGSize(width: menuButtonWidth - 19.0, height: menuButtonFrame.height)))
        var menuButtonTitleTransition = transition
        if buttonTitleUpdated {
            menuButtonTitleTransition = .immediate
        }
        menuButtonTitleTransition.updateFrame(node: self.menuButtonTextNode, frame: CGRect(origin: CGPoint(x: 16.0, y: 11.0), size: menuTextSize))
        transition.updateAlpha(node: self.menuButtonTextNode, alpha: menuButtonExpanded ? 1.0 : 0.0)
        transition.updateFrame(node: self.menuButtonIconNode, frame: CGRect(x: 7.0, y: 7.0, width: 26.0, height: 26.0))
        
        let showMenuButton = hasMenuButton && interfaceState.interfaceState.mediaDraftState == nil
        transition.updateTransformScale(node: self.menuButton, scale: showMenuButton ? 1.0 : 0.001)
        transition.updateAlpha(node: self.menuButton, alpha: showMenuButton ? 1.0 : 0.0)
        
        self.menuButton.isUserInteractionEnabled = hasMenuButton
        
        var textFieldInsets = self.textFieldInsets(metrics: metrics, bottomInset: bottomInset)
        if additionalSideInsets.right > 0.0 {
            textFieldInsets.right += additionalSideInsets.right / 3.0
        }
        // The field as it is over a voice draft (`voiceDraftTextWidthDelta`).
        var voiceDraftFieldInsets = textFieldInsets
        if inputHasText || self.extendedSearchLayout || hasMediaDraft || hasForward || hasSlowmodeButton || isEditingMedia {
        } else {
            if let customRightAction = self.customRightAction, case .empty = customRightAction {
                textFieldInsets.right = 8.0
            } else if let starReactionButtonSize, let liveMicrophoneButtonSize {
                textFieldInsets.right = 14.0 + starReactionButtonSize.width + 6.0 + liveMicrophoneButtonSize.width
            } else if let starReactionButtonSize {
                textFieldInsets.right = 14.0 + starReactionButtonSize.width
            } else if let liveMicrophoneButtonSize {
                textFieldInsets.right = 14.0 + liveMicrophoneButtonSize.width + 6.0 + liveMicrophoneButtonSize.width
            } else {
                textFieldInsets.right = 54.0
            }
        }
        if mediaRecordingState != nil {
            textFieldInsets.left = 8.0
        }
        if let customLeftAction = self.customLeftAction {
            switch customLeftAction {
            case .empty, .toggleExpanded(false, _, _):
                textFieldInsets.left = 8.0
                
                if let customSecondaryLeftAction = self.customSecondaryLeftAction, case let .settings(isVisible, _) = customSecondaryLeftAction, isVisible {
                    textFieldInsets.left += 46.0
                }
                voiceDraftFieldInsets.left = textFieldInsets.left
            default:
                break
            }
        }

        if isAgentLayout {
            // Collapsed, the field spans what the regular composer's attachment button, field and mic span; expanded,
            // it keeps the design's wider margin.
            let sideInset: CGFloat = isAgentCollapsed ? 8.0 : 8.0 + self.agentContainerExtraSideInset
            textFieldInsets.left = sideInset
            textFieldInsets.right = sideInset + additionalSideInsets.right / 3.0
            voiceDraftFieldInsets = textFieldInsets
        }
        
        var audioRecordingItemsAlpha: CGFloat = 1.0
        if interfaceState.interfaceState.mediaDraftState != nil {
            audioRecordingItemsAlpha = 0.0
        }
        
        if let audioRecordingRemoveAnimationState = self.audioRecordingRemoveAnimationState, case .previewToAttachButton = audioRecordingRemoveAnimationState {
            self.audioRecordingRemoveAnimationState = nil
            
            let dotAnimation = ComponentView<Empty>()
            let dotAnimationSize = dotAnimation.update(
                transition: .immediate,
                component: AnyComponent(LottieComponent(
                    content: LottieComponent.AppBundleContent(name: "BinBlue"),
                    color: interfaceState.theme.chat.inputPanel.panelControlColor,
                    startingPosition: .begin
                )),
                environment: {},
                containerSize: CGSize(width: 40.0, height: 40.0)
            )
            if let dotAnimationView = dotAnimation.view as? LottieComponent.View {
                self.attachmentButtonBackground.contentView.addSubview(dotAnimationView)
                dotAnimationView.frame = dotAnimationSize.centered(in: self.attachmentButtonBackground.contentView.bounds)
                
                self.attachmentButtonIcon.isHidden = true
                dotAnimationView.playOnce(completion: { [weak self, weak dotAnimationView] in
                    guard let self else {
                        return
                    }
                    
                    let transition: ComponentTransition = .easeInOut(duration: 0.2)
                    
                    if let dotAnimationView {
                        transition.setAlpha(view: dotAnimationView, alpha: 0.0, completion: { [weak dotAnimationView] _ in
                            dotAnimationView?.removeFromSuperview()
                        })
                        transition.setScale(view: dotAnimationView, scale: 0.001)
                    }
                    
                    self.attachmentButtonIcon.isHidden = false
                    transition.animateAlpha(view: self.attachmentButtonIcon, from: 0.0, to: 1.0)
                    transition.animateScale(view: self.attachmentButtonIcon, from: 0.001, to: 1.0)
                })
            }
        }
        
        if let mediaRecordingState {
            audioRecordingItemsAlpha = 0.0
        
            let audioRecordingInfoContainerNode: ASDisplayNode
            if let currentAudioRecordingInfoContainerNode = self.audioRecordingInfoContainerNode {
                audioRecordingInfoContainerNode = currentAudioRecordingInfoContainerNode
            } else {
                audioRecordingInfoContainerNode = ASDisplayNode()
                self.audioRecordingInfoContainerNode = audioRecordingInfoContainerNode
                self.glassBackgroundContainer.contentView.addSubview(audioRecordingInfoContainerNode.view)
            }
            
            var animateTimeSlideIn = false
            let audioRecordingTimeNode: ChatTextInputAudioRecordingTimeNode
            if let currentAudioRecordingTimeNode = self.audioRecordingTimeNode {
                audioRecordingTimeNode = currentAudioRecordingTimeNode
            } else {
                audioRecordingTimeNode = ChatTextInputAudioRecordingTimeNode(theme: interfaceState.theme)
                self.audioRecordingTimeNode = audioRecordingTimeNode
                audioRecordingInfoContainerNode.addSubnode(audioRecordingTimeNode)
                
                if transition.isAnimated {
                    animateTimeSlideIn = true
                }
            }
            
            var animateCancelSlideIn = false
            let audioRecordingCancelIndicator: ChatTextInputAudioRecordingCancelIndicator
            if let currentAudioRecordingCancelIndicator = self.audioRecordingCancelIndicator {
                audioRecordingCancelIndicator = currentAudioRecordingCancelIndicator
            } else {
                animateCancelSlideIn = transition.isAnimated
                
                audioRecordingCancelIndicator = ChatTextInputAudioRecordingCancelIndicator(theme: interfaceState.theme, strings: interfaceState.strings, cancel: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.viewOnce = false
                    self.audioRecordingRemoveAnimationState = .recordingToAttachButton
                    self.dictationStorage?.liveRecordingWillFinish()
                    self.interfaceInteraction?.finishMediaRecording(.dismiss)
                    self.tooltipController?.dismiss()
                })
                self.audioRecordingCancelIndicator = audioRecordingCancelIndicator
                self.textInputContainerBackgroundView.contentView.addSubview(audioRecordingCancelIndicator)
            }
            
            let isLocked = mediaRecordingState.isLocked
            var hideInfo = false
            
            switch mediaRecordingState {
            case let .audio(recorder, isLocked):
                let hadAudioRecorder = self.mediaActionButtons.micButton.audioRecorder != nil
                if !hadAudioRecorder, isLocked {
                    DispatchQueue.main.async { [weak self] in
                        self?.mediaActionButtons.micButton.lock()
                    }
                } else if !hadAudioRecorder, self.locksRecordingOnStart {
                    // A long press on the greyed mic (a chat that doesn't accept voice): pinned now, as a drag to the lock
                    // does (`_commitLocked` → `updateLocked` → `lockMediaRecording`), so the live card writes it out.
                    self.locksRecordingOnStart = false
                    DispatchQueue.main.async { [weak self] in
                        // The finger is usually still down: its release must not send (or end) the recording.
                        self?.mediaActionButtons.micButton.lockEndingTouch()
                    }
                }
                self.mediaActionButtons.micButton.audioRecorder = recorder
                audioRecordingTimeNode.audioRecorder = recorder
            case let .video(status, _):
                let hadVideoRecorder = self.mediaActionButtons.micButton.videoRecordingStatus != nil
                if !hadVideoRecorder, isLocked {
                    self.mediaActionButtons.micButton.lock()
                }
                switch status {
                case let .recording(recordingStatus):
                    audioRecordingTimeNode.videoRecordingStatus = recordingStatus
                    self.mediaActionButtons.micButton.videoRecordingStatus = recordingStatus
                case .editing:
                    audioRecordingTimeNode.videoRecordingStatus = nil
                    self.mediaActionButtons.micButton.videoRecordingStatus = nil
                    hideInfo = true
                }
            case .waitingForPreview:
                Queue.mainQueue().after(0.5, {
                    self.mediaActionButtons.micButton.audioRecorder = nil
                })
            }
            
            transition.updateAlpha(layer: self.textInputBackgroundNode.layer, alpha: 0.0)
            if let richTextInputNode = self.richTextInputNode {
                transition.updateAlpha(node: richTextInputNode.asNode, alpha: 0.0)
            }
            
            let cancelTransformThreshold: CGFloat = 8.0
            
            let indicatorTranslation = max(0.0, self.mediaActionButtons.micButton.cancelTranslation - cancelTransformThreshold)
            
            let audioRecordingCancelIndicatorFrame = CGRect(
                origin: CGPoint(
                    x: leftInset + floor((baseWidth - leftInset * 2.0 - 16.0 - audioRecordingCancelIndicator.bounds.size.width - indicatorTranslation) / 2.0),
                    y: (accessoryPanel != nil ? 52.0 : 0.0) + panelHeight - minimalHeight + floor((minimalHeight - audioRecordingCancelIndicator.bounds.size.height) / 2.0)),
                size: audioRecordingCancelIndicator.bounds.size)
            audioRecordingCancelIndicator.frame = audioRecordingCancelIndicatorFrame
            if self.mediaActionButtons.micButton.cancelTranslation > cancelTransformThreshold {
                let progress: CGFloat = max(0.0, min(1.0, (audioRecordingCancelIndicatorFrame.minX - 100.0) / 10.0))
                audioRecordingCancelIndicator.alpha = progress
            } else {
                audioRecordingCancelIndicator.alpha = 1
            }
            
            if animateCancelSlideIn {
                let position = audioRecordingCancelIndicator.layer.position
                audioRecordingCancelIndicator.layer.animatePosition(from: CGPoint(x: width + audioRecordingCancelIndicator.bounds.size.width, y: position.y), to: position, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring)
            }
            
            audioRecordingCancelIndicator.updateIsDisplayingCancel(isLocked, animated: !animateCancelSlideIn)
            
            if isLocked || self.mediaActionButtons.micButton.cancelTranslation > cancelTransformThreshold {
                var deltaOffset: CGFloat = 0.0
                if audioRecordingCancelIndicator.layer.animation(forKey: "slide_juggle") != nil, let presentationLayer = audioRecordingCancelIndicator.layer.presentation() {
                    let translation = CGPoint(x: presentationLayer.transform.m41, y: presentationLayer.transform.m42)
                    deltaOffset = translation.x
                }
                audioRecordingCancelIndicator.layer.removeAnimation(forKey: "slide_juggle")
                if !deltaOffset.isZero {
                    audioRecordingCancelIndicator.layer.animatePosition(from: CGPoint(x: deltaOffset, y: 0.0), to: CGPoint(), duration: 0.3, additive: true)
                }
            } else if audioRecordingCancelIndicator.layer.animation(forKey: "slide_juggle") == nil, baseWidth > 320 {
                let slideJuggleAnimation = CABasicAnimation(keyPath: "transform")
                slideJuggleAnimation.toValue = CATransform3DMakeTranslation(6, 0, 0)
                slideJuggleAnimation.duration = 1
                slideJuggleAnimation.timingFunction = CAMediaTimingFunction(name: CAMediaTimingFunctionName.easeInEaseOut)
                slideJuggleAnimation.autoreverses = true
                slideJuggleAnimation.repeatCount = Float.infinity
                audioRecordingCancelIndicator.layer.add(slideJuggleAnimation, forKey: "slide_juggle")
            }
            
            let audioRecordingTimeSize = audioRecordingTimeNode.measure(CGSize(width: 200.0, height: 100.0))
            
            audioRecordingInfoContainerNode.frame = CGRect(
                origin: CGPoint(
                    x: min(leftInset, width - audioRecordingTimeSize.width - 8.0 - 28.0),
                    y: 0.0
                ),
                size: CGSize(width: baseWidth, height: panelHeight)
            )
            
            let audioRecordingTimeFrame = CGRect(origin: CGPoint(x: hideOffset.x + leftInset + leftMenuInset + 8.0 + 34.0, y: (accessoryPanel != nil ? 52.0 : 0.0) + panelHeight - minimalHeight + floor((minimalHeight - audioRecordingTimeSize.height) / 2.0) + 1.0 - UIScreenPixel), size: audioRecordingTimeSize)
            
            if animateTimeSlideIn {
                var previousAudioRecordingTimeFrame = audioRecordingTimeFrame
                previousAudioRecordingTimeFrame.origin.x = self.textInputContainerBackgroundView.frame.minX + 34.0
                audioRecordingTimeNode.frame = previousAudioRecordingTimeFrame
                
                audioRecordingTimeNode.layer.animateAlpha(from: 0, to: 1, duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring)
            }
            
            transition.updateFrame(node: audioRecordingTimeNode, frame: audioRecordingTimeFrame)
            
            let dotFrame = CGRect(origin: CGPoint(x: hideOffset.x + leftInset + leftMenuInset + 8.0 + 16.0, y: audioRecordingTimeNode.frame.midY - 5.0), size: CGSize(width: 10.0, height: 10.0))
            
            var animateDotAppearing = false
            let audioRecordingDotView: UIImageView
            if let current = self.audioRecordingDotView {
                audioRecordingDotView = current
                
                transition.updatePosition(layer: audioRecordingDotView.layer, position: dotFrame.center)
            } else {
                animateDotAppearing = true
                audioRecordingDotView = UIImageView()
                audioRecordingDotView.image = generateStretchableFilledCircleImage(diameter: 10.0, color: UIColor(rgb: 0xFF2D55))
                
                self.audioRecordingDotView = audioRecordingDotView
                self.glassBackgroundContainer.contentView.insertSubview(audioRecordingDotView, belowSubview: self.menuButton.view)
                
                let previousDotFrame = CGRect(origin: CGPoint(x: self.textInputContainerBackgroundView.frame.minX + 16.0, y: dotFrame.minY), size: dotFrame.size)
                audioRecordingDotView.center = previousDotFrame.center
                
                transition.updatePosition(layer: audioRecordingDotView.layer, position: dotFrame.center)
            }
            
            audioRecordingDotView.bounds = CGRect(origin: .zero, size: dotFrame.size)
            
            if animateDotAppearing {
                audioRecordingDotView.layer.animateScale(from: 0.3, to: 1, duration: 0.15, delay: 0, removeOnCompletion: false)
            
                audioRecordingDotView.layer.animateAlpha(from: CGFloat(audioRecordingDotView.layer.presentation()?.opacity ?? 0), to: 1, duration: 0.15, delay: 0, completion: { [weak audioRecordingDotView] finished in
                    if finished {
                        let animation = CAKeyframeAnimation(keyPath: "opacity")
                        animation.values = [1.0 as NSNumber, 1.0 as NSNumber, 0.0 as NSNumber]
                        animation.keyTimes = [0.0 as NSNumber, 0.4546 as NSNumber, 0.9091 as NSNumber, 1 as NSNumber]
                        animation.duration = 0.5
                        animation.autoreverses = true
                        animation.repeatCount = Float.infinity
                        
                        audioRecordingDotView?.layer.add(animation, forKey: "recording")
                    }
                })
            }
            
            if hideInfo {
                audioRecordingDotView.layer.removeAllAnimations()
                audioRecordingDotView.layer.animateAlpha(from: CGFloat(audioRecordingDotView.layer.presentation()?.opacity ?? 1), to: 0, duration: 0.15, delay: 0, removeOnCompletion: false)
                audioRecordingTimeNode.layer.animateAlpha(from: CGFloat(audioRecordingTimeNode.layer.presentation()?.opacity ?? 1), to: 0, duration: 0.15, delay: 0, removeOnCompletion: false)
                audioRecordingCancelIndicator.layer.animateAlpha(from: CGFloat(audioRecordingCancelIndicator.layer.presentation()?.opacity ?? 1), to: 0, duration: 0.15, delay: 0, removeOnCompletion: false)
            }
        } else if self.audioRecordingInfoContainerNode != nil {
            self.mediaActionButtons.micButton.audioRecorder = nil
            self.mediaActionButtons.micButton.videoRecordingStatus = nil
            transition.updateAlpha(layer: self.textInputBackgroundNode.layer, alpha: 1.0)
            
            if let audioRecordingInfoContainerNode = self.audioRecordingInfoContainerNode {
                self.audioRecordingInfoContainerNode = nil
                transition.updateAlpha(node: audioRecordingInfoContainerNode, alpha: 0) { [weak audioRecordingInfoContainerNode] _ in
                    audioRecordingInfoContainerNode?.removeFromSupernode()
                }
            }
            
            if let audioRecordingDotView = self.audioRecordingDotView {
                self.audioRecordingDotView = nil
                
                if let audioRecordingRemoveAnimationState = self.audioRecordingRemoveAnimationState, case .recordingToAttachButton = audioRecordingRemoveAnimationState {
                    self.audioRecordingRemoveAnimationState = nil
                    
                    let sourceFrame = audioRecordingDotView.convert(audioRecordingDotView.bounds, to: self.attachmentButtonBackground.contentView)
                    audioRecordingDotView.removeFromSuperview()
                    
                    let dotAnimation = ComponentView<Empty>()
                    let dotAnimationSize = dotAnimation.update(
                        transition: .immediate,
                        component: AnyComponent(LottieComponent(
                            content: LottieComponent.AppBundleContent(name: "BinRed"),
                            color: UIColor(rgb: 0xFF3B30),
                            startingPosition: .begin
                        )),
                        environment: {},
                        containerSize: CGSize(width: 40.0, height: 40.0)
                    )
                    if let dotAnimationView = dotAnimation.view as? LottieComponent.View {
                        self.attachmentButtonBackground.contentView.addSubview(dotAnimationView)
                        dotAnimationView.frame = dotAnimationSize.centered(in: sourceFrame)
                        
                        transition.updatePosition(layer: dotAnimationView.layer, position: self.attachmentButtonBackground.contentView.bounds.center)
                        
                        self.attachmentButtonIcon.isHidden = true
                        dotAnimationView.playOnce(completion: { [weak self, weak dotAnimationView] in
                            guard let self else {
                                return
                            }
                            
                            let transition: ComponentTransition = .easeInOut(duration: 0.2)
                            
                            if let dotAnimationView {
                                transition.setAlpha(view: dotAnimationView, alpha: 0.0, completion: { [weak dotAnimationView] _ in
                                    dotAnimationView?.removeFromSuperview()
                                })
                                transition.setScale(view: dotAnimationView, scale: 0.001)
                            }
                            
                            self.attachmentButtonIcon.isHidden = false
                            transition.animateAlpha(view: self.attachmentButtonIcon, from: 0.0, to: 1.0)
                            transition.animateScale(view: self.attachmentButtonIcon, from: 0.001, to: 1.0)
                        })
                    }
                } else {
                    var dotFrame = audioRecordingDotView.bounds.size.centered(around: audioRecordingDotView.center)
                    dotFrame.origin.x = hideOffset.x + leftInset + textFieldInsets.left + 16.0
                    transition.updatePosition(layer: audioRecordingDotView.layer, position: dotFrame.center)
                    
                    audioRecordingDotView.layer.animateScale(from: 1.0, to: 0.3, duration: 0.15, delay: 0.0, removeOnCompletion: false)
                    audioRecordingDotView.layer.animateAlpha(from: CGFloat(audioRecordingDotView.layer.presentation()?.opacity ?? 1), to: 0.0, duration: 0.15, delay: 0.0, removeOnCompletion: false) { [weak audioRecordingDotView] _ in
                        audioRecordingDotView?.removeFromSuperview()
                    }
                }
            }
            
            if let audioRecordingTimeNode = self.audioRecordingTimeNode {
                self.audioRecordingTimeNode = nil
                
                var audioRecordingTimeFrame = audioRecordingTimeNode.bounds.size.centered(around: audioRecordingTimeNode.position)
                audioRecordingTimeFrame.origin.x = hideOffset.x + leftInset + textFieldInsets.left + 34.0
                transition.updatePosition(layer: audioRecordingTimeNode.layer, position: audioRecordingTimeFrame.center)
                transition.updateTransformScale(node: audioRecordingTimeNode, scale: CGPoint(x: 0.5, y: 0.5))
            }
            
            if let audioRecordingCancelIndicator = self.audioRecordingCancelIndicator {
                self.audioRecordingCancelIndicator = nil
                if transition.isAnimated {
                    audioRecordingCancelIndicator.layer.animateAlpha(from: audioRecordingCancelIndicator.alpha, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { [weak audioRecordingCancelIndicator] _ in
                        audioRecordingCancelIndicator?.removeFromSuperview()
                    })
                } else {
                    audioRecordingCancelIndicator.removeFromSuperview()
                }
            }
        }
        
        if let richTextInputNode = self.richTextInputNode {
            transition.updateAlpha(node: richTextInputNode.asNode, alpha: audioRecordingItemsAlpha)
        }
        // While dictating, the stop button takes the accessory buttons' place.
        let accessoryItemsAlpha: CGFloat = isDictating ? 0.0 : audioRecordingItemsAlpha
        for (_, button) in self.accessoryItemButtons {
            if transition.isAnimated, button.superview != nil, (button.alpha == 0.0) != (accessoryItemsAlpha == 0.0) {
                // It comes and goes out of focus, with a little give, as the field changes round it (a voice draft,
                // dictation).
                let appears = accessoryItemsAlpha > 0.0
                chatInputDictationAnimateBlur(layer: button.layer, from: appears ? 6.0 : 0.0, to: appears ? 0.0 : 6.0, duration: appears ? 0.32 : 0.22)
                if appears {
                    button.layer.animateSpring(from: 0.5 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 88.0)
                } else {
                    button.layer.animateScale(from: 1.0, to: 0.6, duration: 0.22)
                }
            } else if accessoryItemsAlpha > 0.0, button.alpha == 0.0 {
                // Shown again at once: the blur its way out left on it (`chatInputDictationAnimateBlur` keeps a radius it
                // ends on) goes.
                button.layer.filters = nil
            }
            transition.updateAlpha(layer: button.layer, alpha: accessoryItemsAlpha)
        }
        
        leftInset += leftMenuInset
        
        let composeButtonsOffset: CGFloat = 0.0

        var textInputViewRealInsets = UIEdgeInsets()
        if let presentationInterfaceState = self.presentationInterfaceState {
            // Only reserve the action-control slot on the right when the send button is actually shown
            // (same condition that scales it in / shifts the accessory buttons below). When the input is
            // empty the send button is hidden (scaled to ~0), so reserving its width over-insets the field;
            // the right inset then only needs to clear the in-field accessory buttons.
            let sendButtonShown = inputHasText || hasMediaDraft || hasForward || isEditingMedia
            let actionControlsWidth = chatTextInputActionControlsWidth(isAgentLayout: isAgentLayout, agentTextRightReserve: self.agentTextRightReserve, sendButtonShown: sendButtonShown, sendButtonWidth: sendActionButtonsSize.width)
            textInputViewRealInsets = calculateTextFieldRealInsets(presentationInterfaceState: presentationInterfaceState, accessoryButtonsWidth: isAgentLayout ? 0.0 : accessoryButtonsWidth, actionControlsWidth: actionControlsWidth)
            if !sendButtonShown && !isAgentLayout {
                // Empty state: the accessory-button clearance alone still over-insets slightly; trim 10pt more.
                textInputViewRealInsets.right = max(0.0, textInputViewRealInsets.right - 10.0)
            }
        }
        // Over a voice draft the send button is shown: how much wider the text is there than now (0 over one). On every
        // layout, from this layout's own state, as the insets above go to the text view below (the live card reads it
        // with the text view's width in between).
        let voiceDraftActionControlsWidth = chatTextInputActionControlsWidth(isAgentLayout: isAgentLayout, agentTextRightReserve: self.agentTextRightReserve, sendButtonShown: true, sendButtonWidth: sendActionButtonsSize.width)
        let voiceDraftRealInsets = calculateTextFieldRealInsets(presentationInterfaceState: interfaceState, accessoryButtonsWidth: isAgentLayout ? 0.0 : accessoryButtonsWidth, actionControlsWidth: voiceDraftActionControlsWidth)
        let voiceDraftFieldWidthDelta = (textFieldInsets.left + textFieldInsets.right) - (voiceDraftFieldInsets.left + voiceDraftFieldInsets.right)
        self.voiceDraftTextWidthDelta = voiceDraftFieldWidthDelta - ((voiceDraftRealInsets.left + voiceDraftRealInsets.right) - (textInputViewRealInsets.left + textInputViewRealInsets.right))
        
        var contentHeight: CGFloat = 0.0
        
        let alphaTransitionIn: ContainedViewLayoutTransition = transition.isAnimated ? ContainedViewLayoutTransition.animated(duration: 0.15, curve: .easeInOut) : .immediate
        let alphaTransitionOut: ContainedViewLayoutTransition = transition.isAnimated ? ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut) : .immediate
        
        var removedAccessoryPanelView: UIView?
        
        if let currentAccessoryPanel = self.accessoryPanel, currentAccessoryPanel.component.id != accessoryPanel?.id {
            if let panelView = currentAccessoryPanel.view.view as? ChatInputAccessoryPanelView {
                panelView.storedFrameBeforeDismissed = panelView.convert(panelView.bounds, to: nil)
            }
            self.accessoryPanel = nil
            if let accessoryPanelView = currentAccessoryPanel.view.view {
                removedAccessoryPanelView = accessoryPanelView
            }
        }
        
        let textInputWidth = baseWidth - textFieldInsets.left - textFieldInsets.right
        let textInputHeight = panelHeight - textFieldInsets.top - textFieldInsets.bottom
        
        if let accessoryPanel {
            var accessoryPanelTransition = ComponentTransition(transition)
            let accessoryPanelView: ComponentView<ChatInputAccessoryPanelEnvironment>
            if let current = self.accessoryPanel {
                accessoryPanelView = current.view
            } else {
                accessoryPanelTransition = .immediate
                accessoryPanelView = ComponentView()
            }
            self.accessoryPanel = (accessoryPanel, accessoryPanelView)
            
            let accessoryPanelSize = accessoryPanelView.update(
                transition: accessoryPanelTransition,
                component: accessoryPanel.component,
                environment: {
                    ChatInputAccessoryPanelEnvironment(
                        theme: interfaceState.theme,
                        strings: interfaceState.strings,
                        nameDisplayOrder: interfaceState.nameDisplayOrder,
                        dateTimeFormat: interfaceState.dateTimeFormat
                    )
                },
                containerSize: CGSize(width: textInputWidth, height: 10000.0)
            )
            
            let accessoryPanelFrame = CGRect(origin: CGPoint(x: 0.0, y: contentHeight), size: accessoryPanelSize)
            if let accessoryPanelComponentView = accessoryPanelView.view {
                if accessoryPanelComponentView.superview == nil {
                    self.accessoryPanelContainer.addSubview(accessoryPanelComponentView)
                    accessoryPanelComponentView.frame = accessoryPanelFrame.offsetBy(dx: 0.0, dy: self.textInputNodeClippingContainer.frame.minY - accessoryPanelFrame.height)
                    accessoryPanelComponentView.alpha = 0.0
                    
                    if let accessoryPanelComponentView = accessoryPanelComponentView as? ChatInputAccessoryPanelView {
                        self.textInputContainerBackgroundView.maskContentView.addSubview(accessoryPanelComponentView.contentTintView)
                        accessoryPanelComponentView.contentTintView.frame = accessoryPanelFrame.offsetBy(dx: 0.0, dy: self.textInputNodeClippingContainer.frame.minY - accessoryPanelFrame.height)
                        accessoryPanelComponentView.contentTintView.alpha = 0.0
                    }
                }
                transition.updateFrame(view: accessoryPanelComponentView, frame: accessoryPanelFrame)
                alphaTransitionIn.updateAlpha(layer: accessoryPanelComponentView.layer, alpha: 1.0)
                
                if let accessoryPanelComponentView = accessoryPanelComponentView as? ChatInputAccessoryPanelView {
                    transition.updateFrame(view: accessoryPanelComponentView.contentTintView, frame: accessoryPanelFrame)
                    alphaTransitionIn.updateAlpha(layer: accessoryPanelComponentView.contentTintView.layer, alpha: 1.0)
                }
            }
            
            contentHeight += accessoryPanelSize.height
        }
        
        // The field's height once this layout is done (it grows for the text taken from a voice draft, or shrinks back to
        // the draft Undo returns): the draft's waveform goes or comes with it.
        let voiceDraftFieldHeight = contentHeight + textInputHeight + textFieldInsets.bottom + ((isAgentLayout && !isRecording && !isAgentCollapsed) ? self.agentToolbarHeight - self.agentToolbarOverlap : 0.0)
        // Undo is giving the voice draft back: the field's emptied text area (its placeholder) is gone at once.
        var isVoiceDraftReturning = false
        if let _ = interfaceState.interfaceState.mediaDraftState {
            let mediaPreviewPanelFrame = CGRect(origin: CGPoint(x: 0.0, y: contentHeight), size: CGSize(width: chatTextInputMediaPreviewWidth(fieldWidth: textInputWidth, sendButtonWidth: sendActionButtonsSize.width), height: 40.0))
            var mediaPreviewPanelTransition = transition

            let mediaPreviewPanelNode: ChatRecordingPreviewInputPanelNodeImpl
            if let current = self.mediaPreviewPanelNode {
                mediaPreviewPanelNode = current
            } else {
                mediaPreviewPanelTransition = .immediate
                mediaPreviewPanelNode = ChatRecordingPreviewInputPanelNodeImpl(theme: interfaceState.theme)
                mediaPreviewPanelNode.context = self.context
                mediaPreviewPanelNode.chatControllerInteraction = self.chatControllerInteraction
                mediaPreviewPanelNode.interfaceInteraction = self.interfaceInteraction
                // A voice message written out over the field loses the words of what is trimmed off.
                mediaPreviewPanelNode.voiceTrimUpdated = { [weak self] start, end, isFinal in
                    self?.dictationStorage?.voiceTrimUpdated(start: start, end: end, isFinal: isFinal)
                }
                self.mediaPreviewPanelNode = mediaPreviewPanelNode
                mediaPreviewPanelNode.alpha = 0.0
                mediaPreviewPanelNode.frame = mediaPreviewPanelFrame

                self.textInputContainerBackgroundView.contentView.addSubview(mediaPreviewPanelNode.view)
                mediaPreviewPanelNode.tintMaskView.alpha = 0.0
                mediaPreviewPanelNode.tintMaskView.frame = mediaPreviewPanelFrame
                self.textInputContainerBackgroundView.maskContentView.addSubview(mediaPreviewPanelNode.tintMaskView)
                if self.dictationStorage?.takeVoiceDraftReturn() == true {
                    isVoiceDraftReturning = true
                    mediaPreviewPanelNode.alpha = 1.0
                    mediaPreviewPanelNode.tintMaskView.alpha = 1.0
                }
                let previousFieldHeight = self.textInputContainerBackgroundView.bounds.height
                if isVoiceDraftReturning, self.dictationStorage?.gatherVoiceDraft(mediaPreviewPanelNode.view, tintMaskView: mediaPreviewPanelNode.tintMaskView, frame: mediaPreviewPanelFrame, in: self.textInputContainerBackgroundView.contentView, below: self.textInputNodeClippingContainer, offset: previousFieldHeight - voiceDraftFieldHeight, transition: transition) == true {
                    // Undo gave the voice back: its waveform gathers in its place out of the dust it broke up into.
                } else if isVoiceDraftReturning {
                    // Undo gave the voice back: as the field shrinks back to it, its waveform comes back up into the
                    // field from under the field's bottom edge (the text going up out of the field), cut off by the
                    // field's edges on the way, coming into focus.
                    let offset = previousFieldHeight - mediaPreviewPanelFrame.minY
                    let previewLayer = mediaPreviewPanelNode.view.layer
                    previewLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3, delay: 0.05)
                    chatInputDictationAnimateBlur(layer: previewLayer, from: 8.0, to: 0.0, duration: 0.4)
                    for view in [mediaPreviewPanelNode.view, mediaPreviewPanelNode.tintMaskView] {
                        let mask = CALayer()
                        mask.backgroundColor = UIColor.black.cgColor
                        mask.frame = CGRect(x: -mediaPreviewPanelFrame.minX - 20.0, y: -previousFieldHeight, width: textInputWidth + 40.0, height: previousFieldHeight)
                        view.layer.mask = mask
                        transition.updateFrame(layer: mask, frame: CGRect(x: -mediaPreviewPanelFrame.minX - 20.0, y: -mediaPreviewPanelFrame.minY, width: textInputWidth + 40.0, height: voiceDraftFieldHeight))
                        transition.animatePositionAdditive(layer: view.layer, offset: CGPoint(x: 0.0, y: offset), completion: { [weak view, weak mask] _ in
                            if let view, view.layer.mask === mask {
                                view.layer.mask = nil
                            }
                        })
                    }
                }
            }
            transition.updateAlpha(node: mediaPreviewPanelNode, alpha: 1.0)
            transition.updateFrame(node: mediaPreviewPanelNode, frame: mediaPreviewPanelFrame)
            transition.updateAlpha(layer: mediaPreviewPanelNode.tintMaskView.layer, alpha: 1.0)
            transition.updateFrame(view: mediaPreviewPanelNode.tintMaskView, frame: mediaPreviewPanelFrame)
            
            let _ = mediaPreviewPanelNode.updateLayout(width: mediaPreviewPanelFrame.width, leftInset: 0.0, rightInset: 0.0, bottomInset: 0.0, additionalSideInsets: UIEdgeInsets(), maxHeight: 40.0, maxOverlayHeight: 40.0, isSecondary: false, transition: mediaPreviewPanelTransition, interfaceState: interfaceState, metrics: metrics, deviceMetrics: deviceMetrics, isMediaInputExpanded: false)
        } else if let mediaPreviewPanelNode = self.mediaPreviewPanelNode {
            self.mediaPreviewPanelNode = nil
            let mediaPreviewPanelView = mediaPreviewPanelNode.view
            let mediaPreviewPanelNodeTintMaskView = mediaPreviewPanelNode.tintMaskView
            let pushesOut = self.dictationStorage?.takeVoiceDraftPushOut() == true && transition.isAnimated
            let previousFieldHeight = self.textInputContainerBackgroundView.bounds.height
            if pushesOut, self.dictationStorage?.dissolveVoiceDraft(mediaPreviewPanelView, in: self.textInputContainerBackgroundView.contentView, below: self.textInputNodeClippingContainer, offset: voiceDraftFieldHeight - previousFieldHeight, transition: transition) == true {
                // The voice's text came down into the field: its waveform breaks up into dust where it was (a copy of
                // it does, behind the text), so the waveform itself goes at once.
                mediaPreviewPanelView.removeFromSuperview()
                mediaPreviewPanelNodeTintMaskView.removeFromSuperview()
            } else if pushesOut {
                // The voice's text came down into the field from above: it pushes the waveform out of the field's
                // bottom edge (the field grows up as much as the waveform goes down in it), cut off by the field's
                // edges on the way, going out of focus and fading rather than being cut off.
                let previewLayer = mediaPreviewPanelView.layer
                previewLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.32, delay: 0.04, removeOnCompletion: false)
                chatInputDictationAnimateBlur(layer: previewLayer, from: 0.0, to: 8.0, duration: 0.3)
                for view in [mediaPreviewPanelView, mediaPreviewPanelNodeTintMaskView] {
                    let frame = view.frame
                    let mask = CALayer()
                    mask.backgroundColor = UIColor.black.cgColor
                    mask.frame = CGRect(x: -frame.minX - 20.0, y: -frame.minY, width: textInputWidth + 40.0, height: previousFieldHeight)
                    view.layer.mask = mask
                    let target = CGRect(origin: CGPoint(x: frame.minX, y: voiceDraftFieldHeight), size: frame.size)
                    transition.updateFrame(layer: mask, frame: CGRect(x: -frame.minX - 20.0, y: -voiceDraftFieldHeight, width: textInputWidth + 40.0, height: voiceDraftFieldHeight))
                    transition.updateFrame(view: view, frame: target, completion: { [weak view] _ in
                        view?.removeFromSuperview()
                    })
                }
            } else {
                transition.updateAlpha(layer: mediaPreviewPanelView.layer, alpha: 0.0, completion: { [weak mediaPreviewPanelView] _ in
                    mediaPreviewPanelView?.removeFromSuperview()
                })
                transition.updateAlpha(layer: mediaPreviewPanelNodeTintMaskView.layer, alpha: 0.0, completion: { [weak mediaPreviewPanelNodeTintMaskView] _ in
                    mediaPreviewPanelNodeTintMaskView?.removeFromSuperview()
                })
            }
        }
        
        let textFieldTopContentOffset = contentHeight + ((isAgentLayout && !isAgentCollapsed) ? self.agentTextTopOffset : 0.0)
        
        contentHeight += textInputHeight
        contentHeight += textFieldInsets.bottom
        if isAgentLayout {
            if !isRecording && !isAgentCollapsed {
                contentHeight += self.agentToolbarHeight - self.agentToolbarOverlap
            }
        }
        
        let previousTextInputContainerBackgroundFrame = self.textInputContainerBackgroundView.frame
        let textInputContainerBackgroundFrame = CGRect(x: hideOffset.x + leftInset + textFieldInsets.left, y: hideOffset.y + textFieldInsets.top, width: textInputWidth, height: contentHeight)
        let textInputFrame = textInputContainerBackgroundFrame
        
        transition.updateFrame(view: self.accessoryPanelContainer, frame: CGRect(origin: CGPoint(), size: textInputContainerBackgroundFrame.size))
        transition.updateFrame(view: self.textInputContainerBackgroundView, frame: textInputContainerBackgroundFrame)
        
        self.updateCounterTextNode(backgroundSize: textInputContainerBackgroundFrame.size, transition: transition)
        
        // The field's glass on the very curve its frame moves on (a custom spring stays that spring): what is in it (the
        // send button at its trailing end) moves on that curve, and would be cut off by a shape lagging behind.
        let textInputContainerBackgroundTransition = chatInputDictationComponentTransition(transition)
        let isTextInputGlassInteractive = !(isAgentLayout && self.isAgentMenuActive)
        self.textInputContainerBackgroundView.update(size: textInputContainerBackgroundFrame.size, cornerRadius: (isAgentLayout && !isAgentCollapsed) ? 20.0 : floor(minimalInputHeight * 0.5), isDark: interfaceState.theme.overallDarkAppearance, tintColor: defaultGlassTintColor, isInteractive: isTextInputGlassInteractive, transition: textInputContainerBackgroundTransition)
        if isTextInputGlassInteractive != self.isTextInputGlassInteractive {
            self.isTextInputGlassInteractive = isTextInputGlassInteractive
            // UIKit's stretch (`_UIFlexInteraction`) follows neither change of the effect on an effect view: it stays
            // after the effect turns non-interactive, and does not come back when it turns interactive again. A new
            // effect view, made with the effect as it now is, has it or not.
            self.textInputContainerBackgroundView.renewNativeView()
        }
        
        transition.updateFrame(layer: self.textInputBackgroundNode.layer, frame: textInputContainerBackgroundFrame)
        transition.updateAlpha(node: self.textInputBackgroundNode, alpha: audioRecordingItemsAlpha)
        
        self.updateAgentToolbar(isAgentLayout: isAgentLayout, isCollapsed: isAgentCollapsed, containerSize: textInputContainerBackgroundFrame.size, interfaceState: interfaceState, glassTintColor: defaultGlassTintColor, isEnabled: isMediaEnabled && !isRecording, alpha: (isRecording ? 0.0 : 1.0) * audioRecordingItemsAlpha, transition: transition)
        
        if let removedAccessoryPanelView {
            if let removedAccessoryPanelView = removedAccessoryPanelView as? ChatInputAccessoryPanelView {
                let contentTintView = removedAccessoryPanelView.contentTintView
                transition.updateFrame(view: contentTintView, frame: CGRect(origin: CGPoint(x: contentTintView.frame.minX, y: textFieldTopContentOffset - contentTintView.bounds.height), size: contentTintView.bounds.size))
                alphaTransitionOut.updateAlpha(layer: contentTintView.layer, alpha: 0.0, completion: { [weak contentTintView] _ in
                    contentTintView?.removeFromSuperview()
                })
            }
            transition.updateFrame(view: removedAccessoryPanelView, frame: CGRect(origin: CGPoint(x: removedAccessoryPanelView.frame.minX, y: textFieldTopContentOffset - removedAccessoryPanelView.bounds.height), size: removedAccessoryPanelView.bounds.size))
            alphaTransitionOut.updateAlpha(layer: removedAccessoryPanelView.layer, alpha: 0.0, completion: { [weak removedAccessoryPanelView] _ in
                removedAccessoryPanelView?.removeFromSuperview()
            })
        }
        
        var hasSendAsButton = false
        if let sendAsPeers = interfaceState.sendAsPeers, !sendAsPeers.isEmpty && interfaceState.editMessageState == nil {
            hasSendAsButton = true
        }
        
        var actualTextInputViewInternalInsets = self.textInputViewInternalInsets
        if self.isAgentLayout {
            actualTextInputViewInternalInsets.left += self.isAgentCollapsed ? self.agentCollapsedTextLeftOffset : self.agentTextLeftOffset
        }
        if hasSendAsButton {
            actualTextInputViewInternalInsets.left += 31.0
        }
        
        let textFieldFrame = CGRect(origin: CGPoint(x: actualTextInputViewInternalInsets.left, y: actualTextInputViewInternalInsets.top + textFieldTopContentOffset), size: CGSize(width: textInputFrame.size.width - (actualTextInputViewInternalInsets.left + actualTextInputViewInternalInsets.right), height: textInputHeight - actualTextInputViewInternalInsets.top - actualTextInputViewInternalInsets.bottom))
        let textInputNodeClippingContainerFrame = CGRect(origin: CGPoint(x: textFieldFrame.minX - actualTextInputViewInternalInsets.left, y: textFieldFrame.minY - actualTextInputViewInternalInsets.top), size: CGSize(width: textFieldFrame.width + actualTextInputViewInternalInsets.left + actualTextInputViewInternalInsets.right,  height: textFieldFrame.height + actualTextInputViewInternalInsets.top + actualTextInputViewInternalInsets.bottom))
        let shouldUpdateLayout = textInputNodeClippingContainerFrame.size != self.textInputNodeClippingContainer.frame.size
        transition.updateFrame(view: self.textInputNodeClippingContainer, frame: textInputNodeClippingContainerFrame)
        if let richTextInputNode = self.richTextInputNode {
            // Passive full-size container: track the clipping container so the editor child
            // (positioned at its own frame below) is contained for rendering and hit-testing.
            transition.updateFrame(node: richTextInputNode.asNode, frame: CGRect(origin: CGPoint(), size: textInputNodeClippingContainerFrame.size))
        }

        transition.updateFrame(view: self.textInputSeparator, frame: CGRect(origin: CGPoint(x: 15.0, y: textFieldTopContentOffset - UIScreenPixel), size: CGSize(width: textFieldFrame.width, height: UIScreenPixel)))
        self.textInputSeparator.backgroundColor = interfaceState.theme.chat.inputPanel.inputPlaceholderColor
        transition.updateAlpha(layer: self.textInputSeparator.layer, alpha: isTextFieldOverflow ? 1.0 : 0.0)
        
        let actualTextFieldFrame = CGRect(origin: CGPoint(x: actualTextInputViewInternalInsets.left, y: actualTextInputViewInternalInsets.top), size: textFieldFrame.size)
        self.textInputNodeLayout = (actualTextFieldFrame, textInputViewRealInsets)
            
        if let richTextInputNode = self.richTextInputNode {
            richTextInputNode.textContainerInset = textInputViewRealInsets
            richTextInputNode.textFieldFrame = actualTextFieldFrame
            // THE pass that applies the field's new height, so it is the one the caret's visibility
            // depends on: the editor no longer scrolls on its own when the content grows, and the
            // reveal here is computed against the height being applied rather than the one on screen.
            // `.immediate` because the panel is already animating that height — animating the offset
            // inside it would animate the text twice.
            richTextInputNode.updateLayout(size: textFieldFrame.size, caretReveal: .ifNeeded(.immediate))
            self.updateInputField(textInputFrame: textFieldFrame, transition: ComponentTransition(transition))
            if shouldUpdateLayout {
                richTextInputNode.layoutInputField()
            }
        }
        
        // An inline bot's placeholder: laid out below, once the field's buttons are, which it must end before.
        let contextPlaceholder: NSAttributedString? = (interfaceState.slowmodeState == nil || isScheduledMessages) ? interfaceState.inputTextPanelState.contextPlaceholder : nil
        if contextPlaceholder == nil, let contextPlaceholderNode = self.contextPlaceholderNode {
            self.contextPlaceholderNode = nil
            contextPlaceholderNode.removeFromSupernode()
            self.textPlaceholderNode.alpha = 1.0 * placeholderColor.alpha
        }
        
        if let slowmodeState = interfaceState.slowmodeState, !isScheduledMessages && rightSlowModeInset.isZero {
            let slowmodePlaceholderNode: ChatTextInputSlowmodePlaceholderNode
            if let current = self.slowmodePlaceholderNode {
                slowmodePlaceholderNode = current
            } else {
                slowmodePlaceholderNode = ChatTextInputSlowmodePlaceholderNode(theme: interfaceState.theme)
                self.slowmodePlaceholderNode = slowmodePlaceholderNode
                self.textInputContainerBackgroundView.contentView.insertSubview(slowmodePlaceholderNode.view, aboveSubview: self.textPlaceholderNode.view)
            }
            let placeholderFrame = CGRect(origin: CGPoint(x: actualTextInputViewInternalInsets.left, y: textFieldInsets.top + actualTextInputViewInternalInsets.top + textInputViewRealInsets.top + UIScreenPixel + textFieldTopContentOffset), size: CGSize(width: width - leftInset - rightInset - textFieldInsets.left - textFieldInsets.right - actualTextInputViewInternalInsets.left - actualTextInputViewInternalInsets.right - accessoryButtonsWidth, height: 30.0))
            slowmodePlaceholderNode.updateTheme(interfaceState.theme)
            slowmodePlaceholderNode.updateState(slowmodeState)
            if slowmodePlaceholderNode.bounds.isEmpty {
                slowmodePlaceholderNode.frame = placeholderFrame
            } else {
                transition.updateFrame(node: slowmodePlaceholderNode, frame: placeholderFrame)
            }
            slowmodePlaceholderNode.alpha = audioRecordingItemsAlpha
            slowmodePlaceholderNode.updateLayout(size: placeholderFrame.size)
        } else if let slowmodePlaceholderNode = self.slowmodePlaceholderNode {
            self.slowmodePlaceholderNode = nil
            slowmodePlaceholderNode.removeFromSupernode()
        }

        if (interfaceState.slowmodeState != nil && rightSlowModeInset.isZero && !isScheduledMessages && interfaceState.editMessageState == nil) || interfaceState.inputTextPanelState.contextPlaceholder != nil {
            self.textPlaceholderNode.isHidden = true
            self.slowmodePlaceholderNode?.isHidden = inputHasActualText
        } else {
            self.textPlaceholderNode.isHidden = inputHasActualText
            self.slowmodePlaceholderNode?.isHidden = true
        }
        
        var nextButtonTopRight = CGPoint(x: textInputContainerBackgroundFrame.width - accessoryButtonInset, y: textInputContainerBackgroundFrame.height - minimalInputHeight)
        if isAgentLayout {
            let firstButtonWidth = self.accessoryItemButtons.last?.1.buttonWidth ?? 0.0
            let rowMidY = isAgentCollapsed ? textInputContainerBackgroundFrame.height * 0.5 : textInputContainerBackgroundFrame.height - self.agentToolbarHeight * 0.5
            // The emoji button stands 7pt from the send capsule, or, closer, from the mic's narrower glyph.
            let emojiCenterInset: CGFloat = sendButtonIsLaidOut ? 68.5 : 61.0
            nextButtonTopRight = CGPoint(x: textInputContainerBackgroundFrame.width - emojiCenterInset + firstButtonWidth * 0.5, y: floor(rowMidY - minimalInputHeight * 0.5))
        } else if self.extendedSearchLayout {
            nextButtonTopRight.x -= 46.0
        } else if hasSlowmodeButton {
        } else if inputHasText || hasMediaDraft || hasForward || isEditingMedia {
            nextButtonTopRight.x -= sendActionButtonsSize.width
        }
        // Dictation's stop button stands where the field's last accessory button (32 pt wide) puts its glyph.
        let dictationAccessoryFrame = CGRect(x: nextButtonTopRight.x - 33.0, y: nextButtonTopRight.y, width: 34.0, height: minimalInputHeight)
        var previousAccessoryButtonFrame: CGRect?
        for (item, button) in self.accessoryItemButtons.reversed() {
            let isStackedButton = self.supportTemplatesButtonIsStacked && item.key == .supportTemplates
            let buttonSize = CGSize(width: button.buttonWidth, height: isStackedButton ? 26.0 : minimalInputHeight)
            // On its way out of sight (a voice draft takes the field) it goes as it is, rather than turning into the next
            // state's icon as it fades (emoji into stickers): it catches up once it is gone. In sight is what is on
            // screen: a layout during the fade finds it transparent already.
            let isOnScreen = button.superview != nil && (button.layer.presentation()?.opacity ?? Float(button.alpha)) > 0.01
            if accessoryItemsAlpha == 0.0 && isOnScreen {
                self.updateAccessoryIconOnceHidden(button, attempt: 0)
            } else {
                button.updateLayout(item: item, size: buttonSize)
            }
            button.setSupportTemplatesIsOpen(self.supportTemplatesPanelIsOpen, animated: false)
            var buttonFrame = CGRect(origin: CGPoint(x: nextButtonTopRight.x - buttonSize.width, y: nextButtonTopRight.y + floor((minimalInputHeight - buttonSize.height) / 2.0)), size: buttonSize)
            if isStackedButton, let previousAccessoryButtonFrame {
                buttonFrame = CGRect(origin: CGPoint(x: floor(previousAccessoryButtonFrame.midX - buttonSize.width / 2.0), y: floor(previousAccessoryButtonFrame.midY - 26.0 - buttonSize.height / 2.0)), size: buttonSize)
            }
            previousAccessoryButtonFrame = buttonFrame
            if button.superview == nil {
                self.textInputContainerBackgroundView.contentView.addSubview(button)
                button.frame = buttonFrame.offsetBy(dx: -additionalOffset, dy: 0.0)
                transition.updateFrame(layer: button.layer, frame: buttonFrame)
                if animatedTransition {
                    button.layer.animateAlpha(from: 0.0, to: accessoryItemsAlpha, duration: 0.25)
                    button.layer.animateScale(from: 0.2, to: 1.0, duration: 0.25)
                }
            } else {
                transition.updateFrame(layer: button.layer, frame: buttonFrame)
            }
            transition.updateAlpha(layer: button.layer, alpha: accessoryItemsAlpha)
            if isStackedButton {
                continue
            }
            nextButtonTopRight.x -= buttonSize.width
            nextButtonTopRight.x -= accessoryButtonSpacing
            switch item.key {
            case .input:
                nextButtonTopRight.x += 2.0
            default:
                break
            }
        }
        
        self.currentTextInputBackgroundWidthOffset = textInputBackgroundWidthOffset
        
        // The typed text in a clear colour, then the placeholder: one line that ends where the field's buttons begin (the
        // search layout's clear button, the send button, the accessory buttons), as the field's own placeholder does.
        if let contextPlaceholder {
            let placeholderLayout = TextNode.asyncLayout(self.contextPlaceholderNode)
            let contextPlaceholder = NSMutableAttributedString(attributedString: contextPlaceholder)
            contextPlaceholder.addAttribute(.foregroundColor, value: placeholderColor.withAlphaComponent(1.0), range: NSRange(location: 0, length: contextPlaceholder.length))
            let (placeholderSize, placeholderApply) = placeholderLayout(TextNodeLayoutArguments(attributedString: contextPlaceholder, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: chatTextInputPlaceholderMaxWidth(textLeftInset: actualTextInputViewInternalInsets.left, buttonsMinX: nextButtonTopRight.x), height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            let tintContextPlaceholder = NSMutableAttributedString(attributedString: contextPlaceholder)
            tintContextPlaceholder.addAttribute(.foregroundColor, value: UIColor.black, range: NSRange(location: 0, length: tintContextPlaceholder.length))
            let contextPlaceholderNode = placeholderApply()
            if let currentContextPlaceholderNode = self.contextPlaceholderNode, currentContextPlaceholderNode !== contextPlaceholderNode {
                self.contextPlaceholderNode = nil
                currentContextPlaceholderNode.removeFromSupernode()
            }
            
            if self.contextPlaceholderNode !== contextPlaceholderNode {
                contextPlaceholderNode.displaysAsynchronously = false
                contextPlaceholderNode.isUserInteractionEnabled = false
                self.contextPlaceholderNode = contextPlaceholderNode
                self.textInputContainerBackgroundView.contentView.insertSubview(contextPlaceholderNode.view, aboveSubview: self.textPlaceholderNode.view)
            }
            
            let _ = placeholderApply()
            
            let placeholderTransition: ContainedViewLayoutTransition
            if placeholderSize.size.width == contextPlaceholderNode.frame.width {
                placeholderTransition = transition
            } else {
                placeholderTransition = .immediate
            }
            // On the text's line, as the field's own placeholder (`textPlaceholderFrame`): under whatever sits above the
            // field (a reply / edit panel), in the field's container, which already has the panel's hide offset.
            placeholderTransition.updateFrame(node: contextPlaceholderNode, frame: CGRect(origin: CGPoint(x: actualTextInputViewInternalInsets.left, y: actualTextInputViewInternalInsets.top + textInputViewRealInsets.top + UIScreenPixel + textFieldTopContentOffset), size: placeholderSize.size))
            contextPlaceholderNode.view.setMonochromaticEffect(tintColor: placeholderColor)
            contextPlaceholderNode.alpha = audioRecordingItemsAlpha * placeholderColor.alpha
        }
        
        let textPlaceholderSize: CGSize
        let textPlaceholderMaxWidth: CGFloat = isAgentLayout ? max(1.0, textInputContainerBackgroundFrame.width - actualTextInputViewInternalInsets.left - actualTextInputViewInternalInsets.right - (isAgentCollapsed ? self.agentTextRightReserve : 0.0)) : chatTextInputPlaceholderMaxWidth(textLeftInset: actualTextInputViewInternalInsets.left, buttonsMinX: nextButtonTopRight.x)
        
        if let updatedPlaceholder {
            self.basePlaceholder = (updatedPlaceholder, placeholderHasStar)
        }
        if let listeningPlaceholder = self.dictationStorage?.placeholderOverride(strings: interfaceState.strings) {
            if self.currentPlaceholder != listeningPlaceholder {
                updatedPlaceholder = listeningPlaceholder
                placeholderHasStar = false
            }
        } else if let basePlaceholder = self.basePlaceholder, self.currentPlaceholder != basePlaceholder.text {
            updatedPlaceholder = basePlaceholder.text
            placeholderHasStar = basePlaceholder.hasStar
        }
        if (updatedPlaceholder != nil && self.currentPlaceholder != updatedPlaceholder) || themeUpdated || fontSizeUpdated {
            let currentPlaceholder = updatedPlaceholder ?? self.currentPlaceholder ?? ""
            self.currentPlaceholder = currentPlaceholder
            let baseFontSize = chatTextInputBaseFontSize(for: interfaceState.fontSize)
            
            let attributedPlaceholder = NSMutableAttributedString(string: currentPlaceholder, font: Font.regular(baseFontSize), textColor: placeholderColor.withAlphaComponent(1.0))
            if placeholderHasStar, let range = attributedPlaceholder.string.range(of: "#") {
                attributedPlaceholder.addAttribute(.attachment, value: PresentationResourcesChat.chatPlaceholderStarIcon(interfaceState.theme)!, range: NSRange(range, in: attributedPlaceholder.string))
                attributedPlaceholder.addAttribute(.foregroundColor, value: placeholderColor.withAlphaComponent(1.0), range: NSRange(range, in: attributedPlaceholder.string))
                attributedPlaceholder.addAttribute(.baselineOffset, value: 1.0, range: NSRange(range, in: attributedPlaceholder.string))
            }
            
            self.textPlaceholderNode.attributedText = attributedPlaceholder
            self.textPlaceholderNode.view.setMonochromaticEffect(tintColor: placeholderColor)
            
            self.richTextInputNode?.inputAccessibilityHint = currentPlaceholder
                        
            if transition.isAnimated, let snapshotView = self.textPlaceholderNode.view.snapshotView(afterScreenUpdates: false) {
                snapshotView.frame = self.textPlaceholderNode.frame
                self.textPlaceholderNode.view.superview?.insertSubview(snapshotView, aboveSubview: self.textPlaceholderNode.view)
                snapshotView.layer.animateAlpha(from: snapshotView.alpha, to: 0.0, duration: 0.22, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                    snapshotView?.removeFromSuperview()
                })
                self.textPlaceholderNode.layer.animateAlpha(from: 0.0, to: self.textPlaceholderNode.alpha, duration: 0.18)
            }
            
            let placeholderSize = self.textPlaceholderNode.updateLayout(CGSize(width: textPlaceholderMaxWidth, height: CGFloat.greatestFiniteMagnitude))
            
            textPlaceholderSize = placeholderSize
        } else {
            textPlaceholderSize = self.textPlaceholderNode.updateLayout(CGSize(width: textPlaceholderMaxWidth, height: CGFloat.greatestFiniteMagnitude))
        }
        
        let textPlaceholderFrame: CGRect
        if sendingTextDisabled {
            textPlaceholderFrame = CGRect(origin: CGPoint(x: floor((textInputContainerBackgroundFrame.width - textPlaceholderSize.width) / 2.0), y: actualTextInputViewInternalInsets.top + textInputViewRealInsets.top + UIScreenPixel + textFieldTopContentOffset), size: textPlaceholderSize)
            
            let textLockIconNode: ASImageNode
            var textLockIconTransition = transition
            if let current = self.textLockIconNode {
                textLockIconNode = current
            } else {
                textLockIconTransition = .immediate
                textLockIconNode = ASImageNode()
                self.textLockIconNode = textLockIconNode
                self.textPlaceholderNode.addSubnode(textLockIconNode)
            }
            if textLockIconNode.image == nil || themeUpdated {
                textLockIconNode.image = generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Accessory Panels/TextLockIcon"), color: interfaceState.theme.chat.inputPanel.inputPlaceholderColor)
            }
            
            if let image = textLockIconNode.image {
                textLockIconTransition.updateFrame(node: textLockIconNode, frame: CGRect(origin: CGPoint(x: -image.size.width - 4.0, y: floor((textPlaceholderFrame.height - image.size.height) / 2.0)), size: image.size))
            }
        } else {
            textPlaceholderFrame = CGRect(origin: CGPoint(x: actualTextInputViewInternalInsets.left, y: actualTextInputViewInternalInsets.top + textInputViewRealInsets.top + UIScreenPixel + textFieldTopContentOffset), size: textPlaceholderSize)
            
            if let textLockIconNode = self.textLockIconNode {
                self.textLockIconNode = nil
                textLockIconNode.removeFromSupernode()
            }
        }
        transition.updateFrame(node: self.textPlaceholderNode, frame: textPlaceholderFrame)
        
        
        let sendAsButtonFrame = CGRect(origin: CGPoint(x: 3.0, y: textInputContainerBackgroundFrame.height - 3.0 - 34.0), size: CGSize(width: 34.0, height: 34.0))
        let sendAsAvatarButtonAlpha: CGFloat = audioRecordingItemsAlpha * (displaySendAsAvatarButton ? 1.0 : 0.0)
        transition.updatePosition(node: self.sendAsAvatarButtonNode, position: sendAsButtonFrame.center)
        transition.updateBounds(node: self.sendAsAvatarButtonNode, bounds: CGRect(origin: CGPoint(), size: sendAsButtonFrame.size))
        transition.updateAlpha(layer: self.sendAsAvatarButtonNode.layer, alpha: sendAsAvatarButtonAlpha)
        transition.updateTransformScale(layer: self.sendAsAvatarButtonNode.layer, scale: sendAsAvatarButtonAlpha == 0.0 ? 0.001 : 1.0)
        transition.updateFrame(node: self.sendAsAvatarContainerNode, frame: CGRect(origin: CGPoint(), size: sendAsButtonFrame.size))
        transition.updateFrame(node: self.sendAsAvatarReferenceNode, frame: CGRect(origin: CGPoint(), size: sendAsButtonFrame.size))
        transition.updatePosition(node: self.sendAsAvatarNode, position: CGRect(origin: CGPoint(), size: sendAsButtonFrame.size).center)
        transition.updateBounds(node: self.sendAsAvatarNode, bounds: CGRect(origin: CGPoint(), size: sendAsButtonFrame.size))
        self.sendAsAvatarNode.updateSize(size: sendAsButtonFrame.size)
        ComponentTransition(transition).setPosition(view: self.sendAsCloseIconView, position: CGRect(origin: CGPoint(), size: sendAsButtonFrame.size).center)
        ComponentTransition(transition).setBounds(view: self.sendAsCloseIconView, bounds: CGRect(origin: CGPoint(), size: sendAsButtonFrame.size))
        self.sendAsAvatarButtonNode.isUserInteractionEnabled = hasSendAsButton
        
        if interfaceState.showSendAsPeers {
            transition.updateTransformScale(layer: self.sendAsCloseIconView.layer, scale: 1.0)
            transition.updateAlpha(layer: self.sendAsCloseIconView.layer, alpha: 1.0)
            
            transition.updateTransformScale(node: self.sendAsAvatarNode, scale: 0.001)
            transition.updateAlpha(node: self.sendAsAvatarNode, alpha: 0.0)
        } else {
            transition.updateTransformScale(layer: self.sendAsCloseIconView.layer, scale: 0.001)
            transition.updateAlpha(layer: self.sendAsCloseIconView.layer, alpha: 0.0)
            
            transition.updateTransformScale(node: self.sendAsAvatarNode, scale: 1.0)
            transition.updateAlpha(node: self.sendAsAvatarNode, alpha: 1.0)
        }
        
        let textPlaceholderAlpha: CGFloat = audioRecordingItemsAlpha * placeholderColor.alpha
        if isVoiceDraftReturning {
            self.textPlaceholderNode.layer.removeAnimation(forKey: "opacity")
            self.textPlaceholderNode.alpha = textPlaceholderAlpha
        } else {
            transition.updateAlpha(node: self.textPlaceholderNode, alpha: textPlaceholderAlpha)
        }

        if let removeAccessoryButtons {
            for button in removeAccessoryButtons {
                let buttonFrame = CGRect(origin: CGPoint(x: button.frame.origin.x + additionalOffset, y: textInputFrame.maxY - minimalInputHeight), size: button.frame.size)
                transition.updateFrame(layer: button.layer, frame: buttonFrame)
                let alphaTransition: ContainedViewLayoutTransition = .animated(duration: 0.25, curve: .easeInOut)
                button.layer.animateScale(from: 1.0, to: 0.2, duration: 0.25, removeOnCompletion: false)
                chatInputDictationAnimateBlur(layer: button.layer, from: 0.0, to: 6.0, duration: 0.22)
                alphaTransition.updateAlpha(layer: button.layer, alpha: 0.0)
                DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.25 * UIView.animationDurationFactor(), execute: { [weak button] in
                    if let button {
                        button.removeFromSuperview()
                        button.tintMask.removeFromSuperview()
                    }
                })
            }
        }
        
        // Recording or collapsed, there is no row and the mic stays at the container's right end, centred in what is left.
        let agentRowMidY = (isRecording || isAgentCollapsed) ? textInputContainerBackgroundFrame.midY : textInputContainerBackgroundFrame.maxY - self.agentToolbarHeight * 0.5
        var mediaActionButtonsFrame = CGRect(origin: CGPoint(x: textInputContainerBackgroundFrame.maxX + 6.0, y: textInputContainerBackgroundFrame.maxY - mediaActionButtonsSize.height), size: mediaActionButtonsSize)
        let mediaActionButtonsHidden = inputHasText || self.extendedSearchLayout || hasMediaDraft || interfaceState.interfaceState.forwardMessageIds != nil || hasSlowmodeButton || isEditingMedia
        if isAgentLayout {
            mediaActionButtonsFrame.origin = CGPoint(x: textInputContainerBackgroundFrame.maxX - 25.0 - mediaActionButtonsSize.width * 0.5, y: floor(agentRowMidY - mediaActionButtonsSize.height * 0.5))
        } else if mediaActionButtonsHidden {
            mediaActionButtonsFrame.origin.x = width + 8.0
        }
        // In the agent layout the mic and send buttons sit inside the input container, so they go on its glass and
        // follow it when it is pressed and stretches. Their frames stay in the panel's space and are offset into it.
        let mediaActionButtonsParent: UIView = isAgentLayout ? self.textInputContainerBackgroundView.contentView : self.glassBackgroundContainer.contentView
        let mediaActionButtonsOffset: CGPoint = isAgentLayout ? textInputContainerBackgroundFrame.origin : CGPoint()
        var mediaActionButtonsTransition = transition
        if self.mediaActionButtons.view.superview !== mediaActionButtonsParent {
            mediaActionButtonsParent.addSubview(self.mediaActionButtons.view)
            mediaActionButtonsTransition = .immediate
        }
        // The send button sits inside the input container in every layout (at its trailing end), on its glass, so that
        // it goes with the glass as that gives under a finger (a drag on a voice draft's trim handles, a tap in the
        // text). Except where it is live glass of its own (bubble-free mode, outside the agent layout): live glass in a
        // glass's content renders nothing, so that one stays on the panel's glass, as it was.
        let sendActionButtonsInField = isAgentLayout || !self.sendActionButtons.usesSendButtonGlass(interfaceState: interfaceState)
        let sendActionButtonsParent: UIView = sendActionButtonsInField ? self.textInputContainerBackgroundView.contentView : self.glassBackgroundContainer.contentView
        let sendActionButtonsOffset: CGPoint = sendActionButtonsInField ? textInputContainerBackgroundFrame.origin : CGPoint()
        var sendActionButtonsTransition = transition
        if self.sendActionButtons.view.superview !== sendActionButtonsParent {
            if !sendActionButtonsInField && self.mediaActionButtons.view.superview === sendActionButtonsParent {
                // On the panel's glass where it always was: under the mic and what the panel puts over both.
                sendActionButtonsParent.insertSubview(self.sendActionButtons.view, belowSubview: self.mediaActionButtons.view)
            } else {
                sendActionButtonsParent.addSubview(self.sendActionButtons.view)
            }
            sendActionButtonsTransition = .immediate
        }
        
        let mediaActionButtonsScale: CGFloat = (isAgentLayout && mediaActionButtonsHidden) ? 0.001 : 1.0
        transition.updateTransformScale(node: self.mediaActionButtons, scale: mediaActionButtonsScale)
        mediaActionButtonsTransition.updatePosition(node: self.mediaActionButtons, position: mediaActionButtonsFrame.offsetBy(dx: -mediaActionButtonsOffset.x, dy: -mediaActionButtonsOffset.y).center)
        transition.updateBounds(node: self.mediaActionButtons, bounds: CGRect(origin: CGPoint(), size: mediaActionButtonsFrame.size))
        self.updateAlwaysAI(peerId: interfaceState.chatLocation.peerId)
        if let dictation = self.dictationStorage {
            dictation.updateLayout(fieldFrame: textInputContainerBackgroundFrame, cornerRadius: floor(minimalInputHeight * 0.5), micFrame: mediaActionButtonsFrame, accessoryFrame: dictationAccessoryFrame, transition: transition)
        }
        if let (rect, containerSize) = self.absoluteRect {
            self.mediaActionButtons.updateAbsoluteRect(CGRect(x: rect.origin.x + mediaActionButtonsFrame.origin.x, y: rect.origin.y + mediaActionButtonsFrame.origin.y, width: mediaActionButtonsFrame.width, height: mediaActionButtonsFrame.height), within: containerSize, transition: transition)
        }
        
        var nextRightActionButtonX: CGFloat = textInputContainerBackgroundFrame.maxX + 6.0
        if let liveMicrophoneButtonView = self.liveMicrophoneButton?.view, let liveMicrophoneButtonSize {
            var liveMicrophoneButtonFrame = CGRect(origin: CGPoint(x: nextRightActionButtonX, y: textInputContainerBackgroundFrame.maxY - liveMicrophoneButtonSize.height), size: liveMicrophoneButtonSize)
            nextRightActionButtonX += 6.0 + liveMicrophoneButtonSize.width
            if inputHasText || self.extendedSearchLayout || hasMediaDraft {
                liveMicrophoneButtonFrame.origin.x = width + 8.0
            }
            
            if liveMicrophoneButtonView.superview == nil {
                self.view.addSubview(liveMicrophoneButtonView)
                if transition.isAnimated {
                    liveMicrophoneButtonView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    transition.animateTransformScale(view: liveMicrophoneButtonView, from: 0.001)
                    liveMicrophoneButtonView.frame = liveMicrophoneButtonFrame
                }
            }
            transition.updateFrame(view: liveMicrophoneButtonView, frame: liveMicrophoneButtonFrame)
        }
        
        if let starReactionButtonView = self.starReactionButton?.view, let starReactionButtonSize {
            var starReactionButtonFrame = CGRect(origin: CGPoint(x: nextRightActionButtonX, y: textInputContainerBackgroundFrame.maxY - starReactionButtonSize.height), size: starReactionButtonSize)
            nextRightActionButtonX += 6.0 + starReactionButtonSize.width
            if inputHasText || self.extendedSearchLayout || hasMediaDraft {
                starReactionButtonFrame.origin.x = width + 8.0
            }
            
            if starReactionButtonView.superview == nil {
                self.view.addSubview(starReactionButtonView)
                if transition.isAnimated {
                    starReactionButtonView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    transition.animateTransformScale(view: starReactionButtonView, from: 0.001)
                    starReactionButtonView.frame = starReactionButtonFrame
                }
            }
            transition.updateFrame(view: starReactionButtonView, frame: starReactionButtonFrame)
        }
        
        var sendActionButtonsFrame = CGRect(origin: CGPoint(x: textInputContainerBackgroundFrame.maxX - sendActionButtonsSize.width, y: textInputContainerBackgroundFrame.maxY - sendActionButtonsSize.height), size: sendActionButtonsSize)
        if isAgentLayout {
            // The capsule (inset 3pt in its node) keeps the same distance from the container's right and bottom edges.
            let sendEdgeInset: CGFloat = 6.0
            sendActionButtonsFrame.origin = CGPoint(x: floorToScreenPixels(textInputContainerBackgroundFrame.maxX - sendEdgeInset + 3.0 - sendActionButtonsSize.width), y: floorToScreenPixels(textInputContainerBackgroundFrame.maxY - sendEdgeInset + 3.0 - sendActionButtonsSize.height))
        }
        
        let sendActionsScale: CGFloat
        if inputHasText || hasMediaDraft || hasForward || isEditingMedia {
            sendActionsScale = 1.0
        } else {
            sendActionsScale = 0.001
            if !isAgentLayout {
                sendActionButtonsFrame.origin.x += (sendActionButtonsSize.width - 3.0 * 2.0) * 0.5 - 3.0
            }
        }
        
        transition.updateTransformScale(node: self.sendActionButtons, scale: CGPoint(x: sendActionsScale, y: sendActionsScale))
        sendActionButtonsTransition.updatePosition(node: self.sendActionButtons, position: sendActionButtonsFrame.offsetBy(dx: -sendActionButtonsOffset.x, dy: -sendActionButtonsOffset.y).center)
        if sendActionButtonsInField, sendActionButtonsParent.subviews.last !== self.sendActionButtons.view {
            // Over what the field adds later (a voice draft's waveform, its accessory buttons, dictation's pieces), as
            // when it was over the whole field.
            sendActionButtonsParent.bringSubviewToFront(self.sendActionButtons.view)
        }
        
        transition.updateBounds(node: self.sendActionButtons, bounds: CGRect(origin: CGPoint(), size: sendActionButtonsFrame.size))
        if let (rect, containerSize) = self.absoluteRect {
            self.sendActionButtons.updateAbsoluteRect(CGRect(x: rect.origin.x + sendActionButtonsFrame.origin.x, y: rect.origin.y + sendActionButtonsFrame.origin.y, width: sendActionButtonsFrame.width, height: sendActionButtonsFrame.height), within: containerSize, transition: transition)
        }
        
        let slowModeButtonFrame = CGRect(origin: CGPoint(x: hideOffset.x + width - rightInset - 5.0 - slowModeButtonSize.width + composeButtonsOffset, y: hideOffset.y + panelHeight - minimalHeight), size: slowModeButtonSize)
        transition.updateFrame(node: self.slowModeButton, frame: slowModeButtonFrame)
        
        if let _ = interfaceState.inputTextPanelState.mediaRecordingState {
            let text: String = interfaceState.strings.VoiceOver_MessageContextSend
            let mediaRecordingAccessibilityArea: AccessibilityAreaNode
            var added = false
            if let current = self.mediaRecordingAccessibilityArea {
                mediaRecordingAccessibilityArea = current
            } else {
                added = true
                mediaRecordingAccessibilityArea = AccessibilityAreaNode()
                mediaRecordingAccessibilityArea.accessibilityLabel = text
                mediaRecordingAccessibilityArea.accessibilityTraits = [.button, .startsMediaSession]
                self.mediaRecordingAccessibilityArea = mediaRecordingAccessibilityArea
                mediaRecordingAccessibilityArea.activate = { [weak self] in
                    if let self {
                        self.dictationStorage?.liveRecordingWillFinish()
                        self.interfaceInteraction?.finishMediaRecording(.send(viewOnce: self.viewOnce))
                    }
                    return true
                }
                self.glassBackgroundContainer.contentView.addSubview(mediaRecordingAccessibilityArea.view)
            }
            self.mediaActionButtons.isAccessibilityElement = false
            let size: CGFloat = 120.0
            mediaRecordingAccessibilityArea.frame = CGRect(origin: CGPoint(x: mediaActionButtonsFrame.midX - size / 2.0, y: mediaActionButtonsFrame.midY - size / 2.0), size: CGSize(width: size, height: size))
            if added {
                DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.4, execute: {
                    [weak mediaRecordingAccessibilityArea] in
                    UIAccessibility.post(notification: UIAccessibility.Notification.layoutChanged, argument: mediaRecordingAccessibilityArea?.view)
                })
            }
        } else {
            self.mediaActionButtons.isAccessibilityElement = true
            if let mediaRecordingAccessibilityArea = self.mediaRecordingAccessibilityArea {
                self.mediaRecordingAccessibilityArea = nil
                mediaRecordingAccessibilityArea.removeFromSupernode()
            }
        }
        
        let searchLayoutClearButtonSize = CGSize(width: 46.0, height: 40.0)
        self.mediaActionButtons.micButton.isHidden = additionalSideInsets.right > 0.0
        self.mediaActionButtons.micButtonTintMaskView.isHidden = self.mediaActionButtons.micButton.isHidden

        let clearButtonFrame = CGRect(origin: CGPoint(x: textInputContainerBackgroundFrame.width - searchLayoutClearButtonSize.width, y: textInputFrame.maxY - 40.0 + floor((40.0 - searchLayoutClearButtonSize.height) * 0.5)), size: searchLayoutClearButtonSize)
        transition.updateFrame(layer: self.searchLayoutClearButton.layer, frame: clearButtonFrame)
        if let image = self.searchLayoutClearButtonIcon.image {
            let clearIconFrame = CGRect(origin: CGPoint(x: floor((searchLayoutClearButtonSize.width - image.size.width) / 2.0), y: floor((searchLayoutClearButtonSize.height - image.size.height) / 2.0)), size: image.size)
            
            transition.updateFrame(layer: self.searchLayoutClearButtonIcon.layer, frame: clearIconFrame.offsetBy(dx: clearButtonFrame.minX, dy: clearButtonFrame.minY))
        }
        
        // AI-button visibility + capsule height (3-line rule). When shown, the attachment glass background
        // grows UPWARD into a pill (bottom edge stays at textInputFrame.maxY): + at the bottom slot, AI at the top.
        var isAIButtonVisible = false
        var attachmentPillHeight: CGFloat = 40.0
        let inputHasNonWhitespaceText = !(self.richTextInputNode?.inputContentIsEmptyWhitespaceTrimmed ?? true)
        if self.isAIEnabled, inputHasNonWhitespaceText, !isDictating, !(self.dictationStorage?.hidesAttachmentAIButton ?? false), let node = self.richTextInputNode {
            let threeLineHeight = self.threeLineFieldHeight(forWidth: baseWidth, node: node, metrics: metrics, bottomInset: bottomInset, textFieldInsets: textFieldInsets)
            if textInputHeight >= threeLineHeight - 0.5 {
                isAIButtonVisible = true
                attachmentPillHeight = threeLineHeight
            }
        }

        let attachmentButtonFrame = CGRect(origin: CGPoint(x: attachmentButtonX, y: textInputFrame.maxY - attachmentPillHeight), size: CGSize(width: 40.0, height: attachmentPillHeight))
        attachmentButtonX += 40.0 + 6.0
        // On the very curve its frame moves on (a custom spring stays that spring), as the field's glass.
        self.attachmentButtonBackground.update(size: attachmentButtonFrame.size, cornerRadius: 40.0 * 0.5, isDark: interfaceState.theme.overallDarkAppearance, tintColor: defaultGlassTintColor, isInteractive: true, transition: chatInputDictationComponentTransition(transition))

        transition.updateFrame(layer: self.attachmentButtonBackground.layer, frame: attachmentButtonFrame)
        // + tap target + disabled overlay + icon are pinned to the BOTTOM 40x40 slot of the capsule.
        transition.updateFrame(layer: self.attachmentButton.layer, frame: CGRect(origin: CGPoint(x: 0.0, y: attachmentButtonFrame.height - 40.0), size: CGSize(width: 40.0, height: 40.0)))
        transition.updateFrame(node: self.attachmentButtonDisabledNode, frame: CGRect(origin: CGPoint(x: attachmentButtonFrame.minX, y: attachmentButtonFrame.maxY - 40.0), size: CGSize(width: 40.0, height: 40.0)))

        if let _ = self.attachmentButtonIcon.image {
            transition.updateFrame(view: self.attachmentButtonIcon, frame: CGRect(origin: CGPoint(x: 0.0, y: attachmentButtonFrame.height - 40.0), size: CGSize(width: 40, height: 40)))
        }

        // AI button in the TOP 40x40 slot of the capsule (fades in with the 3-line rule).
        if self.isAIEnabled {
            let aiButton: (button: HighlightTrackingButton, icon: UIImageView)
            if let current = self.attachmentAIButton {
                aiButton = current
            } else {
                aiButton = (HighlightTrackingButton(), UIImageView())
                self.attachmentAIButton = aiButton
                aiButton.button.highligthedChanged = { [weak self] highlighted in
                    guard let self, let aiButton = self.attachmentAIButton else {
                        return
                    }
                    if highlighted {
                        aiButton.icon.alpha = 0.6
                    } else {
                        let transition: ContainedViewLayoutTransition = .animated(duration: 0.25, curve: .easeInOut)
                        transition.updateAlpha(layer: aiButton.icon.layer, alpha: 1.0)
                    }
                }
                aiButton.button.addTarget(self, action: #selector(self.aiButtonPressed), for: .touchUpInside)
                aiButton.button.addSubview(aiButton.icon)
                aiButton.icon.image = UIImage(bundleImageName: "Chat/Input/Text/InputAIIcon")?.withRenderingMode(.alwaysTemplate)
                self.attachmentButtonBackground.contentView.addSubview(aiButton.icon)
                self.attachmentButtonBackground.contentView.addSubview(aiButton.button)
            }
            aiButton.icon.tintColor = interfaceState.theme.chat.inputPanel.panelControlColor
            let aiSlot = CGRect(origin: CGPoint(), size: CGSize(width: 40.0, height: 40.0))
            transition.updateFrame(view: aiButton.button, frame: aiSlot)
            if let image = aiButton.icon.image {
                let transition = ComponentTransition(transition)
                transition.setPosition(view: aiButton.icon, position: image.size.centered(in: aiSlot).center)
                aiButton.icon.bounds = CGRect(origin: CGPoint(), size: image.size)
            }
            // Collapsed (pillHeight == 40): the AI slot coincides with the + slot, so it must NOT intercept + taps.
            aiButton.button.isUserInteractionEnabled = isAIButtonVisible
            ComponentTransition(transition).setAlpha(view: aiButton.button, alpha: isAIButtonVisible ? 1.0 : 0.0)
            ComponentTransition(transition).setAlpha(view: aiButton.icon, alpha: isAIButtonVisible ? 1.0 : 0.0)
            ComponentTransition(transition).setScale(view: aiButton.icon, scale: isAIButtonVisible ? 1.0 : 0.001)
        } else if let aiButton = self.attachmentAIButton {
            self.attachmentAIButton = nil
            aiButton.button.removeFromSuperview()
            aiButton.icon.removeFromSuperview()
        }

        if let context = self.context, let interfaceState = self.presentationInterfaceState, let editMessageState = interfaceState.editMessageState, let updatedMediaReference = editMessageState.mediaReference {
            let attachmentImageNode: TransformImageNode
            if let current = self.attachmentImageNode {
                attachmentImageNode = current
            } else {
                attachmentImageNode = TransformImageNode()
                attachmentImageNode.isUserInteractionEnabled = false
                self.attachmentImageNode = attachmentImageNode
                self.glassBackgroundContainer.contentView.addSubview(attachmentImageNode.view)
            }
            
            let attachmentImageSize = CGSize(width: 26.0, height: 26.0)
            let attachmentImageFrame = CGRect(origin: CGPoint(x: attachmentButtonFrame.minX + floorToScreenPixels((40.0 - attachmentImageSize.width) * 0.5), y: attachmentButtonFrame.maxY - 40.0 + floorToScreenPixels((40.0 - attachmentImageSize.height) * 0.5)), size: attachmentImageSize)
            attachmentImageNode.frame = attachmentImageFrame
            
            let hasSpoiler: Bool = false
            
            var updateImageSignal: Signal<(TransformImageArguments) -> DrawingContext?, NoError>?
            var imageDimensions: CGSize?
            if let imageReference = updatedMediaReference.concrete(TelegramMediaImage.self) {
                imageDimensions = imageReference.media.representations.last?.dimensions.cgSize
                updateImageSignal = chatMessagePhotoThumbnail(account: context.account, userLocation: .other, photoReference: imageReference, blurred: hasSpoiler)
            } else if let fileReference = updatedMediaReference.concrete(TelegramMediaFile.self) {
                imageDimensions = fileReference.media.dimensions?.cgSize
                if fileReference.media.isVideo {
                    updateImageSignal = chatMessageVideoThumbnail(account: context.account, userLocation: .other, fileReference: fileReference, blurred: hasSpoiler)
                } else if let iconImageRepresentation = smallestImageRepresentation(fileReference.media.previewRepresentations) {
                    updateImageSignal = chatWebpageSnippetFile(account: context.account, userLocation: .other, mediaReference: fileReference.abstract, representation: iconImageRepresentation)
                }
            }
            //TODO:release catch updates
            if let updateImageSignal {
                attachmentImageNode.setSignal(updateImageSignal)
            }
            
            let makeAttachmentImageNodeLayout = attachmentImageNode.asyncLayout()
            let isRoundImage = !"".isEmpty
            
            if let imageDimensions {
                let boundingSize = attachmentImageSize
                var radius: CGFloat = 4.0
                var imageSize = imageDimensions.aspectFilled(boundingSize)
                if isRoundImage {
                    radius = floor(boundingSize.width / 2.0)
                    imageSize.width += 2.0
                    imageSize.height += 2.0
                }
                let applyImage = makeAttachmentImageNodeLayout(TransformImageArguments(corners: ImageCorners(radius: radius), imageSize: imageSize, boundingSize: boundingSize, intrinsicInsets: UIEdgeInsets()))
                applyImage()
            }
        } else if let attachmentImageNode = self.attachmentImageNode {
            self.attachmentImageNode = nil
            attachmentImageNode.removeFromSupernode()
        }
        
        if let settingsButtonView = self.settingsButton?.view, let settingsButtonSize {
            let settingsButtonFrame = CGRect(origin: CGPoint(x: attachmentButtonX, y: attachmentButtonFrame.maxY - settingsButtonSize.height), size: settingsButtonSize)
            attachmentButtonX += 6.0 + 40.0
            
            if settingsButtonView.superview == nil {
                self.view.addSubview(settingsButtonView)
                if transition.isAnimated {
                    settingsButtonView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    transition.animateTransformScale(view: settingsButtonView, from: 0.001)
                    settingsButtonView.frame = settingsButtonFrame
                }
            }
            transition.updateFrame(view: settingsButtonView, frame: settingsButtonFrame)
        }
                
        let mediaInputDisabled: Bool
        if !interfaceState.voiceMessagesAvailable {
            // Greyed, a tap saying why, unless the composer can dictate: then it looks enabled (the user, 2026-11-26), a
            // long press records for a text and a tap still says why (`restrictsToDictation`).
            mediaInputDisabled = !chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable: false, canDictate: canDictate)
        } else if mediaInputDisabledByGroupCall(hasActiveGroupCall: interfaceState.hasActiveGroupCall, sessionAdmitsVoiceMessagesDuringCalls: self.context?.sharedContext.mediaManager.audioSession.admitsVoiceMessagesDuringCalls ?? false) {
            mediaInputDisabled = true
        } else if let channel = interfaceState.renderedPeer?.peer as? TelegramChannel, channel.hasBannedPermission(.banSendVoice, ignoreDefault: canBypassRestrictions) != nil, channel.hasBannedPermission(.banSendInstantVideos, ignoreDefault: canBypassRestrictions) != nil {
            mediaInputDisabled = true
        } else if let group = interfaceState.renderedPeer?.peer as? TelegramGroup, group.hasBannedPermission(.banSendVoice), group.hasBannedPermission(.banSendInstantVideos) {
            mediaInputDisabled = true
        } else {
            mediaInputDisabled = false
        }
        
        if self.mediaActionButtons.micButton.fadeDisabled != mediaInputDisabled {
            self.mediaActionButtons.micButton.fadeDisabled = mediaInputDisabled
            self.mediaActionButtons.updateAccessibility()
        }
        self.mediaActionButtons.micButton.restrictsToDictation = chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable: interfaceState.voiceMessagesAvailable, canDictate: canDictate)
        
        var viewOnceIsVisible = false
        var recordMoreIsVisible = false
        var viewOnceOverCard = false
        if let recordingState = interfaceState.inputTextPanelState.mediaRecordingState {
            if case let .audio(_, isLocked) = recordingState {
                viewOnceIsVisible = isLocked
            } else if case let .video(_, isLocked) = recordingState {
                let _ = isLocked
                //viewOnceIsVisible = isLocked
            }
        }
        if let mediaDraftState = interfaceState.interfaceState.mediaDraftState, case .audio = mediaDraftState.contentType {
            viewOnceIsVisible = true
            recordMoreIsVisible = true
            if let dictation = self.dictationStorage, dictation.coversVoiceDraftControls {
                // The voice's text is written out over them, with a send button and record more of its own there. Send
                // once stays (the voice can still be sent): above the card, once it has settled (the user, 2026-11-26).
                recordMoreIsVisible = false
                viewOnceOverCard = true
            }
        }
                
        /*var clippingDelta: CGFloat = 0.0
        if case let .media(_, _, focused) = interfaceState.inputMode, focused {
            clippingDelta = -panelHeight
        }
        transition.updateFrame(node: self.clippingNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: width, height: contentHeight)))
        transition.updateSublayerTransformOffset(layer: self.clippingNode.layer, offset: CGPoint(x: 0.0, y: clippingDelta))*/
        
        let viewOnceSize = self.viewOnceButton.update(theme: interfaceState.theme)
        self.viewOnceButton.accessibilityLabel = interfaceState.strings.MediaPicker_Timer_ViewOnce
        
        var viewOnceButtonY: CGFloat = -105.0
        if isRecording {
            if accessoryPanel == nil {
                viewOnceButtonY -= 49.0
            }
        }
        
        var viewOnceButtonFrame = CGRect(origin: CGPoint(x: width - rightInset - 50.0 - UIScreenPixel, y: viewOnceButtonY), size: viewOnceSize)
        if viewOnceOverCard {
            // Over the card's record more, spaced as it is from the field's glass; not until the card has settled.
            if let frame = self.dictationStorage?.liveCardSendOnceFrame(size: viewOnceSize, in: self.viewOnceButton.view.superview ?? self.view) {
                viewOnceButtonFrame = frame
                viewOnceIsVisible = true
            } else {
                viewOnceIsVisible = false
            }
        }
        self.viewOnceButton.bounds = CGRect(origin: .zero, size: viewOnceButtonFrame.size)
        transition.updatePosition(node: self.viewOnceButton, position: viewOnceButtonFrame.center)
        
        if self.viewOnceButton.alpha.isZero && viewOnceIsVisible {
            self.viewOnceButton.update(isSelected: self.viewOnce, animated: false)
        }
                
        transition.updateAlpha(node: self.viewOnceButton, alpha: viewOnceIsVisible ? 1.0 : 0.0)
        transition.updateTransformScale(node: self.viewOnceButton, scale: viewOnceIsVisible ? 1.0 : 0.01)
        if let user = interfaceState.renderedPeer?.peer as? TelegramUser, user.id != interfaceState.accountPeerId && user.botInfo == nil && interfaceState.sendPaidMessageStars == nil {
            self.viewOnceButton.isHidden = false
        } else {
            self.viewOnceButton.isHidden = true
        }
        
        let recordMoreSize = self.recordMoreButton.update(theme: interfaceState.theme)
        self.recordMoreButton.accessibilityLabel = interfaceState.strings.VoiceOver_Recording_RecordMore
        let recordMoreButtonFrame = CGRect(origin: CGPoint(x: width - rightInset - 50.0 - UIScreenPixel, y: -52.0), size: recordMoreSize)
        self.recordMoreButton.bounds = CGRect(origin: .zero, size: recordMoreButtonFrame.size)
        transition.updatePosition(node: self.recordMoreButton, position: recordMoreButtonFrame.center)
        
        if self.recordMoreButton.alpha.isZero && recordMoreIsVisible {
            self.recordMoreButton.update(isSelected: false, animated: false)
        }
        
        transition.updateAlpha(node: self.recordMoreButton, alpha: recordMoreIsVisible ? 1.0 : 0.0)
        transition.updateTransformScale(node: self.recordMoreButton, scale: recordMoreIsVisible ? 1.0 : 0.01)
        
        let contextPanelMaskInset: CGFloat = 32.0
        let contextPanelBottomInset = floor(minimalInputHeight * 0.5)
        let contextPanelFrame = CGRect(origin: CGPoint(x: textInputContainerBackgroundFrame.minX, y: contentHeight - maxOverlayHeight), size: CGSize(width: textInputContainerBackgroundFrame.width, height: max(0.0, maxOverlayHeight - contentHeight + contextPanelBottomInset)))
        
        if contextPanelNode !== previousContextPanel?.panel, let previousContextPanel {
            let panelContainer = previousContextPanel.container
            
            transition.updateFrame(view: previousContextPanel.container, frame: contextPanelFrame)
            transition.updateFrame(view: previousContextPanel.panel.view, frame: CGRect(origin: CGPoint(), size: contextPanelFrame.size))
            transition.updateFrame(view: previousContextPanel.mask, frame: CGRect(origin: CGPoint(), size: contextPanelFrame.size).insetBy(dx: -contextPanelMaskInset, dy: -contextPanelMaskInset))
            
            previousContextPanel.panel.updateLayout(
                size: contextPanelFrame.size,
                leftInset: 0.0,
                rightInset: 0.0,
                bottomInset: contextPanelBottomInset,
                transition: transition,
                interfaceState: interfaceState
            )
            
            previousContextPanel.panel.animateOut(completion: { [weak panelContainer] in
                panelContainer?.removeFromSuperview()
            })
            self.contextPanel = nil
        }
        if let contextPanelNode {
            if self.contextPanel == nil {
                self.contextPanel = (UIView(), UIImageView(), contextPanelNode)
            }
        }
        
        if let contextPanel = self.contextPanel {
            let previousContextPanelFrame = CGRect(origin: CGPoint(x: previousTextInputContainerBackgroundFrame.minX, y: contentHeight - maxOverlayHeight), size: CGSize(width: previousTextInputContainerBackgroundFrame.width, height: max(0.0, maxOverlayHeight - contentHeight + contextPanelBottomInset)))
            
            if contextPanel.container.superview == nil {
                self.view.insertSubview(contextPanel.container, at: 0)
                contextPanel.container.addSubview(contextPanel.panel.view)
                contextPanel.container.mask = contextPanel.mask
                let maskSize = floor(minimalInputHeight)
                contextPanel.mask.image = generateImage(CGSize(width: maskSize + contextPanelMaskInset * 2.0, height: maskSize + contextPanelMaskInset * 2.0), rotatedContext: { size, context in
                    context.setFillColor(UIColor.black.cgColor)
                    context.fill(CGRect(origin: CGPoint(), size: size))
                    context.setBlendMode(.copy)
                    context.setFillColor(UIColor.clear.cgColor)
                    context.fillEllipse(in: CGRect(origin: CGPoint(x: contextPanelMaskInset, y: contextPanelMaskInset + maskSize * 0.5), size: CGSize(width: maskSize, height: maskSize)))
                    context.fill(CGRect(origin: CGPoint(x: 0.0, y: contextPanelMaskInset + maskSize), size: CGSize(width: maskSize + contextPanelMaskInset * 2.0, height: maskSize + contextPanelMaskInset)))
                })?.stretchableImage(withLeftCapWidth: Int(contextPanelMaskInset) + Int(maskSize) / 2, topCapHeight: Int(contextPanelMaskInset) + 1)
                
                contextPanel.container.frame = previousContextPanelFrame
                contextPanel.panel.view.frame = CGRect(origin: CGPoint(), size: previousContextPanelFrame.size)
                contextPanel.mask.frame = CGRect(origin: CGPoint(), size: previousContextPanelFrame.size).insetBy(dx: -contextPanelMaskInset, dy: -contextPanelMaskInset)
                
                contextPanel.panel.updateLayout(
                    size: previousContextPanelFrame.size,
                    leftInset: 0.0,
                    rightInset: 0.0,
                    bottomInset: contextPanelBottomInset,
                    transition: .immediate,
                    interfaceState: interfaceState
                )
            }
            
            transition.updateFrame(view: contextPanel.container, frame: contextPanelFrame)
            transition.updateFrame(view: contextPanel.panel.view, frame: CGRect(origin: CGPoint(), size: contextPanelFrame.size))
            transition.updateFrame(view: contextPanel.mask, frame: CGRect(origin: CGPoint(), size: contextPanelFrame.size).insetBy(dx: -contextPanelMaskInset, dy: -contextPanelMaskInset))
            
            contextPanel.panel.updateLayout(
                size: contextPanelFrame.size,
                leftInset: 0.0,
                rightInset: 0.0,
                bottomInset: contextPanelBottomInset,
                transition: transition,
                interfaceState: interfaceState
            )
        }
        
        let isExpandInputEnabled = self.isExpandInputAvailable(interfaceState)

        if isExpandInputEnabled {
            let expandButton: (button: HighlightTrackingButton, icon: UIImageView)
            if let current = self.expandButton {
                expandButton = current
            } else {
                expandButton = (HighlightTrackingButton(), GlassBackgroundView.ContentImageView())
                self.expandButton = expandButton
                expandButton.button.highligthedChanged = { [weak self] highlighted in
                    guard let self, let expandButton = self.expandButton else {
                        return
                    }
                    if highlighted {
                        expandButton.icon.alpha = 0.6
                    } else {
                        let transition: ContainedViewLayoutTransition = .animated(duration: 0.25, curve: .easeInOut)
                        transition.updateAlpha(layer: expandButton.icon.layer, alpha: 1.0)
                    }
                }
                expandButton.button.addTarget(self, action: #selector(self.openExpandedInputButtonPressed), for: .touchUpInside)
                expandButton.button.addSubview(expandButton.icon)
                expandButton.icon.image = UIImage(bundleImageName: "Chat/Context Menu/Expand")?.withRenderingMode(.alwaysTemplate)
                self.textInputContainerBackgroundView.contentView.addSubview(expandButton.icon)
                self.textInputContainerBackgroundView.contentView.addSubview(expandButton.button)
            }
            expandButton.icon.tintColor = interfaceState.theme.chat.inputPanel.inputControlColor
            if let image = expandButton.icon.image {
                let expandButtonSize = CGSize(width: 40.0, height: 40.0)
                let expandButtonFrame = CGRect(origin: CGPoint(x: textInputContainerBackgroundFrame.width - expandButtonSize.width - 3.0, y: textInputNodeClippingContainerFrame.minY), size: expandButtonSize)
                transition.updateFrame(view: expandButton.button, frame: expandButtonFrame)
                transition.updateFrame(view: expandButton.icon, frame: image.size.centered(in: expandButtonFrame))
            }
            // The expand button always sits in the top-right corner, above the send button — never inline with the
            // text row. It appears whenever the field is tall enough (multi-line) to have room above the send
            // button, on all panel widths.
            let isTallPanel = actualTextFieldFrame.height >= 70.0
            let inputHasText = !(self.richTextInputNode?.inputContentIsEmptyWhitespaceTrimmed ?? true)
            // Not while the words are still coming in: it comes up once the dictation is over.
            let isDictating = self.dictationStorage?.isDictating ?? false

            // Out of sight while the live card's second field goes down into the field or comes up out of it (it comes
            // back in its corner once the field has landed: `updateCornerControlsAfterLiveMove`).
            let isHiddenForLiveMove = self.dictationStorage?.hidesCornerControls ?? false
            let cornerAlpha: CGFloat = (isTallPanel && inputHasText && !isDictating && !isHiddenForLiveMove) ? 1.0 : 0.0
            self.heightDependentExpandButtonAlpha = isTallPanel ? 1.0 : 0.0
            if self.isExpandButtonHiddenForDictation != isDictating {
                self.isExpandButtonHiddenForDictation = isDictating
                if !isDictating, cornerAlpha > 0.0, transition.isAnimated {
                    expandButton.icon.layer.animateSpring(from: 0.4 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5)
                }
            }
            // Going for the move: at once, where it is (it would otherwise fade over the whole move, riding the edge).
            let alphaTransition: ContainedViewLayoutTransition = isHiddenForLiveMove && transition.isAnimated ? .animated(duration: 0.12, curve: .easeInOut) : transition
            if alphaTransition.isAnimated, (expandButton.icon.alpha == 0.0) != (cornerAlpha == 0.0) {
                // In and out of focus, as the field's other buttons.
                chatInputDictationAnimateBlur(layer: expandButton.icon.layer, from: cornerAlpha > 0.0 ? 6.0 : 0.0, to: cornerAlpha > 0.0 ? 0.0 : 6.0, duration: isHiddenForLiveMove ? 0.12 : 0.3)
            } else if cornerAlpha > 0.0, expandButton.icon.alpha == 0.0 {
                // Shown again at once: the blur its way out left on it goes.
                expandButton.icon.layer.filters = nil
            }
            ComponentTransition(alphaTransition).setAlpha(view: expandButton.button, alpha: cornerAlpha)
            ComponentTransition(alphaTransition).setAlpha(view: expandButton.icon, alpha: cornerAlpha)
        } else {
            if let expandButton = self.expandButton {
                self.expandButton = nil
                let expandButtonView = expandButton.button
                let expandButtonIconView = expandButton.icon
                transition.updateAlpha(layer: expandButton.button.layer, alpha: 0.0, completion: { [weak expandButtonView] _ in
                    expandButtonView?.removeFromSuperview()
                })
                transition.updateAlpha(layer: expandButton.icon.layer, alpha: 0.0, completion: { [weak expandButtonIconView] _ in
                    expandButtonIconView?.removeFromSuperview()
                })
                self.heightDependentExpandButtonAlpha = 0.0
            }
        }

        let containerFrame = CGRect(origin: CGPoint(), size: CGSize(width: width, height: contentHeight + 64.0))
        transition.updateFrame(view: self.glassBackgroundContainer, frame: containerFrame)
        self.glassBackgroundContainer.update(size: containerFrame.size, isDark: interfaceState.theme.overallDarkAppearance, transition: ComponentTransition(transition))
        
        if let overscrollIsland = self.overscrollIsland, overscrollIsland.isActive {
            let (container, anchorFrame) = self.overscrollIslandAnchor()
            overscrollIsland.updateAnchor(container: container, anchorFrame: anchorFrame)
        }

        if isAgentLayout && !isAgentCollapsed {
            return contentHeight + self.agentContainerExtraBottomInset
        }
        return contentHeight
    }
    
    private func overscrollIslandAnchor() -> (container: UIView, anchorFrame: CGRect) {
        let container = self.glassBackgroundContainer.contentView
        return (container, self.textInputContainerBackgroundView.convert(self.textInputContainerBackgroundView.bounds, to: container))
    }
    
    override public func overscrollIslandHandOver() -> ((UIView) -> Void)? {
        guard let overscrollIsland = self.overscrollIsland, overscrollIsland.isActive else {
            return nil
        }
        let panelView = self.view
        let (container, anchorFrame) = self.overscrollIslandAnchor()
        return { snapshotView in
            overscrollIsland.handOver(to: snapshotView, panelView: panelView, container: container, anchorFrame: anchorFrame)
        }
    }
    
    override public func updateOverscrollIsland(_ island: ChatInputPanelOverscrollIsland?, animated: Bool) -> Bool {
        let (container, anchorFrame) = self.overscrollIslandAnchor()
        guard let island else {
            self.overscrollIsland?.dismiss(anchorFrame: anchorFrame, animated: animated)
            return true
        }
        guard let interfaceState = self.presentationInterfaceState else {
            return false
        }
        let overscrollIsland: ChatOverscrollIslandHost
        if let current = self.overscrollIsland {
            overscrollIsland = current
        } else {
            overscrollIsland = ChatOverscrollIslandHost()
            self.overscrollIsland = overscrollIsland
        }
        overscrollIsland.update(context: island.context, content: ChatOverscrollIslandContent(peer: island.peer, title: island.title, unreadCount: island.unreadCount), progress: island.progress, theme: interfaceState.theme, preferClearGlass: interfaceState.preferredGlassType == .clear, container: container, anchorFrame: anchorFrame)
        return true
    }
    
    @objc private func slowModeButtonPressed() {
        self.interfaceInteraction?.openBoostToUnrestrict()
    }
    
    @objc private func viewOncePressed() {
        guard let context = self.context, let interfaceState = self.presentationInterfaceState else {
            return
        }
        self.viewOnce = !self.viewOnce
    
        self.viewOnceButton.update(isSelected: self.viewOnce, animated: true)
        
        self.tooltipController?.dismiss()
        if self.viewOnce {
            self.interfaceInteraction?.dismissAllTooltips()
            self.displayViewOnceTooltip(text: interfaceState.strings.Chat_PlayVoiceMessageOnceTooltip)
            
            let _ = ApplicationSpecificNotice.incrementVoiceMessagesPlayOnceSuggestion(accountManager: context.sharedContext.accountManager, count: 3).startStandalone()
        }
    }
    
    @objc private func recordMorePressed() {
        self.interfaceInteraction?.resumeMediaRecording()
    }
    
    @objc private func aiButtonPressed() {
        self.interfaceInteraction?.openAICompose()
    }

    /// The field's glass-background height (text region, excluding any accessory panel) at exactly 3 lines —
    /// the capsule height when the AI button is shown. Measured for real via the active input node
    /// (`measuredTextFieldHeight`) and cached per (width, fontSize); recomputed only when either changes.
    private func threeLineFieldHeight(forWidth width: CGFloat, node: ChatRichTextInputNode, metrics: LayoutMetrics, bottomInset: CGFloat, textFieldInsets: UIEdgeInsets) -> CGFloat {
        let baseFontSize: CGFloat = 17.0   // the field is pinned to 17 (see calclulateTextFieldMinHeight)
        if let cache = self.threeLineHeightCache, cache.width == width, cache.baseFontSize == baseFontSize {
            return cache.value
        }
        // ceil + panelHeight mirror calculateTextFieldMetrics' `ceil(measuredHeight)` and panelHeight(textFieldHeight:).
        let threeLineTextHeight = ceil(node.measuredTextFieldHeight(forWidth: width, lineCount: 3))
        let value = self.panelHeight(textFieldHeight: threeLineTextHeight, metrics: metrics, bottomInset: bottomInset) - textFieldInsets.top
        self.threeLineHeightCache = ThreeLineHeightCacheEntry(width: width, baseFontSize: baseFontSize, value: value)
        return value
    }

    /// Maps the app theme to the rich-text composer backend's theme colors (see the composer-theme spec).
    /// `primaryText` matches the legacy `refreshTextInputAttributes` body color; `accent` matches the legacy
    /// caret (`list.itemAccentColor`); table colors are approximations (tables rarely appear in the composer).
    private func makeRichTextThemeColors(_ theme: PresentationTheme) -> ChatRichTextThemeColors {
        let shadowCursorColor: UIColor
        if theme.overallDarkAppearance {
            shadowCursorColor = UIColor(white: 1.0, alpha: 0.4)
        } else {
            shadowCursorColor = UIColor(white: 0.0, alpha: 0.3)
        }
        
        return ChatRichTextThemeColors(
            primaryText: theme.chat.inputPanel.primaryTextColor,
            secondaryText: theme.chat.inputPanel.secondaryTextColor,
            placeholder: theme.chat.inputPanel.inputPlaceholderColor,
            accent: theme.list.itemAccentColor,
            tableBorder: theme.chat.inputPanel.primaryTextColor.withMultipliedAlpha(0.1),
            tableHeaderBackground: theme.chat.inputPanel.primaryTextColor.withMultipliedAlpha(0.05),
            listCheckFillColor: theme.list.itemCheckColors.fillColor,
            listCheckForegroundColor: theme.list.itemCheckColors.foregroundColor,
            listCheckBorderColor: theme.list.itemCheckColors.strokeColor,
            quoteAuthorText: theme.list.itemAccentColor,
            quoteAuthorPlaceholder: theme.chat.inputPanel.inputPlaceholderColor,
            shadowCursor: shadowCursorColor
        )
    }

    /// The attachment button's icon changing (the paperclip, the bin of a recorded voice message): the old one goes out
    /// of focus as the new one comes into it with a small bounce.
    func animateAttachmentIconReplacement(previousImage: UIImage) {
        let icon = self.attachmentButtonIcon
        let outgoing = UIImageView(image: previousImage)
        outgoing.tintColor = icon.tintColor
        outgoing.contentMode = icon.contentMode
        outgoing.frame = icon.frame
        outgoing.isUserInteractionEnabled = false
        icon.superview?.insertSubview(outgoing, aboveSubview: icon)
        chatInputPanelAnimateBlurReplacement(outgoing: outgoing, incoming: icon)
    }

    @objc private func openExpandedInputButtonPressed() {
        self.interfaceInteraction?.openExpandedInput()
    }

    private func displayViewOnceTooltip(text: String) {
        guard let context = self.context, let parentController = self.interfaceInteraction?.chatController() else {
            return
        }
        
        let absoluteFrame = self.viewOnceButton.view.convert(self.viewOnceButton.bounds, to: parentController.view)
        let location = CGRect(origin: CGPoint(x: absoluteFrame.midX - 20.0, y: absoluteFrame.midY), size: CGSize())
        
        let tooltipController = TooltipScreen(
            account: context.account,
            sharedContext: context.sharedContext,
            text: .plain(text: text),
            balancedTextLayout: true,
            constrainWidth: 240.0,
            style: .customBlur(UIColor(rgb: 0x18181a), 0.0),
            arrowStyle: .small,
            icon: .animation(name: "anim_autoremove_on", delay: 0.1, tintColor: nil),
            location: .point(location, .right),
            displayDuration: .default,
            inset: 8.0,
            cornerRadius: 8.0,
            shouldDismissOnTouch: { _, _ in
                return .ignore
            }
        )
        self.tooltipController = tooltipController
        
        parentController.present(tooltipController, in: .current)
    }
    
    public func chatInputTextNodeDidUpdateText() {
        if self.ignoreChatInputTextNodeDidUpdateText {
            return
        }
        self.dictationStorage?.userEditedText()
        if let richTextInputNode = self.richTextInputNode, let presentationInterfaceState = self.presentationInterfaceState, let context = self.context {
            let baseFontSize = chatTextInputBaseFontSize(for: presentationInterfaceState.fontSize)
            let fullTranslucency = self.context?.sharedContext.energyUsageSettings.fullTranslucency ?? true
            // The node owns the per-keystroke decoration (in-place fix-up + caret typing attrs + spoiler/emoji
            // overlays) now; the panel hands it the current theme/energy inputs and then reads interface state back.
            richTextInputNode.decorateAfterTextChange(context: context, baseFontSize: baseFontSize, textColor: presentationInterfaceState.theme.chat.inputPanel.inputTextColor, primaryTextColor: presentationInterfaceState.theme.chat.inputPanel.primaryTextColor, accentTextColor: presentationInterfaceState.theme.chat.inputPanel.panelControlAccentColor, spoilersRevealed: richTextInputNode.spoilersRevealed, fullTranslucency: fullTranslucency, availableEmojis: (self.context?.animatedEmojiStickersValue.keys).flatMap(Set.init) ?? Set(), emojiViewProvider: self.emojiViewProvider)

            let inputTextState = self.inputTextState
            
            self.interfaceInteraction?.updateTextInputStateAndMode({ _, inputMode in return (inputTextState, inputMode) })
            self.interfaceInteraction?.updateInputLanguage({ _ in return self.richTextInputNode?.primaryLanguage })
            self.updateTextNodeText(animated: true)
        }
    }
    
    @objc public func editableTextNodeDidUpdateText(_ editableTextNode: ASEditableTextNode) {
        self.chatInputTextNodeDidUpdateText()
    }
    
    private func updateSpoiler() {
        guard let presentationInterfaceState = self.presentationInterfaceState else {
            return
        }
        // Rendering of spoiler dust + custom-emoji overlays lives in the rich node now;
        // the panel only supplies the live theme/energy values it owns.
        let textColor = presentationInterfaceState.theme.chat.inputPanel.inputTextColor
        let fullTranslucency = self.context?.sharedContext.energyUsageSettings.fullTranslucency ?? true
        self.richTextInputNode?.updateRichRendering(textColor: textColor, fullTranslucency: fullTranslucency)
    }
    
    private struct EmojiSuggestionPosition: Equatable {
        var range: NSRange
        var value: String
    }
    
    private final class CurrentEmojiSuggestion {
        var localPosition: CGPoint
        var position: EmojiSuggestionPosition
        let disposable: MetaDisposable
        var value: [TelegramMediaFile]?
        
        init(localPosition: CGPoint, position: EmojiSuggestionPosition, disposable: MetaDisposable, value: [TelegramMediaFile]?) {
            self.localPosition = localPosition
            self.position = position
            self.disposable = disposable
            self.value = value
        }
    }
    
    private var currentEmojiSuggestion: CurrentEmojiSuggestion?
    private var currentEmojiSuggestionView: ComponentHostView<Empty>?
    
    private var dismissedEmojiSuggestionPosition: EmojiSuggestionPosition?
    
    private func updateInputField(textInputFrame: CGRect, transition: ComponentTransition) {
        guard let richTextInputNode = self.richTextInputNode, let context = self.context else {
            return
        }

        var hasTracking = false
        var hasTrackingView = false
        // A message being rewritten on its way out, ending with an emoji, asks for no suggestions over it.
        if !(self.dictationStorage?.isRewritingToSend ?? false), richTextInputNode.selectedRange.length == 0, richTextInputNode.selectedRange.location > 0, let attributedText = richTextInputNode.attributedText {
            let selectedSubstring = attributedText.attributedSubstring(from: NSRange(location: 0, length: min(attributedText.length, richTextInputNode.selectedRange.location)))
            if let lastCharacter = selectedSubstring.string.last, String(lastCharacter).isSingleEmoji {
                let queryLength = (String(lastCharacter) as NSString).length
                if selectedSubstring.attribute(ChatTextInputAttributes.customEmoji, at: selectedSubstring.length - queryLength, effectiveRange: nil) == nil {
                    let characterRange = NSRange(location: selectedSubstring.length - queryLength, length: queryLength)

                    if let trackingRect = self.richTextInputNode?.firstSelectionRect(forCharacterRange: characterRange) {
                        let emojiSuggestionPosition = EmojiSuggestionPosition(range: characterRange, value: String(lastCharacter))

                        hasTracking = true

                        do {
                            let trackingPosition = CGPoint(x: trackingRect.midX, y: trackingRect.minY)
                            
                            if self.dismissedEmojiSuggestionPosition == emojiSuggestionPosition {
                            } else {
                                hasTrackingView = true
                                
                                var beginRequest = false
                                let suggestionContext: CurrentEmojiSuggestion
                                if let current = self.currentEmojiSuggestion, current.position.value == emojiSuggestionPosition.value {
                                    suggestionContext = current
                                } else {
                                    beginRequest = true
                                    suggestionContext = CurrentEmojiSuggestion(localPosition: trackingPosition, position: emojiSuggestionPosition, disposable: MetaDisposable(), value: nil)
                                    
                                    self.currentEmojiSuggestion?.disposable.dispose()
                                    self.currentEmojiSuggestion = suggestionContext
                                }
                                suggestionContext.localPosition = trackingPosition
                                suggestionContext.position = emojiSuggestionPosition
                                self.dismissedEmojiSuggestionPosition = nil
                                
                                if beginRequest {
                                    suggestionContext.disposable.set((EmojiSuggestionsComponent.suggestionData(context: context, isSavedMessages: self.presentationInterfaceState?.chatLocation.peerId == self.context?.account.peerId, query: String(lastCharacter))
                                    |> deliverOnMainQueue).startStrict(next: { [weak self, weak suggestionContext] result in
                                        guard let strongSelf = self, let suggestionContext = suggestionContext, strongSelf.currentEmojiSuggestion === suggestionContext else {
                                            return
                                        }
                                        
                                        suggestionContext.value = result
                                        
                                        if let richTextInputNode = strongSelf.richTextInputNode {
                                            strongSelf.updateInputField(textInputFrame: richTextInputNode.textFieldFrame, transition: .immediate)
                                        }
                                    }).strict())
                                }
                            }
                        }
                    }
                }
            }
        }
        
        if !hasTracking {
            self.dismissedEmojiSuggestionPosition = nil
        }
        
        if let currentEmojiSuggestion = self.currentEmojiSuggestion, let value = currentEmojiSuggestion.value, value.isEmpty {
            hasTrackingView = false
        }
        if !richTextInputNode.isInputFirstResponder {
            hasTrackingView = false
        }
        
        if !hasTrackingView {
            if let currentEmojiSuggestion = self.currentEmojiSuggestion {
                self.currentEmojiSuggestion = nil
                currentEmojiSuggestion.disposable.dispose()
            }
            
            if let currentEmojiSuggestionView = self.currentEmojiSuggestionView {
                self.currentEmojiSuggestionView = nil
                
                currentEmojiSuggestionView.alpha = 0.0
                currentEmojiSuggestionView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { [weak currentEmojiSuggestionView] _ in
                    currentEmojiSuggestionView?.removeFromSuperview()
                })
            }
        }
        
        if let context = self.context, let theme = self.theme, let viewForOverlayContent = self.viewForOverlayContent, let presentationContext = self.presentationContext, let currentEmojiSuggestion = self.currentEmojiSuggestion, let value = currentEmojiSuggestion.value {
            let currentEmojiSuggestionView: ComponentHostView<Empty>
            if let current = self.currentEmojiSuggestionView {
                currentEmojiSuggestionView = current
            } else {
                currentEmojiSuggestionView = ComponentHostView<Empty>()
                self.currentEmojiSuggestionView = currentEmojiSuggestionView
                viewForOverlayContent.addSubview(currentEmojiSuggestionView)
                
                currentEmojiSuggestionView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.15)
                
                self.installEmojiSuggestionPreviewGesture(hostView: currentEmojiSuggestionView)
            }
            
            // localPosition is in the rich node's coordinate space (from firstSelectionRect); map it to the panel.
            let globalPosition: CGPoint
            if let richNodeView = self.richTextInputNode?.asNode.view {
                globalPosition = richNodeView.convert(currentEmojiSuggestion.localPosition, to: self.view)
            } else {
                globalPosition = currentEmojiSuggestion.localPosition
            }
            
            let sideInset: CGFloat = 16.0
            
            let viewSize = currentEmojiSuggestionView.update(
                transition: .immediate,
                component: AnyComponent(EmojiSuggestionsComponent(
                    context: context,
                    userLocation: .other,
                    theme: EmojiSuggestionsComponent.Theme(theme: theme, backgroundColor: theme.list.itemBlocksBackgroundColor),
                    animationCache: presentationContext.animationCache,
                    animationRenderer: presentationContext.animationRenderer,
                    files: value,
                    action: { [weak self] file in
                        guard let strongSelf = self, let interfaceInteraction = strongSelf.interfaceInteraction, let currentEmojiSuggestion = strongSelf.currentEmojiSuggestion else {
                            return
                        }
                        
                        AudioServicesPlaySystemSound(0x450)
                        
                        interfaceInteraction.updateTextInputStateAndMode { textInputState, inputMode in
                            var text: String?
                            var emojiAttribute: ChatTextInputTextCustomEmojiAttribute?
                            loop: for attribute in file.attributes {
                                switch attribute {
                                case let .CustomEmoji(_, _, displayText, _):
                                    text = displayText
                                    emojiAttribute = ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: file.fileId.id, file: file)
                                    break loop
                                default:
                                    break
                                }
                            }
                            
                            if let emojiAttribute = emojiAttribute, let text = text {
                                let replacementText = NSAttributedString(string: text, attributes: [ChatTextInputAttributes.customEmoji: emojiAttribute])
                                
                                let range = currentEmojiSuggestion.position.range
                                let previousText = (textInputState.content.plainText as NSString).substring(with: range)
                                let previousLength = (previousText as NSString).length

                                var state = textInputState.replacingFlatRange(range, with: replacementText)

                                // Then every EARLIER occurrence of the same shortcode, walking backward so
                                // each replacement sits below the offsets already visited. Threads an
                                // immutable state instead of mutating a string, and searches its plainText.
                                var replacedUpperBound = range.lowerBound
                                while previousLength > 0 {
                                    let flat = state.content.plainText as NSString
                                    let prefix = flat.substring(to: min(replacedUpperBound, flat.length))
                                    guard prefix.hasSuffix(previousText) else {
                                        break
                                    }
                                    let replaceRange = NSRange(location: replacedUpperBound - previousLength, length: previousLength)
                                    guard replaceRange.location >= 0 else {
                                        break
                                    }
                                    // The original stopped at an occurrence that was already an emoji.
                                    // Preserve that: a replaced occurrence carries the entity, and if the
                                    // emoji's displayText equals the shortcode the plain-text search would
                                    // otherwise walk over it forever.
                                    if case .customEmoji = state.content.entityAt(flatOffset: replaceRange.location) {
                                        break
                                    }
                                    state = state.replacingFlatRange(replaceRange, with: NSAttributedString(string: text, attributes: [ChatTextInputAttributes.customEmoji: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: emojiAttribute.interactivelySelectedFromPackId, fileId: emojiAttribute.fileId, file: emojiAttribute.file)]))
                                    replacedUpperBound = replaceRange.lowerBound
                                }

                                // Caret preserved verbatim from the pre-existing behaviour: computed from
                                // the ORIGINAL range.lowerBound, so earlier replacements of a different
                                // length already drift it. That drift is pre-existing and deliberately not
                                // fixed inside a structural refactor.
                                let selectionPosition = range.lowerBound + (replacementText.string as NSString).length

                                return (ChatTextInputState(content: state.content, selectionRange: selectionPosition ..< selectionPosition), inputMode)
                            }
                            
                            return (textInputState, inputMode)
                        }
                        
                        if let richTextInputNode = strongSelf.richTextInputNode {
                            strongSelf.dismissedEmojiSuggestionPosition = currentEmojiSuggestion.position
                            strongSelf.updateInputField(textInputFrame: richTextInputNode.textFieldFrame, transition: .immediate)
                        }
                    }
                )),
                environment: {},
                containerSize: CGSize(width: self.bounds.width - sideInset * 2.0, height: 100.0)
            )
            
            let viewFrame = CGRect(origin: CGPoint(x: min(self.bounds.width - sideInset - viewSize.width, max(sideInset, floor(globalPosition.x - viewSize.width / 2.0))), y: globalPosition.y - 2.0 - viewSize.height), size: viewSize)
            currentEmojiSuggestionView.frame = viewFrame
            if let componentView = currentEmojiSuggestionView.componentView as? EmojiSuggestionsComponent.View {
                componentView.adjustBackground(relativePositionX: floor(globalPosition.x - viewFrame.minX))
            }
        }
    }

    /// The current caret rect mapped into `targetView`'s coordinate space, for callers that
    /// need to anchor UI (e.g. the emoji context panel) under the cursor. Routes through the
    /// rich node's coordinate-space-safe geometry query.
    public func currentCaretRect(in targetView: UIView) -> CGRect? {
        guard let richTextInputNode = self.richTextInputNode, let caretRect = richTextInputNode.currentCaretRect() else {
            return nil
        }
        return richTextInputNode.asNode.view.convert(caretRect, to: targetView)
    }
    
    private func updateCounterTextNode(backgroundSize: CGSize, transition: ContainedViewLayoutTransition) {
        var inputTextMaxLength: Int32?
        if let customInputTextMaxLength = self.customInputTextMaxLength {
            inputTextMaxLength = Int32(customInputTextMaxLength)
        } else if let presentationInterfaceState = self.presentationInterfaceState {
            if let editMessage = presentationInterfaceState.interfaceState.editMessage, let inputTextMaxLengthValue = editMessage.inputTextMaxLength {
                inputTextMaxLength = inputTextMaxLengthValue
            } else if case let .customChatContents(customChatContents) = presentationInterfaceState.subject, case .businessLinkSetup = customChatContents.kind {
                inputTextMaxLength = 4096
            }
        }
        
        if let presentationInterfaceState = self.presentationInterfaceState, let inputTextMaxLength {
            let textCount = Int32(self.richTextInputNode?.text.count ?? 0)
            let counterColor: UIColor = textCount > inputTextMaxLength ? presentationInterfaceState.theme.chat.inputPanel.panelControlDestructiveColor : presentationInterfaceState.theme.chat.inputPanel.panelControlColor
            
            let remainingCount = max(-999, inputTextMaxLength - textCount)
            let counterText = remainingCount >= 5 ? "" : "\(remainingCount)"
            self.counterTextNode.attributedText = NSAttributedString(string: counterText, font: counterFont, textColor: counterColor)
        } else {
            self.counterTextNode.attributedText = NSAttributedString(string: "", font: counterFont, textColor: .black)
        }
            
        let counterSize = self.counterTextNode.updateLayout(CGSize(width: 40.0, height: 40.0))
        let counterFrame = CGRect(origin: CGPoint(x: backgroundSize.width - 11.0 - counterSize.width, y: 4.0), size: CGSize(width: counterSize.width, height: counterSize.height))
        transition.updateFrame(node: self.counterTextNode, frame: counterFrame)
        transition.updateAlpha(node: self.counterTextNode, alpha: backgroundSize.height > 50.0 ? 1.0 : 0.0)
    }
    
    private func installEmojiSuggestionPreviewGesture(hostView: UIView) {
        let peekRecognizer = PeekControllerGestureRecognizer(contentAtPoint: { [weak self] point in
            guard let self else {
                return nil
            }
            return self.emojiSuggestionPeekContentAtPoint(point: point)
        }, present: { [weak self] content, sourceView, sourceRect in
            guard let strongSelf = self, let context = strongSelf.context else {
                return nil
            }
            
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let controller = makePeekController(presentationData: presentationData, content: content, sourceView: {
                return (sourceView, sourceRect)
            })
            //strongSelf.peekController = controller
            strongSelf.interfaceInteraction?.presentGlobalOverlayController(controller, nil)
            return controller
        }, updateContent: { [weak self] content in
            guard let strongSelf = self else {
                return
            }
            
            let _ = strongSelf
        })
        hostView.addGestureRecognizer(peekRecognizer)
    }
    
    private func emojiSuggestionPeekContentAtPoint(point: CGPoint) -> Signal<(UIView, CGRect, PeekControllerContent)?, NoError>? {
        guard let presentationInterfaceState = self.presentationInterfaceState else {
            return nil
        }
        guard let chatPeerId = presentationInterfaceState.renderedPeer?.peer?.id else {
            return nil
        }
        guard let context = self.context else {
            return nil
        }
        
        var maybeFile: TelegramMediaFile?
        var maybeItemLayer: CALayer?
        
        if let currentEmojiSuggestionView = self.currentEmojiSuggestionView?.componentView as? EmojiSuggestionsComponent.View {
            if let (itemLayer, file) = currentEmojiSuggestionView.item(at: point) {
                maybeFile = file
                maybeItemLayer = itemLayer
            }
        }
        
        guard let file = maybeFile else {
            return nil
        }
        guard let itemLayer = maybeItemLayer else {
            return nil
        }
        
        let _ = chatPeerId
        let _ = file
        let _ = itemLayer
        
        var collectionId: EngineItemCollectionId?
        for attribute in file.attributes {
            if case let .CustomEmoji(_, _, _, packReference) = attribute {
                switch packReference {
                case let .id(id, _):
                    collectionId = EngineItemCollectionId(namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: id)
                default:
                    break
                }
            }
        }
        
        var bubbleUpEmojiOrStickersets: [EngineItemCollectionId] = []
        if let collectionId {
            bubbleUpEmojiOrStickersets.append(collectionId)
        }
        
        let accountPeerId = context.account.peerId
        
        let _ = bubbleUpEmojiOrStickersets
        let _ = context
        let _ = accountPeerId
        
        return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: accountPeerId))
        |> map { peer -> Bool in
            var hasPremium = false
            if case let .user(user) = peer, user.isPremium {
                hasPremium = true
            }
            return hasPremium
        }
        |> deliverOnMainQueue
        |> map { [weak self, weak itemLayer] hasPremium -> (UIView, CGRect, PeekControllerContent)? in
            guard let strongSelf = self, let itemLayer = itemLayer else {
                return nil
            }
            
            let _ = strongSelf
            let _ = itemLayer
            
            var menuItems: [ContextMenuItem] = []
            menuItems.removeAll()
            
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let _ = presentationData
            
            var isLocked = false
            if !hasPremium {
                isLocked = file.isPremiumEmoji
                if isLocked && chatPeerId == context.account.peerId {
                    isLocked = false
                }
            }
            
            if let interaction = strongSelf.interfaceInteraction {
                let _ = interaction
                
                let sendEmoji: (TelegramMediaFile) -> Void = { file in
                    guard let self else {
                        return
                    }
                    
                    var text = "."
                    var emojiAttribute: ChatTextInputTextCustomEmojiAttribute?
                    loop: for attribute in file.attributes {
                        switch attribute {
                        case let .CustomEmoji(_, _, displayText, stickerPackReference):
                            text = displayText
                            
                            var packId: EngineItemCollectionId?
                            if case let .id(id, _) = stickerPackReference {
                                packId = EngineItemCollectionId(namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: id)
                            }
                            emojiAttribute = ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: packId, fileId: file.fileId.id, file: file)
                            break loop
                        default:
                            break
                        }
                    }
                    
                    if let emojiAttribute {
                        self.interfaceInteraction?.sendEmoji(text, emojiAttribute, true)
                    }
                }
                let setStatus: (TelegramMediaFile) -> Void = { file in
                    guard let self, let context = self.context else {
                        return
                    }

                    let _ = context.engine.accountData.setEmojiStatus(file: file, expirationDate: nil).startStandalone()
                    
                    var animateInAsReplacement = false
                    animateInAsReplacement = false
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    
                    let undoController = UndoOverlayController(presentationData: presentationData, content: .sticker(context: context, file: file, loop: true, title: nil, text: presentationData.strings.EmojiStatus_AppliedText, undoText: nil, customAction: nil), elevatedLayout: false, animateInAsReplacement: animateInAsReplacement, action: { _ in return false })
                    self.interfaceInteraction?.presentController(undoController, nil)
                }
                let copyEmoji: (TelegramMediaFile) -> Void = { file in
                    var text = "."
                    var emojiAttribute: ChatTextInputTextCustomEmojiAttribute?
                    loop: for attribute in file.attributes {
                        switch attribute {
                        case let .CustomEmoji(_, _, displayText, _):
                            text = displayText
                            
                            emojiAttribute = ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: file.fileId.id, file: file)
                            break loop
                        default:
                            break
                        }
                    }
                    
                    if let _ = emojiAttribute {
                        storeMessageTextInPasteboard(text, entities: [MessageTextEntity(range: 0 ..< (text as NSString).length, type: .CustomEmoji(stickerPack: nil, fileId: file.fileId.id))])
                    }
                }
                
                menuItems.append(.action(ContextMenuActionItem(text: presentationData.strings.EmojiPreview_SendEmoji, icon: { theme in
                    if let image = generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Download"), color: theme.actionSheet.primaryTextColor) {
                        return generateImage(image.size, rotatedContext: { size, context in
                            context.clear(CGRect(origin: CGPoint(), size: size))
                            
                            if let cgImage = image.cgImage {
                                context.draw(cgImage, in: CGRect(origin: CGPoint(), size: size))
                            }
                        })
                    } else {
                        return nil
                    }
                }, action: { _, f in
                    sendEmoji(file)
                    f(.default)
                })))
                
                menuItems.append(.action(ContextMenuActionItem(text: presentationData.strings.EmojiPreview_SetAsStatus, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Smile"), color: theme.actionSheet.primaryTextColor)
                }, action: { _, f in
                    f(.default)
                    
                    guard let strongSelf = self else {
                        return
                    }
                    
                    if hasPremium {
                        setStatus(file)
                    } else {
                        var replaceImpl: ((ViewController) -> Void)?
                        let controller = PremiumDemoScreen(context: context, subject: .animatedEmoji, action: {
                            let controller = PremiumIntroScreen(context: context, source: .animatedEmoji)
                            replaceImpl?(controller)
                        })
                        replaceImpl = { [weak controller] c in
                            controller?.replace(with: c)
                        }
                        strongSelf.interfaceInteraction?.getNavigationController()?.pushViewController(controller)
                    }
                })))
                
                menuItems.append(.action(ContextMenuActionItem(text: presentationData.strings.EmojiPreview_CopyEmoji, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.actionSheet.primaryTextColor)
                }, action: { _, f in
                    copyEmoji(file)
                    f(.default)
                })))
            }
            
            if menuItems.isEmpty {
                return nil
            }
            
            let content = StickerPreviewPeekContent(context: context, theme: presentationData.theme, strings: presentationData.strings, item: .pack(file), isLocked: isLocked, menu: menuItems, openPremiumIntro: { [weak self] in
                guard let self else {
                    return
                }
                guard let interfaceInteraction = self.interfaceInteraction else {
                    return
                }
                
                let _ = self
                let _ = interfaceInteraction
                
                let controller = PremiumIntroScreen(context: context, source: .stickers)
                //let _ = controller
                
                interfaceInteraction.getNavigationController()?.pushViewController(controller)
            })
            let _ = content
            //return nil
            
            return (strongSelf.view, itemLayer.convert(itemLayer.bounds, to: strongSelf.view.layer), content)
        }
    }
    
    private func updateTextNodeText(animated: Bool) {
        let inputHasText = !(self.richTextInputNode?.inputContentIsEmpty ?? true)
        
        var isScheduledMessages = false
        if case .scheduledMessages = self.presentationInterfaceState?.subject {
            isScheduledMessages = true
        }
        
        if let interfaceState = self.presentationInterfaceState {
            if (interfaceState.slowmodeState != nil && !isScheduledMessages && interfaceState.editMessageState == nil) || interfaceState.inputTextPanelState.contextPlaceholder != nil {
                self.textPlaceholderNode.isHidden = true
                self.slowmodePlaceholderNode?.isHidden = inputHasText
            } else {
                self.textPlaceholderNode.isHidden = inputHasText
                self.slowmodePlaceholderNode?.isHidden = true
            }
        }
        
        if let expandButton = self.expandButton {
            let transition: ContainedViewLayoutTransition = .immediate
            let inputHasText = !(self.richTextInputNode?.inputContentIsEmptyWhitespaceTrimmed ?? true)

            let isDictating = self.dictationStorage?.isDictating ?? false
            let isHiddenForLiveMove = self.dictationStorage?.hidesCornerControls ?? false
            let cornerAlpha: CGFloat = (inputHasText && !isDictating && !isHiddenForLiveMove) ? self.heightDependentExpandButtonAlpha : 0.0
            if cornerAlpha > 0.0, expandButton.icon.alpha == 0.0 {
                // Shown again at once: the blur its way out left on it goes.
                expandButton.icon.layer.filters = nil
            }
            ComponentTransition(transition).setAlpha(view: expandButton.button, alpha: cornerAlpha)
            ComponentTransition(transition).setAlpha(view: expandButton.icon, alpha: cornerAlpha)
        }

        self.updateTextHeight(animated: animated)
    }
    
    private func updateActionButtons(hasText: Bool, sendButtonIsLaidOut: Bool, transition: ContainedViewLayoutTransition) {
        let alphaTransition: ContainedViewLayoutTransition = transition.isAnimated ? .animated(duration: 0.2, curve: .easeInOut) : .immediate
        let blurTransitionIn: ComponentTransition = transition.isAnimated ? .easeInOut(duration: 0.18) : .immediate
        let blurTransitionOut: ComponentTransition = transition.isAnimated ? .easeInOut(duration: 0.18) : .immediate
        let sendButtonBlurOut: CGFloat = 4.0
        
        var hideMicButton = false
        var hideMicButtonBackground = false
        
        if self.customRightAction != nil {
            self.mediaActionButtons.isHidden = true
        }
        
        var mediaInputIsActive = false
        var keepSendButtonEnabled = self.keepSendButtonEnabled
        var hasForward = false
        if let presentationInterfaceState = self.presentationInterfaceState {
            if case .media = presentationInterfaceState.inputMode {
                mediaInputIsActive = true
            }
            
            if case let .customChatContents(customChatContents) = presentationInterfaceState.subject {
                switch customChatContents.kind {
                case .hashTagSearch:
                    break
                case .quickReplyMessageInput, .welcomeMessages:
                    break
                case .businessLinkSetup:
                    keepSendButtonEnabled = true
                }
            }
            
            if presentationInterfaceState.interfaceState.mediaDraftState != nil {
                keepSendButtonEnabled = true
            }
            if let editMessageState = presentationInterfaceState.editMessageState {
                if case let .media(value) = editMessageState.content, !value.isEmpty {
                    keepSendButtonEnabled = true
                }
            }
            hasForward = presentationInterfaceState.interfaceState.forwardMessageIds != nil
            
            hideMicButtonBackground = presentationInterfaceState.inputTextPanelState.mediaRecordingState != nil
        }
        if hasForward {
            keepSendButtonEnabled = true
        }
        
        if self.extendedSearchLayout {
            hideMicButton = true
            
            if !self.sendActionButtons.sendContainerNode.alpha.isZero {
                self.sendActionButtons.updateAccessibility()
                
                self.sendActionButtons.animatingSendButton = true
                self.sendActionButtons.updateSendButtonGlassVisibility(false, transition: alphaTransition)
                alphaTransition.updateAlpha(node: self.sendActionButtons.sendContainerNode, alpha: 0.0, completion: { [weak self] _ in
                    if let strongSelf = self {
                        strongSelf.sendActionButtons.animatingSendButton = false
                        strongSelf.applyUpdateSendButtonIcon()
                    }
                })
                
                blurTransitionOut.setBlur(layer: self.sendActionButtons.sendContainerNode.layer, radius: sendButtonBlurOut)
                
                if let sendButtonRadialStatusNode = self.sendActionButtons.sendButtonRadialStatusNode {
                    alphaTransition.updateAlpha(node: sendButtonRadialStatusNode, alpha: 0.0)
                }
            }
            if self.searchLayoutClearButton.alpha.isZero {
                alphaTransition.updateAlpha(layer: self.searchLayoutClearButton.layer, alpha: 1.0)
                alphaTransition.updateAlpha(layer: self.searchLayoutClearButtonIcon.layer, alpha: 1.0)
            }
        } else {
            if !self.searchLayoutClearButton.alpha.isZero {
                alphaTransition.updateAlpha(layer: self.searchLayoutClearButton.layer, alpha: 0.0)
                alphaTransition.updateAlpha(layer: self.searchLayoutClearButtonIcon.layer, alpha: 0.0)
            }
            
            let hasSlowModeButton = self.rightSlowModeInset > 0.0
            if hasSlowModeButton {
                hideMicButton = true
                if self.slowModeButton.alpha.isZero {
                    alphaTransition.updateAlpha(node: self.slowModeButton, alpha: 1.0)
                }
            } else {
                if !self.slowModeButton.alpha.isZero {
                    alphaTransition.updateAlpha(node: self.slowModeButton, alpha: 0.0)
                }
            }
            
            // With the media input open and no text, show the send button only when the layout has put it on
            // screen (a pending forward, a media draft, a media edit): the mic/expand button is moved off screen
            // then, so it is the only way to send. Otherwise the button is laid out at scale 0.001, and making it
            // opaque would only let a hardware Return send through a button the user cannot see.
            if hasText || (keepSendButtonEnabled && (sendButtonIsLaidOut || !mediaInputIsActive) && !hasSlowModeButton) {
                if self.sendActionButtons.sendContainerNode.alpha.isZero && self.rightSlowModeInset.isZero {
                    alphaTransition.updateAlpha(node: self.sendActionButtons.sendContainerNode, alpha: 1.0)
                    self.sendActionButtons.updateSendButtonGlassVisibility(true, transition: alphaTransition)
                    blurTransitionIn.setBlur(layer: self.sendActionButtons.sendContainerNode.layer, radius: 0.0)
                    transition.animatePositionAdditive(layer: self.sendActionButtons.sendButton.imageNode.layer, offset: CGPoint(x: -22.0, y: 18.0))
                    if let sendButtonRadialStatusNode = self.sendActionButtons.sendButtonRadialStatusNode {
                        alphaTransition.updateAlpha(node: sendButtonRadialStatusNode, alpha: 1.0)
                    }
                }
            } else {
                if !self.sendActionButtons.sendContainerNode.alpha.isZero {
                    self.sendActionButtons.animatingSendButton = true
                    self.sendActionButtons.updateSendButtonGlassVisibility(false, transition: alphaTransition)
                    alphaTransition.updateAlpha(node: self.sendActionButtons.sendContainerNode, alpha: 0.0, completion: { [weak self] _ in
                        if let strongSelf = self {
                            strongSelf.sendActionButtons.animatingSendButton = false
                            strongSelf.applyUpdateSendButtonIcon()
                        }
                    })
                    blurTransitionOut.setBlur(layer: self.sendActionButtons.sendContainerNode.layer, radius: sendButtonBlurOut)
                    if let sendButtonRadialStatusNode = self.sendActionButtons.sendButtonRadialStatusNode {
                        alphaTransition.updateAlpha(node: sendButtonRadialStatusNode, alpha: 0.0)
                    }
                    self.sendActionButtons.updateAccessibility()
                }
            }
        }
        
        let hideExpandMediaInput = false
        
        if mediaInputIsActive {
            hideMicButton = true
        }
        
        var displayStop = false
        if let interfaceState = self.presentationInterfaceState {
            displayStop = interfaceState.canStopIncomingStreamingMessage
            if case let .customChatContents(customChatContents) = interfaceState.subject {
                switch customChatContents.kind {
                case .hashTagSearch:
                    break
                case .quickReplyMessageInput, .welcomeMessages:
                    break
                case .businessLinkSetup:
                    hideMicButton = true
                }
            }
        }
        
        // The mic button's press handling begins on touch-*down* (micButtonInteractionBegan),
        // so a touch that lands on it can arm a recording before the Stop tap resolves —
        // stacking stopButton on top is not enough on its own.
        self.mediaActionButtons.stopButton.isHidden = !displayStop
        self.mediaActionButtons.micButton.isUserInteractionEnabled = !displayStop

        if displayStop {
            let alphaTransition = ComponentTransition(alphaTransition)
            alphaTransition.setAlpha(view: self.mediaActionButtons.micButton, alpha: 0.0)
            alphaTransition.setAlpha(view: self.mediaActionButtons.micButtonBackgroundView, alpha: 1.0)
            alphaTransition.setAlpha(view: self.mediaActionButtons.micButtonTintMaskView, alpha: 0.0)
            alphaTransition.setAlpha(view: self.mediaActionButtons.stopButtonIcon, alpha: 1.0)
            
            ComponentTransition(transition).setScale(view: self.mediaActionButtons.stopButtonIcon, scale: 1.0)
            ComponentTransition(transition).setScale(view: self.mediaActionButtons.micButton, scale: 0.001)
            ComponentTransition(transition).setScale(view: self.mediaActionButtons.micButtonTintMaskView, scale: 0.001)
        } else if hideMicButton || (mediaInputIsActive && !hideExpandMediaInput) {
            ComponentTransition(alphaTransition).setAlpha(view: self.mediaActionButtons.stopButtonIcon, alpha: 0.0)
            ComponentTransition(transition).setScale(view: self.mediaActionButtons.stopButtonIcon, scale: 0.001)
            ComponentTransition(transition).setScale(view: self.mediaActionButtons.micButton, scale: 1.0)
            ComponentTransition(transition).setScale(view: self.mediaActionButtons.micButtonTintMaskView, scale: 1.0)
            
            if !self.mediaActionButtons.micButton.alpha.isZero {
                alphaTransition.updateAlpha(layer: self.mediaActionButtons.micButton.layer, alpha: 0.0)
                alphaTransition.updateAlpha(layer: self.mediaActionButtons.micButtonBackgroundView.layer, alpha: 0.0)
                alphaTransition.updateAlpha(layer: self.mediaActionButtons.micButtonTintMaskView.layer, alpha: 0.0)
            }
        } else {
            ComponentTransition(alphaTransition).setAlpha(view: self.mediaActionButtons.stopButtonIcon, alpha: 0.0)
            ComponentTransition(transition).setScale(view: self.mediaActionButtons.stopButtonIcon, scale: 0.001)
            ComponentTransition(transition).setScale(view: self.mediaActionButtons.micButton, scale: 1.0)
            ComponentTransition(transition).setScale(view: self.mediaActionButtons.micButtonTintMaskView, scale: 1.0)
            
            let micAlpha: CGFloat = self.mediaActionButtons.micButton.fadeDisabled && self.mediaActionButtons.micButton.doneAction == nil ? 0.5 : 1.0
            if !self.mediaActionButtons.micButton.alpha.isEqual(to: micAlpha) {
                alphaTransition.updateAlpha(layer: self.mediaActionButtons.micButton.layer, alpha: micAlpha)
                alphaTransition.updateAlpha(layer: self.mediaActionButtons.micButtonTintMaskView.layer, alpha: micAlpha)
            }
            
            if hideMicButtonBackground {
                alphaTransition.updateAlpha(layer: self.mediaActionButtons.micButtonBackgroundView.layer, alpha: 0.0)
            } else {
                alphaTransition.updateAlpha(layer: self.mediaActionButtons.micButtonBackgroundView.layer, alpha: 1.0)
            }
        }
        
        if mediaInputIsActive && !hideExpandMediaInput {
            if self.mediaActionButtons.expandMediaInputButtonBackgroundView.alpha.isZero {
                self.mediaActionButtons.expandMediaInputButtonBackgroundView.alpha = 1.0
                if alphaTransition.isAnimated {
                    self.mediaActionButtons.expandMediaInputButtonBackgroundView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
        } else {
            if !self.mediaActionButtons.expandMediaInputButtonBackgroundView.alpha.isZero {
                alphaTransition.updateAlpha(layer: self.mediaActionButtons.expandMediaInputButtonBackgroundView.layer, alpha: 0.0)
            }
        }
        
        self.sendActionButtons.updateAccessibility()
        self.mediaActionButtons.updateAccessibility()
    }
    
    /// The text field's height for the text it holds now, as the panel lays it out.
    func measuredTextFieldHeight() -> CGFloat? {
        guard let (width, leftInset, rightInset, bottomInset, additionalSideInsets, maxHeight, _, metrics, _, _, deviceMetrics) = self.validLayout, let interfaceState = self.presentationInterfaceState else {
            return nil
        }
        let compactBottomSideInset = self.compactBottomSideInset(bottomInset: bottomInset, deviceMetrics: deviceMetrics)
        let baseWidth = width - (leftInset + compactBottomSideInset) - self.leftMenuInset - (rightInset + compactBottomSideInset) - self.rightSlowModeInset + self.currentTextInputBackgroundWidthOffset - additionalSideInsets.right
        return self.calculateTextFieldMetrics(width: baseWidth, sendActionControlsWidth: self.sendActionButtons.bounds.width, maxHeight: maxHeight, metrics: metrics, bottomInset: bottomInset, interfaceState: interfaceState).textFieldHeight
    }

    private func updateTextHeight(animated: Bool) {
        if let (width, leftInset, rightInset, bottomInset, additionalSideInsets, maxHeight, _, metrics, _, _, deviceMetrics) = self.validLayout, let interfaceState = self.presentationInterfaceState {
            var leftInset = leftInset
            var rightInset = rightInset
            let compactBottomSideInset = self.compactBottomSideInset(bottomInset: bottomInset, deviceMetrics: deviceMetrics)
            leftInset += compactBottomSideInset
            rightInset += compactBottomSideInset
            
            let baseWidth = width - leftInset - self.leftMenuInset - rightInset - self.rightSlowModeInset + self.currentTextInputBackgroundWidthOffset - additionalSideInsets.right
            let (_, textFieldHeight, _) = self.calculateTextFieldMetrics(width: baseWidth, sendActionControlsWidth: self.sendActionButtons.bounds.width, maxHeight: maxHeight, metrics: metrics, bottomInset: bottomInset, interfaceState: interfaceState)
            let panelHeight = self.panelHeight(textFieldHeight: textFieldHeight, metrics: metrics, bottomInset: bottomInset)
            if !self.bounds.size.height.isEqual(to: panelHeight) {
                self.updateHeight(animated)
            } else {
                if let richTextInputNode = self.richTextInputNode {
                    self.updateInputField(textInputFrame: richTextInputNode.textFieldFrame, transition: .immediate)
                }
                self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
            }
        }
    }
    
    func updateIsProcessingInlineRequest(_ value: Bool) {
        if value {
            if self.searchActivityIndicator == nil, let currentState = self.presentationInterfaceState {
                let searchActivityIndicator = ActivityIndicator(type: .custom(currentState.theme.list.itemAccentColor, 20.0, 1.5, true))
                searchActivityIndicator.isUserInteractionEnabled = false
                self.searchActivityIndicator = searchActivityIndicator
                let indicatorSize = searchActivityIndicator.measure(CGSize(width: 100.0, height: 100.0))
                let size = self.searchLayoutClearButton.bounds.size
                searchActivityIndicator.frame = CGRect(origin: CGPoint(x: floor((size.width - indicatorSize.width) / 2.0) + 0.0, y: floor((size.height - indicatorSize.height) / 2.0) - 0.0), size: indicatorSize)
                //self.searchLayoutClearImageNode.isHidden = true
                self.searchLayoutClearButton.addSubnode(searchActivityIndicator)
            }
        } else if let searchActivityIndicator = self.searchActivityIndicator {
            self.searchActivityIndicator = nil
            //self.searchLayoutClearImageNode.isHidden = false
            searchActivityIndicator.removeFromSupernode()
        }
    }
    
    public func chatInputTextNodeShouldReturn(modifierFlags: UIKeyModifierFlags) -> Bool {
        if let supportReturnAction = self.supportReturnAction, supportReturnAction() {
            return false
        }
        let supportPressIsNew = self.supportHardwareReturnIsNewPress?() ?? false
        let modifiersSend: Bool
        if let context = self.context, context.sharedContext.currentChatSettings.with({ $0 }).sendWithCmdEnter {
            modifiersSend = modifierFlags.contains(.command)
        } else {
            modifiersSend = modifierFlags.isEmpty
        }
        var shouldSendMessage = false
        if self.sendActionButtons.sendButton.supernode != nil && !self.sendActionButtons.sendButton.isHidden && !self.sendActionButtons.sendContainerNode.alpha.isZero {
            shouldSendMessage = modifiersSend
        }
        if shouldSendMessage {
            self.sendButtonPressed()
            return false
        }
        if modifiersSend, let doneAction = self.mediaActionButtons.micButton.doneAction, !self.mediaActionButtons.isHidden, !self.mediaActionButtons.alpha.isZero {
            if supportPressIsNew {
                doneAction()
            }
            return false
        }
        
        return true
    }
    
    public func supportSetReturnKeyType(_ returnKeyType: UIReturnKeyType) {
        guard let richTextInputNode = self.richTextInputNode, richTextInputNode.returnKeyType != returnKeyType else {
            return
        }
        richTextInputNode.returnKeyType = returnKeyType
        if richTextInputNode.isInputFirstResponder {
            richTextInputNode.reloadInputViews()
        }
    }

    public func supportSendIfPossible() {
        if self.sendActionButtons.sendButton.supernode != nil && !self.sendActionButtons.sendButton.isHidden && !self.sendActionButtons.sendContainerNode.alpha.isZero {
            self.sendButtonPressed()
        }
    }

    @objc public func editableTextNodeShouldReturn(_ editableTextNode: ASEditableTextNode) -> Bool {
        return self.chatInputTextNodeShouldReturn(modifierFlags: [])
    }
    
    private func applyUpdateSendButtonIcon() {
        if let interfaceState = self.presentationInterfaceState {
            var sendButtonHasApplyIcon = interfaceState.interfaceState.editMessage != nil
            if case let .customChatContents(customChatContents) = interfaceState.subject {
                switch customChatContents.kind {
                case .hashTagSearch:
                    break
                case .quickReplyMessageInput, .welcomeMessages:
                    break
                case .businessLinkSetup:
                    sendButtonHasApplyIcon = true
                }
            }
            
            if sendButtonHasApplyIcon != self.sendActionButtons.sendButtonHasApplyIcon {
                self.sendActionButtons.sendButtonHasApplyIcon = sendButtonHasApplyIcon
                if self.sendActionButtons.sendButtonHasApplyIcon {
                    self.sendActionButtons.sendButton.setImage(self.sendActionButtons.sendButtonGlassIcon(PresentationResourcesChat.chatInputPanelApplyIconImage(interfaceState.theme), interfaceState: interfaceState), for: [])
                } else {
                    if case .scheduledMessages = interfaceState.subject {
                        self.sendActionButtons.sendButton.setImage(self.sendActionButtons.sendButtonGlassIcon(PresentationResourcesChat.chatInputPanelScheduleIconImage(interfaceState.theme), interfaceState: interfaceState), for: [])
                    } else {
                        self.sendActionButtons.sendButton.setImage(self.sendActionButtons.sendButtonGlassIcon(PresentationResourcesChat.chatInputPanelSendIconImage(interfaceState.theme), interfaceState: interfaceState), for: [])
                    }
                }
            }
        }
    }
    
    public func chatInputTextNodeDidChangeSelection(dueToEditing: Bool) {
        if !dueToEditing && !self.updatingInputState {
            let inputTextState = self.inputTextState
            self.interfaceInteraction?.updateTextInputStateAndMode({ _, inputMode in return (inputTextState, inputMode) })
        }
        
        if let richTextInputNode = self.richTextInputNode, let presentationInterfaceState = self.presentationInterfaceState {
            if case .format = self.inputMenu.state {
                self.inputMenu.hide()
            }

            let baseFontSize = chatTextInputBaseFontSize(for: presentationInterfaceState.fontSize)
            richTextInputNode.refreshTextInputTypingAttributes(textColor: presentationInterfaceState.theme.chat.inputPanel.primaryTextColor, baseFontSize: baseFontSize)

            // The node owns the spoiler-reveal flow now; the panel just hands it the live theme inputs.
            if let context = self.context {
                richTextInputNode.updateSpoilersRevealed(context: context, baseFontSize: chatTextInputBaseFontSize(for: presentationInterfaceState.fontSize), textColor: presentationInterfaceState.theme.chat.inputPanel.inputTextColor, primaryTextColor: presentationInterfaceState.theme.chat.inputPanel.primaryTextColor, accentTextColor: presentationInterfaceState.theme.chat.inputPanel.panelControlAccentColor, availableEmojis: (self.context?.animatedEmojiStickersValue.keys).flatMap(Set.init) ?? Set(), emojiViewProvider: self.emojiViewProvider, animated: true)
            }

            self.updateInputField(textInputFrame: richTextInputNode.textFieldFrame, transition: .immediate)
        }
    }
    
    @objc public func editableTextNodeDidChangeSelection(_ editableTextNode: ASEditableTextNode, fromSelectedRange: NSRange, toSelectedRange: NSRange, dueToEditing: Bool) {
        self.chatInputTextNodeDidChangeSelection(dueToEditing: dueToEditing)
    }
    
    public func chatInputTextNodeDidBeginEditing() {
        guard let interfaceInteraction = self.interfaceInteraction, let presentationInterfaceState = self.presentationInterfaceState else {
            return
        }
        
        switch presentationInterfaceState.inputMode {
        case .text:
            break
        case .media:
            break
        case .inputButtons, .none:
            if self.richTextInputNode?.keyboardInputView == nil {
                interfaceInteraction.updateInputModeAndDismissedButtonKeyboardMessageId({ state in
                    return (.text, state.keyboardButtonsMessage?.id)
                })
            }
        }
        
        self.inputMenu.activate()
        
        if let touchDownGestureRecognizer = self.touchDownGestureRecognizer {
            self.richTextInputNode?.inputView.addGestureRecognizer(touchDownGestureRecognizer)
        }
    }

    @objc public func editableTextNodeDidBeginEditing(_ editableTextNode: ASEditableTextNode) {
        self.chatInputTextNodeDidBeginEditing()
    }
    
    public var skipPresentationInterfaceStateUpdate = false
    public func chatInputTextNodeDidFinishEditing() {
        guard let richTextInputNode = self.richTextInputNode else {
            return
        }

        self.storedInputLanguage = richTextInputNode.primaryLanguage
        self.inputMenu.deactivate()
        self.dismissedEmojiSuggestionPosition = nil
        
        if let presentationInterfaceState = self.presentationInterfaceState, !self.skipPresentationInterfaceStateUpdate {
            if let peer = presentationInterfaceState.renderedPeer?.peer as? TelegramUser, peer.botInfo != nil, let keyboardButtonsMessage = presentationInterfaceState.keyboardButtonsMessage, let keyboardMarkup = keyboardButtonsMessage.visibleButtonKeyboardMarkup, keyboardMarkup.flags.contains(.persistent) {
                self.interfaceInteraction?.updateInputModeAndDismissedButtonKeyboardMessageId { _ in
                    return (.inputButtons(persistent: true), nil)
                }
            } else {
                switch presentationInterfaceState.inputMode {
                case .text:
                    self.interfaceInteraction?.updateInputModeAndDismissedButtonKeyboardMessageId { _ in
                        return (.none, nil)
                    }
                case .media:
                    break
                default:
                    break
                }
            }
        }
        
        if let touchDownGestureRecognizer = self.touchDownGestureRecognizer {
            self.richTextInputNode?.inputView.removeGestureRecognizer(touchDownGestureRecognizer)
        }
    }
    
    public func editableTextNodeDidFinishEditing(_ editableTextNode: ASEditableTextNode) {
        self.chatInputTextNodeDidFinishEditing()
    }
    
    public func chatInputTextNodeBackspaceWhileEmpty() {
    }
    
    public func chatInputTextNodeHardwareTab() {
        self.supportHardwareTabAction?()
    }
    
    public func editableTextNodeTarget(forAction action: Selector) -> ASEditableTextNodeTargetForAction? {
        if action == makeSelectorFromString("_accessibilitySpeak:") {
            if case .format = self.inputMenu.state {
                return ASEditableTextNodeTargetForAction(target: nil)
            } else if let richTextInputNode = self.richTextInputNode, richTextInputNode.selectedRange.length > 0 {
                return ASEditableTextNodeTargetForAction(target: self)
            } else {
                return ASEditableTextNodeTargetForAction(target: nil)
            }
        } else if action == makeSelectorFromString("_accessibilitySpeakSpellOut:") {
            if case .format = self.inputMenu.state {
                return ASEditableTextNodeTargetForAction(target: nil)
            } else if let richTextInputNode = self.richTextInputNode, richTextInputNode.selectedRange.length > 0 {
                return nil
            } else {
                return ASEditableTextNodeTargetForAction(target: nil)
            }
        } else if action == makeSelectorFromString("_accessibilitySpeakLanguageSelection:") || action == makeSelectorFromString("_accessibilityPauseSpeaking:") || action == makeSelectorFromString("_accessibilitySpeakSentence:") {
            return ASEditableTextNodeTargetForAction(target: nil)
        } else if action == makeSelectorFromString("_showTextStyleOptions:") {
            if #available(iOS 16.0, *) {
                return ASEditableTextNodeTargetForAction(target: nil)
            } else {
                if case .general = self.inputMenu.state {
                    let attributedText = self.richTextInputNode?.attributedText
                    if let richTextInputNode = self.richTextInputNode, attributedText == nil || attributedText!.length == 0 || richTextInputNode.selectedRange.length == 0 {
                        return ASEditableTextNodeTargetForAction(target: nil)
                    }
                    return ASEditableTextNodeTargetForAction(target: self)
                } else {
                    return ASEditableTextNodeTargetForAction(target: nil)
                }
            }
        } else if action == makeSelectorFromString("_translate:") {
            if let richTextInputNode = self.richTextInputNode, richTextInputNode.selectedRange.length > 0 {
                return ASEditableTextNodeTargetForAction(target: self)
            } else {
                return ASEditableTextNodeTargetForAction(target: nil)
            }
        } else if action == #selector(self.formatAttributesBold(_:)) || action == #selector(self.formatAttributesItalic(_:)) || action == #selector(self.formatAttributesMonospace(_:)) || action == #selector(self.formatAttributesLink(_:)) || action == #selector(self.formatAttributesStrikethrough(_:)) || action == #selector(self.formatAttributesUnderline(_:)) || action == #selector(self.formatAttributesSpoiler(_:)) || action == #selector(self.formatAttributesQuote(_:)) || action == #selector(self.formatAttributesCodeBlock(_:)) {
            if case .format = self.inputMenu.state {
                if action == #selector(self.formatAttributesSpoiler(_:)), let selectedRange = self.richTextInputNode?.selectedRange {
                    var intersectsMonospace = false
                    self.inputTextState.inputText.enumerateAttributes(in: selectedRange, options: [], using: { attributes, _, _ in
                        if let _ = attributes[ChatTextInputAttributes.monospace] {
                            intersectsMonospace = true
                        }
                    })
                    if !intersectsMonospace {
                        return ASEditableTextNodeTargetForAction(target: self)
                    } else {
                        return ASEditableTextNodeTargetForAction(target: nil)
                    }
                } else if action == #selector(self.formatAttributesQuote(_:)), let selectedRange = self.richTextInputNode?.selectedRange {
                    let _ = selectedRange
                    return ASEditableTextNodeTargetForAction(target: self)
                } else if action == #selector(self.formatAttributesCodeBlock(_:)), let selectedRange = self.richTextInputNode?.selectedRange {
                    let _ = selectedRange
                    return ASEditableTextNodeTargetForAction(target: self)
                } else if action == #selector(self.formatAttributesMonospace(_:)), let selectedRange = self.richTextInputNode?.selectedRange {
                    var intersectsSpoiler = false
                    self.inputTextState.inputText.enumerateAttributes(in: selectedRange, options: [], using: { attributes, _, _ in
                        if let _ = attributes[ChatTextInputAttributes.spoiler] {
                            intersectsSpoiler = true
                        }
                    })
                    if !intersectsSpoiler {
                        return ASEditableTextNodeTargetForAction(target: self)
                    } else {
                        return ASEditableTextNodeTargetForAction(target: nil)
                    }
                } else {
                    return ASEditableTextNodeTargetForAction(target: self)
                }
            } else {
                return ASEditableTextNodeTargetForAction(target: nil)
            }
        }
        if case .format = self.inputMenu.state {
            return ASEditableTextNodeTargetForAction(target: nil)
        }
        return nil
    }
    
    var suggestedActionCounter: Int = 0
    
    @available(iOS 13.0, *)
    public func chatInputTextNodeMenu(forTextRange textRange: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu {
        guard let richTextInputNode = self.richTextInputNode else {
            return UIMenu(children: [])
        }
        
        var actions = suggestedActions
        
        if #available(iOS 16.0, *) {
            if let index = actions.firstIndex(where: { $0.description.contains("identifier = com.apple.menu.replace;") }), let subMenu = actions[index] as? UIMenu {
                var filteredChildren = subMenu.children
                if let subIndex = filteredChildren.firstIndex(where: { $0.description.contains("identifier = com.apple.menu.autofill;") }) {
                    filteredChildren.remove(at: subIndex)
                }
                actions[index] = UIMenu(title: subMenu.title, subtitle: subMenu.subtitle, image: subMenu.image, identifier: subMenu.identifier, options: subMenu.options, children: filteredChildren)
            }
        }
        
        if richTextInputNode.attributedText == nil || richTextInputNode.attributedText!.length == 0 || richTextInputNode.selectedRange.length == 0 {
        } else {
            var children: [UIAction] = []
            
            var hasSpoilers = true
            if self.presentationInterfaceState?.chatLocation.peerId?.namespace == Namespaces.Peer.SecretChat {
                hasSpoilers = false
            }
            
            if hasSpoilers {
                children.append(UIAction(title: self.strings?.TextFormat_Quote ?? "Quote", image: nil) { [weak self] (action) in
                    if let strongSelf = self {
                        strongSelf.formatAttributesQuote(strongSelf)
                    }
                })
            }
            
            if hasSpoilers {
                children.append(UIAction(title: self.strings?.TextFormat_Spoiler ?? "Spoiler", image: nil) { [weak self] (action) in
                    if let strongSelf = self {
                        strongSelf.formatAttributesSpoiler(strongSelf)
                    }
                })
            }
            
            children.append(contentsOf: [
                UIAction(title: self.strings?.TextFormat_Bold ?? "Bold", image: nil) { [weak self] (action) in
                    if let strongSelf = self {
                        strongSelf.formatAttributesBold(strongSelf)
                    }
                },
                UIAction(title: self.strings?.TextFormat_Italic ?? "Italic", image: nil) { [weak self] (action) in
                    if let strongSelf = self {
                        strongSelf.formatAttributesItalic(strongSelf)
                    }
                },
                UIAction(title: self.strings?.TextFormat_Monospace ?? "Monospace", image: nil) { [weak self] (action) in
                    if let strongSelf = self {
                        strongSelf.formatAttributesMonospace(strongSelf)
                    }
                },
                UIAction(title: self.strings?.TextFormat_Link ?? "Link", image: nil) { [weak self] (action) in
                    if let strongSelf = self {
                        strongSelf.formatAttributesLink(strongSelf)
                    }
                }
            ])
            
            if hasSpoilers {
                children.append(UIAction(title: self.strings?.TextFormat_Date ?? "Date", image: nil) { [weak self] (action) in
                    if let strongSelf = self {
                        strongSelf.formatAttributesDate(strongSelf)
                    }
                })
            }
            
            children.append(contentsOf: [
                UIAction(title: self.strings?.TextFormat_Strikethrough ?? "Strikethrough", image: nil) { [weak self] (action) in
                    if let strongSelf = self {
                        strongSelf.formatAttributesStrikethrough(strongSelf)
                    }
                },
                UIAction(title: self.strings?.TextFormat_Underline ?? "Underline", image: nil) { [weak self] (action) in
                    if let strongSelf = self {
                        strongSelf.formatAttributesUnderline(strongSelf)
                    }
                }
            ] as [UIAction])
            
            children.append(UIAction(title: self.strings?.TextFormat_Code ?? "Code", image: nil) { [weak self] (action) in
                if let strongSelf = self {
                    strongSelf.formatAttributesCodeBlock(strongSelf)
                }
            })
            
            let formatMenu = UIMenu(title: self.strings?.TextFormat_Format ?? "Format", image: nil, children: children)
            actions.insert(formatMenu, at: 1)
        }
        return UIMenu(children: actions)
    }

    /// Transforms the editor's default edit-menu elements for the NEW (native) rich-text editor backend.
    /// Drops the editor's built-in "Format" submenu and inserts the composer's richer one (same strings +
    /// secret-chat gating as `chatInputTextNodeMenu`), routing each action to the editor's native engine via
    /// `performFormatAction`; `Link` reuses the host link UI via `openLinkEditing`. Look Up / Translate /
    /// Share (in `defaultElements`) are preserved. The editor calls this (through `contextMenuItemsProvider`)
    /// only for a non-collapsed selection, so no selection check is needed here.
    @available(iOS 16.0, *)
    private func buildRichTextContextMenuElements(defaultElements: [UIMenuElement]) -> [UIMenuElement] {
        guard let richTextInputNode = self.richTextInputNode else {
            return defaultElements
        }

        var hasSpoilers = true
        if self.presentationInterfaceState?.chatLocation.peerId?.namespace == Namespaces.Peer.SecretChat {
            hasSpoilers = false
        }

        var children: [UIAction] = []
        if hasSpoilers {
            children.append(UIAction(title: self.strings?.TextFormat_Quote ?? "Quote", image: nil) { [weak richTextInputNode] _ in
                richTextInputNode?.performFormatAction(.quote)
            })
            children.append(UIAction(title: self.strings?.RichText_MenuPullquote ?? "Pull Quote", image: nil) { [weak richTextInputNode] _ in
                richTextInputNode?.performFormatAction(.pullQuote)
            })
            children.append(UIAction(title: self.strings?.TextFormat_Spoiler ?? "Spoiler", image: nil,
                                     attributes: richTextInputNode.canPerformFormatAction(.spoiler) ? [] : .disabled) { [weak richTextInputNode] _ in
                richTextInputNode?.performFormatAction(.spoiler)
            })
        }
        // Inline formats are disabled where they cannot apply — a selection wholly in code, whose
        // model is plain text (a `Pre` entity holds no other entity) — rather than offered as no-ops.
        children.append(contentsOf: [
            UIAction(title: self.strings?.TextFormat_Bold ?? "Bold", image: nil,
                     attributes: richTextInputNode.canPerformFormatAction(.bold) ? [] : .disabled) { [weak richTextInputNode] _ in
                richTextInputNode?.performFormatAction(.bold)
            },
            // Disabled where italic cannot apply (a pull quote's body is italic by role and the
            // model cannot carry it there), rather than offered as a silent no-op.
            UIAction(title: self.strings?.TextFormat_Italic ?? "Italic", image: nil,
                     attributes: richTextInputNode.canPerformFormatAction(.italic) ? [] : .disabled) { [weak richTextInputNode] _ in
                richTextInputNode?.performFormatAction(.italic)
            },
            UIAction(title: self.strings?.TextFormat_Monospace ?? "Monospace", image: nil,
                     attributes: richTextInputNode.canPerformFormatAction(.monospace) ? [] : .disabled) { [weak richTextInputNode] _ in
                richTextInputNode?.performFormatAction(.monospace)
            },
            // A link is an inline format: it reaches exactly the text Bold reaches.
            UIAction(title: self.strings?.TextFormat_Link ?? "Link", image: nil,
                     attributes: richTextInputNode.canPerformFormatAction(.bold) ? [] : .disabled) { [weak self] _ in
                self?.interfaceInteraction?.openLinkEditing()
            }
        ])
        if hasSpoilers {
            children.append(UIAction(title: self.strings?.TextFormat_Date ?? "Date", image: nil) { [weak richTextInputNode] _ in
                richTextInputNode?.performFormatAction(.date)
            })
        }
        children.append(contentsOf: [
            UIAction(title: self.strings?.TextFormat_Strikethrough ?? "Strikethrough", image: nil,
                     attributes: richTextInputNode.canPerformFormatAction(.strikethrough) ? [] : .disabled) { [weak richTextInputNode] _ in
                richTextInputNode?.performFormatAction(.strikethrough)
            },
            UIAction(title: self.strings?.TextFormat_Underline ?? "Underline", image: nil,
                     attributes: richTextInputNode.canPerformFormatAction(.underline) ? [] : .disabled) { [weak richTextInputNode] _ in
                richTextInputNode?.performFormatAction(.underline)
            }
        ])
        children.append(UIAction(title: self.strings?.TextFormat_Code ?? "Code", image: nil) { [weak richTextInputNode] _ in
            richTextInputNode?.performFormatAction(.code)
        })

        let formatMenu = UIMenu(title: self.strings?.TextFormat_Format ?? "Format", image: nil, children: children)

        // Drop the editor's built-in "Format" submenu by its language-independent identifier, then
        // splice in the composer's after the system Cut/Copy/Paste actions.
        var elements = defaultElements.filter { ($0 as? UIMenu)?.identifier != UIMenu.Identifier("org.telegram.RichTextEditor.format") }
        let insertIndex = min(1, elements.count)
        elements.insert(formatMenu, at: insertIndex)
        return elements
    }

    @available(iOS 16.0, *)
    public func editableTextNodeMenu(_ editableTextNode: ASEditableTextNode, forTextRange textRange: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu {
        return chatInputTextNodeMenu(forTextRange: textRange, suggestedActions: suggestedActions)
    }
    
    private var currentSpeechHolder: SpeechSynthesizerHolder?
    @objc public func _accessibilitySpeak(_ sender: Any) {
        var text = ""
        self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
            text = current.inputText.attributedSubstring(from: NSMakeRange(current.selectionRange.lowerBound, current.selectionRange.count)).string
            return (current, inputMode)
        }
        if let speechHolder = speakText(text: text) {
            speechHolder.completion = { [weak self, weak speechHolder] in
                if let strongSelf = self, strongSelf.currentSpeechHolder == speechHolder {
                    strongSelf.currentSpeechHolder = nil
                }
            }
            self.currentSpeechHolder = speechHolder
        }
        if #available(iOS 13.0, *) {
            UIMenuController.shared.hideMenu()
        } else {
            UIMenuController.shared.isMenuVisible = false
            UIMenuController.shared.update()
        }
    }
    
    @objc public func _translate(_ sender: Any) {
        var text = NSAttributedString()
        self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
            text = current.inputText.attributedSubstring(from: NSMakeRange(current.selectionRange.lowerBound, current.selectionRange.count))
            return (current, inputMode)
        }
        self.interfaceInteraction?.presentInputTextTranslation(text, { [weak self] attributedString in
            guard let self else {
                return
            }
            self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                if !current.selectionRange.isEmpty {
                    let range = NSRange(location: current.selectionRange.lowerBound, length: current.selectionRange.count)
                    return (current.replacingFlatRange(range, with: attributedString), .text)
                } else {
                    // No selection: the whole composer is replaced by newly translated text. Building a
                    // fresh state is correct here — there is no existing structure to preserve, and
                    // mapping one blob of translation back onto blocks is not well defined.
                    return (ChatTextInputState(inputText: attributedString), inputMode)
                }
            }
        })
    }
    
    @objc public func _showTextStyleOptions(_ sender: Any) {
        if let richTextInputNode = self.richTextInputNode {
            self.inputMenu.format(view: richTextInputNode.inputView, rect: richTextInputNode.selectionRect.offsetBy(dx: 0.0, dy: -richTextInputNode.inputContentOffset.y).insetBy(dx: 0.0, dy: -1.0))
        }
    }
    
    /// The chat's hardware-keyboard format shortcuts (⌘B, ⌘I, ⌘U, ⇧⌘M, ⇧⌘X, ⇧⌘P, and ⇧⌘N as
    /// `.clearFormatting`, `ChatControllerKeyShortcuts.swift`). On the native engine the shortcut runs
    /// the editor's own command — the one the Format menu runs — and returns true; on the legacy
    /// backend it does nothing and returns false, and the caller keeps its input-state path.
    ///
    /// The engine must not take the input-state path: `chatTextInputAddFormattingAttribute` rebuilds the
    /// whole composer from `state.inputText`, whose `NSAttributedString` has no vocabulary for tables,
    /// details, headings, lists or a pull quote's author, so ⌘B deleted or demoted them, and the result
    /// arrived as a host document set, not an undo step of its own (`HarnessChatFormatShortcutTests`).
    public func performNativeFormatShortcut(_ action: ChatRichTextFormatAction) -> Bool {
        guard let richTextInputNode = self.richTextInputNode, richTextInputNode.usesNativeRichTextEngine else {
            return false
        }
        richTextInputNode.performFormatAction(action)
        return true
    }

    /// The legacy text view's half of a hardware format shortcut (⌘B, ⌘I, ⌘U, ⇧⌘M, ⇧⌘X, ⇧⌘P,
    /// ⇧⌘N): the chat's input-state transform, applied as ONE undoable step on the text view — the
    /// Format menu's `applyFormattingAttribute` rule. Run bare, the echo was an attribute-only
    /// write, which keeps UIKit's typing steps and records nothing, so undo after ⌘B took back the
    /// typing and left the bold on nothing (`HarnessLegacyFormatShortcutUndoTests`). Returns false
    /// when the input is not the legacy text view, and the caller keeps its own path.
    public var supportComposerTextAndSelection: (text: String, selection: NSRange)? {
        guard let richTextInputNode = self.richTextInputNode else {
            return nil
        }
        return (richTextInputNode.currentInputContent().content.plainText, richTextInputNode.selectedRange)
    }
    
    public func supportInsertTemplateValue(_ value: String, replacing range: NSRange?) {
        if value.isEmpty {
            // The engine editor's insert ignores empty text, which would leave the key in place.
            if let range, let richTextInputNode = self.richTextInputNode {
                richTextInputNode.selectedRange = range
                richTextInputNode.deleteBackward()
            }
            return
        }
        let text = NSAttributedString(string: value)
        if let richTextInputNode = self.richTextInputNode {
            if let range {
                richTextInputNode.selectedRange = range
            }
            let contentBefore = richTextInputNode.currentInputContent().content
            if richTextInputNode.insertTextOnUsersBehalf(text), richTextInputNode.currentInputContent().content != contentBefore {
                return
            }
        }
        let apply: () -> Void = {
            self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                return (supportTemplateInputState(current, inserting: text, replacing: range), inputMode)
            }
        }
        if let textView = self.richTextInputNode?.inputView as? ChatInputTextView {
            textView.performUndoableTextChange(apply)
        } else {
            apply()
        }
    }
    
    public func performLegacyFormatShortcut(_ transform: @escaping (ChatTextInputState) -> ChatTextInputState) -> Bool {
        guard let textView = self.richTextInputNode?.inputView as? ChatInputTextView else {
            return false
        }
        textView.performUndoableTextChange {
            self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                return (transform(current), inputMode)
            }
        }
        return true
    }

    /// A Format command. On the legacy backend the new state comes back through
    /// `updateInputTextState`, a programmatic text set that would clear the text view's undo stack;
    /// `performUndoableTextChange` makes the command one undoable step instead. (The native editor
    /// records its own steps; its input view is not a `ChatInputTextView`.)
    private final func applyFormattingAttribute(_ attribute: NSAttributedString.Key, value: Any?) {
        if let textView = self.richTextInputNode?.inputView as? ChatInputTextView {
            textView.performUndoableTextChange {
                self.updateFormattingAttribute(attribute, value: value)
            }
        } else {
            self.updateFormattingAttribute(attribute, value: value)
        }
    }
    
    private final func updateFormattingAttribute(_ attribute: NSAttributedString.Key, value: Any?) {
        self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
            return (chatTextInputAddFormattingAttribute(current, attribute: attribute, value: value), inputMode)
        }
    }
    
    @objc public func formatAttributesBold(_ sender: Any) {
        self.inputMenu.back()
        self.applyFormattingAttribute(ChatTextInputAttributes.bold, value: nil)
    }
    
    @objc public func formatAttributesItalic(_ sender: Any) {
        self.inputMenu.back()
        self.applyFormattingAttribute(ChatTextInputAttributes.italic, value: nil)
    }
    
    @objc public func formatAttributesMonospace(_ sender: Any) {
        self.inputMenu.back()
        self.applyFormattingAttribute(ChatTextInputAttributes.monospace, value: nil)
    }
    
    @objc public func formatAttributesLink(_ sender: Any) {
        self.inputMenu.back()
        self.interfaceInteraction?.openLinkEditing()
    }
    
    @objc public func formatAttributesDate(_ sender: Any) {
        self.inputMenu.back()
        self.interfaceInteraction?.openDateEditing()
    }
    
    @objc public func formatAttributesStrikethrough(_ sender: Any) {
        self.inputMenu.back()
        self.applyFormattingAttribute(ChatTextInputAttributes.strikethrough, value: nil)
    }
    
    @objc public func formatAttributesUnderline(_ sender: Any) {
        self.inputMenu.back()
        self.applyFormattingAttribute(ChatTextInputAttributes.underline, value: nil)
    }
    
    @objc public func formatAttributesQuote(_ sender: Any) {
        self.inputMenu.back()
        
        self.applyFormattingAttribute(ChatTextInputAttributes.block, value: ChatTextInputTextQuoteAttribute(kind: .quote, isCollapsed: false))
    }
    
    @objc public func formatAttributesCodeBlock(_ sender: Any) {
        self.inputMenu.back()
        
        self.applyFormattingAttribute(ChatTextInputAttributes.block, value: ChatTextInputTextQuoteAttribute(kind: .code(language: nil), isCollapsed: false))
    }
    
    @objc public func formatAttributesSpoiler(_ sender: Any) {
        self.inputMenu.back()
        
        var animated = false
        if let attributedText = self.richTextInputNode?.attributedText {
            attributedText.enumerateAttributes(in: NSMakeRange(0, attributedText.length), options: [], using: { attributes, _, _ in
                if let _ = attributes[ChatTextInputAttributes.spoiler] {
                    animated = true
                }
            })
        }
        
        self.applyFormattingAttribute(ChatTextInputAttributes.spoiler, value: nil)

        // The node owns the spoiler-reveal flow now; the panel just hands it the live theme inputs.
        if let richTextInputNode = self.richTextInputNode, let presentationInterfaceState = self.presentationInterfaceState, let context = self.context {
            richTextInputNode.updateSpoilersRevealed(context: context, baseFontSize: chatTextInputBaseFontSize(for: presentationInterfaceState.fontSize), textColor: presentationInterfaceState.theme.chat.inputPanel.inputTextColor, primaryTextColor: presentationInterfaceState.theme.chat.inputPanel.primaryTextColor, accentTextColor: presentationInterfaceState.theme.chat.inputPanel.panelControlAccentColor, availableEmojis: (self.context?.animatedEmojiStickersValue.keys).flatMap(Set.init) ?? Set(), emojiViewProvider: self.emojiViewProvider, animated: animated)
        }
    }
    
    public func chatInputTextNode(shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard let richTextInputNode = self.richTextInputNode, let context = self.context else {
            return false
        }

        self.updateActivity()
        
        var cleanText = text
        let removeSequences: [String] = ["\u{202d}", "\u{202c}"]
        for sequence in removeSequences {
            inner: while true {
                if let range = cleanText.range(of: sequence) {
                    cleanText.removeSubrange(range)
                } else {
                    break inner
                }
            }
        }
        
        let string = NSMutableAttributedString(attributedString: richTextInputNode.attributedText ?? NSAttributedString())
        var textColor: UIColor = .black
        var accentTextColor: UIColor = .blue
        var baseFontSize: CGFloat = 17.0
        if let presentationInterfaceState = self.presentationInterfaceState {
            textColor = presentationInterfaceState.theme.chat.inputPanel.inputTextColor
            accentTextColor = presentationInterfaceState.theme.chat.inputPanel.panelControlAccentColor
            baseFontSize = chatTextInputBaseFontSize(for: presentationInterfaceState.fontSize)
        }
        // The node owns fragment decoration now (it applies font/colors + the node's own spoilers-revealed
        // flag); the panel just splices the returned fragment in. No `textAttributedStringForStateText` here.
        let cleanReplacementString = richTextInputNode.decorateReplacementFragment(plainText: cleanText, context: context, baseFontSize: baseFontSize, textColor: textColor, accentTextColor: accentTextColor, availableEmojis: (self.context?.animatedEmojiStickersValue.keys).flatMap(Set.init) ?? Set(), emojiViewProvider: self.emojiViewProvider)
        string.replaceCharacters(in: range, with: cleanReplacementString)
        
        var resetText = false
        if cleanText != text {
            resetText = true
        }
        
        if !self.allowConsecutiveNewlines {
            while string.string.range(of: "\n\n") != nil {
                if let range = string.string.range(of: "\n\n") {
                    let rawRange = NSRange(range, in: string.string)
                    let firstNewline = string.attributedSubstring(from: NSRange(location: rawRange.location, length: 1))
                    string.replaceCharacters(in: rawRange, with: firstNewline)
                    resetText = true
                }
            }
        }
                
        if resetText {
            self.richTextInputNode?.attributedText = string
            self.richTextInputNode?.selectedRange = NSMakeRange(range.lowerBound + cleanReplacementString.length, 0)
            self.updateTextNodeText(animated: true)
            return false
        }
        return true
    }
    
    /// Backspace with the caret at the very start of a quote / code block removes the block from
    /// that paragraph instead of joining the paragraph above into the block (the engine's rule).
    /// Without it UIKit deletes the line break, the joined line is partly block-attributed, and the
    /// state read back from it quotes the whole line. Called from the text view's `deleteBackward`
    /// (`shouldDeleteBackward`), which both the keyboard and a programmatic delete reach; returns
    /// whether it handled the key (as one undoable step).
    private final func unquoteParagraphOnBackspaceAtBlockStart() -> Bool {
        guard let richTextInputNode = self.richTextInputNode, let textView = richTextInputNode.inputView as? ChatInputTextView, let attributedText = richTextInputNode.attributedText else {
            return false
        }
        let selection = textView.selectedRange
        guard selection.length == 0, textView.markedTextRange == nil else {
            return false
        }
        let string = attributedText.string as NSString
        let blockStart = selection.location
        // A block starts either the document or a line. At the document's start there is no line
        // break before it and Backspace would otherwise do nothing, leaving a quote that opens the
        // message impossible to leave from its first line (composer harness, 2026-09-23,
        // `HarnessLegacyQuoteBackspaceAtDocumentStartTests`; the engine unquotes there too).
        guard blockStart < attributedText.length, blockStart == 0 || string.character(at: blockStart - 1) == 0x0a else {
            return false
        }
        var blockRange = NSRange()
        guard attributedText.attribute(ChatTextInputAttributes.block, at: blockStart, longestEffectiveRange: &blockRange, in: NSRange(location: 0, length: attributedText.length)) != nil, blockRange.location == blockStart else {
            // Not a block, or the break is a line break inside the block.
            return false
        }
        // Only the first paragraph of the block leaves it; its own line break goes with it so the
        // rest of the block starts cleanly on the next line.
        var paragraphEnd = blockRange.upperBound
        let lineBreak = string.range(of: "\n", options: [], range: NSRange(location: blockStart, length: blockRange.upperBound - blockStart))
        if lineBreak.location != NSNotFound {
            paragraphEnd = lineBreak.upperBound
        }
        let updated = NSMutableAttributedString(attributedString: attributedText)
        updated.removeAttribute(ChatTextInputAttributes.block, range: NSRange(location: blockStart, length: paragraphEnd - blockStart))
        
        textView.performUndoableTextChange {
            richTextInputNode.attributedText = updated
            richTextInputNode.selectedRange = NSRange(location: blockStart, length: 0)
            self.chatInputTextNodeDidUpdateText()
        }
        return true
    }
    
    @objc public func editableTextNode(_ editableTextNode: ASEditableTextNode, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        return self.chatInputTextNode(shouldChangeTextIn: range, replacementText: text)
    }
    
    public func chatInputTextNodeShouldCopy() -> Bool {
        self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
            storeInputTextInPasteboard(current.inputText.attributedSubstring(from: NSMakeRange(current.selectionRange.lowerBound, current.selectionRange.count)))
            return (current, inputMode)
        }
        return false
    }
    
    @objc public func editableTextNodeShouldCopy(_ editableTextNode: ASEditableTextNode) -> Bool {
        return self.chatInputTextNodeShouldCopy()
    }
    
    public func chatInputTextNodeShouldRespondToAction(action: Selector) -> Bool {
        return true
    }
    
    public func chatInputTextNodeTargetForAction(action: Selector) -> ChatInputTextNode.TargetForAction? {
        if let target = self.editableTextNodeTarget(forAction: action) {
            return ChatInputTextNode.TargetForAction(target: target.target)
        } else {
            return nil
        }
    }
    
    /// Paste of a rich structural fragment (e.g. a table/list copied from the WYSIWYG editor): the legacy
    /// backend can't hold it, so preserve any current content, latch to the native backend, and let the editor
    /// splice the pasteboard fragment at the caret (its own tested paste path).
    private func pasteRichFragmentFromPasteboard() {
        let currentState = self.inputTextState
        if self.richTextInputNode?.usesNativeRichTextEngine != true {
            self.replaceLegacyWithNative()
        }
        // `replaceLegacyWithNative` above always yields a native node unless `richTextInputNode` is nil — which
        // cannot happen inside a paste callback (the legacy node is first responder to receive it). This guard is
        // a defensive invariant, not a live legacy fallback.
        guard let node = self.richTextInputNode, node.usesNativeRichTextEngine else {
            return
        }
        let selection = ChatInputSelection(nsRange: NSMakeRange(currentState.selectionRange.lowerBound, currentState.selectionRange.count), in: currentState.content)
        node.setInputContent(currentState.content, selection: selection)
        node.performRichPaste()
        self.chatInputTextNodeDidUpdateText()
    }

    public func chatInputTextNodeShouldPaste() -> Bool {
        let pasteboard = UIPasteboard.general

        // A rich structural fragment (e.g. a copied table/list) from the WYSIWYG editor carries the private
        // `RichTextEditorClipboard.fragmentUTI`, which the legacy NSAttributedString paste below cannot represent
        // (a table would flatten through RTF). Route it to the native backend — which reads the fragment and
        // splices it at the caret — latching the field to native so the structure survives. Gated on
        // `enableRichTextInput` so the legacy-only mode keeps the (lossy) default paste.
        if self.enableRichTextInput, pasteboard.data(forPasteboardType: RichTextEditorClipboard.fragmentUTI) != nil {
            self.pasteRichFragmentFromPasteboard()
            return false
        }

        // External RTF carrying a TABLE or MEDIA (structure with no linear text form) latches the field to the
        // native editor, which re-reads the pasteboard through its own structure-preserving importer. A LIST is
        // deliberately NOT a latch trigger: it stays in the legacy field and renders bullet/number markers as
        // literal text via `legacyChatInputAttributedString` in the RTF branch below. Headings/code/quotes
        // likewise stay legacy (they flatten to text). Gated on `enableRichTextInput` (else no native backend).
        if self.enableRichTextInput,
           let rtfData = pasteboard.data(forPasteboardType: "public.rtf") ?? pasteboard.data(forPasteboardType: "com.apple.flat-rtfd"),
           rtfRequiresNativeRichInput(rtfData) {
            self.pasteRichFragmentFromPasteboard()
            return false
        }

        var attributedString: NSAttributedString?
        if let data = pasteboard.data(forPasteboardType: telegramTextPasteboardType), let value = chatInputStateStringFromAppSpecificString(data: data) {
            attributedString = value
        } else if let data = pasteboard.data(forPasteboardType: "public.rtf") {
            // A list-bearing RTF: iOS's NSAttributedString RTF import flattens lists (no NSTextList), so render
            // the markers as literal text via the structure-preserving RTFImport path; otherwise keep the
            // inline-preserving legacy conversion. (When rich input is enabled, the native-routing branch above
            // has already claimed a list paste — this serves the legacy-only configuration.)
            attributedString = legacyChatInputAttributedString(fromRTF: data) ?? chatInputStateStringFromRTF(data, type: NSAttributedString.DocumentType.rtf, paragraphSpacingAsBlankLines: true)
        } else if let data = pasteboard.data(forPasteboardType: "com.apple.flat-rtfd") {
            if let _ = pasteboard.data(forPasteboardType: "com.apple.notes.richtext"), DeviceModel.current.isIpad, let htmlData = pasteboard.data(forPasteboardType: "public.html") {
                attributedString = chatInputStateStringFromRTF(htmlData, type: NSAttributedString.DocumentType.html, paragraphSpacingAsBlankLines: true)
            } else {
                attributedString = legacyChatInputAttributedString(fromRTF: data) ?? chatInputStateStringFromRTF(data, type: NSAttributedString.DocumentType.rtfd, paragraphSpacingAsBlankLines: true)
            }
        }

        // Markdown-on-paste: plain clipboard text that parses as markdown with formatting/structure is
        // inserted as rich content. ANY markdown (inline or structural) latches the field to the native
        // editor, which re-reads the same pasteboard text through its own plainTextFragmentTransformer and
        // performs a two-step paste (insert plain → replace with rich) so undo reverts rich→plain. Only
        // taken when the parser actually classifies the text as rich; plain text falls through.
        var pastedMarkdownContent: ChatInputContent?
        if attributedString == nil, let plainText = pasteboard.string, let context = self.context {
            pastedMarkdownContent = self.pastedMarkdownParser?(context, plainText)
        }

        // STRUCTURAL markdown must be claimed BEFORE the emoji-marker reattach below. A text selection
        // copied out of a rich-message bubble is markdown that can carry BOTH structure (`# `, `> `, `- `)
        // AND `[<alt>](tg://emoji?id=…)` emoji markers; with the reattach first it claimed every such
        // paste, producing live emoji beside LITERAL `#`/`>` characters — the headings and quotes silently
        // lost. The markdown parser decodes the emoji markers itself (`BrowserMarkdown` maps them to
        // `RichText.textCustomEmoji`), so it is strictly the more faithful reader for that text.
        //
        // Gated on `!isEntityExpressible()` — i.e. only content the LEGACY field genuinely cannot hold — so
        // an inline-only paste (bold, a link, a lone custom emoji) keeps its existing route and does not
        // trip the one-way native latch just for arriving via the clipboard. Anything that IS
        // entity-expressible still reaches the markdown branch further down, unchanged.
        if let pastedMarkdownContent, !pastedMarkdownContent.isEntityExpressible() {
            self.pasteRichFragmentFromPasteboard()
            return false
        }

        // Rich-message markdown copied to the clipboard is plain text containing
        // `[<alt>](tg://emoji?id=<fileId>)` emoji markers (no RTF/private type).
        // Reattach those markers as live custom-emoji attributes so the field
        // shows the animated emoji (matching the edit-load reconstruction). Only
        // taken when a marker actually converted, so ordinary text pastes are
        // unaffected and fall through to default paste.
        if attributedString == nil, let plainText = pasteboard.string, plainText.contains("tg://emoji?id=") {
            let reattached = chatInputTextWithReattachedCustomEmoji(plainText)
            if reattached.string != plainText {
                attributedString = reattached
            }
        }

        if attributedString == nil, pastedMarkdownContent != nil {
            self.pasteRichFragmentFromPasteboard()
            return false
        }

        if let attributedString = attributedString {
            if let textView = self.richTextInputNode?.inputView as? ChatInputTextView {
                // Undoable, and without wiping what was typed before it (composer harness,
                // 2026-09-23, `HarnessLegacyRichPasteUndoTests`): the state push below comes back as
                // a programmatic text set, which clears the text view's undo stack.
                if !self.pasteThroughTextInput(attributedString, textView: textView) {
                    textView.performUndoableTextChange {
                        self.applyPastedAttributedString(attributedString)
                    }
                }
            } else {
                self.applyPastedAttributedString(attributedString)
            }
            return false
        }
        
        if self.handlePastedMedia(perform: true) {
            return false   // media consumed → suppress the default text paste
        }
        return true
    }

    private final func applyPastedAttributedString(_ attributedString: NSAttributedString) {
        self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
            // An empty selection is an insertion at the caret, which is what a paste with no
            // selection means — so this needs no separate branch (the old `else` was unreachable
            // anyway: `mutableCopy()` of an `NSAttributedString` never fails).
            let range = NSRange(location: current.selectionRange.lowerBound, length: current.selectionRange.count)
            return (current.replacingFlatRange(range, with: attributedString), inputMode)
        }
    }

    /// A formatted paste as the text view's own REPLACE plus an attribute-only restyle: the
    /// characters go in through `replace(_:withText:)`, which the input controller records as one
    /// undo step and which leaves the steps before it alone, and the pasted formatting follows as
    /// the state push, whose echo keeps the characters and is therefore written in place
    /// (`ChatInputTextView.attributedText`). Undo removes the pasted text, formatting and all.
    ///
    /// `false` — nothing was changed — when the view's characters are not the state's (a collapsed
    /// quote is drawn as an attachment), the selection disagrees, a composition is open, or the
    /// panel's own `shouldChangeTextIn` would rewrite the text (it strips direction marks and, when
    /// consecutive newlines are not allowed, collapses them — through a full set that clears the
    /// stack anyway). The caller then applies the paste as one `performUndoableTextChange` step,
    /// which is undoable but drops the typing steps before it.
    private final func pasteThroughTextInput(_ pasted: NSAttributedString, textView: ChatInputTextView) -> Bool {
        let state = self.inputTextState
        let range = NSRange(location: state.selectionRange.lowerBound, length: state.selectionRange.count)
        let updated = state.replacingFlatRange(range, with: pasted)
        let pastedString = pasted.string
        guard textView.markedTextRange == nil,
              textView.text == state.inputText.string,
              textView.selectedRange == range,
              !pastedString.contains("\u{202d}"), !pastedString.contains("\u{202c}"),
              self.allowConsecutiveNewlines || !updated.inputText.string.contains("\n\n"),
              let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
              let end = textView.position(from: start, offset: range.length),
              let textRange = textView.textRange(from: start, to: end) else {
            return false
        }
        textView.replace(textRange, withText: pastedString)
        guard textView.text == updated.inputText.string else {
            // The characters landed differently; the view's own edit stands and the state follows
            // it through the usual text-change path.
            return true
        }
        self.interfaceInteraction?.updateTextInputStateAndMode { _, inputMode in
            return (updated, inputMode)
        }
        return true
    }

    /// Whether the clipboard MAY hold media `handlePastedMedia` would take, answered from the item
    /// types alone. This is what `canPerformAction(paste:)` asks, and UIKit asks that every time it
    /// builds the edit menu or the keyboard's paste affordances — so it must not read the contents:
    /// reading another app's clipboard without a paste gesture raises the system "Allow Paste"
    /// prompt, which also takes the keyboard down. `hasImages` and `contains(pasteboardTypes:)` do
    /// not. A false positive only offers Paste; the paste itself still decides from the contents.
    public static func pasteboardMayHoldMedia() -> Bool {
        let pasteboard = UIPasteboard.general
        return pasteboard.hasImages || pasteboard.contains(pasteboardTypes: [
            "com.compuserve.gif",
            "public.mpeg-4",
            "public.heics",
            "com.apple.png-sticker",
            "com.apple.uikit.image",
            UTType.png.identifier,
            UTType.jpeg.identifier,
            UTType.gif.identifier
        ])
    }

    /// Detects pasteboard media (gif/video/animated-sticker/sticker/images) and, when `perform` is true,
    /// routes it to the chat send flow via `self.paste(...)`. Returns true when the clipboard holds
    /// handleable media. Shared by the legacy `chatInputTextNodeShouldPaste` and the native editor's
    /// `onPasteMedia` hook so detection can't drift. It READS the clipboard, so it may only run for a
    /// paste the user asked for; `canPasteMedia` answers from `pasteboardMayHoldMedia()` instead.
    public func handlePastedMedia(perform: Bool) -> Bool {
        let pasteboard = UIPasteboard.general
        if let data = pasteboard.data(forPasteboardType: "com.compuserve.gif") {
            if perform { self.paste(.gif(data)) }
            return true
        } else if let data = pasteboard.data(forPasteboardType: "public.mpeg-4") {
            if perform { self.paste(.video(data)) }
            return true
        } else if let data = pasteboard.data(forPasteboardType: "public.heics") {
            if perform { self.paste(.animatedSticker(data)) }
            return true
        } else {
            var images: [UIImage] = []
            var isPNG = false
            var isMemoji = false
            for item in pasteboard.items {
                if let image = item["com.apple.png-sticker"] as? UIImage {
                    images.append(image); isPNG = true; isMemoji = true
                } else if let image = item[UTType.png.identifier] as? UIImage {
                    images.append(image); isPNG = true
                } else if let image = item["com.apple.uikit.image"] as? UIImage {
                    images.append(image); isPNG = true
                } else if let image = item[UTType.jpeg.identifier] as? UIImage {
                    images.append(image)
                } else if let image = item[UTType.gif.identifier] as? UIImage {
                    images.append(image)
                }
            }
            if isPNG && images.count == 1, let image = images.first {
                let maxSide = max(image.size.width, image.size.height)
                // Degenerate zero-size image: treat as handled (consume the paste, route nothing) so the
                // host still suppresses the default text paste — matching the legacy behavior where
                // chatInputTextNodeShouldPaste returned false here.
                if maxSide.isZero { return true }
                let aspectRatio = min(image.size.width, image.size.height) / maxSide
                if isMemoji || (imageHasTransparency(image) && aspectRatio > 0.2) {
                    if perform { self.paste(.sticker(image.fixedOrientation(), isMemoji)) }
                    return true
                }
            }
            if !images.isEmpty {
                // A photo copied in Photos decodes with its EXIF orientation in `imageOrientation` over unrotated
                // pixels; the media editor reads `cgImage`, so hand it upright pixels (bugs.telegram.org c/67904).
                if perform { self.paste(.images(images.map { $0.fixedOrientation() })) }
                return true
            }
        }
        return false
    }

    @objc public func editableTextNodeShouldPaste(_ editableTextNode: ASEditableTextNode) -> Bool {
        return self.chatInputTextNodeShouldPaste()
    }
    
    @objc func sendButtonPressed() {
        if self.dictationStorage?.sendTapped() == true {
            return
        }
        if let richTextInputNode = self.richTextInputNode, let presentationInterfaceState = self.presentationInterfaceState, let editMessage = presentationInterfaceState.interfaceState.editMessage, let inputTextMaxLength = editMessage.inputTextMaxLength {
            let textCount = Int32(self.richTextInputNode?.text.count ?? 0)
            let remainingCount = inputTextMaxLength - textCount

            if remainingCount < 0 {
                richTextInputNode.inputView.layer.addShakeAnimation()
                self.hapticFeedback.error()
                return
            }
        }
        
        if let presentationInterfaceState = self.presentationInterfaceState, presentationInterfaceState.interfaceState.mediaDraftState != nil {
            self.interfaceInteraction?.sendRecordedMedia(false, self.viewOnce)
            self.viewOnce = false
        } else {
            self.sendMessage()
        }
    }

    /// The chat has taken the field's text to be sent (`ChatControllerNode.sendCurrentMessage`, once its `sendMessages`
    /// has enqueued the messages, past its refusals, whichever way the send came: the send button, a confirmed prompt,
    /// the schedule picker, the send menu; the field empties later, on the history's next update). Dictation tells a send
    /// that went from one the chat stopped by it.
    public func textMessageEnqueued() {
        self.dictationStorage?.liveTextEnqueued()
    }

    /// The chat refused the field's text when asked to send it (`ChatControllerNode.sendCurrentMessage`, its
    /// `sendMessages` refused the messages: in slow mode, a text it would split or one with a forward). Whether dictation
    /// holds a voice behind this text (sent from its live card in place of the voice draft, or with Undo back to it): then
    /// the field must keep the text, and the chat disarms the clear it set up for the send; otherwise the chat goes on as
    /// it does for any text.
    public func textMessageRefused() -> Bool {
        return self.dictationStorage?.liveTextRefused() ?? false
    }

    /// The next dictation starts in the language this one was found to be in.
    func recordDictationLanguage(_ language: String) {
        guard let context = self.context else {
            return
        }
        self.dictationLanguageUsage?.lastDictationLanguage = language
        let _ = updateDictationLanguageUsage(engine: context.engine, { current in
            var current = current
            current.lastDictationLanguage = language
            return current
        }).startStandalone()
    }

    
    @objc func sendAsAvatarButtonPressed() {
        self.interfaceInteraction?.openSendAsPeer(self.sendAsAvatarReferenceNode, nil)
    }
    
    @objc func menuButtonPressed() {
        self.hapticFeedback.impact(.light)
        guard let presentationInterfaceState = self.presentationInterfaceState else {
            return
        }
        
        if let sendAsPeers = presentationInterfaceState.sendAsPeers, !sendAsPeers.isEmpty {
            self.interfaceInteraction?.updateShowSendAsPeers { value in
                return !value
            }
        } else if case let .webView(title, url) = presentationInterfaceState.botMenuButton {
            let willShow = !(self.presentationInterfaceState?.showWebView ?? false)
            if willShow || "".isEmpty {
                self.interfaceInteraction?.openWebView(title, url, false, .menu)
            } else {
                self.interfaceInteraction?.updateShowWebView { _ in
                    return false
                }
            }
        } else {
            self.interfaceInteraction?.updateShowCommands { value in
                return !value
            }
        }
    }

    /// The agent layout's text has the whole row except the expand button's corner, when there is one.
    private var agentTextRightReserve: CGFloat {
        if self.isAgentCollapsed {
            // The emoji button and the mic share the text's row.
            return 80.0
        }
        return self.isExpandInputAvailable(self.presentationInterfaceState) ? 44.0 : 0.0
    }

    /// Whether the field offers the expanded rich editor. Not while a media message's caption is edited: a caption
    /// is text + entities only, and, as in Telegram Android, the editor of rich blocks is not offered for it
    /// (issue #236; the edit itself never saves a caption as a rich message, `chatComposerEditRoute`).
    private func isExpandInputAvailable(_ interfaceState: ChatPresentationInterfaceState?) -> Bool {
        guard self.enableRichTextInput && self.isAIEnabled else {
            return false
        }
        if case .media = interfaceState?.editMessageState?.content {
            return false
        }
        return true
    }
    
    private func resolveIsAgentCollapsed(_ interfaceState: ChatPresentationInterfaceState) -> Bool {
        guard self.resolveIsAgentLayout(interfaceState) else {
            return false
        }
        if interfaceState.inputTextPanelState.mediaRecordingState != nil || interfaceState.interfaceState.mediaDraftState != nil || interfaceState.interfaceState.editMessage != nil {
            return false
        }
        switch interfaceState.inputMode {
        case .none, .inputButtons:
            break
        case .text, .media:
            return false
        }
        if self.dictationStorage?.isDictating ?? false {
            return false
        }
        if let richTextInputNode = self.richTextInputNode {
            return richTextInputNode.inputContentIsEmpty
        }
        return interfaceState.interfaceState.effectiveInputState.inputText.length == 0
    }
    
    private func resolveIsAgentLayout(_ interfaceState: ChatPresentationInterfaceState) -> Bool {
        guard let context = self.context, let user = interfaceState.renderedPeer?.peer as? TelegramUser, user.botInfo != nil else {
            return false
        }
        if case .scheduledMessages = interfaceState.subject {
            return false
        }
        if case .customChatContents = interfaceState.subject {
            return false
        }
        return isAgentBotPeer(appConfiguration: context.currentAppConfiguration.with { $0 }, peerId: user.id)
    }
    
    private func updateAgentSettings(isAgentLayout: Bool) {
        // The model chip runs on the agent API: while it is parked (`agentApiIsAvailable` false) there is no settings
        // context and no chip, and the composer keeps its agent layout.
        guard isAgentLayout, agentApiIsAvailable, let context = self.context else {
            if self.agentSettingsContext != nil {
                self.agentSettingsContext = nil
                self.agentSettings = nil
                self.agentProviders = nil
                self.agentModels = nil
                self.agentPendingModel = nil
                self.agentPendingEffort = nil
                self.agentSettingsDisposable.set(nil)
                self.agentModelsDisposable.set(nil)
                self.agentSetModelDisposable.set(nil)
                self.agentSetEffortDisposable.set(nil)
            }
            return
        }
        if self.agentSettingsContext != nil {
            return
        }
        let settingsContext = context.engine.agent.settingsContext()
        self.agentSettingsContext = settingsContext
        let settingsAndProviders: Signal<AgentSettingsContext.State, NoError> = settingsContext.state
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs.settings == rhs.settings && lhs.providers == rhs.providers
        })
        self.agentSettingsDisposable.set((settingsAndProviders
        |> deliverOnMainQueue).startStrict(next: { [weak self] state in
            guard let self else {
                return
            }
            self.agentSettings = state.settings
            self.agentProviders = state.providers
            self.updateAgentModels()
            self.requestLayout(transition: .animated(duration: 0.2, curve: .easeInOut))
        }))
    }
    
    /// The provider whose models the agent uses.
    private var agentProvider: String? {
        guard let settings = self.agentSettings else {
            return nil
        }
        return settings.activeProvider ?? settings.keys.first?.provider
    }
    
    /// Loads the first page of the provider's models when the provider changes.
    private func updateAgentModels() {
        guard let settingsContext = self.agentSettingsContext, let provider = self.agentProvider else {
            return
        }
        if let agentModels = self.agentModels, agentModels.provider == provider {
            return
        }
        self.agentModels = (provider, nil)
        self.agentModelsDisposable.set((settingsContext.models(provider: provider)
        |> deliverOnMainQueue).startStrict(next: { [weak self] page in
            guard let self, self.agentModels?.provider == provider else {
                return
            }
            self.agentModels = (provider, page)
        }, error: { [weak self] _ in
            // Tried again when the menu opens.
            guard let self, self.agentModels?.provider == provider else {
                return
            }
            self.agentModels = nil
        }))
    }
    
    /// The settings are in and there is no provider to use: the chip offers to add a key.
    private var isAgentKeyMissing: Bool {
        return self.agentSettings != nil && self.agentProvider == nil
    }
    
    /// The provider list, then the key page; the provider connected becomes the active one and the chip follows the
    /// settings.
    private func openAgentConnect() {
        guard let context = self.context, let settingsContext = self.agentSettingsContext, let navigationController = self.interfaceInteraction?.getNavigationController() else {
            return
        }
        if self.isFocused {
            self.view.window?.endEditing(true)
        }
        navigationController.pushViewController(AgentConnectScreen(context: context, settingsContext: settingsContext, completion: { _ in
        }))
    }
    
    /// The model the chip shows: a pick not yet confirmed, or the settings' model.
    private var agentModelId: String? {
        return self.agentPendingModel?.id ?? self.agentSettings?.model
    }
    
    private var agentModelTitle: String? {
        if let model = self.agentPendingModel {
            return model.name
        }
        return self.agentSettings?.modelName ?? self.agentSettings?.model
    }
    
    private var agentEffortSupported: Bool {
        if let model = self.agentPendingModel {
            return model.effortSupported
        }
        return self.agentSettings?.effortSupported ?? false
    }
    
    private var agentEffort: EngineAgentEffort {
        return self.agentPendingEffort ?? self.agentSettings?.effort ?? .medium
    }
    
    /// The chip lights up at the top effort, when the model has effort at all.
    private var isAgentEffortMax: Bool {
        return self.agentEffortSupported && self.agentEffort == .ultra
    }
    
    private func updateAgentToolbar(isAgentLayout: Bool, isCollapsed: Bool, containerSize: CGSize, interfaceState: ChatPresentationInterfaceState, glassTintColor: GlassBackgroundView.TintColor, isEnabled: Bool, alpha: CGFloat, transition: ContainedViewLayoutTransition) {
        guard isAgentLayout else {
            if let agentToolbarView = self.agentToolbarView {
                self.agentToolbarView = nil
                agentToolbarView.removeFromSuperview()
            }
            return
        }
        // Collapsed, the toolbar spans the one row: the attachment button is centred in it, the chip is gone.
        let toolbarHeight = isCollapsed ? containerSize.height : self.agentToolbarHeight
        let toolbarFrame = CGRect(origin: CGPoint(x: 0.0, y: containerSize.height - toolbarHeight), size: CGSize(width: containerSize.width, height: toolbarHeight))
        var toolbarTransition = transition
        let agentToolbarView: AgentComposerToolbarView
        if let current = self.agentToolbarView {
            agentToolbarView = current
        } else {
            toolbarTransition = .immediate
            agentToolbarView = AgentComposerToolbarView(frame: toolbarFrame)
            self.agentToolbarView = agentToolbarView
            self.textInputContainerBackgroundView.contentView.addSubview(agentToolbarView)
            agentToolbarView.attachmentButton.addTarget(self, action: #selector(self.attachmentButtonPressed), for: .touchUpInside)
            // The chip opens the menu: the models, then the effort slider. Without a key it adds one.
            agentToolbarView.chip.action = { [weak self] chip in
                guard let self else {
                    return
                }
                if self.isAgentKeyMissing {
                    self.openAgentConnect()
                } else {
                    self.openAgentMenuAfterPreviousCloses(sourceView: chip)
                }
            }
        }
        transition.updateFrame(view: agentToolbarView, frame: toolbarFrame)
        transition.updateAlpha(layer: agentToolbarView.layer, alpha: alpha)
        agentToolbarView.isUserInteractionEnabled = alpha > 0.0
        // Without a provider the chip adds a key; without a model yet (the settings still loading) there is no chip.
        let isKeyMissing = self.isAgentKeyMissing
        let modelTitle = isKeyMissing ? interfaceState.strings.Agent_ConnectModel : self.agentModelTitle
        let effortTitle = !isKeyMissing && self.agentEffortSupported ? AgentComposerEffort(self.agentEffort, strings: interfaceState.strings).title : ""
        agentToolbarView.update(size: toolbarFrame.size, theme: interfaceState.theme, glassTintColor: glassTintColor, modelTitle: modelTitle ?? "", effortTitle: effortTitle, isMax: !isKeyMissing && self.isAgentEffortMax, isChipHidden: isCollapsed || modelTitle == nil, isAttachmentEnabled: isEnabled, transition: toolbarTransition)
    }
    
    /// Picks a model: the chip is laid out at it before the menu starts closing (the closing morph shrinks back into
    /// the chip's frame as it is then, so the chip must already have its new width), and the server is told.
    private func setAgentModel(_ model: EngineAgentModel) {
        guard let settingsContext = self.agentSettingsContext, model.id != self.agentModelId else {
            return
        }
        self.agentPendingModel = model
        self.requestLayout(transition: .immediate)
        self.agentSetModelDisposable.set((settingsContext.setModel(model.id)
        |> deliverOnMainQueue).startStrict(next: { [weak self] settings in
            guard let self else {
                return
            }
            self.agentSettings = settings
            self.agentPendingModel = nil
            self.requestLayout(transition: .animated(duration: 0.2, curve: .easeInOut))
        }, error: { [weak self] _ in
            // The chip goes back to the model the server has.
            guard let self else {
                return
            }
            self.agentPendingModel = nil
            self.requestLayout(transition: .animated(duration: 0.2, curve: .easeInOut))
        }))
    }
    
    private func setAgentEffort(_ effort: EngineAgentEffort) {
        guard let settingsContext = self.agentSettingsContext, effort != self.agentEffort else {
            return
        }
        self.agentPendingEffort = effort
        self.requestLayout(transition: .immediate)
        self.agentSetEffortDisposable.set((settingsContext.setEffort(effort)
        |> deliverOnMainQueue).startStrict(next: { [weak self] settings in
            guard let self else {
                return
            }
            self.agentSettings = settings
            self.agentPendingEffort = nil
            self.requestLayout(transition: .animated(duration: 0.2, curve: .easeInOut))
        }, error: { [weak self] _ in
            guard let self else {
                return
            }
            self.agentPendingEffort = nil
            self.requestLayout(transition: .animated(duration: 0.2, curve: .easeInOut))
        }))
    }
    
    /// On iOS 26 a menu that morphs out of a chip still held by the previous menu's close morph shows its contents
    /// without its glass until that morph ends, so it opens once the previous menu has left the window. iOS 27 hands the
    /// chip over and the menu opens at once.
    private func openAgentMenuAfterPreviousCloses(sourceView: UIView) {
        if #unavailable(iOS 27.0), let controller = self.agentMenuController, controller.isViewLoaded, controller.view.window != nil {
            // Taps while one open is waiting are dropped.
            guard !self.isAgentMenuOpenWaiting else {
                return
            }
            self.isAgentMenuOpenWaiting = true
            Queue.mainQueue().after(0.05, { [weak self, weak sourceView] in
                guard let self else {
                    return
                }
                self.isAgentMenuOpenWaiting = false
                if let sourceView {
                    self.openAgentMenuAfterPreviousCloses(sourceView: sourceView)
                }
            })
            return
        }
        self.openAgentMenu(sourceView: sourceView)
    }
    
    private func openAgentMenu(sourceView: UIView) {
        guard let context = self.context, let currentModelId = self.agentModelId else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        
        let dismissDelay: () -> Double = { [weak self] in
            return self?.agentMenuCooldown.dismissDelay ?? 0.0
        }
        // A model without effort has no slider; picking another model closes the menu, so the slider shows up again
        // the next time it opens.
        let hasEffortSlider = self.agentEffortSupported
        let provider = self.agentProvider
        let isSearchable = provider.flatMap { provider in self.agentProviders?.first(where: { $0.id == provider }) }?.modelsSearchable ?? false
        
        var items: [ContextMenuItem] = []
        var pickerItem: AgentComposerModelPickerItem?
        if isSearchable, let provider, let settingsContext = self.agentSettingsContext {
            // A whole catalog (hundreds of models): one searchable list, loaded a page at a time, as tall as the space
            // above the chip leaves beside the slider.
            var maxHeight: CGFloat = 400.0
            if let window = sourceView.window {
                let sourceFrame = sourceView.convert(sourceView.bounds, to: window)
                maxHeight = sourceFrame.minY - window.safeAreaInsets.top - 72.0 - (hasEffortSlider ? 96.0 : 0.0)
            }
            let initialPage = self.agentModels?.provider == provider ? self.agentModels?.page : nil
            let item = AgentComposerModelPickerItem(initialPage: initialPage, loadPage: { query, offset in
                return settingsContext.models(provider: provider, query: query, offset: offset, limit: 50)
            }, selectedModelId: currentModelId, maxHeight: min(460.0, max(220.0, maxHeight)), bottomOverhang: hasEffortSlider ? AgentComposerEffortSliderItem.separatorY : 0.0, autocorrectionType: self.richTextInputNode?.autocorrectionType ?? .default, action: { [weak self] model in
                self?.setAgentModel(model)
            }, dismissDelay: dismissDelay)
            pickerItem = item
            items.append(.custom(item, false))
        } else {
            // The first page of the provider's models; while it loads (or if it failed), the current model alone.
            var models = self.agentModels?.page?.models ?? []
            if models.isEmpty {
                models = [EngineAgentModel(id: currentModelId, name: self.agentModelTitle ?? currentModelId, description: nil, iconEmojiId: nil, effortSupported: self.agentEffortSupported)]
                if self.agentModels == nil {
                    self.updateAgentModels()
                }
            }
            items = models.map { model in
                return .custom(AgentComposerModelItem(model: model, isSelected: model.id == currentModelId, action: { [weak self] in
                    self?.setAgentModel(model)
                }, dismissDelay: dismissDelay), false)
            }
        }
        // The model search takes the keyboard from the text, which gets it back as the menu closes.
        let wasTextFocused = self.isFocused
        if hasEffortSlider {
            items.append(.custom(AgentComposerEffortSliderItem(efforts: AgentComposerEffort.all(strings: presentationData.strings), effort: AgentComposerEffort(self.agentEffort, strings: presentationData.strings), effortChanged: { [weak self] effort in
                self?.setAgentEffort(effort.effort)
            }), false))
        }
        
        let controller = makeContextController(
            presentationData: presentationData,
            source: .reference(AgentChipMenuReferenceSource(sourceView: sourceView)),
            items: .single(ContextController.Items(content: .list(items))),
            gesture: nil
        )
        // UIKit's morph holds the chip until about a second after it looks landed, and a press on the glass meanwhile
        // reaches the morph through the glass's flex interaction (its stretch under a finger), which flies the chip's
        // contents up and lands them again. The glass stops stretching (and gets a new effect view, see `updateLayout`)
        // before the menu starts morphing out of the chip that it holds.
        self.agentMenuId += 1
        let menuId = self.agentMenuId
        self.agentMenuController = controller
        if !self.isAgentMenuActive {
            self.isAgentMenuActive = true
            self.requestLayout(transition: .immediate)
        }
        self.agentMenuCooldown.markOpened()
        // Before the menu starts to close, while the model search is still in place: the text takes the keyboard from
        // it at once, so the keyboard stays up.
        controller.willDismiss = { [weak self] in
            guard let self else {
                return
            }
            if wasTextFocused && !self.isFocused {
                self.ensureFocused()
            }
            pickerItem?.menuWillDismiss()
        }
        controller.dismissed = { [weak self, weak controller] in
            self?.restoreAgentGlassStretch(menuId: menuId, controller: controller)
            self?.agentMenuStartedFolding(menuId: menuId)
        }
        self.interfaceInteraction?.presentGlobalOverlayController(controller, nil)
    }
    
    /// `dismissed` comes as the menu starts folding back into the chip; the fold lands about 0.3 s later. At Max the
    /// landing is an impulse: a glint goes both ways around the input field from the chip, slowing and fading as it
    /// goes.
    private func agentMenuStartedFolding(menuId: Int) {
        Queue.mainQueue().after(0.27, { [weak self] in
            guard let self, self.agentMenuId == menuId, self.isAgentLayout, self.isAgentEffortMax else {
                return
            }
            self.rippleAroundAgentField()
        })
    }
    
    private func rippleAroundAgentField() {
        guard let agentToolbarView = self.agentToolbarView else {
            return
        }
        let container = self.textInputContainerBackgroundView.contentView
        guard container.bounds.width > 0.0 else {
            return
        }
        let glowView: AgentComposerContourGlowView
        if let current = self.agentFieldGlowView, current.superview === container {
            glowView = current
        } else {
            self.agentFieldGlowView?.removeFromSuperview()
            glowView = AgentComposerContourGlowView()
            glowView.color = UIColor(rgb: 0xa66bff)
            glowView.poolStrength = 0.35
            glowView.isUserInteractionEnabled = false
            self.agentFieldGlowView = glowView
        }
        container.addSubview(glowView)
        glowView.frame = container.bounds
        glowView.update(size: container.bounds.size, cornerRadius: 20.0, inset: 1.0)
        let chip = agentToolbarView.chip
        let source = chip.convert(CGPoint(x: chip.bounds.midX, y: chip.bounds.maxY), to: glowView)
        // Thrown by the landing: fast and drawn out at first, slowing as it fades, the two meeting near the far side.
        glowView.ripple(from: glowView.nearestPosition(to: source), speed: 1.45, length: 0.075, intensity: 1.0, decay: 1.05, friction: 2.7)
    }
    
    /// The menu stays in the window until the morph has let go of the chip; the glass stretches again from then on.
    private func restoreAgentGlassStretch(menuId: Int, controller: ViewController?) {
        Queue.mainQueue().after(0.1, { [weak self, weak controller] in
            guard let self, self.agentMenuId == menuId else {
                return
            }
            if let controller, controller.isViewLoaded, controller.view.window != nil {
                self.restoreAgentGlassStretch(menuId: menuId, controller: controller)
                return
            }
            self.isAgentMenuActive = false
            self.requestLayout(transition: .immediate)
        })
    }
    
    @objc func attachmentButtonPressed() {
        if self.dictationStorage?.attachmentTapped() == true {
            return
        }
        if let presentationInterfaceState = self.presentationInterfaceState, presentationInterfaceState.interfaceState.mediaDraftState != nil {
            self.viewOnce = false
            self.audioRecordingRemoveAnimationState = .previewToAttachButton
            self.interfaceInteraction?.deleteRecordedMedia()
        } else {
            self.displayAttachmentMenu()
        }
    }
    
    @objc func searchLayoutClearButtonPressed() {
        if let interfaceInteraction = self.interfaceInteraction {
            interfaceInteraction.updateTextInputStateAndMode { textInputState, inputMode in
                var mentionQueryRange: NSRange?
                inner: for (_, type, queryRange) in textInputStateContextQueryRangeAndType(textInputState) {
                    if type == [.contextRequest] {
                        mentionQueryRange = queryRange
                        break inner
                    }
                }
                if let mentionQueryRange = mentionQueryRange, mentionQueryRange.length > 0 {
                    // Caret change worth knowing: this used to build the state via
                    // `ChatTextInputState(inputText:)`, which parks the caret at the very end. The
                    // primitive leaves it at the deletion point, matching every other site.
                    return (textInputState.replacingFlatRange(mentionQueryRange, with: ""), inputMode)
                } else {
                    return (ChatTextInputState(inputText: NSAttributedString(string: "")), inputMode)
                }
            }
        }
    }
    
    @objc public func textInputBackgroundViewTap(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.ensureFocused()
        }
    }
    
    public var isFocused: Bool {
        return self.richTextInputNode?.isInputFirstResponder ?? false
    }

    /// What the chat last laid the panel out in (its width, side and bottom insets, the room above): it changes as the
    /// keyboard comes up, which lays the field out wider and further out.
    var dictationLayoutKey: [CGFloat]? {
        guard let (width, leftInset, rightInset, bottomInset, _, maxHeight, _, _, _, _, _) = self.validLayout else {
            return nil
        }
        return [width, leftInset, rightInset, bottomInset, maxHeight]
    }

    public func ensureUnfocused() {
        self.richTextInputNode?.resignInputFirstResponder()
    }
    
    public func ensureFocused() {
        if self.sendingTextDisabled {
            return
        }
        
        if self.richTextInputNode == nil {
            self.loadTextInputNode(useNative: self.alwaysUseNativeInput)
        }
        
        if !self.switching {
            self.richTextInputNode?.makeInputFirstResponder()
        }
    }
    
    private var switching = false
    public func ensureFocusedOnTap() {
        if self.richTextInputNode == nil {
            self.loadTextInputNode(useNative: self.alwaysUseNativeInput)
        }
        
        if !self.switching {
            self.switching = true
            self.richTextInputNode?.makeInputFirstResponder()
            
            self.switchToTextInputIfNeeded?()
            self.switching = false
        }
    }
    
    public func backwardsDeleteText() {
        guard let richTextInputNode = self.richTextInputNode else {
            return
        }
        richTextInputNode.deleteBackward()
    }
    
    @objc public func expandButtonPressed() {
        self.toggleExpandMediaInput?()
    }

    @objc private func stopButtonPressed() {
        self.interfaceInteraction?.stopIncomingStreamingMessage()
    }
    
    @objc func accessoryItemButtonPressed(_ button: UIView) {
        for (item, currentButton) in self.accessoryItemButtons {
            if currentButton === button {
                switch item {
                case let .input(isEnabled, inputMode), let .botInput(isEnabled, inputMode):
                    switch inputMode {
                        case .keyboard:
                            if let customSwitchToKeyboard = self.customSwitchToKeyboard {
                                customSwitchToKeyboard()
                            } else {
                                self.interfaceInteraction?.updateInputModeAndDismissedButtonKeyboardMessageId({ state in
                                    return (.text, state.keyboardButtonsMessage?.id)
                                })
                            }
                        case .stickers, .emoji:
                            if isEnabled {
                                self.interfaceInteraction?.openStickers()
                            } else {
                                self.interfaceInteraction?.displayRestrictedInfo(.stickers, .tooltip)
                            }
                        case .bot:
                            self.interfaceInteraction?.updateInputModeAndDismissedButtonKeyboardMessageId({ state in
                                return (.inputButtons(persistent: state.keyboardButtonsMessage?.visibleButtonKeyboardMarkup?.flags.contains(.persistent) ?? false), nil)
                            })
                    }
                case .commands:
                    self.interfaceInteraction?.updateTextInputStateAndMode { _, inputMode in
                        return (ChatTextInputState(inputText: NSAttributedString(string: "/")), .text)
                    }
                case .silentPost:
                    self.interfaceInteraction?.toggleSilentPost()
                case .messageAutoremoveTimeout:
                    self.interfaceInteraction?.setupMessageAutoremoveTimeout()
                case .scheduledMessages:
                    self.interfaceInteraction?.openScheduledMessages()
                case .gift:
                    self.interfaceInteraction?.openPremiumGift()
                case .suggestPost:
                    self.interfaceInteraction?.openSuggestPost(nil, .default)
                case .supportTemplates:
                    self.supportTemplatesAction?()
                }
                break
            }
        }
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let audioRecordingCancelIndicator = self.audioRecordingCancelIndicator {
            if let result = audioRecordingCancelIndicator.hitTest(self.view.convert(point, to: audioRecordingCancelIndicator), with: event) {
                return result
            }
        }
        
        if !self.recordMoreButton.isHidden && self.recordMoreButton.alpha > 0.0 {
            if let result = self.recordMoreButton.view.hitTest(self.view.convert(point, to: self.recordMoreButton.view), with: event) {
                return result
            }
        }
        
        if self.bounds.contains(point), let richTextInputNode = self.richTextInputNode, let currentEmojiSuggestion = self.currentEmojiSuggestion, let currentEmojiSuggestionView = self.currentEmojiSuggestionView {
            if let result = currentEmojiSuggestionView.hitTest(self.view.convert(point, to: currentEmojiSuggestionView), with: event) {
                return result
            }
            self.dismissedEmojiSuggestionPosition = currentEmojiSuggestion.position
            self.updateInputField(textInputFrame: richTextInputNode.textFieldFrame, transition: .immediate)
        }
        
        for (_, button) in self.accessoryItemButtons {
            if let result = button.hitTest(self.view.convert(point, to: button), with: event) {
                return result
            }
        }

        if !self.searchLayoutClearButton.alpha.isZero {
            if let result = self.searchLayoutClearButton.hitTest(self.view.convert(point, to: self.searchLayoutClearButton), with: event) {
                return result
            }
        }
        
        if !self.bounds.contains(point), let contextPanel = self.contextPanel {
            if let result = contextPanel.panel.view.hitTest(self.view.convert(point, to: contextPanel.panel.view), with: event) {
                return result
            }
        }
        
        let result = super.hitTest(point, with: event)
        return result
    }
    
    /// The press on the record button did not become a recording (a system prompt took its touch): the button goes
    /// back to idle, so that the next press records.
    public func cancelMediaRecordingButtonInteraction() {
        self.mediaActionButtons.micButton.cancelInteraction()
    }
    
    public func frameForAccessoryButton(_ item: ChatTextInputAccessoryItem) -> CGRect? {
        for (buttonItem, buttonNode) in self.accessoryItemButtons {
            if buttonItem == item {
                return self.view.convert(buttonNode.bounds.insetBy(dx: 0.0, dy: 6.0), from: buttonNode)
            }
        }
        return nil
    }
    
    public func getAttachmentButton() -> UIView {
        // The agent composer's attachment button is in its bottom row; the regular one is off screen.
        if self.isAgentLayout, let agentToolbarView = self.agentToolbarView {
            return agentToolbarView.attachmentButton
        }
        return self.attachmentButton
    }
    
    public func frameForAttachmentButton() -> CGRect? {
        if self.isAgentLayout, let agentToolbarView = self.agentToolbarView {
            let glassView = agentToolbarView.attachmentGlassView
            return self.view.convert(glassView.bounds, from: glassView).insetBy(dx: 0.0, dy: -4.0)
        }
        if !self.attachmentButtonBackground.alpha.isZero {
            return self.attachmentButtonBackground.frame.insetBy(dx: 0.0, dy: -4.0).offsetBy(dx: 0.0, dy: 0.0)
        }
        return nil
    }
    
    public func frameForMenuButton() -> CGRect? {
        if !self.menuButton.alpha.isZero {
            return self.menuButton.frame
        }
        return nil
    }
    
    public func frameForInputActionButton() -> CGRect? {
        if !self.mediaActionButtons.alpha.isZero && self.mediaActionButtons.frame.minX < self.bounds.width {
            return self.view.convert(self.mediaActionButtons.frame, from: self.mediaActionButtons.view.superview).insetBy(dx: 0.0, dy: -4.0).offsetBy(dx: -3.0, dy: 0.0)
        }
        return nil
    }
    
    public func frameForStickersButton() -> CGRect? {
        for (item, button) in self.accessoryItemButtons {
            if case let .input(_, inputMode) = item, case .stickers = inputMode {
                return self.view.convert(button.bounds.insetBy(dx: 0.0, dy: 6.0), from: button)
            }
        }
        return nil
    }
    
    public func frameForEmojiButton() -> CGRect? {
        for (item, button) in self.accessoryItemButtons {
            if case let .input(_, inputMode) = item, case .emoji = inputMode {
                return self.view.convert(button.bounds.insetBy(dx: 0.0, dy: 6.0), from: button)
            }
        }
        return nil
    }
    
    public func frameForGiftButton() -> CGRect? {
        for (item, button) in self.accessoryItemButtons {
            if case .gift = item {
                return self.view.convert(button.bounds.insetBy(dx: 0.0, dy: 6.0), from: button)
            }
        }
        return nil
    }

    public func makeSnapshotForTransition() -> (backgroundView: UIView, contentView: UIView, sourceRect: CGRect, scrollOffset: CGFloat)? {
        guard let richTextInputNode = self.richTextInputNode else {
            return nil
        }

        let backgroundView = UIImageView()
        backgroundView.frame = self.textInputBackgroundNode.view.convert(self.textInputBackgroundNode.bounds, to: self.view)

        let caretColor = richTextInputNode.inputCaretColor
        richTextInputNode.inputCaretColor = .clear

        guard let contentView = richTextInputNode.inputView.snapshotView(afterScreenUpdates: true) else {
            richTextInputNode.inputCaretColor = caretColor
            return nil
        }

        richTextInputNode.inputCaretColor = caretColor

        if let textInputNodeSuperview = richTextInputNode.inputView.superview {
            let _ = textInputNodeSuperview
            contentView.frame = richTextInputNode.textFieldFrame.offsetBy(dx: 0.0, dy: self.textInputNodeClippingContainer.frame.minY)
        }

        return (
            backgroundView: backgroundView,
            contentView: contentView,
            sourceRect: self.view.convert(self.bounds, to: nil),
            scrollOffset: (self.richTextInputNode?.inputContentOffset.y ?? 0.0)
        )
    }
    
    public final class AttachmentInputPanelTransition {
        public let inputNode: ASDisplayNode
        public let accessoryPanelNode: ASDisplayNode?
        public let menuButtonNode: ASDisplayNode
        public let menuButtonBackgroundView: UIView
        public let menuIconNode: ASDisplayNode
        public let menuTextNode: ASDisplayNode
        public let prepareForDismiss: () -> Void

        public init(
            inputNode: ASDisplayNode,
            accessoryPanelNode: ASDisplayNode?,
            menuButtonNode: ASDisplayNode,
            menuButtonBackgroundView: UIView,
            menuIconNode: ASDisplayNode,
            menuTextNode: ASDisplayNode,
            prepareForDismiss: @escaping () -> Void
        ) {
            self.inputNode = inputNode
            self.accessoryPanelNode = accessoryPanelNode
            self.menuButtonNode = menuButtonNode
            self.menuButtonBackgroundView = menuButtonBackgroundView
            self.menuIconNode = menuIconNode
            self.menuTextNode = menuTextNode
            self.prepareForDismiss = prepareForDismiss
        }
    }
    
    
    public func makeAttachmentMenuTransition(accessoryPanelNode: ASDisplayNode?) -> AttachmentInputPanelTransition {
        return AttachmentInputPanelTransition(inputNode: self, accessoryPanelNode: accessoryPanelNode, menuButtonNode: self.menuButton, menuButtonBackgroundView: self.menuButtonBackgroundView, menuIconNode: self.menuButtonIconNode, menuTextNode: self.menuButtonTextNode, prepareForDismiss: { self.menuButtonIconNode.enqueueState(.app, animated: false) })
    }
}

/// Anchors an agent composer chip's menu: the menu grows upward out of the chip and keeps the chip's left edge.
private final class AgentChipMenuReferenceSource: ContextReferenceContentSource {
    private let sourceView: UIView

    /// The menu opens over the keyboard and leaves it up: picking a model or an effort is part of writing the message.
    var forceDisplayBelowKeyboard: Bool {
        return true
    }

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(
            referenceView: self.sourceView,
            contentAreaInScreenSpace: mainWindowScreenBounds,
            actionsPosition: .top,
            morphedActionsAlignment: .leading
        )
    }
}

extension ChatTextInputPanelNode: UIGestureRecognizerDelegate {
    // Only a touch that reached the panel's own view, past every control: one on a control, which the recognizer on
    // this ancestor would see too, must not be cancelled by it.
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === self.emptyAreaTapRecognizer else {
            return true
        }
        guard self.dismissInput != nil, touch.view === self.view else {
            return false
        }
        return textInputPanelTapDismissesInput(location: touch.location(in: self.view), controlFrames: self.emptyAreaTapControlFrames(), isRecordingMedia: self.presentationInterfaceState?.inputTextPanelState.mediaRecordingState != nil)
    }
}
