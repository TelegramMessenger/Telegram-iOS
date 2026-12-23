import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import PeerInfoData
import ItemListUI
import ItemListPeerItem
import PhoneNumberFormat
import SettingsModel
import WalletContext
import NewsFeedSupport
import DeviceAccess

/// What a Settings row's tap does (today's `PeerInfoInteraction` calls from `PeerInfoSettingsItems.swift`).
enum SettingsRowAction {
    case open(SettingsDestination)
    case switchAccount(AccountRecordId)
    case dismissSuggestion(ServerProvidedSuggestion)
    case openBot(AttachMenuBot)
}

/// The Settings rows as card rows (`ProfileSectionStackView`), with today's titles, icons and labels
/// (`PeerInfoSettingsItems.swift`), what each row's tap does, and the accounts' long-press menus.
struct SettingsCardRows {
    var sections: [ProfileSectionStackView.Section]
    var actions: [String: SettingsRowAction]
    var accountMenus: [String: AccountRecordId]
}

enum SettingsRowBuilder {
    /// Today's balance label (Money, Stars, TON): the list font, the fraction smaller, the secondary colour.
    static func balanceText(_ formatted: String, fontSize: CGFloat, color: UIColor, dateTimeFormat: PresentationDateTimeFormat) -> NSAttributedString {
        let smallLabelFont = Font.regular(floor(fontSize / 17.0 * 13.0))
        let labelFont = Font.regular(fontSize)
        return tonAmountAttributedString(formatted, integralFont: labelFont, fractionalFont: smallLabelFont, color: color, decimalSeparator: dateTimeFormat.decimalSeparator)
    }

    /// Money's label: the balance padded to two decimals (today's).
    static func walletBalanceText(_ balance: Int64, fontSize: CGFloat, color: UIColor, dateTimeFormat: PresentationDateTimeFormat) -> NSAttributedString {
        var formatted = formatTonAmountText(balance, dateTimeFormat: dateTimeFormat)
        if let decimalRange = formatted.range(of: dateTimeFormat.decimalSeparator) {
            let fractionalDigitsCount = formatted[decimalRange.upperBound...].count
            formatted += String(repeating: "0", count: max(0, 2 - fractionalDigitsCount))
        } else {
            formatted += dateTimeFormat.decimalSeparator + "00"
        }
        return balanceText(formatted, fontSize: fontSize, color: color, dateTimeFormat: dateTimeFormat)
    }

