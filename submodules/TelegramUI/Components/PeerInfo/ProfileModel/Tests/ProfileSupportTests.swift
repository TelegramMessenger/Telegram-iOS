import XCTest
@testable import ProfileModel

/// What a support account's profile hides (secret chats, gifts, money, Telegram calls) and adds (its note about the
/// user), and that an ordinary account's profile has neither change.
final class ProfileSupportTests: XCTestCase {
    private func moreInput(isSupportAccount: Bool, canEditSupportInfo: Bool = false) -> ProfileMoreMenuInput {
        var input = ProfileMoreMenuInput(isSecretChat: false, isContact: true, isSupport: false, isDeleted: false, isBlocked: false, hasPhone: true, hasEncryptionKey: false, sendsPaidMessages: false, giftsDisallowed: false, walletAvailable: true, canTranslateChat: true, autoDeleteSeconds: nil, sharingDisabled: false, canReport: true)
        input.isSupportAccount = isSupportAccount
        input.canEditSupportInfo = canEditSupportInfo
        return input
    }

    private func context(isSupportAccount: Bool, isMyProfile: Bool = false) -> ProfileRowContext {
        var context = ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: true, canTranslateBio: false, isMyProfile: isMyProfile)
        context.isSupportAccount = isSupportAccount
        return context
    }

    private func kinds(_ entries: [ProfileMenuEntry]) -> [ProfileMenuItemKind] {
        return entries.compactMap { entry in
            if case let .item(item) = entry {
                return item.kind
            }
            return nil
        }
    }

    private func snapshot(supportInfo: ProfileSupportInfo?, isScam: Bool = false) -> ProfileSnapshot {
        var snapshot = ProfileSnapshot(title: "Peter", statusText: "online", level: nil, badge: nil, look: .standard, buttons: [.message], isContact: true, isSupport: false, isDeleted: false, isBot: false, isFake: false, isScam: isScam, isBlocked: false, phone: "+44 20 7946 0958", usernames: nil, birthday: nil, about: nil, note: nil, headerHasMore: true, canReport: true, hasEncryptionKey: false)
        snapshot.supportInfo = supportInfo
        return snapshot
    }

    func test_moreMenu_supportAccount_hidesSecretChatGiftAndMoneyOnly() {
        let ordinary = self.kinds(profileUserMoreMenu(self.moreInput(isSupportAccount: false)))
        let support = self.kinds(profileUserMoreMenu(self.moreInput(isSupportAccount: true)))
        let hidden: [ProfileMenuItemKind] = [.startSecretChat, .sendGift, .sendMoney]
        for kind in hidden {
            XCTAssertTrue(ordinary.contains(kind), "\(kind)")
        }
        XCTAssertEqual(support, ordinary.filter { !hidden.contains($0) })
    }

    func test_moreMenu_editInfoComesFirst_onlyWhenEditable() {
        XCTAssertEqual(profileUserMoreMenu(self.moreInput(isSupportAccount: true, canEditSupportInfo: true)).first, .item(ProfileMenuItem(kind: .editSupportInfo, action: .editSupportInfo)))
        XCTAssertFalse(self.kinds(profileUserMoreMenu(self.moreInput(isSupportAccount: true))).contains(.editSupportInfo))
        XCTAssertFalse(self.kinds(profileUserMoreMenu(self.moreInput(isSupportAccount: false))).contains(.editSupportInfo))
    }

    func test_phone_supportAccount_keepsPhoneCallAndCopy() {
        XCTAssertEqual(self.kinds(profileRowInteraction(.phone("+44 20 7946 0958", isAnonymous: false), context: self.context(isSupportAccount: true)).menu), [.phoneCall, .copyPhone])
        XCTAssertEqual(self.kinds(profileRowInteraction(.phone("+888 0318 3796", isAnonymous: true), context: self.context(isSupportAccount: true)).menu), [.copyPhone])
        XCTAssertEqual(self.kinds(profileRowInteraction(.phone("+44 20 7946 0958", isAnonymous: false), context: self.context(isSupportAccount: false)).menu), [.telegramCall, .telegramVideoCall, .phoneCall, .copyPhone])
    }

    func test_birthdayToday_supportAccount_offersNoGift() {
        let row = ProfileInfoRow.birthday("Jun 10", isToday: true)
        let support = profileRowInteraction(row, context: self.context(isSupportAccount: true))
        XCTAssertEqual(support.tap, .none)
        XCTAssertNil(support.iconAction)
        let ordinary = profileRowInteraction(row, context: self.context(isSupportAccount: false))
        XCTAssertEqual(ordinary.tap, .perform(.sendGift))
        XCTAssertEqual(ordinary.iconAction, .sendGift)
        XCTAssertNil(profileRowInteraction(row, context: self.context(isSupportAccount: true, isMyProfile: true)).iconAction)
        XCTAssertEqual(profileRowInteraction(row, context: self.context(isSupportAccount: false, isMyProfile: true)).iconAction, .sendGift)
    }

    func test_supportInfo_isTheFirstRow_alsoForAScamUser() {
        let info = ProfileSupportInfo.info(label: "Jun 10, Peter", text: "Asked about login")
        XCTAssertEqual(profileContent(self.snapshot(supportInfo: info)).infoRows, [.supportInfo(info), .phone("+44 20 7946 0958", isAnonymous: false)])
        XCTAssertEqual(profileContent(self.snapshot(supportInfo: .add, isScam: true)).infoRows.first, .supportInfo(.add))
        XCTAssertEqual(profileContent(self.snapshot(supportInfo: nil)).infoRows, [.phone("+44 20 7946 0958", isAnonymous: false)])
    }

    func test_supportInfo_addTapsTheEditor_aNoteHasItsMenu() {
        let context = self.context(isSupportAccount: true)
        let add = profileRowInteraction(.supportInfo(.add), context: context)
        XCTAssertEqual(add.tap, .perform(.editSupportInfo))
        XCTAssertTrue(add.menu.isEmpty)
        let note = profileRowInteraction(.supportInfo(.info(label: "", text: "Note")), context: context)
        XCTAssertEqual(note.tap, .none)
        XCTAssertEqual(note.menu, [
            .item(ProfileMenuItem(kind: .editSupportInfoRow, action: .editSupportInfo)),
            .item(ProfileMenuItem(kind: .copySupportInfo, action: .copySupportInfo))
        ])
    }
}
