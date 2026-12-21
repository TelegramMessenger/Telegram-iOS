import Foundation
import UIKit
import AVFoundation
import AsyncDisplayKit
import TelegramCore
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramUIPreferences
import TelegramPresentationData
import AccountContext
import OverlayStatusController
import AlertUI
import PresentationDataUtils
import PassportUI
import InstantPageUI
import StickerPackPreviewUI
import JoinLinkPreviewUI
import LanguageLinkPreviewUI
import SettingsUI
import UrlHandling
import TelegramCallsUI
import UndoUI
import WalletContext
import ImportStickerPackUI
import PeerInfoUI
import Markdown
import WebUI
import BotPaymentsUI
import PremiumUI
import AuthorizationUI
import ChatFolderLinkPreviewScreen
import StoryContainerScreen
import WallpaperGalleryScreen
import TelegramStringFormatting
import TextFormat
import BrowserUI
import MediaEditorScreen
import GiftSetupScreen
import AlertComponent
import ContactListUI
import DeviceAccess
import ProxyServerPreviewScreen
import AuthConfirmationScreen
import OpenInExternalAppUI
import CreateBotScreen
import WalletSendScreen

private func defaultNavigationForPeerId(_ peerId: EnginePeer.Id?, navigation: ChatControllerInteractionNavigateToPeer) -> ChatControllerInteractionNavigateToPeer {
    if case .default = navigation {
        if let peerId = peerId {
            if peerId.namespace == Namespaces.Peer.CloudUser {
                return .chat(textInputState: nil, subject: nil, peekData: nil)
            } else {
                return .chat(textInputState: nil, subject: nil, peekData: nil)
            }
        } else {
            return .info(nil)
        }
    } else {
        return navigation
    }
}

