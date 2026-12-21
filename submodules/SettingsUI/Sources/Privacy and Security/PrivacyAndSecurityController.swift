import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramCallsUI
import PresentationDataUtils
import AccountContext
import TelegramNotices
import LocalAuth
import AppBundle
import OpenInExternalAppUI
import PasswordSetupUI
import UndoUI
import PremiumUI
import AuthorizationUI
import ChatTimerScreen
import PasskeysScreen
import ContextUI
import FormScreen
import PrivacyAndSecurityModel
import SimBindRules

private final class PrivacyAndSecurityControllerArguments {
    let account: Account
    let openBlockedUsers: () -> Void
    let openLastSeenPrivacy: () -> Void
    let openGroupsPrivacy: () -> Void
    let openVoiceCallPrivacy: () -> Void
    let openProfilePhotoPrivacy: () -> Void
    let openForwardPrivacy: () -> Void
    let openPhoneNumberPrivacy: () -> Void
    let openVoiceMessagePrivacy: () -> Void
    let openBioPrivacy: () -> Void
    let openBirthdayPrivacy: () -> Void
    let openSavedMusicPrivacy: () -> Void
    let openPasscode: () -> Void
    let openTwoStepVerification: (TwoStepVerificationAccessConfiguration?) -> Void
    let openPasskeys: () -> Void
    let openActiveSessions: () -> Void
    let toggleArchiveAndMuteNonContacts: (Bool) -> Void
    let setupAccountAutoremove: () -> Void
    let setupMessageAutoremove: () -> Void
    let openDataSettings: () -> Void
    let openBrowserSelection: () -> Void
    let openEmailSettings: (String?) -> Void
    let openMessagePrivacy: () -> Void
    let openGiftsPrivacy: () -> Void
    let openSimVerification: () -> Void
    
    init(account: Account, openBlockedUsers: @escaping () -> Void, openLastSeenPrivacy: @escaping () -> Void, openGroupsPrivacy: @escaping () -> Void, openVoiceCallPrivacy: @escaping () -> Void, openProfilePhotoPrivacy: @escaping () -> Void, openForwardPrivacy: @escaping () -> Void, openPhoneNumberPrivacy: @escaping () -> Void, openVoiceMessagePrivacy: @escaping () -> Void, openBioPrivacy: @escaping () -> Void, openBirthdayPrivacy: @escaping () -> Void, openSavedMusicPrivacy: @escaping () -> Void, openPasscode: @escaping () -> Void, openTwoStepVerification: @escaping (TwoStepVerificationAccessConfiguration?) -> Void, openPasskeys: @escaping () -> Void, openActiveSessions: @escaping () -> Void, toggleArchiveAndMuteNonContacts: @escaping (Bool) -> Void, setupAccountAutoremove: @escaping () -> Void, setupMessageAutoremove: @escaping () -> Void, openDataSettings: @escaping () -> Void, openBrowserSelection: @escaping () -> Void, openEmailSettings: @escaping (String?) -> Void, openMessagePrivacy: @escaping () -> Void, openGiftsPrivacy: @escaping () -> Void, openSimVerification: @escaping () -> Void) {
        self.account = account
        self.openBlockedUsers = openBlockedUsers
        self.openLastSeenPrivacy = openLastSeenPrivacy
        self.openGroupsPrivacy = openGroupsPrivacy
        self.openVoiceCallPrivacy = openVoiceCallPrivacy
        self.openProfilePhotoPrivacy = openProfilePhotoPrivacy
        self.openForwardPrivacy = openForwardPrivacy
        self.openPhoneNumberPrivacy = openPhoneNumberPrivacy
        self.openVoiceMessagePrivacy = openVoiceMessagePrivacy
        self.openBioPrivacy = openBioPrivacy
        self.openBirthdayPrivacy = openBirthdayPrivacy
        self.openSavedMusicPrivacy = openSavedMusicPrivacy
        self.openPasscode = openPasscode
        self.openTwoStepVerification = openTwoStepVerification
        self.openPasskeys = openPasskeys
        self.openActiveSessions = openActiveSessions
        self.toggleArchiveAndMuteNonContacts = toggleArchiveAndMuteNonContacts
        self.setupAccountAutoremove = setupAccountAutoremove
        self.setupMessageAutoremove = setupMessageAutoremove
        self.openDataSettings = openDataSettings
        self.openBrowserSelection = openBrowserSelection
        self.openEmailSettings = openEmailSettings
        self.openMessagePrivacy = openMessagePrivacy
        self.openGiftsPrivacy = openGiftsPrivacy
        self.openSimVerification = openSimVerification
    }
}

private enum PrivacyAndSecuritySection: Int32 {
    case general
    case privacy
    case autoArchive
    case account
    case messageAutoremove
    case dataSettings
    case loginEmail
    case linkHandling
}

public enum PrivacyAndSecurityEntryTag: Hashable {
    case accountTimeout
    case messageAutoremoveTimeout
    case autoArchive
}

private enum PrivacyAndSecurityEntry: Equatable, Comparable {
    case privacyHeader(PresentationTheme, String)
    case blockedPeers(PresentationTheme, String, String)
    case phoneNumberPrivacy(PresentationTheme, String, String)
    case lastSeenPrivacy(PresentationTheme, String, String)
    case profilePhotoPrivacy(PresentationTheme, String, String)
    case voiceCallPrivacy(PresentationTheme, String, String)
    case forwardPrivacy(PresentationTheme, String, String)
    case groupPrivacy(PresentationTheme, String, String)
    case groupPrivacyFooter
    case voiceMessagePrivacy(PresentationTheme, String, String, Bool)
    case messagePrivacy(PresentationTheme, String, Bool)
    case bioPrivacy(PresentationTheme, String, String)
    case birthdayPrivacy(PresentationTheme, String, String)
    case savedMusicPrivacy(PresentationTheme, String, String)
    case giftsAutoSavePrivacy(PresentationTheme, String, String)
    case selectivePrivacyInfo(PresentationTheme, String)
    case passcode(PresentationTheme, String, Bool, String)
    case twoStepVerification(PresentationTheme, String, String, TwoStepVerificationAccessConfiguration?)
    case passkeys(PresentationTheme, String, String)
    case simVerification(PresentationTheme, String, String)
    case loginEmail(PresentationTheme, String, String?)
    case loginEmailInfo(PresentationTheme, String)
    case activeSessions(PresentationTheme, String, String)
    case autoArchiveHeader(String)
    case autoArchive(String, Bool)
    case autoArchiveInfo(String)
    case accountHeader(PresentationTheme, String)
    case accountTimeout(PresentationTheme, String, String)
    case accountInfo(PresentationTheme, String)
    case messageAutoremoveTimeout(PresentationTheme, String, String)
    case messageAutoremoveInfo(PresentationTheme, String)
    case dataSettings(PresentationTheme, String)
    case dataSettingsInfo(PresentationTheme, String)
    case openLinksIn(PresentationTheme, String, String)
    
    var section: PrivacyAndSecuritySection {
        switch self {
        case .blockedPeers, .activeSessions, .passcode, .twoStepVerification, .passkeys, .simVerification, .messageAutoremoveTimeout, .messageAutoremoveInfo:
            return .general
        case .loginEmail, .loginEmailInfo:
            return .loginEmail
        case .privacyHeader, .phoneNumberPrivacy, .lastSeenPrivacy, .profilePhotoPrivacy, .forwardPrivacy, .groupPrivacy, .groupPrivacyFooter, .voiceCallPrivacy, .voiceMessagePrivacy, .messagePrivacy, .bioPrivacy, .birthdayPrivacy, .savedMusicPrivacy, .giftsAutoSavePrivacy, .selectivePrivacyInfo:
            return .privacy
        case .autoArchiveHeader, .autoArchive, .autoArchiveInfo:
            return .autoArchive
        case .accountHeader, .accountTimeout, .accountInfo:
            return .account
        case .dataSettings, .dataSettingsInfo:
            return .dataSettings
        case .openLinksIn:
            return .linkHandling
        }
    }
    
