import XCTest
@testable import SettingsModel

/// The Settings tab's rules (Settings v2, plan 2 Task 1), against today's `PeerInfoSettingsItems.swift`,
/// `PeerInfoScreenSettingsActions.swift` and the tab item in `PeerInfoScreen.swift` (Q §1.3, §1.4, §4).
final class SettingsModelTests: XCTestCase {
    private func facts() -> SettingsFacts {
        return SettingsFacts()
    }

    private func rows(_ facts: SettingsFacts, in section: SettingsSection) -> [SettingsRow] {
        return settingsSections(facts).first(where: { $0.section == section })?.rows ?? []
    }

    func testEditRowsFollowPremiumAndUsername() {
        var f = self.facts()
        f.hasUsername = false
        XCTAssertEqual(self.rows(f, in: .edit), [.photo(hasPhoto: false), .setUsername])
        f.isPremium = true
        f.hasEmojiStatus = true
        f.hasPhoto = true
        f.hasUsername = true
        XCTAssertEqual(self.rows(f, in: .edit), [.setEmojiStatus(hasStatus: true), .profileColor, .photo(hasPhoto: true)])
    }

    func testOneSuggestionByPriority() {
        XCTAssertEqual(settingsSuggestion(gracePremium: true, validatePhone: true, validatePassword: true, setupPassword: true), .gracePremium)
        XCTAssertEqual(settingsSuggestion(gracePremium: false, validatePhone: true, validatePassword: true, setupPassword: true), .validatePhone)
        XCTAssertEqual(settingsSuggestion(gracePremium: false, validatePhone: false, validatePassword: true, setupPassword: true), .validatePassword)
        XCTAssertEqual(settingsSuggestion(gracePremium: false, validatePhone: false, validatePassword: false, setupPassword: true), .setupPassword)
        XCTAssertNil(settingsSuggestion(gracePremium: false, validatePhone: false, validatePassword: false, setupPassword: false))
        var f = self.facts()
        f.suggestion = .validatePassword
        XCTAssertEqual(self.rows(f, in: .phone), [.suggestion(.validatePassword)])
    }

    func testAccountsSectionOnlyWithOtherAccounts() {
        var f = self.facts()
        XCTAssertTrue(self.rows(f, in: .accounts).isEmpty)
        f.otherAccounts = [SettingsAccount(id: 7, unread: 3)]
        XCTAssertEqual(self.rows(f, in: .accounts), [.account(SettingsAccount(id: 7, unread: 3)), .addAccount])
    }

    func testWalletRowNeedsAvailabilityAndShowsBalanceAboveACent() {
        var f = self.facts()
        XCTAssertTrue(self.rows(f, in: .wallet).isEmpty)
        f.walletAvailable = true
        f.walletBalanceNano = 10_000_000
        XCTAssertEqual(self.rows(f, in: .wallet), [.wallet(showsBalance: false)])
        f.walletBalanceNano = 10_000_001
        XCTAssertEqual(self.rows(f, in: .wallet), [.wallet(showsBalance: true)])
    }

    func testProxyRowNeedsServers() {
        var f = self.facts()
        XCTAssertTrue(self.rows(f, in: .proxy).isEmpty)
        f.proxy = .disabled
        XCTAssertEqual(self.rows(f, in: .proxy), [.proxy(.disabled)])
        f.proxy = .socks5
        XCTAssertEqual(self.rows(f, in: .proxy), [.proxy(.socks5)])
    }

    func testBotsInTheirOrderWithTheirNewBadge() {
        var f = self.facts()
        f.bots = [SettingsBot(id: 1, isNew: true), SettingsBot(id: 2, isNew: false)]
        XCTAssertEqual(self.rows(f, in: .apps), [.bot(SettingsBot(id: 1, isNew: true)), .bot(SettingsBot(id: 2, isNew: false))])
    }

    func testContactsRowOnlyWithTheNewsFeed() {
        var f = self.facts()
        XCTAssertEqual(self.rows(f, in: .shortcuts), [.savedMessages, .recentCalls, .devices(.empty), .chatFolders])
        f.newsFeedEnabled = true
        f.contactsWarning = true
        XCTAssertEqual(self.rows(f, in: .shortcuts), [.savedMessages, .recentCalls, .contacts(warning: true), .devices(.empty), .chatFolders])
    }

    func testAdvancedRowsInTodaysOrder() {
        var f = self.facts()
        f.notificationsWarning = true
        f.powerSavingOn = true
        XCTAssertEqual(self.rows(f, in: .advanced), [.notifications(warning: true), .privacy, .dataAndStorage, .appearance, .powerSaving(isOn: true), .language])
    }

    func testGiftMarketRowOnlyWithStarsState() {
        var f = self.facts()
        f.starsValue = 0
        XCTAssertTrue(self.rows(f, in: .payment).contains(.giftMarket))
        // Shown with "Send a Gift": not without a stars state.
        f.starsValue = nil
        XCTAssertFalse(self.rows(f, in: .payment).contains(.giftMarket))
    }

    func testPaymentRowsFollowPremiumDisabledAndBalances() {
        var f = self.facts()
        // Premium enabled, no stars or TON state: Premium and Business.
        XCTAssertEqual(self.rows(f, in: .payment), [.premium, .business])
        f.starsValue = 0
        f.starsIsPositive = false
        XCTAssertEqual(self.rows(f, in: .payment), [.premium, .stars(showsBalance: false), .business, .giftMarket, .sendGift])
        // Premium disabled: only what a balance or the account's own Premium keeps.
        f.premiumDisabled = true
        XCTAssertTrue(self.rows(f, in: .payment).isEmpty)
        f.contextIsPremium = true
        f.starsValue = 5
        f.starsIsPositive = true
        f.tonValue = 1
        XCTAssertEqual(self.rows(f, in: .payment), [.premium, .stars(showsBalance: true), .ton, .business, .giftMarket, .sendGift])
        f.tonValue = 0
        XCTAssertFalse(self.rows(f, in: .payment).contains(.ton))
    }

