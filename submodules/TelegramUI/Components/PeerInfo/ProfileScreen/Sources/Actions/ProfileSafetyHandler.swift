import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import AlertComponent
import PeerInfoUI
import TelegramIntents
import ContextUI
import PeerReportScreen
import ProfileModel

/// Blocking, reporting, a secret chat, its key, adding a contact and a reaction's removal or report (report I §3,
/// items 2, 9, 11; §5). Ported from today's `updateBlocked`, `openReport`, `openStartSecretChat`, `openEncryptionKey`,
/// `openAddContact` and `openDeleteReaction`; blocking a bot takes today's bot branch (slice 4a).
final class ProfileSafetyHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    /// Set when Add Contact completes, until the data says the user is a contact (today's `forceIsContactPromise`).
    let forceIsContact = ValuePromise<Bool>(false)

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .block:
            self.updateBlocked(true)
        case .unblock:
            self.updateBlocked(false)
        case .report:
            self.openReport()
        case .reportProfilePhoto:
            if case let .menu(contextController) = source {
                self.openReportProfilePhoto(contextController: contextController)
            } else {
                self.openReportProfilePhoto(contextController: nil)
            }
        case .startSecretChat:
            self.openStartSecretChat()
        case .encryptionKey:
            self.openEncryptionKey()
        case .addContact:
            self.openAddContact()
        case .deleteReaction:
            self.openDeleteReaction()
        case .reportReaction:
            self.openReportReaction()
        default:
            return false
        }
        return true
    }

    // MARK: - Block

    /// Block asks with today's titled alert (`AlertScreen`); Unblock with today's text alert. Both carry the message a group or reaction entry
    /// came from.
    private func updateBlocked(_ block: Bool) {
        let environment = self.environment
        let _ = (environment.fetchUserPeer()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            let environment = self.environment
            let context = environment.context
            let presentationData = environment.presentationData
            let sourceMessageId = environment.sourceMessageId
            let chatPeerId = environment.chatPeerId
            if case let .user(user) = peer, user.botInfo != nil {
                // A bot: no confirmation either way; unblocking sends /start and opens the chat (today's bot branch).
                environment.activeActionDisposable.set(context.engine.privacy.requestUpdatePeerIsBlocked(peerId: user.id, isBlocked: block, sourceMessageId: sourceMessageId).startStrict())
                if !block {
                    let _ = enqueueMessages(account: context.account, peerId: user.id, messages: [.message(text: "/start", attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).startStandalone()
                    if let navigationController = environment.navigationController {
                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
                    }
                }
                return
            }
            if block {
                // Today's alert (master's ad784c6ff0).
                let alertController = AlertScreen(
                    title: presentationData.strings.UserInfo_BlockConfirmation(peer.compactDisplayTitle).string,
                    text: presentationData.strings.UserInfo_BlockConfirmationTitle(peer.compactDisplayTitle).string,
                    actions: [
                        .init(title: presentationData.strings.Common_Cancel),
                        .init(title: presentationData.strings.Conversation_Block, type: .defaultDestructive, action: { [weak environment] in
                            guard let environment else {
                                return
                            }
                            environment.activeActionDisposable.set(context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peer.id, isBlocked: true, sourceMessageId: sourceMessageId).startStrict())
                            deleteSendMessageIntents(peerId: chatPeerId)
                        })
                    ],
                    updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
                )
                environment.controller?.view.endEditing(true)
                environment.present(alertController, in: .window(.root))
            } else {
                let text = presentationData.strings.UserInfo_UnblockConfirmation(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string
                environment.present(textAlertController(context: context, updatedPresentationData: environment.updatedPresentationData, title: nil, text: text, actions: [
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_No, action: {}),
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Yes, action: { [weak environment] in
                        environment?.activeActionDisposable.set(context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peer.id, isBlocked: false, sourceMessageId: sourceMessageId).startStrict())
                    })
                ]), in: .window(.root))
            }
        })
    }

    // MARK: - Report

    /// Today's report of the profile photo (`PeerInfoScreen.swift:2432-2441`): the reasons pushed into the avatar's menu,
    /// then the report.
    private func openReportProfilePhoto(contextController: ContextControllerProtocol?) {
        let environment = self.environment
        guard let controller = environment.controller, let peerId = environment.peerId(for: .user) else {
            contextController?.dismiss(completion: nil)
            return
        }
        presentPeerReportOptions(context: environment.context, parent: controller, contextController: contextController, subject: .profilePhoto(peerId, 0, sourceMessageId: environment.sourceMessageId), completion: { _, _ in
        })
    }

    /// Today's `openReport(.default)`: the report screen for the user (a secret chat's user: the secret chat itself
    /// cannot be reported), choosing messages in the chat when the reason asks for them.
    private func openReport() {
        let environment = self.environment
        guard let reportedPeerId = environment.peerId(for: .user) else {
            return
        }
        environment.controller?.view.endEditing(true)
        environment.context.sharedContext.makeContentReportScreen(context: environment.context, subject: .peer(reportedPeerId, sourceMessageId: environment.sourceMessageId), forceDark: false, present: { [weak environment] controller in
            environment?.push(controller)
        }, completion: {
        }, requestSelectMessages: { [weak environment] title, option, message in
            guard let environment, let peer = environment.userPeer, let navigationController = environment.navigationController else {
                return
            }
            // Today's `openChatForReporting` does nothing for a forum (`PeerInfoScreenOpenChat.swift:32-34`): its chat is
            // a topic list, with no messages to choose (review M2, ruled).
            if case let .channel(channel) = peer, channel.isForumOrMonoForum {
                return
            }
            environment.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: environment.context, chatLocation: .peer(peer), keepStack: .default, reportReason: NavigateToChatControllerParams.ReportReason(title: title, option: option, message: message)))
        })
    }

    // MARK: - Secret chat

    /// Today's `openStartSecretChat`: confirm, then create with a cancellable progress shown after 0.15 s, then open it.
    private func openStartSecretChat() {
        let environment = self.environment
        guard !environment.presentAccountFrozenInfoIfNeeded() else {
            return
        }
        let context = environment.context
        let peerId = environment.chatPeerId
        let _ = (combineLatest(
            context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)),
            context.engine.peers.mostRecentSecretChat(id: peerId)
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer, _ in
            guard let self else {
                return
            }
            let environment = self.environment
            let strings = environment.presentationData.strings
            let displayTitle = peer?.displayTitle(strings: strings, displayOrder: environment.presentationData.nameDisplayOrder) ?? ""
            environment.present(textAlertController(context: context, updatedPresentationData: environment.updatedPresentationData, title: nil, text: strings.UserInfo_StartSecretChatConfirmation(displayTitle).string, actions: [
                TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultAction, title: strings.UserInfo_StartSecretChatStart, action: { [weak self] in
                    self?.createSecretChat(peerId: peerId, displayTitle: displayTitle)
                })
            ]), in: .window(.root))
        })
    }

    private func createSecretChat(peerId: EnginePeer.Id, displayTitle: String) {
        let environment = self.environment
        let context = environment.context
        var cancelImpl: (() -> Void)?
        let progressSignal = Signal<Never, NoError> { [weak environment] _ in
            guard let environment else {
                return EmptyDisposable
            }
            let statusController = OverlayStatusController(theme: environment.presentationData.theme, type: .loading(cancelled: {
                cancelImpl?()
            }))
            environment.present(statusController, in: .window(.root))
            return ActionDisposable { [weak statusController] in
                Queue.mainQueue().async {
                    statusController?.dismiss()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.15, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()

        let createSignal = context.engine.peers.createSecretChat(peerId: peerId)
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        // Held only by the progress's cancel button, as today: it goes away undisposed with the progress, so the
        // subscription is a standalone one (a strict one asserts when released undisposed).
        let createDisposable = MetaDisposable()
        cancelImpl = {
            createDisposable.set(nil)
        }
        createDisposable.set((createSignal
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] secretChatId in
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: secretChatId))
            |> deliverOnMainQueue).startStandalone(next: { peer in
                guard let environment, let peer, let navigationController = environment.navigationController else {
                    return
                }
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
            })
        }, error: { [weak environment] error in
            guard let environment else {
                return
            }
            let strings = environment.presentationData.strings
            let text: String
            switch error {
            case .limitExceeded:
                text = strings.TwoStepAuth_FloodError
            case .premiumRequired:
                text = strings.Conversation_SendMessageErrorNonPremiumForbidden(displayTitle).string
            default:
                text = strings.Login_UnknownError
            }
            environment.present(textAlertController(context: context, updatedPresentationData: environment.updatedPresentationData, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]), in: .window(.root))
        }))
    }

    // MARK: - Reactions

    /// Today's `openDeleteReaction`: checked again (the account may delete all messages there and the user's reaction is
    /// on the message), then the message's chat (its forum topic's, in a forum) opens at the message and offers the
    /// reaction's removal.
    private func openDeleteReaction() {
        let environment = self.environment
        let context = environment.context
        guard let messageId = environment.reactionSourceMessageId, let authorPeer = environment.userPeer, let navigationController = environment.navigationController else {
            return
        }
        let _ = (context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId),
            TelegramEngine.EngineData.Item.Messages.Message(id: messageId)
        )
        |> deliverOnMainQueue).startStandalone(next: { sourcePeer, sourceMessage in
            guard let sourcePeer, let sourceMessage, profileCanDeleteReaction(message: sourceMessage, authorId: authorPeer.id) else {
                return
            }
            let chatLocation: NavigateToChatControllerParams.Location
            if case let .channel(channel) = sourcePeer, channel.isForumOrMonoForum, let threadId = sourceMessage.threadId {
                chatLocation = .replyThread(ChatReplyThreadMessage(peerId: sourcePeer.id, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: channel.isMonoForum, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
            } else {
                chatLocation = .peer(sourcePeer)
            }
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: chatLocation, subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), keepStack: .always, useExisting: true, completion: { chatController in
                chatController.presentReactionDeletionOptions(author: authorPeer, messageId: messageId)
            }))
        })
    }

    /// Today's `openReport(.reaction)`: ban and report, or report the reaction, each with the police car's toast.
    private func openReportReaction() {
        let environment = self.environment
        let context = environment.context
        guard let sourceMessageId = environment.reactionSourceMessageId else {
            return
        }
        let reportedPeerId = environment.chatPeerId
        let presentationData = environment.presentationData
        let toastSucceeded: () -> Void = { [weak environment] in
            guard let environment else {
                return
            }
            environment.toast(.emoji(name: "PoliceCar", text: environment.presentationData.strings.Report_Succeed))
        }
        // Today's alert (master's ad784c6ff0): the options stacked.
        let alertController = AlertScreen(
            configuration: AlertScreen.Configuration(actionAlignment: .vertical),
            text: presentationData.strings.ReportPeer_ReportReaction_Text,
            actions: [
                .init(title: presentationData.strings.ReportPeer_ReportReaction_BanAndReport, type: .destructive, action: { [weak environment] in
                    guard let environment else {
                        return
                    }
                    environment.activeActionDisposable.set(context.engine.privacy.requestUpdatePeerIsBlocked(peerId: reportedPeerId, isBlocked: true, sourceMessageId: sourceMessageId).startStrict())
                    toastSucceeded()
                }),
                .init(title: presentationData.strings.ReportPeer_ReportReaction_Report, type: .generic, action: {
                    let _ = (context.engine.peers.reportPeerReaction(authorId: reportedPeerId, messageId: sourceMessageId)
                    |> deliverOnMainQueue).startStandalone(completed: {
                        toastSucceeded()
                    })
                }),
                .init(title: presentationData.strings.Common_Cancel)
            ],
            updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
        )
        environment.controller?.view.endEditing(true)
        environment.present(alertController, in: .window(.root))
    }

    // MARK: - Encryption key, contact

    private func openEncryptionKey() {
        let environment = self.environment
        guard let data = environment.data, let peer = data.peer, let fingerprint = data.encryptionKeyFingerprint else {
            return
        }
        environment.push(SecretChatKeyController(context: environment.context, fingerprint: fingerprint, peer: peer))
    }

    /// Today's `openAddContact`: the new-contact screen; once it completes the page treats the user as a contact until
    /// the data catches up.
    private func openAddContact() {
        let environment = self.environment
        let _ = (environment.fetchUserPeer()
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            let environment = self.environment
            openAddPersonContactImpl(context: environment.context, peerId: peer.id, pushController: { [weak environment] c in
                environment?.push(c)
            }, present: { [weak environment] c, a in
                environment?.controller?.present(c, in: .window(.root), with: a)
            }, completion: { [weak self] in
                self?.forceIsContact.set(true)
            })
        })
    }
}
