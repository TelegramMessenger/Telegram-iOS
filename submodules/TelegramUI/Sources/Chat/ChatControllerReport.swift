import Foundation
import UIKit
import SwiftSignalKit
import Display
import AsyncDisplayKit
import TelegramCore
import SafariServices
import MobileCoreServices
import Intents
import LegacyComponents
import TelegramPresentationData
import TelegramUIPreferences
import DeviceAccess
import TextFormat
import TelegramBaseController
import AccountContext
import TelegramStringFormatting
import OverlayStatusController
import DeviceLocationManager
import UrlEscaping
import ContextUI
import AlertUI
import PresentationDataUtils
import UndoUI
import TelegramCallsUI
import TelegramNotices
import GameUI
import ScreenCaptureDetection
import GalleryUI
import OpenInExternalAppUI
import LegacyUI
import InstantPageUI
import LocationUI
import BotPaymentsUI
import DeleteChatPeerActionSheetItem
import HashtagSearchUI
import LegacyMediaPickerUI
import Emoji
import PeerAvatarGalleryUI
import PeerInfoUI
import RaiseToListen
import UrlHandling
import AvatarNode
import AppBundle
import LocalizedPeerData
import PhoneNumberFormat
import SettingsUI
import UrlWhitelist
import TelegramIntents
import TooltipUI
import StatisticsUI
import MediaResources
import GalleryData
import ChatInterfaceState
import InviteLinksUI
import Markdown
import TelegramPermissionsUI
import Speak
import TranslateUI
import UniversalMediaPlayer
import WallpaperBackgroundNode
import ChatListUI
import CalendarMessageScreen
import ReactionSelectionNode
import ReactionListContextMenuContent
import AttachmentUI
import AttachmentTextInputPanelNode
import MediaPickerUI
import ChatPresentationInterfaceState
import Pasteboard
import ChatSendMessageActionUI
import ChatTextLinkEditUI
import WebUI
import PremiumUI
import ImageTransparency
import StickerPackPreviewUI
import TextNodeWithEntities
import EntityKeyboard
import ChatTitleView
import EmojiStatusComponent
import ChatTimerScreen
import MediaPasteboardUI
import ChatListHeaderComponent
import ChatControllerInteraction
import FeaturedStickersScreen
import ChatEntityKeyboardInputNode
import StorageUsageScreen
import AvatarEditorScreen
import ChatScheduleTimeController
import ICloudResources
import StoryContainerScreen
import MoreHeaderButton
import VolumeButtons
import ChatAvatarNavigationNode
import ChatContextQuery
import PeerReportScreen
import PeerSelectionController
import SaveToCameraRoll
import ChatMessageDateAndStatusNode
import ReplyAccessoryPanelNode
import TextSelectionNode
import ChatMessagePollBubbleContentNode
import ChatMessageItem
import ChatMessageItemImpl
import ChatMessageItemView
import ChatMessageItemCommon
import ChatMessageAnimatedStickerItemNode
import ChatMessageBubbleItemNode
import ChatNavigationButton
import WebsiteType
import PeerInfoScreen
import MediaEditorScreen
import WallpaperGalleryScreen
import WallpaperGridScreen
import VideoMessageCameraScreen
import TopMessageReactions
import AudioWaveform
import PeerNameColorScreen
import ChatEmptyNode
import ChatMediaInputStickerGridItem
import ComponentFlow
import AlertComponent
import AlertCheckComponent