    func testPassportOnlyWithValues() {
        var f = self.facts()
        XCTAssertTrue(self.rows(f, in: .extra).isEmpty)
        f.hasPassport = true
        XCTAssertEqual(self.rows(f, in: .extra), [.passport])
    }

    func testAccountLimitThreeOrFourWithPremiumTestsNotCounted() {
        let free = SettingsAccountKind(isPremium: false, isTest: false)
        let premium = SettingsAccountKind(isPremium: true, isTest: false)
        let test = SettingsAccountKind(isPremium: true, isTest: true)
        XCTAssertEqual(settingsAddAccountLimit(current: free, others: [free]).reached, false)
        XCTAssertEqual(settingsAddAccountLimit(current: free, others: [free, free]).reached, true)
        XCTAssertEqual(settingsAddAccountLimit(current: free, others: [free, free]).count, 3)
        XCTAssertEqual(settingsAddAccountLimit(current: premium, others: [free, free]).reached, false)
        XCTAssertEqual(settingsAddAccountLimit(current: free, others: [premium, free]).reached, false)
        XCTAssertEqual(settingsAddAccountLimit(current: free, others: [free, test, test]).reached, false)
        // A test current account does not raise the limit.
        XCTAssertEqual(settingsAddAccountLimit(current: SettingsAccountKind(isPremium: true, isTest: true), others: [free, free]).reached, true)
    }

    func testTabBadgeAttentionOnlyForWarningsPhoneAndPassword() {
        XCTAssertEqual(settingsTabBadge(notificationsWarning: false, validatePhone: false, validatePassword: false, otherAccountsUnread: 0), SettingsTabBadge.none)
        XCTAssertEqual(settingsTabBadge(notificationsWarning: false, validatePhone: false, validatePassword: false, otherAccountsUnread: 12), .count(12))
        XCTAssertEqual(settingsTabBadge(notificationsWarning: true, validatePhone: false, validatePassword: false, otherAccountsUnread: 12), .attention)
        XCTAssertEqual(settingsTabBadge(notificationsWarning: false, validatePhone: true, validatePassword: false, otherAccountsUnread: 0), .attention)
        XCTAssertEqual(settingsTabBadge(notificationsWarning: false, validatePhone: false, validatePassword: true, otherAccountsUnread: 0), .attention)
    }

    func testDevicesLabel() {
        XCTAssertEqual(settingsDevicesLabel(otherSessions: nil, qrLoginEnabled: true), .empty)
        XCTAssertEqual(settingsDevicesLabel(otherSessions: 0, qrLoginEnabled: true), .addDevice)
        XCTAssertEqual(settingsDevicesLabel(otherSessions: 0, qrLoginEnabled: false), .empty)
        XCTAssertEqual(settingsDevicesLabel(otherSessions: 2, qrLoginEnabled: false), .count(3))
        XCTAssertEqual(settingsDevicesLabel(otherSessions: 2, qrLoginEnabled: true), .count(3))
    }

    func testSwitchOffWithKillswitchOrWithoutFlag() {
        XCTAssertFalse(SettingsV2Switch.opensV2(debugFlag: false, serverKillswitch: false, rememberedKillswitch: nil))
        XCTAssertTrue(SettingsV2Switch.opensV2(debugFlag: true, serverKillswitch: false, rememberedKillswitch: true))
        XCTAssertFalse(SettingsV2Switch.opensV2(debugFlag: true, serverKillswitch: true, rememberedKillswitch: nil))
        XCTAssertFalse(SettingsV2Switch.opensV2(debugFlag: true, serverKillswitch: nil, rememberedKillswitch: true))
        XCTAssertTrue(SettingsV2Switch.opensV2(debugFlag: true, serverKillswitch: nil, rememberedKillswitch: nil))
        XCTAssertEqual(SettingsV2Switch.serverKillswitch(hasServerConfiguration: true, appConfigurationValue: { $0 == "ios_killswitch_disable_settings_v2" ? false : nil }), true)
        XCTAssertNil(SettingsV2Switch.serverKillswitch(hasServerConfiguration: false, appConfigurationValue: { _ in true }))
    }

    func testSwitchMemoryPerAccount() {
        let defaults = UserDefaults(suiteName: "SettingsModelTests.\(UUID().uuidString)")!
        let memory = SettingsV2SwitchMemory(defaults: defaults)
        XCTAssertNil(memory.remembered(accountId: 1))
        memory.remember(true, accountId: 1)
        XCTAssertEqual(memory.remembered(accountId: 1), true)
        XCTAssertEqual(memory.remembered(accountId: 2), true, "the newest value for an account with none")
        memory.remember(false, accountId: 2)
        XCTAssertEqual(memory.remembered(accountId: 1), true)
        XCTAssertEqual(memory.remembered(accountId: 2), false)
    }

    func testSectionsInTodaysOrderWithoutEmptyOnes() {
        var f = self.facts()
        f.suggestion = .setupPassword
        f.hasPassport = true
        let sections = settingsSections(f).map(\.section)
        XCTAssertEqual(sections, [.edit, .phone, .myProfile, .shortcuts, .advanced, .payment, .extra, .support])
        XCTAssertEqual(self.rows(f, in: .myProfile), [.myProfile])
        XCTAssertEqual(self.rows(f, in: .support), [.askQuestion, .faq, .features])
    }
}
