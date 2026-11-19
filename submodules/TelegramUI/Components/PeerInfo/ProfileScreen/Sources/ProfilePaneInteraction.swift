import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import ChatControllerInteraction
import ContextUI
import TelegramUIPreferences
import ChatPresentationInterfaceState

/// What today's tabs call back into (`PeerInfoPaneContainerNode.chatControllerInteraction`), as today's profile makes it
/// (report K §1): opening a message, a link, a peer, an instant page and a link's long press go to the message handler;
/// presenting goes through the screen; the context menus and the selection go to `ProfileMessageActions` and
/// `ProfileSelection`. The closures today's profile leaves empty stay empty.
func makeProfilePaneInteraction(environment: ProfileActionEnvironment, router: ProfileActionRouter, handler: ProfileMessageHandler, messageActions: ProfileMessageActions, selection: ProfileSelection) -> ChatControllerInteraction {
    let context = environment.context
    return ChatControllerInteraction(openMessage: { [weak handler] message, _ in
        return handler?.openMessage(id: message.id) ?? false
    }, openPeer: { [weak handler] peer, navigation, _, _ in
        handler?.openPeer(peerId: peer.id, navigation: navigation)
    }, openPeerMention: { _, _ in
    }, openMessageContextMenu: { [weak messageActions] message, _, node, _, recognizer, _ in
        messageActions?.openMessageContextMenu(message: EngineMessage(message), node: node, gesture: recognizer as? ContextGesture)
    }, openMessageReactionContextMenu: { _, _, _, _ in
    }, updateMessageReaction: { _, _, _, _ in
    }, activateMessagePinch: { _ in
    }, openMessageContextActions: { [weak messageActions] message, node, rect, gesture in
        guard let messageActions else {
            gesture?.cancel()
            return
        }
        messageActions.openMessageContextActions(message: EngineMessage(message), node: node, rect: rect, gesture: gesture)
    }, navigateToMessage: { _, _, _ in
    }, navigateToMessageStandalone: { _ in
    }, navigateToThreadMessage: { _, _, _ in
    }, tapMessage: nil, clickThroughMessage: { _, _ in
    }, toggleMessagesSelection: { [weak selection] ids, value in
        selection?.toggle(ids, value: value)
    }, sendCurrentMessage: { _, _ in
    }, sendMessage: { _, _ in
    }, sendSticker: { _, _, _, _, _, _, _, _, _ in
        return false
    }, sendEmoji: { _, _, _ in
    }, sendGif: { _, _, _, _, _ in
        return false
    }, sendBotContextResultAsGif: { _, _, _, _, _, _ in
        return false
    }, editGif: { _, _ in
    }, requestMessageActionCallback: { _, _, _, _, _ in
    }, requestMessageActionUrlAuth: { _, _ in
    }, activateSwitchInline: { _, _, _ in
    }, openUrl: { [weak handler] url in
        handler?.openUrl(url)
    }, openExternalInstantPage: { _ in
    }, shareCurrentLocation: { _ in
    }, shareAccountContact: { _ in
    }, sendBotCommand: { _, _ in
    }, openInstantPage: { [weak handler] message, associatedData in
        handler?.openInstantPage(message: EngineMessage(message), associatedData: associatedData)
    }, openWallpaper: { _ in
    }, openTheme: {_ in
    }, openHashtag: { _, _ in
    }, updateInputState: { _ in
    }, updateInputMode: { _ in
    }, updatePresentationState: { _ in
    }, openMessageShareMenu: { _ in
    }, presentController: { [weak environment] c, a in
        environment?.controller?.present(c, in: .window(.root), with: a)
    }, presentControllerInCurrent: { [weak environment] c, a in
        environment?.controller?.present(c, in: .current, with: a)
    }, navigationController: { [weak environment] in
        return environment?.navigationController
    }, chatControllerNode: {
        return nil
    }, presentGlobalOverlayController: { _, _ in
    }, callPeer: { _, _ in
    }, openConferenceCall: { _ in                
    }, longTap: { [weak handler] action, params in
        handler?.longTap(action, params: params)
    }, todoItemLongTap: { _, _ in
    }, pollOptionLongTap: { _, _ in
    }, openCheckoutOrReceipt: { _, _ in
    }, openSearch: {
    }, setupReply: { _ in
    }, canSetupReply: { _ in
        return .none
    }, canSendMessages: {
        return false
    }, navigateToFirstDateMessage: { _, _ in
    }, requestRedeliveryOfFailedMessages: { _ in
    }, addContact: { _ in
    }, rateCall: { _, _, _ in
    }, requestSelectMessagePollOptions: { _, _ in
    }, requestAddMessagePollOption: { _, _, _, _, _ in
    }, requestOpenMessagePollResults: { _, _ in
    }, openAppStorePage: {
    }, displayMessageTooltip: { _, _, _, _, _ in
    }, seekToTimecode: { _, _, _ in
    }, scheduleCurrentMessage: { _ in
    }, sendScheduledMessagesNow: { _ in
    }, editScheduledMessagesTime: { _ in
    }, performTextSelectionAction: { _, _, _, _, _ in
    }, displayImportedMessageTooltip: { _ in
    }, displaySwipeToReplyHint: {
    }, dismissReplyMarkupMessage: { _ in
    }, openMessagePollResults: { _, _ in
    }, openPollCreation: { _, _ in
    }, openPollMedia: { _, _ in
    }, displayPollSolution: { _, _ in
    }, displayPsa: { _, _ in
    }, displayDiceTooltip: { _ in
    }, animateDiceSuccess: { _, _ in
    }, displayPremiumStickerTooltip: { _, _ in
    }, displayEmojiPackTooltip: { _, _ in
    }, openPeerContextMenu: { _, _, _, _, _ in
    }, openMessageReplies: { _, _, _ in
    }, openReplyThreadOriginalMessage: { _ in
    }, openMessageStats: { _ in
    }, editMessageMedia: { _, _ in
    }, copyText: { _ in
    }, displayUndo: { _ in
    }, isAnimatingMessage: { _ in
        return false
    }, getMessageTransitionNode: {
        return nil
    }, updateChoosingSticker: { _ in
    }, commitEmojiInteraction: { _, _, _, _ in
    }, openLargeEmojiInfo: { _, _, _ in
    }, openJoinLink: { _ in
    }, openWebView: { _, _, _, _, _ in
    }, activateAdAction: { _, _, _, _ in
    }, adContextAction: { _, _, _ in
    }, removeAd: { _ in
    }, openRequestedPeerSelection: { _, _, _, _ in
    }, saveMediaToFiles: { _ in
    }, openNoAdsDemo: {
    }, openAdsInfo: {
    }, displayGiveawayParticipationStatus: { _ in
    }, openPremiumStatusInfo: { _, _, _, _ in
    }, openRecommendedChannelContextMenu: { _, _, _ in
    }, openGroupBoostInfo: { _, _ in
    }, openStickerEditor: {
    }, openAgeRestrictedMessageMedia: { _, _ in
    }, playMessageEffect: { _ in
    }, editMessageFactCheck: { _ in
    }, sendGift: { [weak router] _ in
        // The Gifts tab's Send Gift button: the profile's own flow.
        router?.perform(.sendGift)
    }, openUniqueGift: { _ in
    }, openMessageFeeException: {  
    }, requestMessageUpdate: { _, _, _ in
    }, cancelInteractiveKeyboardGestures: {
    }, dismissTextInput: {
    }, scrollToMessageId: { _, _ in
    }, scrollToMessageIdWithAnchor: { _, _ in
    }, navigateToStory: { _, _ in
    }, attemptedNavigationToPrivateQuote: { _ in
    }, forceUpdateWarpContents: {
    }, playShakeAnimation: {
    }, displayQuickShare: { _, _ ,_ in
    }, updateChatLocationThread: { _, _ in
    }, requestToggleTodoMessageItem: { _, _, _ in
    }, displayTodoToggleUnavailable: { _ in
    }, openStarsPurchase: { _ in
    }, openRankInfo: { _, _, _ in
    }, openSetPeerAvatar: {
    }, displayPollRestrictedToast: { _ in
    }, automaticMediaDownloadSettings: MediaAutoDownloadSettings.defaultSettings, pollActionState: ChatInterfacePollActionState(), stickerSettings: ChatInterfaceStickerSettings(), presentationContext: ChatPresentationContext(context: context, backgroundNode: nil))
}
