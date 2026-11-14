import XCTest
@testable import ProfileModel

/// The header buttons' menus for a user or a secret chat, as today's `performButtonAction` builds them (report I §2–§3).
final class ProfileMenusTests: XCTestCase {
    private func item(_ kind: ProfileMenuItemKind, _ action: ProfileAction?, destructive: Bool = false, submenu: [ProfileMenuEntry]? = nil) -> ProfileMenuEntry {
        return .item(ProfileMenuItem(kind: kind, isDestructive: destructive, action: action, submenu: submenu))
    }

    private func kinds(_ entries: [ProfileMenuEntry]) -> [ProfileMenuItemKind?] {
        return entries.map { entry in
            if case let .item(item) = entry {
                return item.kind
            }
            return nil
        }
    }

    private func moreInput(
        isSecretChat: Bool = false,
        isContact: Bool = true,
        isSupport: Bool = false,
        isDeleted: Bool = false,
        isBlocked: Bool = false,
        hasPhone: Bool = true,
        hasEncryptionKey: Bool = false,
        sendsPaidMessages: Bool = false,
        giftsDisallowed: Bool = false,
        walletAvailable: Bool = true,
        canTranslateChat: Bool = true,
        autoDeleteSeconds: Int32? = nil,
        sharingDisabled: Bool = false,
        canReport: Bool = true
    ) -> ProfileMoreMenuInput {
        return ProfileMoreMenuInput(isSecretChat: isSecretChat, isContact: isContact, isSupport: isSupport, isDeleted: isDeleted, isBlocked: isBlocked, hasPhone: hasPhone, hasEncryptionKey: hasEncryptionKey, sendsPaidMessages: sendsPaidMessages, giftsDisallowed: giftsDisallowed, walletAvailable: walletAvailable, canTranslateChat: canTranslateChat, autoDeleteSeconds: autoDeleteSeconds, sharingDisabled: sharingDisabled, canReport: canReport)
    }

    // MARK: Mute

    func test_muteButton_muted_unmutesWithoutMenu() {
        XCTAssertEqual(profileMuteButton(ProfileNotificationState(isMuted: true, isSoundEnabled: true)), .perform(.unmute))
    }

    func test_muteMenu_unmuted_order() {
        let muteFor = self.item(.muteFor, nil, submenu: [
            self.item(.back, nil),
            .separator,
            self.item(.muteForInterval(3600), .muteFor(seconds: 3600)),
            self.item(.muteForInterval(28800), .muteFor(seconds: 28800)),
            self.item(.muteForInterval(86400), .muteFor(seconds: 86400)),
            self.item(.muteForInterval(604800), .muteFor(seconds: 604800)),
            self.item(.muteForCustom, .openCustomMute)
        ])
        XCTAssertEqual(profileMuteButton(ProfileNotificationState(isMuted: false, isSoundEnabled: true)), .menu([
            muteFor,
            .separator,
            self.item(.disableSound, .setSoundEnabled(false)),
            self.item(.customizeNotifications, .openNotificationCustomization),
            self.item(.muteForever, .muteForever, destructive: true)
        ]))
        XCTAssertEqual(profileMuteButton(ProfileNotificationState(isMuted: false, isSoundEnabled: false)), .menu([
            muteFor,
            .separator,
            self.item(.enableSound, .setSoundEnabled(true)),
            self.item(.customizeNotifications, .openNotificationCustomization),
            self.item(.muteForever, .muteForever, destructive: true)
        ]))
    }

    func test_muteMenu_neverOffersUnmute() {
        guard case let .menu(entries) = profileMuteButton(ProfileNotificationState(isMuted: false, isSoundEnabled: true)) else {
            return XCTFail("an unmuted chat opens a menu")
        }
        for entry in entries {
            if case let .item(item) = entry {
                XCTAssertNotEqual(item.action, .unmute)
            }
        }
    }

    // MARK: More

