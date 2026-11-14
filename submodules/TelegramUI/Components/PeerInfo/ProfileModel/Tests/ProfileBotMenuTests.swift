import XCTest
@testable import ProfileModel

/// A bot's More menu (slice 4a), as today's (`PeerInfoScreenPerformButtonAction.swift:480-553`): Share Bot with a
/// username, the privacy policy (its URL, else none with a `/privacy` command, else the default one), the bot's
/// `/settings`, `/help` and `/privacy` in the commands' order; none of a user's items but Translate, Auto-Delete,
/// Report and Clear Messages.
final class ProfileBotMenuTests: XCTestCase {
    private func input(bot: ProfileBotMenuFacts?, isContact: Bool = false) -> ProfileMoreMenuInput {
        var input = ProfileMoreMenuInput(isSecretChat: false, isContact: isContact, isSupport: false, isDeleted: false, isBlocked: false, hasPhone: true, hasEncryptionKey: false, sendsPaidMessages: false, giftsDisallowed: false, walletAvailable: true, canTranslateChat: false, autoDeleteSeconds: nil, sharingDisabled: false, canReport: true)
        input.bot = bot
        return input
    }

    /// The menu's kinds, a separator as nil.
    private func kinds(_ entries: [ProfileMenuEntry]) -> [ProfileMenuItemKind?] {
        return entries.map { entry in
            if case let .item(item) = entry {
                return item.kind
            }
            return nil
        }
    }

    private func action(_ kind: ProfileMenuItemKind, in entries: [ProfileMenuEntry]) -> [ProfileAction?] {
        return entries.compactMap { entry in
            if case let .item(item) = entry, item.kind == kind {
                return item.action
            }
            return nil
        }
    }

    func test_botMenu_shareNeedsUsername() {
        let withUsername = profileUserMoreMenu(input(bot: ProfileBotMenuFacts(hasUsername: true, hasBotInfo: false, privacyPolicyUrl: nil, commands: [])))
        XCTAssertEqual(action(.shareBot, in: withUsername), [.shareBot])
        let without = profileUserMoreMenu(input(bot: ProfileBotMenuFacts(hasUsername: false, hasBotInfo: false, privacyPolicyUrl: nil, commands: [])))
        XCTAssertTrue(action(.shareBot, in: without).isEmpty)
    }

    func test_botMenu_privacyPrecedence() {
        // The bot's URL first.
        let url = profileUserMoreMenu(input(bot: ProfileBotMenuFacts(hasUsername: false, hasBotInfo: true, privacyPolicyUrl: "https://example.com/p", commands: ["privacy"])))
        XCTAssertEqual(action(.botPrivacy, in: url), [.openBotPrivacyPolicy(.url("https://example.com/p"))])
        // No URL and a /privacy command: the command, once.
        let command = profileUserMoreMenu(input(bot: ProfileBotMenuFacts(hasUsername: false, hasBotInfo: true, privacyPolicyUrl: nil, commands: ["privacy"])))
        XCTAssertEqual(action(.botPrivacy, in: command), [.botCommand(.privacy)])
        // Neither: Telegram's default policy.
        let fallback = profileUserMoreMenu(input(bot: ProfileBotMenuFacts(hasUsername: false, hasBotInfo: true, privacyPolicyUrl: nil, commands: [])))
        XCTAssertEqual(action(.botPrivacy, in: fallback), [.openBotPrivacyPolicy(.defaultUrl)])
        // The bot's info not loaded: no privacy item and no commands.
        let unloaded = profileUserMoreMenu(input(bot: ProfileBotMenuFacts(hasUsername: false, hasBotInfo: false, privacyPolicyUrl: nil, commands: ["help"])))
        XCTAssertTrue(action(.botPrivacy, in: unloaded).isEmpty)
        XCTAssertTrue(action(.botHelp, in: unloaded).isEmpty)
    }

    func test_botMenu_commandsInOrder() {
        let menu = profileUserMoreMenu(input(bot: ProfileBotMenuFacts(hasUsername: true, hasBotInfo: true, privacyPolicyUrl: "https://example.com/p", commands: ["start", "help", "privacy", "settings"])))
        // The URL's item stands before the commands; /privacy is not added again; others are not offered.
        XCTAssertEqual(kinds(menu), [.shareBot, .botPrivacy, .botHelp, .botSettings, nil, .autoDelete(current: nil), .report, .clearMessages])
        XCTAssertEqual(action(.botHelp, in: menu), [.botCommand(.help)])
        XCTAssertEqual(action(.botSettings, in: menu), [.botCommand(.settings)])
    }

    func test_botMenu_noUserItems() {
        // A contact bot with a phone, a wallet and gifts allowed still gets none of a user's items.
        let menu = profileUserMoreMenu(input(bot: ProfileBotMenuFacts(hasUsername: false, hasBotInfo: false, privacyPolicyUrl: nil, commands: []), isContact: true))
        XCTAssertEqual(kinds(menu), [.autoDelete(current: nil), .report, .clearMessages])
    }

    /// Final review I1: a bot's history clears for the account only (today's `ClearPeerHistory` has no for-everyone
    /// type for a bot, `PeerInfoScreen.swift:7603-7604`, so `openClearHistory` offers only "Delete for me").
    func test_botMenu_clearHistoryForMeOnly() {
        let menu = profileUserMoreMenu(input(bot: ProfileBotMenuFacts(hasUsername: false, hasBotInfo: false, privacyPolicyUrl: nil, commands: [])))
        let submenu = menu.compactMap { entry -> [ProfileMenuEntry]? in
            if case let .item(item) = entry, item.kind == .clearMessages {
                return item.submenu
            }
            return nil
        }.first ?? []
        XCTAssertEqual(kinds(submenu), [.back, nil, .clearConfirmationTitle, .deleteForMe])
        XCTAssertEqual(action(.deleteForMe, in: submenu), [.clearHistory(forEveryone: false)])
    }

    func test_userMenu_unchanged() {
        let menu = profileUserMoreMenu(input(bot: nil))
        XCTAssertEqual(kinds(menu), [.changeWallpaper, .startSecretChat, .sendGift, .sendMoney, nil, .autoDelete(current: nil), .disableSharing, .report, .clearMessages])
    }
}
