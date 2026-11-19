import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import UndoUI
import AttachmentUI
import WebUI
import AgentConnectScreen
import StatisticsUI
import ProfileModel

/// A bot's flows (slice 4a), ported from today's: Stop (`PeerInfoScreenPerformButtonAction.swift:1309-1311`), the
/// privacy policy and the commands (`:493-553`, `performBotCommand`), Open App (`PeerInfoProfileItems.swift:289-318`),
/// the agent's connect screen, active provider and disconnection (`PeerInfoScreenAgentActions.swift`), the affiliate
/// program (`editingOpenAffiliateProgram`), the permission switches (`PeerInfoProfileItems.swift:545-581`), Add to Group
/// (`openAddBotToGroup`), the managing bot and the app footer's link.
final class ProfileBotHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .stopBot:
            self.stop()
        case let .openBotPrivacyPolicy(policy):
            self.openPrivacyPolicy(policy)
        case let .botCommand(command):
            self.perform(command: command)
        case .openBotApp:
            self.openApp()
        case .connectAgent:
            self.openAgentConnect()
        case let .setAgentActiveProvider(provider):
            self.setAgentActiveProvider(provider)
        case let .disconnectAgentProvider(provider):
            self.disconnectAgentProvider(provider)
        case .openAffiliateProgram:
            self.openAffiliateProgram()
        case let .setBotPermission(kind, isOn):
            self.setPermission(kind, isOn: isOn)
        case .addBotToGroup:
            self.addToGroup()
        case .inviteUsersToBot:
            self.inviteUsers()
        case .openManagingBot:
            self.openManagingBot()
        case let .openAppFooterLink(url):
            self.environment.context.sharedContext.applicationBindings.openUrl(url)
        case .openBotRevenue:
            self.openRevenue()
        case .openBotStarsRevenue:
            self.openStarsRevenue()
        default:
            return false
        }
        return true
    }

    private var botUser: TelegramUser? {
        if case let .user(user) = self.environment.data?.peer, user.botInfo != nil {
            return user
        }
        return nil
    }

    // MARK: - Header and menu

    /// Today's toast, then the bot is blocked (no confirmation, as today's bot branch of `updateBlocked`).
    private func stop() {
        let environment = self.environment
        let strings = environment.presentationData.strings
        environment.toast(.universal(animation: "anim_banned", scale: 0.066, colors: [:], title: strings.PeerInfo_BotBlockedTitle, text: strings.PeerInfo_BotBlockedText, customUndoText: nil, timeout: nil), animateInAsReplacement: true)
        environment.controller?.actionRouter.perform(.block)
    }

    private func openPrivacyPolicy(_ policy: ProfileBotPrivacyPolicy) {
        let environment = self.environment
        let url: String
        switch policy {
        case let .url(value):
            url = value
        case .defaultUrl:
            url = environment.presentationData.strings.WebApp_PrivacyPolicy_URL
        }
        environment.context.sharedContext.openExternalUrl(context: environment.context, urlContext: .generic, url: url, forceExternal: false, presentationData: environment.presentationData, navigationController: environment.navigationController, dismissInput: {})
    }

    /// Sends the command to the bot and opens its chat.
    private func perform(command: ProfileBotCommand) {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.data?.peer else {
            return
        }
        let text: String
        switch command {
        case .settings:
            text = "/settings"
        case .privacy:
            text = "/privacy"
        case .help:
            text = "/help"
        }
        let _ = enqueueMessages(account: context.account, peerId: peer.id, messages: [.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).startStandalone()
        if let navigationController = environment.navigationController {
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
        }
    }

    // MARK: - The about's button

    /// Brings back this bot's minimized app, else opens it.
    private func openApp() {
        let environment = self.environment
        let context = environment.context
        guard let user = self.botUser, let parentController = environment.controller else {
            return
        }
        if let navigationController = parentController.navigationController as? NavigationController, let minimizedContainer = navigationController.minimizedContainer {
            for controller in minimizedContainer.controllers {
                if let controller = controller as? AttachmentController, let mainController = controller.mainController as? WebAppController, mainController.botId == user.id && mainController.source == .generic {
                    navigationController.maximizeViewController(controller, animated: true)
                    return
                }
            }
        }
        context.sharedContext.openWebApp(
            context: context,
            parentController: parentController,
            updatedPresentationData: nil,
            botPeer: .user(user),
            chatPeer: nil,
            threadId: nil,
            buttonText: "",
            url: "",
            simple: true,
            source: .generic,
            skipTermsOfService: true,
            payload: nil,
            verifyAgeCompletion: nil
        )
    }

    // MARK: - Agent

    private func openAgentConnect() {
        let environment = self.environment
        guard let controller = environment.controller, let settingsContext = environment.data?.agentSettingsContext else {
            return
        }
        let botPeer = environment.data?.peer
        let screen = AgentConnectScreen(context: environment.context, settingsContext: settingsContext, completion: { [weak environment] provider in
            guard let environment else {
                return
            }
            let presentationData = environment.presentationData
            let botName = botPeer?.addressName.flatMap { "@\($0)" } ?? botPeer?.compactDisplayTitle ?? ""
            Queue.mainQueue().after(0.4, { [weak environment] in
                environment?.toast(.actionSucceeded(title: presentationData.strings.Agent_Connected_Title(provider.title).string, text: presentationData.strings.Agent_Connected_Text(botName).string, cancel: presentationData.strings.Agent_Connected_Start, destructive: false), action: { [weak environment] action in
                    if case .undo = action {
                        environment?.controller?.actionRouter.perform(.openChat)
                    }
                    return true
                })
            })
        })
        controller.push(screen)
    }

    private func setAgentActiveProvider(_ provider: String) {
        guard let settingsContext = self.environment.data?.agentSettingsContext, let settings = self.environment.data?.agentState?.settings, settings.keys.count > 1, settings.activeProvider != provider else {
            return
        }
        let _ = (settingsContext.setActiveProvider(provider)
        |> deliverOnMainQueue).startStandalone(error: { [weak self] _ in
            self?.presentAgentError()
        })
    }

    private func disconnectAgentProvider(_ provider: String) {
        guard let settingsContext = self.environment.data?.agentSettingsContext else {
            return
        }
        let _ = (settingsContext.disconnect(provider: provider)
        |> deliverOnMainQueue).startStandalone(error: { [weak self] _ in
            self?.presentAgentError()
        })
    }

    private func presentAgentError() {
        self.environment.toast(.info(title: nil, text: self.environment.presentationData.strings.Login_UnknownError, timeout: nil, customUndoText: nil), action: { _ in return true })
    }

    // MARK: - Affiliate program

    /// A running program: the bot's connection for the account, then the join screen (or the active program's, with its
    /// link). Own bots' setup is slice 4b's.
    private func openAffiliateProgram() {
        let environment = self.environment
        let context = environment.context
        guard let peer = self.botUser, let starRefProgram = (environment.data?.cachedData as? CachedUserData)?.starRefProgram, starRefProgram.endDate == nil else {
            return
        }
        let botPeerId = peer.id
        let copyLink: (EngineConnectedStarRefBotsContext.Item) -> Void = { [weak environment] result in
            UIPasteboard.general.string = result.url
            let presentationData = context.sharedContext.currentPresentationData.with({ $0 })
            environment?.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: presentationData.strings.AffiliateProgram_ToastLinkCopied_Title, text: presentationData.strings.AffiliateProgram_ToastLinkCopied_Text(formatPermille(result.commissionPermille), result.peer.compactDisplayTitle).string), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
        }
        environment.activeActionDisposable.set((context.engine.peers.getStarRefBotConnection(id: peer.id, targetId: context.account.peerId)
        |> deliverOnMainQueue).startStrict(next: { [weak environment] result in
            guard let environment else {
                return
            }
            let _ = (context.engine.data.get(
                TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)
            )
            |> deliverOnMainQueue).startStandalone(next: { [weak environment] accountPeer in
                guard let environment, let accountPeer else {
                    return
                }
                let mode: JoinAffiliateProgramScreenMode
                if let result {
                    mode = .active(JoinAffiliateProgramScreenMode.Active(
                        targetPeer: accountPeer,
                        bot: result,
                        copyLink: copyLink
                    ))
                } else {
                    mode = .join(JoinAffiliateProgramScreenMode.Join(
                        initialTargetPeer: accountPeer,
                        canSelectTargetPeer: true,
                        completion: { [weak environment] targetPeer in
                            let _ = (context.engine.peers.connectStarRefBot(id: targetPeer.id, botId: botPeerId)
                            |> deliverOnMainQueue).startStandalone(next: { [weak environment] bot in
                                environment?.push(context.sharedContext.makeAffiliateProgramJoinScreen(
                                    context: context,
                                    sourcePeer: bot.peer,
                                    commissionPermille: bot.commissionPermille,
                                    programDuration: bot.durationMonths,
                                    revenuePerUser: bot.participants == 0 ? 0.0 : Double(bot.revenue) / Double(bot.participants),
                                    mode: .active(JoinAffiliateProgramScreenMode.Active(
                                        targetPeer: targetPeer,
                                        bot: bot,
                                        copyLink: copyLink
                                    ))
                                ))
                            })
                        }
                    ))
                }
                environment.push(context.sharedContext.makeAffiliateProgramJoinScreen(
                    context: context,
                    sourcePeer: .user(peer),
                    commissionPermille: starRefProgram.commissionPermille,
                    programDuration: starRefProgram.durationMonths,
                    revenuePerUser: starRefProgram.dailyRevenuePerUser?.totalValue ?? 0.0,
                    mode: mode
                ))
            })
        }))
    }

    // MARK: - Permissions

    /// The emoji status asks the server and marks the permission requested; the others are the app's own state.
    private func setPermission(_ kind: ProfileBotPermissionKind, isOn: Bool) {
        let context = self.environment.context
        guard let user = self.botUser else {
            return
        }
        switch kind {
        case .emojiStatus:
            let _ = (context.engine.peers.toggleBotEmojiStatusAccess(peerId: user.id, enabled: isOn)
            |> deliverOnMainQueue).startStandalone()
            let _ = updateWebAppPermissionsStateInteractively(context: context, peerId: user.id) { current in
                var state = current ?? .empty
                state.emojiStatus = WebAppPermissionsState.EmojiStatus(isRequested: true)
                return state
            }.startStandalone()
        case .location:
            let _ = updateWebAppPermissionsStateInteractively(context: context, peerId: user.id) { current in
                var state = current ?? .empty
                state.location = WebAppPermissionsState.Location(isRequested: true, isAllowed: isOn)
                return state
            }.startStandalone()
        case .camera:
            let _ = updateWebAppPermissionsStateInteractively(context: context, peerId: user.id) { current in
                var state = current ?? .empty
                state.camera = WebAppPermissionsState.MediaAccess(isRequested: true, isAllowed: isOn)
                return state
            }.startStandalone()
        case .microphone:
            let _ = updateWebAppPermissionsStateInteractively(context: context, peerId: user.id) { current in
                var state = current ?? .empty
                state.microphone = WebAppPermissionsState.MediaAccess(isRequested: true, isAllowed: isOn)
                return state
            }.startStandalone()
        }
    }

    // MARK: - Balances

    /// Today's `editingOpenRevenue`: the channel statistics' monetization section on the bot's TON revenue.
    private func openRevenue() {
        let environment = self.environment
        guard let revenueContext = environment.data?.revenueStatsContext, let peerId = environment.data?.peer?.id else {
            return
        }
        environment.push(channelStatsController(context: environment.context, updatedPresentationData: environment.updatedPresentationData, peerId: peerId, section: .monetization, existingRevenueContext: revenueContext, boostStatus: nil))
    }

    /// Today's `editingOpenStars`: the Stars statistics on the bot's Stars revenue.
    private func openStarsRevenue() {
        let environment = self.environment
        guard let revenueContext = environment.data?.starsRevenueStatsContext, let peerId = environment.data?.peer?.id else {
            return
        }
        environment.push(environment.context.sharedContext.makeStarsStatisticsScreen(context: environment.context, peerId: peerId, revenueContext: revenueContext))
    }

    // MARK: - Groups

    /// Today's group picker for the bot (`openResolvedUrl(.groupBotStart)`).
    private func addToGroup() {
        let environment = self.environment
        let context = environment.context
        guard let controller = environment.controller, let user = self.botUser else {
            return
        }
        context.sharedContext.openResolvedUrl(.groupBotStart(peerId: user.id, payload: "", adminRights: nil, peerType: nil), context: context, urlContext: .generic, navigationController: controller.navigationController as? NavigationController, forceExternal: false, forceUpdate: false, openPeer: { _, _ in
        },
        sendFile: nil,
        sendSticker: nil,
        sendEmoji: nil,
        requestMessageActionUrlAuth: nil,
        joinVoiceChat: nil,
        present: { [weak controller] c, a in
            controller?.present(c, in: .window(.root), with: a)
        }, dismissInput: { [weak controller] in
            controller?.view.endEditing(true)
        }, contentContext: nil, progress: nil, completion: nil)
    }

    /// The owner's user picker for the bot (`openResolvedUrl(.botInvite)`, the `t.me/botinvite` link's flow).
    private func inviteUsers() {
        let environment = self.environment
        let context = environment.context
        guard let controller = environment.controller, let user = self.botUser else {
            return
        }
        context.sharedContext.openResolvedUrl(.botInvite(peerId: user.id), context: context, urlContext: .generic, navigationController: controller.navigationController as? NavigationController, forceExternal: false, forceUpdate: false, openPeer: { _, _ in
        },
        sendFile: nil,
        sendSticker: nil,
        sendEmoji: nil,
        requestMessageActionUrlAuth: nil,
        joinVoiceChat: nil,
        present: { [weak controller] c, a in
            controller?.present(c, in: .window(.root), with: a)
        }, dismissInput: { [weak controller] in
            controller?.view.endEditing(true)
        }, contentContext: nil, progress: nil, completion: nil)
    }

    /// The managed-by footer's link: the managing bot's profile.
    private func openManagingBot() {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.data?.managedByBot else {
            return
        }
        Task { @MainActor [weak environment] in
            context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: environment?.controller, push: { infoController in
                environment?.push(infoController)
            })
        }
    }
}
