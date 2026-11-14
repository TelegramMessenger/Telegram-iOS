import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import UndoUI
import TelegramNotices
import AlertComponent
import ChatTimerScreen
import ProfileModel

/// The chat's own settings from the More menu (report I §3, items 7, 8, 10): auto-delete, sharing, clearing the history.
/// Ported from today's `setAutoremove`, `openAutoremove`, the sharing item and `openChatWithClearedHistory`.
final class ProfileChatSettingsHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case let .setAutoDelete(seconds):
            self.setAutoDelete(seconds)
        case let .openCustomAutoDelete(current):
            self.openCustomAutoDelete(current: current)
        case .openAutoDeleteSettings:
            self.openAutoDeleteSettings()
        case let .setSharingDisabled(isDisabled):
            if isDisabled {
                self.disableSharing()
            } else {
                self.enableSharing()
            }
        case let .clearHistory(forEveryone):
            self.openChatWithClearedHistory(type: forEveryone ? .forEveryone : .forLocalPeer)
        default:
            return false
        }
        return true
    }

    // MARK: - Auto-delete

    /// The screen's chat: a user's (never a secret chat's) or a group's (slice 5b).
    private func setAutoDelete(_ timeout: Int32?) {
        let environment = self.environment
        let _ = (environment.context.engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: environment.chatPeerId, timeout: timeout)
        |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
            self?.toastAutoDelete(timeout)
        })
    }

    private func toastAutoDelete(_ timeout: Int32?) {
        let strings = self.environment.presentationData.strings
        let text: String
        let isOn: Bool
        if let timeout {
            isOn = true
            text = strings.Conversation_AutoremoveChanged("\(timeIntervalString(strings: strings, value: timeout))").string
        } else {
            isOn = false
            text = strings.Conversation_AutoremoveOff
        }
        self.environment.toast(.autoDelete(isOn: isOn, title: nil, text: text, customUndoText: nil))
    }

    /// Today's `openAutoremove`: the timer sheet at the current value (the menu's, any peer's); zero turns auto-delete off.
    private func openCustomAutoDelete(current: Int32?) {
        let environment = self.environment
        guard let controller = environment.controller else {
            return
        }
        let timerScreen = ChatTimerScreen(context: environment.context, updatedPresentationData: environment.updatedPresentationData, style: .default, mode: .autoremove, currentTime: current, completion: { [weak self] value in
            self?.setAutoDelete(value == 0 ? nil : value)
        })
        controller.view.endEditing(true)
        environment.present(timerScreen, in: .window(.root))
    }

    /// The info's link: the account's global auto-delete settings.
    private func openAutoDeleteSettings() {
        let environment = self.environment
        let context = environment.context
        context.sharedContext.openResolvedUrl(.settings(.legacy(.autoremoveMessages)), context: context, urlContext: .generic, navigationController: environment.navigationController, forceExternal: false, forceUpdate: false, openPeer: { _, _ in }, sendFile: nil, sendSticker: nil, sendEmoji: nil, requestMessageActionUrlAuth: nil, joinVoiceChat: nil, present: { _, _ in }, dismissInput: { [weak environment] in
            environment?.controller?.view.endEditing(true)
        }, contentContext: nil, progress: nil, completion: nil)
    }

    // MARK: - Sharing

    /// Disable Sharing: Premium only (otherwise the Premium demo, then its intro); the copy-protection explainer the first
    /// three times; then the chat.
    private func disableSharing() {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.userPeer, let navigationController = environment.navigationController else {
            return
        }
        if !context.isPremium {
            var replaceImpl: ((ViewController) -> Void)?
            let demoController = context.sharedContext.makePremiumDemoController(context: context, subject: .copyProtection, forceDark: false, action: {
                let introController = context.sharedContext.makePremiumIntroController(context: context, source: .copyProtection, forceDark: false, dismissed: nil)
                replaceImpl?(introController)
            }, dismissed: nil)
            replaceImpl = { [weak demoController] c in
                demoController?.replace(with: c)
            }
            environment.push(demoController)
            return
        }
        let apply = {
            let _ = context.engine.peers.toggleMessageCopyProtection(peerId: peer.id, enabled: true).startStandalone()
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .default, completion: { _ in }))
        }
        let _ = (ApplicationSpecificNotice.getCopyProtectionTips(accountManager: context.sharedContext.accountManager)
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] count in
            guard let environment else {
                return
            }
            if count > 3 {
                apply()
            } else {
                // Today's flow builds the tips counter's increment but never starts it (a cold signal), so the explainer
                // shows every time; kept as today's (spec: parity, fixing today's screen is a non-goal). Starting it
                // would make Disable Sharing apply with no explainer after the fourth time.
                let infoController = context.sharedContext.makePeerCopyProtectionInfoScreen(context: context, completion: {
                    apply()
                })
                environment.push(infoController)
            }
        })
    }

    /// Enable Sharing: at once within a day (300 s on test servers) of turning it off, if the other side has not turned
    /// it off too; otherwise an alert that sends the request.
    private func enableSharing() {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.userPeer, let navigationController = environment.navigationController else {
            return
        }
        let apply = {
            let _ = context.engine.peers.toggleMessageCopyProtection(peerId: peer.id, enabled: false).startStandalone()
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .default, scrollToEndIfExists: true, completion: { _ in }))
        }
        let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
        let timeout: Int32 = context.account.testingEnvironment ? 300 : 86400
        if let cachedUserData = environment.data?.cachedData as? CachedUserData, !cachedUserData.flags.contains(.copyProtectionEnabled), let date = cachedUserData.myCopyProtectionEnableDate, currentTime < date + timeout {
            apply()
        } else {
            let strings = environment.presentationData.strings
            let alertController = AlertScreen(context: context, configuration: .init(actionAlignment: .vertical), title: strings.EnableSharing_Title, text: strings.EnableSharing_Text(peer.compactDisplayTitle).string, actions: [
                .init(title: strings.EnableSharing_SendRequest, type: .default, action: {
                    apply()
                }),
                .init(title: strings.Common_Cancel)
            ])
            environment.present(alertController, in: .window(.root))
        }
    }

    // MARK: - Clearing

    /// Today's `openChatWithClearedHistory`: the screen's chat (a secret chat's own), which starts clearing as it opens.
    private func openChatWithClearedHistory(type: InteractiveHistoryClearingType) {
        let environment = self.environment
        guard let peer = environment.data?.chatPeer, let navigationController = environment.navigationController else {
            return
        }
        environment.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: environment.context, chatLocation: .peer(peer), keepStack: .default, setupController: { controller in
            controller.beginClearHistory(type: type)
        }))
    }
}
