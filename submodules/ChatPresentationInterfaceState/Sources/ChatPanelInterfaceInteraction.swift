import Foundation
import UIKit
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import Display
import AccountContext
import ContextUI
import TooltipUI
import UndoUI
import TextFormat
import ChatInterfaceState

public enum ChatLoadingMessageSubject {
    case generic
    case pinnedMessage
}

public enum ChatFinishMediaRecordingAction {
    case dismiss
    case preview
    case pause
    case send(viewOnce: Bool)
    /// A voice recording turns into dictation: the chat lets go of the recorder without stopping it. The input panel
    /// holds on to it, feeds what it hears to the speech recognizer, and stops it when the dictation ends.
    case dictate
}

/// Where `dismissMediaRecorder` sends a finishing action: to the dual round video's recording screen when it is up.
public enum ChatDualRecorderRoute: Equatable {
    /// Not the dual screen's: the chat's own handling.
    case notDual
    /// The screen's held recording is sent, with no preview.
    case sendHeldRecording
    /// The screen's held recording stops into its preview.
    case stopHeldRecording
    /// The screen's held recording is cancelled.
    case cancelHeldRecording
    /// The screen decides by itself (it previews itself): nothing to do.
    case ignore
}

public extension ChatFinishMediaRecordingAction {
    /// Only a press the screen holds is its: once it has released the chat the input panel is back and a voice message
    /// may be recording (`hasAudioRecorder`), whose own end this is.
    func dualRecorderRoute(hasAudioRecorder: Bool, hasDualScreen: Bool) -> ChatDualRecorderRoute {
        guard !hasAudioRecorder && hasDualScreen else {
            return .notDual
        }
        switch self {
        case .send:
            return .sendHeldRecording
        case .preview:
            return .stopHeldRecording
        case .dismiss:
            return .cancelHeldRecording
        case .pause, .dictate:
            return .ignore
        }
    }
}

public final class ChatPanelInterfaceInteractionStatuses {
    public let editingMessage: Signal<Float?, NoError>
    public let startingBot: Signal<Bool, NoError>
    public let unblockingPeer: Signal<Bool, NoError>
    public let searching: Signal<Bool, NoError>
    public let loadingMessage: Signal<ChatLoadingMessageSubject?, NoError>
    public let inlineSearch: Signal<Bool, NoError>
    
    public init(editingMessage: Signal<Float?, NoError>, startingBot: Signal<Bool, NoError>, unblockingPeer: Signal<Bool, NoError>, searching: Signal<Bool, NoError>, loadingMessage: Signal<ChatLoadingMessageSubject?, NoError>, inlineSearch: Signal<Bool, NoError>) {
        self.editingMessage = editingMessage
        self.startingBot = startingBot
        self.unblockingPeer = unblockingPeer
        self.searching = searching
        self.loadingMessage = loadingMessage
        self.inlineSearch = inlineSearch
    }
}

public enum ChatPanelSearchNavigationAction {
    case earlier
    case later
    case index(Int)
}

public enum ChatPanelRestrictionInfoSubject {
    case mediaRecording
    case stickers
    case premiumVoiceMessages
}

public enum ChatPanelRestrictionInfoDisplayType {
    case tooltip
    case alert
}

public enum ChatTranslationDisplayType {
    case original
    case translated
}

public final class ChatPanelInterfaceInteraction {
    /// Puts `mediaDraft` (or none) in place of the voice draft and `textState` in the field, in one update laid out on
    /// `transition`: dictation trades a voice draft for its text and back, moving its own pieces on the same transition.
    /// Set by the chat.
    public var replaceVoiceDraft: ((_ mediaDraft: ChatInterfaceMediaDraftState?, _ textState: ChatTextInputState, _ transition: ContainedViewLayoutTransition) -> Void)?

    public enum OpenSuggestPostMode {
        case `default`
        case editMessage
        case editTime
        case editPrice
    }
    