    func test_moreMenu_contact_order() {
        let entries = profileUserMoreMenu(self.moreInput())
        XCTAssertEqual(self.kinds(entries), [
            .changeWallpaper, .startSecretChat, .shareContact, .sendGift, .sendMoney, .translate,
            nil,
            .autoDelete(current: nil), .disableSharing, .report, .clearMessages, .block
        ])
        guard case let .item(block) = entries.last else {
            return XCTFail("block last")
        }
        XCTAssertTrue(block.isDestructive)
        XCTAssertEqual(block.action, .block)
    }

    func test_moreMenu_nonContact_hidesShareContactAndBlock() {
        let kinds = self.kinds(profileUserMoreMenu(self.moreInput(isContact: false)))
        XCTAssertFalse(kinds.contains(.shareContact))
        XCTAssertFalse(kinds.contains(.block))
    }

    func test_moreMenu_secretChat() {
        let entries = profileUserMoreMenu(self.moreInput(isSecretChat: true, hasEncryptionKey: true))
        let kinds = self.kinds(entries)
        for hidden: ProfileMenuItemKind in [.changeWallpaper, .startSecretChat, .sendGift, .sendMoney, .autoDelete(current: nil), .disableSharing, .enableSharing] {
            XCTAssertFalse(kinds.contains(hidden), "\(hidden)")
        }
        guard case let .item(block) = entries.last, block.kind == .block else {
            return XCTFail("block last")
        }
        XCTAssertFalse(block.isDestructive)
        guard let clear = entries.compactMap({ entry -> ProfileMenuItem? in
            if case let .item(item) = entry, item.kind == .clearMessages {
                return item
            }
            return nil
        }).first, let submenu = clear.submenu else {
            return XCTFail("clear messages with a submenu")
        }
        XCTAssertEqual(submenu, [
            self.item(.back, nil),
            .separator,
            self.item(.clearConfirmationTitle, nil),
            self.item(.deleteForEveryone, .clearHistory(forEveryone: false), destructive: true)
        ])
    }

    func test_moreMenu_clearHistory_userOffersBoth() {
        XCTAssertEqual(profileClearHistoryMenu(isSecretChat: false), [
            self.item(.back, nil),
            .separator,
            self.item(.clearConfirmationTitle, nil),
            self.item(.deleteForEveryone, .clearHistory(forEveryone: true), destructive: true),
            self.item(.deleteForMe, .clearHistory(forEveryone: false), destructive: true)
        ])
    }

    func test_moreMenu_neverOffersCallOrSearch() {
        for input in [self.moreInput(), self.moreInput(isContact: false), self.moreInput(isSecretChat: true)] {
            for entry in profileUserMoreMenu(input) {
                if case let .item(item) = entry {
                    XCTAssertNotEqual(item.action, .call(isVideo: false))
                    XCTAssertNotEqual(item.action, .searchInChat)
                }
            }
        }
    }

    func test_moreMenu_paidMessages_hidesStartSecretChat() {
        XCTAssertFalse(self.kinds(profileUserMoreMenu(self.moreInput(sendsPaidMessages: true))).contains(.startSecretChat))
    }

    func test_moreMenu_giftsDisallowed_hidesGift() {
        XCTAssertFalse(self.kinds(profileUserMoreMenu(self.moreInput(giftsDisallowed: true))).contains(.sendGift))
    }

    func test_moreMenu_deleted_hidesWallpaperGiftMoneyAndReport() {
        let kinds = self.kinds(profileUserMoreMenu(self.moreInput(isContact: false, isDeleted: true, canReport: false)))
        for hidden: ProfileMenuItemKind in [.changeWallpaper, .sendGift, .sendMoney, .report] {
            XCTAssertFalse(kinds.contains(hidden), "\(hidden)")
        }
    }

    func test_moreMenu_blockedContact_hidesBlock() {
        XCTAssertFalse(self.kinds(profileUserMoreMenu(self.moreInput(isBlocked: true))).contains(.block))
    }

    func test_moreMenu_sharingDisabled_offersEnable() {
        let kinds = self.kinds(profileUserMoreMenu(self.moreInput(sharingDisabled: true)))
        XCTAssertTrue(kinds.contains(.enableSharing))
        XCTAssertFalse(kinds.contains(.disableSharing))
    }

