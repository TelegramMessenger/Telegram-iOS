import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import SettingsUI
import PeerInfoStoryGridScreen
import CallListUI
import ContactListUI
import PassportUI
import AccountUtils
import OverlayStatusController
import PremiumUI
import PresentationDataUtils
import PasswordSetupUI
import InstantPageCache
import WalletContext
import UndoUI
import PeerNameColorScreen
import SettingsModel

/// Where a Settings row (or one of its actions) goes: today's `PeerInfoSettingsSection` (`PeerInfoScreen.swift`), for
/// the Settings tab.
enum SettingsDestination {
    case avatar
    case edit
    case proxy
    case profile
    case stories
    case savedMessages
    case recentCalls
    case contacts
    case devices
    case chatFolders
    case notificationsAndSounds
    case privacyAndSecurity
    case passwordSetup
    case dataAndStorage
    case appearance
    case language
    case premium
    case premiumGift
    case giftMarket
    case stickers
    case passport
    case watch
    case support
    case faq
    case tips
    case phoneNumber
    case username
    case addAccount
    case logout
    case rememberPassword
    case emojiStatus
    case profileColor
    case powerSaving
    case businessSetup
    case premiumManagement
    case stars
    case ton
    case wallet
}

/// Today's Settings destinations (`PeerInfoScreenSettingsActions.swift`'s `openSettings(section:)`, ported to the Settings
/// v2 controller; its cites are that file's). Each keeps today's push style (Q §4.11): a "trim push" replaces what is
/// above the tab (on iPad, without the animation for a page), a plain push stacks.
extension SettingsScreen {
    private var presentationData: PresentationData {
        return self.context.sharedContext.currentPresentationData.with { $0 }
    }

    /// Today's frozen-account check: a frozen account sees the freeze screen instead of the action.
    func presentAccountFrozenInfoIfNeeded(delay: Bool = false) -> Bool {
        if self.context.isFrozen {
            let present = { [weak self] in
                guard let self else {
                    return
                }
                self.push(self.context.sharedContext.makeAccountFreezeInfoScreen(context: self.context))
            }
            if delay {
                Queue.mainQueue().after(0.3) {
                    present()
                }
            } else {
                present()
            }
            return true
        }
        return false
    }

    /// Today's trim push (PSA:24-53): what is above the Settings tab goes, then `c`; on a regular width a page replaces the
    /// detail without the animation.
    private func trimPush(_ c: ViewController) {
        guard let navigationController = self.navigationController as? NavigationController else {
            return
        }
        var updatedControllers = navigationController.viewControllers
        for controller in navigationController.viewControllers.reversed() {
            if controller !== self && !(controller is TabBarController) {
                updatedControllers.removeLast()
            } else {
                break
            }
        }
        updatedControllers.append(c)
        var animated = true
        if let layout = self.currentlyAppliedLayout, case .regular = layout.metrics.widthClass {
            switch c.navigationPresentation {
            case .default, .master:
                animated = false
            case .modal, .flatModal, .standaloneModal, .standaloneFlatModal, .modalInLargeLayout, .modalInCompactLayout:
                break
            }
        }
        navigationController.setViewControllers(updatedControllers, animated: animated)
    }