    static func build(sections model: [(section: SettingsSection, rows: [SettingsRow])], data: PeerInfoScreenData, context: AccountContext, presentationData: PresentationData, rowsContext c: ProfileBotRowsContext, botIcons: [EnginePeer.Id: UIImage], openFaq: @escaping (String) -> Void, accountInteraction: (AccountRecordId) -> ProfileMemberRowContent.ItemInteraction?, contents: inout [String: ProfileInfoRowCustomContent]) -> SettingsCardRows {
        let strings = presentationData.strings
        let theme = c.theme
        let dateTimeFormat = presentationData.dateTimeFormat
        var actions: [String: SettingsRowAction] = [:]
        var accountMenus: [String: AccountRecordId] = [:]
        var sections: [ProfileSectionStackView.Section] = []

        func actionRow(_ id: String, title: String, image: UIImage?, action rowAction: SettingsRowAction) -> ProfileInfoCardView.Row {
            actions[id] = rowAction
            return ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(string: title, font: Font.regular(c.fontSize), textColor: ProfileInfoCardView.textSentinels.accentAction), icon: image.map { .leadingWide(settingsWhiteIcon($0)) }, iconTint: .accent, isAction: true, hasTap: true, accessibilityLabel: title, separatorInset: image == nil ? nil : ProfileInfoRowView.wideIconTextX)
        }
        func action(_ id: String, title: String, image: UIImage?, destination: SettingsDestination) -> ProfileInfoCardView.Row {
            return actionRow(id, title: title, image: image, action: .open(destination))
        }
        func disclosure(_ id: String, icon: UIImage?, title: String, value: ProfileDisclosureRowContent.Value = .none, titleBadge: ProfileDisclosureRowContent.TitleBadge? = nil, valueAccessibilityText: String? = nil, destination: SettingsDestination) -> ProfileInfoCardView.Row {
            actions[id] = .open(destination)
            return ProfileScreenComponent.disclosureRow(id: id, icon: icon, title: title, value: value, titleBadge: titleBadge, valueAccessibilityText: valueAccessibilityText, rowsContext: c, contents: &contents)
        }
        func notice(_ id: String, title: String, text: String, isWarning: Bool, linkAction: ((InfoListItemLinkAction) -> Void)?) -> ProfileInfoCardView.Row {
            let content = (contents[id] as? SettingsInfoRowContent) ?? SettingsInfoRowContent()
            contents[id] = content
            content.state = SettingsInfoRowContent.State(presentationData: presentationData, title: title, text: .markdown(text), isWarning: isWarning, linkAction: linkAction, coloredText: c.isColored ? (c.colors.value, c.colors.label, c.colors.accentAction) : nil)
            return ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: false, hasMenu: false, accessibilityLabel: title, custom: content)
        }
        let accountsAndPeers = data.globalSettings?.accountsAndPeers ?? []
        let bots = data.globalSettings?.bots ?? []

        for (section, rows) in model {
            var cardRows: [ProfileInfoCardView.Row] = []
            for row in rows {
                switch row {
                case let .setEmojiStatus(hasStatus):
                    cardRows.append(action("edit.emojiStatus", title: hasStatus ? strings.PeerInfo_ChangeEmojiStatus : strings.PeerInfo_SetEmojiStatus, image: UIImage(bundleImageName: hasStatus ? "Settings/EditEmojiStatus" : "Settings/SetEmojiStatus"), destination: .emojiStatus))
                case .profileColor:
                    cardRows.append(action("edit.profileColor", title: strings.PeerInfo_ChangeProfileColor, image: UIImage(bundleImageName: "Premium/BoostPerk/CoverColor"), destination: .profileColor))
                case let .photo(hasPhoto):
                    cardRows.append(action("edit.photo", title: hasPhoto ? strings.Settings_ChangeProfilePhoto : strings.Settings_SetProfilePhotoOrVideo, image: UIImage(bundleImageName: "Settings/SetAvatar"), destination: .avatar))
                case .setUsername:
                    cardRows.append(action("edit.username", title: strings.Settings_SetUsername, image: UIImage(bundleImageName: "Settings/SetUsername"), destination: .username))
                case let .suggestion(suggestion):
                    // Today's notices (`PeerInfoSettingsItems.swift:86-121`), the grace period's strings in English as
                    // today's.
                    switch suggestion {
                    case .gracePremium:
                        cardRows.append(notice("phone.notice", title: "Your access to Telegram Premium will expire soon!", text: "Unfortunately, your latest payment didn't come through. To keep your access to exclusive features, please renew the subscription.", isWarning: true, linkAction: nil))
                        cardRows.append(actionRow("phone.action1", title: "Restore Subscription", image: nil, action: .open(.premiumManagement)))
                    case .validatePhone:
                        var phone = ""
                        if case let .user(user) = data.peer {
                            phone = user.phone ?? ""
                        }
                        let phoneNumber = formatPhoneNumber(context: context, number: phone)
                        let anchor = strings.Settings_CheckPhoneNumberFAQAnchor
                        cardRows.append(notice("phone.notice", title: strings.Settings_CheckPhoneNumberTitle(phoneNumber).string, text: strings.Settings_CheckPhoneNumberText, isWarning: false, linkAction: { link in
                            if case .tap = link {
                                openFaq(anchor)
                            }
                        }))
                        cardRows.append(actionRow("phone.action1", title: strings.Settings_KeepPhoneNumber(phoneNumber).string, image: nil, action: .dismissSuggestion(.validatePhoneNumber)))
                        cardRows.append(actionRow("phone.action2", title: strings.Settings_ChangePhoneNumber, image: nil, action: .open(.phoneNumber)))
                    case .validatePassword:
                        cardRows.append(notice("phone.notice", title: strings.Settings_CheckPasswordTitle, text: strings.Settings_CheckPasswordText, isWarning: false, linkAction: { _ in }))
                        cardRows.append(actionRow("phone.action1", title: strings.Settings_KeepPassword, image: nil, action: .dismissSuggestion(.validatePassword)))
                        cardRows.append(actionRow("phone.action2", title: strings.Settings_TryEnterPassword, image: nil, action: .open(.rememberPassword)))
                    case .setupPassword:
                        cardRows.append(notice("phone.notice", title: strings.Settings_SuggestSetupPasswordTitle, text: strings.Settings_SuggestSetupPasswordText, isWarning: false, linkAction: { _ in }))
                        cardRows.append(actionRow("phone.action2", title: strings.Settings_SuggestSetupPasswordAction, image: nil, action: .open(.passwordSetup)))
                    }
                case let .account(account):
                    // Today's `PeerInfoScreenMemberItem(isAccount: true)`: the account's avatar and name on its own
                    // engine, its unread count as a badge; a tap switches to it, a long press opens its menu.
                    var found = accountsAndPeers.first(where: { $0.0.account.id.int64 == account.id })
                    #if DEBUG
                    if found == nil, settingsV2DebugFakeRows, account.id == context.account.id.int64, let peer = data.peer {
                        found = (context, peer, 3)
                    }
                    #endif
                    guard let (accountContext, peer, badgeCount) = found else {
                        continue
                    }
                    let id = "account_\(account.id)"
                    let itemContext = ItemListPeerItem.Context.custom(ItemListPeerItem.Context.Custom(
                        accountPeerId: accountContext.account.peerId,
                        engine: accountContext.engine,
                        animationCache: context.animationCache,
                        animationRenderer: context.animationRenderer,
                        isPremiumDisabled: false,
                        resolveInlineStickers: { fileIds in
                            return context.engine.stickers.resolveInlineStickers(fileIds: fileIds)
                        }
                    ))
                    let member: PeerInfoMember = .account(peer: EngineRenderedPeer(peer: peer))
                    let content = (contents[id] as? ProfileMemberRowContent) ?? ProfileMemberRowContent()
                    contents[id] = content
                    // Today's: a tap switches and a long press opens the account's menu over its chat list (the row's),
                    // the swipe reveals Log Out (the item's).
                    let interaction = accountInteraction(accountContext.account.id)
                    content.state = ProfileMemberRowContent.State(context: context, presentationData: presentationData, enclosingPeer: peer, member: member, colors: c.colors, isColored: c.isColored, openStories: nil, itemContext: itemContext, badge: badgeCount > 0 ? compactNumericCountString(Int(badgeCount), decimalSeparator: dateTimeFormat.decimalSeparator) : nil, itemInteraction: interaction)
                    actions[id] = .switchAccount(accountContext.account.id)
                    accountMenus[id] = accountContext.account.id
                    cardRows.append(ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: true, hasMenu: true, accessibilityLabel: content.accessibilityText, accessibilityMoreLabel: strings.Common_More, custom: content, separatorInset: 65.0))
                case .addAccount:
                    cardRows.append(actionRow("addAccount", title: strings.Settings_AddAccount, image: PresentationResourcesItemList.plusIconImage(theme), action: .open(.addAccount)))
                case let .bot(settingsBot):
                    // Today's bot rows: the app's settings icon (loaded by the view), its short name, "NEW" while not
                    // activated or showing its disclaimer.
                    guard let bot = bots.first(where: { $0.peer.id.id._internalGetInt64Value() == settingsBot.id }) else {
                        continue
                    }
                    let id = "bot_\(settingsBot.id)"
                    actions[id] = .openBot(bot)
                    let titleBadge = settingsBot.isNew ? ProfileDisclosureRowContent.TitleBadge(text: strings.Settings_New, color: theme.list.itemAccentColor) : nil
                    cardRows.append(ProfileScreenComponent.disclosureRow(id: id, icon: botIcons[bot.peer.id] ?? UIImage(), title: bot.shortName, value: .none, titleBadge: titleBadge, rowsContext: c, contents: &contents))
                case .myProfile:
                    cardRows.append(disclosure("myProfile", icon: PresentationResourcesSettings.myProfile, title: strings.Settings_MyProfile, destination: .profile))
                case let .wallet(showsBalance):
                    let value: ProfileDisclosureRowContent.Value
                    if showsBalance, let balance = data.globalSettings?.walletBalance {
                        value = .attributed(walletBalanceText(balance, fontSize: c.fontSize, color: c.colors.label, dateTimeFormat: dateTimeFormat))
                    } else {
                        value = .none
                    }
                    cardRows.append(disclosure("wallet", icon: PresentationResourcesSettings.money, title: strings.Settings_Money, value: value, titleBadge: ProfileDisclosureRowContent.TitleBadge(text: strings.Settings_New, color: theme.list.itemCheckColors.fillColor), destination: .wallet))
                case let .proxy(state):
                    let label: String
                    switch state {
                    case .disabled:
                        label = strings.Settings_ProxyDisabled
                    case .telegram:
                        label = strings.SocksProxySetup_ProxyTelegram
                    case .web:
                        label = strings.SocksProxySetup_ProxyWeb
                    case .socks5:
                        label = strings.SocksProxySetup_ProxySocks5
                    }
                    cardRows.append(disclosure("proxy", icon: PresentationResourcesSettings.proxy, title: strings.Settings_Proxy, value: .text(label), destination: .proxy))
                case .savedMessages:
                    cardRows.append(disclosure("savedMessages", icon: PresentationResourcesSettings.savedMessages, title: strings.Settings_SavedMessages, destination: .savedMessages))
                case .recentCalls:
                    cardRows.append(disclosure("recentCalls", icon: PresentationResourcesSettings.recentCalls, title: strings.CallSettings_RecentCalls, destination: .recentCalls))
                case let .contacts(warning):
                    cardRows.append(disclosure("contacts", icon: PresentationResourcesSettings.contacts, title: strings.Contacts_Title, value: warning ? .roundBadge("!", theme.list.itemDestructiveColor) : .none, destination: .contacts))
                case let .devices(label):
                    let text: String
                    switch label {
                    case .empty:
                        text = ""
                    case .addDevice:
                        text = strings.Settings_AddDevice
                    case let .count(count):
                        text = "\(count)"
                    }
                    cardRows.append(disclosure("devices", icon: PresentationResourcesSettings.devices, title: strings.Settings_Devices, value: text.isEmpty ? .none : .text(text), destination: .devices))
                case .chatFolders:
                    cardRows.append(disclosure("chatFolders", icon: PresentationResourcesSettings.chatFolders, title: strings.Settings_ChatFolders, destination: .chatFolders))
                case let .notifications(warning):
                    cardRows.append(disclosure("notifications", icon: PresentationResourcesSettings.notifications, title: strings.Settings_NotificationsAndSounds, value: warning ? .roundBadge("!", theme.list.itemDestructiveColor) : .none, valueAccessibilityText: warning ? strings.VoiceOver_TabBar_AttentionRequired : nil, destination: .notificationsAndSounds))
                case .privacy:
                    cardRows.append(disclosure("privacy", icon: PresentationResourcesSettings.security, title: strings.Settings_PrivacySettings, destination: .privacyAndSecurity))
                case .dataAndStorage:
                    cardRows.append(disclosure("dataAndStorage", icon: PresentationResourcesSettings.dataAndStorage, title: strings.Settings_ChatSettings, destination: .dataAndStorage))
                case .appearance:
                    cardRows.append(disclosure("appearance", icon: PresentationResourcesSettings.appearance, title: strings.Settings_Appearance, destination: .appearance))
                case let .powerSaving(isOn):
                    cardRows.append(disclosure("powerSaving", icon: PresentationResourcesSettings.powerSaving, title: strings.Settings_PowerSaving, value: .text(isOn ? strings.Settings_PowerSavingOn : strings.Settings_PowerSavingOff), destination: .powerSaving))
                case .language:
                    let languageName = strings.primaryComponent.localizedName
                    cardRows.append(disclosure("language", icon: PresentationResourcesSettings.language, title: strings.Settings_AppLanguage, value: .text(languageName.isEmpty ? strings.Localization_LanguageName : languageName), destination: .language))
                case .premium:
                    cardRows.append(disclosure("premium", icon: PresentationResourcesSettings.premium, title: strings.Settings_Premium, destination: .premium))
                case let .stars(showsBalance):
                    var value: ProfileDisclosureRowContent.Value = .none
                    if showsBalance, let starsState = data.starsState {
                        value = .attributed(balanceText(formatStarsAmountText(starsState.balance, dateTimeFormat: dateTimeFormat), fontSize: c.fontSize, color: c.colors.label, dateTimeFormat: dateTimeFormat))
                    }
                    cardRows.append(disclosure("stars", icon: PresentationResourcesSettings.stars, title: strings.Settings_Stars, value: value, destination: .stars))
                case .ton:
                    var value: ProfileDisclosureRowContent.Value = .none
                    if let tonState = data.tonState {
                        value = .attributed(balanceText(formatTonAmountText(tonState.balance.value, dateTimeFormat: dateTimeFormat), fontSize: c.fontSize, color: c.colors.label, dateTimeFormat: dateTimeFormat))
                    }
                    cardRows.append(disclosure("ton", icon: PresentationResourcesSettings.gramEarnings, title: strings.Settings_MyTon, value: value, destination: .ton))
                case .business:
                    cardRows.append(disclosure("business", icon: PresentationResourcesSettings.business, title: strings.Settings_Business, destination: .businessSetup))
                case .sendGift:
                    cardRows.append(disclosure("sendGift", icon: PresentationResourcesSettings.premiumGift, title: strings.Settings_SendGift, destination: .premiumGift))
                case .passport:
                    cardRows.append(disclosure("passport", icon: PresentationResourcesSettings.passport, title: strings.Settings_Passport, destination: .passport))
                case .watch:
                    cardRows.append(disclosure("watch", icon: PresentationResourcesSettings.watch, title: strings.Settings_AppleWatch, destination: .watch))
                case .askQuestion:
                    cardRows.append(disclosure("support", icon: PresentationResourcesSettings.support, title: strings.Settings_Support, destination: .support))
                case .faq:
                    cardRows.append(disclosure("faq", icon: PresentationResourcesSettings.faq, title: strings.Settings_FAQ, destination: .faq))
                case .features:
                    cardRows.append(disclosure("tips", icon: PresentationResourcesSettings.tips, title: strings.Settings_Tips, destination: .tips))
                case .addContact:
                    cardRows.append(disclosure("addContact", icon: PresentationResourcesSettings.privateChats, title: strings.Contacts_AddContact, destination: .addContact))
                case .supportSettings:
                    cardRows.append(disclosure("supportSettings", icon: PresentationResourcesSettings.support, title: strings.Support_Settings_Title, destination: .supportSettings))
                case .logOut:
                    let content = (contents["logOut"] as? SettingsCenteredActionRowContent) ?? SettingsCenteredActionRowContent()
                    contents["logOut"] = content
                    content.state = SettingsCenteredActionRowContent.State(title: strings.Settings_Logout, color: c.colors.destructiveAction, fontSize: c.fontSize)
                    actions["logOut"] = .open(.logout)
                    cardRows.append(ProfileInfoCardView.Row(id: "logOut", label: "", value: NSAttributedString(), hasTap: true, hasMenu: false, accessibilityLabel: strings.Settings_Logout, custom: content))
                }
            }
            if !cardRows.isEmpty {
                sections.append(ProfileSectionStackView.Section(id: "settings.\(section.rawValue)", header: nil, rows: cardRows, footer: nil))
            }
        }
        return SettingsCardRows(sections: sections, actions: actions, accountMenus: accountMenus)
    }
}