    var stableId: Int32 {
        switch self {
            case .blockedPeers:
                return 1
            case .activeSessions:
                return 2
            case .passcode:
                return 3
            case .twoStepVerification:
                return 4
            case .passkeys:
                return 5
            case .simVerification:
                return 34
            case .messageAutoremoveTimeout:
                return 6
            case .messageAutoremoveInfo:
                return 7
            case .loginEmail:
                return 8
            case .loginEmailInfo:
                return 9
            case .privacyHeader:
                return 10
            case .phoneNumberPrivacy:
                return 11
            case .lastSeenPrivacy:
                return 12
            case .profilePhotoPrivacy:
                return 13
            case .bioPrivacy:
                return 14
            case .giftsAutoSavePrivacy:
                return 15
            case .birthdayPrivacy:
                return 16
            case .savedMusicPrivacy:
                return 17
            case .forwardPrivacy:
                return 18
            case .voiceCallPrivacy:
                return 19
            case .voiceMessagePrivacy:
                return 20
            case .messagePrivacy:
                return 21
            case .groupPrivacy:
                return 22
            case .groupPrivacyFooter:
                return 23
            case .selectivePrivacyInfo:
                return 24
            case .autoArchiveHeader:
                return 25
            case .autoArchive:
                return 26
            case .autoArchiveInfo:
                return 27
            case .accountHeader:
                return 28
            case .accountTimeout:
                return 29
            case .accountInfo:
                return 30
            case .dataSettings:
                return 31
            case .dataSettingsInfo:
                return 32
            case .openLinksIn:
                return 33
        }
    }
    
