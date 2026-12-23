import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramStringFormatting
import AccountContext
import WalletSendScreen
import ProfileModel

/// Gifts and money (report I §3, items 4, 5): today's `openPremiumGift` and the Send Money item.
final class ProfileGiftHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .sendGift:
            self.openGiftOptions()
        case .sendMoney:
            self.openSendMoney()
        default:
            return false
        }
        return true
    }

    /// The gift options for the user (a secret chat's user: a gift cannot go to the secret chat); a sent gift reloads the
    /// profile's gifts half a second later.
    private func openGiftOptions() {
        let environment = self.environment
        guard !environment.presentAccountFrozenInfoIfNeeded(), let peerId = environment.peerId(for: .user) else {
            return
        }
        let premiumOptions = (environment.data?.premiumGiftOptions ?? []).filter { $0.users == 1 }.map { CachedPremiumGiftOption(months: $0.months, currency: $0.currency, amount: $0.amount, botUrl: "", storeProductId: $0.storeProductId) }
        var hasBirthday = false
        if let cachedUserData = environment.data?.cachedData as? CachedUserData {
            hasBirthday = hasBirthdayToday(cachedData: cachedUserData)
        }
        let giftsController = environment.context.sharedContext.makeGiftOptionsController(context: environment.context, peerId: peerId, premiumOptions: premiumOptions, hasBirthday: hasBirthday, completion: { [weak environment] in
            guard let profileGiftsContext = environment?.data?.profileGiftsContext else {
                return
            }
            Queue.mainQueue().after(0.5) {
                profileGiftsContext.reload()
            }
        })
        environment.push(giftsController)
    }

    /// The wallet's send screen for the user (offered only with a wallet context); a sent transfer opens the chat at its
    /// end.
    private func openSendMoney() {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.userPeer, let walletContext = context.walletContext else {
            return
        }
        let sendController = WalletSendScreen(context: context, updatedPresentationData: environment.updatedPresentationData, useDefaultAccent: false, peer: peer, walletContext: walletContext, allowOpenRecipientChat: false, completed: { [weak environment] in
            guard let navigationController = environment?.navigationController else {
                return
            }
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .default, useExisting: true, completion: { chatController in
                chatController.scrollToEndOfHistory()
            }))
        })
        sendController.navigationPresentation = .modal
        environment.push(sendController)
    }
}
