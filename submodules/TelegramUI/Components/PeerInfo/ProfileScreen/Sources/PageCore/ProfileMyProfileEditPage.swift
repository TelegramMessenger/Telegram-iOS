import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import PhoneNumberFormat
import PeerInfoData
import ProfileModel
import ItemListUI
import PeerNameColorItem

/// My Profile's edit page builders (slice 7b), shared by profile v2's My Profile and Settings v2's edit mode (plan 2
/// Task 5, a move out of `ProfileScreenComponent.View`): the facts the page's sections come from, the comments' texts,
/// and each row as a card row.
enum ProfileMyProfileEditPage {
    /// The facts `profileMyProfileEditSections` reads, from the data and the session's drafts.
    static func facts(data: PeerInfoScreenData?, context: AccountContext, session: ProfileEditSession, personalChannels: [TelegramAdminedPublicChannel]?, strings: PresentationStrings) -> ProfileMyProfileEditFacts {
        guard let form = session.myProfile else {
            return ProfileMyProfileEditFacts()
        }
        let privacy = data?.globalSettings?.privacySettings
        func audience(_ settings: SelectivePrivacySettings?) -> ProfilePrivacyAudience? {
            switch settings {
            case .enableEveryone:
                return .everyone
            case .enableContacts:
                return .contacts
            case .disableEveryone:
                return .nobody
            case .none:
                return nil
            }
        }
        var phone = ""
        if case let .user(user) = data?.peer, let number = user.phone {
            phone = formatPhoneNumber(context: context, number: number)
        }
        var username = ""
        if let addressName = data?.peer?.addressName, !addressName.isEmpty {
            username = "@\(addressName)"
        }
        var showsPersonalChannel = data?.personalChannel != nil
        if let personalChannels, !personalChannels.isEmpty {
            showsPersonalChannel = true
        }
        return ProfileMyProfileEditFacts(
            hasCachedData: data?.cachedData is CachedUserData,
            bioIsEmpty: session.about.isEmpty,
            bioPrivacy: audience(privacy?.bio),
            birthday: form.currentBirthday.flatMap { stringForCompactBirthday($0, strings: strings) },
            isEditingBirthday: form.isEditingBirthday,
            phone: phone,
            username: username,
            birthdayPrivacy: audience(privacy?.birthday),
            showsPersonalChannel: showsPersonalChannel,
            personalChannelTitle: data?.personalChannel?.peer.chatOrMonoforumMainPeer?.compactDisplayTitle,
            automationBotTitle: data?.businessConnectedBot.flatMap { "@\($0.compactDisplayTitle)" }
        )
    }

    /// My Profile's comments' texts (SI:408-478, :542).
    static func commentText(_ row: ProfileEditRow, facts: ProfileMyProfileEditFacts, strings: PresentationStrings) -> String? {
        switch row {
        case .myProfileBioPrivacy:
            switch profileBioPrivacyComment(bioIsEmpty: facts.bioIsEmpty, privacy: facts.bioPrivacy) {
            case .empty:
                return strings.Settings_About_PrivacyHelpEmpty
            case .audience(.everyone):
                return strings.Settings_About_PrivacyHelpEveryone
            case .audience(.contacts):
                return strings.Settings_About_PrivacyHelpContacts
            case .audience(.nobody):
                return strings.Settings_About_PrivacyHelpNobody
            }
        case .myProfileBirthdayPrivacy:
            switch facts.birthdayPrivacy {
            case .everyone:
                return strings.Settings_Birthday_PrivacyHelpEveryone
            case .contacts:
                return strings.Settings_Birthday_PrivacyHelpContacts
            case .nobody:
                return strings.Settings_Birthday_PrivacyHelpNobody
            case .none:
                return nil
            }
        case .myProfileChatAutomationInfo:
            return strings.Settings_ChatAutomationInfo
        default:
            return nil
        }
    }