    static func ==(lhs: PrivacyAndSecurityEntry, rhs: PrivacyAndSecurityEntry) -> Bool {
        switch lhs {
            case let .privacyHeader(lhsTheme, lhsText):
                if case let .privacyHeader(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .blockedPeers(lhsTheme, lhsText, lhsValue):
                if case let .blockedPeers(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .phoneNumberPrivacy(lhsTheme, lhsText, lhsValue):
                if case let .phoneNumberPrivacy(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .lastSeenPrivacy(lhsTheme, lhsText, lhsValue):
                if case let .lastSeenPrivacy(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .profilePhotoPrivacy(lhsTheme, lhsText, lhsValue):
                if case let .profilePhotoPrivacy(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .forwardPrivacy(lhsTheme, lhsText, lhsValue):
                if case let .forwardPrivacy(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .groupPrivacy(lhsTheme, lhsText, lhsValue):
                if case let .groupPrivacy(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case .groupPrivacyFooter:
                if case .groupPrivacyFooter = rhs {
                    return true
                } else {
                    return false
                }
            case let .voiceCallPrivacy(lhsTheme, lhsText, lhsValue):
                if case let .voiceCallPrivacy(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .voiceMessagePrivacy(lhsTheme, lhsText, lhsValue, lhsHasPremium):
                if case let .voiceMessagePrivacy(rhsTheme, rhsText, rhsValue, rhsHasPremium) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue, lhsHasPremium == rhsHasPremium  {
                    return true
                } else {
                    return false
                }
            case let .messagePrivacy(lhsTheme, lhsValue, lhsHasPremium):
                if case let .messagePrivacy(rhsTheme, rhsValue, rhsHasPremium) = rhs, lhsTheme === rhsTheme, lhsValue == rhsValue, lhsHasPremium == rhsHasPremium {
                    return true
                } else {
                    return false
                }
            case let .bioPrivacy(lhsTheme, lhsText, lhsValue):
                if case let .bioPrivacy(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .birthdayPrivacy(lhsTheme, lhsText, lhsValue):
                if case let .birthdayPrivacy(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .savedMusicPrivacy(lhsTheme, lhsText, lhsValue):
                if case let .savedMusicPrivacy(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .giftsAutoSavePrivacy(lhsTheme, lhsText, lhsValue):
                if case let .giftsAutoSavePrivacy(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .selectivePrivacyInfo(lhsTheme, lhsText):
                if case let .selectivePrivacyInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .passcode(lhsTheme, lhsText, lhsHasFaceId, lhsValue):
                if case let .passcode(rhsTheme, rhsText, rhsHasFaceId, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsHasFaceId == rhsHasFaceId, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .twoStepVerification(lhsTheme, lhsText, lhsValue, lhsData):
                if case let .twoStepVerification(rhsTheme, rhsText, rhsValue, rhsData) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue, lhsData == rhsData {
                    return true
                } else {
                    return false
                }
            case let .passkeys(lhsTheme, lhsText, lhsValue):
                if case let .passkeys(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .simVerification(lhsTheme, lhsText, lhsValue):
                if case let .simVerification(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .loginEmail(lhsTheme, lhsText, lhsEmailPattern):
                if case let .loginEmail(rhsTheme, rhsText, rhsEmailPattern) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsEmailPattern == rhsEmailPattern {
                    return true
                } else {
                    return false
                }
            case let .loginEmailInfo(lhsTheme, lhsText):
                if case let .loginEmailInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .activeSessions(lhsTheme, lhsText, lhsValue):
                if case let .activeSessions(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .autoArchiveHeader(text):
                if case .autoArchiveHeader(text) = rhs {
                    return true
                } else {
                    return false
                }
            case let .autoArchive(text, value):
                if case .autoArchive(text, value) = rhs {
                    return true
                } else {
                    return false
                }
            case let .autoArchiveInfo(text):
                if case .autoArchiveInfo(text) = rhs {
                    return true
                } else {
                    return false
                }
            case let .accountHeader(lhsTheme, lhsText):
                if case let .accountHeader(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .accountTimeout(lhsTheme, lhsText, lhsValue):
                if case let .accountTimeout(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .accountInfo(lhsTheme, lhsText):
                if case let .accountInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .messageAutoremoveTimeout(lhsTheme, lhsText, lhsValue):
                if case let .messageAutoremoveTimeout(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
            case let .messageAutoremoveInfo(lhsTheme, lhsText):
                if case let .messageAutoremoveInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .dataSettings(lhsTheme, lhsText):
                if case let .dataSettings(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .dataSettingsInfo(lhsTheme, lhsText):
                if case let .dataSettingsInfo(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .openLinksIn(lhsTheme, lhsText, lhsValue):
                if case let .openLinksIn(rhsTheme, rhsText, rhsValue) = rhs, lhsTheme === rhsTheme, lhsText == rhsText, lhsValue == rhsValue {
                    return true
                } else {
                    return false
                }
        }
    }
    
    static func <(lhs: PrivacyAndSecurityEntry, rhs: PrivacyAndSecurityEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }
    
    func formElement(presentationData: PresentationData, arguments: PrivacyAndSecurityControllerArguments) -> FormElement {
        let stableId = self.stableId
        func disclosure(title: String, value: String, icon: UIImage? = nil, titleIcon: UIImage? = nil, tag: PrivacyAndSecurityEntryTag? = nil, action: @escaping () -> Void) -> FormElement {
            return .row(FormRow(id: stableId, tag: tag, kind: .disclosure(FormDisclosure(title: title, value: value, icon: icon, titleIcon: titleIcon, action: action))))
        }
        switch self {
            case let .privacyHeader(_, text):
                return .header(text)
            case let .blockedPeers(_, text, value):
                return disclosure(title: text, value: value, icon: PresentationResourcesSettings.block, action: {
                    arguments.openBlockedUsers()
                })
            case let .phoneNumberPrivacy(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openPhoneNumberPrivacy()
                })
            case let .lastSeenPrivacy(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openLastSeenPrivacy()
                })
            case let .profilePhotoPrivacy(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openProfilePhotoPrivacy()
                })
            case let .forwardPrivacy(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openForwardPrivacy()
                })
            case let .groupPrivacy(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openGroupsPrivacy()
                })
            case .groupPrivacyFooter:
                return .footer(.markdown(presentationData.strings.PrivacySettings_InviteSectionFooter))
            case let .voiceMessagePrivacy(theme, text, value, hasPremium):
                return disclosure(title: text, value: value, titleIcon: hasPremium ? PresentationResourcesItemList.premiumIcon(theme) : nil, action: {
                    arguments.openVoiceMessagePrivacy()
                })
            case let .messagePrivacy(theme, value, hasPremium):
                return disclosure(title: presentationData.strings.Settings_Privacy_Messages, value: value, titleIcon: hasPremium ? PresentationResourcesItemList.premiumIcon(theme) : nil, action: {
                    arguments.openMessagePrivacy()
                })
            case let .bioPrivacy(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openBioPrivacy()
                })
            case let .birthdayPrivacy(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openBirthdayPrivacy()
                })
            case let .savedMusicPrivacy(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openSavedMusicPrivacy()
                })
            case let .giftsAutoSavePrivacy(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openGiftsPrivacy()
                })
            case let .selectivePrivacyInfo(_, text):
                return .footer(.plain(text))
            case let .voiceCallPrivacy(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openVoiceCallPrivacy()
                })
            case let .passcode(_, text, hasFaceId, value):
                let _ = hasFaceId
                return disclosure(title: text, value: value, icon: PresentationResourcesSettings.faceId, action: {
                    arguments.openPasscode()
                })
            case let .twoStepVerification(_, text, value, data):
                return disclosure(title: text, value: value, icon: PresentationResourcesSettings.lockOrange, action: {
                    arguments.openTwoStepVerification(data)
                })
            case let .passkeys(_, text, value):
                return disclosure(title: text, value: value, icon: PresentationResourcesSettings.passkeys, action: {
                    arguments.openPasskeys()
                })
            case let .simVerification(_, text, value):
                return disclosure(title: text, value: value, icon: PresentationResourcesSettings.cellular, action: {
                    arguments.openSimVerification()
                })
            case let .messageAutoremoveTimeout(_, text, value):
                return disclosure(title: text, value: value, icon: PresentationResourcesSettings.timer, tag: .messageAutoremoveTimeout, action: {
                    arguments.setupMessageAutoremove()
                })
            case let .messageAutoremoveInfo(_, text):
                return .footer(.plain(text))
            case let .loginEmail(_, text, emailPattern):
                return disclosure(title: text, value: "", icon: PresentationResourcesSettings.email, action: {
                    arguments.openEmailSettings(emailPattern)
                })
            case let .loginEmailInfo(_, text):
                return .footer(.plain(text))
            case let .activeSessions(_, text, value):
                return disclosure(title: text, value: value, icon: PresentationResourcesSettings.activeSessions, action: {
                    arguments.openActiveSessions()
                })
            case let .autoArchiveHeader(text):
                return .header(text)
            case let .autoArchive(text, value):
                return .row(FormRow(id: stableId, tag: PrivacyAndSecurityEntryTag.autoArchive, kind: .toggle(FormToggle(title: text, isOn: value, isEnabled: true, updated: { value in
                    arguments.toggleArchiveAndMuteNonContacts(value)
                }))))
            case let .autoArchiveInfo(text):
                return .footer(.plain(text))
            case let .accountHeader(_, text):
                return .header(text)
            case let .accountTimeout(_, text, value):
                return disclosure(title: text, value: value, tag: .accountTimeout, action: {
                    arguments.setupAccountAutoremove()
                })
            case let .accountInfo(_, text):
                return .footer(.plain(text))
            case let .dataSettings(_, text):
                return disclosure(title: text, value: "", action: {
                    arguments.openDataSettings()
                })
            case let .dataSettingsInfo(_, text):
                return .footer(.plain(text))
            case let .openLinksIn(_, text, value):
                return disclosure(title: text, value: value, action: {
                    arguments.openBrowserSelection()
                })
        }
    }
}

private struct PrivacyAndSecurityControllerState: Equatable {
    var updatingAccountTimeoutValue: Int32? = nil
    var updatingAutomaticallyArchiveAndMuteNonContacts: Bool? = nil
    var updatingMessageAutoremoveTimeoutValue: Int32? = nil
    var updatingOnlyAllowPremiumNonContacts: Bool? = nil
}

private final class PrivacyAndSecurityContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

private func countForSelectivePeers(_ peers: [EnginePeer.Id: SelectivePrivacyPeer]) -> Int {
    var result = 0
    for (_, peer) in peers {
        result += peer.userCount
    }
    return result
}

private func stringForSelectiveSettings(strings: PresentationStrings, settings: SelectivePrivacySettings) -> String {
    switch settings {
        case let .disableEveryone(enableFor, enableForCloseFriends, enableForPremium, enableForBots):
            if enableFor.isEmpty && !enableForCloseFriends && !enableForPremium && !enableForBots {
                return strings.PrivacySettings_LastSeenNobody
            } else {
                if enableForCloseFriends && enableForPremium {
                    if enableFor.isEmpty {
                        return strings.PrivacySettings_ValueCloseFriendsAndPremium
                    } else {
                        return strings.PrivacySettings_ValueCloseFriendsAndPremiumPlus("\(countForSelectivePeers(enableFor))").string
                    }
                } else if enableForPremium {
                    if enableFor.isEmpty {
                        return strings.PrivacySettings_ValuePremium
                    } else {
                        return strings.PrivacySettings_ValuePremiumPlus("\(countForSelectivePeers(enableFor))").string
                    }
                } else if enableForBots {
                    if enableFor.isEmpty {
                        return strings.PrivacySettings_ValueBots
                    } else {
                        return strings.PrivacySettings_ValueBotsPlus("\(countForSelectivePeers(enableFor))").string
                    }
                } else if enableForCloseFriends {
                    if enableFor.isEmpty {
                        return strings.PrivacySettings_LastSeenCloseFriendsPlus("\(countForSelectivePeers(enableFor))").string
                    } else {
                        return strings.PrivacySettings_LastSeenCloseFriends
                    }
                } else {
                    if enableFor.isEmpty {
                        return strings.PrivacySettings_LastSeenNobody
                    } else {
                        return strings.PrivacySettings_LastSeenNobodyPlus("\(countForSelectivePeers(enableFor))").string
                    }
                }
            }
        case let .enableEveryone(disableFor):
            if disableFor.isEmpty {
                return strings.PrivacySettings_LastSeenEverybody
            } else {
                return strings.PrivacySettings_LastSeenEverybodyMinus("\(countForSelectivePeers(disableFor))").string
            }
        case let .enableContacts(enableFor, disableFor, enableForPremium, enableForBots):
            if enableForPremium {
                return strings.PrivacySettings_ValuePremiumAndContacts
            } else if enableForBots {
                return strings.PrivacySettings_ValueBots
            } else {
                if !enableFor.isEmpty && !disableFor.isEmpty {
                    return strings.PrivacySettings_LastSeenContactsMinusPlus("\(countForSelectivePeers(disableFor))", "\(countForSelectivePeers(enableFor))").string
                } else if !enableFor.isEmpty {
                    return strings.PrivacySettings_LastSeenContactsPlus("\(countForSelectivePeers(enableFor))").string
                } else if !disableFor.isEmpty {
                    return strings.PrivacySettings_LastSeenContactsMinus("\(countForSelectivePeers(disableFor))").string
                } else {
                    return strings.PrivacySettings_LastSeenContacts
                }
            }
    }
}

private func privacyAndSecurityControllerEntries(
    presentationData: PresentationData,
    state: PrivacyAndSecurityControllerState,
    privacySettings: AccountPrivacySettings?,
    accessChallengeData: PostboxAccessChallengeData,
    blockedPeerCount: Int?,
    activeWebsitesCount: Int,
    hasTwoStepAuth: Bool?,
    twoStepAuthData: TwoStepVerificationAccessConfiguration?,
    hasPasskeys: Bool?,
    displayPasskeys: Bool,
    canAutoarchive: Bool,
    isPremiumDisabled: Bool,
    isPremium: Bool,
    loginEmail: String?,
    accountPeer: EnginePeer?,
    defaultWebBrowser: String,
    appConfiguration: AppConfiguration,
    simVerification: PrivacyAndSecuritySimVerificationValue?
) -> [PrivacyAndSecurityEntry] {
    let strings = presentationData.strings
    let theme = presentationData.theme
    let loading = strings.Channel_NotificationLoading
    func selectiveValue(_ settings: (AccountPrivacySettings) -> SelectivePrivacySettings) -> String {
        if let privacySettings {
            return stringForSelectiveSettings(strings: strings, settings: settings(privacySettings))
        } else {
            return loading
        }
    }
    
    var phone: String?
    if case let .user(user) = accountPeer {
        phone = user.phone
    }
    let rows = privacyAndSecurityRows(PrivacyAndSecurityRowsInput(
        activeWebsitesCount: activeWebsitesCount,
        displayPasskeys: displayPasskeys,
        showsLoginEmail: privacyAndSecurityShowsLoginEmail(loginEmail: loginEmail, phone: phone, baseLanguageCode: strings.baseLanguageCode),
        showsPremiumRows: privacyAndSecurityShowsPremiumRows(isPremiumDisabled: isPremiumDisabled, isPremium: isPremium),
        canAutoarchive: canAutoarchive,
        showsSimVerification: simVerification != nil
    ))
    
    var entries: [PrivacyAndSecurityEntry] = []
    for row in rows {
        switch row {
        case .blockedPeers:
            let value: String
            switch privacyAndSecurityBlockedPeersValue(count: blockedPeerCount) {
            case .loading:
                value = ""
            case .none:
                value = strings.PrivacySettings_BlockedPeersEmpty
            case let .count(count):
                value = "\(count)"
            }
            entries.append(.blockedPeers(theme, strings.Settings_BlockedUsers, value))
        case .activeSessions:
            entries.append(.activeSessions(theme, strings.PrivacySettings_WebSessions, activeWebsitesCount == 0 ? "" : "\(activeWebsitesCount)"))
        case .passcode:
            let passcodeValue: String
            switch accessChallengeData {
                case .none:
                    passcodeValue = strings.PrivacySettings_PasscodeOff
                default:
                    passcodeValue = strings.PrivacySettings_PasscodeOn
            }
            if let biometricAuthentication = LocalAuth.biometricAuthentication {
                switch biometricAuthentication {
                    case .touchId:
                        entries.append(.passcode(theme, strings.PrivacySettings_PasscodeAndTouchId, false, passcodeValue))
                    case .faceId:
                        entries.append(.passcode(theme, strings.PrivacySettings_PasscodeAndFaceId, true, passcodeValue))
                }
            } else {
                entries.append(.passcode(theme, strings.PrivacySettings_Passcode, false, passcodeValue))
            }
        case .twoStepVerification:
            var twoStepAuthString = ""
            if let hasTwoStepAuth = hasTwoStepAuth {
                twoStepAuthString = hasTwoStepAuth ? strings.PrivacySettings_PasscodeOn : strings.PrivacySettings_PasscodeOff
            }
            entries.append(.twoStepVerification(theme, strings.PrivacySettings_TwoStepAuth, twoStepAuthString, twoStepAuthData))
        case .passkeys:
            var passkeysString = ""
            if let hasPasskeys = hasPasskeys {
                passkeysString = hasPasskeys ? strings.PrivacySettings_PasscodeOn : strings.PrivacySettings_PasscodeOff
            }
            entries.append(.passkeys(theme, strings.PrivacySettings_Passkey, passkeysString))
        case .simVerification:
            let simValue: String
            switch simVerification ?? .notSetUp {
            case .thisDevice:
                simValue = strings.SimBinding_Settings_ThisIPhone
            case .anotherDevice:
                simValue = strings.SimBinding_Settings_AnotherDevice
            case .notSetUp:
                simValue = strings.SimBinding_Settings_NotSetUp
            }
            entries.append(.simVerification(theme, strings.SimBinding_Settings_Row, simValue))
        case .messageAutoremoveTimeout:
            if let privacySettings = privacySettings {
                let value: Int32?
                if let updatingMessageAutoremoveTimeoutValue = state.updatingMessageAutoremoveTimeoutValue {
                    value = updatingMessageAutoremoveTimeoutValue
                } else {
                    value = privacySettings.messageAutoremoveTimeout
                }
                let valueText: String
                if let value {
                    valueText = timeIntervalString(strings: strings, value: value)
                } else {
                    valueText = strings.Autoremove_OptionOff
                }
                entries.append(.messageAutoremoveTimeout(theme, strings.Settings_AutoDeleteTitle, valueText))
            } else {
                entries.append(.messageAutoremoveTimeout(theme, strings.Settings_AutoDeleteTitle, loading))
            }
        case .messageAutoremoveInfo:
            entries.append(.messageAutoremoveInfo(theme, strings.Settings_AutoDeleteInfo))
        case .loginEmail:
            entries.append(.loginEmail(theme, strings.PrivacySettings_LoginEmail, loginEmail))
        case .loginEmailInfo:
            entries.append(.loginEmailInfo(theme, !privacyAndSecurityHasLoginEmail(loginEmail) ? strings.PrivacySettings_LoginEmailSetupInfo : strings.PrivacySettings_LoginEmailInfo))
        case .privacyHeader:
            entries.append(.privacyHeader(theme, strings.PrivacySettings_PrivacyTitle))
        case .phoneNumber:
            entries.append(.phoneNumberPrivacy(theme, strings.PrivacySettings_PhoneNumber, selectiveValue { $0.phoneNumber }))
        case .lastSeen:
            entries.append(.lastSeenPrivacy(theme, strings.PrivacySettings_LastSeen, selectiveValue { $0.presence }))
        case .profilePhoto:
            entries.append(.profilePhotoPrivacy(theme, strings.Privacy_ProfilePhoto, selectiveValue { $0.profilePhoto }))
        case .bio:
            // While the settings load, today's screen titles this row Groups and Channels.
            entries.append(.bioPrivacy(theme, privacySettings == nil ? strings.Privacy_GroupsAndChannels : strings.Privacy_Bio, selectiveValue { $0.bio }))
        case .gifts:
            entries.append(.giftsAutoSavePrivacy(theme, strings.Privacy_Gifts, selectiveValue { $0.giftsAutoSave }))
        case .birthday:
            entries.append(.birthdayPrivacy(theme, strings.Privacy_Birthday, selectiveValue { $0.birthday }))
        case .savedMusic:
            entries.append(.savedMusicPrivacy(theme, strings.Privacy_SavedMusic, selectiveValue { $0.savedMusic }))
        case .forwards:
            entries.append(.forwardPrivacy(theme, strings.Privacy_Forwards, selectiveValue { $0.forwards }))
        case .calls:
            entries.append(.voiceCallPrivacy(theme, strings.Privacy_Calls, selectiveValue { $0.voiceCalls }))
        case .voiceMessages:
            entries.append(.voiceMessagePrivacy(theme, strings.Privacy_VoiceMessages, selectiveValue { isPremium ? $0.voiceMessages : .enableEveryone(disableFor: [:]) }, isPremium))
        case .messages:
            if let privacySettings = privacySettings {
                var effectiveValue = privacySettings.globalSettings.nonContactChatsPrivacy
                if let data = appConfiguration.data, let setting = data["new_noncontact_peers_require_premium_without_ownpremium"] as? Bool, setting {
                } else if !isPremium {
                    effectiveValue = .everybody
                }
                let label: String
                switch effectiveValue {
                case .everybody:
                    label = strings.Settings_Privacy_Messages_ValueEveryone
                case .requirePremium:
                    label = strings.Settings_Privacy_Messages_ValueContactsAndPremium
                case .paidMessages:
                    label = strings.Settings_Privacy_Messages_ValuePaid
                }
                entries.append(.messagePrivacy(theme, label, isPremium))
            } else {
                entries.append(.messagePrivacy(theme, loading, isPremium))
            }
        case .groups:
            // While the settings load, today's screen titles this row Groups and Channels.
            entries.append(.groupPrivacy(theme, privacySettings == nil ? strings.Privacy_GroupsAndChannels : strings.PrivacySettings_InviteItem, selectiveValue { $0.groupInvitations }))
        case .groupsFooter:
            entries.append(.groupPrivacyFooter)
        case .autoArchiveHeader:
            entries.append(.autoArchiveHeader(strings.PrivacySettings_AutoArchiveTitle.uppercased()))
        case .autoArchive:
            if let privacySettings = privacySettings {
                let automaticallyArchiveAndMuteNonContactsValue: Bool
                if let automaticallyArchiveAndMuteNonContacts = state.updatingAutomaticallyArchiveAndMuteNonContacts {
                    automaticallyArchiveAndMuteNonContactsValue = automaticallyArchiveAndMuteNonContacts
                } else {
                    automaticallyArchiveAndMuteNonContactsValue = privacySettings.globalSettings.automaticallyArchiveAndMuteNonContacts
                }
                entries.append(.autoArchive(strings.PrivacySettings_AutoArchive, automaticallyArchiveAndMuteNonContactsValue))
            } else {
                entries.append(.autoArchive(strings.PrivacySettings_AutoArchive, false))
            }
        case .autoArchiveInfo:
            entries.append(.autoArchiveInfo(strings.PrivacySettings_AutoArchiveInfo))
        case .accountHeader:
            entries.append(.accountHeader(theme, strings.PrivacySettings_DeleteAccountTitle.uppercased()))
        case .accountTimeout:
            if let privacySettings = privacySettings {
                let value: Int32
                if let updatingAccountTimeoutValue = state.updatingAccountTimeoutValue {
                    value = updatingAccountTimeoutValue
                } else {
                    value = privacySettings.accountRemovalTimeout
                }
                entries.append(.accountTimeout(theme, strings.PrivacySettings_DeleteAccountIfAwayFor, strings.MessageTimer_Months(privacyAndSecurityAccountTimeoutMonths(seconds: value))))
            } else {
                entries.append(.accountTimeout(theme, strings.PrivacySettings_DeleteAccountIfAwayFor, loading))
            }
        case .accountInfo:
            entries.append(.accountInfo(theme, strings.PrivacySettings_DeleteAccountHelp))
        case .dataSettings:
            entries.append(.dataSettings(theme, strings.PrivacySettings_DataSettings))
        case .dataSettingsInfo:
            entries.append(.dataSettingsInfo(theme, strings.PrivacySettings_DataSettingsHelp))
        case .openLinksIn:
            entries.append(.openLinksIn(theme, strings.ChatSettings_OpenLinksIn, defaultWebBrowser))
        }
    }

    return entries
}

class PrivacyAndSecurityControllerImpl: FormScreen {
}

public func privacyAndSecurityController(
    context: AccountContext,
    initialSettings: AccountPrivacySettings? = nil,
    updatedSettings: ((AccountPrivacySettings?) -> Void)? = nil,
    updatedBlockedPeers: ((BlockedPeersContext?) -> Void)? = nil,
    updatedHasTwoStepAuth: ((Bool) -> Void)? = nil,
    updatedHasPasskeys: ((Bool) -> Void)? = nil,
    focusOnItemTag: PrivacyAndSecurityEntryTag? = nil,
    activeSessionsContext: ActiveSessionsContext? = nil,
    webSessionsContext: WebSessionsContext? = nil,
    blockedPeersContext: BlockedPeersContext? = nil,
    hasTwoStepAuth: Bool? = nil,
    loginEmailPattern: Signal<String?, NoError>? = nil,
    updatedTwoStepAuthData: (() -> Void)? = nil,
    requestPublicPhotoSetup: ((@escaping (UIImage?) -> Void) -> Void)? = nil,
    requestPublicPhotoRemove: ((@escaping () -> Void) -> Void)? = nil
) -> ViewController {
    let statePromise = ValuePromise(PrivacyAndSecurityControllerState(), ignoreRepeated: true)
    let stateValue = Atomic(value: PrivacyAndSecurityControllerState())
    let updateState: ((PrivacyAndSecurityControllerState) -> PrivacyAndSecurityControllerState) -> Void = { f in
        statePromise.set(stateValue.modify { f($0) })
    }
    
    var pushControllerImpl: ((ViewController, Bool) -> Void)?
    var replaceTopControllerImpl: ((ViewController) -> Void)?
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var getNavigationControllerImpl: (() -> NavigationController?)?
    var findAccountTimeoutValueView: (() -> UIView?)?
    var setAccountTimeoutHasContextMenu: ((Bool) -> Void)?
    
    let actionsDisposable = DisposableSet()
    
    let currentInfoDisposable = MetaDisposable()
    actionsDisposable.add(currentInfoDisposable)
    
    let updateAccountTimeoutDisposable = MetaDisposable()
    actionsDisposable.add(updateAccountTimeoutDisposable)
    
    let updateAutoArchiveDisposable = MetaDisposable()
    actionsDisposable.add(updateAutoArchiveDisposable)
    
    let privacySettingsPromise = Promise<AccountPrivacySettings?>()
    privacySettingsPromise.set(.single(initialSettings) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
        
    let blockedPeersContext = blockedPeersContext ?? BlockedPeersContext(account: context.account, subject: .blocked)
    let activeSessionsContext = activeSessionsContext ?? context.engine.privacy.activeSessions()
    let webSessionsContext = webSessionsContext ?? context.engine.privacy.webSessions()
    
    let blockedPeersState = Promise<BlockedPeersContextState>()
    blockedPeersState.set(blockedPeersContext.state)
    
    webSessionsContext.loadMore()
    
    let updateTwoStepAuthDisposable = MetaDisposable()
    actionsDisposable.add(updateTwoStepAuthDisposable)
    

    let updatePasskeyDataDisposable = MetaDisposable()
    actionsDisposable.add(updatePasskeyDataDisposable)

    let twoStepAuthDataValue = Promise<TwoStepVerificationAccessConfiguration?>(nil)
    let hasTwoStepAuthDataValue = twoStepAuthDataValue.get()
    |> mapToSignal { data -> Signal<Bool?, NoError> in
        if let data = data {
            if case .set = data {
                return .single(true)
            } else {
                return .single(false)
            }
        } else {
            return .single(hasTwoStepAuth)
        }
    }
    
    let twoStepAuth = Promise<Bool?>()
    if let hasTwoStepAuth = hasTwoStepAuth {
        twoStepAuth.set(.single(hasTwoStepAuth) |> then(hasTwoStepAuthDataValue))
    } else {
        twoStepAuth.set(hasTwoStepAuthDataValue)
    }

    let passkeysDataValue = Promise<[TelegramPasskey]?>(nil)
    let hasPasskeysDataValue = passkeysDataValue.get()
    |> mapToSignal { data -> Signal<Bool?, NoError> in
        if let data = data {
            return .single(!data.isEmpty)
        } else {
            return .single(nil)
        }
    }

    let passkeys = Promise<Bool?>()
    passkeys.set(hasPasskeysDataValue)
    
    let loginEmail: Signal<String?, NoError>
    if let loginEmailPattern = loginEmailPattern {
        loginEmail = loginEmailPattern
    } else {
        loginEmail = .single(nil)
        |> then(
            context.engine.auth.twoStepAuthData()
            |> map(Optional.init)
            |> `catch` { _ -> Signal<TwoStepAuthData?, NoError> in
                return .single(nil)
            }
            |> map { data -> String? in
                return data?.loginEmailPattern
            }
        )
    }
    
    let updateHasTwoStepAuth: () -> Void = {
        let signal = context.engine.auth.twoStepVerificationConfiguration()
        |> map { value -> TwoStepVerificationAccessConfiguration? in
            return TwoStepVerificationAccessConfiguration(configuration: value, password: nil)
        }
        |> deliverOnMainQueue
        updateTwoStepAuthDisposable.set(
            signal.start(next: { value in
                twoStepAuthDataValue.set(.single(value))
                if let value = value {
                    if case .set = value {
                        updatedHasTwoStepAuth?(true)
                    } else {
                        updatedHasTwoStepAuth?(false)
                    }
                }
            })
        )
    }
    updateHasTwoStepAuth()

    let updateHasPasskeys: () -> Void = {
        let signal = context.engine.auth.passkeysData()
        |> map { value -> [TelegramPasskey]? in
            return value
        }
        |> deliverOnMainQueue
        updatePasskeyDataDisposable.set(
            signal.start(next: { value in
                passkeysDataValue.set(.single(value))
                if let value {
                    updatedHasPasskeys?(!value.isEmpty)
                }
            })
        )
    }
    updateHasPasskeys()
    
    var setupEmailImpl: ((String?) -> Void)?

    var reviewCallPrivacySuggestion = false
    var reviewInvitePrivacySuggestion = false
    var showPrivacySuggestionImpl: (() -> Void)?

    let arguments = PrivacyAndSecurityControllerArguments(account: context.account, openBlockedUsers: {
        pushControllerImpl?(blockedPeersController(context: context, blockedPeersContext: blockedPeersContext), true)
    }, openLastSeenPrivacy: { [currentInfoDisposable] in
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { [weak currentInfoDisposable] info in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .presence, current: info.presence, globalSettings: info.globalSettings, updated: { updated, _, _, updatedGlobalSettings in
                    if let currentInfoDisposable = currentInfoDisposable {
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Void, NoError> in
                            if let value = value {
                                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: updated, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: updatedGlobalSettings ?? value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                            }
                            return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                    }
                }), true)
            }
        }))
    }, openGroupsPrivacy: { [currentInfoDisposable] in
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { [weak currentInfoDisposable] info in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .groupInvitations, current: info.groupInvitations, updated: { updated, _, _, _ in
                    if let currentInfoDisposable = currentInfoDisposable {
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Void, NoError> in
                            if let value = value {
                                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: updated, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                            }
                            return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                        
                        Queue.mainQueue().after(0.3) {
                            showPrivacySuggestionImpl?()
                        }
                    }
                }), true)
            }
        }))
    }, openVoiceCallPrivacy: { [currentInfoDisposable] in
        let privacySignal = privacySettingsPromise.get()
        |> take(1)
        
        let callsSignal = combineLatest(context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.voiceCallSettings]), context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.voipConfiguration)))
        |> take(1)
        |> map { sharedData, view -> (VoiceCallSettings, VoipConfiguration) in
            let voiceCallSettings: VoiceCallSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.voiceCallSettings]?.get(VoiceCallSettings.self) ?? .defaultSettings
            let voipConfiguration = view?.get(VoipConfiguration.self) ?? .defaultValue

