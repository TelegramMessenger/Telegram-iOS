import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import PresentationDataUtils
import UndoUI
import TooltipUI
import TelegramNotices
import LanguageSuggestionUI
import PasswordSetupUI
import ChatListUI

/// The once-per-screen prompts' state (`ChatListControllerImpl`'s `didSuggest…` flags and their disposables).
final class ChatListV2LifecycleState {
    var powerSavingMonitoringDisposable: Disposable?
    var didSuggestLocalization = false
    let suggestLocalizationDisposable = MetaDisposable()
    let suggestAutoarchiveDisposable = MetaDisposable()
    let dismissAutoarchiveDisposable = MetaDisposable()
    var didSuggestAutoarchive = false
    var didSuggestLoginEmailSetup = false
    var didSuggestLoginPasskeySetup = false
    var processedFeaturedFilters = false
    let featuredFiltersDisposable = MetaDisposable()
    /// Downloads exist (the search shows its Downloads tab), from `chatListDownloadsState`.
    var hasDownloads = false
    var activeDownloadsDisposable: Disposable?
    var clearUnseenDownloadsTimer: SwiftSignalKit.Timer?

    deinit {
        self.activeDownloadsDisposable?.dispose()
        self.clearUnseenDownloadsTimer?.invalidate()
        self.powerSavingMonitoringDisposable?.dispose()
        self.suggestLocalizationDisposable.dispose()
        self.suggestAutoarchiveDisposable.dispose()
        self.dismissAutoarchiveDisposable.dispose()
        self.featuredFiltersDisposable.dispose()
    }
}

