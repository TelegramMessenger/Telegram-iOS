import XCTest
@testable import ProfileModel

/// The bot's profile page's ⋯ menu (the bot-profile widget design, §6.2): what the page hides from the header (Message
/// when the bottom button opens the bot's app, Mute or Unmute, Stop Bot, Add to Group) leads, then the bot's More menu.
final class ProfileWidgetPageMenuTests: XCTestCase {
    private func moreMenu() -> ProfileMoreMenuInput {
        var input = ProfileMoreMenuInput(isSecretChat: false, isContact: false, isSupport: false, isDeleted: false, isBlocked: false, hasPhone: false, hasEncryptionKey: false, sendsPaidMessages: false, giftsDisallowed: false, walletAvailable: false, canTranslateChat: false, autoDeleteSeconds: nil, sharingDisabled: false, canReport: true)
        input.bot = ProfileBotMenuFacts(hasUsername: true, hasBotInfo: true, privacyPolicyUrl: nil, commands: [])
        return input
    }

    private func kinds(_ entries: [ProfileMenuEntry]) -> [ProfileMenuItemKind?] {
        return entries.map { entry in
            if case let .item(item) = entry {
                return item.kind
            }
            return nil
        }
    }

    private func item(_ kind: ProfileMenuItemKind, in entries: [ProfileMenuEntry]) -> ProfileMenuItem? {
        for entry in entries {
            if case let .item(item) = entry, item.kind == kind {
                return item
            }
        }
        return nil
    }

    func test_pageMenu_leadsWithWhatThePageHides() {
        let menu = profileWidgetPageMenu(buttons: [.message, .mute(isMuted: false), .stop, .more], notification: ProfileNotificationState(isMuted: false, isSoundEnabled: true), moreMenu: self.moreMenu(), buttonOpensApp: true, canAddToGroup: true)
        XCTAssertEqual(kinds(menu), [.message, .mute, .stopBot, .addToGroup, nil, .shareBot, .botPrivacy, nil, .autoDelete(current: nil), .report, .clearMessages])
        XCTAssertEqual(item(.message, in: menu)?.action, .openChat)
        XCTAssertEqual(item(.stopBot, in: menu)?.action, .stopBot)
        XCTAssertEqual(item(.addToGroup, in: menu)?.action, .addBotToGroup)
        // Mute opens the header's mute menu as a submenu.
        let mute = item(.mute, in: menu)
        XCTAssertNil(mute?.action)
        XCTAssertEqual(mute?.submenu, profileMuteMenu(ProfileNotificationState(isMuted: false, isSoundEnabled: true)))
    }

    func test_pageMenu_messageOnlyWhenTheButtonOpensTheApp() {
        let menu = profileWidgetPageMenu(buttons: [.message, .mute(isMuted: false), .more], notification: ProfileNotificationState(isMuted: false, isSoundEnabled: true), moreMenu: self.moreMenu(), buttonOpensApp: false, canAddToGroup: false)
        XCTAssertNil(item(.message, in: menu))
        XCTAssertEqual(kinds(menu).first, .mute)
    }

    func test_pageMenu_mutedUnmutesAtOnce() {
        let menu = profileWidgetPageMenu(buttons: [.mute(isMuted: true), .more], notification: ProfileNotificationState(isMuted: true, isSoundEnabled: true), moreMenu: self.moreMenu(), buttonOpensApp: false, canAddToGroup: false)
        XCTAssertEqual(item(.unmute, in: menu)?.action, .unmute)
        XCTAssertNil(item(.mute, in: menu))
    }

    func test_pageMenu_stopOnlyWhileTheHeaderOffersIt() {
        // A blocked bot's header has no Stop: the page's button is Restart.
        let menu = profileWidgetPageMenu(buttons: [.mute(isMuted: false), .more], notification: ProfileNotificationState(isMuted: false, isSoundEnabled: true), moreMenu: self.moreMenu(), buttonOpensApp: false, canAddToGroup: false)
        XCTAssertNil(item(.stopBot, in: menu))
    }

    func test_pageMenu_withNothingHiddenIsTheMoreMenu() {
        let menu = profileWidgetPageMenu(buttons: [.more], notification: ProfileNotificationState(isMuted: false, isSoundEnabled: true), moreMenu: self.moreMenu(), buttonOpensApp: false, canAddToGroup: false)
        XCTAssertEqual(menu, profileUserMoreMenu(self.moreMenu()))
    }
}