            return (voiceCallSettings, voipConfiguration)
        }
        
        currentInfoDisposable.set((combineLatest(privacySignal, callsSignal)
        |> deliverOnMainQueue).start(next: { [weak currentInfoDisposable] info, callSettings in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .voiceCalls, current: info.voiceCalls, callSettings: (info.voiceCallsP2P, callSettings.0), voipConfiguration: callSettings.1, callIntegrationAvailable: CallKitIntegration.isAvailable, updated: { updated, updatedCallSettings, _, _ in
                    if let currentInfoDisposable = currentInfoDisposable, let (updatedCallsPrivacy, updatedCallSettings) = updatedCallSettings  {
                        let _ = updateVoiceCallSettingsSettingsInteractively(accountManager: context.sharedContext.accountManager, { _ in
                            return updatedCallSettings
                        }).start()
                        
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Void, NoError> in
                            if let value = value {
                                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: updated, voiceCallsP2P: updatedCallsPrivacy, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                            }
                            return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                        
                        Queue.mainQueue().after(0.3) {
                            showPrivacySuggestionImpl?()
                        }
                    }
                }), true)
            }
        }))
    }, openProfilePhotoPrivacy: { [currentInfoDisposable] in
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { [weak currentInfoDisposable] info in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .profilePhoto, current: info.profilePhoto, requestPublicPhotoSetup: { completion in
                    requestPublicPhotoSetup?(completion)
                }, requestPublicPhotoRemove: { completion in
                    requestPublicPhotoRemove?(completion)
                }, updated: { updated, _, _, _ in
                    if let currentInfoDisposable = currentInfoDisposable {
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Void, NoError> in
                            if let value = value {
                                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: updated, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                            }
                            return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                    }
                }), true)
            }
        }))
    }, openForwardPrivacy: { [currentInfoDisposable] in
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { [weak currentInfoDisposable] info in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .forwards, current: info.forwards, updated: { updated, _, _, _ in
                    if let currentInfoDisposable = currentInfoDisposable {
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                            |> filter { $0 != nil }
                            |> take(1)
                            |> deliverOnMainQueue
                            |> mapToSignal { value -> Signal<Void, NoError> in
                                if let value = value {
                                    privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: updated, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                                }
                                return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                    }
                }), true)
            }
        }))
    }, openPhoneNumberPrivacy: { [currentInfoDisposable] in
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { [weak currentInfoDisposable] info in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .phoneNumber, current: info.phoneNumber, phoneDiscoveryEnabled: info.phoneDiscoveryEnabled, updated: { updated, _, updatedDiscoveryEnabled, _ in
                    if let currentInfoDisposable = currentInfoDisposable {
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Void, NoError> in
                            if let value = value {
                                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: updated, phoneDiscoveryEnabled: updatedDiscoveryEnabled ?? value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                            }
                            return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                    }
                }), true)
            }
        }))
    }, openVoiceMessagePrivacy: { [currentInfoDisposable] in
        let signal = combineLatest(
            context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)),
            privacySettingsPromise.get()
        )
        |> take(1)
        |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { [weak currentInfoDisposable] peer, info in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .voiceMessages, current: info.voiceMessages, updated: { updated, _, _, _ in
                    if let currentInfoDisposable = currentInfoDisposable {
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                            |> filter { $0 != nil }
                            |> take(1)
                            |> deliverOnMainQueue
                            |> mapToSignal { value -> Signal<Void, NoError> in
                                if let value = value {
                                    privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: updated, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                                }
                                return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                    }
                }), true)
            }
        }))
    }, openBioPrivacy: { [currentInfoDisposable] in
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { [weak currentInfoDisposable] info in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .bio, current: info.bio, updated: { updated, _, _, _ in
                    if let currentInfoDisposable = currentInfoDisposable {
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Void, NoError> in
                            if let value = value {
                                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: updated, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                            }
                            return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                    }
                }), true)
            }
        }))
    }, openBirthdayPrivacy: { [currentInfoDisposable] in
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { [weak currentInfoDisposable] info in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .birthday, current: info.birthday, updated: { updated, _, _, _ in
                    if let currentInfoDisposable = currentInfoDisposable {
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Void, NoError> in
                            if let value = value {
                                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: updated, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                            }
                            return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                    }
                }), true)
            }
        }))
    }, openSavedMusicPrivacy: { [currentInfoDisposable] in
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { [weak currentInfoDisposable] info in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .savedMusic, current: info.savedMusic, updated: { updated, _, _, _ in
                    if let currentInfoDisposable = currentInfoDisposable {
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Void, NoError> in
                            if let value = value {
                                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: updated, globalSettings: value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                            }
                            return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                    }
                }), true)
            }
        }))
    }, openPasscode: {
        let _ = passcodeOptionsAccessController(context: context, replaceController: { controller in
            replaceTopControllerImpl?(controller)
        }, authorizationCompleted: { result in
            guard case let .success(session) = result else { return }
            guard let replaceTopControllerImpl else { session.invalidate(); return }
            replaceTopControllerImpl(passcodeOptionsController(context: context, settingsSession: session))
        }).start(next: { controller in
            if let controller = controller {
                pushControllerImpl?(controller, true)
            }
        })
    }, openTwoStepVerification: { data in
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> deliverOnMainQueue).start(next: { peer in
            if let data = data {
                switch data {
                case .set:
                    break
                case let .notSet(pendingEmail):
                    if pendingEmail == nil {
                        var phoneNumber: String?
                        if case let .user(user) = peer {
                            phoneNumber = user.phone
                        }
                        
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        let controller = TwoFactorAuthSplashScreen(sharedContext: context.sharedContext, engine: .authorized(context.engine), mode: .intro(.init(
                            title: presentationData.strings.TwoFactorSetup_Intro_Title,
                            text: presentationData.strings.TwoFactorSetup_Intro_Text,
                            actionText: presentationData.strings.TwoFactorSetup_Intro_Action,
                            doneText: presentationData.strings.TwoFactorSetup_Done_Action,
                            phoneNumber: phoneNumber
                        )))

                        pushControllerImpl?(controller, true)
                        return
                    }
                }
            }

            let controller = twoStepVerificationUnlockSettingsController(context: context, mode: .access(intro: false, data: data.flatMap({ Signal<TwoStepVerificationUnlockSettingsControllerData, NoError>.single(.access(configuration: $0)) })))
            pushControllerImpl?(controller, true)
        })
    }, openPasskeys: {
        Task { @MainActor in
            let initialPasskeysData = await (passkeysDataValue.get() |> take(1)).get()
            let passkeysScreen = PasskeysScreen(context: context, displaySkip: false, initialPasskeysData: initialPasskeysData, passkeysDataUpdated: { passkeysData in
                passkeysDataValue.set(.single(passkeysData))
            }, completion: {}, cancel: {})
            pushControllerImpl?(passkeysScreen, true)
        }
    }, openActiveSessions: {
        pushControllerImpl?(recentSessionsController(context: context, activeSessionsContext: activeSessionsContext, webSessionsContext: webSessionsContext, websitesOnly: true), true)
    }, toggleArchiveAndMuteNonContacts: { archiveValue in
        updateState { state in
            var state = state
            state.updatingAutomaticallyArchiveAndMuteNonContacts = archiveValue
            return state
        }
        let applyTimeout: Signal<Void, NoError> = privacySettingsPromise.get()
        |> filter { $0 != nil }
        |> take(1)
        |> deliverOnMainQueue
        |> mapToSignal { value -> Signal<Void, NoError> in
            if let value = value {
                var globalSettings = value.globalSettings
                globalSettings.automaticallyArchiveAndMuteNonContacts = archiveValue
                
                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
            }
            return .complete()
        }
        
        updateAutoArchiveDisposable.set((context.engine.privacy.updateAccountAutoArchiveChats(value: archiveValue)
        |> mapToSignal { _ -> Signal<Void, NoError> in }
        |> then(applyTimeout)
        |> deliverOnMainQueue).start(completed: {
            updateState { state in
                var state = state
                state.updatingAutomaticallyArchiveAndMuteNonContacts = nil
                return state
            }
        }))
    }, setupAccountAutoremove: { [updateAccountTimeoutDisposable] in
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        updateAccountTimeoutDisposable.set(signal.start(next: { [weak updateAccountTimeoutDisposable] privacySettingsValue in
            if let privacySettingsValue = privacySettingsValue {
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let timeoutAction: (Int32) -> Void = { timeout in
                    if let updateAccountTimeoutDisposable = updateAccountTimeoutDisposable {
                        updateState { state in
                            var state = state
                            state.updatingAccountTimeoutValue = timeout
                            return state
                        }
                        let applyTimeout: Signal<Void, NoError> = privacySettingsPromise.get()
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Void, NoError> in
                            if let value = value {
                                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: value.globalSettings, accountRemovalTimeout: timeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                            }
                            return .complete()
                        }
                        updateAccountTimeoutDisposable.set((context.engine.privacy.updateAccountRemovalTimeout(timeout: timeout)
                        |> then(applyTimeout)
                        |> deliverOnMainQueue).start(completed: {
                            updateState { state in
                                var state = state
                                state.updatingAccountTimeoutValue = nil
                                return state
                            }
                        }))
                    }
                }
                let timeoutValues: [Int32] = [
                    1 * 30 * 24 * 60 * 60,
                    3 * 30 * 24 * 60 * 60,
                    6 * 30 * 24 * 60 * 60,
                    365 * 24 * 60 * 60,
                    548 * 24 * 60 * 60,
                    730 * 24 * 60 * 60
                ]
                var timeoutItems: [ContextMenuItem] = timeoutValues.map { value in
                    return .action(ContextMenuActionItem(text: presentationData.strings.MessageTimer_Months(max(1, value / (60 * 60 * 24 * 30))), icon: { theme in
                        if privacySettingsValue.accountRemovalTimeout == value {
                            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
                        } else {
                            return UIImage()
                        }
                    }, action: { _, f in
                        f(.default)
                        timeoutAction(value)
                    }, accessibilityIsSelected: privacySettingsValue.accountRemovalTimeout == value))
                }
                timeoutItems.append(.separator)
                timeoutItems.append(.action(ContextMenuActionItem(text: presentationData.strings.PrivacySettings_DeleteAccountNow, textColor: .destructive, icon: { _ in
                    return nil
                }, action: { _, f in
                    f(.default)

                    guard let navigationController = getNavigationControllerImpl?() else {
                        return
                    }
                    
                    let _ = (combineLatest(twoStepAuth.get(), twoStepAuthDataValue.get())
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { hasTwoStepAuth, twoStepAuthData in
                        let optionsController = deleteAccountOptionsController(context: context, navigationController: navigationController, hasTwoStepAuth: hasTwoStepAuth ?? false, twoStepAuthData: twoStepAuthData)
                        pushControllerImpl?(optionsController, true)
                    })
                })))

                guard let sourceView = findAccountTimeoutValueView?() else {
                    return
                }
                let contextController = makeContextController(
                    presentationData: presentationData,
                    source: .reference(PrivacyAndSecurityContextReferenceContentSource(sourceView: sourceView)),
                    items: .single(ContextController.Items(content: .list(timeoutItems))),
                    gesture: nil
                )
                setAccountTimeoutHasContextMenu?(true)
                contextController.dismissed = {
                    setAccountTimeoutHasContextMenu?(false)
                }
                presentInGlobalOverlayImpl?(contextController)
            }
        }))
    }, setupMessageAutoremove: {
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        updateAccountTimeoutDisposable.set(signal.start(next: { privacySettingsValue in
            if let privacySettingsValue {
                pushControllerImpl?(globalAutoremoveScreen(context: context, initialValue: privacySettingsValue.messageAutoremoveTimeout ?? 0, updated: { updatedValue in
                    let applyTimeout: Signal<Void, NoError> = privacySettingsPromise.get()
                    |> filter { $0 != nil }
                    |> take(1)
                    |> deliverOnMainQueue
                    |> mapToSignal { value -> Signal<Void, NoError> in
                        if let value = value {
                            privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: updatedValue == 0 ? nil : updatedValue)))
                        }
                        return .complete()
                    }
                    let _ = applyTimeout.start()
                }), true)
            }
        }))
    }, openDataSettings: {
        pushControllerImpl?(dataPrivacyController(context: context), true)
    }, openBrowserSelection: {
        let controller = webBrowserSettingsController(context: context)
        pushControllerImpl?(controller, true)
    }, openEmailSettings: { emailPattern in
        if let emailPattern, !emailPattern.contains(" ") {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let controller = textAlertController(
                context: context, title: emailPattern, text: presentationData.strings.PrivacySettings_LoginEmailAlertText, actions: [
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.PrivacySettings_LoginEmailAlertChange, action: {
                        setupEmailImpl?(emailPattern)
                    }),
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                                        
                    })
                ], actionLayout: .vertical
            )
            presentControllerImpl?(controller)
        } else {
            setupEmailImpl?(nil)
        }
    }, openMessagePrivacy: {
        let _ = (privacySettingsPromise.get()
        |> filter { $0 != nil }
        |> take(1)
        |> deliverOnMainQueue).start(next: { privacySettings in
            guard let privacySettings else {
                return
            }
            pushControllerImpl?(incomingMessagePrivacyScreen(context: context, value: privacySettings.globalSettings.nonContactChatsPrivacy, exceptions: privacySettings.noPaidMessages, update: { settingValue in
                updateState { state in
                    var state = state
                    state.updatingOnlyAllowPremiumNonContacts = settingValue != .everybody
                    return state
                }
                let applyTimeout: Signal<Void, NoError> = privacySettingsPromise.get()
                |> filter { $0 != nil }
                |> take(1)
                |> deliverOnMainQueue
                |> mapToSignal { value -> Signal<Void, NoError> in
                    if let value = value {
                        var globalSettings = value.globalSettings
                        globalSettings.nonContactChatsPrivacy = settingValue
                        
                        privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: value.giftsAutoSave, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                    }
                    return .complete()
                }
                
                updateAutoArchiveDisposable.set((context.engine.privacy.updateNonContactChatsPrivacy(value: settingValue)
                |> mapToSignal { _ -> Signal<Void, NoError> in }
                |> then(applyTimeout)
                |> deliverOnMainQueue).start(completed: {
                    updateState { state in
                        var state = state
                        state.updatingOnlyAllowPremiumNonContacts = nil
                        return state
                    }
                }))
                
                if case .everybody = privacySettings.globalSettings.nonContactChatsPrivacy {
                    if case .everybody = settingValue {
                        
                    } else {
                        if case .enableEveryone = privacySettings.voiceCalls {
                            reviewCallPrivacySuggestion = true
                        }
                        if case .enableEveryone = privacySettings.groupInvitations {
                            reviewInvitePrivacySuggestion = true
                        }
                        Queue.mainQueue().after(0.3) {
                            showPrivacySuggestionImpl?()
                        }
                    }
                }
            }), true)
        })
    }, openGiftsPrivacy: { [currentInfoDisposable] in
        let signal = privacySettingsPromise.get()
        |> take(1)
        |> deliverOnMainQueue
        currentInfoDisposable.set(signal.start(next: { [weak currentInfoDisposable] info in
            if let info = info {
                pushControllerImpl?(selectivePrivacySettingsController(context: context, kind: .giftsAutoSave, current: info.giftsAutoSave, globalSettings: info.globalSettings, updated: { updated, _, _, updatedGlobalSettings in
                    if let currentInfoDisposable = currentInfoDisposable {
                        let applySetting: Signal<Void, NoError> = privacySettingsPromise.get()
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { value -> Signal<Void, NoError> in
                            if let value = value {
                                privacySettingsPromise.set(.single(AccountPrivacySettings(presence: value.presence, groupInvitations: value.groupInvitations, voiceCalls: value.voiceCalls, voiceCallsP2P: value.voiceCallsP2P, profilePhoto: value.profilePhoto, forwards: value.forwards, phoneNumber: value.phoneNumber, phoneDiscoveryEnabled: value.phoneDiscoveryEnabled, voiceMessages: value.voiceMessages, bio: value.bio, birthday: value.birthday, giftsAutoSave: updated, noPaidMessages: value.noPaidMessages, savedMusic: value.savedMusic, globalSettings: updatedGlobalSettings ?? value.globalSettings, accountRemovalTimeout: value.accountRemovalTimeout, messageAutoremoveTimeout: value.messageAutoremoveTimeout)))
                            }
                            return .complete()
                        }
                        currentInfoDisposable.set(applySetting.start())
                    }
                }), true)
            }
        }))
    }, openSimVerification: {
        pushControllerImpl?(context.sharedContext.makeSimVerificationScreen(context: context, startsMainAction: false), true)
    })
    
    actionsDisposable.add(context.engine.peers.managedUpdatedRecentPeers().start())

    actionsDisposable.add((privacySettingsPromise.get()
    |> deliverOnMainQueue).start(next: { settings in
        updatedSettings?(settings)
    }))
    
    actionsDisposable.add((blockedPeersState.get()
    |> deliverOnMainQueue).start(next: { _ in
        updatedBlockedPeers?(blockedPeersContext)
    }))
    
    var displayPasskeys = false
    if let data = context.currentAppConfiguration.with({ $0 }).data {
        if let _ = data["ios_display_passkeys"] {
            displayPasskeys = true
        } else if let isDev = data["dev"] as? Double, isDev == 1.0 {
            displayPasskeys = true
        }
    }
    
    let webBrowserData = combineLatest(
        context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.contactSynchronizationSettings, ApplicationSpecificSharedDataKeys.webBrowserSettings]),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.webBrowserSettings))
    )
    
    // SIM binding (Part 3, spec K): the row shows while the server's SIM binding UI is on and the state says `required`.
    let simVerification: Signal<PrivacyAndSecuritySimVerificationValue?, NoError> = combineLatest(
        context.engine.accountData.simBindState(),
        context.engine.accountData.simBindSwitches()
    )
    |> map { state, switches -> PrivacyAndSecuritySimVerificationValue? in
        guard let state, switches.uiEnabled, state.required else {
            return nil
        }
        return privacyAndSecuritySimVerificationValue(bound: state.bound, primary: state.primary)
    }
    |> distinctUntilChanged
    
    let signal = combineLatest(
        queue: .mainQueue(),
        context.sharedContext.presentationData,
        statePromise.get(),
        privacySettingsPromise.get(),
        context.sharedContext.accountManager.noticeEntry(key: ApplicationSpecificNotice.secretChatLinkPreviewsKey()),
        webBrowserData,
        context.engine.peers.recentPeers(),
        blockedPeersState.get(),
        webSessionsContext.state,
        context.sharedContext.accountManager.accessChallengeData(),
        combineLatest(twoStepAuth.get(), twoStepAuthDataValue.get()),
        combineLatest(passkeys.get(), passkeysDataValue.get()),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)),
        loginEmail,
        simVerification
    )
    |> map { presentationData, state, privacySettings, noticeView, webBrowserData, recentPeers, blockedPeersState, activeWebsitesState, accessChallengeData, twoStepAuth, passkeys, appConfiguration, accountPeer, loginEmail, simVerification -> FormScreenContent in
        var canAutoarchive = false
        if let data = appConfiguration.data, let hasAutoarchive = data["autoarchive_setting_available"] as? Bool {
            canAutoarchive = hasAutoarchive
        }
        
        let isPremium = accountPeer?.isPremium ?? false
        let isPremiumDisabled = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).isPremiumDisabled
        let localWebBrowserSettings = webBrowserData.0.entries[ApplicationSpecificSharedDataKeys.webBrowserSettings]?.get(WebBrowserSettings.self) ?? WebBrowserSettings.defaultSettings
        let accountWebBrowserSettings = webBrowserData.1?.get(AccountWebBrowserSettings.self) ?? AccountWebBrowserSettings.defaultSettings

        let options = availableOpenInOptions(context: context, item: .url(url: "https://telegram.org"))
        let defaultWebBrowser: String
        if accountWebBrowserSettings.openExternalBrowser {
            var defaultExternalBrowser = localWebBrowserSettings.defaultWebBrowser
            if defaultExternalBrowser == nil || defaultExternalBrowser == "inApp" || defaultExternalBrowser == "inAppSafari" {
                defaultExternalBrowser = "safari"
            }
            if let option = options.first(where: { $0.identifier == defaultExternalBrowser }) {
                defaultWebBrowser = option.title
            } else {
                defaultWebBrowser = "Safari"
            }
        } else {
            defaultWebBrowser = presentationData.strings.WebBrowser_Telegram
        }
        
        let entries = privacyAndSecurityControllerEntries(presentationData: presentationData, state: state, privacySettings: privacySettings, accessChallengeData: accessChallengeData.data, blockedPeerCount: blockedPeersState.totalCount, activeWebsitesCount: activeWebsitesState.sessions.count, hasTwoStepAuth: twoStepAuth.0, twoStepAuthData: twoStepAuth.1, hasPasskeys: passkeys.0, displayPasskeys: displayPasskeys, canAutoarchive: canAutoarchive, isPremiumDisabled: isPremiumDisabled, isPremium: isPremium, loginEmail: loginEmail, accountPeer: accountPeer, defaultWebBrowser: defaultWebBrowser, appConfiguration: appConfiguration, simVerification: simVerification)
        
        return FormScreenContent(
            presentationData: presentationData,
            title: presentationData.strings.PrivacySettings_Title,
            backTitle: presentationData.strings.Common_Back,
            rightButton: (privacySettings == nil || state.updatingAccountTimeoutValue != nil) ? .activity : nil,
            // ItemList's state for this screen was `animateChanges: false`.
            animateChanges: false,
            sections: formSections(entries, section: { AnyHashable($0.section.rawValue) }, element: { $0.formElement(presentationData: presentationData, arguments: arguments) })
        )
    }
    |> afterDisposed {
        actionsDisposable.dispose()
    }
    
    let controller = PrivacyAndSecurityControllerImpl(context: context, content: signal, focusTag: focusOnItemTag)
    pushControllerImpl = { [weak controller] c, animated in
        (controller?.navigationController as? NavigationController)?.pushViewController(c, animated: animated)
    }
    replaceTopControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.replaceTopController(c, animated: true)
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root), with: nil)
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    getNavigationControllerImpl = {  [weak controller] in
        return (controller?.navigationController as? NavigationController)
    }
    findAccountTimeoutValueView = { [weak controller] in
        return controller?.rowValueView(tag: PrivacyAndSecurityEntryTag.accountTimeout)
    }
    setAccountTimeoutHasContextMenu = { [weak controller] hasContextMenu in
        controller?.setRowHasContextMenu(tag: PrivacyAndSecurityEntryTag.accountTimeout, hasContextMenu)
    }

    controller.didAppear = { _ in
        updateHasTwoStepAuth()
    }
        
    showPrivacySuggestionImpl = {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        if reviewCallPrivacySuggestion {
            reviewCallPrivacySuggestion = false
            let alertController = textAlertController(
                context: context,
                title: presentationData.strings.Privacy_Review_Calls_Title,
                text: presentationData.strings.Privacy_Review_Calls_Text,
                actions: [
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Privacy_Review_Review, action: {
                        arguments.openVoiceCallPrivacy()
                    }),
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                        Queue.mainQueue().after(0.3) {
                            showPrivacySuggestionImpl?()
                        }
                    })
                ],
                actionLayout: .vertical
            )
            presentControllerImpl?(alertController)
        } else if reviewInvitePrivacySuggestion {
            reviewInvitePrivacySuggestion = false
            let alertController = textAlertController(
                context: context,
                title: presentationData.strings.Privacy_Review_Invite_Title,
                text: presentationData.strings.Privacy_Review_Invite_Text,
                actions: [
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Privacy_Review_Review, action: {
                        arguments.openGroupsPrivacy()
                    }),
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                        Queue.mainQueue().after(0.3) {
                            showPrivacySuggestionImpl?()
                        }
                    })
                ],
                actionLayout: .vertical
            )
            presentControllerImpl?(alertController)
        }
    }
        
    setupEmailImpl = { emailPattern in
        let controller = loginEmailSetupController(context: context, blocking: false, emailPattern: emailPattern, navigationController: getNavigationControllerImpl?(), completion: {
            updatedTwoStepAuthData?()
        }, dismiss: {})
        pushControllerImpl?(controller, true)
    }
    
    return controller
}