/// The facts the Settings model needs, from the settings data (today's `settingsItems` reads).
func settingsFacts(data: PeerInfoScreenData, context: AccountContext) -> SettingsFacts {
    var f = SettingsFacts()
    f.isSupportAccount = context.supportContext != nil
    if case let .user(user) = data.peer {
        f.isPremium = user.isPremium
        f.hasEmojiStatus = user.emojiStatus != nil
    }
    f.hasPhoto = !(data.peer?.profileImageRepresentations.isEmpty ?? true)
    f.hasUsername = data.peer.flatMap { !($0.addressName ?? "").isEmpty } ?? true
    let appConfiguration = context.currentAppConfiguration.with { $0 }
    if let settings = data.globalSettings {
        let isUser: Bool
        if case .user = data.peer {
            isUser = true
        } else {
            isUser = false
        }
        f.suggestion = settingsSuggestion(gracePremium: settings.premiumGracePeriod, validatePhone: settings.suggestPhoneNumberConfirmation && isUser, validatePassword: settings.suggestPasswordConfirmation, setupPassword: settings.suggestPasswordSetup)
        f.otherAccounts = settings.accountsAndPeers.map { SettingsAccount(id: $0.0.account.id.int64, unread: $0.2) }
        f.walletAvailable = WalletConfiguration.with(appConfiguration: appConfiguration).isAvailable
        f.walletBalanceNano = settings.walletBalance
        if !settings.proxySettings.servers.isEmpty {
            if settings.proxySettings.enabled, let activeServer = settings.proxySettings.activeServer {
                switch activeServer.connection {
                case .mtp:
                    f.proxy = .telegram
                case .web:
                    f.proxy = .web
                case .socks5:
                    f.proxy = .socks5
                }
            } else {
                f.proxy = .disabled
            }
        }
        f.bots = settings.bots.map { SettingsBot(id: $0.peer.id.id._internalGetInt64Value(), isNew: $0.flags.contains(.notActivated) || $0.flags.contains(.showInSettingsDisclaimer)) }
        f.contactsWarning = settings.contactsWarning
        f.otherSessionsCount = settings.otherSessionsCount
        f.qrLoginEnabled = settings.enableQRLogin
        f.notificationsWarning = shouldDisplayNotificationsPermissionWarning(status: settings.notificationAuthorizationStatus, suppressed: settings.notificationWarningSuppressed)
        f.hasPassport = settings.hasPassport
        f.hasWatchApp = settings.hasWatchApp
    }
    // Premium from the settings data's account peer, as `f.isPremium`: `context.isPremium` follows it later.
    var isAccountPremium = context.isPremium
    if case let .user(user) = data.peer {
        isAccountPremium = user.isPremium
    }
    f.newsFeedEnabled = isNewsFeedEnabled(appConfiguration: appConfiguration, isPremium: isAccountPremium, isSupportAccount: context.supportContext != nil)
    #if DEBUG
    // `SIMCTL_CHILD_TG_SETTINGS_V2_FAKE_ROWS=1`: a password check's notice and this account again as another account (its
    // actions only log), to see those rows on a simulator with one account and no suggestion.
    if settingsV2DebugFakeRows {
        f.suggestion = .validatePassword
        f.otherAccounts.append(SettingsAccount(id: context.account.id.int64, unread: 3))
    }
    #endif
    f.powerSavingOn = data.isPowerSavingEnabled == true
    f.premiumDisabled = PremiumConfiguration.with(appConfiguration: appConfiguration).isPremiumDisabled
    f.contextIsPremium = context.isPremium
    if let starsState = data.starsState {
        f.starsValue = starsState.balance.value
        f.starsIsPositive = starsState.balance > StarsAmount.zero
    }
    if let tonState = data.tonState {
        f.tonValue = tonState.balance.value
    }
    return f
}