    public let setupReplyMessage: (EngineMessage.Id?, EngineMessageReplyInnerSubject?, @escaping (ContainedViewLayoutTransition, @escaping () -> Void) -> Void) -> Void
    public let setupEditMessage: (EngineMessage.Id?, @escaping (ContainedViewLayoutTransition) -> Void) -> Void
    public let beginMessageSelection: ([EngineMessage.Id], @escaping (ContainedViewLayoutTransition) -> Void) -> Void
    public let cancelMessageSelection: (ContainedViewLayoutTransition) -> Void
    public let deleteSelectedMessages: (UIView?) -> Void
    public let reportSelectedMessages: () -> Void
    public let reportMessages: ([EngineRawMessage], ContextControllerProtocol?) -> Void
    public let blockMessageAuthor: (EngineRawMessage, ContextControllerProtocol?) -> Void
    public let deleteMessages: ([EngineRawMessage], ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void
    public let forwardSelectedMessages: () -> Void
    public let forwardCurrentForwardMessages: () -> Void
    public let forwardMessages: ([EngineRawMessage]) -> Void
    public let updateForwardOptionsState: ((ChatInterfaceForwardOptionsState) -> ChatInterfaceForwardOptionsState) -> Void
    public let presentForwardOptions: (UIView) -> Void
    public let presentReplyOptions: (UIView) -> Void
    public let presentLinkOptions: (UIView) -> Void
    public let presentSuggestPostOptions: () -> Void
    public let shareSelectedMessages: () -> Void
    public let updateTextInputStateAndMode: (@escaping (ChatTextInputState, ChatInputMode) -> (ChatTextInputState, ChatInputMode)) -> Void
    public let updateInputModeAndDismissedButtonKeyboardMessageId: ((ChatPresentationInterfaceState) -> (ChatInputMode, EngineMessage.Id?)) -> Void
    public let openStickers: () -> Void
    public let editMessage: () -> Void
    public let beginMessageSearch: (ChatSearchDomain, String) -> Void
    public let dismissMessageSearch: () -> Void
    public let updateMessageSearch: (String) -> Void
    public let navigateMessageSearch: (ChatPanelSearchNavigationAction) -> Void
    public let openSearchResults: () -> Void
    public let openCalendarSearch: () -> Void
    public let toggleMembersSearch: (Bool) -> Void
    public let navigateToMessage: (EngineMessage.Id, Bool, Bool, ChatLoadingMessageSubject) -> Void
    public let navigateToChat: (EnginePeer.Id) -> Void
    public let navigateToProfile: (EnginePeer.Id) -> Void
    public let openPeerInfo: () -> Void
    public let togglePeerNotifications: () -> Void
    public let sendContextResult: (ChatContextResultCollection, ChatContextResult, ASDisplayNode, CGRect) -> Bool
    public let sendBotCommand: (EngineRawPeer, String) -> Void
    public let sendShortcut: (Int32) -> Void
    public let openEditShortcuts: () -> Void
    public let sendBotStart: (String?) -> Void
    public let botSwitchChatWithPayload: (EnginePeer.Id, String) -> Void
    public let beginMediaRecording: (Bool) -> Void
    public let finishMediaRecording: (ChatFinishMediaRecordingAction) -> Void
    public let stopMediaRecording: () -> Void
    public let stopIncomingStreamingMessage: () -> Void
    public let lockMediaRecording: () -> Void
    /// The finger's translation since the press while recording, in points (negative: left, up).
    public let updateMediaRecordingTranslation: (CGPoint) -> Void
    public let resumeMediaRecording: () -> Void
    public let deleteRecordedMedia: () -> Void
    public let sendRecordedMedia: (Bool, Bool) -> Void
    public let displayRestrictedInfo: (ChatPanelRestrictionInfoSubject, ChatPanelRestrictionInfoDisplayType) -> Void
    public let displayVideoUnmuteTip: (CGPoint?) -> Void
    public let switchMediaRecordingMode: () -> Void
    public let setupMessageAutoremoveTimeout: () -> Void
    public let sendSticker: (FileMediaReference, Bool, UIView?, CGRect?, CALayer?, [EngineItemCollectionId]) -> Bool
    public let editSticker: (TelegramMediaFile) -> Void
    public let unblockPeer: () -> Void
    public let pinMessage: (EngineMessage.Id, ContextControllerProtocol?) -> Void
    public let unpinMessage: (EngineMessage.Id, Bool, ContextControllerProtocol?) -> Void
    public let unpinAllMessages: () -> Void
    public let openPinnedList: (EngineMessage.Id) -> Void
    public let shareAccountContact: () -> Void
    public let reportPeer: () -> Void
    public let presentPeerContact: () -> Void
    public let dismissReportPeer: () -> Void
    public let deleteChat: () -> Void
    public let beginCall: (Bool) -> Void
    public let toggleMessageStickerStarred: (EngineMessage.Id) -> Void
    public let presentController: (ViewController, Any?) -> Void
    public let presentControllerInCurrent: (ViewController, Any?) -> Void
    public let getNavigationController: () -> NavigationController?
    public let presentGlobalOverlayController: (ViewController, Any?) -> Void
    public let navigateFeed: () -> Void
    public let openGrouping: () -> Void
    public let toggleSilentPost: () -> Void
    public let requestUnvoteInMessage: (EngineMessage.Id) -> Void
    public let requestStopPollInMessage: (EngineMessage.Id) -> Void
    public let updateInputLanguage: (@escaping (String?) -> String?) -> Void
    public let unarchiveChat: () -> Void
    public let openLinkEditing: () -> Void
    public let openDateEditing: () -> Void
    public let displaySlowmodeTooltip: (UIView, CGRect) -> Void
    public let displaySendMessageOptions: (ASDisplayNode, ContextGesture) -> Void
    public let openScheduledMessages: () -> Void
    public let displaySearchResultsTooltip: (ASDisplayNode, CGRect) -> Void
    public let unarchivePeer: () -> Void
    /// "Not Spam" on the bar of a chat the server marked as spam.
    public let reportPeerNotSpam: () -> Void
    public let scrollToTop: () -> Void
    public let viewReplies: (EngineMessage.Id?, ChatReplyThreadMessage) -> Void
    public let activatePinnedListPreview: (ASDisplayNode, ContextGesture) -> Void
    public let editMessageMedia: (EngineMessage.Id, Bool) -> Void
    public let joinGroupCall: (CachedChannelData.ActiveCall) -> Void
    public let presentInviteMembers: () -> Void
    public let presentGigagroupHelp: () -> Void
    public let openMonoforum: () -> Void
    public let updateShowCommands: ((Bool) -> Bool) -> Void
    public let updateShowSendAsPeers: ((Bool) -> Bool) -> Void
    public let openInviteRequests: () -> Void
    public let openSendAsPeer: (ASDisplayNode, ContextGesture?) -> Void
    public let presentChatRequestAdminInfo: () -> Void
    public let displayCopyProtectionTip: (UIView, Bool) -> Void
    public let openWebView: (String, String, Bool, ChatOpenWebViewSource) -> Void
    public let updateShowWebView: ((Bool) -> Bool) -> Void
    public let insertText: (NSAttributedString) -> Void
    public let backwardsDeleteText: () -> Void
    public let restartTopic: () -> Void
    public let toggleTranslation: (ChatTranslationDisplayType) -> Void
    public let changeTranslationLanguage: (String) -> Void
    public let addDoNotTranslateLanguage: (String) -> Void
    public let hideTranslationPanel: () -> Void
    public let openPremiumGift: () -> Void
    public let openSuggestPost: (EngineRawMessage?, OpenSuggestPostMode) -> Void
    public let openPremiumRequiredForMessaging: () -> Void
    public let openStarsPurchase: (Int64?) -> Void
    public let openMessagePayment: () -> Void
    public let updateHistoryFilter: ((ChatPresentationInterfaceState.HistoryFilter?) -> ChatPresentationInterfaceState.HistoryFilter?) -> Void
    public let updateChatLocationThread: (Int64?, ChatControllerAnimateInnerChatSwitchDirection?) -> Void
    public let toggleChatSidebarMode: () -> Void
    public let updateDisplayHistoryFilterAsList: (Bool) -> Void
    public let openBoostToUnrestrict: () -> Void
    public let updateRecordingTrimRange: (Double, Double, Bool, Bool) -> Void
    public let dismissAllTooltips: () -> Void
    public let editTodoMessage: (EngineMessage.Id, Int32?, Bool) -> Void
    public let dismissUrlPreview: () -> Void
    public let dismissForwardMessages: () -> Void
    public let dismissSuggestPost: () -> Void
    public let displayUndo: (UndoOverlayContent) -> Void
    public let presentInputTextTranslation: (NSAttributedString, @escaping (NSAttributedString) -> Void) -> Void
    public let sendEmoji: (String, ChatTextInputTextCustomEmojiAttribute, Bool) -> Void
    public let openAICompose: () -> Void
    public let openExpandedInput: () -> Void
    public let openSetPeerAvatar: () -> Void
    public let requestLayout: (ContainedViewLayoutTransition) -> Void
    public let chatController: () -> ViewController?
    public let statuses: ChatPanelInterfaceInteractionStatuses?
        
    public init(
        setupReplyMessage: @escaping (EngineMessage.Id?, EngineMessageReplyInnerSubject?, @escaping (ContainedViewLayoutTransition, @escaping () -> Void) -> Void) -> Void,
        setupEditMessage: @escaping (EngineMessage.Id?, @escaping (ContainedViewLayoutTransition) -> Void) -> Void,
        beginMessageSelection: @escaping ([EngineMessage.Id], @escaping (ContainedViewLayoutTransition) -> Void) -> Void,
        cancelMessageSelection: @escaping (ContainedViewLayoutTransition) -> Void,
        deleteSelectedMessages: @escaping (UIView?) -> Void,
        reportSelectedMessages: @escaping () -> Void,
        reportMessages: @escaping ([EngineRawMessage], ContextControllerProtocol?) -> Void,
        blockMessageAuthor: @escaping (EngineRawMessage, ContextControllerProtocol?) -> Void,
        deleteMessages: @escaping ([EngineRawMessage], ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void,
        forwardSelectedMessages: @escaping () -> Void,
        forwardCurrentForwardMessages: @escaping () -> Void,
        forwardMessages: @escaping ([EngineRawMessage]) -> Void,
        updateForwardOptionsState: @escaping ((ChatInterfaceForwardOptionsState) -> ChatInterfaceForwardOptionsState) -> Void,
        presentForwardOptions: @escaping (UIView) -> Void,
        presentReplyOptions: @escaping (UIView) -> Void,
        presentLinkOptions: @escaping (UIView) -> Void,
        presentSuggestPostOptions: @escaping () -> Void,
        shareSelectedMessages: @escaping () -> Void,
        updateTextInputStateAndMode: @escaping ((ChatTextInputState, ChatInputMode) -> (ChatTextInputState, ChatInputMode)) -> Void,
        updateInputModeAndDismissedButtonKeyboardMessageId: @escaping ((ChatPresentationInterfaceState) -> (ChatInputMode, EngineMessage.Id?)) -> Void,
        openStickers: @escaping () -> Void,
        editMessage: @escaping () -> Void,
        beginMessageSearch: @escaping (ChatSearchDomain, String) -> Void,
        dismissMessageSearch: @escaping () -> Void,
        updateMessageSearch: @escaping (String) -> Void,
        openSearchResults: @escaping () -> Void,
        navigateMessageSearch: @escaping (ChatPanelSearchNavigationAction) -> Void,
        openCalendarSearch: @escaping () -> Void,
        toggleMembersSearch: @escaping (Bool) -> Void,
        navigateToMessage: @escaping (EngineMessage.Id, Bool, Bool, ChatLoadingMessageSubject) -> Void,
        navigateToChat: @escaping (EnginePeer.Id) -> Void,
        navigateToProfile: @escaping (EnginePeer.Id) -> Void,
        openPeerInfo: @escaping () -> Void,
        togglePeerNotifications: @escaping () -> Void,
        sendContextResult: @escaping (ChatContextResultCollection, ChatContextResult, ASDisplayNode, CGRect) -> Bool,
        sendBotCommand: @escaping (EngineRawPeer, String) -> Void,
        sendShortcut: @escaping (Int32) -> Void,
        openEditShortcuts: @escaping () -> Void,
        sendBotStart: @escaping (String?) -> Void,
        botSwitchChatWithPayload: @escaping (EnginePeer.Id, String) -> Void,
        beginMediaRecording: @escaping (Bool) -> Void,
        finishMediaRecording: @escaping (ChatFinishMediaRecordingAction) -> Void,
        stopMediaRecording: @escaping () -> Void,
        stopIncomingStreamingMessage: @escaping () -> Void,
        lockMediaRecording: @escaping () -> Void,
        resumeMediaRecording: @escaping () -> Void,
        deleteRecordedMedia: @escaping () -> Void,
        sendRecordedMedia: @escaping (Bool, Bool) -> Void,
        displayRestrictedInfo: @escaping (ChatPanelRestrictionInfoSubject, ChatPanelRestrictionInfoDisplayType) -> Void,
        displayVideoUnmuteTip: @escaping (CGPoint?) -> Void,
        switchMediaRecordingMode: @escaping () -> Void,
        setupMessageAutoremoveTimeout: @escaping () -> Void,
        sendSticker: @escaping (FileMediaReference, Bool, UIView?, CGRect?, CALayer?, [EngineItemCollectionId]) -> Bool,
        editSticker: @escaping (TelegramMediaFile) -> Void,
        unblockPeer: @escaping () -> Void,
        pinMessage: @escaping (EngineMessage.Id, ContextControllerProtocol?) -> Void,
        unpinMessage: @escaping (EngineMessage.Id, Bool, ContextControllerProtocol?) -> Void,
        unpinAllMessages: @escaping () -> Void,
        openPinnedList: @escaping (EngineMessage.Id) -> Void,
        shareAccountContact: @escaping () -> Void,
        reportPeer: @escaping () -> Void,
        presentPeerContact: @escaping () -> Void,
        dismissReportPeer: @escaping () -> Void,
        deleteChat: @escaping () -> Void,
        beginCall: @escaping (Bool) -> Void,
        toggleMessageStickerStarred: @escaping (EngineMessage.Id) -> Void,
        presentController: @escaping (ViewController, Any?) -> Void,
        presentControllerInCurrent: @escaping (ViewController, Any?) -> Void,
        getNavigationController: @escaping () -> NavigationController?,
        presentGlobalOverlayController: @escaping (ViewController, Any?) -> Void,
        navigateFeed: @escaping () -> Void,
        openGrouping: @escaping () -> Void,
        toggleSilentPost: @escaping () -> Void,
        requestUnvoteInMessage: @escaping (EngineMessage.Id) -> Void,
        requestStopPollInMessage: @escaping (EngineMessage.Id) -> Void,
        updateInputLanguage: @escaping ((String?) -> String?) -> Void,
        unarchiveChat: @escaping () -> Void,
        openLinkEditing: @escaping () -> Void,
        openDateEditing: @escaping () -> Void,
        displaySlowmodeTooltip: @escaping (UIView, CGRect) -> Void,
        displaySendMessageOptions: @escaping (ASDisplayNode, ContextGesture) -> Void,
        openScheduledMessages: @escaping () -> Void,
        displaySearchResultsTooltip: @escaping (ASDisplayNode, CGRect) -> Void,
        unarchivePeer: @escaping () -> Void,
        reportPeerNotSpam: @escaping () -> Void = {},
        scrollToTop: @escaping () -> Void,
        viewReplies: @escaping (EngineMessage.Id?, ChatReplyThreadMessage) -> Void,
        activatePinnedListPreview: @escaping (ASDisplayNode, ContextGesture) -> Void,
        joinGroupCall: @escaping (CachedChannelData.ActiveCall) -> Void,
        presentInviteMembers: @escaping () -> Void,
        presentGigagroupHelp: @escaping () -> Void,
        openMonoforum: @escaping () -> Void,
        editMessageMedia: @escaping (EngineMessage.Id, Bool) -> Void,
        updateShowCommands: @escaping ((Bool) -> Bool) -> Void,
        updateShowSendAsPeers: @escaping ((Bool) -> Bool) -> Void,
        openInviteRequests: @escaping () -> Void,
        openSendAsPeer: @escaping (ASDisplayNode, ContextGesture?) -> Void,
        presentChatRequestAdminInfo: @escaping () -> Void,
        displayCopyProtectionTip: @escaping (UIView, Bool) -> Void,
        openWebView: @escaping (String, String, Bool, ChatOpenWebViewSource) -> Void,
        updateShowWebView: @escaping ((Bool) -> Bool) -> Void,
        insertText: @escaping (NSAttributedString) -> Void,
        backwardsDeleteText: @escaping () -> Void,
        restartTopic: @escaping () -> Void,
        toggleTranslation:  @escaping (ChatTranslationDisplayType) -> Void,
        changeTranslationLanguage: @escaping (String) -> Void,
        addDoNotTranslateLanguage:  @escaping (String) -> Void,
        hideTranslationPanel:  @escaping () -> Void,
        openPremiumGift: @escaping () -> Void,
        openSuggestPost: @escaping (EngineRawMessage?, OpenSuggestPostMode) -> Void,
        openPremiumRequiredForMessaging: @escaping () -> Void,
        openStarsPurchase: @escaping (Int64?) -> Void,
        openMessagePayment: @escaping () -> Void,
        openBoostToUnrestrict: @escaping () -> Void,
        updateRecordingTrimRange: @escaping (Double, Double, Bool, Bool) -> Void,
        dismissAllTooltips: @escaping () -> Void,
        editTodoMessage: @escaping (EngineMessage.Id, Int32?, Bool) -> Void,
        dismissUrlPreview: @escaping () -> Void,
        dismissForwardMessages: @escaping () -> Void,
        dismissSuggestPost: @escaping () -> Void,
        displayUndo: @escaping (UndoOverlayContent) -> Void,
        presentInputTextTranslation: @escaping (NSAttributedString, @escaping (NSAttributedString) -> Void) -> Void,
        sendEmoji: @escaping (String, ChatTextInputTextCustomEmojiAttribute, Bool) -> Void,
        openAICompose: @escaping () -> Void,
        openExpandedInput: @escaping () -> Void,
        openSetPeerAvatar: @escaping () -> Void,
        updateHistoryFilter: @escaping ((ChatPresentationInterfaceState.HistoryFilter?) -> ChatPresentationInterfaceState.HistoryFilter?) -> Void,
        updateChatLocationThread: @escaping (Int64?, ChatControllerAnimateInnerChatSwitchDirection?) -> Void,
        toggleChatSidebarMode: @escaping () -> Void,
        updateDisplayHistoryFilterAsList: @escaping (Bool) -> Void,
        requestLayout: @escaping (ContainedViewLayoutTransition) -> Void,
        chatController: @escaping () -> ViewController?,
        statuses: ChatPanelInterfaceInteractionStatuses?,
        updateMediaRecordingTranslation: @escaping (CGPoint) -> Void = { _ in }
    ) {
        self.updateMediaRecordingTranslation = updateMediaRecordingTranslation
        self.setupReplyMessage = setupReplyMessage
        self.setupEditMessage = setupEditMessage
        self.beginMessageSelection = beginMessageSelection
        self.cancelMessageSelection = cancelMessageSelection
        self.deleteSelectedMessages = deleteSelectedMessages
        self.reportSelectedMessages = reportSelectedMessages
        self.reportMessages = reportMessages
        self.blockMessageAuthor = blockMessageAuthor
        self.deleteMessages = deleteMessages
        self.forwardSelectedMessages = forwardSelectedMessages
        self.forwardCurrentForwardMessages = forwardCurrentForwardMessages
        self.forwardMessages = forwardMessages
        self.updateForwardOptionsState = updateForwardOptionsState
        self.presentForwardOptions = presentForwardOptions
        self.presentReplyOptions = presentReplyOptions
        self.presentLinkOptions = presentLinkOptions
        self.presentSuggestPostOptions = presentSuggestPostOptions
        self.shareSelectedMessages = shareSelectedMessages
        self.updateTextInputStateAndMode = updateTextInputStateAndMode
        self.updateInputModeAndDismissedButtonKeyboardMessageId = updateInputModeAndDismissedButtonKeyboardMessageId
        self.openStickers = openStickers
        self.editMessage = editMessage
        self.beginMessageSearch = beginMessageSearch
        self.dismissMessageSearch = dismissMessageSearch
        self.updateMessageSearch = updateMessageSearch
        self.openSearchResults = openSearchResults
        self.navigateMessageSearch = navigateMessageSearch
        self.openCalendarSearch = openCalendarSearch
        self.toggleMembersSearch = toggleMembersSearch
        self.navigateToMessage = navigateToMessage
        self.navigateToChat = navigateToChat
        self.navigateToProfile = navigateToProfile
        self.openPeerInfo = openPeerInfo
        self.togglePeerNotifications = togglePeerNotifications
        self.sendContextResult = sendContextResult
        self.sendBotCommand = sendBotCommand
        self.sendShortcut = sendShortcut
        self.openEditShortcuts = openEditShortcuts
        self.sendBotStart = sendBotStart
        self.botSwitchChatWithPayload = botSwitchChatWithPayload
        self.beginMediaRecording = beginMediaRecording
        self.finishMediaRecording = finishMediaRecording
        self.stopMediaRecording = stopMediaRecording
        self.stopIncomingStreamingMessage = stopIncomingStreamingMessage
        self.lockMediaRecording = lockMediaRecording
        self.resumeMediaRecording = resumeMediaRecording
        self.deleteRecordedMedia = deleteRecordedMedia
        self.sendRecordedMedia = sendRecordedMedia
        self.displayRestrictedInfo = displayRestrictedInfo
        self.displayVideoUnmuteTip = displayVideoUnmuteTip
        self.switchMediaRecordingMode = switchMediaRecordingMode
        self.setupMessageAutoremoveTimeout = setupMessageAutoremoveTimeout
        self.sendSticker = sendSticker
        self.editSticker = editSticker
        self.unblockPeer = unblockPeer
        self.pinMessage = pinMessage
        self.unpinMessage = unpinMessage
        self.unpinAllMessages = unpinAllMessages
        self.openPinnedList = openPinnedList
        self.shareAccountContact = shareAccountContact
        self.reportPeer = reportPeer
        self.presentPeerContact = presentPeerContact
        self.dismissReportPeer = dismissReportPeer
        self.deleteChat = deleteChat
        self.beginCall = beginCall
        self.toggleMessageStickerStarred = toggleMessageStickerStarred
        self.presentController = presentController
        self.presentControllerInCurrent = presentControllerInCurrent
        self.getNavigationController = getNavigationController
        self.presentGlobalOverlayController = presentGlobalOverlayController
        self.navigateFeed = navigateFeed
        self.openGrouping = openGrouping
        self.toggleSilentPost = toggleSilentPost
        self.requestUnvoteInMessage = requestUnvoteInMessage
        self.requestStopPollInMessage = requestStopPollInMessage
        self.updateInputLanguage = updateInputLanguage
        self.unarchiveChat = unarchiveChat
        self.openLinkEditing = openLinkEditing
        self.openDateEditing = openDateEditing
        self.displaySlowmodeTooltip = displaySlowmodeTooltip
        self.displaySendMessageOptions = displaySendMessageOptions
        self.openScheduledMessages = openScheduledMessages
        self.displaySearchResultsTooltip = displaySearchResultsTooltip
        self.unarchivePeer = unarchivePeer
        self.reportPeerNotSpam = reportPeerNotSpam
        self.scrollToTop = scrollToTop
        self.viewReplies = viewReplies
        self.activatePinnedListPreview = activatePinnedListPreview
        self.editMessageMedia = editMessageMedia
        self.joinGroupCall = joinGroupCall
        self.presentInviteMembers = presentInviteMembers
        self.presentGigagroupHelp = presentGigagroupHelp
        self.openMonoforum = openMonoforum
        self.updateShowCommands = updateShowCommands
        self.updateShowSendAsPeers = updateShowSendAsPeers
        self.openInviteRequests = openInviteRequests
        self.openSendAsPeer = openSendAsPeer
        self.presentChatRequestAdminInfo = presentChatRequestAdminInfo
        self.displayCopyProtectionTip = displayCopyProtectionTip
        self.openWebView = openWebView
        self.updateShowWebView = updateShowWebView
        self.insertText = insertText
        self.backwardsDeleteText = backwardsDeleteText
        self.restartTopic = restartTopic
        self.toggleTranslation = toggleTranslation
        self.changeTranslationLanguage = changeTranslationLanguage
        self.addDoNotTranslateLanguage = addDoNotTranslateLanguage
        self.hideTranslationPanel = hideTranslationPanel
        self.openPremiumGift = openPremiumGift
        self.openSuggestPost = openSuggestPost
        self.openPremiumRequiredForMessaging = openPremiumRequiredForMessaging
        self.openStarsPurchase = openStarsPurchase
        self.openMessagePayment = openMessagePayment
        self.openBoostToUnrestrict = openBoostToUnrestrict
        self.updateRecordingTrimRange = updateRecordingTrimRange
        self.dismissAllTooltips = dismissAllTooltips
        self.editTodoMessage = editTodoMessage
        self.dismissUrlPreview = dismissUrlPreview
        self.dismissForwardMessages = dismissForwardMessages
        self.dismissSuggestPost = dismissSuggestPost
        self.displayUndo = displayUndo
        self.presentInputTextTranslation = presentInputTextTranslation
        self.sendEmoji = sendEmoji
        self.openAICompose = openAICompose
        self.openExpandedInput = openExpandedInput
        self.openSetPeerAvatar = openSetPeerAvatar
        self.updateHistoryFilter = updateHistoryFilter
        self.updateChatLocationThread = updateChatLocationThread
        self.toggleChatSidebarMode = toggleChatSidebarMode
        self.updateDisplayHistoryFilterAsList = updateDisplayHistoryFilterAsList
        self.requestLayout = requestLayout

        self.chatController = chatController
        self.statuses = statuses
    }
    
    public convenience init(
        updateTextInputStateAndMode: @escaping ((ChatTextInputState, ChatInputMode) -> (ChatTextInputState, ChatInputMode)) -> Void,
        updateInputModeAndDismissedButtonKeyboardMessageId: @escaping ((ChatPresentationInterfaceState) -> (ChatInputMode, EngineMessage.Id?)) -> Void,
        openLinkEditing: @escaping () -> Void
    ) {
        self.init(setupReplyMessage: { _, _, _ in
        }, setupEditMessage: { _, _ in
        }, beginMessageSelection: { _, _ in
        }, cancelMessageSelection: { _ in
        }, deleteSelectedMessages: { _ in
        }, reportSelectedMessages: {
        }, reportMessages: { _, _ in
        }, blockMessageAuthor: { _, _ in
        }, deleteMessages: { _, _, f in
            f(.default)
        }, forwardSelectedMessages: {
        }, forwardCurrentForwardMessages: {
        }, forwardMessages: { _ in
        }, updateForwardOptionsState: { _ in
        }, presentForwardOptions: { _ in
        }, presentReplyOptions: { _ in
        }, presentLinkOptions: { _ in
        }, presentSuggestPostOptions: {
        }, shareSelectedMessages: {
        }, updateTextInputStateAndMode: updateTextInputStateAndMode, updateInputModeAndDismissedButtonKeyboardMessageId: updateInputModeAndDismissedButtonKeyboardMessageId, openStickers: {
        }, editMessage: {
        }, beginMessageSearch: { _, _ in
        }, dismissMessageSearch: {
        }, updateMessageSearch: { _ in
        }, openSearchResults: {
        }, navigateMessageSearch: { _ in
        }, openCalendarSearch: {
        }, toggleMembersSearch: { _ in
        }, navigateToMessage: { _, _, _, _ in
        }, navigateToChat: { _ in
        }, navigateToProfile: { _ in
        }, openPeerInfo: {
        }, togglePeerNotifications: {
        }, sendContextResult: { _, _, _, _ in
            return false
        }, sendBotCommand: { _, _ in
        }, sendShortcut: { _ in
        }, openEditShortcuts: {
        }, sendBotStart: { _ in
        }, botSwitchChatWithPayload: { _, _ in
        }, beginMediaRecording: { _ in
        }, finishMediaRecording: { _ in
        }, stopMediaRecording: {
        }, stopIncomingStreamingMessage: {
        }, lockMediaRecording: {
        }, resumeMediaRecording: {
        }, deleteRecordedMedia: {
        }, sendRecordedMedia: { _, _ in
        }, displayRestrictedInfo: { _, _ in
        }, displayVideoUnmuteTip: { _ in
        }, switchMediaRecordingMode: {
        }, setupMessageAutoremoveTimeout: {
        }, sendSticker: { _, _, _, _, _, _ in
            return false
        }, editSticker: { _ in
        }, unblockPeer: {
        }, pinMessage: { _, _ in
        }, unpinMessage: { _, _, _ in
        }, unpinAllMessages: {
        }, openPinnedList: { _ in
        }, shareAccountContact: {
        }, reportPeer: {
        }, presentPeerContact: {
        }, dismissReportPeer: {
        }, deleteChat: {
        }, beginCall: { _ in
        }, toggleMessageStickerStarred: { _ in
        }, presentController: { _, _ in
        }, presentControllerInCurrent: { _, _ in
        }, getNavigationController: {
            return nil
        }, presentGlobalOverlayController: { _, _ in
        }, navigateFeed: {
        }, openGrouping: {
        }, toggleSilentPost: {
        }, requestUnvoteInMessage: { _ in
        }, requestStopPollInMessage: { _ in
        }, updateInputLanguage: { _ in
        }, unarchiveChat: {
        }, openLinkEditing: openLinkEditing, openDateEditing: {
        }, displaySlowmodeTooltip: { _, _ in
        }, displaySendMessageOptions: { _, _ in
        }, openScheduledMessages: {
        }, displaySearchResultsTooltip: { _, _ in
        }, unarchivePeer: {
        }, scrollToTop: {
        }, viewReplies: { _, _ in
        }, activatePinnedListPreview: { _, _ in
        }, joinGroupCall: { _ in
        }, presentInviteMembers: {
        }, presentGigagroupHelp: {
        }, openMonoforum: {
        }, editMessageMedia: { _, _ in
        }, updateShowCommands: { _ in
        }, updateShowSendAsPeers: { _ in
        }, openInviteRequests: {
        }, openSendAsPeer:  { _, _ in
        }, presentChatRequestAdminInfo: {
        }, displayCopyProtectionTip: { _, _ in
        }, openWebView: { _, _, _, _ in
        }, updateShowWebView: { _ in
        }, insertText: { _ in
        }, backwardsDeleteText: {
        }, restartTopic: {
        }, toggleTranslation: { _ in
        }, changeTranslationLanguage: { _ in
        }, addDoNotTranslateLanguage: { _ in
        }, hideTranslationPanel: {
        }, openPremiumGift: {
        }, openSuggestPost: { _, _ in
        }, openPremiumRequiredForMessaging: {
        }, openStarsPurchase: { _ in
        }, openMessagePayment: {
        }, openBoostToUnrestrict: {
        }, updateRecordingTrimRange: { _, _, _, _ in
        }, dismissAllTooltips: {
        }, editTodoMessage: { _, _, _ in
        }, dismissUrlPreview: {
        }, dismissForwardMessages: {
        }, dismissSuggestPost: {
        }, displayUndo: { _ in
        }, presentInputTextTranslation: { _, _ in
        }, sendEmoji: { _, _, _ in
        }, openAICompose: {
        }, openExpandedInput: {
        }, openSetPeerAvatar: {
        }, updateHistoryFilter: { _ in
        }, updateChatLocationThread: { _, _ in
        }, toggleChatSidebarMode: {
        }, updateDisplayHistoryFilterAsList: { _ in
        }, requestLayout: { _ in
        }, chatController: {
            return nil
        }, statuses: nil)
    }
}