func openResolvedUrlImpl(
    _ resolvedUrl: ResolvedUrl,
    context: AccountContext,
    urlContext: OpenURLContext,
    navigationController: NavigationController?,
    forceExternal: Bool,
    forceUpdate: Bool,
    openPeer: @escaping (EnginePeer, ChatControllerInteractionNavigateToPeer) -> Void,
    sendFile: ((FileMediaReference) -> Void)?,
    sendSticker: ((FileMediaReference, UIView?, CGRect?) -> Bool)?,
    sendEmoji: ((String, ChatTextInputTextCustomEmojiAttribute) -> Void)?,
    requestMessageActionUrlAuth: ((MessageActionUrlSubject) -> Void)? = nil,
    joinVoiceChat: ((EnginePeer.Id, String?, CachedChannelData.ActiveCall) -> Void)?,
    present: @escaping (ViewController, Any?) -> Void,
    dismissInput: @escaping () -> Void,
    contentContext: Any?,
    progress: Promise<Bool>?,
    completion: (() -> Void)?
) {
    let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?
    if case let .chat(_, _, maybeUpdatedPresentationData) = urlContext {
        updatedPresentationData = maybeUpdatedPresentationData
    } else {
        updatedPresentationData = nil
    }
    let presentationData = updatedPresentationData?.initial ?? context.sharedContext.currentPresentationData.with { $0 }
    switch resolvedUrl {
        case let .externalUrl(url):
            context.sharedContext.openExternalUrl(context: context, urlContext: urlContext, url: url, forceExternal: forceExternal, presentationData: context.sharedContext.currentPresentationData.with { $0 }, navigationController: navigationController, dismissInput: dismissInput)
        case let .urlAuth(url):
            requestMessageActionUrlAuth?(.url(url: url, inAppOrigin: nil))
            dismissInput()
            break
        case let .noPaidMessagesToken(peer, token):
            dismissInput()
            
            let progressSignal = Signal<Never, NoError> { subscriber in
                progress?.set(.single(true))
                return ActionDisposable {
                    Queue.mainQueue().async() {
                        progress?.set(.single(false))
                    }
                }
            }
            |> runOn(Queue.mainQueue())
            |> delay(0.1, queue: Queue.mainQueue())
            let progressDisposable = progressSignal.startStrict()
            
            let _ = (context.engine.peers.importNoPaidMessagesToken(peerId: peer.id, token: token)
            |> map(Optional.init)
            |> `catch` { error -> Signal<EnginePeer?, ImportNoPaidMessagesTokenError> in
                if case .invalidToken = error {
                    return .single(nil)
                }
                return .fail(error)
            }
            |> afterDisposed {
                Queue.mainQueue().async {
                    progressDisposable.dispose()
                }
            }
            |> deliverOnMainQueue).startStandalone(next: { updatedPeer in
                let enginePeer = updatedPeer ?? EnginePeer(peer)
                openPeer(enginePeer, .chat(textInputState: nil, subject: nil, peekData: nil))
                if updatedPeer == nil {
                    Queue.mainQueue().after(0.4, {
                        present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.QrStudio_NoPaidToken_Invalid, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return true }), nil)
                    })
                }
            }, error: { _ in
                openPeer(EnginePeer(peer), .chat(textInputState: nil, subject: nil, peekData: nil))
                present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.Login_UnknownError, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
            })
        case let .peer(peer, navigation):
            if let peer = peer {
                openPeer(EnginePeer(peer), defaultNavigationForPeerId(peer.id, navigation: navigation))
            } else {
                present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.Resolve_ErrorNotFound, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
            }
        case .inaccessiblePeer:
            present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.Conversation_ErrorInaccessibleMessage, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
        case let .botStart(peer, payload):
            openPeer(EnginePeer(peer), .withBotStartPayload(ChatControllerInitialBotStart(payload: payload, behavior: .interactive)))
        case let .groupBotStart(botPeerId, payload, adminRights, peerType):
            let defaultAdminRights = Promise<(group: TelegramChatAdminRights?, channel: TelegramChatAdminRights?)?>(nil)
            if adminRights == nil {
                defaultAdminRights.set(
                    context.engine.peers.fetchAndUpdateCachedPeerData(peerId: botPeerId)
                    |> mapToSignal { _ in
                        return context.engine.data.get(
                            TelegramEngine.EngineData.Item.Peer.BotGroupAdminRights(id: botPeerId),
                            TelegramEngine.EngineData.Item.Peer.BotChannelAdminRights(id: botPeerId)
                        ) |> map { groupRights, channelRights in
                            return (groupRights, channelRights)
                        }
                    }
                )
            }
            let isStartGroup: Bool
            switch peerType {
            case .group?:
                isStartGroup = true
            default:
                isStartGroup = false
            }
            let shouldForceStartGroupStartFlow = isStartGroup && !payload.isEmpty && adminRights == nil
            let shouldCheckExistingGroupAdmin = isStartGroup && !payload.isEmpty && adminRights != nil
        
            var filter: ChatListNodePeersFilter = [.onlyGroupsAndChannels, .onlyManageable, .excludeDisabled, .excludeRecent, .doNotSearchMessages]
            var title: String = presentationData.strings.Bot_AddToChat_Title
            switch peerType {
            case .group:
                filter.insert(.excludeChannels)
                title = presentationData.strings.Bot_AddToGroup_Title
            case .channel:
                filter.insert(.excludeGroups)
                title = presentationData.strings.Bot_AddToChannel_Title
            default:
                break
            }
            let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: filter, hasContactSelector: false, title: title, selectForumThreads: true))
            controller.peerSelected = { [weak controller] peer, _ in
                let peerId = peer.id
                
                let addMemberImpl = {
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    let strings = presentationData.strings
                    
                    var isGroup: Bool = false
                    var peerTitle: String = ""
                    if case let .legacyGroup(peer) = peer {
                        isGroup = true
                        peerTitle = peer.title
                    } else if case let .channel(peer) = peer {
                        if case .group = peer.info {
                            isGroup = true
                        }
                        peerTitle = peer.title
                    }
                    
                    let text = isGroup ? strings.Bot_AddToChat_Add_MemberAlertTextGroup(peerTitle).string : strings.Bot_AddToChat_Add_MemberAlertTextChannel(peerTitle).string
                    
                    let alertController = textAlertController(
                        context: context,
                        title: strings.Bot_AddToChat_Add_MemberAlertTitle,
                        text: text,
                        actions: [
                            TextAlertAction(type: .defaultAction, title: strings.Bot_AddToChat_Add_MemberAlertAdd, action: {
                                if payload.isEmpty {
                                    if peerId.namespace == Namespaces.Peer.CloudGroup {
                                        let _ = (context.engine.peers.addGroupMember(peerId: peerId, memberId: botPeerId)
                                        |> deliverOnMainQueue).startStandalone(completed: {
                                            controller?.dismiss()
                                        })
                                    } else {
                                        let _ = (context.engine.peers.addChannelMember(peerId: peerId, memberId: botPeerId)
                                        |> deliverOnMainQueue).startStandalone(completed: {
                                            controller?.dismiss()
                                        })
                                    }
                                } else {
                                    let _ = (context.engine.messages.requestStartBotInGroup(botPeerId: botPeerId, groupPeerId: peerId, payload: payload)
                                    |> deliverOnMainQueue).startStandalone(next: { result in
                                        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                                        |> deliverOnMainQueue).startStandalone(next: { peer in
                                            guard let peer = peer else {
                                                return
                                            }
                                            if let navigationController = navigationController {
                                                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
                                            }
                                            switch result {
                                            case let .channelParticipant(participant):
                                                context.peerChannelMemberCategoriesContextsManager.externallyAdded(peerId: peerId, participant: participant)
                                            case .none:
                                                break
                                            }
                                            controller?.dismiss()
                                        })
                                    }, error: { _ in
                                        
                                    })
                                }
                            }),
                            TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {})
                        ],
                        actionLayout: .vertical
                    )
                    present(alertController, nil)
                }
                let openAdminControllerImpl: (TelegramChatAdminRightsFlags?) -> Void = { initialAdminRights in
                    let adminController = channelAdminController(context: context, peerId: peerId, adminId: botPeerId, initialParticipant: nil, invite: true, initialAdminRights: initialAdminRights, updated: { _ in
                        if shouldCheckExistingGroupAdmin {
                            Queue.mainQueue().after(0.1) {
                                addMemberImpl()
                            }
                        } else {
                            controller?.dismiss()
                        }
                    }, upgradedToSupergroup: { _, _ in }, transferedOwnership: { _ in })
                    navigationController?.pushViewController(adminController)
                }
                let openAdminControllerWithResolvedRightsImpl: (Bool) -> Void = { isGroup in
                    if adminRights == nil {
                        let _ = (defaultAdminRights.get()
                        |> take(1)
                        |> deliverOnMainQueue).start(next: { defaultAdminRights in
                            let initialAdminRights = isGroup ? defaultAdminRights?.group?.rights : defaultAdminRights?.channel?.rights
                            openAdminControllerImpl(initialAdminRights)
                        })
                    } else {
                        openAdminControllerImpl(adminRights?.chatAdminRights)
                    }
                }
                
                if case let .channel(peer) = peer {
                    var isGroup = false
                    if case .group = peer.info {
                        isGroup = true
                    }
                    if shouldForceStartGroupStartFlow {
                        addMemberImpl()
                    } else if peer.flags.contains(.isCreator) || peer.adminRights?.rights.contains(.canAddAdmins) == true {
                        if shouldCheckExistingGroupAdmin && isGroup {
                            let _ = (context.engine.peers.fetchChannelParticipant(peerId: peerId, participantId: botPeerId)
                            |> deliverOnMainQueue).start(next: { participant in
                                let isBotAlreadyAdmin: Bool
                                if let participant = participant {
                                    switch participant {
                                    case .creator:
                                        isBotAlreadyAdmin = true
                                    case let .member(_, _, adminInfo, _, _, _):
                                        isBotAlreadyAdmin = adminInfo != nil
                                    }
                                } else {
                                    isBotAlreadyAdmin = false
                                }
                                if isBotAlreadyAdmin {
                                    addMemberImpl()
                                } else {
                                    openAdminControllerWithResolvedRightsImpl(isGroup)
                                }
                            })
                        } else {
                            openAdminControllerWithResolvedRightsImpl(isGroup)
                        }
                    } else {
                        addMemberImpl()
                    }
                } else if case let .legacyGroup(peer) = peer {
                    if shouldForceStartGroupStartFlow {
                        addMemberImpl()
                    } else if case .member = peer.role {
                        addMemberImpl()
                    } else if shouldCheckExistingGroupAdmin {
                        let _ = (context.engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId)
                        |> mapToSignal { _ in
                            context.engine.data.get(TelegramEngine.EngineData.Item.Peer.LegacyGroupParticipants(id: peerId))
                        }
                        |> deliverOnMainQueue).start(next: { participants in
                            let isBotAlreadyAdmin: Bool
                            if let participant = participants.knownValue?.first(where: { $0.peerId == botPeerId }) {
                                switch participant {
                                case .creator, .admin:
                                    isBotAlreadyAdmin = true
                                case .member:
                                    isBotAlreadyAdmin = false
                                }
                            } else {
                                isBotAlreadyAdmin = false
                            }
                            if isBotAlreadyAdmin {
                                addMemberImpl()
                            } else {
                                openAdminControllerWithResolvedRightsImpl(true)
                            }
                        })
                    } else {
                        openAdminControllerWithResolvedRightsImpl(true)
                    }
                }
            }
            dismissInput()
            navigationController?.pushViewController(controller)
        case let .gameStart(botPeerId, game):
            let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled, .doNotSearchMessages], hasContactSelector: false, title: presentationData.strings.ShareMenu_SelectChats, selectForumThreads: true))
            controller.peerSelected = { [weak controller] peer, threadId in
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let text: String
                if case .user = peer {
                    text = presentationData.strings.Target_ShareGameConfirmationPrivate(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string
                } else {
                    text = presentationData.strings.Target_ShareGameConfirmationGroup(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string
                }
                
                let alertController = textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.RequestPeer_SelectionConfirmationSend, action: {
                    controller?.inProgress = true
                    let _ = (context.engine.messages.sendBotGame(botPeerId: botPeerId, game: game, to: peer.id, threadId: threadId)
                    |> deliverOnMainQueue).startStandalone(error: { _ in
                        controller?.inProgress = false
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.Login_UnknownError, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
                    })
                    if let navigationController {
                        if let threadId {
                            let _ = context.sharedContext.navigateToForumThread(context: context, peerId: peer.id, threadId: threadId, messageId: nil, navigationController: navigationController, activateInput: nil, scrollToEndIfExists: true, keepStack: .always, animated: true).startStandalone()
                        } else {
                            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .always, useExisting: true, scrollToEndIfExists: true))
                        }
                    }
                    controller?.dismiss()
                }), TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                })])
                present(alertController, nil)
            }
            dismissInput()
            navigationController?.pushViewController(controller)
        case let .channelMessage(peer, messageId, timecode):
            openPeer(EnginePeer(peer), .chat(textInputState: nil, subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: timecode, setupReply: false), peekData: nil))
        case let .replyThreadMessage(replyThreadMessage, messageId):
            if replyThreadMessage.isMonoforumPost {
                // A monoforum sublist is keyed by a packed `PeerId`, so it has no root message id: `effectiveMessageId`
                // would clamp the thread id into `Int32` and `openMessageReplies` would then rediscover a thread from a
                // message that does not exist. The resolver already produced the thread, so navigate with it directly.
                if let navigationController = navigationController {
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .replyThread(replyThreadMessage), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), keepStack: .always))
                }
            } else if let navigationController = navigationController, let effectiveMessageId = replyThreadMessage.effectiveMessageId {
                // A link tapped in a message carries its inline progress; the thread fetch then shimmers the link
                // instead of covering the chat with a modal spinner.
                // The resolver already fetched a comment thread, so it is only preloaded; a forum topic's resolved thread
                // carries no read state and is opened as before.
                let _ = ChatControllerImpl.openMessageReplies(context: context, navigationController: navigationController, present: { c, a in
                    present(c, a)
                }, messageId: effectiveMessageId, isChannelPost: replyThreadMessage.isChannelPost, atMessage: messageId, displayModalProgress: true, progress: progress, resolvedThread: replyThreadMessage.isForumPost ? nil : replyThreadMessage).startStandalone()
            }
        case let .replyThread(messageId):
            if let navigationController = navigationController {
                let progressDisposable = progress.flatMap(startInlineLinkProgress)
                let _ = (context.sharedContext.navigateToForumThread(context: context, peerId: messageId.peerId, threadId: Int64(messageId.id), messageId: nil, navigationController: navigationController, activateInput: nil, scrollToEndIfExists: false, keepStack: .always, animated: true)
                |> afterDisposed {
                    Queue.mainQueue().async {
                        progressDisposable?.dispose()
                    }
                }).startStandalone()
            }
        case let .stickerPack(name, _):
            dismissInput()

            let controller = StickerPackScreen(
                context: context,
                updatedPresentationData: updatedPresentationData,
                mainStickerPack: .name(name),
                stickerPacks: [.name(name)],
                ignoreCache: forceUpdate,
                parentNavigationController: navigationController,
                sendSticker: sendSticker,
                sendEmoji: sendEmoji,
                actionPerformed: { actions in
                if actions.count > 1, let first = actions.first {
                    if case .add = first.2 {
                        present(UndoOverlayController(presentationData: presentationData, content: .stickersModified(title: presentationData.strings.EmojiPackActionInfo_AddedTitle, text: presentationData.strings.EmojiPackActionInfo_MultipleAddedText(Int32(actions.count)), undo: false, info: first.0, topItem: first.1.first, context: context), elevatedLayout: true, animateInAsReplacement: false, action: { _ in
                            return true
                        }), nil)
                    }
                } else if let (info, items, action) = actions.first {
                    let isEmoji = info.id.namespace == Namespaces.ItemCollection.CloudEmojiPacks
                    
                    switch action {
                    case .add:
                        present(UndoOverlayController(presentationData: presentationData, content: .stickersModified(title: isEmoji ? presentationData.strings.EmojiPackActionInfo_AddedTitle : presentationData.strings.StickerPackActionInfo_AddedTitle, text: isEmoji ? presentationData.strings.EmojiPackActionInfo_AddedText(info.title).string : presentationData.strings.StickerPackActionInfo_AddedText(info.title).string, undo: false, info: info, topItem: items.first, context: context), elevatedLayout: false, animateInAsReplacement: false, action: { _ in
                            return true
                        }), nil)
                    case let .remove(positionInList):
                        present(UndoOverlayController(presentationData: presentationData, content: .stickersModified(title: isEmoji ? presentationData.strings.EmojiPackActionInfo_RemovedTitle : presentationData.strings.StickerPackActionInfo_RemovedTitle, text: isEmoji ? presentationData.strings.EmojiPackActionInfo_RemovedText(info.title).string : presentationData.strings.StickerPackActionInfo_RemovedText(info.title).string, undo: true, info: info, topItem: items.first, context: context), elevatedLayout: false, animateInAsReplacement: false, action: { action in
                            if case .undo = action {
                                let _ = context.engine.stickers.addStickerPackInteractively(info: info, items: items, positionInList: positionInList).startStandalone()
                            }
                            return true
                        }), nil)
                    }
                }
            })
                present(controller, nil)
        case let .instantView(webPage, anchor):
            let sourceLocation = InstantPageSourceLocation(userLocation: .other, peerType: .channel)
            let browserController = context.sharedContext.makeInstantPageController(context: context, webPage: webPage, anchor: anchor, sourceLocation: sourceLocation)
            navigationController?.pushViewController(browserController)
        case let .join(link):
            dismissInput()
        
            if let progress {
                let progressSignal = Signal<Never, NoError> { subscriber in
                    progress.set(.single(true))
                    return ActionDisposable {
                        Queue.mainQueue().async() {
                            progress.set(.single(false))
                        }
                    }
                }
                |> runOn(Queue.mainQueue())
                |> delay(0.1, queue: Queue.mainQueue())
                let progressDisposable = progressSignal.startStrict()
                
                var signal = context.engine.peers.joinLinkInformation(link)
                signal = signal
                |> afterDisposed {
                    Queue.mainQueue().async {
                        progressDisposable.dispose()
                    }
                }
            
                let _ = (signal
                |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] resolvedState in
                    switch resolvedState {
                    case let .alreadyJoined(peer):
                        openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: nil))
                    case let .peek(peer, deadline):
                        openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: ChatPeekTimeout(deadline: deadline, linkData: link)))
                    case let .invite(invite):
                        if let subscriptionPricing = invite.subscriptionPricing, let subscriptionFormId = invite.subscriptionFormId, let starsContext = context.starsContext {
                            let inputData = Promise<BotCheckoutController.InputData?>()
                            var photo: [TelegramMediaImageRepresentation] = []
                            if let photoRepresentation = invite.photoRepresentation {
                                photo.append(photoRepresentation)
                            }
                            let channel = TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(0)), accessHash: .genericPublic(0), title: invite.title, username: nil, photo: photo, creationDate: 0, version: 0, participationStatus: .left, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: invite.nameColor, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
                            let invoice = TelegramMediaInvoice(title: "", description: "", photo: nil, receiptMessageId: nil, currency: "XTR", totalAmount: subscriptionPricing.amount.value, startParam: "", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: 0)
                            
                            inputData.set(.single(BotCheckoutController.InputData(
                                form: BotPaymentForm(
                                    id: subscriptionFormId,
                                    canSaveCredentials: false,
                                    passwordMissing: false,
                                    invoice: BotPaymentInvoice(isTest: false, requestedFields: [], currency: "XTR", prices: [BotPaymentPrice(label: "", amount: subscriptionPricing.amount.value)], tip: nil, termsInfo: nil, subscriptionPeriod: subscriptionPricing.period),
                                    paymentBotId: channel.id,
                                    providerId: nil,
                                    url: nil,
                                    nativeProvider: nil,
                                    savedInfo: nil,
                                    savedCredentials: [],
                                    additionalPaymentMethods: []
                                ),
                                validatedFormInfo: nil,
                                botPeer: EnginePeer(channel)
                            )))
                            
                            let starsInputData = combineLatest(
                                inputData.get(),
                                starsContext.state
                            )
                            |> map { data, state -> (StarsContext.State, BotPaymentForm, EnginePeer?, EnginePeer?)? in
                                if let data, let state {
                                    return (state, data.form, data.botPeer, nil)
                                } else {
                                    return nil
                                }
                            }
                            let _ = (starsInputData |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue).start(next: { _ in
                                let controller = context.sharedContext.makeStarsSubscriptionTransferScreen(context: context, starsContext: starsContext, invoice: invoice, link: link, inputData: starsInputData, navigateToPeer: { peer in
                                    openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: nil))
                                })
                                navigationController?.pushViewController(controller)
                            })
                        } else {
                            let joinLinkPreviewController = JoinLinkPreviewController(context: context, link: link, navigateToPeer: { peer, peekData in
                                openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: peekData))
                            }, parentNavigationController: navigationController, resolvedState: resolvedState)
                            if joinLinkPreviewController.navigationPresentation == .flatModal {
                                navigationController?.pushViewController(joinLinkPreviewController)
                            } else {
                                present(joinLinkPreviewController, nil)
                            }
                        }
                    default:
                        let joinLinkPreviewController = JoinLinkPreviewController(context: context, link: link, navigateToPeer: { peer, peekData in
                            openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: peekData))
                        }, parentNavigationController: navigationController, resolvedState: resolvedState)
                        if joinLinkPreviewController.navigationPresentation == .flatModal {
                            navigationController?.pushViewController(joinLinkPreviewController)
                        } else {
                            present(joinLinkPreviewController, nil)
                        }
                    }
                })
            } else {
                let joinLinkPreviewController = JoinLinkPreviewController(context: context, link: link, navigateToPeer: { peer, peekData in
                    openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: peekData))
                }, parentNavigationController: navigationController, resolvedState: nil)
                if joinLinkPreviewController.navigationPresentation == .flatModal {
                    navigationController?.pushViewController(joinLinkPreviewController)
                } else {
                    present(joinLinkPreviewController, nil)
                }
            }
        case let .joinCall(link):
            dismissInput()
        
            let progressSignal = Signal<Never, NoError> { subscriber in
                progress?.set(.single(true))
                return ActionDisposable {
                    Queue.mainQueue().async() {
                        progress?.set(.single(false))
                    }
                }
            }
            |> runOn(Queue.mainQueue())
            |> delay(0.1, queue: Queue.mainQueue())
            let progressDisposable = progressSignal.startStrict()
            
            var signal = context.engine.peers.joinCallLinkInformation(link)
            signal = signal
            |> afterDisposed {
                Queue.mainQueue().async {
                    progressDisposable.dispose()
                }
            }
        
            let _ = (signal
            |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] resolvedCallLink in
                let _ = (context.engine.calls.getGroupCallPersistentSettings(callId: resolvedCallLink.id)
                |> deliverOnMainQueue).startStandalone(next: { value in
                    let value: PresentationGroupCallPersistentSettings = value?.get(PresentationGroupCallPersistentSettings.self) ?? PresentationGroupCallPersistentSettings.default
                    
                    if let currentGroupCallController = context.sharedContext.currentGroupCallController as? VoiceChatController, case let .group(groupCall) = currentGroupCallController.call, let currentCallId = groupCall.callId, currentCallId == resolvedCallLink.id {
                        context.sharedContext.navigateToCurrentCall()
                        return
                    }
                    
                    navigationController?.pushViewController(context.sharedContext.makeJoinSubjectScreen(context: context, mode: JoinSubjectScreenMode.groupCall(JoinSubjectScreenMode.GroupCall(
                        id: resolvedCallLink.id,
                        accessHash: resolvedCallLink.accessHash,
                        slug: link,
                        inviter: resolvedCallLink.inviter,
                        members: resolvedCallLink.members,
                        totalMemberCount: resolvedCallLink.totalMemberCount,
                        info: resolvedCallLink,
                        enableMicrophoneByDefault: value.isMicrophoneEnabledByDefault
                    ))))
                })
            }, error: { _ in
                var elevatedLayout = true
                if case .chat = urlContext {
                    elevatedLayout = false
                }
                present(UndoOverlayController(presentationData: presentationData, content: .linkRevoked(text: presentationData.strings.Chat_ToastCallLinkExpired_Text), elevatedLayout: elevatedLayout, animateInAsReplacement: false, action: { _ in
                    return true
                }), nil)
            })
        case let .localization(identifier):
            dismissInput()
            presentLanguageLinkPreview(context: context, identifier: identifier, present: { controller in
                present(controller, nil)
            })
        case let .proxy(host, port, username, password, secret):
            let server: ProxyServerSettings
            if let secret = secret {
                server = ProxyServerSettings(host: host, port: abs(port), connection: .mtp(secret: secret))
            } else {
                server = ProxyServerSettings(host: host, port: abs(port), connection: .socks5(username: username, password: password))
            }

            dismissInput()
        
            let controller = ProxyServerPreviewScreen(context: context, server: server)
            navigationController?.pushViewController(controller)
        case let .webProxy(host, path, secret):
            let server = ProxyServerSettings(host: host, port: 443, connection: .web(secret: secret, path: path))

            dismissInput()

            let controller = ProxyServerPreviewScreen(context: context, server: server)
            navigationController?.pushViewController(controller)
        case let .confirmationCode(code):
            if let topController = navigationController?.topViewController as? AuthorizationSequenceCodeEntryController {
                topController.applyConfirmationCode(code)
            } else if let topController = navigationController?.topViewController as? ChangePhoneNumberCodeController {
                topController.applyCode(code)
            } else {
                var found = false
                navigationController?.currentWindow?.forEachController({ controller in
                    if let controller = controller as? SecureIdPlaintextFormController {
                        controller.applyPhoneCode(code)
                        found = true
                    }
                })
                if !found {
                    present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.AuthCode_Alert(formattedConfirmationCode(code)).string, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
                }
            }
        case let .cancelAccountReset(phone, hash):
            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
            present(controller, nil)
            let _ = (context.engine.auth.requestCancelAccountResetData(hash: hash)
            |> deliverOnMainQueue).startStandalone(next: { [weak controller] data in
                controller?.dismiss()
                present(confirmPhoneNumberCodeController(context: context, phoneNumber: phone, codeData: data), ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
            }, error: { [weak controller] error in
                controller?.dismiss()
                
                let text: String
                switch error {
                    case .limitExceeded:
                        text = presentationData.strings.Login_CodeFloodError
                    case .generic:
                        text = presentationData.strings.Login_UnknownError
                }
                present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
            })
            dismissInput()
        case let .share(url, text, to):
            let continueWithPeer: (EnginePeer.Id, Int64?) -> Void = { [navigationController] peerId, threadId in
                let textInputState: ChatTextInputState?
                if let text = text, !text.isEmpty {
                    if let url = url, !url.isEmpty {
                        let urlString = NSMutableAttributedString(string: "\(url)\n")
                        let textString = NSAttributedString(string: "\(text)")
                        let selectionRange: Range<Int> = urlString.length ..< (urlString.length + textString.length)
                        urlString.append(textString)
                        textInputState = ChatTextInputState(inputText: urlString, selectionRange: selectionRange)
                    } else {
                        textInputState = ChatTextInputState(inputText: NSAttributedString(string: "\(text)"))
                    }
                } else if let url = url, !url.isEmpty {
                    textInputState = ChatTextInputState(inputText: NSAttributedString(string: "\(url)"))
                } else {
                    textInputState = nil
                }
                
                let updateControllers = { [weak navigationController] in
                    guard let navigationController else {
                        return
                    }
                    let chatController: Signal<ChatController, NoError>
                    if let threadId {
                        chatController = chatControllerForForumThreadImpl(context: context, peerId: peerId, threadId: threadId, initialTextInputState: textInputState)
                    } else {
                        chatController = .single(ChatControllerImpl(context: context, chatLocation: .peer(id: peerId), initialTextInputState: textInputState))
                    }

                    let _ = (chatController
                    |> deliverOnMainQueue).start(next: { [weak navigationController] chatController in
                        guard let navigationController else {
                            return
                        }
                        var controllers = navigationController.viewControllers.filter { controller in
                            if controller is PeerSelectionController {
                                return false
                            }
                            return true
                        }
                        controllers.append(chatController)
                        navigationController.setViewControllers(controllers, animated: true)
                    })
                }

                updateControllers()
            }
            
            if let to = to {
                if to.hasPrefix("@") {
                    let _ = (context.engine.peers.resolvePeerByName(name: String(to[to.index(to.startIndex, offsetBy: 1)...]), referrer: nil)
                    |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                        guard case let .result(result) = result else {
                            return .complete()
                        }
                        return .single(result)
                    }
                    |> deliverOnMainQueue).startStandalone(next: { peer in
                        if let peer = peer {
                            context.sharedContext.applicationBindings.dismissNativeController()
                            continueWithPeer(peer.id, nil)
                        }
                    })
                } else {
                    let _ = (context.engine.peers.resolvePeerByPhone(phone: to)
                    |> deliverOnMainQueue).startStandalone(next: { peer in
                        if let peer = peer {
                            context.sharedContext.applicationBindings.dismissNativeController()
                            continueWithPeer(peer.id, nil)
                        }
                    })
                    /*let query = to.trimmingCharacters(in: CharacterSet(charactersIn: "0123456789").inverted)
                    let _ = (context.account.postbox.searchContacts(query: query)
                    |> deliverOnMainQueue).startStandalone(next: { (peers, _) in
                        for case let peer as TelegramUser in peers {
                            if peer.phone == query {
                                context.sharedContext.applicationBindings.dismissNativeController()
                                continueWithPeer(peer.id)
                                break
                            }
                        }
                    })*/
                }
            } else {
                if let url = url, !url.isEmpty {
                    let shareController = context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(subject: .url(url), presetText: text, externalShare: false, actionCompleted: {
                        present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), nil)
                    }))
                    present(shareController, nil)
                    context.sharedContext.applicationBindings.dismissNativeController()
                } else {
                    let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled], hasFilters: true, selectForumThreads: true))
                    controller.peerSelected = { peer, threadId in
                        continueWithPeer(peer.id, threadId)
                    }
                    context.sharedContext.applicationBindings.dismissNativeController()
                    navigationController?.pushViewController(controller)
                }
            }
        case let .wallpaper(parameter):
            var controller: ViewController?
            
            let signal: Signal<TelegramWallpaper, GetWallpaperError>
            var options: WallpaperPresentationOptions?
            var colors: [UInt32] = []
            var intensity: Int32?
            var rotation: Int32?
            switch parameter {
                case let .slug(slug, wallpaperOptions, colorsValue, intensityValue, rotationValue):
                    signal = getWallpaper(network: context.account.network, slug: slug)
                    options = wallpaperOptions
                    colors = colorsValue
                    intensity = intensityValue
                    rotation = rotationValue
                    controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                    present(controller!, nil)
                case let .color(color):
                    signal = .single(.color(color.argb))
                case let .gradient(colors, rotation):
                    signal = .single(.gradient(TelegramWallpaper.Gradient(id: nil, colors: colors, settings: WallpaperSettings(rotation: rotation))))
            }
            
            let _ = (signal
            |> deliverOnMainQueue).startStandalone(next: { [weak controller] wallpaper in
                controller?.dismiss()
                let galleryController = WallpaperGalleryController(context: context, source: .wallpaper(wallpaper, options, colors, intensity, rotation, nil))
                navigationController?.pushViewController(galleryController)
            }, error: { [weak controller] error in
                controller?.dismiss()
            })
            dismissInput()
        case let .theme(slug):
            let signal = getTheme(account: context.account, slug: slug)
            |> mapToSignal { themeInfo -> Signal<(Data?, TelegramThemeSettings?, TelegramTheme), GetThemeError> in
                return Signal<(Data?, TelegramThemeSettings?, TelegramTheme), GetThemeError> { subscriber in
                    let disposables = DisposableSet()
                    if let settings = themeInfo.settings?.first {
                        subscriber.putNext((nil, settings, themeInfo))
                        subscriber.putCompletion()
                    } else if let resource = themeInfo.file?.resource {
                        disposables.add(context.engine.resources.fetch(reference: .standalone(resource: resource), userLocation: .other, userContentType: .other).start())
                        
                        let maybeFetched = context.sharedContext.accountManager.resources.data(resource: EngineMediaResource(resource))
                        |> mapToSignal { maybeData -> Signal<Data?, NoError> in
                            if maybeData.isComplete {
                                let loadedData = try? Data(contentsOf: URL(fileURLWithPath: maybeData.path), options: [])
                                return .single(loadedData)
                            } else {
                                return context.engine.resources.data(resource: EngineMediaResource(resource))
                                |> map { next -> Data? in
                                    if next.availableSize > 0, let data = try? Data(contentsOf: URL(fileURLWithPath: next.path), options: []) {
                                        context.sharedContext.accountManager.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data)
                                        return data
                                    } else {
                                        return nil
                                    }
                                }
                            }
                        }
                   
                        disposables.add(maybeFetched.start(next: { data in
                            if let data = data {
                                subscriber.putNext((data, nil, themeInfo))
                                subscriber.putCompletion()
                            }
                        }))
                    } else {
                        subscriber.putError(.unsupported)
                    }
                    
                    return disposables
                }
            }
            
            var cancelImpl: (() -> Void)?
            let progressSignal = Signal<Never, NoError> { subscriber in
                let controller = OverlayStatusController(theme: presentationData.theme,  type: .loading(cancelled: {
                    cancelImpl?()
                }))
                present(controller, nil)
                return ActionDisposable { [weak controller] in
                    Queue.mainQueue().async() {
                        controller?.dismiss()
                    }
                }
            }
            |> runOn(Queue.mainQueue())
            |> delay(0.35, queue: Queue.mainQueue())
            
            let disposable = MetaDisposable()
            let progressDisposable = progressSignal.start()
            cancelImpl = {
                disposable.set(nil)
            }
            disposable.set((signal
            |> afterDisposed {
                Queue.mainQueue().async {
                    progressDisposable.dispose()
                }
            }
            |> deliverOnMainQueue).start(next: { dataAndTheme in
                if let data = dataAndTheme.0 {
                    if let theme = makePresentationTheme(data: data) {
                        let previewController = ThemePreviewController(context: context, previewTheme: theme, source: .theme(dataAndTheme.2))
                        navigationController?.pushViewController(previewController)
                    }
                } else if let settings = dataAndTheme.1 {
                    if let theme = makePresentationTheme(mediaBox: context.sharedContext.accountManager.mediaBox, themeReference: .builtin(PresentationBuiltinThemeReference(baseTheme: settings.baseTheme)), accentColor: UIColor(argb: settings.accentColor), backgroundColors: [], bubbleColors: settings.messageColors, wallpaper: settings.wallpaper) {
                        let previewController = ThemePreviewController(context: context, previewTheme: theme, source: .theme(dataAndTheme.2))
                        navigationController?.pushViewController(previewController)
                    }
                }
            }, error: { error in
                let errorText: String
                switch error {
                    case .generic, .slugInvalid:
                        errorText = presentationData.strings.Theme_ErrorNotFound
                    case .unsupported:
                        errorText = presentationData.strings.Theme_Unsupported
                }
                present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: errorText, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
            }))
            dismissInput()
        case let .contacts(section):
            if case .new = section {
                context.sharedContext.openAddContact(
                    context: context,
                    peer: nil,
                    firstName: "",
                    lastName: "",
                    phoneNumber: "",
                    label: "",
                    present: { c, a in
                        present(c, a)
                    },
                    pushController: { [weak navigationController] c in
                        navigationController?.pushViewController(c)
                    },
                    completed: {}
                )
            } else if case .invite = section {
                let _ = (DeviceAccess.authorizationStatus(subject: .contacts)
                |> take(1)
                |> deliverOnMainQueue).start(next: { value in
                    switch value {
                    case .allowed:
                        let controller = InviteContactsController(context: context)
                        navigationController?.pushViewController(controller)
                    default:
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        present(AlertScreen(title: presentationData.strings.AccessDenied_Title, text: presentationData.strings.Contacts_AccessDeniedError, actions: [
                            AlertScreen.Action(title: presentationData.strings.Common_NotNow),
                            AlertScreen.Action(title: presentationData.strings.AccessDenied_Settings, type: .default, action: {
                                context.sharedContext.applicationBindings.openSettings()
                            })
                        ], updatedPresentationData: updatedPresentationData ?? (initial: presentationData, signal: context.sharedContext.presentationData)), nil)
                    }
                })
            } else {
                if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface {
                    rootController.popToRoot(animated: true)
                    rootController.openContacts()
                    
                    switch section {
                    case .search:
                        Queue.mainQueue().after(0.1) {
                            rootController.getContactsController()?.tabBarActivateSearch()
                        }
                    case .sort:
                        Queue.mainQueue().after(0.1) {
                            if let contactsController = rootController.getContactsController() as? ContactsController {
                                contactsController.sortPressed()
                            }
                        }
                    case .manage:
                        presentContactAccessPicker(context: context)
                    default:
                        break
                    }
                }
            }
        case let .chats(section):
            if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootController {
                rootController.popToRoot(animated: true)
                rootController.openChats()
                Queue.mainQueue().after(0.1) {
                    switch section {
                    case .search:
                        rootController.getChatsController()?.tabBarActivateSearch()
                    case .edit:
                        if let chatsController = rootController.getChatsController() as? ChatListController {
                            chatsController.activateEdit()
                        }
                    case .emojiStatus:
                        if let chatsController = rootController.getChatsController() as? ChatListController {
                            chatsController.openEmojiStatusSetup()
                        }
                    default:
                        break
                    }
                }
            }
        case let .compose(section):
            switch section {
            case .contact:
                context.sharedContext.openAddContact(
                    context: context,
                    peer: nil,
                    firstName: "",
                    lastName: "",
                    phoneNumber: "",
                    label: "",
                    present: { c, a in
                        present(c, a)
                    },
                    pushController: { [weak navigationController] c in
                        navigationController?.pushViewController(c)
                    },
                    completed: {}
                )
            case .group:
                let controller = context.sharedContext.makeContactMultiselectionController(ContactMultiselectionControllerParams(context: context, mode: .groupCreation(isCall: false), onlyWriteable: true))
                navigationController?.pushViewController(controller)
                let _ = (controller.result
                |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] result in
                    var peerIds: [ContactListPeerId] = []
                    if case let .result(peerIdsValue, _) = result {
                        peerIds = peerIdsValue
                    }
                    let createGroup = context.sharedContext.makeCreateGroupController(context: context, peerIds: peerIds.compactMap({ peerId in
                        if case let .peer(peerId) = peerId {
                            return peerId
                        } else {
                            return nil
                        }
                    }), initialTitle: nil, mode: .generic, completion: nil)
                    navigationController?.pushViewController(createGroup)
                })
        case .channel:
            let controller = createChannelController(context: context)
            navigationController?.pushViewController(controller)
        default:
            if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootController {
                rootController.popToRoot(animated: true)
                rootController.openRootCompose()
            }
        }
        case let .postStory(section):
            let mode: StoryCameraMode
            switch section {
            case .video:
                mode = .video
            case .live:
                mode = .live
            default:
                mode = .photo
            }
            if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface {
                rootController.popToRoot(animated: true)
                let coordinator = rootController.openStoryCamera(mode: mode, customTarget: nil, resumeLiveStream: false, transitionIn: nil, transitionedIn: {}, transitionOut: { _, _ in return nil })
                coordinator?.animateIn()
            }
        case let .settings(section):
            dismissInput()
            switch section {
            case let .path(path):
                if let navigationController {
                    if path.isEmpty {
                        if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootController {
                            rootController.openSettings(edit: false)
                        }
                        return
                    }
                    handleSettingsPathUrl(context: context, path: path, navigationController: navigationController)
                }
            case let .legacy(legacySection):
                switch legacySection {
                case .theme:
                    if let navigationController {
                        let controller = themeSettingsController(context: context)
                        controller.navigationPresentation = .modal
                        
                        var controllers = navigationController.viewControllers
                        controllers = controllers.filter { !($0 is ThemeSettingsController) }
                        controllers.append(controller)
                        
                        navigationController.setViewControllers(controllers, animated: true)
                    }
                case .devices:
                    if let navigationController {
                        let activeSessions = deferred { () -> Signal<(ActiveSessionsContext, Int, WebSessionsContext), NoError> in
                            let activeSessionsContext = context.engine.privacy.activeSessions()
                            let webSessionsContext = context.engine.privacy.webSessions()
                            let otherSessionCount = activeSessionsContext.state
                            |> map { state -> Int in
                                return state.sessions.filter({ !$0.isCurrent }).count
                            }
                            |> distinctUntilChanged
                            
                            return otherSessionCount
                            |> map { value in
                                return (activeSessionsContext, value, webSessionsContext)
                            }
                        }
                        
                        let _ = (activeSessions
                        |> take(1)
                        |> deliverOnMainQueue).start(next: { activeSessionsContext, count, webSessionsContext in
                            let controller = recentSessionsController(context: context, activeSessionsContext: activeSessionsContext, webSessionsContext: webSessionsContext, websitesOnly: false)
                            controller.navigationPresentation = .modal
                            
                            var controllers = navigationController.viewControllers
                            controllers = controllers.filter { !($0 is RecentSessionsController) }
                            controllers.append(controller)
                            
                            navigationController.setViewControllers(controllers, animated: true)
                        })
                    }
                case .autoremoveMessages:
                    let _ = (context.engine.privacy.requestAccountPrivacySettings()
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { settings in
                        navigationController?.pushViewController(globalAutoremoveScreen(context: context, initialValue: settings.messageAutoremoveTimeout ?? 0, updated: { _ in }), animated: true)
                    })
                case .enableLog:
                    if let navigationController = navigationController {
                        let _ = updateLoggingSettings(accountManager: context.sharedContext.accountManager, {
                            $0.withUpdatedLogToFile(true)
                        }).start()
                        
                        if let controller = context.sharedContext.makeDebugSettingsController(context: context) {
                            var controllers = navigationController.viewControllers
                            controllers.append(controller)
                            
                            navigationController.setViewControllers(controllers, animated: true)
                        }
                    }
                case .phonePrivacy:
                    let privacySignal = context.engine.privacy.requestAccountPrivacySettings()
                    let _ = (privacySignal
                    |> deliverOnMainQueue).start(next: { info in
                        let current: SelectivePrivacySettings = info.phoneNumber
                        if let navigationController = navigationController {
                            let controller = selectivePrivacySettingsController(context: context, kind: .phoneNumber, current: current, phoneDiscoveryEnabled: info.phoneDiscoveryEnabled, updated: { _, _, _, _ in
                            })
                            controller.navigationPresentation = .modal
                            navigationController.pushViewController(controller)
                        }
                    })
                case .loginEmail:
                    if let navigationController {
                        let controller = loginEmailSetupController(context: context, blocking: false, emailPattern: nil, navigationController: navigationController, completion: {}, dismiss: {})
                        navigationController.pushViewController(controller)
                    }
                }
            }
        case let .premiumOffer(reference):
            dismissInput()
            let controller = context.sharedContext.makePremiumIntroController(context: context, source: .deeplink(reference), forceDark: false, dismissed: nil)
            if let navigationController = navigationController {
                navigationController.pushViewController(controller, animated: true)
            }
        case let .premiumMultiGift(reference):
            dismissInput()
            let controller = context.sharedContext.makePremiumGiftController(context: context, source: .deeplink(reference), completion: nil)
            if let navigationController = navigationController {
                navigationController.pushViewController(controller, animated: true)
            }
        case let .starsTopup(amount, purpose):
            dismissInput()
            if let starsContext = context.starsContext {
                let proceed = {
                    let controller = context.sharedContext.makeStarsPurchaseScreen(context: context, starsContext: starsContext, options: [], purpose: amount.flatMap { .topUp(requiredStars: $0, purpose: purpose) } ?? .generic, targetPeerId: nil, customTheme: nil, completion: { _ in })
                    if let navigationController = navigationController {
                        navigationController.pushViewController(controller, animated: true)
                    }
                }
                if let amount, let currentState = starsContext.currentState, currentState.balance >= StarsAmount(value: amount, nanos: 0) {
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    let controller = UndoOverlayController(
                        presentationData: presentationData,
                        content: .universal(
                            animation: "StarsBuy",
                            scale: 0.066,
                            colors: [:],
                            title: nil,
                            text: presentationData.strings.Stars_Purchase_EnoughStars,
                            customUndoText: presentationData.strings.Stars_Purchase_BuyAnyway,
                            timeout: nil
                        ),
                        elevatedLayout: true,
                        action: { action in
                            if case .undo = action {
                                proceed()
                            }
                            return true
                        })
                    present(controller, nil)
                } else {
                    proceed()
                }
            }
        case .stars:
            dismissInput()
            if let starsContext = context.starsContext {
                let controller = context.sharedContext.makeStarsTransactionsScreen(context: context, starsContext: starsContext)
                controller.navigationPresentation = .modal
                if let navigationController {
                    navigationController.pushViewController(controller, animated: true)
                }
            }
        case let .sendGrams(transfer, tonConnectUrl):
            guard WalletConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).isAvailable else {
                present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.Wallet_Unavailable, timeout: nil, customUndoText: nil), action: { _ in return false }), nil)
                return
            }
            if let tonConnectUrl {
                dismissInput()
                openWalletTonConnect(context: context) { $0.processTonConnectUrl(tonConnectUrl) }
                return
            }
            guard let walletContext = context.walletContext, let navigationController else {
                return
            }
            dismissInput()
            if let transfer {
                let controller: WalletSendScreen
                switch transfer.recipient {
                case let .peer(peer, resolvedAddress):
                    controller = WalletSendScreen(
                        context: context,
                        peer: peer,
                        walletContext: walletContext,
                        resolvedAddress: resolvedAddress,
                        initialAmountNanograms: transfer.amountNanograms,
                        completed: { [weak navigationController] in
                            guard let navigationController else {
                                return
                            }
                            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .default, useExisting: true, completion: { chatController in
                                chatController.scrollToEndOfHistory()
                            }, forceOpenChat: true))
                        }
                    )
                case let .address(address):
                    controller = WalletSendScreen(
                        context: context,
                        walletContext: walletContext,
                        address: address,
                        initialAmountNanograms: transfer.amountNanograms
                    )
                }
                controller.navigationPresentation = .modal
                navigationController.pushViewController(controller, animated: true)
            } else {
                navigationController.pushViewController(context.sharedContext.makeWalletScreen(context: context), animated: true)
            }
        case .walletStaking:
            guard WalletConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).isAvailable else {
                present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.Wallet_Unavailable, timeout: nil, customUndoText: nil), action: { _ in return false }), nil)
                return
            }
            guard context.walletContext != nil, let navigationController else {
                return
            }
            dismissInput()
            navigationController.pushViewController(context.sharedContext.makeWalletScreen(context: context, subject: .staking), animated: true)
        case .ton:
            dismissInput()
            if let tonContext = context.tonContext {
                let controller = context.sharedContext.makeStarsTransactionsScreen(context: context, starsContext: tonContext)
                controller.navigationPresentation = .modal
                if let navigationController {
                    navigationController.pushViewController(controller, animated: true)
                }
            }
        case let .joinVoiceChat(peerId, invite):
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> deliverOnMainQueue).start(next: { peer in
                guard let peer = peer else {
                    return
                }
                dismissInput()
                if let navigationController = navigationController {
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), completion: { chatController in
                        guard let chatController = chatController as? ChatControllerImpl else {
                            return
                        }
                        navigationController.currentWindow?.present(VoiceChatJoinScreen(context: context, peerId: peerId, invite: invite, join: { [weak chatController] call in
                            chatController?.joinGroupCall(peerId: peerId, invite: invite, activeCall: EngineGroupCallDescription(call))
                        }), on: .root, blockInteraction: false, completion: {})
                    }))
                }
            })
        case .importStickers:
            dismissInput()
            if let navigationController = navigationController, let data = UIPasteboard.general.data(forPasteboardType: "org.telegram.third-party.stickerset"), let stickerPack = ImportStickerPack(data: data), !stickerPack.stickers.isEmpty {
                for controller in navigationController.overlayControllers {
                    if controller is ImportStickerPackController {
                        controller.dismiss()
                    }
                }
                let controller = ImportStickerPackController(context: context, stickerPack: stickerPack, parentNavigationController: navigationController)
                Queue.mainQueue().after(0.3) {
                    present(controller, nil)
                }
            }
        case let .shareStory(sessionId):
            dismissInput()
        
            let rootPath = context.sharedContext.applicationBindings.containerPath + "/telegram-data"
            let storiesPath = rootPath + "/share/stories/\(sessionId)"
        
            var filePaths: [String] = []
            do {
                let directoryContents = try FileManager.default.contentsOfDirectory(atPath: storiesPath)
                
                for item in directoryContents {
                    let fullPath = storiesPath + "/" + item
                    
                    var isDirectory: ObjCBool = false
                    if FileManager.default.fileExists(atPath: fullPath, isDirectory: &isDirectory) && !isDirectory.boolValue {
                        filePaths.append(fullPath)
                    }
                }
                filePaths.sort { lhs, rhs in
                    let lhsName = ((lhs as NSString).lastPathComponent as NSString).deletingPathExtension
                    let rhsName = ((rhs as NSString).lastPathComponent as NSString).deletingPathExtension
                    if let lhsValue = Int(lhsName), let rhsValue = Int(rhsName) {
                        return lhsValue < rhsValue
                    }
                    return lhsName < rhsName
                }
            } catch {
            }
        
            func subject(for path: String) -> MediaEditorScreenImpl.Subject? {
                if path.hasSuffix(".jpg") {
                    if let image = UIImage(contentsOfFile: path)?.fixedOrientation() {
                        return .image(image: image, dimensions: PixelDimensions(image.size), additionalImage: nil, additionalImagePosition: .topLeft, fromCamera: false)
                    }
                } else {
                    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
                    var dimensions = PixelDimensions(width: 1080, height: 1920)
                    if let videoTrack = asset.tracks(withMediaType: .video).first {
                        dimensions = PixelDimensions(videoTrack.naturalSize)
                    }
                    return .video(videoPath: path, thumbnail: nil, mirror: false, additionalVideoPath: nil, additionalThumbnail: nil, dimensions: dimensions, duration: asset.duration.seconds, videoPositionChanges: [], additionalVideoPosition: .bottomLeft, fromCamera: false)
                }
                return nil
            }
    
            var source: Any?
            if filePaths.count > 1 {
                var subjects: [MediaEditorScreenImpl.Subject] = []
                for path in filePaths {
                    if let subject = subject(for: path) {
                        subjects.append(subject)
                    }
                }
                source = subjects
            } else if let path = filePaths.first {
                if let subject = subject(for: path) {
                    source = subject
                }
            }
        
            if let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController {
                for controller in navigationController.overlayControllers {
                    controller.dismiss()
                }
                for controller in navigationController.globalOverlayControllers {
                    controller.dismiss()
                }
            }
        
            let _ = (context.engine.messages.checkStoriesUploadAvailability(target: .myStories)
            |> deliverOnMainQueue).start(next: { availability in
                if case let .available(remainingCount) = availability {
                    let controller = context.sharedContext.makeStoryMediaEditorScreen(context: context, source: source, text: nil, link: nil, remainingCount: remainingCount, completion: { results, externalState, commit in
                        let target: Stories.PendingTarget = results.first!.target
                        externalState.storyTarget = target
                        
                        if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface {
                            rootController.popToRoot(animated: false)
                            rootController.proceedWithStoryUpload(target: target, results: results, existingMedia: nil, forwardInfo: nil, externalState: externalState, commit: commit)
                        }
                    })
                    if let navigationController {
                        navigationController.pushViewController(controller)
                    }
                } else {
                    let subject: PremiumLimitSubject
                    switch availability {
                    case .expiringLimit:
                        subject = .expiringStories
                    case .weeklyLimit:
                        subject = .storiesWeekly
                    case .monthlyLimit:
                        subject = .storiesMonthly
                    default:
                        subject = .expiringStories
                    }
                    var replaceImpl: ((ViewController) -> Void)?
                    let controller = context.sharedContext.makePremiumLimitController(context: context, subject: subject, count: 10, forceDark: false, cancel: {
                    }, action: {
                        let controller = context.sharedContext.makePremiumIntroController(context: context, source: .stories, forceDark: true, dismissed: {
                        })
                        replaceImpl?(controller)
                        return true
                    })
                    replaceImpl = { [weak controller] c in
                        controller?.replace(with: c)
                    }
                    if let navigationController {
                        navigationController.pushViewController(controller)
                    }
                }
            })
        case let .startAttach(peerId, payload, choose):
            let presentError: (String) -> Void = { errorText in
                present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: errorText, timeout: nil, customUndoText: nil), elevatedLayout: true, animateInAsReplacement: false, action: { _ in
                    return true
                }), nil)
            }
            let _ = (context.engine.messages.attachMenuBots()
            |> deliverOnMainQueue).start(next: { attachMenuBots in
                func filterChooseTypes(_ chooseTypes: ResolvedBotChoosePeerTypes?, peerTypes: AttachMenuBots.Bot.PeerFlags) -> ResolvedBotChoosePeerTypes? {
                    var chooseTypes = chooseTypes
                    if chooseTypes != nil {
                        if !peerTypes.contains(.user) {
                            chooseTypes?.remove(.users)
                        }
                        if !peerTypes.contains(.bot) {
                            chooseTypes?.remove(.bots)
                        }
                        if !peerTypes.contains(.group) {
                            chooseTypes?.remove(.groups)
                        }
                        if !peerTypes.contains(.channel) {
                            chooseTypes?.remove(.channels)
                        }
                    }
                    return (chooseTypes?.isEmpty ?? true) ? nil : chooseTypes
                }
                
                if let bot = attachMenuBots.first(where: { $0.peer.id == peerId }), !bot.flags.contains(.notActivated) {
                    let choose = filterChooseTypes(choose, peerTypes: bot.peerTypes)
                    
                    if let choose = choose {
                        var filters: ChatListNodePeersFilter = []
                        filters.insert(.onlyWriteable)
                        filters.insert(.excludeDisabled)

                        if !choose.contains(.users) {
                            filters.insert(.excludeUsers)
                        }
                        if !choose.contains(.bots) {
                            filters.insert(.excludeBots)
                        }
                        if !choose.contains(.groups) {
                            filters.insert(.excludeGroups)
                        }
                        if !choose.contains(.channels) {
                            filters.insert(.excludeChannels)
                        }
                        
                        if let navigationController = navigationController {
                            let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, updatedPresentationData: updatedPresentationData, filter: filters, hasChatListSelector: true, hasContactSelector: false, title: presentationData.strings.WebApp_SelectChat, selectForumThreads: true))
                            controller.peerSelected = { [weak navigationController] peer, _ in
                                guard let navigationController else {
                                    return
                                }
                                let _ = context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), attachBotStart: ChatControllerInitialAttachBotStart(botId: bot.peer.id, payload: payload, justInstalled: false), keepStack: .never, useExisting: true))
                            }
                            navigationController.pushViewController(controller)
                        }
                    } else {
                        if case let .chat(chatPeerId, _, _) = urlContext {
                            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: chatPeerId))
                            |> deliverOnMainQueue).start(next: { chatPeer in
                                guard let navigationController = navigationController, let chatPeer else {
                                    return
                                }
                                let _ = context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(chatPeer), attachBotStart: ChatControllerInitialAttachBotStart(botId: peerId, payload: payload, justInstalled: false), keepStack: .never, useExisting: true))
                            })
                        } else {
                            presentError(presentationData.strings.WebApp_AddToAttachmentAlreadyAddedError)
                        }
                    }
                } else {
                    let _ = (context.engine.messages.getAttachMenuBot(botId: peerId)
                    |> deliverOnMainQueue).start(next: { bot in
                        let choose = filterChooseTypes(choose, peerTypes: bot.peerTypes)
                        
                        let controller = webAppTermsAlertController(context: context, updatedPresentationData: updatedPresentationData, completion: { allowWrite in
                            let _ = (context.engine.messages.addBotToAttachMenu(botId: peerId, allowWrite: allowWrite)
                            |> deliverOnMainQueue).start(error: { _ in
                                presentError(presentationData.strings.WebApp_AddToAttachmentUnavailableError)
                            }, completed: {
                                if let choose = choose {
                                    var filters: ChatListNodePeersFilter = []
                                    filters.insert(.onlyWriteable)
                                    filters.insert(.excludeDisabled)

                                    if !choose.contains(.users) {
                                        filters.insert(.excludeUsers)
                                    }
                                    if !choose.contains(.bots) {
                                        filters.insert(.excludeBots)
                                    }
                                    if !choose.contains(.groups) {
                                        filters.insert(.excludeGroups)
                                    }
                                    if !choose.contains(.channels) {
                                        filters.insert(.excludeChannels)
                                    }
                                    
                                    if let navigationController = navigationController {
                                        let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, updatedPresentationData: updatedPresentationData, filter: filters, hasChatListSelector: true, hasContactSelector: false, title: presentationData.strings.WebApp_SelectChat, selectForumThreads: true))
                                        controller.peerSelected = { [weak navigationController] peer, _ in
                                            guard let navigationController else {
                                                return
                                            }
                                            let _ = context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), attachBotStart: ChatControllerInitialAttachBotStart(botId: bot.peer.id, payload: payload, justInstalled: true), useExisting: true))
                                        }
                                        navigationController.pushViewController(controller)
                                    }
                                } else {
                                    if case let .chat(chatPeerId, _, _) = urlContext {
                                        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: chatPeerId))
                                        |> deliverOnMainQueue).start(next: { chatPeer in
                                            guard let navigationController = navigationController, let chatPeer else {
                                                return
                                            }
                                            
                                            let _ = context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(chatPeer), attachBotStart: ChatControllerInitialAttachBotStart(botId: bot.peer.id, payload: payload, justInstalled: true), useExisting: true))
                                        })
                                    }
                                }
                            })
                        })
                        present(controller, nil)
                    }, error: { _ in
                        presentError(presentationData.strings.WebApp_AddToAttachmentUnavailableError)
                    })
                }
            })
        case let .invoice(slug, invoice):
            dismissInput()
        
            if let invoice {
                if let navigationController = navigationController {
                    let inputData = Promise<BotCheckoutController.InputData?>()
                    inputData.set(BotCheckoutController.InputData.fetch(context: context, source: .slug(slug))
                    |> map(Optional.init)
                    |> `catch` { _ -> Signal<BotCheckoutController.InputData?, NoError> in
                        return .single(nil)
                    })
                    if invoice.currency == "XTR", let starsContext = context.starsContext {
                        let starsInputData = combineLatest(
                            inputData.get(),
                            starsContext.state
                        )
                        |> map { data, state -> (StarsContext.State, BotPaymentForm, EnginePeer?, EnginePeer?)? in
                            if let data, let state {
                                return (state, data.form, data.botPeer, nil)
                            } else {
                                return nil
                            }
                        }
                        let _ = (starsInputData |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue).start(next: { _ in
                            let controller = context.sharedContext.makeStarsTransferScreen(context: context, starsContext: starsContext, invoice: invoice, source: .slug(slug), extendedMedia: [], inputData: starsInputData, completion: { _ in })
                            navigationController.pushViewController(controller)
                        })
                    } else {
                        let checkoutController = BotCheckoutController(context: context, invoice: invoice, source: .slug(slug), inputData: inputData, completed: { currencyValue, receiptMessageId in
                            /*strongSelf.present(UndoOverlayController(presentationData: strongSelf.presentationData, content: .paymentSent(currencyValue: currencyValue, itemTitle: invoice.title), elevatedLayout: false, action: { action in
                             guard let strongSelf = self, let receiptMessageId = receiptMessageId else {
                             return false
                             }
                             
                             if case .info = action {
                             strongSelf.present(BotReceiptController(context: strongSelf.context, messageId: receiptMessageId), in: .window(.root), with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
                             return true
                             }
                             return false
                             }), in: .current)*/
                        })
                        checkoutController.navigationPresentation = .modal
                        navigationController.pushViewController(checkoutController)
                    }
                }
            } else {
                present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.Chat_ErrorInvoiceNotFound, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
            }
        case let .chatFolder(slug):
            if let navigationController = navigationController {
                let signal = context.engine.peers.checkChatFolderLink(slug: slug)
                
                var cancelImpl: (() -> Void)?
                let progressSignal = Signal<Never, NoError> { subscriber in
                    let controller = OverlayStatusController(theme: presentationData.theme,  type: .loading(cancelled: {
                        cancelImpl?()
                    }))
                    present(controller, nil)
                    return ActionDisposable { [weak controller] in
                        Queue.mainQueue().async() {
                            controller?.dismiss()
                        }
                    }
                }
                |> runOn(Queue.mainQueue())
                |> delay(0.35, queue: Queue.mainQueue())
                
                let disposable = MetaDisposable()
                let progressDisposable = progressSignal.start()
                cancelImpl = {
                    disposable.set(nil)
                }
                disposable.set((signal
                |> afterDisposed {
                    Queue.mainQueue().async {
                        progressDisposable.dispose()
                    }
                }
                |> deliverOnMainQueue).start(next: { [weak navigationController] result in
                    guard let navigationController else {
                        return
                    }
                    navigationController.pushViewController(ChatFolderLinkPreviewScreen(context: context, subject: .slug(slug), contents: result))
                }, error: { error in
                    let errorText: String
                    switch error {
                    case .generic:
                        errorText = presentationData.strings.Chat_ErrorFolderLinkExpired
                    }
                    present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: errorText, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
                }))
                dismissInput()
            }
        case let .story(peerId, id):
            let _ = (context.account.postbox.transaction { transaction -> Bool in
                if let value = transaction.getStory(id: EngineStoryId(peerId: peerId, id: id)), !value.data.isEmpty {
                    return true
                } else {
                    return false
                }
            }
            |> deliverOnMainQueue).startStandalone(next: { [navigationController] exists in
                if exists {
                    let storyContent = SingleStoryContentContextImpl(context: context, storyId: EngineStoryId(peerId: peerId, id: id), readGlobally: true)
                    let _ = (storyContent.state
                    |> take(1)
                    |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] _ in
                        let transitionIn: StoryContainerScreen.TransitionIn? = nil
                        
                        let storyContainerScreen = StoryContainerScreen(
                            context: context,
                            content: storyContent,
                            transitionIn: transitionIn,
                            transitionOut: { _, _ in
                                let transitionOut: StoryContainerScreen.TransitionOut? = nil
                                
                                return transitionOut
                            }
                        )
                        navigationController?.pushViewController(storyContainerScreen)
                        completion?()
                    })
                } else {
                    var elevatedLayout = true
                    if case .chat = urlContext {
                        elevatedLayout = false
                    }
                    present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: "story_expired", scale: 0.066, colors: [:], title: nil, text: presentationData.strings.Story_TooltipExpired, customUndoText: nil, timeout: nil), elevatedLayout: elevatedLayout, animateInAsReplacement: false, action: { _ in
                        return true
                    }), nil)
                }
            })
        case let .boost(peerId, status, myBoostStatus):
            var dismissedImpl: (() -> Void)?
            if let storyProgressPauseContext = contentContext as? StoryProgressPauseContext {
                let updateExternalController = storyProgressPauseContext.update
                dismissedImpl = {
                    updateExternalController(nil)
                }
            }
        
            if let peerId, let status {
                var isCurrent = false
                if case let .chat(chatPeerId, _, _) = urlContext, chatPeerId == peerId {
                    isCurrent = true
                }
                var forceDark = false
                if let updatedPresentationData, updatedPresentationData.initial.theme.overallDarkAppearance {
                    forceDark = true
                }
                let controller = PremiumBoostLevelsScreen(
                    context: context,
                    peerId: peerId,
                    mode: .user(mode: isCurrent ? .current : .external),
                    status: status,
                    myBoostStatus: myBoostStatus,
                    openPeer:  { peer in
                        openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: nil))
                    },
                    forceDark: forceDark
                )
                controller.disposed = {
                    dismissedImpl?()
                }
                navigationController?.pushViewController(controller)
                
                if let storyProgressPauseContext = contentContext as? StoryProgressPauseContext {
                    storyProgressPauseContext.update(controller)
                }
            } else {
                let alertController = AlertScreen(
                    context: context,
                    title: nil,
                    text: presentationData.strings.Chat_ErrorCantBoost,
                    actions: [
                        .init(title: presentationData.strings.Common_OK, type: .default)
                    ]
                )
                alertController.dismissed = { _ in
                    dismissedImpl?()
                }
                present(alertController, nil)
                
                if let storyProgressPauseContext = contentContext as? StoryProgressPauseContext {
                    storyProgressPauseContext.update(alertController)
                }
            }
        case let .premiumGiftCode(slug):
            var forceDark = false
            if let updatedPresentationData, updatedPresentationData.initial.theme.overallDarkAppearance {
                forceDark = true
            }
        
            let progressSignal = Signal<Never, NoError> { subscriber in
                if let progress {
                    progress.set(.single(true))
                    return ActionDisposable {
                        Queue.mainQueue().async() {
                            progress.set(.single(false))
                        }
                    }
                } else {
                    return EmptyDisposable
                }
            }
            |> runOn(Queue.mainQueue())
            |> delay(0.25, queue: Queue.mainQueue())
            let progressDisposable = progressSignal.startStrict()
            
            var signal = context.engine.payments.checkPremiumGiftCode(slug: slug)
            signal = signal
            |> afterDisposed {
                Queue.mainQueue().async {
                    progressDisposable.dispose()
                }
            }
        
            let _ = (signal
            |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] giftCode in
                if let giftCode {
                    if giftCode.fromPeerId == nil, let toPeerId = giftCode.toPeerId {
                        let fromPeerId: EnginePeer.Id
                        if case let .chat(peerId, message, _) = urlContext {
                            fromPeerId = message?.author?.id ?? peerId
                        } else {
                            fromPeerId = context.account.peerId
                        }
                        let controller = PremiumIntroScreen(context: context, source: .gift(from: fromPeerId, to: toPeerId, duration: giftCode.months, giftCode: giftCode))
                        navigationController?.pushViewController(controller)
                    } else {
                        var dismissImpl: (() -> Void)?
                        let controller = PremiumGiftCodeScreen(
                            context: context,
                            subject: .giftCode(giftCode),
                            forceDark: forceDark,
                            action: { [weak navigationController] in
                                let _ = (context.engine.payments.applyPremiumGiftCode(slug: slug)
                                |> deliverOnMainQueue).startStandalone(error: { error in
                                    dismissImpl?()
                                    
                                    if case let .waitForExpiration(date) = error {
                                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                                        let dateText = stringForMediumDate(timestamp: date, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)
                                        (navigationController?.topViewController as? ViewController)?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: presentationData.strings.Premium_Gift_ApplyLink_AlreadyHasPremium_Title, text: presentationData.strings.Premium_Gift_ApplyLink_AlreadyHasPremium_Text(dateText).string, timeout: nil, customUndoText: nil), elevatedLayout: true, position: .bottom, action: { _ in return true }), in: .window(.root))
                                    }
                                }, completed: {
                                    dismissImpl?()
                                    
                                    let controller = PremiumIntroScreen(context: context, source: .settings, forceDark: forceDark, forceHasPremium: true)
                                    navigationController?.pushViewController(controller)
                                    Queue.mainQueue().after(0.3, {
                                        controller.animateSuccess()
                                    })
                                })
                            },
                            openPeer: { peer in
                                if peer.id != context.account.peerId {
                                    openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: nil))
                                    if case let .chat(peerId, _, _) = urlContext, peerId == peer.id {
                                        dismissImpl?()
                                    }
                                }
                            },
                            openMessage: { messageId in
                                let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId))
                                |> deliverOnMainQueue).startStandalone(next: { peer in
                                    guard let peer else {
                                        return
                                    }
                                    openPeer(peer, .chat(textInputState: nil, subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), peekData: nil))
                                    if case let .chat(peerId, _, _) = urlContext, peerId == messageId.peerId {
                                        dismissImpl?()
                                    }
                                })
                            },
                            shareLink: { link in
                                let messages: [EnqueueMessage] = [.message(text: link, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]
                                
                                let peerSelectionController = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled], multipleSelection: false, selectForumThreads: true))
                                peerSelectionController.peerSelected = { [weak peerSelectionController] peer, threadId in
                                    if let _ = peerSelectionController {
                                        Queue.mainQueue().after(0.88) {
                                            HapticFeedback().success()
                                        }
                                        
                                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                                        (navigationController?.topViewController as? ViewController)?.present(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: true, text: peer.id == context.account.peerId ? presentationData.strings.GiftLink_LinkSharedToSavedMessages : presentationData.strings.GiftLink_LinkSharedToChat(peer.compactDisplayTitle).string), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false }), in: .window(.root))
                                        
                                        let _ = (enqueueMessages(account: context.account, peerId: peer.id, messages: messages)
                                        |> deliverOnMainQueue).startStandalone()
                                        if let peerSelectionController = peerSelectionController {
                                            peerSelectionController.dismiss()
                                        }
                                    }
                                }
                                navigationController?.pushViewController(peerSelectionController)
                            }
                        )
                        dismissImpl = { [weak controller] in
                            controller?.dismissAnimated()
                        }
                        navigationController?.pushViewController(controller)
                    }
                } else {
                    present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.Login_UnknownError, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
                }
            })
        case let .collectible(result):
        switch result {
        case let .gift(gift):
            var dismissedImpl: (() -> Void)?
            if let storyProgressPauseContext = contentContext as? StoryProgressPauseContext {
                let updateExternalController = storyProgressPauseContext.update
                dismissedImpl = {
                    updateExternalController(nil)
                }
            }
            let controller = context.sharedContext.makeGiftViewScreen(context: context, gift: gift, shareStory: { [weak navigationController] uniqueGift in
                Queue.mainQueue().after(0.15) {
                    if let lastController = navigationController?.viewControllers.last as? ViewController {
                        let controller = context.sharedContext.makeStorySharingScreen(context: context, subject: .gift(gift), parentController: lastController)
                        navigationController?.pushViewController(controller)
                    }
                }
            }, openChatTheme: nil, dismissed: {
                dismissedImpl?()
            })
            navigationController?.pushViewController(controller)
            
            if let storyProgressPauseContext = contentContext as? StoryProgressPauseContext {
                storyProgressPauseContext.update(controller)
            }
        case .alreadyBurned:
            present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.Resolve_GiftErrorBurned, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
        case .invalidSlug:
            present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.Resolve_GiftErrorNotFound, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
        }
        case let .auction(auctionContext):
            if let auctionContext, case .generic = auctionContext.gift {
                if !auctionContext.isFinished, let currentBidPeerId = auctionContext.currentBidPeerId {
                    let controller = context.sharedContext.makeGiftAuctionBidScreen(
                        context: context,
                        toPeerId: currentBidPeerId,
                        text: nil,
                        entities: nil,
                        hideName: false,
                        auctionContext: auctionContext,
                        acquiredGifts: nil
                    )
                    navigationController?.pushViewController(controller)
                } else {
                    let controller = context.sharedContext.makeGiftAuctionViewScreen(
                        context: context,
                        auctionContext: auctionContext,
                        peerId: nil,
                        completion: { [weak navigationController] acquiredGifts, upgradeAttributes in
                            if let upgradeAttributes {
                                let controller = context.sharedContext.makeGiftAuctionWearPreviewScreen(context: context, auctionContext: auctionContext, acquiredGifts: acquiredGifts, attributes: upgradeAttributes, completion: {
                                    let controller = context.sharedContext.makeGiftAuctionBidScreen(
                                        context: context,
                                        toPeerId: context.account.peerId,
                                        text: "",
                                        entities: [],
                                        hideName: true,
                                        auctionContext: auctionContext,
                                        acquiredGifts: acquiredGifts
                                    )
                                    navigationController?.pushViewController(controller)
                                })
                                navigationController?.pushViewController(controller)
                            } else {
                                // A gift to oneself has no message to set up: straight to the bid.
                                let controller = context.sharedContext.makeGiftAuctionBidScreen(
                                    context: context,
                                    toPeerId: context.account.peerId,
                                    text: "",
                                    entities: [],
                                    hideName: true,
                                    auctionContext: auctionContext,
                                    acquiredGifts: acquiredGifts
                                )
                                navigationController?.pushViewController(controller)
                            }
                        }
                    )
                    navigationController?.pushViewController(controller)
                }
            } else {
                present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.Login_UnknownError, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
            }
        case let .messageLink(link):
            if let link {
                if let navigationController = navigationController {
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                        navigationController: navigationController,
                        context: context,
                        chatLocation: .peer(link.peer),
                        updateTextInputState: ChatTextInputState(inputText: chatInputStateStringWithAppliedEntities(link.message, entities: link.entities)),
                        activateInput: .text,
                        keepStack: .always
                    ))
                }
            } else {
                present(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: presentationData.strings.BusinessLink_ErrorExpired, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
            }
        case let .storyFolder(peerId, id):
            Task { @MainActor [weak navigationController] in
                guard let peer = await context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                ).get() else {
                    return
                }
                
                context.sharedContext.pushPeerInfoController(context: context, updatedPresentationData: updatedPresentationData, peer: peer, mode: .storyAlbum(id: id), push: { controller in
                    navigationController?.pushViewController(controller)
                })
            }
        case let .giftCollection(peerId, id):
            Task { @MainActor [weak navigationController] in
                guard let peer = await context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                ).get() else {
                    return
                }
                
                context.sharedContext.pushPeerInfoController(context: context, updatedPresentationData: updatedPresentationData, peer: peer, mode: .giftCollection(id: id), push: { controller in
                    navigationController?.pushViewController(controller)
                })
            }
        case let .giftMarket(parameters):
            let controller = context.sharedContext.makeGiftMarketController(context: context, linkParameters: parameters)
            navigationController?.pushViewController(controller)
        case let .sendGift(peerId, collectibles):
            Task { @MainActor [weak navigationController] in
                if let peerId, collectibles {
                    let controller = context.sharedContext.makeGiftCollectiblesController(context: context, peerId: peerId, collectiblesOnly: true)
                    navigationController?.pushViewController(controller)
                } else if let peerId, peerId == context.account.peerId {
                    // A gift to oneself offers no Premium, so it does not wait for Premium's options.
                    let controller = context.sharedContext.makeGiftOptionsController(context: context, peerId: peerId, premiumOptions: [], hasBirthday: false, completion: nil)
                    navigationController?.pushViewController(controller)
                } else if let peerId {
                    let giftOptions = await (context.engine.payments.premiumGiftCodeOptions(peerId: nil, onlyCached: true) |> filter { !$0.isEmpty }).get()
                    
                    let premiumOptions = giftOptions.filter { $0.users == 1 }.map { CachedPremiumGiftOption(months: $0.months, currency: $0.currency, amount: $0.amount, botUrl: "", storeProductId: $0.storeProductId) }
                    let controller = context.sharedContext.makeGiftOptionsController(context: context, peerId: peerId, premiumOptions: premiumOptions, hasBirthday: false, completion: nil)
                    controller.navigationPresentation = .modal
                    navigationController?.pushViewController(controller)
                } else {
                    let controller = context.sharedContext.makePremiumGiftController(context: context, source: collectibles ? .collectibles : .settings(nil), completion: nil)
                    navigationController?.pushViewController(controller)
                }
            }
        case let .unknownDeepLink(path):
            let _ = (context.engine.resolve.getDeepLinkInfo(path: path)
            |> deliverOnMainQueue).start(next: { result in
                guard let result else {
                    return
                }
                
                let actions: [AlertScreen.Action]
                if result.updateApp {
                    actions = [
                        .init(title: presentationData.strings.Common_NotNow, type: .generic),
                        .init(title: presentationData.strings.Application_Update, type: .default, action: {
                            context.sharedContext.applicationBindings.openAppStorePage()
                        })
                    ]
                } else {
                    actions = [
                        .init(title: presentationData.strings.Common_OK, type: .default)
                    ]
                }
                
                let content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = [
                    AnyComponentWithIdentity(id: "text", component: AnyComponent(AlertTextComponent(content: .textWithEntities(context, result.message, result.entities))))
                ]
                
                let alertController = AlertScreen(
                    context: context,
                    content: content,
                    actions: actions
                )
                present(alertController, nil)
            })
        case let .oauth(url):
            let subject: MessageActionUrlSubject = .url(url: url, inAppOrigin: nil)
            let _ = (context.engine.messages.requestMessageActionUrlAuth(subject: subject)
            |> deliverOnMainQueue).start(next: { result in
                if case .request = result {
                    var dismissImpl: (() -> Void)?
                    let controller = AuthConfirmationScreen(context: context, requestSubject: subject, subject: result, completion: { accountContext, accountPeer, authResult, disposable in
                        switch authResult {
                        case let .accept(allowWriteAccess, sharePhoneNumber, matchCode):
                            let signal = accountContext.engine.messages.acceptMessageActionUrlAuth(subject: subject, allowWriteAccess: allowWriteAccess, sharePhoneNumber: sharePhoneNumber, matchCode: matchCode)
                            |> afterDisposed {
                                disposable.dispose()
                            }
                            
                            let _ = (signal
                            |> deliverOnMainQueue).start(next: { acceptResult in
                                dismissImpl?()
                                
                                Queue.mainQueue().after(0.3) {
                                    let text: String
                                    if case let .request(domain, _, _, flags, _, _) = result {
                                        if flags.contains(.requestPhoneNumber) && !sharePhoneNumber {
                                            text = presentationData.strings.AuthConfirmation_LoginSuccess_TextNoNumber(domain).string
                                        } else {
                                            text = presentationData.strings.AuthConfirmation_LoginSuccess_Text(domain).string
                                        }
                                        if var topViewController = navigationController?.topViewController as? ViewController {
                                            if let tabBarController = topViewController as? TabBarController, let controller = tabBarController.currentController {
                                                topViewController = controller
                                            }
                                            let controller = UndoOverlayController(presentationData: presentationData, content: .actionSucceeded(title: presentationData.strings.AuthConfirmation_LoginSuccess_Title, text: text, cancel: nil, destructive: false), action: { _ in return true })
                                            topViewController.present(controller, in: .current)
                                        }
                                    }
                                }
                                
                                if case let .accepted(url) = acceptResult, let url {
                                    var clientData: MessageActionUrlAuthResult.ClientData?
                                    if case let .request(_, _, value, _, _, _) = result {
                                        clientData = value
                                    }
                                    
                                    var browserIdentifier = "safari"
                                    if let browser = clientData?.browser {
                                        if browser.hasPrefix("Safari") {
                                            browserIdentifier = "safari"
                                        } else if browser.hasPrefix("Opera") {
                                            browserIdentifier = "operaTouch"
                                        } else if browser.hasPrefix("Microsoft Edge") {
                                            browserIdentifier = "edge"
                                        } else if browser.hasPrefix("Chrome") {
                                            browserIdentifier = "chrome"
                                        } else if browser.hasPrefix("Firefox") {
                                            browserIdentifier = "firefox"
                                        } else if browser.hasPrefix("Yandex") {
                                            browserIdentifier = "yandex"
                                        } else if browser.hasPrefix("UC Browser") {
                                            browserIdentifier = "ucbrowser"
                                        } else if browser.hasPrefix("Firefox Focus") {
                                            browserIdentifier = "firefoxFocus"
                                        } else if browser.hasPrefix("DuckDuckGo") {
                                            browserIdentifier = "duckDuckGo"
                                        } else if browser.hasPrefix("Alook") {
                                            browserIdentifier = "alook"
                                        } else if browser.hasPrefix("Vivaldi") {
                                            browserIdentifier = "vivaldi"
                                        }
                                    }
                                    
                                    let openInBrowser: () -> Void = {
                                        let isWebUrl = url.hasPrefix("http:") || url.hasPrefix("https:")
                                        let openInOptions = availableOpenInOptions(context: context, item: .url(url: url))
                                        if isWebUrl, let match = openInOptions.first(where: { $0.identifier == browserIdentifier }), case let .openUrl(openUrl) = match.action() {
                                            context.sharedContext.openExternalUrl(context: context, urlContext: .external, url: openUrl, forceExternal: true, presentationData: presentationData, navigationController: navigationController, dismissInput: {})
                                        } else {
                                            context.sharedContext.openExternalUrl(context: context, urlContext: .external, url: url, forceExternal: true, presentationData: presentationData, navigationController: navigationController, dismissInput: {})
                                        }
                                    }
                                    
                                    if clientData?.isApp == true, URL(string: url)?.scheme?.lowercased() == "https" {
                                        context.sharedContext.applicationBindings.openUniversalUrl(url, TelegramApplicationOpenUrlCompletion(completion: { success in
                                            if !success {
                                                openInBrowser()
                                            }
                                        }))
                                    } else {
                                        openInBrowser()
                                    }
                                }
                            }, error: { _ in
                                dismissImpl?()
                                
                                Queue.mainQueue().after(0.3) {
                                    if case let .request(domain, _, _, _, _, _) = result {
                                        if var topViewController = navigationController?.topViewController as? ViewController {
                                            if let tabBarController = topViewController as? TabBarController, let controller = tabBarController.currentController {
                                                topViewController = controller
                                            }
                                            let controller = UndoOverlayController(presentationData: presentationData, content: .info(title: presentationData.strings.AuthConfirmation_LoginFail_Title, text: presentationData.strings.AuthConfirmation_LoginFail_Text(domain).string, timeout: nil, customUndoText: nil), action: { _ in return true })
                                            topViewController.present(controller, in: .current)
                                        }
                                    }
                                    
                                    HapticFeedback().error()
                                }
                            })
                        case .decline:
                            let _ = context.engine.messages.declineUrlAuth(url: url).start()
                        case .failed:
                            dismissImpl?()
                            
                            Queue.mainQueue().after(0.3) {
                                if case let .request(domain, _, _, _, _, _) = result {
                                    if var topViewController = navigationController?.topViewController as? ViewController {
                                        if let tabBarController = topViewController as? TabBarController, let controller = tabBarController.currentController {
                                            topViewController = controller
                                        }
                                        let controller = UndoOverlayController(presentationData: presentationData, content: .info(title: presentationData.strings.AuthConfirmation_LoginFail_Title, text: presentationData.strings.AuthConfirmation_LoginFail_Text(domain).string, timeout: nil, customUndoText: nil), action: { _ in return true })
                                        topViewController.present(controller, in: .current)
                                    }
                                }
                                
                                HapticFeedback().error()
                            }
                        }
                    })
                    navigationController?.pushViewController(controller)
                    dismissImpl = { [weak controller] in
                        controller?.dismissAnimated()
                    }
                } else {
                    if var topViewController = navigationController?.topViewController as? ViewController {
                        if let tabBarController = topViewController as? TabBarController, let controller = tabBarController.currentController {
                            topViewController = controller
                        }
                        let controller = UndoOverlayController(presentationData: presentationData, content: .info(title: presentationData.strings.AuthConfirmation_LoginFail_Title, text: presentationData.strings.AuthConfirmation_LoginFail_TextUnknown, timeout: nil, customUndoText: nil), action: { _ in return true })
                        topViewController.present(controller, in: .current)
                    }
                }
            })
        case let .botInvite(botPeerId):
            dismissInput()
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: botPeerId))
            |> deliverOnMainQueue).startStandalone(next: { peer in
                guard let peer else {
                    return
                }
                // Only the owner may invite; anyone else opening the link gets the bot's chat.
                guard canInviteUsersToBot(peer._asPeer()) else {
                    openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: nil))
                    return
                }
                presentBotInviteUsersController(context: context, updatedPresentationData: updatedPresentationData, botPeerId: botPeerId, navigationController: navigationController)
            })
        case let .createBot(parentBotId, username, title):
            Task { @MainActor in
                guard let parentBot = await context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: parentBotId)
                ).get() else {
                    return
                }
                guard case let .user(user) = parentBot, let botInfo = user.botInfo, botInfo.flags.contains(.canManageBots) else {
                    let alertController = textAlertController(
                        context: context,
                        title: nil,
                        text: presentationData.strings.Bot_AlertCanNotCreateBots(parentBot.debugDisplayTitle).string,
                        actions: [
                            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {})
                        ]
                    )
                    present(alertController, nil)
                    return
                }
                
                guard let controller = await CreateBotScreen(
                    context: context,
                    parentBot: parentBot.id,
                    initialUsername: username,
                    initialTitle: title,
                    openAutomatically: true,
                    viaDeeplink: true,
                    completion: { _ in
                    }
                ) else {
                    return
                }
                navigationController?.pushViewController(controller)
            }
        case let .textStyle(style, initialPreview):
            Task { @MainActor in
                var authorPeer: EnginePeer?
                if let authorId = style.authorId {
                    authorPeer = await context.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: authorId)
                    ).get()
                }
                let isAlreadyAdded = await context.engine.messages.composeAIMessageStyles().get().contains(where: { $0.id == .style(.custom(style.id)) })
                
                let controller = await context.sharedContext.makeTextProcessingScreen(context: context, theme: nil, mode: .preview(style: style, authorPeer: authorPeer, initialPreview: initialPreview, isAlreadyAdded: isAlreadyAdded, added: {
                    Task { @MainActor in
                        guard let emojiFileId = style.emojiFileId, let file = await context.engine.stickers.resolveInlineStickers(fileIds: [emojiFileId]).get().first?.value else {
                            return
                        }
                        present(UndoOverlayController(presentationData: presentationData, content: .customEmoji(context: context, file: file, loop: false, title: presentationData.strings.TextProcessing_ToastStyleAdded_Title, text: presentationData.strings.TextProcessing_ToastStyleAdded_Text(style.title).string, undoText: nil, customAction: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in
                            return true
                        }), nil)
                    }
                }), inputText: .plain(text: "", entities: []), copyResult: nil, translateChat: nil)
                navigationController?.pushViewController(controller)
            }
    }
}