    func openSettings(_ destination: SettingsDestination) {
        let context = self.context
        switch destination {
        case .avatar:
            self.openAvatarForEditing()
        case .edit:
            self.activateEdit()
        case .proxy:
            self.push(proxySettingsController(context: context))
        case .profile:
            guard let peer = self.currentData?.peer else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                context.sharedContext.pushPeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .myProfile, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil, source: self, push: { [weak self] controller in
                    self?.push(controller)
                })
            }
        case .stories:
            self.trimPush(PeerInfoStoryGridScreen(context: context, peerId: context.account.peerId, scope: .saved))
        case .savedMessages:
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                guard let self, let peer, let navigationController = self.navigationController as? NavigationController else {
                    return
                }
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
            })
        case .recentCalls:
            self.trimPush(CallListController(context: context, mode: .navigation))
        case .contacts:
            self.trimPush(ContactsController(context: context, mode: .navigation))
        case .devices:
            let _ = (self.activeSessionsContextAndCount.get()
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] activeSessionsContextAndCount in
                if let self, let (activeSessionsContext, _, webSessionsContext) = activeSessionsContextAndCount {
                    self.trimPush(recentSessionsController(context: context, activeSessionsContext: activeSessionsContext, webSessionsContext: webSessionsContext, websitesOnly: false))
                }
            })
        case .chatFolders:
            self.trimPush(context.sharedContext.makeFilterSettingsController(context: context, modal: false, scrollToTags: false, dismissed: nil))
        case .notificationsAndSounds:
            if let settings = self.currentData?.globalSettings {
                self.trimPush(notificationsAndSoundsController(context: context, exceptionsList: settings.notificationExceptions))
            }
        case .privacyAndSecurity:
            if let settings = self.currentData?.globalSettings {
                let _ = (combineLatest(self.blockedPeers.get(), self.hasTwoStepAuth.get())
                |> take(1)
                |> deliverOnMainQueue).startStandalone(next: { [weak self] blockedPeersContext, hasTwoStepAuth in
                    guard let self else {
                        return
                    }
                    let loginEmailPattern = self.twoStepAuthData.get() |> map { data -> String? in
                        return data?.loginEmailPattern
                    }
                    self.trimPush(privacyAndSecurityController(context: context, initialSettings: settings.privacySettings, updatedSettings: { [weak self] settings in
                        self?.privacySettings.set(.single(settings))
                    }, updatedBlockedPeers: { [weak self] blockedPeersContext in
                        self?.blockedPeers.set(.single(blockedPeersContext))
                    }, updatedHasTwoStepAuth: { [weak self] hasTwoStepAuthValue in
                        self?.hasTwoStepAuth.set(.single(hasTwoStepAuthValue))
                    }, focusOnItemTag: nil, activeSessionsContext: settings.activeSessionsContext, webSessionsContext: settings.webSessionsContext, blockedPeersContext: blockedPeersContext, hasTwoStepAuth: hasTwoStepAuth, loginEmailPattern: loginEmailPattern, updatedTwoStepAuthData: { [weak self] in
                        self?.twoStepAuthData.set(
                            context.engine.auth.twoStepAuthData()
                            |> map(Optional.init)
                            |> `catch` { _ -> Signal<TwoStepAuthData?, NoError> in
                                return .single(nil)
                            }
                        )
                    }, requestPublicPhotoSetup: { [weak self] completion in
                        self?.openAvatarForEditing(isFallback: true, completion: completion)
                    }, requestPublicPhotoRemove: { [weak self] completion in
                        self?.openAvatarRemoval(isFallback: true, completion: completion)
                    }))
                })
            }
        case .passwordSetup:
            // Today's: the suggestion is dismissed 0.6 s after the screen opens, set up or not (Q §10 #9, kept).
            DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.6, execute: {
                let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupPassword.id).startStandalone()
            })
            self.trimPush(context.sharedContext.makeSetupTwoFactorAuthController(context: context))
        case .dataAndStorage:
            self.trimPush(dataAndStorageController(context: context))
        case .appearance:
            self.trimPush(themeSettingsController(context: context))
        case .language:
            self.trimPush(LocalizationListController(context: context))
        case .premium:
            self.push(context.sharedContext.makePremiumIntroController(context: context, source: .settings, forceDark: false, dismissed: nil))
        case .giftMarket:
            guard !self.presentAccountFrozenInfoIfNeeded() else {
                return
            }
            self.push(context.sharedContext.makeGiftMarketController(context: context, linkParameters: nil))
        case .premiumGift:
            guard !self.presentAccountFrozenInfoIfNeeded() else {
                return
            }
            let _ = (context.account.stateManager.contactBirthdays
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] birthdays in
                self?.push(context.sharedContext.makePremiumGiftController(context: context, source: .settings(birthdays), completion: nil))
            })
        case .stickers:
            if let settings = self.currentData?.globalSettings {
                self.trimPush(installedStickerPacksController(context: context, mode: .general, archivedPacks: settings.archivedStickerPacks, updatedPacks: { [weak self] packs in
                    self?.archivedPacks.set(.single(packs))
                }))
            }
        case .passport:
            self.push(SecureIdAuthController(context: context, mode: .list))
        case .watch:
            self.trimPush(watchSettingsController(context: context))
        case .support:
            let presentationData = self.presentationData
            let supportPeer = Promise<EnginePeer.Id?>()
            supportPeer.set(context.engine.peers.supportPeerId())
            self.present(textAlertController(context: context, updatedPresentationData: nil, title: nil, text: presentationData.strings.Settings_FAQ_Intro, actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Settings_FAQ_Button, action: { [weak self] in
                    self?.openFaq()
                }), TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.supportPeerDisposable.set((supportPeer.get() |> take(1) |> deliverOnMainQueue).startStrict(next: { [weak self] peerId in
                        if let self, let peerId {
                            self.trimPush(context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil))
                        }
                    }))
                })]), in: .window(.root))
        case .faq:
            self.openFaq()
        case .tips:
            self.openTips()
        case .phoneNumber:
            guard !self.presentAccountFrozenInfoIfNeeded() else {
                return
            }
            if case let .user(user) = self.currentData?.peer, let phoneNumber = user.phone {
                let introController = PrivacyIntroController(context: context, mode: .changePhoneNumber(phoneNumber), proceedAction: { [weak self] in
                    if let navigationController = self?.navigationController as? NavigationController {
                        navigationController.replaceTopController(ChangePhoneNumberController(context: context), animated: true)
                    }
                })
                self.trimPush(introController)
            }
        case .username:
            guard !self.presentAccountFrozenInfoIfNeeded() else {
                return
            }
            self.trimPush(usernameSetupController(context: context))
        case .addAccount:
            self.addAccount()
        case .logout:
            if case let .user(user) = self.currentData?.peer, let phoneNumber = user.phone, let navigationController = self.navigationController as? NavigationController {
                self.push(logoutOptionsController(context: context, navigationController: navigationController, canAddAccounts: true, phoneNumber: phoneNumber))
            }
        case .rememberPassword:
            let controller = TwoFactorDataInputScreen(sharedContext: context.sharedContext, engine: .authorized(context.engine), mode: .rememberPassword(doneText: self.presentationData.strings.TwoFactorSetup_Done_Action), stateUpdated: { _ in
            }, presentation: .modalInLargeLayout)
            controller.twoStepAuthSettingsController = { configuration in
                return twoStepVerificationUnlockSettingsController(context: context, mode: .access(intro: false, data: .single(TwoStepVerificationUnlockSettingsControllerData.access(configuration: TwoStepVerificationAccessConfiguration(configuration: configuration, password: nil)))))
            }
            controller.passwordRemembered = {
                let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.validatePassword.id).startStandalone()
            }
            self.trimPush(controller)
        case .emojiStatus:
            self.openEmojiStatusSetup()
        case .profileColor:
            guard !self.presentAccountFrozenInfoIfNeeded() else {
                return
            }
            self.push(UserAppearanceScreen(context: context, updatedPresentationData: nil))
        case .powerSaving:
            self.trimPush(energySavingSettingsScreen(context: context))
        case .businessSetup:
            guard !self.presentAccountFrozenInfoIfNeeded() else {
                return
            }
            self.trimPush(context.sharedContext.makeBusinessSetupScreen(context: context))
        case .premiumManagement:
            let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
            let url = premiumConfiguration.subscriptionManagementUrl
            guard !url.isEmpty else {
                return
            }
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: !url.hasPrefix("tg://") && !url.contains("?start="), presentationData: self.presentationData, navigationController: self.navigationController as? NavigationController, dismissInput: {})
        case .stars:
            if let starsContext = self.starsContext {
                self.trimPush(context.sharedContext.makeStarsTransactionsScreen(context: context, starsContext: starsContext))
            }
        case .ton:
            if let tonContext = self.tonContext {
                self.trimPush(context.sharedContext.makeStarsTransactionsScreen(context: context, starsContext: tonContext))
            }
        case .wallet:
            guard WalletConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).isAvailable else {
                // `wallet_available` can be stale: the server is asked once before saying so (e777572b6c).
                if self.isRefreshingWalletAvailability {
                    return
                }
                self.isRefreshingWalletAvailability = true
                let _ = (context.engine.accountData.refreshedAppConfiguration()
                |> map(Optional.init)
                |> timeout(5.0, queue: Queue.mainQueue(), alternate: .single(nil))
                |> deliverOnMainQueue).start(next: { [weak self] appConfiguration in
                    guard let self else {
                        return
                    }
                    self.isRefreshingWalletAvailability = false
                    if let appConfiguration, WalletConfiguration.with(appConfiguration: appConfiguration).isAvailable {
                        let _ = context.currentAppConfiguration.swap(appConfiguration)
                        self.trimPush(context.sharedContext.makeWalletScreen(context: context))
                    } else {
                        self.present(UndoOverlayController(presentationData: self.presentationData, content: .info(title: nil, text: self.presentationData.strings.Wallet_Unavailable, timeout: nil, customUndoText: nil), action: { _ in return false }), in: .window(.root))
                    }
                })
                return
            }
            self.trimPush(context.sharedContext.makeWalletScreen(context: context))
        }
    }

    /// Today's Add Account (PSA:225-263): the Premium limit screen at the limit (`settingsAddAccountLimit`), else a new
    /// authorization.
    func addAccount() {
        let context = self.context
        let _ = (activeAccountsAndPeers(context: context)
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { accountAndPeer, accountsAndPeers in
            let current = SettingsAccountKind(isPremium: accountAndPeer?.1.isPremium == true, isTest: context.account.testingEnvironment)
            let others = accountsAndPeers.map { SettingsAccountKind(isPremium: $0.1.isPremium, isTest: $0.0.account.testingEnvironment) }
            let limit = settingsAddAccountLimit(current: current, others: others)
            if limit.reached {
                var replaceImpl: ((ViewController) -> Void)?
                let controller = PremiumLimitScreen(context: context, subject: .accounts, count: Int32(limit.count), action: {
                    let controller = PremiumIntroScreen(context: context, source: .accounts)
                    replaceImpl?(controller)
                    return true
                })
                replaceImpl = { [weak controller] c in
                    controller?.replace(with: c)
                }
                if let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController {
                    navigationController.pushViewController(controller)
                }
            } else {
                context.sharedContext.beginNewAuth(testingEnvironment: context.account.testingEnvironment)
            }
        })
    }

    func setupFaqIfNeeded() {
        if !self.didSetCachedFaq {
            self.cachedFaq.set(.single(nil) |> then(cachedFaqInstantPage(context: self.context) |> map(Optional.init)))
            self.didSetCachedFaq = true
        }
    }

    /// Today's FAQ (PSA:347-381): the cached instant page, a loading overlay after 0.15 s.
    func openFaq(anchor: String? = nil) {
        self.setupFaqIfNeeded()
        let presentationData = self.presentationData
        let progressSignal = Signal<Never, NoError> { [weak self] subscriber in
            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
            self?.present(controller, in: .window(.root))
            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async() {
                    controller?.dismiss()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.15, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()
        let _ = (self.cachedFaq.get()
        |> filter { $0 != nil }
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] resolvedUrl in
            progressDisposable.dispose()
            guard let self, var resolvedUrl else {
                return
            }
            if case let .instantView(webPage, _) = resolvedUrl, let customAnchor = anchor {
                resolvedUrl = .instantView(webPage, customAnchor)
            }
            self.context.sharedContext.openResolvedUrl(resolvedUrl, context: self.context, urlContext: .generic, navigationController: self.navigationController as? NavigationController, forceExternal: false, forceUpdate: false, openPeer: { _, _ in
            }, sendFile: nil, sendSticker: nil, sendEmoji: nil, requestMessageActionUrlAuth: nil, joinVoiceChat: nil, present: { [weak self] controller, _ in
                self?.push(controller)
            }, dismissInput: {}, contentContext: nil, progress: nil, completion: nil)
        })
    }

    /// Today's Telegram Features (PSA:383-403): the tips channel by its username.
    func openTips() {
        let presentationData = self.presentationData
        let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
        self.present(controller, in: .window(.root))
        let context = self.context
        let navigationController = self.navigationController as? NavigationController
        self.tipsPeerDisposable.set((context.engine.peers.resolvePeerByName(name: presentationData.strings.Settings_TipsUsername, referrer: nil)
        |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            guard case let .result(result) = result else {
                return .complete()
            }
            return .single(result)
        }
        |> deliverOnMainQueue).startStrict(next: { [weak controller] peer in
            controller?.dismiss()
            if let peer, let navigationController {
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
            }
        }))
    }
}