extension ChatControllerImpl {
    func unblockPeer() {
        guard case let .peer(peerId) = self.chatLocation else {
            return
        }
        let unblockingPeer = self.unblockingPeer
        unblockingPeer.set(true)
        
        var restartBot = false
        if let user = self.presentationInterfaceState.renderedPeer?.peer as? TelegramUser, user.botInfo != nil {
            restartBot = true
        }
        self.editMessageDisposable.set((self.context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peerId, isBlocked: false)
        |> afterDisposed({ [weak self] in
            Queue.mainQueue().async {
                unblockingPeer.set(false)
                if let strongSelf = self, restartBot {
                    strongSelf.startBot(strongSelf.presentationInterfaceState.botStartPayload)
                }
            }
        })).startStrict())
    }
    
    func reportPeer() {
        guard let renderedPeer = self.presentationInterfaceState.renderedPeer, let peer = renderedPeer.chatMainPeer, let chatPeer = renderedPeer.peer else {
            return
        }
        self.chatDisplayNode.dismissInput()
        
        if let peer = peer as? TelegramChannel, let username = peer.addressName, !username.isEmpty {
            let text: String
            if case .group = peer.info {
                text = self.presentationData.strings.Conversation_ReportSpamGroupConfirmation
            } else {
                text = self.presentationData.strings.Conversation_ReportSpamChannelConfirmation
            }
            let alertController = AlertScreen(
                title: self.presentationData.strings.Conversation_ReportSpam,
                text: text,
                actions: [
                    AlertScreen.Action(title: self.presentationData.strings.Common_Cancel, type: .generic),
                    AlertScreen.Action(title: self.presentationData.strings.Conversation_ReportSpamAndLeave, type: .defaultDestructive, action: { [weak self] in
                        if let strongSelf = self {
                            strongSelf.deleteChat(reportChatSpam: true)
                        }
                    })
                ],
                updatedPresentationData: (initial: self.presentationData, signal: .single(self.presentationData))
            )
            
            self.present(alertController, in: .window(.root))
        } else if let _ = peer as? TelegramUser {
            self.presentBlockPeerConfirmation(
                peerTitle: EnginePeer(peer).compactDisplayTitle,
                displayText: !peer.isDeleted,
                displayDeleteChat: true,
                actionTitle: self.presentationData.strings.UserInfo_BlockActionTitle(EnginePeer(peer).compactDisplayTitle).string,
                action: { [weak self] reportSpam, deleteChat in
                    guard let strongSelf = self else {
                        return
                    }
                    let _ = strongSelf.context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peer.id, isBlocked: true).startStandalone()
                    if let _ = chatPeer as? TelegramSecretChat {
                        let _ = strongSelf.context.engine.peers.terminateSecretChat(peerId: chatPeer.id, requestRemoteHistoryRemoval: true).startStandalone()
                    }
                    // A bot the account was invited to: the report is on the user who invited (the server reads the
                    // inviter from the dialog), the bot is only blocked.
                    let isBotInvitation = strongSelf.presentationInterfaceState.contactStatus?.peerStatusSettings?.botInviterId != nil
                    if isBotInvitation && reportSpam {
                        let _ = strongSelf.context.engine.peers.reportBotInvitationSpam(botPeerId: peer.id).startStandalone()
                    }
                    if deleteChat {
                        let _ = strongSelf.context.engine.peers.removePeerChat(peerId: chatPeer.id, reportChatSpam: reportSpam && !isBotInvitation).startStandalone()
                        strongSelf.effectiveNavigationController?.filterController(strongSelf, animated: true)
                    } else if reportSpam && !isBotInvitation {
                        let _ = strongSelf.context.engine.peers.reportPeer(peerId: peer.id, reason: .spam, message: "").startStandalone()
                    }
                }
            )
        } else {
            let title: String
            var infoString: String?
            if let _ = peer as? TelegramGroup {
                title = self.presentationData.strings.Conversation_ReportSpamAndLeave
                infoString = self.presentationData.strings.Conversation_ReportSpamGroupConfirmation
            } else if let channel = peer as? TelegramChannel {
                title = self.presentationData.strings.Conversation_ReportSpamAndLeave
                if case .group = channel.info {
                    infoString = self.presentationData.strings.Conversation_ReportSpamGroupConfirmation
                } else {
                    infoString = self.presentationData.strings.Conversation_ReportSpamChannelConfirmation
                }
            } else {
                title = self.presentationData.strings.Conversation_ReportSpam
                infoString = self.presentationData.strings.Conversation_ReportSpamConfirmation
            }
            let alertController = AlertScreen(
                text: infoString ?? "",
                actions: [
                    AlertScreen.Action(title: self.presentationData.strings.Common_Cancel, type: .generic),
                    AlertScreen.Action(title: title, type: .defaultDestructive, action: { [weak self] in
                        if let strongSelf = self {
                            strongSelf.deleteChat(reportChatSpam: true)
                        }
                    })
                ],
                updatedPresentationData: (initial: self.presentationData, signal: .single(self.presentationData))
            )
            
            self.present(alertController, in: .window(.root))
        }
    }
    
    /// Block confirmation with a "Report Spam" checkbox and, when `displayDeleteChat`, a "Delete this Chat" one (both on
    /// by default); `action` gets their values.
    func presentBlockPeerConfirmation(peerTitle: String, displayText: Bool, displayDeleteChat: Bool, actionTitle: String, action: @escaping (_ reportSpam: Bool, _ deleteChat: Bool) -> Void) {
        let presentationData = self.presentationData
        let reportSpamState = AlertCheckComponent.ExternalState()
        let deleteChatState = AlertCheckComponent.ExternalState()
        
        var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
        content.append(AnyComponentWithIdentity(
            id: "title",
            component: AnyComponent(
                AlertTitleComponent(title: presentationData.strings.UserInfo_BlockConfirmation(peerTitle).string)
            )
        ))
        if displayText {
            content.append(AnyComponentWithIdentity(
                id: "text",
                component: AnyComponent(
                    AlertTextComponent(content: .plain(presentationData.strings.UserInfo_BlockConfirmationTitle(peerTitle).string))
                )
            ))
        }
        content.append(AnyComponentWithIdentity(
            id: "reportSpam",
            component: AnyComponent(
                AlertCheckComponent(title: presentationData.strings.Conversation_Moderate_Report, alignment: .default, initialValue: true, externalState: reportSpamState)
            )
        ))
        if displayDeleteChat {
            content.append(AnyComponentWithIdentity(
                id: "deleteChat",
                component: AnyComponent(
                    AlertCheckComponent(title: presentationData.strings.ReportSpam_DeleteThisChat, alignment: .default, initialValue: true, externalState: deleteChatState)
                )
            ))
        }
        
        let alertController = AlertScreen(
            configuration: AlertScreen.Configuration(actionAlignment: .vertical),
            content: content,
            actions: [
                AlertScreen.Action(title: actionTitle, type: .defaultDestructive, action: {
                    action(reportSpamState.value, displayDeleteChat ? deleteChatState.value : false)
                }),
                AlertScreen.Action(title: presentationData.strings.Common_Cancel, type: .generic)
            ],
            updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
        )
        self.present(alertController, in: .window(.root))
    }
}