private func presentBotInviteUsersController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, botPeerId: EnginePeer.Id, navigationController: NavigationController?) {
    guard let navigationController else {
        return
    }
    let presentationData = updatedPresentationData?.initial ?? context.sharedContext.currentPresentationData.with { $0 }
    
    var reachedLimitImpl: ((Int32) -> Void)?
    let controller = context.sharedContext.makeContactMultiselectionController(ContactMultiselectionControllerParams(
        context: context,
        updatedPresentationData: updatedPresentationData,
        title: presentationData.strings.BotInvite_SelectUsers_Title,
        mode: .requestedUsersSelection(isBot: nil, isPremium: nil),
        isPeerEnabled: { peer in
            if case let .user(user) = peer, user.botInfo == nil, !user.isDeleted {
                return true
            } else {
                return false
            }
        },
        limit: Int32(botInviteRecipientLimit),
        reachedLimit: { limit in
            reachedLimitImpl?(limit)
        }
    ))
    controller.navigationPresentation = .modal
    
    // Elevated above the footer panel of the picker; at the bottom of the screen under it.
    let presentInfo: (ViewController, String, Bool) -> Void = { controller, text, elevatedLayout in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: elevatedLayout, position: .bottom, animateInAsReplacement: false, action: { _ in return false }), in: .current)
    }
    reachedLimitImpl = { [weak controller] limit in
        guard let controller else {
            return
        }
        HapticFeedback().error()
        presentInfo(controller, presentationData.strings.RequestPeer_ReachedMaximum(limit), true)
    }
    
    // Not `take(1)`: after an error the picker stays, to change the selection and try again.
    let _ = (controller.result
    |> deliverOnMainQueue).startStandalone(next: { [weak controller, weak navigationController] result in
        guard let controller else {
            return
        }
        var peerIds: [EnginePeer.Id] = []
        if case let .result(peerIdsValue, _) = result {
            peerIds = peerIdsValue.compactMap { peerId in
                if case let .peer(peerId) = peerId {
                    return peerId
                } else {
                    return nil
                }
            }
        }
        guard !peerIds.isEmpty else {
            controller.dismiss()
            return
        }
        guard !controller.displayProgress else {
            return
        }
        controller.displayProgress = true
        let _ = (context.engine.messages.inviteUsersToBot(botPeerId: botPeerId, userPeerIds: peerIds)
        |> deliverOnMainQueue).startStandalone(error: { [weak controller] error in
            guard let controller else {
                return
            }
            controller.displayProgress = false
            
            let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
            let text: String
            switch error {
            case .alreadyStarted:
                text = peerIds.count == 1 ? strings.BotInvite_Error_AlreadyStarted : strings.BotInvite_Error_AlreadyStartedMultiple
            case .privacyRestricted:
                text = strings.BotInvite_Error_Privacy
            case .tooManyUsers:
                text = strings.BotInvite_Error_TooMany
            case .notOwner:
                text = strings.BotInvite_Error_NotOwner
            case .rateLimited:
                text = strings.BotInvite_Error_RateLimited
            case .invalidUsers, .failed:
                text = strings.BotInvite_Error_Generic
            }
            HapticFeedback().error()
            presentInfo(controller, text, true)
        }, completed: { [weak controller, weak navigationController] in
            controller?.dismiss()
            
            if let topController = navigationController?.viewControllers.last(where: { $0 !== controller }) as? ViewController {
                let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
                presentInfo(topController, strings.BotInvite_Sent(Int32(peerIds.count)), false)
            }
        })
    })
    
    navigationController.pushViewController(controller)
}
