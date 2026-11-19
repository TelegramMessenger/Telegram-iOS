import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import UndoUI
import SettingsUI
import VerifyAlertController
import ProfileModel

/// An own bot's edit rows (slice 4b), ported from today's: Username (`editingOpenPublicLinkSetup`), the affiliate
/// program's setup (`editingOpenAffiliateProgram`'s own-bot branch), Verify Accounts (`editingOpenVerifyAccounts`), the
/// BotFather rows (`openPeerMention("botfather", …)`), the community's view, removal and adding
/// (`PeerInfoScreen.swift:3954-4292`).
final class ProfileBotEditHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    /// The screen's mention resolution (`ProfileMessageHandler.openPeerMention`: today's overlay, not-found alert and
    /// navigation).
    private let openPeerMention: (String, ChatControllerInteractionNavigateToPeer) -> Void

    init(environment: ProfileActionEnvironment, openPeerMention: @escaping (String, ChatControllerInteractionNavigateToPeer) -> Void) {
        self.environment = environment
        self.openPeerMention = openPeerMention
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .openBotUsername:
            self.openUsername()
        case .openBotAffiliateSetup:
            self.openAffiliateSetup()
        case .verifyBotAccounts:
            self.verifyAccounts()
        case let .openBotFather(start):
            self.openBotFather(start)
        case .openBotCommunity:
            self.openCommunity()
        case .removeBotFromCommunity:
            self.removeFromCommunity()
        case .addBotToCommunity:
            self.addToCommunity()
        default:
            return false
        }
        return true
    }

    private var bot: TelegramUser? {
        if case let .user(user) = self.environment.data?.peer, user.botInfo?.flags.contains(.canEdit) == true {
            return user
        }
        return nil
    }

    private func openUsername() {
        guard let bot = self.bot else {
            return
        }
        self.environment.push(usernameSetupController(context: self.environment.context, mode: .bot(bot.id)))
    }

    private func openAffiliateSetup() {
        let environment = self.environment
        let context = environment.context
        guard let bot = self.bot else {
            return
        }
        let _ = (context.sharedContext.makeAffiliateProgramSetupScreenInitialData(context: context, peerId: bot.id, mode: .editProgram)
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] initialData in
            guard let environment else {
                return
            }
            environment.push(context.sharedContext.makeAffiliateProgramSetupScreen(context: context, initialData: initialData))
        })
    }

    /// Today's flow: pick a chat; a verified one asks to remove the bot's verification, another to verify it with a
    /// description; the toast names the chat.
    private func verifyAccounts() {
        let environment = self.environment
        let context = environment.context
        guard let bot = self.bot, let cachedUserData = environment.data?.cachedData as? CachedUserData, let verifierSettings = cachedUserData.botInfo?.verifierSettings else {
            return
        }
        let botId = bot.id
        let iconPromise = Promise<TelegramMediaFile?>()
        iconPromise.set(context.engine.stickers.resolveInlineStickers(fileIds: [verifierSettings.iconFileId])
        |> map { $0.first?.value })

        let controller = context.sharedContext.makePeerSelectionController(
            PeerSelectionControllerParams(
                context: context,
                filter: [.excludeSecretChats, .excludeRecent, .excludeSavedMessages, .includeSelf, .doNotSearchMessages],
                hasContactSelector: false,
                title: environment.presentationData.strings.BotVerification_ChooseChat
            )
        )
        let presentToast: (EnginePeer, String) -> Void = { [weak environment] peer, text in
            guard let environment else {
                return
            }
            environment.controller?.present(UndoOverlayController(
                presentationData: environment.presentationData,
                content: .invitedToVoiceChat(context: context, peer: peer, title: nil, text: text, action: nil, duration: 5.0),
                elevatedLayout: false,
                action: { _ in return true }
            ), in: .window(.root))
        }
        controller.peerSelected = { [weak environment, weak controller] peer, _ in
            let _ = (iconPromise.get()
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak environment, weak controller] verifierIcon in
                guard let environment else {
                    return
                }
                let strings = environment.presentationData.strings
                if peer.verificationIconFileId != nil {
                    let removeController = removeVerificationAlertController(context: context, peer: peer, verifierSettings: verifierSettings, verifierIcon: verifierIcon, completion: { [weak controller] in
                        controller?.dismiss(animated: true)
                        let _ = (context.engine.peers.updateCustomVerification(botId: botId, peerId: peer.id, value: .disabled)
                        |> deliverOnMainQueue).startStandalone(completed: {
                            presentToast(peer, strings.BotVerification_Removed(peer.compactDisplayTitle).string)
                        })
                    })
                    controller?.present(removeController, in: .window(.root))
                } else {
                    let verifyController = verifyAlertController(context: context, updatedPresentationData: nil, peer: peer, verifierSettings: verifierSettings, verifierIcon: verifierIcon, apply: { [weak controller] value, entities in
                        controller?.dismiss(animated: true)
                        let _ = (context.engine.peers.updateCustomVerification(botId: botId, peerId: peer.id, value: .enabled(description: value, descriptionEntities: entities))
                        |> deliverOnMainQueue).startStandalone(completed: {
                            presentToast(peer, strings.BotVerification_Added(peer.compactDisplayTitle).string)
                        })
                    })
                    controller?.present(verifyController, in: .window(.root))
                }
            })
        }
        environment.push(controller)
    }

    /// BotFather's chat with the row's start payload, which the user sends with Start (`.interactive`); the comment's
    /// link opens the chat itself.
    private func openBotFather(_ start: ProfileBotFatherStart) {
        guard let bot = self.bot else {
            return
        }
        if let payload = profileBotFatherPayload(start, username: bot.addressName) {
            self.openPeerMention("botfather", .withBotStartPayload(ChatControllerInitialBotStart(payload: payload, behavior: .interactive)))
        } else {
            self.openPeerMention("botfather", .default)
        }
    }

    private func openCommunity() {
        let environment = self.environment
        guard let linked = environment.data?.linkedCommunityData else {
            return
        }
        environment.push(environment.context.sharedContext.makeCommunityViewScreen(context: environment.context, communityId: linked.peer.id, mode: .sheet))
    }

    private func addToCommunity() {
        let environment = self.environment
        guard let bot = self.bot else {
            return
        }
        environment.push(environment.context.sharedContext.makeCommunitiesScreen(context: environment.context, peerId: bot.id))
    }

    /// Today's alert, then the unlink; an error shows today's generic alert.
    private func removeFromCommunity() {
        let environment = self.environment
        let context = environment.context
        guard let bot = self.bot, let communityId = bot.linkedCommunityId else {
            return
        }
        let strings = environment.presentationData.strings
        let remove: () -> Void = { [weak environment] in
            guard let environment else {
                return
            }
            environment.activeActionDisposable.set((context.engine.peers.unlinkCommunityPeer(communityId: communityId, peerId: bot.id)
            |> deliverOnMainQueue).startStrict(error: { [weak environment] _ in
                guard let environment else {
                    return
                }
                environment.present(textAlertController(context: context, updatedPresentationData: environment.updatedPresentationData, title: nil, text: environment.presentationData.strings.Login_UnknownError, actions: [
                    TextAlertAction(type: .defaultAction, title: environment.presentationData.strings.Common_OK, action: {})
                ]), in: .window(.root))
            }))
        }
        environment.present(textAlertController(
            context: context,
            title: strings.Community_RemoveChat_Title,
            text: strings.Community_RemoveChat_Text,
            actions: [
                TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultDestructiveAction, title: strings.Community_RemoveChat_Remove, action: {
                    remove()
                })
            ]
        ), in: .window(.root))
    }
}