    /// My Profile's rows in edit mode (slice 7b): today's items (SI:438-542), each with its settings icon and label; the
    /// birthday's picker a row of its own (`onBirthday`: the picker's value).
    static func row(_ row: ProfileEditRow, id: String, data: PeerInfoScreenData?, context: AccountContext, presentationData: PresentationData, session: ProfileEditSession?, rowsContext c: ProfileBotRowsContext, contents: inout [String: ProfileInfoRowCustomContent], onBirthday: @escaping (TelegramBirthday) -> Void) -> ProfileInfoCardView.Row? {
        let strings = c.strings
        switch row {
        case let .myProfileBirthday(text, isOpen):
            // Today's: "Add" without a birthday, the accent while the picker is open, no arrow.
            let valueText = text ?? strings.Settings_Birthday_Add
            let value = NSAttributedString(string: valueText, font: Font.regular(c.fontSize), textColor: isOpen ? c.colors.accentAction : c.colors.label)
            return ProfileScreenComponent.disclosureRow(id: id, icon: PresentationResourcesSettings.birthday, title: strings.Settings_Birthday, value: .attributed(value), hasArrow: false, rowsContext: c, contents: &contents)
        case .myProfileBirthdayPicker:
            guard let form = session?.myProfile, let birthday = form.currentBirthday else {
                return nil
            }
            let content = (contents[id] as? ProfileBirthdayPickerRowContent) ?? ProfileBirthdayPickerRowContent()
            contents[id] = content
            content.state = ProfileBirthdayPickerRowContent.State(theme: presentationData.theme, strings: strings, value: birthday, textColor: c.colors.value)
            content.onValue = onBirthday
            return ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: false, hasMenu: false, accessibilityLabel: strings.Settings_Birthday, custom: content)
        case let .myProfilePhone(phone):
            return ProfileScreenComponent.disclosureRow(id: id, icon: PresentationResourcesSettings.recentCalls, title: strings.Settings_PhoneNumber, value: .text(phone), rowsContext: c, contents: &contents)
        case let .myProfileUsername(username):
            return ProfileScreenComponent.disclosureRow(id: id, icon: PresentationResourcesSettings.email, title: strings.Settings_Username, value: .text(username), rowsContext: c, contents: &contents)
        case .myProfileColor:
            // Today's swatch: the name colour (a collectible's too) and the profile colour (SI:493-512).
            var colors: [PeerNameColors.Colors] = []
            if case let .user(user) = data?.peer {
                let dark = presentationData.theme.overallDarkAppearance
                if let nameColor = user.nameColor {
                    switch nameColor {
                    case let .preset(nameColor):
                        colors.append(context.peerNameColors.get(nameColor, dark: dark))
                    case let .collectible(collectibleColor):
                        colors.append(collectibleColor.peerNameColors(dark: dark))
                    }
                }
                if let profileColor = user.effectiveProfileColor.flatMap({ context.peerNameColors.getProfile($0, dark: dark, subject: .palette) }) {
                    colors.append(profileColor)
                }
            }
            return ProfileScreenComponent.disclosureRow(id: id, icon: PresentationResourcesSettings.yourColor, title: strings.Settings_YourColor, value: .image(generateSettingsMenuPeerColorsLabelIcon(colors: colors)), rowsContext: c, contents: &contents)
        case let .myProfilePersonalChannel(title):
            return ProfileScreenComponent.disclosureRow(id: id, icon: PresentationResourcesSettings.channels, title: strings.Settings_PersonalChannelItem, value: .text(title ?? strings.Settings_PersonalChannelEmptyValue), rowsContext: c, contents: &contents)
        case let .myProfileChatAutomation(botTitle):
            return ProfileScreenComponent.disclosureRow(id: id, icon: PresentationResourcesSettings.aiTools, title: strings.Settings_ChatAutomation, value: .text(botTitle ?? strings.Settings_ChatAutomationOff), rowsContext: c, contents: &contents)
        default:
            return nil
        }
    }
}