/// Which rows a section shows, ignoring their values (a label, a balance, a badge) but not their identities (an
/// account, a mini app, the suggestion's kind): a change of it animates (today's relayout on suggestion flips and on the
/// mini apps' count).
struct SettingsRowsKey: Equatable {
    var section: SettingsSection
    var rows: [String]

    static func kind(_ row: SettingsRow) -> String {
        switch row {
        case let .suggestion(suggestion):
            return "suggestion.\(suggestion)"
        case let .account(account):
            return "account.\(account.id)"
        case let .bot(bot):
            return "bot.\(bot.id)"
        case .setEmojiStatus:
            return "setEmojiStatus"
        case .photo:
            return "photo"
        case .wallet:
            return "wallet"
        case .proxy:
            return "proxy"
        case .contacts:
            return "contacts"
        case .devices:
            return "devices"
        case .notifications:
            return "notifications"
        case .powerSaving:
            return "powerSaving"
        case .stars:
            return "stars"
        default:
            return "\(row)"
        }
    }
}

#if DEBUG
/// `TG_SETTINGS_V2_FAKE_ROWS=1` (DEBUG): the suggestion notice and a fake other account (`settingsFacts`).
let settingsV2DebugFakeRows: Bool = ProcessInfo.processInfo.environment["TG_SETTINGS_V2_FAKE_ROWS"] == "1"
/// `TG_SETTINGS_V2_FAKE_NO_BIRTHDAY=1` (DEBUG): edit mode starts as for an account without a birthday, and Done saves
/// nothing, so a check on an account that has one never removes it.
let settingsV2DebugNoBirthday: Bool = ProcessInfo.processInfo.environment["TG_SETTINGS_V2_FAKE_NO_BIRTHDAY"] == "1"
#endif

/// The action rows' icons drawn white, as the card's tint expects (`ProfileTintImageView` multiplies its colour into the
/// image): the bundle's black glyphs and the theme's accent plus would otherwise keep their own colours, black and blue,
/// where the card's accent is white (a coloured look). One per source image; the source is kept so its identity holds.
private var settingsWhiteIcons: [ObjectIdentifier: (source: UIImage, white: UIImage)] = [:]

private func settingsWhiteIcon(_ image: UIImage) -> UIImage {
    let key = ObjectIdentifier(image)
    if let entry = settingsWhiteIcons[key], entry.source === image {
        return entry.white
    }
    let white = generateTintedImage(image: image, color: .white) ?? image
    settingsWhiteIcons[key] = (image, white)
    return white
}