    func test_moreMenu_onlyItemsAfterTheSeparator_noLeadingSeparator() {
        // A deleted secret-chat contact with no phone keeps nothing above the separator.
        let entries = profileUserMoreMenu(self.moreInput(isSecretChat: true, isContact: true, isDeleted: true, hasPhone: false, hasEncryptionKey: true, canTranslateChat: false, canReport: false))
        if case .separator = entries.first {
            XCTFail("no leading separator")
        }
    }

    func test_autoDeleteSubmenu_disableOnlyWhenSet() {
        let unset = profileAutoDeleteMenu(current: nil)
        XCTAssertEqual(unset, [
            self.item(.back, nil),
            .separator,
            self.item(.autoDeleteInterval(86400), .setAutoDelete(seconds: 86400)),
            self.item(.autoDeleteInterval(604800), .setAutoDelete(seconds: 604800)),
            self.item(.autoDeleteInterval(2678400), .setAutoDelete(seconds: 2678400)),
            self.item(.autoDeleteOther, .openCustomAutoDelete(current: nil)),
            .separator,
            self.item(.autoDeleteInfo, .openAutoDeleteSettings)
        ])
        let set = profileAutoDeleteMenu(current: 86400)
        XCTAssertTrue(set.contains(self.item(.autoDeleteDisable, .setAutoDelete(seconds: nil), destructive: true)))
    }

    /// Other opens the timer at the current value, whoever the peer is (slice 5b review I1: a group's had none).
    func test_autoDeleteSubmenu_otherCarriesCurrent() {
        XCTAssertTrue(profileAutoDeleteMenu(current: 604800).contains(self.item(.autoDeleteOther, .openCustomAutoDelete(current: 604800))))
    }

    func test_moreMenu_autoDeleteItemCarriesItsSubmenu() {
        let entries = profileUserMoreMenu(self.moreInput(autoDeleteSeconds: 604800))
        let autoDelete = entries.compactMap { entry -> ProfileMenuItem? in
            if case let .item(item) = entry, case .autoDelete = item.kind {
                return item
            }
            return nil
        }.first
        XCTAssertEqual(autoDelete?.kind, .autoDelete(current: 604800))
        XCTAssertEqual(autoDelete?.submenu, profileAutoDeleteMenu(current: 604800))
    }

    // MARK: Slice 1c's item fields

    /// Every item of every 1b menu, submenus included.
    private func allItems(_ entries: [ProfileMenuEntry]) -> [ProfileMenuItem] {
        var result: [ProfileMenuItem] = []
        for entry in entries {
            if case let .item(item) = entry {
                result.append(item)
                if let submenu = item.submenu {
                    result.append(contentsOf: allItems(submenu))
                }
            }
        }
        return result
    }

    func test_menuItem_defaults_keepOneBMenus() {
        let menus: [[ProfileMenuEntry]] = [
            profileUserMoreMenu(moreInput(autoDeleteSeconds: 86400)),
            profileUserMoreMenu(moreInput(isSecretChat: true, isContact: false)),
            profileMuteMenu(ProfileNotificationState(isMuted: false, isSoundEnabled: true)),
            profileAutoDeleteMenu(current: 86400),
            profileClearHistoryMenu(isSecretChat: false)
        ]
        let items = menus.flatMap { allItems($0) }
        XCTAssertFalse(items.isEmpty)
        for item in items {
            XCTAssertFalse(item.isChecked, "\(item.kind)")
            XCTAssertTrue(item.isEnabled, "\(item.kind)")
            XCTAssertFalse(item.keepsMenuOpen, "\(item.kind)")
            XCTAssertNil(item.longPressAction, "\(item.kind)")
            XCTAssertFalse(item.replacesMenu, "\(item.kind)")
        }
    }

    func test_messageRef_isHashable() {
        let a = ProfileMessageRef(peerId: 42, namespace: 0, id: 7)
        let b = ProfileMessageRef(peerId: 42, namespace: 0, id: 7)
        let c = ProfileMessageRef(peerId: 42, namespace: 0, id: 8)
        XCTAssertEqual(Set([a, b, c]).count, 2)
    }
}
