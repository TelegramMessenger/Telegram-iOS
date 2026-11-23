import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PeerNameColorScreen
import PeerSelectionScreen
import UndoUI

/// The edit page's own screens (today's `PeerInfoScreen` editing actions for Settings; profile v2's
/// `ProfileMyProfileHandler` for My Profile): Your Colour, Personal Channel, Chat Automation, the bio's and the
/// birthday's privacy.
extension SettingsScreen {
    /// Today's `editingOpenNameColorSetup` for the account: the frozen check, then the appearance screen.
    func openUserAppearance() {
        guard !self.presentAccountFrozenInfoIfNeeded() else {
            return
        }
        self.push(UserAppearanceScreen(context: self.context, updatedPresentationData: nil))
    }

    /// Today's `editingOpenPersonalChannel`: the picker over the account's channels; a pick saves at once (as today's,
    /// outside Done) with its toast.
    func openPersonalChannelSetup() {
        let context = self.context
        let _ = (PeerSelectionScreen.initialData(context: context, channels: self.personalChannels)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] initialData in
            guard let self else {
                return
            }
            self.push(PeerSelectionScreen(context: context, initialData: initialData, updatedPresentationData: nil, completion: { [weak self] channel in
                guard let self else {
                    return
                }
                if initialData.channelId == channel?.peer.id {
                    return
                }
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let strings = presentationData.strings
                let toastText: String
                var mappedChannel: TelegramPersonalChannel?
                if let channel {
                    mappedChannel = TelegramPersonalChannel(peerId: channel.peer.id, subscriberCount: channel.subscriberCount.flatMap(Int32.init(clamping:)), topMessageId: nil)
                    toastText = initialData.channelId != nil ? strings.Settings_PersonalChannelUpdatedToast : strings.Settings_PersonalChannelAddedToast
                } else {
                    toastText = strings.Settings_PersonalChannelRemovedToast
                }
                let _ = context.engine.accountData.updatePersonalChannel(personalChannel: mappedChannel).startStandalone()
                self.present(UndoOverlayController(presentationData: presentationData, content: .actionSucceeded(title: nil, text: toastText, cancel: nil, destructive: false), elevatedLayout: false, action: { _ in return false }), in: .current)
            }))
        })
    }

    /// Today's `editingOpenBusinessChatBots`.
    func openChatAutomation() {
        let context = self.context
        let _ = (context.sharedContext.makeChatbotSetupScreenInitialData(context: context)
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] initialData in
            self?.push(context.sharedContext.makeChatbotSetupScreen(context: context, initialData: initialData))
        })
    }

    /// The bio's privacy, from its comment's link: only once the privacy settings have loaded (today's).
    func openBioPrivacy() {
        guard self.currentData?.globalSettings?.privacySettings != nil else {
            return
        }
        self.context.sharedContext.makeBioPrivacyController(context: self.context, settings: self.privacySettings, present: { [weak self] controller in
            self?.push(controller)
        })
    }

    /// The birthday's privacy, from its comment's link.
    func openBirthdayPrivacy() {
        guard self.currentData?.globalSettings?.privacySettings != nil else {
            return
        }
        self.context.sharedContext.makeBirthdayPrivacyController(context: self.context, settings: self.privacySettings, openedFromBirthdayScreen: true, present: { [weak self] controller in
            self?.push(controller)
        })
    }

    /// The account's channels that may be its personal one (today's `refreshHasPersonalChannelsIfNeeded`, on every
    /// appearance): the edit page offers Personal Channel when one exists.
    func refreshPersonalChannelsIfNeeded() {
        guard self.personalChannelsDisposable == nil else {
            return
        }
        self.personalChannelsDisposable = (self.context.engine.peers.adminedPublicChannels(scope: .forPersonalProfile)
        |> deliverOnMainQueue).startStrict(next: { [weak self] channels in
            guard let self else {
                return
            }
            self.personalChannelsDisposable?.dispose()
            self.personalChannelsDisposable = nil
            if self.personalChannels != channels {
                self.personalChannels = channels
                self.pageView?.state?.updated(transition: .immediate)
            }
        })
    }
}