// What the screen does as it appears, copied from `ChatListControllerImpl.viewDidAppear` (CLC:2240-2708, reference 2.2):
// the low-battery power-saving toast, and on the root only the language suggestion, the server's suggestions (login
// email, passkey, auto-archive) once each, the forced password setup after 1 s, the empty list's tooltip after 2 s and
// the folders tooltip over the tab icon. The passcode lock tooltip (CLC:2350-2375) is not ported: the old screen gates it
// off (`!"".isEmpty`). `onDidAppear` is not either: nothing sets it.
extension ChatListV2Screen {
    func runAppearancePrompts() {
        let lifecycle = self.lifecycle
        if lifecycle.powerSavingMonitoringDisposable == nil {
            lifecycle.powerSavingMonitoringDisposable = (self.context.sharedContext.automaticMediaDownloadSettings
            |> mapToSignal { settings -> Signal<Bool, NoError> in
                return automaticEnergyUsageShouldBeOn(settings: settings)
            }
            |> distinctUntilChanged).startStrict(next: { [weak self] isPowerSavingEnabled in
                guard let self else {
                    return
                }
                // Shared with the chat screen, so only one screen toasts a transition.
                let previousValue = ChatListControllerImpl.sharedPreviousPowerSavingEnabled
                ChatListControllerImpl.sharedPreviousPowerSavingEnabled = isPowerSavingEnabled
                if isPowerSavingEnabled != previousValue && previousValue != nil && isPowerSavingEnabled {
                    let batteryLevel = UIDevice.current.batteryLevel
                    if batteryLevel > 0.0 && self.view.window != nil, let percentage = batteryPercentage(level: batteryLevel) {
                        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                        self.dismissAllUndoControllers()
                        self.present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: "lowbattery_30", scale: 1.0, colors: [:], title: presentationData.strings.PowerSaving_AlertEnabledTitle, text: presentationData.strings.PowerSaving_AlertEnabledText("\(percentage)").string, customUndoText: presentationData.strings.PowerSaving_AlertEnabledAction, timeout: 5.0), elevatedLayout: false, action: { [weak self] action in
                            if case .undo = action, let self {
                                let _ = updateMediaDownloadSettingsInteractively(accountManager: self.context.sharedContext.accountManager, { settings in
                                    var settings = settings
                                    settings.energyUsageSettings.activationThreshold = 4
                                    return settings
                                }).startStandalone()
                            }
                            return false
                        }), in: .current)
                    }
                }
            })
        }

        guard case .chatList(.root) = self.location, !self.isSideList, !self.previewing else {
            return
        }

        #if DEBUG
        DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 1.0, execute: { [weak self] in
            guard let self else {
                return
            }
            let count = ChatControllerCount.with({ $0 })
            if count > 1 {
                self.present(textAlertController(context: self.context, title: "", text: "ChatControllerCount \(count)", actions: [TextAlertAction(type: .defaultAction, title: "OK", action: {})]), in: .window(.root))
            }
        })
        #endif

        if !lifecycle.didSuggestLocalization {
            lifecycle.didSuggestLocalization = true
            self.suggestLocalization()
            self.suggestServerProvidedSetup()
            self.suggestForcedPasswordSetup()
            self.displayEmptyListTooltipIfNeeded()
        }

        self.displayFeaturedFoldersTooltipIfNeeded()
    }

    private func suggestLocalization() {
        let context = self.context
        let suggestedLocalization = context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.SuggestedLocalization())
        let signal = combineLatest(
            context.sharedContext.accountManager.transaction { transaction -> String in
                let languageCode: String
                if let current = transaction.getSharedData(SharedDataKeys.localizationSettings)?.get(LocalizationSettings.self) {
                    let code = current.primaryComponent.languageCode
                    let rawSuffix = "-raw"
                    if code.hasSuffix(rawSuffix) {
                        languageCode = String(code.dropLast(rawSuffix.count))
                    } else {
                        languageCode = code
                    }
                } else {
                    languageCode = "en"
                }
                return languageCode
            },
            suggestedLocalization
        )
        |> mapToSignal({ value -> Signal<(String, SuggestedLocalizationInfo)?, NoError> in
            guard let suggestedLocalization = value.1, !suggestedLocalization.isSeen && suggestedLocalization.languageCode != "en" && suggestedLocalization.languageCode != value.0 else {
                return .single(nil)
            }
            return context.engine.localization.suggestedLocalizationInfo(languageCode: suggestedLocalization.languageCode, extractKeys: LanguageSuggestionControllerStrings.keys)
            |> map({ suggestedLocalization -> (String, SuggestedLocalizationInfo)? in
                return (value.0, suggestedLocalization)
            })
        })
        self.lifecycle.suggestLocalizationDisposable.set((signal |> deliverOnMainQueue).startStrict(next: { [weak self] suggestedLocalization in
            guard let self, let (currentLanguageCode, suggestedLocalization) = suggestedLocalization else {
                return
            }
            if let controller = languageSuggestionController(context: self.context, suggestedLocalization: suggestedLocalization, currentLanguageCode: currentLanguageCode, openSelection: { [weak self] in
                if let self {
                    let controller = self.context.sharedContext.makeLocalizationListController(context: self.context)
                    (self.navigationController as? NavigationController)?.pushViewController(controller)
                }
            }) {
                self.present(controller, in: .window(.root))
                let _ = self.context.engine.localization.markSuggestedLocalizationAsSeenInteractively(languageCode: suggestedLocalization.languageCode).startStandalone()
            }
        }))
    }

    /// The server's suggestions in priority order, each once: login email setup, passkey setup, auto-archive.
    private func suggestServerProvidedSetup() {
        self.lifecycle.suggestAutoarchiveDisposable.set((self.context.engine.notices.getServerProvidedSuggestions()
        |> deliverOnMainQueue).startStrict(next: { [weak self] values in
            guard let self else {
                return
            }
            let context = self.context
            let lifecycle = self.lifecycle
            if values.contains(.setupLoginEmail) || values.contains(.setupLoginEmailBlocking) {
                if lifecycle.didSuggestLoginEmailSetup {
                    return
                }
                lifecycle.didSuggestLoginEmailSetup = true
                let _ = (context.engine.notices.getServerProvidedSuggestions(reload: true)
                |> deliverOnMainQueue).startStandalone(next: { [weak self] currentValues in
                    guard let self, currentValues.contains(.setupLoginEmail) || currentValues.contains(.setupLoginEmailBlocking) else {
                        return
                    }
                    if let navigationController = self.navigationController as? NavigationController {
                        let blocking = currentValues.contains(.setupLoginEmailBlocking)
                        let controller = self.context.sharedContext.makeLoginEmailSetupController(context: self.context, blocking: blocking, emailPattern: nil, canAutoDismissIfNeeded: true, navigationController: navigationController, completion: {
                            let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: blocking ? ServerProvidedSuggestion.setupLoginEmailBlocking.id : ServerProvidedSuggestion.setupLoginEmail.id).startStandalone()
                        }, dismiss: {
                            if !blocking {
                                let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupLoginEmail.id).startStandalone()
                            }
                        })
                        if let layout = self.currentContainerLayout, layout.metrics.isTablet {
                            controller.navigationPresentation = .standaloneFlatModal
                        } else {
                            controller.navigationPresentation = .flatModal
                        }
                        navigationController.pushViewController(controller)
                    }
                })
                return
            }

            if values.contains(.setupPasskey) {
                if lifecycle.didSuggestLoginPasskeySetup {
                    return
                }
                lifecycle.didSuggestLoginPasskeySetup = true
                let _ = (context.engine.notices.getServerProvidedSuggestions(reload: true)
                |> deliverOnMainQueue).startStandalone(next: { [weak self] currentValues in
                    guard let self, currentValues.contains(.setupPasskey) else {
                        return
                    }
                    Task { @MainActor [weak self] in
                        guard let self else {
                            return
                        }
                        let passkeysData = await self.context.engine.auth.passkeysData().get()
                        if !passkeysData.isEmpty {
                            return
                        }
                        if let navigationController = self.navigationController as? NavigationController {
                            let controller = self.context.sharedContext.makePasskeySetupController(context: self.context, displaySkip: true, navigationController: navigationController, completion: {
                                let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupPasskey.id).startStandalone()
                            }, dismiss: {
                                let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupPasskey.id).startStandalone()
                            })
                            navigationController.pushViewController(controller)
                        }
                    }
                })
                return
            }

            if lifecycle.didSuggestAutoarchive {
                return
            }
            if !values.contains(.autoarchivePopular) {
                return
            }
            lifecycle.didSuggestAutoarchive = true
            let presentationData = self.presentationData
            self.present(textAlertController(context: self.context, title: presentationData.strings.ChatList_AutoarchiveSuggestion_Title, text: presentationData.strings.ChatList_AutoarchiveSuggestion_Text, actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.lifecycle.dismissAutoarchiveDisposable.set(self.context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.autoarchivePopular.id).startStrict())
                }),
                TextAlertAction(type: .defaultAction, title: presentationData.strings.ChatList_AutoarchiveSuggestion_OpenSettings, action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.lifecycle.dismissAutoarchiveDisposable.set(self.context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.autoarchivePopular.id).startStrict())
                    self.push(self.context.sharedContext.makePrivacyAndSecurityController(context: self.context))
                })
            ], actionLayout: .vertical, parseMarkdown: true), in: .window(.root))
        }))
    }

    /// The forced password setup, a second after the screen appears, while its notice is set.
    private func suggestForcedPasswordSetup() {
        let context = self.context
        Queue.mainQueue().after(1.0, { [weak self] in
            guard let self else {
                return
            }
            // At sign-up the SIM sheet goes first (SIM binding, India): its entry is cleared once the sheet closes or will
            // not show.
            let engine = self.context.engine
            let accountPeerId = self.context.account.peerId
            let _ = ((engine.data.subscribe(TelegramEngine.EngineData.Item.Notices.Notice(key: ApplicationSpecificNotice.simBindingSignUpKey()))
            |> filter { $0 == nil }
            |> take(1)
            |> mapToSignal { _ in
                return engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: accountPeerId),
                    TelegramEngine.EngineData.Item.Notices.Notice(key: ApplicationSpecificNotice.forcedPasswordSetupKey())
                )
            })
            |> map { peer, entry -> (phoneNumber: String?, notice: Int32?) in
                var phoneNumber: String?
                if case let .user(user) = peer {
                    phoneNumber = user.phone
                }
                return (phoneNumber, entry?.get(ApplicationSpecificCounterNotice.self)?.value)
            }
            |> deliverOnMainQueue).startStandalone(next: { [weak self] phoneNumber, value in
                guard let self, let value else {
                    return
                }
                let presentationData = self.presentationData
                let controller = TwoFactorAuthSplashScreen(sharedContext: context.sharedContext, engine: .authorized(self.context.engine), mode: .intro(.init(
                    title: presentationData.strings.ForcedPasswordSetup_Intro_Title,
                    text: presentationData.strings.ForcedPasswordSetup_Intro_Text,
                    actionText: presentationData.strings.ForcedPasswordSetup_Intro_Action,
                    doneText: presentationData.strings.ForcedPasswordSetup_Intro_DoneAction,
                    phoneNumber: phoneNumber
                )))
                controller.dismissConfirmation = { [weak self, weak controller] _ in
                    guard let self, let controller else {
                        return true
                    }
                    let presentationData = self.presentationData
                    controller.present(textAlertController(context: self.context, title: presentationData.strings.ForcedPasswordSetup_Intro_DismissTitle, text: presentationData.strings.ForcedPasswordSetup_Intro_DismissText(value), actions: [
                        TextAlertAction(type: .genericAction, title: presentationData.strings.ForcedPasswordSetup_Intro_DismissActionCancel, action: {
                        }),
                        TextAlertAction(type: .destructiveAction, title: presentationData.strings.ForcedPasswordSetup_Intro_DismissActionOK, action: { [weak self, weak controller] in
                            if let self {
                                let _ = ApplicationSpecificNotice.setForcedPasswordSetup(engine: self.context.engine, reloginDaysTimeout: nil).startStandalone()
                            }
                            controller?.dismiss()
                        })
                    ], parseMarkdown: true), in: .window(.root))
                    return false
                }
                self.push(controller)
            })
        })
    }

    /// Two seconds after the screen appears, a tooltip on Compose while the list shows its contacts section (a short
    /// list; the old screen found the section header among the list's item nodes).
    private func displayEmptyListTooltipIfNeeded() {
        Queue.mainQueue().after(2.0, { [weak self] in
            guard let self else {
                return
            }
            let hasEmptyMark = self.shared.rootPageData.current?.entries.contains(where: { entry in
                if case .SectionHeader = entry {
                    return true
                }
                return false
            }) ?? false
            guard hasEmptyMark, let componentView = self.chatListHeaderView(), let rightButtonView = componentView.rightButtonViews["compose"] else {
                return
            }
            let absoluteFrame = rightButtonView.convert(rightButtonView.bounds, to: self.view)
            let text: String = self.presentationData.strings.ChatList_EmptyListTooltip
            let tooltipController = TooltipController(content: .text(text), baseFontSize: self.presentationData.listsFontSize.baseDisplaySize, timeout: 30.0, dismissByTapOutside: true, dismissImmediatelyOnLayoutUpdate: true, padding: 6.0, innerPadding: UIEdgeInsets(top: 2.0, left: 3.0, bottom: 2.0, right: 3.0))
            self.present(tooltipController, in: .current, with: TooltipControllerPresentationArguments(sourceNodeAndRect: { [weak self] in
                guard let self else {
                    return nil
                }
                return (self.displayNode, absoluteFrame.insetBy(dx: 4.0, dy: 8.0).offsetBy(dx: 4.0, dy: -1.0))
            }))
        })
    }

    /// The folders tooltip over the Chats tab icon, at most twice per install and only without folders (featured
    /// folders not yet seen).
    private func displayFeaturedFoldersTooltipIfNeeded() {
        let lifecycle = self.lifecycle
        if lifecycle.processedFeaturedFilters {
            return
        }
        let initializedFeatured = self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.chatListFiltersFeaturedState))
        |> mapToSignal { view -> Signal<Bool, NoError> in
            if let entry = view?.get(ChatListFiltersFeaturedState.self) {
                return .single(!entry.filters.isEmpty && !entry.isSeen)
            } else {
                return .complete()
            }
        }
        |> take(1)
        let initializedFilters = self.context.engine.peers.updatedChatListFiltersInfo()
        |> mapToSignal { (filters, isInitialized) -> Signal<Bool, NoError> in
            if isInitialized {
                return .single(!filters.isEmpty)
            } else {
                return .complete()
            }
        }
        |> take(1)
        lifecycle.featuredFiltersDisposable.set((
            combineLatest(initializedFeatured, initializedFilters)
            |> take(1)
            |> delay(1.0, queue: .mainQueue())
            |> deliverOnMainQueue
        ).startStrict(next: { [weak self] hasFeatured, hasFilters in
            guard let self else {
                return
            }
            self.lifecycle.processedFeaturedFilters = true
            guard hasFeatured, self.currentContainerLayout != nil, self.parent is TabBarController else {
                return
            }
            let _ = (ApplicationSpecificNotice.incrementChatFolderTips(accountManager: self.context.sharedContext.accountManager)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] count in
                guard let self, self.currentContainerLayout != nil, let parentController = self.parent as? TabBarController, let sourceFrame = parentController.frameForControllerTab(controller: self) else {
                    return
                }
                if count >= 2 {
                    return
                }
                let text: String
                if hasFilters {
                    let _ = self.context.engine.peers.markChatListFeaturedFiltersAsSeen().startStandalone()
                    return
                } else {
                    text = self.presentationData.strings.ChatList_TabIconFoldersTooltipEmptyFolders
                }
                let location = CGRect(origin: CGPoint(x: sourceFrame.midX, y: sourceFrame.minY - 8.0), size: CGSize())
                parentController.present(TooltipScreen(account: self.context.account, sharedContext: self.context.sharedContext, text: .plain(text: text), icon: .animation(name: "ChatListFoldersTooltip", delay: 0.6, tintColor: nil), location: .point(location, .bottom), shouldDismissOnTouch: { [weak self] point, _ in
                    guard let self, let parentController = self.parent as? TabBarController else {
                        return .dismiss(consume: false)
                    }
                    if parentController.isPointInsideContentArea(point: point) {
                        return .ignore
                    }
                    return .dismiss(consume: false)
                }), in: .current)
            })
        }))
    }

    /// The downloads state (CLC:549-819, through `chatListDownloadsState`): whether the search has a Downloads tab, finished
    /// downloads marked seen a minute after they show, and the search field's accessory.
    func setupDownloads() {
        guard !self.previewing, self.lifecycle.activeDownloadsDisposable == nil else {
            return
        }
        self.lifecycle.activeDownloadsDisposable = chatListDownloadsState(context: self.context).startStrict(next: { [weak self] state in
            guard let self else {
                return
            }
            let lifecycle = self.lifecycle
            switch state {
            case .downloading:
                lifecycle.hasDownloads = true
                lifecycle.clearUnseenDownloadsTimer?.invalidate()
                lifecycle.clearUnseenDownloadsTimer = nil
            case .hasUnseen:
                lifecycle.hasDownloads = true
                if lifecycle.clearUnseenDownloadsTimer == nil {
                    let timeout: Double
                    #if DEBUG
                    timeout = 10.0
                    #else
                    timeout = 1.0 * 60.0
                    #endif
                    lifecycle.clearUnseenDownloadsTimer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.lifecycle.clearUnseenDownloadsTimer = nil
                        let _ = chatListMarkAllRecentDownloadsAsSeen(context: self.context).startStandalone()
                    }, queue: .mainQueue())
                    lifecycle.clearUnseenDownloadsTimer?.start()
                }
            case let .empty(hasDownloadsValue):
                lifecycle.hasDownloads = hasDownloadsValue
                lifecycle.clearUnseenDownloadsTimer?.invalidate()
                lifecycle.clearUnseenDownloadsTimer = nil
            }
            self.componentView?.headerHost?.headerView?.searchContentNode?.placeholderNode.setAccessoryComponent(component: chatListDownloadsSearchAccessory(state: state, theme: self.presentationData.theme, action: { [weak self] in
                self?.activateSearch(filter: .downloads, query: nil)
            }))
        })
    }

    /// A chat whose archiving left an undo toast came back into the list: the toast goes (CLC:2623-2640).
    func addedChatsToList(_ peerIds: Set<EnginePeer.Id>) {
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                if case let .archivedChat(peerId, _, _, _) = controller.content, peerIds.contains(EnginePeer.Id(peerId)) {
                    controller.dismiss()
                }
            }
            return true
        })
    }
}
