import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import UndoUI
import ChatTimerScreen
import NotificationPeerExceptionController
import ProfileModel

/// The Mute button and its menu (report I §2; today's `performButtonAction(.mute)` and `openCustomMute`, a user's
/// part): each change goes to the user's id (a secret chat's user, as today) with today's toast.
final class ProfileNotificationHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .unmute:
            self.setMuteInterval(0)
            self.toast(.universal(animation: "anim_profileunmute", scale: 0.075, colors: ProfileNotificationHandler.whiteIconKeys, title: nil, text: self.environment.presentationData.strings.PeerInfo_TooltipUnmuted, customUndoText: nil, timeout: nil))
        case let .muteFor(seconds):
            self.setMuteInterval(seconds)
            let strings = self.environment.presentationData.strings
            self.toast(.universal(animation: "anim_mute_for", scale: 0.066, colors: [:], title: nil, text: strings.PeerInfo_TooltipMutedFor(mutedForTimeIntervalString(strings: strings, value: seconds)).string, customUndoText: nil, timeout: nil))
        case .muteForever:
            self.setMuteInterval(Int32.max)
            self.toastMutedForever()
        case .openCustomMute:
            self.openCustomMute()
        case let .setSoundEnabled(isEnabled):
            self.setSoundEnabled(isEnabled)
        case .openNotificationCustomization:
            self.openCustomization()
        default:
            return false
        }
        return true
    }

    /// The bell's keys, white, as today's mute and unmute toasts colour them.
    private static let whiteIconKeys: [String: UIColor] = [
        "Middle.Group 1.Fill 1": .white,
        "Top.Group 1.Fill 1": .white,
        "Bottom.Group 1.Fill 1": .white,
        "EXAMPLE.Group 1.Fill 1": .white,
        "Line.Group 1.Stroke 1": .white
    ]

    private func toast(_ content: UndoOverlayContent) {
        self.environment.toast(content, animateInAsReplacement: true)
    }

    private func toastMutedForever() {
        self.toast(.universal(animation: "anim_profilemute", scale: 0.075, colors: ProfileNotificationHandler.whiteIconKeys, title: nil, text: self.environment.presentationData.strings.PeerInfo_TooltipMutedForever, customUndoText: nil, timeout: nil))
    }

    /// `nil` restores the default (a custom mute of zero), 0 unmutes.
    private func setMuteInterval(_ muteInterval: Int32?) {
        guard let peerId = self.environment.peerId(for: .user) else {
            return
        }
        let _ = self.environment.context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: self.environment.threadId, muteInterval: muteInterval).startStandalone()
    }

    private func setSoundEnabled(_ isEnabled: Bool) {
        let environment = self.environment
        guard let peerId = environment.peerId(for: .user) else {
            return
        }
        let _ = environment.context.engine.peers.updatePeerNotificationSoundInteractive(peerId: peerId, threadId: environment.threadId, sound: isEnabled ? .default : .none).startStandalone()
        let strings = environment.presentationData.strings
        if isEnabled {
            self.toast(.universal(animation: "anim_sound_on", scale: 0.056, colors: [:], title: nil, text: strings.PeerInfo_TooltipSoundEnabled, customUndoText: nil, timeout: nil))
        } else {
            self.toast(.universal(animation: "anim_sound_off", scale: 0.056, colors: [:], title: nil, text: strings.PeerInfo_TooltipSoundDisabled, customUndoText: nil, timeout: nil))
        }
    }

    /// Today's `openCustomMute`: the timer sheet; zero restores the default with no toast.
    private func openCustomMute() {
        let environment = self.environment
        guard let controller = environment.controller else {
            return
        }
        let timerScreen = ChatTimerScreen(context: environment.context, updatedPresentationData: controller.paneUpdatedPresentationData, style: .default, mode: .mute, currentTime: nil, completion: { [weak self] value in
            guard let self else {
                return
            }
            if value <= 0 {
                self.setMuteInterval(nil)
            } else {
                self.setMuteInterval(value)
                let presentationData = self.environment.presentationData
                let now = Int32(Date().timeIntervalSince1970)
                let timeString = stringForPreciseRelativeTimestamp(strings: presentationData.strings, relativeTimestamp: now + value, relativeTo: now, dateTimeFormat: presentationData.dateTimeFormat)
                self.toast(.universal(animation: "anim_mute_for", scale: 0.056, colors: [:], title: nil, text: presentationData.strings.PeerInfo_TooltipMutedUntil(timeString).string, customUndoText: nil, timeout: nil))
            }
        })
        controller.view.endEditing(true)
        environment.present(timerScreen, in: .window(.root))
    }

    /// Today's Customize item: the peer's notification exception screen over the account's global settings, pushed
    /// modally; its mute-forever change shows today's toast.
    private func openCustomization() {
        let environment = self.environment
        let context = environment.context
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.NotificationSettings.Global())
        |> deliverOnMainQueue).startStandalone(next: { [weak self] globalSettings in
            guard let self, let peer = self.environment.userPeer, let controller = self.environment.controller else {
                return
            }
            let exceptionController = notificationPeerExceptionController(context: context, updatedPresentationData: controller.paneUpdatedPresentationData, peer: peer, threadId: environment.threadId, isStories: nil, canRemove: false, defaultSound: profileDefaultMessageSound(peer: peer, globalSettings: globalSettings), defaultStoriesSound: globalSettings.privateChats.storySettings.sound, edit: true, updatePeerSound: { _, sound in
                let _ = context.engine.peers.updatePeerNotificationSoundInteractive(peerId: peer.id, threadId: environment.threadId, sound: sound).startStandalone()
            }, updatePeerNotificationInterval: { [weak self] peerId, muteInterval in
                let _ = (context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: environment.threadId, muteInterval: muteInterval)
                |> deliverOnMainQueue).startStandalone(next: { _ in
                    if let muteInterval, muteInterval == Int32.max {
                        self?.toastMutedForever()
                    }
                })
            }, updatePeerDisplayPreviews: { peerId, displayPreviews in
                let _ = context.engine.peers.updatePeerDisplayPreviewsSetting(peerId: peerId, threadId: environment.threadId, displayPreviews: displayPreviews).startStandalone()
            }, updatePeerStoriesMuted: { peerId, mute in
                let _ = context.engine.peers.updatePeerStoriesMutedSetting(peerId: peerId, mute: mute).startStandalone()
            }, updatePeerStoriesHideSender: { peerId, hideSender in
                let _ = context.engine.peers.updatePeerStoriesHideSenderSetting(peerId: peerId, hideSender: hideSender).startStandalone()
            }, updatePeerStorySound: { _, sound in
                let _ = context.engine.peers.updatePeerStorySoundInteractive(peerId: peer.id, sound: sound).startStandalone()
            }, removePeerFromExceptions: {
            }, modifiedPeer: {
            })
            exceptionController.navigationPresentation = .modal
            environment.push(exceptionController)
        })
    }
}

/// Today's default sound for Customize (`PeerInfoScreenPerformButtonAction.swift:225-243`): a user's or a secret chat's
/// private chats', a broadcast channel's channels', a group's group chats'.
private func profileDefaultMessageSound(peer: EnginePeer, globalSettings: EngineGlobalNotificationSettings) -> PeerMessageSound {
    switch peer {
    case .user, .secretChat:
        return globalSettings.privateChats.sound._asMessageSound()
    case let .channel(channel):
        if case .broadcast = channel.info {
            return globalSettings.channels.sound._asMessageSound()
        }
        return globalSettings.groupChats.sound._asMessageSound()
    default:
        return globalSettings.groupChats.sound._asMessageSound()
    }
}
