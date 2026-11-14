import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import SettingsUI
import PeerNameColorScreen
import PeerSelectionScreen
import UndoUI
import ProfileModel

/// My Profile's rows (slice 7b, O §4): the phone's change-number flow, the username's setup, the business hours' and
/// location's setup screens and their removal (today's `PeerInfoScreenSettingsActions.swift:205-221`,
/// `PeerInfoScreenBusinessActions.swift`).
final class ProfileMyProfileHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .editPhoneNumber:
            self.openChangePhoneNumber()
        case .editUsername:
            // Today's `openSettings(.username)`: the frozen check, then the setup.
            guard !self.environment.presentAccountFrozenInfoIfNeeded() else {
                return true
            }
            self.environment.push(usernameSetupController(context: self.environment.context))
        case .editBusinessHours:
            let environment = self.environment
            guard let businessHours = (environment.data?.cachedData as? CachedUserData)?.businessHours else {
                return true
            }
            environment.push(environment.context.sharedContext.makeBusinessHoursSetupScreen(context: environment.context, initialValue: businessHours, completion: { _ in }))
        case .removeBusinessHours:
            // Today's: at once, the submenu was the confirmation (no frozen check, as today's).
            let _ = self.environment.context.engine.accountData.updateAccountBusinessHours(businessHours: nil).startStandalone()
        case .editBusinessLocation:
            let environment = self.environment
            guard let businessLocation = (environment.data?.cachedData as? CachedUserData)?.businessLocation else {
                return true
            }
            environment.push(environment.context.sharedContext.makeBusinessLocationSetupScreen(context: environment.context, initialValue: businessLocation, completion: { _ in }))
        case .removeBusinessLocation:
            let _ = self.environment.context.engine.accountData.updateAccountBusinessLocation(businessLocation: nil).startStandalone()
        case .openUserAppearance:
            // Today's `editingOpenNameColorSetup` for the account: the frozen check, then the appearance screen.
            guard !self.environment.presentAccountFrozenInfoIfNeeded() else {
                return true
            }
            self.environment.push(UserAppearanceScreen(context: self.environment.context, updatedPresentationData: self.environment.updatedPresentationData))
        case .openPersonalChannelSetup:
            self.openPersonalChannelSetup()
        case .openChatAutomation:
            // Today's `editingOpenBusinessChatBots`.
            let environment = self.environment
            let context = environment.context
            let _ = (context.sharedContext.makeChatbotSetupScreenInitialData(context: context)
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak environment] initialData in
                environment?.push(context.sharedContext.makeChatbotSetupScreen(context: context, initialData: initialData))
            })
        case .openBioPrivacy:
            // Today's: only once the privacy settings have loaded.
            let environment = self.environment
            guard environment.data?.globalSettings?.privacySettings != nil else {
                return true
            }
            environment.context.sharedContext.makeBioPrivacyController(context: environment.context, settings: environment.privacySettings, present: { [weak environment] controller in
                environment?.push(controller)
            })
        case .openBirthdayPrivacy:
            let environment = self.environment
            guard environment.data?.globalSettings?.privacySettings != nil else {
                return true
            }
            environment.context.sharedContext.makeBirthdayPrivacyController(context: environment.context, settings: environment.privacySettings, openedFromBirthdayScreen: true, present: { [weak environment] controller in
                environment?.push(controller)
            })
        default:
            return false
        }
        return true
    }

    /// Today's `editingOpenPersonalChannel` (`PeerInfoScreen.swift:4136-4168`): the picker over the account's channels;
    /// a pick saves at once (as today's, outside Done) with its toast.
    private func openPersonalChannelSetup() {
        let environment = self.environment
        let context = environment.context
        let _ = (PeerSelectionScreen.initialData(context: context, channels: environment.personalChannels)
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] initialData in
            guard let environment else {
                return
            }
            environment.push(PeerSelectionScreen(context: context, initialData: initialData, updatedPresentationData: environment.updatedPresentationData, completion: { [weak environment] channel in
                guard let environment else {
                    return
                }
                if initialData.channelId == channel?.peer.id {
                    return
                }
                let strings = environment.presentationData.strings
                let toastText: String
                var mappedChannel: TelegramPersonalChannel?
                if let channel {
                    mappedChannel = TelegramPersonalChannel(peerId: channel.peer.id, subscriberCount: channel.subscriberCount.flatMap(Int32.init(clamping:)), topMessageId: nil)
                    toastText = initialData.channelId != nil ? strings.Settings_PersonalChannelUpdatedToast : strings.Settings_PersonalChannelAddedToast
                } else {
                    toastText = strings.Settings_PersonalChannelRemovedToast
                }
                let _ = context.engine.accountData.updatePersonalChannel(personalChannel: mappedChannel).startStandalone()
                environment.toast(.actionSucceeded(title: nil, text: toastText, cancel: nil, destructive: false))
            }))
        })
    }

    /// Today's `openSettings(.phoneNumber)`: the frozen check, then the change-number intro, replaced by the change-number
    /// screen on proceeding.
    private func openChangePhoneNumber() {
        let environment = self.environment
        let context = environment.context
        guard !environment.presentAccountFrozenInfoIfNeeded(), case let .user(user) = environment.data?.peer, let phoneNumber = user.phone else {
            return
        }
        let introController = PrivacyIntroController(context: context, mode: .changePhoneNumber(phoneNumber), proceedAction: { [weak environment] in
            if let navigationController = environment?.navigationController {
                navigationController.replaceTopController(ChangePhoneNumberController(context: context), animated: true)
            }
        })
        environment.push(introController)
    }
}
